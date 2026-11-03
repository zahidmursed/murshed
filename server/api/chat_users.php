<?php
/**
 * GET chat_users.php
 * হেডার: Authorization: Bearer <token>
 * → {ok, me:{id}, users:[{id,name,role,online}], presence_minutes}
 *
 * চ্যাটের অংশগ্রহণকারী = `users` টেবিলের অ্যাকাউন্ট (admin/শিক্ষক) — **ছাত্র
 * নন**, আর `teachers` ডিরেক্টরিও নন (সেটা শুধু নাম-নম্বরের তালিকা)। তাই
 * "কার সাথে কথা বলবো" পাতাটি এই এন্ডপয়েন্ট থেকেই ভরে।
 *
 * `online` P১-এ আনুমানিক (`auth_tokens.last_seen_at`, ৫ মিনিট) — ব্যক্তিগত
 * কিছু প্রকাশ পায় না: শুধু অ্যাকাউন্টের নাম/রোল, যা অফিসের সবাই জানেই।
 */
require_once __DIR__ . '/_chat_lib.php';

$user = require_user();

$users = db()->query(
    'SELECT id, full_name, role FROM users ORDER BY full_name'
)->fetch_all(MYSQLI_ASSOC);

$ids = array_column($users, 'id');
$online = chat_online_user_ids($ids);

$out = [];
foreach ($users as $u) {
    $out[] = [
        'id'     => $u['id'],
        'name'   => $u['full_name'],
        'role'   => $u['role'],
        'online' => in_array($u['id'], $online, true),
        'is_me'  => $u['id'] === $user['id'],
    ];
}

json_out([
    'ok'               => true,
    'me'               => ['id' => $user['id'], 'name' => $user['full_name']],
    'presence_minutes' => CHAT_PRESENCE_MINUTES,
    'users'            => $out,
]);
