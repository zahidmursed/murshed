<?php
/**
 * api/logout.php — POST → চলমান টোকেন বাতিল (২০২৬-১১-১৮)।
 *
 * আগে অ্যাপের লগআউট শুধু ফোনের prefs মুছত — সার্ভার-টোকেন ৬০ দিন বেঁচে
 * থাকত। এখন অ্যাপ best-effort এই এন্ডপয়েন্ট ডাকে; নেট না থাকলেও লোকাল
 * লগআউট সম্পন্ন হয় (টোকেন মেয়াদে নিজেই শেষ হবে)।
 */
require_once __DIR__ . '/config.php';
require_once __DIR__ . '/_user_audit_lib.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') fail('METHOD', 'POST প্রয়োজন', 405);

$me = require_user();
$uid = (string)$me['id'];
$token = bearer_token();

$st = db()->prepare('DELETE FROM auth_tokens WHERE user_id = ? AND token = ?');
$st->bind_param('ss', $uid, $token);
$st->execute();
$n = (int)$st->affected_rows;
$st->close();

user_audit_log($uid, $uid, 'logout', 'token deleted: ' . $n);

json_out(['ok' => true, 'revoked' => $n, 'message' => 'লগআউট হয়েছে']);
