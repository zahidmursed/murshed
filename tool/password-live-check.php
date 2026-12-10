<?php
/**
 * tool/password-live-check.php — F2-র লাইভ গেট (ওয়েব-পথ দিয়ে, CLI-র pw_check নয়)।
 *
 * প্রত্যেকটি দাবি আসল Apache/PHP-এর ভেতর দিয়ে মাপা হয়:
 *   G1 HTTPS + আমাদের LAN CA-তে চেইন ভেরিফাই (insecure flag নেই)
 *   G2 সব ইউজারের লগইন `api/login.php`-এ সফল (হ্যাশ = argon2id, প্লেইন কপি
 *      কেবল এখানে পরীক্ষার জন্য পড়া হয় — কিছুই প্রিন্ট হয় না)
 *   G3 ভুল পাসওয়ার্ড → ৪০১ (অথচ প্লাইন কপি-তুলনার পুরোনো ফাঁক ফিরে আসেনি)
 *   G4 অ্যাডমিন প্যানেলের ফর্ম-লগইন (সেশন + CSRF) ৩০২ → index.php
 *   G5 DB-তে সবার হ্যাশ $argon2id$ এবং memory_cost=৬৪ MiB
 *   G6 থ্রোটল-রো (login_attempts) ও টেস্ট-টোকেন পরিষ্কার — আসল সেশন অক্ষত
 *
 *   php tool/password-live-check.php
 *   BASE=https://192.168.100.119/Jamiatussunnah_apps php tool/password-live-check.php
 *
 * ⚠️ ব্যর্থ গেট থাকলে `--scrub` ধরবেন না (প্লেইন কপি ততক্ষণ রোলব্যাক-দরজা)।
 */
require __DIR__ . '/../server/api/config.php';

$base = getenv('BASE') ?: 'https://192.168.100.119/Jamiatussunnah_apps';
$ca   = __DIR__ . '/lan-tls/dakhila-lan-ca.crt';
$dev  = 'password-live-check';
$ipLocal = '127.0.0.1';   // এই চেক নিজেই সার্ভারে POST করে → REMOTE_ADDR এটিই

$fails = 0;
$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails) {
    printf("%-4s %s %s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) { $fails++; }
};

function req(string $url, ?array $json = null, array $opts = []): array
{
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_CONNECTTIMEOUT => 8,
        CURLOPT_TIMEOUT        => 20,
        CURLOPT_HEADER         => true,
        CURLOPT_SSL_VERIFYPEER => true,
        CURLOPT_SSL_VERIFYHOST => 2,
    ]);
    foreach ($opts as $k => $v) { curl_setopt($ch, $k, $v); }
    if ($json !== null) {
        curl_setopt($ch, CURLOPT_POST, true);
        curl_setopt($ch, CURLOPT_HTTPHEADER, ['Content-Type: application/json']);
        curl_setopt($ch, CURLOPT_POSTFIELDS, json_encode($json));
    }
    $raw = curl_exec($ch);
    $err = curl_error($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $hsize = (int)curl_getinfo($ch, CURLINFO_HEADER_SIZE);
    curl_close($ch);
    $headers = is_string($raw) ? substr($raw, 0, $hsize) : '';
    $body = is_string($raw) ? substr($raw, $hsize) : '';
    return ['code' => $code, 'body' => (string)$body, 'headers' => (string)$headers, 'err' => $err];
}

echo 'base=' . $base . PHP_EOL;

// ---- G1: HTTPS + CA verification ----
if (!is_file($ca)) {
    $gate('G1', 'CA ফাইল', false, 'নেই: ' . $ca . ' (tool/lan-tls)');
} else {
    $r = req($base . '/api/ping.php', null, [CURLOPT_CAINFO => $ca]);
    $j = json_decode($r['body'], true);
    $gate('G1', 'HTTPS চেইন ভেরিফাই (CA, insecure নয়)',
        $r['code'] === 200 && ($j['ok'] ?? false) === true,
        'http=' . $r['code'] . ($r['err'] !== '' ? ' err=' . $r['err'] : ' body=' . substr($r['body'], 0, 40)));
}

// ---- G2 + G3: REST login, ঠিক ও ভুল ----
// P0-র পর `password_plain` কলাম নেই — থাকলে পড়ি, না-থাকলে শুধু হ্যাশ-পথ।
$hasPlainCol = false;
try {
    $sc = db()->query("SHOW COLUMNS FROM users LIKE 'password_plain'");
    $hasPlainCol = $sc !== false && $sc->num_rows > 0;
} catch (Throwable $e) {}
$rows = db()->query('SELECT id, email, role, password_hash'
    . ($hasPlainCol ? ', password_plain' : '') . ' FROM users')->fetch_all(MYSQLI_ASSOC);
