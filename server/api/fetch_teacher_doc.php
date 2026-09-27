<?php
/**
 * GET fetch_teacher_doc.php?class_name=…&forik=…&doc_type=VOTER_ID|FORM
 * হেডার: Authorization: Bearer <token>
 * → শিক্ষকের ডকুমেন্ট স্ট্রিম (+ X-File-Sha256 / X-File-Size হেডার)
 *
 * অ্যাপের "সার্ভার থেকে নামান" পথের এন্ডপয়েন্ট। ছবির জন্য `fetch_teacher.php`।
 * নিরাপত্তা: টোকেন-গার্ড, ডিবিতে নিবন্ধিত ফাইল-পথ ব্যবহারকারীর দেওয়া পথ
 * নয়, realpath-যাচাই করে `uploads/`-এর বাইরে যেতে দেয় না।
 */
require_once __DIR__ . '/config.php';

$user = require_user();

$className = trim((string)($_GET['class_name'] ?? ''));
$forik     = trim((string)($_GET['forik'] ?? ''));
$docType   = strtoupper(trim((string)($_GET['doc_type'] ?? '')));
if ($className === '' || mb_strlen($className) > 150 || mb_strlen($forik) > 32) {
    fail('ARGS', 'প্যারামিটার ঠিক নয়', 400);
}
if (!in_array($docType, ['VOTER_ID', 'FORM'], true)) {
    fail('ARGS', 'ডক-টাইপ VOTER_ID বা FORM হতে হবে', 400);
}

$st = db()->prepare('SELECT storage_path, file_ext, mime_type, file_size, file_sha256
                     FROM teacher_docs
                     WHERE class_name = ? AND forik = ? AND doc_type = ? LIMIT 1');
$st->bind_param('sss', $className, $forik, $docType);
$st->execute();
$t = $st->get_result()->fetch_assoc();
if (!$t || empty($t['storage_path'])) {
    fail('NOT_FOUND', 'সার্ভারে এই ডকুমেন্ট নেই', 404);
}

$abs    = realpath(UPLOAD_DIR . '/' . ltrim((string)$t['storage_path'], '/'));
$root   = realpath(UPLOAD_DIR);
$prefix = $root === false ? '' : $root . DIRECTORY_SEPARATOR;
if (!$abs || $root === false || strncmp($abs, $prefix, strlen($prefix)) !== 0
    || !is_file($abs)) {
    fail('NOT_FOUND', 'ফাইল ডিস্কে নেই', 404);
}

$mime = (string)($t['mime_type'] ?? '');
if (!in_array($mime, ['image/jpeg', 'image/png', 'application/pdf'], true)) {
    $mime = strtolower(pathinfo($abs, PATHINFO_EXTENSION)) === 'pdf'
        ? 'application/pdf' : 'image/jpeg';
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