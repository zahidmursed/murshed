<?php
/**
 * admin/teacher_doc.php — লগইন-করা admin-এর জন্য শিক্ষকের **ডকুমেন্ট** স্ট্রিমার।
 *
 * `?class_name=…&forik=…&doc_type=VOTER_ID|FORM` → DB-র `teacher_docs.storage_path`
 * থেকে ফাইল (ব্যবহারকারীর দেওয়া পথ ব্যবহার করা হয় না, তাই path-traversal
 * অসম্ভব)। `?raw=1` → ডাউনলোড, নইলে inline (প্যানেলের <img>/লিংকে)।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_admin_panel();

$className = trim((string)($_GET['class_name'] ?? ''));
$forik     = trim((string)($_GET['forik'] ?? ''));
$docType   = strtoupper(trim((string)($_GET['doc_type'] ?? '')));
$raw       = ((string)($_GET['raw'] ?? '')) === '1';

if ($className === '' || mb_strlen($className) > 150 || mb_strlen($forik) > 32) {
    http_response_code(400);
    exit('অনুরোধ সঠিক নয়।');
}
if (!in_array($docType, ['VOTER_ID', 'FORM'], true)) {
    http_response_code(400);
    exit('ডক-টাইপ VOTER_ID বা FORM হতে হবে।');
}

$st = db()->prepare('SELECT storage_path, file_ext, mime_type, file_size
                     FROM teacher_docs
                     WHERE class_name = ? AND forik = ? AND doc_type = ? LIMIT 1');
$st->bind_param('sss', $className, $forik, $docType);
$st->execute();
$t = $st->get_result()->fetch_assoc();
if (!$t || empty($t['storage_path'])) {
    http_response_code(404);
    exit('এই ডকুমেন্টটি নেই।');
}

$abs = upload_abs_path((string)$t['storage_path']);
if ($abs === null) {
    http_response_code(404);
    exit('ফাইলটি ডিস্কে পাওয়া যায়নি।');
}

$mime = in_array((string)($t['mime_type'] ?? ''),
        ['image/jpeg', 'image/png', 'application/pdf'], true)
    ? (string)$t['mime_type']
    : (strtolower(pathinfo($abs, PATHINFO_EXTENSION)) === 'pdf'
        ? 'application/pdf' : 'image/jpeg');

header('Content-Type: ' . $mime);
header('Content-Length: ' . (string)filesize($abs));
header('X-Content-Type-Options: nosniff');
if ($raw) {
    header('Content-Disposition: attachment; filename="'
        . rawurlencode(basename($abs)) . '"');
}
header('Cache-Control: private, max-age=300');
readfile($abs);
exit;