$okUsers = 0;
foreach ($rows as $u) {
    $plain = (string)($u['password_plain'] ?? '');
    if ($plain === '') {
        printf("G2  SKIP %-30s (প্লেইন কপি নেই — পরীক্ষা অসম্ভব)" . PHP_EOL, $u['email']);
        continue;
    }
    $r = req($base . '/api/login.php',
        ['email' => $u['email'], 'password' => $plain, 'device_id' => $dev],
        [CURLOPT_CAINFO => $ca]);
    $j = json_decode($r['body'], true);
    $good = $r['code'] === 200 && !empty($j['ok']) && !empty($j['token']);
    if ($good) { $okUsers++; }
    printf("G2  %s %-30s role=%-7s http=%d token=%s algo=%s" . PHP_EOL,
        $good ? 'PASS' : 'FAIL', $u['email'], $u['role'], $r['code'],
        $good ? 'yes' : 'no', pw_algo_of((string)$u['password_hash']));
    if (!$good) { $fails++; }
}
// স্ক্রাবের পর কোনো সারিতেই প্লেইন কপি থাকে না - সেটিই F২-র লক্ষ্য, তাই দাবি
// দুই অবস্থায় ভিন্ন: (ক) প্লেইন থাকলে সেসব সারির লগইন মাপা, (খ) না-থাকলে
// "প্লেইন নেই + সব হ্যাশ পাঠযোগ্য"।
$withPlain = 0;
foreach ($rows as $u) { if ((string)($u['password_plain'] ?? '') !== '') { $withPlain++; } }
$hashOk = 0;
foreach ($rows as $u) {
    $a = pw_algo_of((string)$u['password_hash']);
    if ($a === 'argon2id' || $a === 'argon2i' || $a === 'bcrypt') { $hashOk++; }
}
$gate('G2', $withPlain > 0 ? 'যে সারিগুলোতে প্লেইন কপি আছে - সব লগইন হয়'
                           : 'প্লেইন কপি নেই (স্ক্রাবড) - সব হ্যাশ পাঠযোগ্য',
    $withPlain > 0 ? ($okUsers === $withPlain) : ($withPlain === 0 && $hashOk === count($rows)),
    'plain_rows=' . $withPlain . ' login_pass=' . $okUsers . ' hashes_ok=' . $hashOk . '/' . count($rows));

// ---- G2b: স্ক্রাবের পর প্লেইন কপি থাকে না → তখন সাময়িক অ্যাকাউন্টে মাপা হয় ----
// সাময়িক অ্যাকাউন্ট দিয়ে আসল লগইন-পথ মাপা (স্ক্রাব-নিরপেক্ষ প্রমাণ)
if (true) {
    $tmpEmail = 'f2_probe_test@invalid.local';
    $tmpPass  = bin2hex(random_bytes(8));
    db()->query("DELETE FROM auth_tokens WHERE user_id IN (SELECT id FROM users WHERE email='" . db()->real_escape_string($tmpEmail) . "')");
    db()->query("DELETE FROM users WHERE email='" . db()->real_escape_string($tmpEmail) . "'");
    $p = pw_store($tmpPass);
    $tid = uuid4();
    $ins = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash) VALUES (?, ?, ?, ?, ?)');
    $nm = 'F2 প্রোব';
    $tmpRole = 'teacher';
    $tmpHash = (string)$p['hash'];
    $ins->bind_param('sssss', $tid, $tmpEmail, $nm, $tmpRole, $tmpHash);
    $ins->execute();
    $good = req($base . '/api/login.php',
        ['email' => $tmpEmail, 'password' => $tmpPass, 'device_id' => $dev], [CURLOPT_CAINFO => $ca]);
    $wrong = req($base . '/api/login.php',
        ['email' => $tmpEmail, 'password' => $tmpPass . 'x', 'device_id' => $dev], [CURLOPT_CAINFO => $ca]);
    $gj = json_decode($good['body'], true);
    $okTmp = $good['code'] === 200 && !empty($gj['ok']) && !empty($gj['token']) && $wrong['code'] === 401;
    $gate('G2b', 'পোস্ট-স্ক্রাব মোড: সাময়িক অ্যাকাউন্টের লগইন (প্লেইন কপি ছাড়াই)',
        $okTmp, 'good=' . $good['code'] . ' wrong=' . $wrong['code']
        . ' algo=' . pw_algo_of((string)db()->query("SELECT password_hash FROM users WHERE id='" . db()->real_escape_string($tid) . "'")->fetch_assoc()['password_hash']));
    db()->query("DELETE FROM auth_tokens WHERE user_id='" . db()->real_escape_string($tid) . "'");
    db()->query("DELETE FROM login_attempts WHERE email='" . db()->real_escape_string($tmpEmail) . "'");
    db()->query("DELETE FROM users WHERE id='" . db()->real_escape_string($tid) . "'");
}

