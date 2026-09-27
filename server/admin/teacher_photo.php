<?php
/**
 * admin/teacher_photo.php — লগইন-করা admin-এর জন্য শিক্ষকের ছবি স্ট্রিমার।
 *
 * `?class_name=…&forik=…` → DB-র `teachers.photo_path` থেকে ফাইল (ব্যবহারকারীর
 * দেওয়া পথ ব্যবহার করা হয় না, তাই path-traversal অসম্ভব)।
 * `?raw=1` → ডাউনলোড, নইলে inline (প্যানেলের <img>-এ)।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_admin_panel();

$className = trim((string)($_GET['class_name'] ?? ''));
$forik     = trim((string)($_GET['forik'] ?? ''));
$raw       = ((string)($_GET['raw'] ?? '')) === '1';

if ($className === '' || mb_strlen($className) > 150 || mb_strlen($forik) > 32) {
    http_response_code(400);
    exit('অনুরোধ সঠিক নয়।');
}

$st = db()->prepare('SELECT photo_path, mime_type FROM teachers
                     WHERE class_name = ? AND forik = ? LIMIT 1');
$st->bind_param('ss', $className, $forik);
$st->execute();
$t = $st->get_result()->fetch_assoc();
if (!$t || empty($t['photo_path'])) {
    http_response_code(404);
    exit('এই শিক্ষকের ছবি নেই।');
}

$abs = upload_abs_path((string)$t['photo_path']);
if ($abs === null) {
    http_response_code(404);
    exit('ফাইলটি ডিস্কে পাওয়া যায়নি।');
}

$mime = in_array((string)($t['mime_type'] ?? ''), ['image/jpeg', 'image/png'], true)
    ? (string)$t['mime_type']
    : (strtolower(pathinfo($abs, PATHINFO_EXTENSION)) === 'png' ? 'image/png' : 'image/jpeg');

header('Content-Type: ' . $mime);
header('Content-Length: ' . (string)filesize($abs));
header('X-Content-Type-Options: nosniff');
header('Content-Disposition: ' . ($raw ? 'attachment' : 'inline') . '; filename="'
    . rawurlencode(basename($abs)) . '"');
header('Cache-Control: private, max-age=300');
readfile($abs);
