<?php
/**
 * POST push_teacher_doc.php   (multipart/form-data)
 * হেডার: Authorization: Bearer <token>
 * ফিল্ড: class_name (আবশ্যক), forik, doc_type (VOTER_ID|FORM),
 *       file=<jpeg|png|pdf>
 * → {ok, storage_path, skipped}   (একই ফাইল আগেই থাকলে skipped:true)
 *
 * কাজ: ক্যামেরা/স্ক্যানারে তোলা **শিক্ষকের ডকুমেন্ট** (ভোটার আইডি, ফরম)
 * সার্ভারে তোলে। শিক্ষকের ছবি `push_teacher.php`-তে যায় (আলাদা স্লট)।
 * শিক্ষক-রো না থাকলে বানিয়ে নেয় (নাম ফাঁকা — পরে `push_teachers.php` থেকে
 * নাম-তালিকার সাথে হালনাগাদ হয়ে যাবে)।
 *
 * নিরাপত্তা: টোকেন-গার্ড, mime allow-list (ছবি + ফরমের ক্ষেত্রে PDF),
 * সাইজ-সীমা, sha256 dedup, realpath-ভিত্তিক ফাইল-পথ (ট্রাভার্সাল অসম্ভব)।
 */
require_once __DIR__ . '/config.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') fail('METHOD', 'POST প্রয়োজন', 405);
$user = require_user();

$className = trim((string)($_POST['class_name'] ?? ''));
$forik     = trim((string)($_POST['forik'] ?? ''));
$docType   = strtoupper(trim((string)($_POST['doc_type'] ?? '')));
$file      = $_FILES['file'] ?? null;

if ($className === '' || mb_strlen($className) > 150) fail('ARGS', 'ক্লাস-নাম দিন', 400);
if (mb_strlen($forik) > 32) fail('ARGS', 'ফরিক অতিরিক্ত লম্বা', 400);
// PHOTO এই এন্ডপয়েন্টে নয় (সেটা push_teacher.php) — ভুলে এলে ফিরিয়ে দিই
if (!in_array($docType, ['VOTER_ID', 'FORM'], true)) {
    fail('ARGS', 'ডক-টাইপ VOTER_ID বা FORM হতে হবে', 400);
}
if (!$file || ($file['error'] ?? UPLOAD_ERR_NO_FILE) !== UPLOAD_ERR_OK) {
    fail('FILE', 'ফাইল পাওয়া যায়নি', 400);
}
$maxSize = $docType === 'FORM' ? 10 * 1024 * 1024 : 5 * 1024 * 1024;
if (($file['size'] ?? 0) > $maxSize) {
    fail('SIZE', 'ফাইল সীমা ছাড়ানো বড়', 413);
}

$finfo = new finfo(FILEINFO_MIME_TYPE);
$mime  = (string)$finfo->file($file['tmp_name']);
$allowed = $docType === 'FORM'
    ? ['image/jpeg', 'image/png', 'application/pdf']
    : ['image/jpeg', 'image/png'];
if (!in_array($mime, $allowed, true)) {
    fail('TYPE', $docType === 'FORM'
        ? 'ফরমে JPG/PNG/PDF গ্রহণযোগ্য'
        : 'ভোটার আইডিতে শুধু JPG/PNG', 415);
}

$ext = $mime === 'image/png' ? 'png' : ($mime === 'application/pdf' ? 'pdf' : 'jpg');
$sha = hash_file('sha256', $file['tmp_name']);
$st = db()->prepare('SELECT uid FROM teachers WHERE class_name = ? AND forik = ? LIMIT 1');
$st->bind_param('ss', $className, $forik);
$st->execute();
$teacher = $st->get_result()->fetch_assoc() ?: [];
$st->close();
$teacherUid = (int)($teacher['uid'] ?? 0);
if ($teacherUid <= 0) fail('UID', 'এই শিক্ষকের UID সেট করা নেই; আগে UID যোগ করুন', 422);

