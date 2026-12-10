<?php
/**
 * api/account_password.php — POST {current,new[,confirm]} → নিজের পাসওয়ার্ড বদল।
 *
 * * বর্তমান পাসওয়ার্ড বাধ্যতামূলক (`pw_check`); ভুল হলে IP-থ্রোটল (৫ ভুল →
 *   ৫ মিনিট) — লগইনের মতোই।
 * * সফলে **অন্য সব ডিভাইসের টোকেন বাতিল**, চলমান টোকেন টিকে থাকে (এই ফোনে
 *   আবার লগইন করতে হয় না)।
 * * `must_change_password=0` — অস্থায়ী পাসওয়ার্ডের বাধ্যবাধকতা শেষ।
 */
require_once __DIR__ . '/config.php';
require_once __DIR__ . '/_throttle_lib.php';
require_once __DIR__ . '/_user_audit_lib.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') fail('METHOD', 'POST প্রয়োজন', 405);

$me = require_user();
$uid = (string)$me['id'];
$myToken = bearer_token();
$b = body();
$current = (string)($b['current'] ?? '');
$new = (string)($b['new'] ?? '');
$confirm = isset($b['confirm']) ? (string)$b['confirm'] : $new;

if ($current === '' || $new === '') fail('ARGS', 'বর্তমান ও নতুন পাসওয়ার্ড দিন');
if (strlen($new) < 8) fail('PASSWORD', 'নতুন পাসওয়ার্ড কমপক্ষে ৮ অক্ষরের হতে হবে');
if (strlen($new) > 190) fail('PASSWORD', 'পাসওয়ার্ড সর্বোচ্চ ১৯০ অক্ষরের হতে পারে');
if ($confirm !== $new) fail('PASSWORD', 'নতুন পাসওয়ার্ড দুইবার একই দিতে হবে');
if ($new === $current) fail('PASSWORD', 'নতুন পাসওয়ার্ড পুরনোটির মতোই — অন্য কিছু দিন');

$ip = substr((string)($_SERVER['REMOTE_ADDR'] ?? ''), 0, 45);
$bucket = 'chpass:' . $uid;
throttle_guard($bucket, $ip);

$st = db()->prepare('SELECT * FROM users WHERE id = ? LIMIT 1');
$st->bind_param('s', $uid);
$st->execute();
$row = $st->get_result()->fetch_assoc();
$st->close();

if (!$row || !pw_check($row, $current)) {
    throttle_note_failure($bucket, $ip);
    usleep(400000);
    fail('BAD_PASSWORD', 'বর্তমান পাসওয়ার্ড ভুল', 401);
}

pw_save($uid, $new);

$up = db()->prepare('UPDATE users SET must_change_password = 0 WHERE id = ?');
$up->bind_param('s', $uid);
$up->execute();
$up->close();

// এই টোকেন ছাড়া বাকি সব বাতিল
$del = db()->prepare('DELETE FROM auth_tokens WHERE user_id = ? AND token <> ?');
$del->bind_param('ss', $uid, $myToken);
$del->execute();
$revoked = (int)$del->affected_rows;
$del->close();

throttle_clear($bucket, $ip);
user_audit_log($uid, $uid, 'password_self', "other sessions revoked: $revoked");

json_out([
    'ok' => true,
    'revoked_other_sessions' => $revoked,
    'must_change_password' => 0,
    'message' => 'পাসওয়ার্ড বদলানো হয়েছে; অন্য ডিভাইসের সেশন বাতিল হয়েছে',
]);
