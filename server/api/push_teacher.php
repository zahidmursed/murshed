<?php
/**
 * POST push_teacher.php   (multipart/form-data)
 * হেডার: Authorization: Bearer <token>
 * ফিল্ড: class_name (আবশ্যক), forik (ফরিক-উদাসীন হলে খালি),
 *       name_bn?/name_en?/mobile? (খালি হলে সার্ভারের পুরনো মান থাকে),
 *       file=<jpeg|png>
 * → {ok, storage_path, skipped}   (একই ছবি আগেই থাকলে skipped:true)
 *
 * কাজ: ক্যামেরায় তোলা **শিক্ষকের ছবি** সার্ভারে তোলে — যাতে অন্য ফোনে
 * `pull.php` → ছবি-ডাউনলোড দিয়ে চলে আসে। শিক্ষক-রো না থাকলে বানিয়ে নেয়
 * (টেবিল ফোনের বান্ডল এক্সেল-সিড থেকে গড়ে ওঠে)।
 *
 * নিরাপত্তা: টোকেন-গার্ড, mime allow-list (শুধু ছবি), ৫MB সীমা, sha256
 * dedup, আপলোড-পাথ slug-করা (বাংলা ক্লাস-নাম → ASCII ফোল্ডার)।
 */
require_once __DIR__ . '/config.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') fail('METHOD', 'POST প্রয়োজন', 405);
$user = require_user();

$className = trim((string)($_POST['class_name'] ?? ''));
$forik     = trim((string)($_POST['forik'] ?? ''));
$nameBn    = trim((string)($_POST['name_bn'] ?? ''));
$nameEn    = trim((string)($_POST['name_en'] ?? ''));
$mobile    = trim((string)($_POST['mobile'] ?? ''));
$file      = $_FILES['file'] ?? null;

if ($className === '' || mb_strlen($className) > 150) fail('ARGS', 'ক্লাস-নাম দিন', 400);
if (mb_strlen($forik) > 32) fail('ARGS', 'ফরিক অতিরিক্ত লম্বা', 400);
if (!$file || ($file['error'] ?? UPLOAD_ERR_NO_FILE) !== UPLOAD_ERR_OK) {
    fail('FILE', 'ছবি পাওয়া যায়নি', 400);
}
if (($file['size'] ?? 0) > 5 * 1024 * 1024) fail('SIZE', 'ছবি ৫MB-র ছোট হতে হবে', 413);

$finfo = new finfo(FILEINFO_MIME_TYPE);
$mime  = $finfo->file($file['tmp_name']);
if (!in_array($mime, ['image/jpeg', 'image/png'], true)) {
    fail('TYPE', 'শুধু JPG/PNG ছবি গ্রহণযোগ্য', 415);
}

$sha = hash_file('sha256', $file['tmp_name']);
$ext = $mime === 'image/png' ? 'png' : 'jpg';

