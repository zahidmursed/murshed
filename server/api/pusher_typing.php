<?php
/**
 * POST pusher_typing.php  {conversation_id}
 * হেডার: Authorization: Bearer <token>
 * → {ok: true}
 *
 * Flutter অ্যাপ ও ব্রাউজার প্যানেল typing ইন্ডিকেটর Pusher দিয়ে পাঠাতে এটি ডাকে।
 * WS-মোডে typing সরাসরি ws-এ যেত; Pusher-মোডে এই HTTP endpoint ব্যবহার হয়।
 * থ্রটল: একই ইউজার একই conv-এ ২ সেকেন্ডে একবারের বেশি trigger হয় না।
 */
require_once __DIR__ . '/_chat_lib.php';
require_once __DIR__ . '/_pusher_lib.php';

$user   = require_user();
$b      = body();
$convId = substr(trim((string)($b['conversation_id'] ?? '')), 0, 36);

if ($convId === '') fail('ARGS', 'conversation_id প্রয়োজন', 400);

chat_membership($user, $convId);

// সার্ভার-সাইড throttle: একই user+conv ২ সে.-এ একবার
static $sent = [];
$key = $user['id'] . '|' . $convId;
if (isset($sent[$key]) && time() - $sent[$key] < 2) {
    json_out(['ok' => true, 'throttled' => true]);
}
$sent[$key] = time();

pusher_typing($convId, $user['id']);
json_out(['ok' => true]);
