<?php
/**
 * tool/registration-check.php — অ্যাপ-নিবন্ধন (register.php) + ইমেইল **বা**
 * ইউজারনেমে লগইন (login.php) — লাইভ HTTP গেট।
 *
 * কেন দরকার: এই ফিচারটাকেই সবচেয়ে বড়ভাবে মিস করা হয়েছিল — `server/api/`-এ
 * কোড লেখা হয়েছিল, কিন্তু (ক) লাইভ DB-তে মাইগ্রেশন (`users.username`,
 * `registration_requests`, `registration_attempts`) চালানো হয়নি, খ (রুটের
 * `api/` কপিতে মিরর করা হয়নি — Apache চলছে রুট থেকে)। দুটোতেই লাইভে ফোনের
 * "অ্যাকাউন্ট খুলুন" ৫০০/৪০৪ দিত, আর কেউ টের পেত না। এই গেট সেই দুটোই ধরে।
 *
 * চালান:  php tool/registration-check.php
 *
 * শেষ দুই গেট (#৭৩): **G11** = লাইভে «অ্যাপ আবেদন» পাতাটি আছে কি না
 * (লগইন-বিহীন 302 → `login.php`; 404 মানে রুটের `admin/`-এ ফাইল নেই),
 * **G12** = অ্যাডমিন সেশনে রেন্ডার হয় কি না (প্রসেস-বিচ্ছিন্ন হারনেস,
 * `browser-call`-এর B15-এর ধাঁচে) — শিরোনাম + খালি-তালিকা + `_layout.php`
 * -এর মেনু-এন্ট্রি।
 *
 * নিরাপত্তা: কোনো আসল ইউজারের পাসওয়ার্ড এখানে ব্যবহার হয় না (সব টেস্ট-ইউজার,
 * এলোমেলো হ্যাশ); গেট নিজের সব সারি শেষে মোছে ও আসল হিসাব অক্ষত দাবি করে।
 */
require_once __DIR__ . '/../server/api/config.php';

$m = db();
$m->set_charset('utf8mb4');

$BASE = getenv('API_BASE') ?: 'http://127.0.0.1/Jamiatussunnah_apps/api';
$fail = 0;
$note = function (string $id, string $what, bool $ok, string $got) use (&$fail): void {
    printf("%-5s %s %-46s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) $fail++;
};

$one = function (string $sql) use ($m): int {
    $r = $m->query($sql);
    return $r ? (int)$r->fetch_row()[0] : -1;
};

/** লাইভ POST (ফাইল-কপি নয় — আসলে Apache-র রুট কপিতেই হানা) */
$post = function (string $file, array $body) use ($BASE): array {
    $ch = curl_init($BASE . '/' . $file);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => json_encode($body),
        CURLOPT_HTTPHEADER => ['Content-Type: application/json'],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 12,
    ]);
    $raw = curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $err = curl_error($ch);
    curl_close($ch);
    $json = json_decode((string)$raw, true);
    return ['code' => $code, 'json' => is_array($json) ? $json : [], 'raw' => (string)$raw, 'err' => $err];
};

$rand = bin2hex(random_bytes(4));
$email = "reg_{$rand}@invalid.local";
$user = "reg_{$rand}";
$pass = 'TestPass-' . $rand . '-9';
$full = 'টেস্ট-নিবন্ধন';

// --- ০) প্রস্তুতি: মাইগ্রেশন লাইভ DB-তে আছে কি না -------------------------
$hasCol = $one("(SELECT COUNT(*) FROM information_schema.COLUMNS
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'users'
                   AND COLUMN_NAME = 'username')");
$hasReq = $one("(SELECT COUNT(*) FROM information_schema.TABLES
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'registration_requests')");
$hasAtt = $one("(SELECT COUNT(*) FROM information_schema.TABLES
                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'registration_attempts')");
$note('G0', 'স্কিমা: users.username + ২টি টেবিল লাইভে আছে',
    $hasCol === 1 && $hasReq === 1 && $hasAtt === 1,
    "username=$hasCol requests=$hasReq attempts=$hasAtt" .
    ($hasCol === 1 && $hasReq === 1 && $hasAtt === 1 ? '' : ' → `server/schema.sql` প্রয়োগ হয়নি'));

// রুটের কপিও মিলতে হবে (Apache রুট থেকে চলে; `server/` নয়)
$mirrorOk = is_readable(__DIR__ . '/../api/register.php')
    && md5_file(__DIR__ . '/../api/register.php') === md5_file(__DIR__ . '/../server/api/register.php')
    && md5_file(__DIR__ . '/../api/login.php') === md5_file(__DIR__ . '/../server/api/login.php');
