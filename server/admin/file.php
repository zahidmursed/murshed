<?php
/**
 * admin/file.php — লগইন-করা admin-এর জন্য ডকুমেন্ট স্ট্রিমার।
 *
 * `uploads/` ফোল্ডার ওয়েবে বন্ধ (`.htaccess`), তাই ছবি/PDF কেবল এই পথে,
 * সেশন-যাচাইয়ের পরে, realpath-যাচাই করা পাথ থেকেই আসে।
 * `?raw=1` → ডাউনলোড (attachment), নইলে inline।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_admin_panel();

$dakhila = trim((string)($_GET['dakhila'] ?? ''));
$type    = strtoupper(trim((string)($_GET['type'] ?? '')));
$raw     = ((string)($_GET['raw'] ?? '')) === '1';

if ($dakhila === '' || mb_strlen($dakhila) > 64 || !in_array($type, ['PHOTO', 'BIRTH', 'FORM'], true)) {
    http_response_code(400);
    exit('অনুরোধ সঠিক নয়।');
}

$st = db()->prepare(
    'SELECT storage_path, mime_type, file_size, deleted_at FROM documents
      WHERE dakhila = ? AND doc_type = ? LIMIT 1');
$st->bind_param('ss', $dakhila, $type);
$st->execute();
$doc = $st->get_result()->fetch_assoc();
if (!$doc) {
    http_response_code(404);
    exit('এই স্লটে কোনো ডকুমেন্ট নেই।');
}

$abs = upload_abs_path((string)$doc['storage_path']);
if ($abs === null) {
    http_response_code(404);
    exit('ফাইলটি ডিস্কে পাওয়া যায়নি।');
}

$allowed = ['image/jpeg', 'image/png', 'application/pdf'];
$mime = in_array((string)$doc['mime_type'], $allowed, true)
    ? (string)$doc['mime_type']
    : 'application/octet-stream';

$size = (int)filesize($abs);
$name = $dakhila . '_' . $type . '.' . pathinfo($abs, PATHINFO_EXTENSION);

header('Content-Type: ' . $mime);
header('Content-Length: ' . $size);
header('X-Content-Type-Options: nosniff');
header('Content-Disposition: ' . ($raw ? 'attachment' : 'inline') . '; filename="' . rawurlencode($name) . '"');
header('Cache-Control: private, max-age=300');
if ($doc['deleted_at'] !== null) {
    header('X-Doc-Deleted: 1');
}
readfile($abs);
exit;
