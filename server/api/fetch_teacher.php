<?php
/**
 * GET fetch_teacher.php?class_name=…&forik=…
 * হেডার: Authorization: Bearer <token>
 * → শিক্ষকের ছবি স্ট্রিম (+ X-File-Sha256 / X-File-Size হেডার)
 *
 * অ্যাপের "সার্ভার থেকে শিক্ষকের ছবি আনুন" পাথের এন্ডপয়েন্ট। ছবি ফোনে না
 * থাকলেও (`cloud`) ডাউনলোড করা যায় — হ্যাশ মিলিয়ে যাচাই করে, অমিললে ফাইল মুছে
 * ফেলে। নিরাপত্তা: টোকেন-গার্ড, শুধু নিবন্ধিত শিক্ষক, realpath-যাচাই করে
 * `uploads/`-এর বাইরে যেতে দেয় না (path-traversal অসম্ভব)।
 */
require_once __DIR__ . '/config.php';

$user = require_user();

$className = trim((string)($_GET['class_name'] ?? ''));
$forik     = trim((string)($_GET['forik'] ?? ''));
if ($className === '' || mb_strlen($className) > 150 || mb_strlen($forik) > 32) {
    fail('ARGS', 'প্যারামিটার ঠিক নয়', 400);
}

$st = db()->prepare('SELECT photo_path, mime_type, file_size, file_sha256
                     FROM teachers WHERE class_name = ? AND forik = ? LIMIT 1');
$st->bind_param('ss', $className, $forik);
$st->execute();
$t = $st->get_result()->fetch_assoc();
if (!$t || empty($t['photo_path'])) {
    fail('NOT_FOUND', 'সার্ভারে এই শিক্ষকের ছবি নেই', 404);
}

$abs    = realpath(UPLOAD_DIR . '/' . ltrim((string)$t['photo_path'], '/'));
$root   = realpath(UPLOAD_DIR);
$prefix = $root === false ? '' : $root . DIRECTORY_SEPARATOR;
if (!$abs || $root === false || strncmp($abs, $prefix, strlen($prefix)) !== 0
    || !is_file($abs)) {
    fail('NOT_FOUND', 'ফাইল ডিস্কে নেই', 404);
}

$mime = (string)($t['mime_type'] ?? '');
if (!in_array($mime, ['image/jpeg', 'image/png'], true)) {
    $mime = strtolower(pathinfo($abs, PATHINFO_EXTENSION)) === 'png'
        ? 'image/png' : 'image/jpeg';
}
$sha   = trim((string)($t['file_sha256'] ?? ''));
$dbSz  = (int)($t['file_size'] ?? 0);
$fSize = (int)filesize($abs);

header('Content-Type: ' . $mime);
header('Content-Length: ' . (string)$fSize);
header('X-Content-Type-Options: nosniff');
if ($sha !== '') header('X-File-Sha256: ' . $sha);
header('X-File-Size: ' . (string)($dbSz ?: $fSize));
header('Content-Disposition: attachment; filename="'
    . rawurlencode(basename($abs)) . '"');
header('Cache-Control: private, max-age=300');
readfile($abs);
exit;