// একই ফাইল আগেই আছে? → কিছু করা হয় না (dedup)
$st = db()->prepare('SELECT storage_path FROM teacher_docs
                     WHERE class_name = ? AND forik = ? AND doc_type = ?
                       AND file_sha256 = ? LIMIT 1');
$st->bind_param('ssss', $className, $forik, $docType, $sha);
$st->execute();
$existing = $st->get_result()->fetch_assoc();
if ($existing && !empty($existing['storage_path'])) {
    json_out(['ok' => true, 'skipped' => true, 'storage_path' => $existing['storage_path']]);
}

// আগের ডকের পথ (এক্সটেনশন বদলালে পুরনো ফাইল মুছে ফেলা)
$st = db()->prepare('SELECT storage_path FROM teacher_docs
                     WHERE class_name = ? AND forik = ? AND doc_type = ? LIMIT 1');
$st->bind_param('sss', $className, $forik, $docType);
$st->execute();
$prev = $st->get_result()->fetch_assoc();

$slug = function (string $s): string {
    // অক্ষর, সংখ্যা ও মার্ক (\p{M}) — নইলে বাংলা ম্যাট্রা মুছে যায়
    $clean = preg_replace('/[^\p{L}\p{N}\p{M}]+/u', '_', $s);
    $clean = trim((string)$clean, '_');
    $clean = $clean === '' ? 'x' : mb_substr($clean, 0, 60);
    return $clean === $s ? $clean : $clean . '-' . substr(sha1($s), 0, 8);
};
$relDir  = 'teacher_docs/' . $teacherUid;
$absDir  = UPLOAD_DIR . '/' . $relDir;
if (!is_dir($absDir) && !mkdir($absDir, 0755, true) && !is_dir($absDir)) {
    fail('IO', 'আপলোড-ফোল্ডার তৈরি ব্যর্থ', 500);
}
$relPath = "$relDir/$docType.$ext";
$absPath = UPLOAD_DIR . '/' . $relPath;
if (!move_uploaded_file($file['tmp_name'], $absPath)) {
    fail('IO', 'ফাইল সেভ ব্যর্থ', 500);
}

// শিক্ষক-রো না থাকলে বানাই (ছবির পথ ফাঁকা রেখে — পরে ছবি আসলে বসবে)
$st = db()->prepare('INSERT INTO teachers (class_name, forik) VALUES (?, ?)
                     ON DUPLICATE KEY UPDATE class_name = class_name');
$st->bind_param('ss', $className, $forik);
$st->execute();
$st->close();

// পুরনো ফাইল মুছে ফেলা (এক্সটেনশন/নতুন সংস্করণ বদলালে)
if ($prev && !empty($prev['storage_path']) && $prev['storage_path'] !== $relPath) {
    $oldAbs = UPLOAD_DIR . '/' . ltrim((string)$prev['storage_path'], '/');
    if (is_file($oldAbs) && strpos($oldAbs, UPLOAD_DIR) === 0) {
        @unlink($oldAbs);
    }
}

$fileSize   = (string)(int)($file['size'] ?? 0);
$capturedBy = (string)($user['id'] ?? '');
// captured_at = NOW() বসে ⇒ ৯টি মান বাইন্ড
$st = db()->prepare(
    'INSERT INTO teacher_docs (class_name, forik, doc_type, storage_path, file_ext,
                               mime_type, file_size, file_sha256, captured_at, captured_by)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, NOW(), ?)
     ON DUPLICATE KEY UPDATE
       storage_path = VALUES(storage_path),
       file_ext     = VALUES(file_ext),
       mime_type    = VALUES(mime_type),
       file_size    = VALUES(file_size),
       file_sha256  = VALUES(file_sha256),
       captured_at  = NOW(),
       captured_by  = VALUES(captured_by)');
$st->bind_param('sssssssss', $className, $forik, $docType, $relPath, $ext,
                $mime, $fileSize, $sha, $capturedBy);
$st->execute();
$st->close();

json_out(['ok' => true, 'skipped' => false, 'storage_path' => $relPath]);
