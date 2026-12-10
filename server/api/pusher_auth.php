<?php
/**
 * POST pusher_auth.php  {socket_id, channel_name}
 * হেডার: Authorization: Bearer <token>
 * → {auth: "key:sig"} — Pusher private-চ্যানেলের client-auth
 *
 * Pusher JS SDK / pusher_channels_flutter চ্যানেলে সংযুক্ত হওয়ার আগে এখানে
 * POST করে। আমরা:
 *  1. টোকেন থেকে ইউজার বের করি (require_user)
 *  2. channel_name ফরম্যাট যাচাই করি ("private-conv-{uuid}")
 *  3. ইউজারটি ওই conversation-এর সক্রিয় সদস্য কি না যাচাই করি
 *  4. যাচাই পাস হলে Pusher auth-string ফেরত দিই
 *
 * নিরাপত্তা: private-চ্যানেল auth সার্ভারে থাকায় অন্য ইউজারের conv-এ কেউ
 * সাবস্ক্রাইব করতে পারবে না। Pusher কখনো কনটেন্ট পাঠায় না — শুধু নোটিশ।
 */
require_once __DIR__ . '/_chat_lib.php';
require_once __DIR__ . '/_pusher_lib.php';

$user = require_user();

$socketId = trim((string)($_POST['socket_id'] ?? ''));
$channel  = trim((string)($_POST['channel_name'] ?? ''));

if ($socketId === '' || $channel === '') {
    fail('ARGS', 'socket_id ও channel_name প্রয়োজন', 400);
}

// শুধু private-conv-{uuid} ফরম্যাট গ্রহণযোগ্য
if (!preg_match('/^private-conv-([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$/', $channel, $m)) {
    fail('BAD_CHANNEL', 'অজানা চ্যানেল ফরম্যাট', 400);
}
$convId = $m[1];

// সদস্যপদ যাচাই — chat_membership fail() ডাকে যদি নিষিদ্ধ হয়
chat_membership($user, $convId);

// যাচাই পাস — auth string দিন
if (!pusher_enabled()) {
    fail('PUSHER_OFF', 'Pusher এই সার্ভারে চালু নেই', 503);
}

$auth = pusher_channel_auth($socketId, $channel);
json_out(['auth' => $auth]);
