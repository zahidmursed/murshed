<?php
/**
 * api/account_session_revoke.php — POST {key|device_id} → নিজের অন্য সেশন বাতিল।
 *
 * নিরাপত্তা: চলমান (current) সেশন এখান থেকে বাতিল করা যায় না — নাহলে ভুল
 * ট্যাপে নিজেই লগআউট হয়ে যাবে; লগআউটের জন্য আলাদা `logout.php` আছে।
 */
require_once __DIR__ . '/config.php';
require_once __DIR__ . '/_user_audit_lib.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') fail('METHOD', 'POST প্রয়োজন', 405);

$me = require_user();
$uid = (string)$me['id'];
$myToken = bearer_token();
$b = body();
$key = trim((string)($b['key'] ?? ''));
$dev = substr(trim((string)($b['device_id'] ?? '')), 0, 190);

if ($key === '' && $dev === '') fail('ARGS', 'কোন সেশন বাতিল করবেন তা দিন');

if ($key !== '') {
    if (!preg_match('/^[A-Za-z0-9]{8,64}$/', $key)) fail('ARGS', 'সেশন-কী ভুল');
    $like = $key . '%';
    $st = db()->prepare('SELECT token FROM auth_tokens WHERE user_id = ? AND token LIKE ?');
    $st->bind_param('ss', $uid, $like);
} else {
    $st = db()->prepare('SELECT token FROM auth_tokens WHERE user_id = ? AND device_id = ?');
    $st->bind_param('ss', $uid, $dev);
}
$st->execute();
$rows = $st->get_result()->fetch_all(MYSQLI_ASSOC);
$st->close();

if (!$rows) fail('NOT_FOUND', 'এমন কোনো সেশন পাওয়া যায়নি', 404);

$targets = [];
foreach ($rows as $r) {
    $t = (string)$r['token'];
    if (hash_equals($t, $myToken)) {
        fail('CURRENT_SESSION', 'এটিই আপনার চলমান ডিভাইস — লগআউট করতে "লগআউট" বাটন ব্যবহার করুন', 400);
    }
    $targets[] = $t;
}

$n = 0;
foreach ($targets as $t) {
    $del = db()->prepare('DELETE FROM auth_tokens WHERE user_id = ? AND token = ?');
    $del->bind_param('ss', $uid, $t);
    $del->execute();
    $n += (int)$del->affected_rows;
    $del->close();
}

user_audit_log($uid, $uid, 'session_revoke', 'sessions: ' . $n);

json_out(['ok' => true, 'revoked' => $n, 'message' => 'সেশন বাতিল হয়েছে']);