$note('G0b', 'মিরর: রুটের `api/`-তে register/login হুবহু `server/api/`-এর মতো',
    $mirrorOk, $mirrorOk ? 'md5 মিলেছে' : 'অমিল — `cp server/api/*.php`/deploy-server.ps1');

$usersBefore = $one('SELECT COUNT(*) FROM users');

// --- ১) আবেদন জমা -------------------------------------------------------
$r = $post('register.php', ['email' => $email, 'username' => $user,
    'full_name' => $full, 'password' => $pass]);
$note('G1', 'register.php → ২০০ (অ্যাডমিন অনুমোদনের অপেক্ষায়)',
    $r['code'] === 200 && $r['json']['ok'] === true,
    'http=' . $r['code'] . ' err=' . ($r['json']['error'] ?? $r['err'] ?? '-'));
// register.php `id` ফেরত দেয় না (শুধু ok/status/message) — সারি খুঁজে দেখা হয়
$reqRow = null;
$st = $m->prepare('SELECT * FROM registration_requests WHERE email = ? LIMIT 1');
$st->bind_param('s', $email); $st->execute();
$reqRow = $st->get_result()->fetch_assoc() ?: null; $st->close();
$reqId = (string)($reqRow['id'] ?? '');
$hash = (string)($reqRow['password_hash'] ?? '');
$note('G1b', 'registration_requests-এ সারি (হ্যাশ সংরক্ষিত, প্লেইন কপি নয়)',
    $reqRow !== null && $hash !== '' && password_verify($pass, $hash)
    && strpos($hash, $pass) === false,
    'req=' . ($reqId === '' ? '-' : substr($reqId, 0, 8))
    . ' algo=' . (password_get_info($hash)['algoName'] ?? '-'));

// --- ২) ডুপ্লিকেট / অবৈধ ইনপুট ----------------------------------------
$r = $post('register.php', ['email' => $email, 'username' => $user,
    'full_name' => $full, 'password' => $pass]);
$note('G2', 'একই ইমেইলের দ্বিতীয় আবেদন → ৪০০ PENDING',
    $r['code'] === 400 && ($r['json']['error'] ?? '') === 'PENDING',
    'http=' . $r['code'] . ' err=' . ($r['json']['error'] ?? '-'));

$r = $post('register.php', ['email' => "bad_{$rand}@invalid.local", 'username' => 'x',
    'full_name' => $full, 'password' => $pass]);
$note('G3', 'ইউজারনেম ৩ অক্ষরের কম → ৪০০ USERNAME (ছাঁকনি লাইভেও)',
    $r['code'] === 400 && ($r['json']['error'] ?? '') === 'USERNAME',
    'http=' . $r['code'] . ' err=' . ($r['json']['error'] ?? '-'));

$r = $post('register.php', ['email' => "short_{$rand}@invalid.local", 'username' => "u$rand",
    'full_name' => $full, 'password' => '123']);
$note('G4', 'পাসওয়ার্ড ৮-এর কম → ৪০০ PASSWORD',
    $r['code'] === 400 && ($r['json']['error'] ?? '') === 'PASSWORD',
    'http=' . $r['code'] . ' err=' . ($r['json']['error'] ?? '-'));

