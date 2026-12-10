<?php
/**
 * api/me.php — GET → নিজের প্রোফাইল + সেশন-সারসংক্ষেপ (২০২৬-১১-১৮)।
 *
 * টোকেন-সুরক্ষিত। পাসওয়ার্ড-হ্যাশ কখনো যায় না। `must_change_password=1`
 * হলে অ্যাপ পাসওয়ার্ড-বদলের প্রম্পট দেখাবে (সার্ভার আটকায় না — পুরোনো APK
 * যেন ভাঙে না)।
 */
require_once __DIR__ . '/config.php';
require_once __DIR__ . '/_account_lib.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'GET') fail('METHOD', 'GET প্রয়োজন', 405);

$me = require_user();
$uid = (string)$me['id'];
$myToken = bearer_token();

$sessions = account_sessions_payload($uid, $myToken);

json_out([
    'ok' => true,
    'user' => [
        'id'                   => $uid,
        'email'                => (string)$me['email'],
        'username'             => (string)($me['username'] ?? ''),
        'full_name'            => (string)$me['full_name'],
        'role'                 => (string)$me['role'],
        'is_suspended'         => (int)($me['is_suspended'] ?? 0),
        'must_change_password' => (int)($me['must_change_password'] ?? 0),
        'last_login_at'        => $me['last_login_at'] ?? null,
        'last_login_ip'        => (string)($me['last_login_ip'] ?? ''),
        'created_at'           => $me['created_at'] ?? null,
    ],
    'sessions'       => $sessions,
    'session_count'  => count($sessions),
]);