$sample = null;
foreach ($rows as $u) { if ((string)($u['password_plain'] ?? '') !== '') { $sample = $u; break; } }
if ($sample === null) {
    echo 'G3   N/A  প্লেইন কপি নেই - ভুল-পাসওয়ার্ড ৪০১ G2b-তেই মাপা হয়েছে' . PHP_EOL;
} else {
    $bad = req($base . '/api/login.php',
        ['email' => $sample['email'], 'password' => ((string)$sample['password_plain']) . '-wrong-', 'device_id' => $dev],
        [CURLOPT_CAINFO => $ca]);
    $bj = json_decode($bad['body'], true);
    $gate('G3', 'ভুল পাসওয়ার্ড - ৪০১ (প্লেইন-তুলনার ফাঁক নেই)',
        $bad['code'] === 401 && ($bj['error'] ?? '') !== '',
        'http=' . $bad['code'] . ' error=' . json_encode($bj['error'] ?? null));
}

// ---- G4: অ্যাডমিন প্যানেলের ফর্ম লগইন (সেশন + CSRF) ----
// স্ক্রাবের পর আসল admin-এর পাসওয়ার্ড আর জানা যায় না (সেটিই F২-র উদ্দেশ্য),
// তাই সাময়িক admin তৈরি করে একই ফর্ম-পথ মাপা হয়।
$tmpAdminEmail = 'f2_admin_probe@invalid.local';
$tmpAdminPass  = bin2hex(random_bytes(8));
db()->query("DELETE FROM auth_tokens WHERE user_id IN (SELECT id FROM users WHERE email='" . db()->real_escape_string($tmpAdminEmail) . "')");
db()->query("DELETE FROM users WHERE email='" . db()->real_escape_string($tmpAdminEmail) . "'");
$ap = pw_store($tmpAdminPass);
$aid = uuid4();
$ains = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash) VALUES (?, ?, ?, ?, ?)');
$aName = 'F2 প্রোব admin'; $aRole = 'admin'; $aHash = (string)$ap['hash'];
$ains->bind_param('sssss', $aid, $tmpAdminEmail, $aName, $aRole, $aHash);
$ains->execute();
$jar = __DIR__ . '/.pwlive-cookies.txt';
@unlink($jar);
$g = req($base . '/admin/login.php', null, [CURLOPT_CAINFO => $ca, CURLOPT_COOKIEJAR => $jar]);
if (preg_match('/name="csrf" value="([^"]+)"/', $g['body'], $m)) {
    $post = req($base . '/admin/login.php', null, [
        CURLOPT_CAINFO     => $ca,
        CURLOPT_COOKIEJAR  => $jar,
        CURLOPT_COOKIEFILE => $jar,
        CURLOPT_POST       => true,
        CURLOPT_FOLLOWLOCATION => false,
        CURLOPT_HTTPHEADER => ['Content-Type: application/x-www-form-urlencoded'],
        CURLOPT_POSTFIELDS => http_build_query([
            'csrf' => $m[1], 'email' => $tmpAdminEmail, 'password' => $tmpAdminPass,
        ]),
    ]);
    $loc = preg_match('/^Location:\s*(\S+)/mi', $post['headers'], $l) ? $l[1] : '';
    $home = req($base . '/admin/index.php', null, [CURLOPT_CAINFO => $ca, CURLOPT_COOKIEFILE => $jar]);
    // পাসওয়ার্ড বদলানোর ফর্মও একই সেশনে চলে (F2-এর পর "একই পাসওয়ার্ড" ধরা হ্যাশ-ভিত্তিক)
    $gate('G4', 'অ্যাডমিন ফর্ম-লগইন (সেশন+CSRF, প্লেইন কপি ছাড়া)',
        $post['code'] === 302 && stripos($loc, 'index.php') !== false && $home['code'] === 200,
        'post=' . $post['code'] . ' location=' . ($loc ?: '-') . ' index=' . $home['code']);
} else {
    $gate('G4', 'অ্যাডমিন ফর্ম-লগইন', false, 'csrf টোকেন পাওয়া যায়নি (get=' . $g['code'] . ')');
}
db()->query("DELETE FROM auth_tokens WHERE user_id='" . db()->real_escape_string($aid) . "'");
db()->query("DELETE FROM login_attempts WHERE email='" . db()->real_escape_string($tmpAdminEmail) . "'");
db()->query("DELETE FROM users WHERE id='" . db()->real_escape_string($aid) . "'");
@unlink($jar);

