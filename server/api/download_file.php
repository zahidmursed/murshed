<?php
/**
 * GET download_file.php?path=docs/554/BIRTH.jpg
 * হেডার: Authorization: Bearer <token>
 * লোকাল uploads/ থেকে ফাইল স্ট্রিম — পথ-ট্রাভার্সাল আটকায়।
 *
 * অ্যাপের "সার্ভার থেকে ছবি আনুন" পথের এইটাই একমাত্র এন্ডপয়েন্ট:
 * MIME আসে `documents.mime_type` থেকে (FORM-এর PDF আগে image/jpeg হয়ে যেত)
 * এবং `X-File-Sha256`/`X-File-Size` হেডারে ডেটাবেজের মান যায় — ফোন ডাউনলোডের
 * পর ফাইল যাচাই (sha256) করে ফেলতে পারে।
 */
require_once __DIR__ . '/config.php';

$user = require_user();

$rel = ltrim((string)($_GET['path'] ?? ''), '/');
// পথ-ট্রাভার্সাল আটকায় (PHP 7.4-সামঞ্জস্য — str_contains/str_starts_with PHP 8-only)
if ($rel === '' || strpos($rel, '..') !== false || $rel[0] === '/' || $rel[0] === '\\') {
    fail('ARGS', 'পথ সঠিক নয়', 400);
}
// শুধুমাত্র uploads/ থেকে — ডেটাবেজে নিবন্ধিত ফাইলটাই নেওয়া হয়
$stmt = db()->prepare(
    'SELECT id, mime_type, file_size, file_sha256 FROM documents
      WHERE storage_path = ? AND deleted_at IS NULL LIMIT 1');
$stmt->bind_param('s', $rel);
$stmt->execute();
$doc = $stmt->get_result()->fetch_assoc();
if (!$doc) {
    fail('NOT_FOUND', 'ফাইল নিবন্ধিত নয়', 404);
}

$abs  = realpath(UPLOAD_DIR . '/' . $rel);
$root = realpath(UPLOAD_DIR);
$prefix = $root === false ? '' : $root . DIRECTORY_SEPARATOR;
if (!$abs || $root === false || strncmp($abs, $prefix, strlen($prefix)) !== 0) {
    fail('NOT_FOUND', 'ফাইল নেই', 404);
}

$ext = strtolower(pathinfo($abs, PATHINFO_EXTENSION));
// MIME আগে DB থেকে (FORM-এর PDF নইলে image/jpeg হয়ে যেত) — শেষে এক্সটেনশন-ফলব্যাক
$mime = (string)($doc['mime_type'] ?? '');
if (!in_array($mime, ['image/jpeg', 'image/png', 'application/pdf'], true)) {
    $mime = $ext === 'png' ? 'image/png'
        : ($ext === 'pdf' ? 'application/pdf' : 'image/jpeg');
}
$sha  = trim((string)($doc['file_sha256'] ?? ''));
$fSize = (int)filesize($abs);
$dbSize = (int)($doc['file_size'] ?? 0);

header('Content-Type: ' . $mime);
header('Content-Length: ' . (string)$fSize);
header('X-Content-Type-Options: nosniff');
// অ্যাপের আমদানি — ডাউনলোডের পর sha256/সাইজ যাচাইয়ের মান (DB-তে সংরক্ষিত)
if ($sha !== '') header('X-File-Sha256: ' . $sha);
header('X-File-Size: ' . (string)($dbSize ?: $fSize));
header('Content-Disposition: attachment; filename="' . rawurlencode(basename($rel)) . '"');
header('Cache-Control: private, max-age=300');
readfile($abs);
exit;