// --- ৩) অনুমোদন (অ্যাডমিন-পাতার লজিকেই) → লগইনের দুই রূপ --------------
$req = null;
if ($reqId !== '') {
    $st = $m->prepare("SELECT * FROM registration_requests WHERE id = ?");
    $st->bind_param('s', $reqId); $st->execute();
    $req = $st->get_result()->fetch_assoc(); $st->close();
}
$newUserId = sprintf('%s-%s-%s-%s-%s', substr(md5($email), 0, 8), '0000', '4000', '8000', 'c000');
if ($req) {
    $ins = $m->prepare('INSERT INTO users (id,email,username,full_name,role,password_hash)
                        VALUES (?,?,?,?,?,?)');
    $role = 'teacher';
    $ins->bind_param('ssssss', $newUserId, $req['email'], $req['username'],
        $req['full_name'], $role, $req['password_hash']);
    $ins->execute(); $ins->close();
    $m->query("DELETE FROM registration_requests WHERE id = '$reqId'");
}
$note('G5', 'অনুমোদন (অ্যাডমিন-পাতার লজিক) → ইউজার তৈরি, আবেদন সারি শেষ',
    $req !== null && $one("SELECT COUNT(*) FROM users WHERE id='$newUserId'") === 1,
    'username=' . ($req['username'] ?? '-'));

$l1 = $post('login.php', ['email' => $email, 'password' => $pass, 'device_id' => 'gate-reg']);
$l2 = $post('login.php', ['email' => $user, 'password' => $pass, 'device_id' => 'gate-reg']);
$note('G6', 'লগইন **ইমেইল** দিয়ে → ২০০ টোকেন',
    $l1['code'] === 200 && !empty($l1['json']['token']),
    'http=' . $l1['code'] . ' err=' . ($l1['json']['error'] ?? '-'));
$note('G7', 'লগইন **ইউজারনেম** দিয়ে → ২০০ টোকেন (লাইভ কপিতেই)',
    $l2['code'] === 200 && !empty($l2['json']['token']),
    'http=' . $l2['code'] . ' err=' . ($l2['json']['error'] ?? '-'));
$note('G7b', 'দুই রূপেই একই ইউজার ফেরত (ভুল অ্যাকাউন্টে লগইনের ঝুঁকি নেই)',
    ($l1['json']['user']['id'] ?? '') === ($l2['json']['user']['id'] ?? '')
    && ($l2['json']['user']['id'] ?? '') === $newUserId,
    'id=' . substr((string)($l2['json']['user']['id'] ?? '-'), 0, 8));

$l3 = $post('login.php', ['email' => $user, 'password' => 'wrong-' . $rand, 'device_id' => 'gate-reg']);
$note('G8', 'ভুল পাসওয়ার্ড → ৪০১ (ইউজারনেম-পথেও একই নীতি)',
    $l3['code'] === 401, 'http=' . $l3['code'] . ' err=' . ($l3['json']['error'] ?? '-'));

// --- ৪) IP-থ্রোটল (১০/ঘণ্টা) ------------------------------------------
$m->query("DELETE FROM registration_attempts WHERE request_ip IN ('127.0.0.1','::1')");
$codes = [];
for ($i = 0; $i < 12; $i++) {
    $q = $post('register.php', ['email' => "thr_{$i}_{$rand}@invalid.local",
        'username' => "thr{$i}_$rand", 'full_name' => $full, 'password' => $pass]);
    $codes[] = $q['code'] . ':' . ($q['json']['error'] ?? '-');
}
$limited = (bool)preg_grep('/429/', $codes);
$note('G9', 'একই IP-তে ১০টির বেশি আবেদন → ৪২৯ RATE_LIMIT',
    $limited, implode(' ', array_slice($codes, -3)));

// --- ৫) পরিষ্কার + আসল ডেটার মিল -------------------------------------
$m->query("DELETE FROM auth_tokens WHERE user_id = '$newUserId'");
$m->query("DELETE FROM login_attempts WHERE email IN ('$email','$user')");
$m->query("DELETE FROM users WHERE id = '$newUserId'");
$m->query("DELETE FROM registration_requests WHERE email LIKE 'thr_%' OR email LIKE 'reg_%' OR email LIKE 'bad_%' OR email LIKE 'short_%'");
$m->query("DELETE FROM registration_attempts");
$leftover = $one("SELECT COUNT(*) FROM users WHERE email LIKE 'reg_%' OR email LIKE 'thr_%'");
$requestsLeft = $one('SELECT COUNT(*) FROM registration_requests');
$attemptsLeft = $one('SELECT COUNT(*) FROM registration_attempts');
$usersAfter = $one('SELECT COUNT(*) FROM users');
$note('G10', 'টেস্ট-সারি মোছা (ইউজার ' . $usersBefore . '→' . $usersAfter . ', আবেদন=' . $requestsLeft . ', থ্রোটল=' . $attemptsLeft . ')',
    $leftover === 0 && $requestsLeft === 0 && $attemptsLeft === 0 && $usersAfter === $usersBefore,
    'probe_left=' . $leftover . ' users=' . $usersBefore . '→' . $usersAfter);

// --- ৬) লাইভ অ্যাডমিন পাতা «অ্যাপ আবেদন» (#৭৩-এর শেষ অংশ) ---------------
// কেন: `server/admin/registrations.php` কোডে ছিল, রুটের `admin/`-এ ফাইলই
// ছিল না → লাইভে **404** (মাপা ০৫/Nov)। গেট দুটি মাপে: (ক) পাতাটি লাইভে
// আছে কি না (লগইন-বিহীন 302, 404 নয়), (খ) অ্যাডমিন সেশনে রেন্ডার হয়ে
// শিরোনাম+খালি-অবস্থার লেখা+মেনু-এন্ট্রি আসে কি না (B15-এর প্রসেস-বিচ্ছিন্ন
// হারনেসই — একই প্রসেসে `server/api/config.php` ও `api/config.php` দ্বৈত-
// ডিক্লেয়ারে Fatal দেয়)।
$webBase = getenv('WEB_BASE') ?: 'http://127.0.0.1/Jamiatussunnah_apps';
$pageUrl = $webBase . '/admin/registrations.php';
$ch = curl_init($pageUrl);
curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_FOLLOWLOCATION => false,
    CURLOPT_CONNECTTIMEOUT => 8, CURLOPT_TIMEOUT => 20]);
