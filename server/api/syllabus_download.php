<?php
/**
 * GET syllabus_download.php?id=<syllabus_files.id>
 * হেডার: Authorization: Bearer <token>
 *
 * → PDF স্ট্রিম (+ X-File-Sha256 / X-File-Size / X-File-Name হেডার)
 *
 * অ্যাপের "পাঠ্যসূচি নামান" পথের একমাত্র এন্ডপয়েন্ট। `uploads/` URL-থেকে
 * ব্লকড (মূল `.htaccess`), তাই ফাইল কেবল এখান দিয়েই যায় — অর্থাৎ টোকেন
 * ছাড়া কেউ সিলেবাস PDF পড়তে পারে না।
 *
 * নিরাপত্তা:
 *   * পথ ব্যবহারকারীর দেওয়া নয় — ডেটাবেজে নিবন্ধিত `storage_path`।
 *   * realpath-যাচাই — `uploads/`-এর বাইরে গেলে 404 (traversal আটকায়)।
 *   * Range সাপোর্ট নেই ইচ্ছাকৃতভাবে: সিলেবাস সাধারণত ছোট PDF, আর পুরো
 *     ফাইল একবারে স্ট্রিম করাই সরল ও নিরাপদ।
 */
require_once __DIR__ . '/config.php';

$user = require_user();

$id = (int)($_GET['id'] ?? 0);
if ($id <= 0) {
    fail('ARGS', 'id সঠিক নয়', 400);
}

// টেবিল না-থাকলে `prepare()` false → `false->bind_param()` fatal (500)।
// অ্যাপ পরিষ্কার কারণ পাক, সার্ভার-ভাঙা নয়।
$st = @db()->prepare('SELECT id, class_name, forik_no, title, storage_path,
                            mime_type, file_size, file_sha256
                       FROM syllabus_files WHERE id = ? LIMIT 1');
if ($st === false) {
    fail('NOT_READY', 'সার্ভারে পাঠ্যসূচি এখনো চালু হয়নি', 503);
}
$st->bind_param('i', $id);
$st->execute();
$row = $st->get_result()->fetch_assoc();
$st->close();

if (!$row || trim((string)$row['storage_path']) === '') {
    fail('NOT_FOUND', 'এই পাঠ্যসূচি পাওয়া যায়নি', 404);
}

$abs  = realpath(UPLOAD_DIR . '/' . ltrim((string)$row['storage_path'], '/'));
$root = realpath(UPLOAD_DIR);
$prefix = $root === false ? '' : $root . DIRECTORY_SEPARATOR;
if (!$abs || $root === false || strncmp($abs, $prefix, strlen($prefix)) !== 0
    || !is_file($abs)) {
    fail('NOT_FOUND', 'ফাইল ডিস্কে নেই', 404);
}

$mime = (string)($row['mime_type'] ?? '');
if ($mime === '' || $mime === 'application/octet-stream') {
    $mime = 'application/pdf';
}
$fSize = (int)filesize($abs);
$dbSz  = (int)($row['file_size'] ?? 0);
$sha   = trim((string)($row['file_sha256'] ?? ''));

// ডাউনলোডের প্রস্তাবিত নাম: "পাঠ্যসূচি - <ক্লাস> [ফরিক n].pdf"
// (হেডার ASCII-নিরাপদ রাখতে rawurlencode; UTF-8 ফাইলের নামের জন্য RFC 5987)
$label = trim((string)$row['class_name']);
if (trim((string)$row['forik_no']) !== '') {
    $label .= ' forik ' . trim((string)$row['forik_no']);
}
$fileName = 'syllabus-' . $label . '.pdf';

header('Content-Type: ' . $mime);
header('Content-Length: ' . (string)$fSize);
header('X-Content-Type-Options: nosniff');
if ($sha !== '') header('X-File-Sha256: ' . $sha);
header('X-File-Size: ' . (string)($dbSz ?: $fSize));
header('X-File-Name: ' . rawurlencode($fileName));
header('Content-Disposition: attachment; filename="'
    . rawurlencode($fileName) . '"; filename*=UTF-8\'\'' . rawurlencode($fileName));
header('Cache-Control: private, max-age=300');
readfile($abs);
exit;
