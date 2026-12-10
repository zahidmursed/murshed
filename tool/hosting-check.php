<?php
/**
 * tool/hosting-check.php — লাইভ (অনলাইন) হোস্টিংয়ের **শুধু-পড়া** গেট।
 * ---------------------------------------------------------------------------
 * লোকাল XAMPP-এর গেটগুলো সার্ভার-পক্ষের অবস্থা মাপে; কিন্তু লাইভ হোস্টিংয়ে
 * আলাদা PHP ভার্সন, আলাদা এক্সটেনশন-সেট আর আলাদা ডেটাবেজ — তাই আলাদা গেট।
 * এই স্ক্রিপ্ট **এই পিসি থেকেই** HTTPS-এ অনুরোধ পাঠায়; কিছু আপলোড/লেখে না।
 *
 * চালানো:
 *   php tool/hosting-check.php
 *   php tool/hosting-check.php https://অন্য-হোস্ট
 *
 * যা প্রমাণ করে (H1–H18):
 *  - HTTPS/রিডাইরেক্ট/সার্টিফিকেটের মেয়াদ
 *  - পিং ও DB-সংযোগ, লগইন-পথ (ভুল পাসওয়ার্ড → 401)
 *  - **mbstring** (বাংলা ট্রান্সলিটারেশন — হোস্টিংয়ে আগে এটি বন্ধ ছিল)
 *  - অ্যাডমিন পাতা (লগইন ২০০, সেশনহীন index → ৩০২)
 *  - নিরাপত্তা: config/data/uploads/.htaccess ব্লকড, create-admin মোছা
 *  - OTA: version.php + ডাউনলোড-হেডার (APK আপলোড না-হলে WARN)
 *
 * নিয়ম: FAIL থাকলে exit 1; WARN কেবল জানায়। কোনো পাস-দাবি অনুমান নয় —
 * প্রতিটি লাইন সার্ভারের নিজের উত্তর থেকে আসে।
 */
declare(strict_types=1);

$base = rtrim((string)($argv[1] ?? 'https://jamiatussunnah.charkamlapurmadrasa.com'), '/');
$pass = 0; $fail = 0; $warn = 0;
$tlsDays = null;

/**
 * লোকাল PHP-curl-এ CA-বান্ডল সেট নেই (XAMPP-এ `curl.cainfo` খালি) → HTTPS
 * অনুরোধ `unable to get local issuer certificate`-এ code=0 দেয়। নিচের
 * তালিকা থেকে প্রথম পাওয়া বান্ডল ব্যবহার করা হয়; কিছু না-পেলে curl-এর
 * ডিফল্টই থাকে (তখন FAIL-এর কারণ মেসেজে দেখা যাবে)।
 */
function ca_bundle(): string
{
    $cands = [
        (string)ini_get('curl.cainfo'),
        (string)getenv('CURL_CA_BUNDLE'),
        'D:/xampp/apache/bin/curl-ca-bundle.crt',
        'C:/Program Files/Git/mingw64/etc/ssl/certs/ca-bundle.crt',
    ];
    foreach ($cands as $c) {
        if ($c !== '' && is_file($c)) return $c;
    }
    return '';
}
$ca = ca_bundle();

/** HTTP অনুরোধ → ['code'=>int,'body'=>string,'headers'=>array,'location'=>string,'ctype'=>string,'len'=>int,'certinfo'=>array] */
function req(string $url, array $o = []): array
{
    global $ca;
    $method = strtoupper((string)($o['method'] ?? 'GET'));
    $body   = $o['body'] ?? null;
    $ctype  = $o['ctype'] ?? null;
    $ch = curl_init($url);
    $opt = [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_HEADER         => false,
        CURLOPT_CONNECTTIMEOUT => 10,
        CURLOPT_TIMEOUT        => 25,
        CURLOPT_FOLLOWLOCATION => false,
        CURLOPT_CERTINFO       => true,
        CURLOPT_USERAGENT      => 'jamiatussunnah-hosting-check/1',
    ];
    if ($method !== 'GET') $opt[CURLOPT_CUSTOMREQUEST] = $method;
    if ($method === 'HEAD') $opt[CURLOPT_NOBODY] = true;
    if ($ca !== '') $opt[CURLOPT_CAINFO] = $ca;
    if ($body !== null) {
        $opt[CURLOPT_POSTFIELDS] = $body;
        if ($ctype !== null) $opt[CURLOPT_HTTPHEADER] = ['Content-Type: ' . $ctype];
    }
    curl_setopt_array($ch, $opt);
    $resp = (string)curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    $err  = (string)curl_error($ch);
    $info = [
        'code'     => $code,
        'body'     => $resp,
        'location' => (string)curl_getinfo($ch, CURLINFO_REDIRECT_URL),
        'ctype'    => (string)curl_getinfo($ch, CURLINFO_CONTENT_TYPE),
        'len'      => (int)curl_getinfo($ch, CURLINFO_CONTENT_LENGTH_DOWNLOAD),
        'certinfo' => (array)curl_getinfo($ch, CURLINFO_CERTINFO),
        'error'    => $err,
    ];
    curl_close($ch);
    return $info;
}

