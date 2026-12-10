<?php
/**
 * tool/verify-docs-live-check.php — `api/verify_docs.php`-এর লাইভ গেট।
 *
 * সার্ভার নিজেই সত্য-উৎস: pull.php থেকে আসল ডক-রেজিস্ট্রি নিয়ে সেই
 * ডকগুলোই verify_docs.php-তে পাঠানো হয়, তারপর ফেরত পার্থক্য মেলানো হয়।
 * এতে "কোড আপলোড হয়েছে, কিন্তু ভুল ফাইল/ভুল শর্ত" ধরা পড়ে।
 *
 *   BASE=https://jamiatussunnah.charkamlapurmadrasa.com \
 *   EMAIL=you@example.com PASSWORD=*** php tool/verify-docs-live-check.php
 *
 *   — অথবা নতুন টোকেন না বানিয়ে —
 *   BASE=https://... TOKEN=existing_token php tool/verify-docs-live-check.php
 *
 *   লোকাল XAMPP-এও একই কমান্ড, BASE=http://localhost/Jamiatussunnah_apps
 *
 * গেট:
 *   V1 endpoint আছে (404 HTML নয়), GET → 405 JSON (METHOD)
 *   V2 টোকেন ছাড়া POST → 401 JSON (NO_TOKEN) — সুরক্ষা আছে
 *   V3 লগইন/টোকেন কাজ করে
 *   V4 pull-এর আসল সক্রিয় ডক (≤৫০) সবই present
 *   V5 বানোয়াট দাখিলা সবই missing (মিথ্যা-present নেই)
 *   V6 soft-deleted (deleted_at != NULL) ডক missing — ডিলিট-শর্ত ঠিক
 *   V7 duplicate + ভুল doc_type বাদ যায়; উত্তর = অনুরোধের ঠিক সেট
 *   V8 ৫০১ আইটেম → 413 ARGS (সার্ভার-সীমা)
 *
 * পাসওয়ার্ড কখনো প্রিন্ট হয় না; নতুন টোকেন বানালে device_id=
 * verify-docs-check দিয়ে চিহ্নিত থাকে (পরে auth_tokens থেকে মোছা যায়)।
 */
declare(strict_types=1);

$base = rtrim(getenv('BASE') ?: 'https://jamiatussunnah.charkamlapurmadrasa.com', '/');
$email = (string)(getenv('EMAIL') ?: '');
$pass  = (string)(getenv('PASSWORD') ?: '');
$token = (string)(getenv('TOKEN') ?: '');

$fails = 0;
$skips = 0;

// XAMPP-এর PHP-curl-এ ডিফল্ট CA নেই ⇒ "unable to get local issuer certificate"।
// CA env দিন, নাহলে XAMPP-এর নিজের বান্ডল, নাহলে প্রকল্পের LAN CA (লোকাল HTTPS)।
$caFile = '';
foreach ([
    (string)(getenv('CA') ?: ''),
    dirname(PHP_BINARY, 2) . DIRECTORY_SEPARATOR . 'apache' . DIRECTORY_SEPARATOR . 'bin' . DIRECTORY_SEPARATOR . 'curl-ca-bundle.crt',
    __DIR__ . DIRECTORY_SEPARATOR . 'lan-tls' . DIRECTORY_SEPARATOR . 'dakhila-lan-ca.crt',
] as $cand) {
    if ($cand !== '' && is_file($cand)) { $caFile = $cand; break; }
}
$gate = function (string $id, string $what, bool $ok, string $got, bool $skip = false) use (&$fails, &$skips) {
    if ($skip) {
        printf("%-4s SKIP %s | %s\n", $id, $what, $got);
        $skips++;
        return;
    }
    printf("%-4s %s %s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) { $fails++; }
};

function req(string $url, ?array $json = null, ?string $token = null, int $timeout = 60): array
{
    global $caFile;
    $ch = curl_init($url);
    $headers = ['Accept: application/json'];
    if ($token !== null && $token !== '') $headers[] = 'Authorization: Bearer ' . $token;
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_HEADER         => true,
        CURLOPT_CONNECTTIMEOUT => 10,
        CURLOPT_TIMEOUT        => $timeout,
        CURLOPT_SSL_VERIFYPEER => true,
        CURLOPT_SSL_VERIFYHOST => 2,
    ]);
    if ($caFile !== '') curl_setopt($ch, CURLOPT_CAINFO, $caFile);
    if ($json !== null) {
        $headers[] = 'Content-Type: application/json';
        curl_setopt($ch, CURLOPT_POST, true);
        curl_setopt($ch, CURLOPT_POSTFIELDS, json_encode($json, JSON_UNESCAPED_UNICODE));
    }
    curl_setopt($ch, CURLOPT_HTTPHEADER, $headers);
    $raw  = curl_exec($ch);
    $err  = curl_error($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $hs   = (int)curl_getinfo($ch, CURLINFO_HEADER_SIZE);
    $ct   = (string)curl_getinfo($ch, CURLINFO_CONTENT_TYPE);
    curl_close($ch);
    return [
        'code' => $code,
        'head' => is_string($raw) ? substr($raw, 0, $hs) : '',
        'body' => is_string($raw) ? substr($raw, $hs) : '',
        'json' => is_string($raw) ? json_decode(substr($raw, $hs), true) : null,
        'ct'   => $ct,
        'err'  => $err,
    ];
}

