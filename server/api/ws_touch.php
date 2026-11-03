<?php
/**
 * POST ws_touch.php   হেডার: Authorization: Bearer <token>
 * → {ok, user_id, last_seen_at}
 *
 * F1/P২.৩: `auth_tokens.last_seen_at` **রিয়েলটাইম সকেটেও** তাজা হওয়া দরকার।
 * আগে এটি কেবল REST অনুরোধে (`config.php`-এর auth মিডলওয়্যার) বদলাত, তাই
 * ট্যাবে বসে থাকা কিন্তু HTTP-কল না-করা ফোন presence-তে "অফলাইন" দেখাত
 * (`_chat_lib.php:237`-এর ৫-মিনিটের হিউরিস্টিক)। এখন Node সার্ভার এটি ডাকে —
 *  * কানেক্ট/অ্যাথের পর
 *  * ৬০ সেকেন্ড পরপর (সাইলেন্ট ইউজারও "অনলাইন" থাকে)
 *  * ডিসকানেক্টে (সেই মুহূর্তটাই তার সত্যিকারের শেষ সক্রিয়তা)
 *
 * নিরাপত্তা: টোকেন **শুধু হেডারে** (লগে URL পড়ে না), এবং এটি শুধু নিজের সারিই
 * স্পর্শ করে — অন্য কারো `last_seen_at` বদলানোর কোনো পথ নেই। কোনো ডেটা ফেরত
 * নেই (শুধু সময়), তাই ইনফরমেশন-লিক নেই।
 */
require_once __DIR__ . '/_chat_lib.php';

$user = require_user();
$uid  = $user['id'];

$st = db()->prepare('UPDATE auth_tokens SET last_seen_at = NOW() WHERE user_id = ? AND token = ?');
$tok = (string)($_SERVER['HTTP_AUTHORIZATION'] ?? '');
$tok = trim(preg_replace('/^Bearer\s+/i', '', $tok));
$st->bind_param('ss', $uid, $tok);
$st->execute();
$st->close();

$chk = db()->prepare('SELECT last_seen_at FROM auth_tokens WHERE user_id = ? AND token = ? LIMIT 1');
$chk->bind_param('ss', $uid, $tok);
$chk->execute();
$row = $chk->get_result()->fetch_assoc();
$chk->close();

json_out([
    'ok'           => true,
    'user_id'      => $uid,
    'last_seen_at' => $row['last_seen_at'] ?? null,
]);