function say(bool $ok, string $label, string $detail = '', bool $isWarn = false): void
{
    global $pass, $fail, $warn;
    if ($isWarn && !$ok) { echo "WARN $label" . ($detail !== '' ? " ($detail)" : '') . "\n"; $warn++; return; }
    echo ($ok ? 'PASS ' : 'FAIL ') . $label . ($detail !== '' ? " ($detail)" : '') . "\n";
    $ok ? $pass++ : $fail++;
}

function jsonBody(array $r): array
{
    $d = json_decode($r['body'], true);
    return is_array($d) ? $d : [];
}

echo "HOSTING_CHECK base=$base\n";

// ── H1 রুট: index নেই = 403 (ত্রুটি নয়), রিডাইরেক্টও চলবে ───────────
$r = req("$base/");
say(in_array($r['code'], [200, 301, 302, 403], true), 'H1 রুট-পাতা সাড়া দেয়',
    'http=' . $r['code'] . ($r['code'] === 403 ? ' (index নেই — স্বাভাবিক)' : '')
    . ($r['code'] === 0 && $r['error'] !== '' ? ' err=' . $r['error'] : ''));

// ── H2 পিং + DB ──────────────────────────────────────────────────────
$r = req("$base/api/ping.php");
$j = jsonBody($r);
say($r['code'] === 200 && ($j['ok'] ?? false) === true && ($j['db'] ?? false) === true,
    'H2 ping.php: HTTPS + PHP + DB', 'http=' . $r['code'] . ' db=' . (($j['db'] ?? false) ? 'true' : 'false'));

// ── H3 সংস্করণ/OTA মেটাডেটা ─────────────────────────────────────────
$r = req("$base/api/version.php");
$j = jsonBody($r);
$build = (int)($j['build_number'] ?? 0);
$apkSize = (int)($j['apk_size'] ?? 0);
say($r['code'] === 200 && ($j['ok'] ?? false) === true, 'H3 version.php',
    'version=' . ($j['version'] ?? '?') . " build=$build apk=$apkSize");
say($build > 0 && $apkSize > 0, 'H3b OTA-APK আপলোড করা আছে',
    $build > 0 ? "build=$build" : 'updates/ খালি — tool/deploy/build-updates-zip.php বানিয়ে আপলোড করুন', true);

// ── H4/H5 লগইন-পথ (ভুল পাসওয়ার্ড = ৪০১, লেখা হয় না) ────────────────
$r = req("$base/api/login.php");
say($r['code'] === 405, 'H4 login.php GET → 405', 'http=' . $r['code']);
$probe = 'probe-' . bin2hex(random_bytes(4)) . '@example.invalid';
$r = req("$base/api/login.php", [
    'method' => 'POST',
    'ctype'  => 'application/json',
    'body'   => json_encode(['email' => $probe, 'password' => 'wrong-pass-123']),
]);
$j = jsonBody($r);
say($r['code'] === 401 && ($j['error'] ?? '') === 'BAD_LOGIN', 'H5 ভুল পাসওয়ার্ড → 401 BAD_LOGIN',
    'http=' . $r['code']);

// ── H6 mbstring: বাংলা ট্রান্সলিটারেশন (পড়া-শুধু) ──────────────────
$r = req("$base/api/translit.php", [
    'method' => 'POST',
    'ctype'  => 'application/x-www-form-urlencoded',
    'body'   => http_build_query(['name' => 'মুশফিকুর রহমান']),
]);
$j = jsonBody($r);
$hit = (string)($j['hit'] ?? '');
say($r['code'] === 200 && ($j['ok'] ?? false) === true && $hit !== 'none' && $hit !== '',
    'H6 mbstring চালু (বাংলা → ইংরেজি/আরবি)', 'http=' . $r['code'] . ' hit=' . ($hit !== '' ? $hit : '—'));