function keyset(array $rows, string $field = 'doc_type'): array
{
    $out = [];
    foreach ($rows as $r) {
        if (!is_array($r)) continue;
        $d = trim((string)($r['dakhila'] ?? ''));
        $t = strtoupper(trim((string)($r[$field] ?? '')));
        if ($d !== '' && in_array($t, ['PHOTO', 'BIRTH', 'FORM'], true)) $out["$d|$t"] = true;
    }
    $k = array_keys($out);
    sort($k);
    return $k;
}

echo "base=$base\n";
if ($caFile !== '') echo "ca=$caFile\n";

// ---- V1: endpoint উপস্থিতি (HTML 404 নয়) ----
$r = req($base . '/api/verify_docs.php');
$isJson = strpos(strtolower($r['ct']), 'json') !== false;
$gate('V1', 'endpoint আছে, GET → 405 JSON',
    $r['code'] === 405 && $isJson && (($r['json']['error'] ?? '') === 'METHOD'),
    'http=' . $r['code'] . ' ct=' . $r['ct']
    . ($r['err'] !== '' ? ' err=' . $r['err'] : ' body=' . substr(trim($r['body']), 0, 60)));

// ---- V2: টোকেন ছাড়া POST → 401 (সুরক্ষা আছে) ----
$r = req($base . '/api/verify_docs.php', ['items' => []]);
$gate('V2', 'টোকেন ছাড়া POST → 401 NO_TOKEN',
    $r['code'] === 401 && (($r['json']['error'] ?? '') === 'NO_TOKEN'),
    'http=' . $r['code']
    . ($r['err'] !== '' ? ' err=' . $r['err'] : ' body=' . substr(trim($r['body']), 0, 60)));

// ---- V3: লগইন / টোকেন ----
$createdToken = false;
if ($token === '') {
    if ($email === '' || $pass === '') {
        $gate('V3', 'লগইন', false,
            'EMAIL/PASSWORD বা TOKEN env দিন — যেমন: '
            . 'EMAIL=a@b.c PASSWORD=... php tool/verify-docs-live-check.php');
        echo "\nফল: " . $fails . " ব্যর্থ\n";
        exit(2);
    }
    $r = req($base . '/api/login.php', [
        'email' => $email, 'password' => $pass, 'device_id' => 'verify-docs-check',
    ]);
    $token = (string)($r['json']['token'] ?? '');
    $createdToken = $token !== '';
    $gate('V3', 'লগইন → টোকেন', $token !== '',
        'http=' . $r['code'] . ' user=' . (($r['json']['user']['email'] ?? '?') ?: '?')
        . ($r['err'] !== '' ? ' err=' . $r['err'] : '')
        . ($token === '' ? ' body=' . substr(trim($r['body']), 0, 80) : ''));
    if ($token === '') {
        echo "\nফল: " . $fails . " ব্যর্থ (টোকেন ছাড়া বাকি গেট চলতে পারে না)\n";
        exit(2);
    }
} else {
    // টোকেন আসল কি না যাচাই — একটি খালি verify-কলেই বোঝা যায়
    $r = req($base . '/api/verify_docs.php', ['items' => []], $token);
    $gate('V3', 'প্রদত্ত TOKEN কাজ করে',
        $r['code'] === 200 && (($r['json']['ok'] ?? false) === true),
        'http=' . $r['code'] . ' body=' . substr(trim($r['body']), 0, 60));
    if ($r['code'] !== 200) {
        echo "\nফল: " . $fails . " ব্যর্থ (টোকেন অচল)\n";
        exit(2);
    }
}

// ---- ডেটা-উৎস: pull.php (সার্ভারের আসল রেজিস্ট্রি) ----
$r = req($base . '/api/pull.php', null, $token, 90);
$docs = $r['json']['documents'] ?? null;
$gate('V3b', 'pull.php → documents তালিকা', is_array($docs),
    'http=' . $r['code'] . ' docs=' . (is_array($docs) ? count($docs) : 'null'));

$active = [];
$deleted = [];
foreach (is_array($docs) ? $docs : [] as $d) {
    if (!is_array($d)) continue;
    $isDel = ($d['deleted_at'] ?? null) !== null && (string)$d['deleted_at'] !== '';
    if ($isDel) {
        $deleted[] = $d;
    } else {
        $active[] = $d;
    }
}
$activeKeys = array_slice(keyset($active), 0, 50);
$deletedKeys = array_slice(keyset($deleted), 0, 3);

