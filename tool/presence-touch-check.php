<?php
/**
 * tool/presence-touch-check.php — P২.৩ গেট: **ws-কানেক্টেই** `auth_tokens.last_seen_at`
 * তাজা হয় কি না (কোনো REST অনুরোধ ছাড়াই), আর presence-নীতি `/health`-এ দেখা যায় কি না।
 *
 *   php tool/presence-touch-check.php
 *   WS=ws://127.0.0.1:8090/ php tool/presence-touch-check.php
 *
 * কেন দরকার: `_chat_lib.php`-এর "অনলাইন" হিউরিস্টিক `last_seen_at`-এর ৫ মিনিটের
 * জানালা দেখে, কিন্তু সেটি আগে স্পর্শ হতো শুধু REST কলে (`config.php:101`)। ট্যাবে
 * বসে থাকা ফোন HTTP-কল না-করলে "অফলাইন" দেখাত — এখন Node সার্ভার auth/৬০ সে./
 * ডিসকানেক্টে `api/ws_touch.php` ডাকে।
 *
 * সব লেখা সাময়িক `presence_*@invalid.local` সারিতে, শেষে মুছে যায়।
 */
require __DIR__ . '/../server/api/config.php';

$ws   = getenv('WS') ?: 'ws://127.0.0.1:8090/';
$node = 'node';
$client = __DIR__ . '/realtime-server/ws-touch-client.js';

$fails = 0;
$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    printf("%-4s %s %s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) $fails++;
};

$email = 'presence_probe_test@invalid.local';
$token = 'TOUCHTEST' . substr(bin2hex(random_bytes(16)), 0, 24);

// P০ — আগের অবশিষ্টাংশ মুছে পরিষ্কার শুরু
function cleanup(mysqli $db, string $email): void {
    $db->query("DELETE FROM auth_tokens WHERE token IN (SELECT t.token FROM (SELECT token FROM auth_tokens WHERE user_id IN (SELECT id FROM users WHERE email='"
        . $db->real_escape_string($email) . "')) t)");
    $db->query("DELETE FROM auth_tokens WHERE user_id IN (SELECT id FROM users WHERE email='" . $db->real_escape_string($email) . "')");
    $db->query("DELETE FROM users WHERE email='" . $db->real_escape_string($email) . "'");
}
cleanup(db(), $email);

$uid  = uuid4();
$p    = pw_store(bin2hex(random_bytes(8)));
$st   = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash) VALUES (?, ?, ?, ?, ?)');
$name = 'Presence প্রোব';
$role = 'teacher';
$st->bind_param('sssss', $uid, $email, $name, $role, $p['hash']);
$okIns = $st->execute();
$st->close();
$tk = db()->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, last_seen_at, expires_at)
                     VALUES (?, ?, ?, NOW(), DATE_SUB(NOW(), INTERVAL 30 MINUTE), DATE_ADD(NOW(), INTERVAL 1 DAY))');
$dev = 'presence-probe';
$tk->bind_param('sss', $token, $uid, $dev);
$okTok = $tk->execute();
$tk->close();

$old = db()->query("SELECT last_seen_at FROM auth_tokens WHERE token='" . db()->real_escape_string($token) . "'")->fetch_assoc();
$gate('P1', 'সাময়িক ইউজার + টোকেন (last_seen ৩০ মিনিট পিছিয়ে)', $okIns && $okTok && !empty($old['last_seen_at']),
    'last_seen=' . ($old['last_seen_at'] ?? '-'));

$before = strtotime((string)$old['last_seen_at']);

// P২ — ws কানেক্ট (কোনো REST কল নেই)
$cmd = sprintf('%s %s %s %s 2>&1', escapeshellarg($node), escapeshellarg($client),
    escapeshellarg($ws), escapeshellarg($token));
$out = shell_exec($cmd);
$out = trim((string)$out);
$gate('P2', 'ws হ্যান্ডশেক + ready (REST কল ছাড়া)', strpos($out, 'READY') === 0,
    'client=' . ($out === '' ? '(কোনো আউটপুট নেই — node চালাতে সমস্যা?)' : $out));

sleep(1);
// বয়স **সার্ভার-ঘড়িতে** মাপা (PHP/DB টাইমজোন আলাদা — `time()` - থেকে ঋণাত্মক
// আসত, যা গেটটি দুর্বল করত)
$now = db()->query("SELECT last_seen_at, TIMESTAMPDIFF(SECOND, last_seen_at, NOW()) AS age
                    FROM auth_tokens WHERE token='" . db()->real_escape_string($token) . "'")->fetch_assoc();
$after = strtotime((string)($now['last_seen_at'] ?? ''));
$age = isset($now['age']) ? (int)$now['age'] : 9999;
$gate('P3', 'ws-কানেক্টে last_seen_at তাজা (সার্ভার-ঘড়িতে ≤২০ সে.)', $age >= 0 && $age <= 20,
    'আগে=' . date('H:i:s', $before) . ' এখন=' . ($after ? date('H:i:s', $after) : '-') . ' বয়স=' . $age . 'সে. (DB-ঘড়ি)');

// P৪ — ws_touch.php টোকেন-বিহীন অনুরোধ নাড়তে পারে না
$ch = curl_init('http://127.0.0.1/Jamiatussunnah_apps/api/ws_touch.php');
curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_POST => true,
    CURLOPT_HTTPHEADER => ['Content-Type: application/json'], CURLOPT_POSTFIELDS => '{}',
    CURLOPT_TIMEOUT => 10]);
$b = curl_exec($ch); $c = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE); curl_close($ch);
$j = json_decode((string)$b, true);
$gate('P4', 'ws_touch.php টোকেন ছাড়া → ৪০১ (NO_TOKEN)', $c === 401 && ($j['error'] ?? '') === 'NO_TOKEN',
    'http=' . $c . ' error=' . json_encode($j['error'] ?? null));

// P৫ — সার্ভার presence-নীতি দৃশ্যমান (ping+alive ≤ ৫০ সে.)
$h = @file_get_contents('http://127.0.0.1:8090/health');
$hj = json_decode((string)$h, true);
$sum = (int)($hj['ping_ms'] ?? 0) + (int)($hj['alive_ms'] ?? 0);
$gate('P5', '/health ping_ms+alive_ms ≤ ৫০ সে. (P২.৩ টিউনিং)', $sum > 0 && $sum <= 50000,
    'ping=' . ($hj['ping_ms'] ?? '-') . ' alive=' . ($hj['alive_ms'] ?? '-'));

cleanup(db(), $email);
$left = (int)db()->query("SELECT COUNT(*) c FROM users WHERE email='" . db()->real_escape_string($email) . "'")->fetch_assoc()['c'];
$leftTok = (int)db()->query("SELECT COUNT(*) c FROM auth_tokens WHERE token='" . db()->real_escape_string($token) . "'")->fetch_assoc()['c'];
$gate('P6', 'সাময়িক ডেটা মোছা (আসল হিসাব অক্ষত)', $left === 0 && $leftTok === 0,
    'users_left=' . $left . ' tokens_left=' . $leftTok
    . ' (মোট ইউজার=' . (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'] . ')'
    . ' মোট টোকেন=' . (int)db()->query('SELECT COUNT(*) c FROM auth_tokens')->fetch_assoc()['c']);

echo PHP_EOL . ($fails === 0 ? 'PRESENCE_TOUCH_GATES_PASS' : 'PRESENCE_TOUCH_GATE_FAILURES=' . $fails) . PHP_EOL;
exit($fails === 0 ? 0 : 1);