// একই ছবি আগেই আছে? → কিছু করা হয় না (push_doc-এর মতো dedup)
$st = db()->prepare('SELECT photo_path FROM teachers
                     WHERE class_name = ? AND forik = ? AND file_sha256 = ? LIMIT 1');
$st->bind_param('sss', $className, $forik, $sha);
$st->execute();
$existing = $st->get_result()->fetch_assoc();
if ($existing && $existing['photo_path']) {
    json_out(['ok' => true, 'skipped' => true, 'storage_path' => $existing['photo_path']]);
}

// আগের ছবির পথ (এক্সটেনশন বদলালে পুরনো ফাইল মুছে ফেলা)
$st = db()->prepare('SELECT photo_path FROM teachers WHERE class_name = ? AND forik = ? LIMIT 1');
$st->bind_param('ss', $className, $forik);
$st->execute();
$prev = $st->get_result()->fetch_assoc();
$st = db()->prepare('SELECT uid FROM teachers WHERE class_name = ? AND forik = ? LIMIT 1');
$st->bind_param('ss', $className, $forik);
$st->execute();
$teacher = $st->get_result()->fetch_assoc() ?: [];
$st->close();
$teacherUid = (int)($teacher['uid'] ?? 0);
if ($teacherUid <= 0) fail('UID', 'এই শিক্ষকের UID সেট করা নেই; আগে UID যোগ করুন', 422);

$slug = function (string $s): string {
    // অনুমোদিত: অক্ষর, সংখ্যা ও **মার্ক** (\p{M})। মার্ক না রাখলে বাংলার
    // ি ী ্ া ইত্যাদি ম্যাট্রা মুছে "এডমিনপরীক্ষা" → "এডম_নপর_ক_ষ" হয়ে যায়।
    $clean = preg_replace('/[^\p{L}\p{N}\p{M}]+/u', '_', $s);
    $clean = trim((string)$clean, '_');
    $clean = $clean === '' ? 'x' : mb_substr($clean, 0, 60);
    // স্লাগ বদলে গেলে ছোট হ্যাস যোগ করি — নইলে "ক/লাস" ও "ক লাস"-এর মতো
    // দুটি ভিন্ন ক্লাস-নাম একই ফোল্ডারে গিয়ে একে অন্যের ছবি মুছে ফেলত
    return $clean === $s ? $clean : $clean . '-' . substr(sha1($s), 0, 8);
};
$relDir  = 'teachers/' . $teacherUid;
$absDir  = UPLOAD_DIR . '/' . $relDir;
if (!is_dir($absDir) && !mkdir($absDir, 0755, true) && !is_dir($absDir)) {
    fail('IO', 'আপলোড-ফোল্ডার তৈরি ব্যর্থ', 500);
}
// ফাইলের নামে **শিক্ষকের নাম** (admin প্যানেল/ফাইল-ম্যানেজারে চেনা সহজ হয়);
// নাম না থাকলে আগের মতো `photo`
$fileBase = 'PHOTO';
$relPath = "$relDir/$fileBase.$ext";
$absPath = UPLOAD_DIR . '/' . $relPath;
if (!move_uploaded_file($file['tmp_name'], $absPath)) {
    fail('IO', 'ফাইল সেভ ব্যর্থ', 500);
}
if ($prev && !empty($prev['photo_path']) && $prev['photo_path'] !== $relPath) {
    $oldAbs = UPLOAD_DIR . '/' . ltrim((string)$prev['photo_path'], '/');
    if (is_file($oldAbs) && strpos($oldAbs, UPLOAD_DIR) === 0) {
        @unlink($oldAbs);
    }
}

// DB upsert — COALESCE দিয়ে খালি নাম-মোবাইলে পুরনো মান অক্ষত থাকে
$st = db()->prepare(
    'INSERT INTO teachers (class_name, forik, name_bn, name_en, mobile,
                            photo_path, mime_type, file_size, file_sha256, photo_at, photo_by)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NOW(), ?)
     ON DUPLICATE KEY UPDATE
       name_bn     = COALESCE(NULLIF(VALUES(name_bn), \'\'), name_bn),
       name_en     = COALESCE(NULLIF(VALUES(name_en), \'\'), name_en),
       mobile      = COALESCE(NULLIF(VALUES(mobile), \'\'), mobile),
       photo_path  = VALUES(photo_path),
       mime_type   = VALUES(mime_type),
       file_size   = VALUES(file_size),
       file_sha256 = VALUES(file_sha256),
       photo_at    = NOW(),
       photo_by    = VALUES(photo_by)');
// bind_param শুধু *ভেরিয়েবল* চায় (PHP 8-এ expression দিলে fatal) — তাই
// size ও user-id আগে লোকাল ভেরিয়েবলে নেওয়া হলো
$fileSize = (string)(int)($file['size'] ?? 0);
$photoBy  = (string)($user['id'] ?? '');
// ১০টি `?` (photo_at = NOW() বসে) — তাই ১০টি মান বাইন্ড করতে হয়
$st->bind_param('ssssssssss', $className, $forik, $nameBn, $nameEn, $mobile,
                $relPath, $mime, $fileSize, $sha, $photoBy);
$st->execute();

json_out(['ok' => true, 'skipped' => false, 'storage_path' => $relPath]);
