<?php
/**
 * tool/token-revoke-check.php — F3-র গেট: অ্যাডমিন প্যানেল থেকে **ফোন-ধরে**
 * অ্যাপ-সেশন বাতিল করা আসলই কাজ করে কি না (HTTP + সেশন + CSRF দিয়ে)।
 *
 *   php tool/token-revoke-check.php
 *   BASE=https://192.168.100.119/Jamiatussunnah_apps php tool/token-revoke-check.php
 *
 * যাচাই: (K১) সাময়িক admin+teacher তৈরি (argon2id) · (K২) দুই ভিন্ন device_id-তে
 * লগইন → ২টি সেশন · (K৩) revoke_token ঠিক **একটি** সারি মোছে · (K৪) মোছা টোকেন
 * ৪০১, বাকি টোকেন চলতে থাকে · (K৫) revoke_all দুটোই মোছে · (K৬) CSRF-বিহীন
 * POST → ৪০০ · (K৭) সব সাময়িক ডেটা মোছা — আসল ইউজার/টোকেনসংখ্যা ফিরে আসে।
 *
 * ⚠️ কোনো আসল অ্যাকাউন্ট/টোকেন ছোঁয়া হয় না; সব লেখা `f3_*@invalid.local`-এ।
 */
require __DIR__ . '/../server/api/config.php';

$base = getenv('BASE') ?: 'https://127.0.0.1/Jamiatussunnah_apps';
$ca   = is_file(__DIR__ . '/lan-tls/dakhila-lan-ca.crt') ? __DIR__ . '/lan-tls/dakhila-lan-ca.crt' : null;