if (!$activeKeys) {
    $gate('V4', 'সক্রিয় ডক ডেটা', false, 'সার্ভারে কোনো সক্রিয় ডক নেই — আগে ছবি তুলে পুশ করুন', true);
} else {
    $r = req($base . '/api/verify_docs.php',
        ['items' => array_map(fn($k) => (['dakhila' => explode('|', $k)[0], 'doc_type' => explode('|', $k)[1]]), $activeKeys)],
        $token);
    $present = keyset($r['json']['present'] ?? []);
    $missing = keyset($r['json']['missing'] ?? []);
    $wrong = array_values(array_diff($activeKeys, $present));
    $gate('V4', 'pull-এর সক্রিয় ডক (≤৫০) সব present',
        $r['code'] === 200 && !$wrong,
        'http=' . $r['code'] . ' চাওয়া=' . count($activeKeys) . ' present=' . count($present)
        . ' missing=' . count($missing) . ($wrong ? ' ভুল=' . implode(',', array_slice($wrong, 0, 5)) : ''));
}

// ---- V5: বানোয়াট দাখিলা → সব missing ----
$fake = ['dakhila' => '999999999', 'doc_type' => 'PHOTO'];
$r = req($base . '/api/verify_docs.php', ['items' => [
    $fake,
    ['dakhila' => '999999999', 'doc_type' => 'BIRTH'],
    ['dakhila' => '999999999', 'doc_type' => 'FORM'],
]], $token);
$p = keyset($r['json']['present'] ?? []);
$m = keyset($r['json']['missing'] ?? []);
$gate('V5', 'বানোয়াট দাখিলা → ৩টিই missing',
    $r['code'] === 200 && !$p && count($m) === 3,
    'http=' . $r['code'] . ' present=' . implode(',', $p) . ' missing=' . count($m));

// ---- V6: soft-deleted ডক missing ----
if (!$deletedKeys) {
    $gate('V6', 'soft-deleted ডক missing', true, 'সার্ভারে deleted-at-থাকা ডক নেই — শর্ত মাপা গেল না', true);
} else {
    $r = req($base . '/api/verify_docs.php',
        ['items' => array_map(fn($k) => (['dakhila' => explode('|', $k)[0], 'doc_type' => explode('|', $k)[1]]), $deletedKeys)],
        $token);
    $p = keyset($r['json']['present'] ?? []);
    $m = keyset($r['json']['missing'] ?? []);
    $gate('V6', 'soft-deleted ডক present-এ আসে না',
        $r['code'] === 200 && !$p && count($m) === count($deletedKeys),
        'চাওয়া=' . count($deletedKeys) . ' present=' . implode(',', $p) . ' missing=' . count($m));
}

// ---- V7: duplicate + ভুল doc_type বাদ যায় ----
$sample = $activeKeys ? $activeKeys[0] : '999999999|PHOTO';
[$sd, $st] = explode('|', $sample);
$r = req($base . '/api/verify_docs.php', ['items' => [
    ['dakhila' => $sd, 'doc_type' => $st],
    ['dakhila' => $sd, 'doc_type' => strtolower($st)],
    ['dakhila' => $sd, 'doc_type' => 'ZZZ'],
    ['dakhila' => '', 'doc_type' => 'PHOTO'],
]], $token);
$p = keyset($r['json']['present'] ?? []);
$m = keyset($r['json']['missing'] ?? []);
$all = array_merge($p, $m);
sort($all);
$gate('V7', 'duplicate/অচেনা doc_type বাদ, উত্তর = এক কী',
    $r['code'] === 200 && $all === [$sample],
    'http=' . $r['code'] . ' present=' . implode(',', $p) . ' missing=' . implode(',', $m));

// ---- V8: ৫০১ আইটেম → 413 ----
$many = [];
for ($i = 1; $i <= 501; $i++) $many[] = ['dakhila' => (string)(900000 + $i), 'doc_type' => 'PHOTO'];
$r = req($base . '/api/verify_docs.php', ['items' => $many], $token);
$gate('V8', '৫০১ আইটেম → 413 ARGS',
    $r['code'] === 413 && (($r['json']['error'] ?? '') === 'ARGS'),
    'http=' . $r['code'] . ' body=' . substr(trim($r['body']), 0, 60));

// ---- সারসংক্ষেপ ----
echo "\nফল: " . ($fails === 0 ? 'সব গেট পাস' : $fails . ' ব্যর্থ')
    . ($skips > 0 ? " ($skips টি SKIP)" : '') . "\n";
if ($createdToken) {
    echo "নতুন টোকেন তৈরি হয়েছে (device_id=verify-docs-check, ~৩০ দিন)।\n";
    echo "মুছতে চাইলে cPanel phpMyAdmin-এ:\n";
    echo "  DELETE FROM auth_tokens WHERE device_id = 'verify-docs-check';\n";
}
exit($fails === 0 ? 0 : 1);