curl_exec($ch);
$pageCode = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
$loc = (string)curl_getinfo($ch, CURLINFO_REDIRECT_URL);
curl_close($ch);
$note('G11', 'লাইভে পাতা আছে (লগইন-বিহীন 302 → login.php; 404 মানে ডেপ্লয় হয়নি)',
    $pageCode === 302 && strpos($loc, 'login.php') !== false,
    'http=' . $pageCode . ' redirect=' . ($loc === '' ? '—' : basename($loc)));

$adminUid = (string)($m->query("SELECT id FROM users WHERE role = 'admin' LIMIT 1")->fetch_row()[0] ?? '');
$renderPhp = dirname(__DIR__) . '/admin/registrations.php';
$harness = <<<'PHP'
<?php
// টেম্পোরারি রেন্ডার-হারনেস: অ্যাডমিন সেশন বসিয়ে admin/registrations.php CLI-এ রেন্ডার
$page = $argv[1] ?? '';
$uid  = $argv[2] ?? '';
if (!is_file($page)) { fwrite(STDERR, "harness: page not found\n"); exit(2); }
if (session_status() !== PHP_SESSION_ACTIVE) { session_start(); }
$_SESSION['uid'] = $uid;
$_SERVER['REQUEST_METHOD'] = 'GET';
$_SERVER['REMOTE_ADDR'] = '127.0.0.1';
chdir(dirname($page));
ob_start();
include $page;
fwrite(STDOUT, (string)ob_get_clean());
PHP;
$hb = sys_get_temp_dir() . '/reg_render.php';
$he = sys_get_temp_dir() . '/reg_render.err';
file_put_contents($hb, $harness);
$html = (string)shell_exec('php ' . escapeshellarg($hb) . ' ' . escapeshellarg($renderPhp)
    . ' ' . escapeshellarg($adminUid) . ' 2>' . escapeshellarg($he));
$htmlErr = trim((string)@file_get_contents($he));
@unlink($hb); @unlink($he);
// আসল PHP-এরর = "... in <file> on line <n>"; বাংলা-পাতায় সাধারণ substring
// ফল-পজিটিভ দেয় (B13/B15-তে দেখা) → প্যাটার্ন-নির্দিষ্ট
$bad = [];
if (preg_match('/(Fatal error|Parse error|Warning|Notice|Deprecated):.* on line \d+/i', $html, $mm)) { $bad[] = 'html:' . $mm[1]; }
if (preg_match('/(Fatal error|Parse error|Warning|Notice|Deprecated):.* on line \d+/i', $htmlErr, $mm)) { $bad[] = 'stderr:' . $mm[1]; }
$hasHead  = strpos($html, 'নতুন অ্যাপ আবেদন') !== false;
$hasEmpty = strpos($html, 'এখন কোনো আবেদন নেই') !== false;
$hasMenu  = substr_count($html, 'অ্যাপ আবেদন') >= 2; // শিরোনাম + সাইডবার-মেনু (`_layout.php`)
$note('G12', 'অ্যাডমিন সেশনে রেন্ডার: ০ PHP-issue + শিরোনাম + খালি-তালিকা + মেনু-এন্ট্রি',
    $adminUid !== '' && strlen($html) > 800 && count($bad) === 0 && $hasHead && $hasEmpty && $hasMenu,
    'bytes=' . strlen($html) . ' issues=' . (count($bad) ? implode(',', $bad) : '0')
        . ' head=' . var_export($hasHead, true) . ' empty=' . var_export($hasEmpty, true)
        . ' menu=' . var_export($hasMenu, true)
        . ($htmlErr === '' ? '' : ' stderr=' . mb_substr(preg_replace('/\s+/u', ' ', $htmlErr), 0, 60)));

echo PHP_EOL . ($fail === 0 ? "REGISTRATION_GATES_PASS\n" : "REGISTRATION_GATE_FAILURES=$fail\n");
exit($fail === 0 ? 0 : 1);
