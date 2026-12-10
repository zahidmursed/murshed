<?php
/**
 * tool/id-cards-check.php — অ্যাডমিন প্যানেলের **স্টুডেন্ট আইডি কার্ড**
 * (admin/id_cards.php)-এর PASS/FAIL গেট।
 *
 *   লোকাল (টেস্ট-অ্যাডমিন বানিয়ে, শেষে মোছে):
 *     php tool/id-cards-check.php
 *
 *   লাইভ (কেবল পড়া — প্রতিষ্ঠান-নাম সেভ POST লাইভে চালানো হয় না):
 *     BASE=https://jamiatussunnah.charkamlapurmadrasa.com \
 *     EMAIL=admin@example.com PASSWORD=*** php tool/id-cards-check.php
 *
 * গেট:
 *   I1 অ্যাডমিন লগইন (302 → index.php)
 *   I2 id_cards.php লগইন-অবস্থায় 200
 *   I3 কার্ড-গ্রিড + কার্ড-মার্কআপ আছে (ছাত্র থাকলে)
 *   I4 কার্ডে প্রকৃত ছাত্রের দাখিলা/নাম দেখায় (লোকাল)
 *   I5 নেভিগেশনে «আইডি কার্ড» লিংক আছে
 *   I6 প্রিন্ট CSS (@page A4) ও ৫৪মিমি কার্ড-উচ্চতা আছে
 *   I7 কার্ডে CR80 মাপ (85.6mm) ঘোষণা আছে
 *   — লোকাল-only (লেখা) —
 *   I8 প্রতিষ্ঠান-নাম সেভ → 302, DB `app_settings`-এ মান বসে
 *   I9 সেভ করা নাম পরের লোডে কার্ড-হেডারে দেখায়
 *
 * পাসওয়ার্ড প্রিন্ট হয় না; লোকাল টেস্ট-অ্যাডমিন ও সেটিং-পরিবর্তন শেষে ফেরানো হয়।
 */
declare(strict_types=1);

$base  = rtrim(getenv('BASE') ?: 'http://127.0.0.1/Jamiatussunnah_apps', '/');
$email = (string)(getenv('EMAIL') ?: '');
$pass  = (string)(getenv('PASSWORD') ?: '');
$isLocal = (bool)preg_match('~^https?://(127\.0\.0\.1|localhost|\[::1\])~i', $base);

$fails = 0;
$skips = 0;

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

$jar = tempnam(sys_get_temp_dir(), 'idc');
function http(string $url, ?array $form = null): array
{
    global $caFile, $jar;
    $ch = curl_init($url);
    $headers = [];
    $opts = [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT        => 40,
        CURLOPT_CONNECTTIMEOUT => 12,
        CURLOPT_FOLLOWLOCATION => false,
        CURLOPT_COOKIEJAR      => $jar,
        CURLOPT_COOKIEFILE     => $jar,
        CURLOPT_HTTPHEADER     => ['Accept: text/html'],
        CURLOPT_HEADERFUNCTION => function ($c, string $line) use (&$headers): int {
            $p = strpos($line, ':');
            if ($p !== false) {
                $headers[strtolower(trim(substr($line, 0, $p)))] = trim(substr($line, $p + 1));
            }
            return strlen($line);
        },
    ];
    if ($caFile !== '') { $opts[CURLOPT_CAINFO] = $caFile; }
    if ($form !== null) {
        $opts[CURLOPT_POST] = true;
        $opts[CURLOPT_POSTFIELDS] = http_build_query($form);
    }
    curl_setopt_array($ch, $opts);
    $body = (string)curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $loc  = (string)curl_getinfo($ch, CURLINFO_REDIRECT_URL);
    $err  = (string)curl_error($ch);
    curl_close($ch);
    return ['code' => $code, 'body' => $body, 'headers' => $headers, 'loc' => $loc, 'err' => $err];
}
/** PHP 7.4-সামঞ্জস্য (str_contains PHP 8+)। */
function c_has(string $haystack, string $needle): bool
{
    return $needle === '' || strpos($haystack, $needle) !== false;
}
function csrfOf(string $html): string
{
    return preg_match('~name="csrf"\s+value="([A-Fa-f0-9]+)"~', $html, $mm) ? $mm[1] : '';
}
function uuid(): string
{
    $h = bin2hex(random_bytes(20));
    return sprintf('%s-%s-%s-%s-%s', substr($h, 0, 8), substr($h, 8, 4),
        substr($h, 12, 4), substr($h, 16, 4), substr($h, 20, 12));
}