// ---- G5: আসল অ্যাকাউন্টের সব হ্যাশ argon2id + প্যারামিটার ----
// গেট-সিড করা সাময়িক প্রোব (`@invalid.local` — chat/registration/throttle সব) বাদ —
// সেগুলো মোছার আগেই এই চেক চলতে পারে (গেট-ক্রম ভাঙলে যেন মিথ্যা-লাল না আসে)।
$isReal = "email NOT LIKE '%@invalid.local'";
$stats = [];
foreach (db()->query('SELECT password_hash FROM users')->fetch_all(MYSQLI_ASSOC) as $h) {
    $stats[pw_algo_of((string)$h['password_hash'])] = true;
}
$all = db()->query("SELECT COUNT(*) c FROM users WHERE password_hash LIKE '\$argon2id\$%' AND $isReal")->fetch_assoc()['c'];
$total = (int)db()->query("SELECT COUNT(*) c FROM users WHERE $isReal")->fetch_assoc()['c'];
$probes = (int)db()->query("SELECT COUNT(*) c FROM users WHERE NOT $isReal")->fetch_assoc()['c'];
$one = db()->query("SELECT password_hash FROM users WHERE $isReal LIMIT 1")->fetch_assoc()['password_hash'];
$gate('G5', 'আসল অ্যাকাউন্টের সব হ্যাশ argon2id (m=৬৪MiB টাইপ)',
    (int)$all === $total && strpos((string)$one, 'm=65536') !== false,
    'argon2id=' . $all . '/' . $total . ' প্রোব=' . $probes . ' sample=' . substr((string)$one, 0, 23) . '…');

// ---- G6: পরিষ্কার (টেস্ট-টোকেন + এই চেকের ব্যর্থ-লগ) ----
$st = db()->prepare("DELETE FROM auth_tokens WHERE device_id = ?");
$st->bind_param('s', $dev);
$st->execute();
$cst = db()->prepare('SELECT COUNT(*) c FROM auth_tokens WHERE device_id = ?');
$cst->bind_param('s', $dev);
$cst->execute();
$tokLeft = (int)$cst->get_result()->fetch_assoc()['c'];
$cst->close();
$st->close();
// G3-এর ইচ্ছাকৃত ব্যর্থ লগইন থ্রোটল-টেবিলে যায় — সেটিও মোছা (ব্যবহারকারীর
// আসল লগইন যেন ১২৭.০.০.১ bucket-এ আটকে না যায়)
$cl = db()->prepare('DELETE FROM login_attempts WHERE email = ? AND ip = ?');
$g3Email = (string)($sample['email'] ?? '');
$cl->bind_param('ss', $g3Email, $ipLocal);
$cl->execute();
$cl->close();
$attempts = (int)db()->query('SELECT COUNT(*) c FROM login_attempts')->fetch_assoc()['c'];
$gate('G6', 'টেস্ট-টোকেন মোছা (আসল সেশন অক্ষত)', $tokLeft === 0,
    'test_tokens_left=' . $tokLeft . ' login_attempts_rows=' . $attempts
    . ' (আসল টোকেন=' . (int)db()->query('SELECT COUNT(*) c FROM auth_tokens')->fetch_assoc()['c'] . ')');

echo PHP_EOL . ($fails === 0 ? 'PASSWORD_GATES_PASS' : 'PASSWORD_GATE_FAILURES=' . $fails) . PHP_EOL;
echo $fails === 0
    ? 'পরবর্তী: প্লেইন কপি নিঃশেষ ও কলাম ড্রপ করতে `php tool/password-migrate-argon2.php --verify --drop-column`' . PHP_EOL
    : '--scrub/--drop-column এখন ধরবেন না — আগে গেট পাস করান।' . PHP_EOL;
exit($fails === 0 ? 0 : 1);
