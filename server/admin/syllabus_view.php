<?php
/**
 * admin/syllabus_view.php?id=<syllabus_files.id>
 *   → PDF ইনলাইন স্ট্রিম (অ্যাডমিন-সেশন গার্ডের ভেতরে)
 *   ?raw=1 → Content-Disposition: attachment (ডাউনলোড)
 *
 * `uploads/` URL-থেকে ব্লকড, তাই অ্যাডমিন-প্যানেলেও ফাইল দেখার একমাত্র পথ
 * এই পেজ। টোকেন নয় — সেশন-লগইনই এখানে অনুমতি (`require_admin_panel`)।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';

$user = require_admin_panel();

$id  = (int)($_GET['id'] ?? 0);
$raw = (string)($_GET['raw'] ?? '') === '1';
if ($id <= 0) {
    http_response_code(400);
    exit('id সঠিক নয়');
}

// টেবিল না-থাকলে `prepare()` false ফেরে → `false->bind_param()` fatal (500)।
// তাই আগেই যাচাই: না-থাকলে স্পষ্ট 503, ব্যবহারকারী যেন কারণ বোঝে।
$db = db();
$st = @$db->prepare('SELECT storage_path, mime_type, file_size, file_sha256,
                            class_name, forik_no
                       FROM syllabus_files WHERE id = ? LIMIT 1');
if ($st === false) {
    http_response_code(503);
    header('Content-Type: text/plain; charset=utf-8');
    exit('syllabus_files টেবিল নেই — মাইগ্রেশন চালান: '
        . 'tool/deploy/migration-syllabus-20261210.sql');
}
$st->bind_param('i', $id);
$st->execute();
$row = $st->get_result()->fetch_assoc();
$st->close();

if (!$row) {
    http_response_code(404);
    exit('পাঠ্যসূচি পাওয়া যায়নি');
}

$abs = upload_abs_path((string)$row['storage_path']);
if ($abs === null) {
    http_response_code(404);
    exit('ফাইল ডিস্কে নেই');
}

$mime = (string)($row['mime_type'] ?? '');
if ($mime === '' || $mime === 'application/octet-stream') {
    $mime = 'application/pdf';
}
$fSize = (int)filesize($abs);
$sha   = trim((string)($row['file_sha256'] ?? ''));
$label = trim((string)$row['class_name']);
if (trim((string)$row['forik_no']) !== '') {
    $label .= ' forik ' . trim((string)$row['forik_no']);
}
$fileName = 'syllabus-' . $label . '.pdf';

header('Content-Type: ' . $mime);
header('Content-Length: ' . (string)$fSize);
header('X-Content-Type-Options: nosniff');
if ($sha !== '') header('X-File-Sha256: ' . $sha);
header('Content-Disposition: ' . ($raw ? 'attachment' : 'inline')
    . '; filename="' . rawurlencode($fileName) . '"; filename*=UTF-8\'\''
    . rawurlencode($fileName));
header('Cache-Control: private, max-age=60');
readfile($abs);
exit;