echo "BASE = $base\n";
echo "মোড = " . ($isLocal ? 'লোকাল (পূর্ণ ফাংশনাল)' : 'লাইভ (কেবল অ-ধ্বংসাত্মক)') . "\n\n";

/* ---------------------------------------------- লোকাল: টেস্ট-অ্যাডমিন ---- */
$m = null;
$adminEmail = $email;
$adminPass = $pass;
$restoreInst = null;
$restoreSub = null;

if ($isLocal) {
    $m = @new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
    if ($m->connect_errno) {
        echo "লোকাল DB-তে connect ব্যর্থ: {$m->connect_error}\n";
        exit(2);
    }
    $m->set_charset('utf8mb4');
    $m->query("DELETE FROM users WHERE email = 'idc_admin_test@invalid.local'");
    $adminEmail = 'idc_admin_test@invalid.local';
    $adminPass  = 'Gate-' . bin2hex(random_bytes(6));
    $id = uuid();
    $hash = password_hash($adminPass, PASSWORD_DEFAULT);
    $st = $m->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                       VALUES (?, ?, ?, ?, ?, NOW())');
    $role = 'admin';
    $name = 'আইডি-কার্ড গেট অ্যাডমিন';
    $st->bind_param('sssss', $id, $adminEmail, $name, $role, $hash);
    $st->execute();
    $st->close();

    // সেটিং-এর আগের মান মনে রাখি (POST-পরীক্ষার পরে ফেরাতে)
    $st = $m->prepare('SELECT skey, svalue FROM app_settings WHERE skey IN (?, ?)');
    $k1 = 'institute_name';
    $k2 = 'institute_subtitle';
    $st->bind_param('ss', $k1, $k2);
    $st->execute();
    $rs = $st->get_result();
    while ($r = $rs->fetch_assoc()) {
        if ($r['skey'] === $k1) { $restoreInst = (string)$r['svalue']; }
        if ($r['skey'] === $k2) { $restoreSub = (string)$r['svalue']; }
    }
    $st->close();

    // কার্ডে দেখানোর জন্য একটি প্রকৃত ছাত্রের দাখিলা/নাম
    // পেজের ক্রম হুবহু (প্রথম ৬০০-এর ভেতরের একটি সারি — I4 যাচাইযোগ্য)
    $sample = $m->query("SELECT dakhila, stu_name FROM students
                          WHERE deleted_at IS NULL AND dakhila <> ''
                          ORDER BY (class_level IS NULL OR class_level = ''),
                                   CAST(class_level AS UNSIGNED), class_name,
                                   CAST(forik_no AS UNSIGNED), forik_no,
                                   CAST(dakhila AS UNSIGNED), dakhila
                          LIMIT 1")->fetch_assoc();
}

register_shutdown_function(static function () use (&$m, &$restoreInst, &$restoreSub): void {
    if ($m === null) { return; }
    $m->query("DELETE FROM users WHERE email = 'idc_admin_test@invalid.local'");
    foreach (['institute_name' => $restoreInst, 'institute_subtitle' => $restoreSub] as $k => $v) {
        if ($v === null) {
            $st = $m->prepare('DELETE FROM app_settings WHERE skey = ?');
        } else {
            $st = $m->prepare('INSERT INTO app_settings (skey, svalue) VALUES (?, ?)
                               ON DUPLICATE KEY UPDATE svalue = VALUES(svalue)');
        }
        if ($v === null) {
            $st->bind_param('s', $k);
        } else {
            $st->bind_param('ss', $k, $v);
        }
        $st->execute();
        $st->close();
    }
});

/* ------------------------------------------------------------ লগইন ---- */
$r = http("$base/admin/login.php");
$csrf = csrfOf($r['body']);
$gate('I0', 'লগইন পাতা + CSRF', $r['code'] === 200 && $csrf !== '',
    'http=' . $r['code'] . ($csrf !== '' ? ' csrf=পাওয়া গেছে' : ' csrf=নেই'));

$r = http("$base/admin/login.php", [
    'csrf' => $csrf, 'email' => $adminEmail, 'password' => $adminPass,
]);
$gate('I1', 'অ্যাডমিন লগইন (302 → index.php)',
    $r['code'] === 302 && c_has((string)parse_url($r['loc'], PHP_URL_PATH), 'index.php'),
    'http=' . $r['code'] . ' loc=' . $r['loc']);

if ($r['code'] !== 302) {
    echo "\nলগইন ব্যর্থ — বাকি গেট চলবে না।\n";
    exit($fails === 0 ? 0 : 1);
}

/* ---------------------------------------------------------- পেজ গেট ---- */
$r = http("$base/admin/id_cards.php");
$html = $r['body'];
$gate('I2', 'id_cards.php লগইন-অবস্থায় 200', $r['code'] === 200,
    'http=' . $r['code'] . ' bytes=' . strlen($html));

$hasGrid = c_has($html, 'class="idc-grid"');
$cardCount = preg_match_all('~class="idcard"~', $html);
$gate('I3', 'কার্ড-গ্রিড + কার্ড-মার্কআপ',
    $hasGrid && (($m === null) ? true : (($sample ?? null) !== null ? $cardCount > 0 : true)),
    'grid=' . ($hasGrid ? 'আছে' : 'নেই') . ' কার্ড=' . $cardCount);

if (($sample ?? null) !== null) {
    $gate('I4', 'কার্ডে প্রকৃত ছাত্রের দাখিলা/নাম',
        c_has($html, '>' . (string)$sample['dakhila'] . '<')
            && c_has($html, (string)$sample['stu_name']),
        'দাখিলা=' . $sample['dakhila']);
} else {
    $gate('I4', 'কার্ডে প্রকৃত ছাত্রের দাখিলা/নাম', false,
        'লোকালে কোনো ছাত্র নেই (টেস্ট-ডেটা দরকার)', true);
}

$gate('I5', 'নেভিগেশনে «আইডি কার্ড» লিংক',
    c_has($html, 'href="id_cards.php"'), 'nav=' . (c_has($html, 'href="id_cards.php"') ? 'আছে' : 'নেই'));

$gate('I6', 'প্রিন্ট CSS: @page A4 + ৫৪মিমি কার্ড',
    c_has($html, 'size: A4 portrait') && c_has($html, 'height: 54mm'),
    '@page=' . (c_has($html, 'size: A4 portrait') ? 'আছে' : 'নেই')
        . ' 54mm=' . (c_has($html, 'height: 54mm') ? 'আছে' : 'নেই'));

$gate('I7', 'CR80 প্রস্থ ৮৫.৬মিমি ঘোষিত',
    c_has($html, 'width: 85.6mm'), '85.6mm=' . (c_has($html, 'width: 85.6mm') ? 'আছে' : 'নেই'));

/* ------------------------------------ লোকাল-only: প্রতিষ্ঠান-নাম সেভ ---- */
if ($isLocal) {
    $csrf2 = csrfOf($html);
    $newName = 'গেট মাদ্রাসা ' . substr(bin2hex(random_bytes(3)), 0, 6);
    $r = http("$base/admin/id_cards.php", [
        'csrf' => $csrf2,
        'act' => 'save_inst',
        'inst_name' => $newName,
        'inst_sub' => 'গেট ঠিকানা',
    ]);
    $gate('I8', 'প্রতিষ্ঠান-নাম সেভ → 302',
        $r['code'] === 302, 'http=' . $r['code'] . ' loc=' . $r['loc']);

    $st = $m->prepare('SELECT svalue FROM app_settings WHERE skey = ? LIMIT 1');
    $k = 'institute_name';
    $st->bind_param('s', $k);
    $st->execute();
    $saved = (string)($st->get_result()->fetch_assoc()['svalue'] ?? '');
    $st->close();
    $gate('I8b', 'DB-তে institute_name বসেছে', $saved === $newName,
        'saved=' . ($saved === $newName ? 'মিলেছে' : 'মেলেনি'));

    $r = http("$base/admin/id_cards.php");
    $gate('I9', 'সেভ করা নাম কার্ড-হেডারে দেখায়',
        $r['code'] === 200 && c_has($r['body'], $newName),
        'http=' . $r['code']);
} else {
    $gate('I8', 'প্রতিষ্ঠান-নাম সেভ (লেখা)', false, 'লাইভে লেখা চালানো হয় না', true);
    $gate('I9', 'সেভ করা নাম কার্ডে দেখায়', false, 'লাইভে লেখা চালানো হয় না', true);
}

echo "\nফল: " . ($fails === 0 ? 'সব গেট পাস' : $fails . ' ব্যর্থ')
    . ($skips > 0 ? " ({$skips} SKIP)" : '') . "\n";
exit($fails === 0 ? 0 : 1);