$fails = 0;
function gate(string $id, string $what, bool $ok, string $got): void
{
    global $fails;
    printf("%-4s %s %s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) { $fails++; }
}
function http(string $url, ?string $rawBody = null, array $headers = [], array $curlOpts = []): array
{
    global $ca;   // ফাংশনে গ্লোবাল আসে না — CA না-পেলে verify বন্ধ হয়ে যেত
    $ch = curl_init($url);
    $opts = [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_CONNECTTIMEOUT => 8,
        CURLOPT_TIMEOUT        => 20,
        CURLOPT_HEADER         => true,
        CURLOPT_FOLLOWLOCATION => false,
        CURLOPT_SSL_VERIFYPEER => $ca !== null,
        CURLOPT_SSL_VERIFYHOST => $ca !== null ? 2 : 0,
    ];
    if ($ca !== null) { $opts[CURLOPT_CAINFO] = $ca; }
    foreach ($curlOpts as $k => $v) { $opts[$k] = $v; }
    curl_setopt_array($ch, $opts);
    if ($rawBody !== null) {
        curl_setopt($ch, CURLOPT_POST, true);
        curl_setopt($ch, CURLOPT_POSTFIELDS, $rawBody);
    }
    if ($headers) { curl_setopt($ch, CURLOPT_HTTPHEADER, $headers); }
    $raw = (string)curl_exec($ch);
    $err = curl_error($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $hs = (int)curl_getinfo($ch, CURLINFO_HEADER_SIZE);
    curl_close($ch);
    return ['code' => $code, 'body' => substr($raw, $hs), 'headers' => substr($raw, 0, $hs), 'err' => $err];
}
function jsonPost(string $url, array $j, array $extra = []): array
{
    return http($url, json_encode($j), ['Content-Type: application/json'], $extra);
}

$usersBefore = (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'];
$tokensBefore = (int)db()->query('SELECT COUNT(*) c FROM auth_tokens')->fetch_assoc()['c'];

// ---- K1: সাময়িক অ্যাকাউন্ট দুটি ----
$adminEmail = 'f3_admin_test@invalid.local';
$teachEmail = 'f3_teacher_test@invalid.local';
$adminPass  = bin2hex(random_bytes(6));
$teachPass  = bin2hex(random_bytes(6));
db()->query("DELETE FROM auth_tokens WHERE user_id IN (SELECT id FROM users WHERE email LIKE 'f3\\_%_test@invalid.local')");
db()->query("DELETE FROM login_attempts WHERE email LIKE 'f3\\_%_test@invalid.local'");
db()->query("DELETE FROM users WHERE email LIKE 'f3\\_%_test@invalid.local'");
foreach ([[$adminEmail, 'admin'], [$teachEmail, 'teacher']] as [$em, $role]) {
    $p = pw_store($role === 'admin' ? $adminPass : $teachPass);
    $id = uuid4();
    $st = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash) VALUES (?, ?, ?, ?, ?)');
    $name = $role === 'admin' ? 'F3 পরীক্ষা admin' : 'F3 পরীক্ষা শিক্ষক';
    $st->bind_param('sssss', $id, $em, $name, $role, $p['hash']);
    $st->execute();
}
$teachId = (string)db()->query("SELECT id FROM users WHERE email = '" . db()->real_escape_string($teachEmail) . "'")->fetch_assoc()['id'];
gate('K1', 'সাময়িক admin+teacher তৈরি (argon2id)', $teachId !== '' && pw_algo_of((string)db()->query("SELECT password_hash FROM users WHERE email='" . db()->real_escape_string($teachEmail) . "'")->fetch_assoc()['password_hash']) === 'argon2id',
    'teacher=' . substr($teachId, 0, 8) . '… users=' . (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c']);

// ---- K2: দুই ফোনের লগইন ----
$tokA = jsonPost($base . '/api/login.php', ['email' => $teachEmail, 'password' => $teachPass, 'device_id' => 'f3-device-alpha']);
$tokB = jsonPost($base . '/api/login.php', ['email' => $teachEmail, 'password' => $teachPass, 'device_id' => 'f3-device-beta']);
$jA = json_decode($tokA['body'], true); $jB = json_decode($tokB['body'], true);
$A = (string)($jA['token'] ?? ''); $B = (string)($jB['token'] ?? '');
$active = (int)db()->query("SELECT COUNT(*) c FROM auth_tokens WHERE user_id='" . db()->real_escape_string($teachId) . "'")->fetch_assoc()['c'];
gate('K2', 'দুই device_id-তে লগইন → ২টি সেশন', $A !== '' && $B !== '' && $active === 2,
    'http=' . $tokA['code'] . '/' . $tokB['code'] . ' rows=' . $active);

// ---- admin সেশন (সেশন-কুকি + CSRF) ----
$jar = __DIR__ . '/.f3-cookies.txt';
@unlink($jar);
$g = http($base . '/admin/login.php', null, [], [CURLOPT_COOKIEJAR => $jar, CURLOPT_COOKIEFILE => $jar]);
if (!preg_match('/name="csrf" value="([^"]+)"/', $g['body'], $m)) {
    gate('K2b', 'admin লগইন পেজ', false, 'csrf নেই (http=' . $g['code'] . ' err=' . $g['err'] . ')');
    echo PHP_EOL . 'GATE_FAILURES=' . $fails . PHP_EOL;
    exit(1);
}
$p = http($base . '/admin/login.php', http_build_query(['csrf' => $m[1], 'email' => $adminEmail, 'password' => $adminPass]),
    ['Content-Type: application/x-www-form-urlencoded'],
    [CURLOPT_COOKIEJAR => $jar, CURLOPT_COOKIEFILE => $jar]);
gate('K2b', 'পরীক্ষার admin ফর্ম-লগইন', $p['code'] === 302, 'post=' . $p['code'] . ' err=' . $p['err']);

function adminPost(string $base, string $jar, array $fields): array
{
    $page = http($base . '/admin/users.php', null, [], [CURLOPT_COOKIEFILE => $jar]);
    if (!preg_match('/name="csrf" value="([^"]+)"/', $page['body'], $m)) {
        return ['code' => 0, 'body' => 'NO_CSRF http=' . $page['code'], 'headers' => '', 'err' => ''];
    }
    $fields['csrf'] = $m[1];
    return http($base . '/admin/users.php', http_build_query($fields),
        ['Content-Type: application/x-www-form-urlencoded'],
        [CURLOPT_COOKIEJAR => $jar, CURLOPT_COOKIEFILE => $jar]);
}

// ---- K6 আগে: CSRF-বিহীন POST গ্রহণযোগ্য নয় ----
$noCsrf = http($base . '/admin/users.php', http_build_query(['action' => 'revoke_all', 'uid' => $teachId]),
    ['Content-Type: application/x-www-form-urlencoded'], [CURLOPT_COOKIEFILE => $jar]);
$stillBoth = (int)db()->query("SELECT COUNT(*) c FROM auth_tokens WHERE user_id='" . db()->real_escape_string($teachId) . "'")->fetch_assoc()['c'];
gate('K6', 'CSRF-বিহীন POST → ৪০০ এবং টোকেন অক্ষত', $noCsrf['code'] === 400 && $stillBoth === 2,
    'http=' . $noCsrf['code'] . ' rows=' . $stillBoth);

// ---- K3 + K4: একটি ফোন বাতিল ----
$r = adminPost($base, $jar, ['action' => 'revoke_token', 'uid' => $teachId, 'device_id' => 'f3-device-alpha', 'token_prefix' => '']);
$left = db()->query("SELECT device_id FROM auth_tokens WHERE user_id='" . db()->real_escape_string($teachId) . "'")->fetch_all(MYSQLI_ASSOC);
$only = count($left) === 1 ? (string)$left[0]['device_id'] : ('rows=' . count($left));
gate('K3', 'revoke_token → ঠিক একটি সারি মোছে', $r['code'] === 302 && count($left) === 1,
    'post=' . $r['code'] . ' বাকি=' . $only);

$pull = '/api/messages_pull.php?since_seq=999999999';  // টোকেন-বাধ্যতামূলক, পেলোড ছোট
$withA = http($base . $pull, null, ['Authorization: Bearer ' . $A]);
$withB = http($base . $pull, null, ['Authorization: Bearer ' . $B]);
gate('K4', 'মোছা টোকেন ৪০১, বাকি টোকেন চলতে থাকে',
    $withA['code'] === 401 && $withB['code'] === 200,
    'alpha=' . $withA['code'] . ' beta=' . $withB['code']);

// ---- K5: সব বাতিল ----
$r2 = adminPost($base, $jar, ['action' => 'revoke_all', 'uid' => $teachId, 'device_id' => '', 'token_prefix' => '']);
$leftB = (int)db()->query("SELECT COUNT(*) c FROM auth_tokens WHERE user_id='" . db()->real_escape_string($teachId) . "'")->fetch_assoc()['c'];
$withB2 = http($base . $pull, null, ['Authorization: Bearer ' . $B]);
gate('K5', 'revoke_all → সব সেশন শেষ, পুরোনো টোকেন ৪০১', $r2['code'] === 302 && $leftB === 0 && $withB2['code'] === 401,
    'post=' . $r2['code'] . ' rows=' . $leftB . ' beta=' . $withB2['code']);

// ---- K7: পরিষ্কার ----
db()->query("DELETE FROM auth_tokens WHERE user_id IN (SELECT id FROM users WHERE email LIKE 'f3\\_%_test@invalid.local')");
db()->query("DELETE FROM login_attempts WHERE email LIKE 'f3\\_%_test@invalid.local'");
db()->query("DELETE FROM users WHERE email LIKE 'f3\\_%_test@invalid.local'");
@unlink($jar);
$usersAfter = (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'];
$tokensAfter = (int)db()->query('SELECT COUNT(*) c FROM auth_tokens')->fetch_assoc()['c'];
gate('K7', 'সাময়িক ডেটা মোছা — আসল হিসাব অক্ষত',
    $usersAfter === $usersBefore && $tokensAfter === $tokensBefore,
    'users=' . $usersBefore . '→' . $usersAfter . ' tokens=' . $tokensBefore . '→' . $tokensAfter);

echo PHP_EOL . ($fails === 0 ? 'TOKEN_REVOKE_GATES_PASS' : 'TOKEN_REVOKE_GATE_FAILURES=' . $fails) . PHP_EOL;
exit($fails === 0 ? 0 : 1);
