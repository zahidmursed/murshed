<?php
/**
 * api/account_update.php — POST {full_name} → নিজের নাম বদল (২০২৬-১১-১৮)।
 *
 * * শুধু `full_name` — email/username/role কেবল অ্যাডমিন বদলাতে পারে।
 * * বদলালে `user_audit`-এ `profile` সারি (আগে → পরে)।
 */
require_once __DIR__ . '/config.php';
require_once __DIR__ . '/_user_audit_lib.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') fail('METHOD', 'POST প্রয়োজন', 405);

$me  = require_user();
$uid = (string)$me['id'];
$b   = body();
$name = trim((string)($b['full_name'] ?? ''));

if ($name === '') fail('NAME', 'আপনার নাম লিখুন');
if (mb_strlen($name, 'UTF-8') > 190) fail('NAME', 'নাম সর্বোচ্চ ১৯০ অক্ষরের হতে পারে');

$old = (string)$me['full_name'];
if ($old === $name) {
    json_out(['ok' => true, 'full_name' => $name, 'changed' => false,
              'message' => 'নাম আগের মতোই আছে']);
}

$st = db()->prepare('UPDATE users SET full_name = ? WHERE id = ?');
$st->bind_param('ss', $name, $uid);
$st->execute();
$st->close();

user_audit_log($uid, $uid, 'profile', mb_substr($old, 0, 100, 'UTF-8') . ' → '
    . mb_substr($name, 0, 150, 'UTF-8'));

json_out(['ok' => true, 'full_name' => $name, 'changed' => true,
          'message' => 'নাম বদলানো হয়েছে']);