// ── H7/H8 অ্যাডমিন পাতা ────────────────────────────────────────────
$r = req("$base/admin/login.php");
say($r['code'] === 200 && strpos($r['body'], 'লগইন') !== false, 'H7 admin/login.php ২০০',
    'http=' . $r['code'] . ' bytes=' . strlen($r['body']));
$r = req("$base/admin/index.php");
$loc = $r['location'] !== '' ? $r['location'] : '';
say($r['code'] === 302 && (stripos($loc, 'login') !== false || stripos($r['body'], 'login') !== false),
    'H8 সেশনহীন admin/index.php → 302', 'http=' . $r['code'] . ($loc !== '' ? " → $loc" : ''));

// ── H9–H13 নিরাপত্তা-ব্লক ──────────────────────────────────────────
foreach ([
    'H9  config.php ব্লকড'         => ['/api/config.php', 403],
    'H10 api/data/ ব্লকড'          => ['/api/data/', 403],
    'H11 uploads/.htaccess ব্লকড'  => ['/uploads/.htaccess', 403],
    'H12 রুট .htaccess ব্লকড'      => ['/.htaccess', 403],
    'H13 create-admin মোছা'        => ['/api/create-admin.php', 404],
] as $label => [$path, $want]) {
    $r = req($base . $path);
    say($r['code'] === $want, $label, 'http=' . $r['code'] . " (চাওয়া $want)");
}

// ── H14 ICE-এন্ডপয়েন্ট টোকেন-গার্ডেড ───────────────────────────────
$r = req("$base/api/call_ice.php");
$j = jsonBody($r);
say($r['code'] === 401 && ($j['error'] ?? '') === 'NO_TOKEN', 'H14 call_ice.php টোকেন ছাড়া 401',
    'http=' . $r['code']);

// ── H15 প্যানেল-অ্যাসেট (কল/চ্যাট UI-র নির্ভরতা) ───────────────────
$r = req("$base/admin/assets/rtc.js");
say($r['code'] === 200 && strpos($r['body'], 'WebSocket') !== false, 'H15 admin/assets/rtc.js ২০০',
    'http=' . $r['code'] . ' bytes=' . strlen($r['body']));

// ── H16 HTTP → HTTPS ────────────────────────────────────────────────
$httpBase = preg_replace('~^https://~i', 'http://', $base);
$r = req($httpBase . '/api/ping.php');
say(in_array($r['code'], [301, 302, 308], true) && stripos($r['location'], 'https://') === 0,
    'H16 HTTP → HTTPS রিডাইরেক্ট', 'http=' . $r['code'] . ($r['location'] !== '' ? " → {$r['location']}" : ''));

// ── H17 TLS সার্টিফিকেটের মেয়াদ (আলাদা HTTPS অনুরোধ থেকে) ──────────
$tls = req("$base/api/ping.php");
$exp = null;
foreach (($tls['certinfo'] ?? []) as $cert) {
    foreach ((array)$cert as $k => $v) {
        if (stripos((string)$k, 'Expire date') !== false) { $exp = strtotime((string)$v); break 2; }
    }
}
if ($exp !== null) {
    $tlsDays = (int)floor(($exp - time()) / 86400);
    say($tlsDays >= 14, 'H17 TLS মেয়াদ ≥ ১৪ দিন', "days=$tlsDays");
} else {
    say(false, 'H17 TLS মেয়াদ মাপা যায়নি', 'curl certinfo খালি — সার্টিফিকেট তবু যাচাই হয়েছে (curl ডিফল্ট)', true);
}

// ── H18 OTA ডাউনলোড-হেডার (APK থাকলে) ───────────────────────────────
if ($build > 0) {
    $r = req("$base/api/download_apk.php?abi=arm64-v8a", ['method' => 'HEAD']);
    $len = $r['len'];
    say(in_array($r['code'], [200, 206], true) && $len > 1000000, 'H18 APK ডাউনলোড',
        'http=' . $r['code'] . ' len=' . round($len / 1048576, 1) . 'MB');
} else {
    echo "SKIP H18 APK ডাউনলোড (updates/ এখনো খালি)\n";
}

// ── H19 অজানা পথ = 404 ─────────────────────────────────────────────
$r = req("$base/api/does-not-exist-probe.php");
say($r['code'] === 404, 'H19 অজানা API → 404', 'http=' . $r['code']);

// ── সারসংক্ষেপ ─────────────────────────────────────────────────────
echo "HOSTING_CHECK PASS=$pass FAIL=$fail WARN=$warn\n";
echo $fail === 0 ? "HOSTING_CHECK_OK\n" : "HOSTING_CHECK_FAILED\n";
exit($fail === 0 ? 0 : 1);
