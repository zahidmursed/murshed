<?php
/**
 * admin/download_zip.php — ক্লাসভিত্তিক অথবা ফিল্টারকৃত শিক্ষার্থীদের
 * পাসপোর্ট ছবি ও ডকুমেন্টস এক ক্লিকে ZIP ফাইল আকারে ডাউনলোড।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

if (!class_exists('ZipArchive')) {
    flash('err', 'সার্ভারে PHP ZipArchive এক্সটেনশন সক্রিয় নেই।');
    header('Location: report.php');
    exit;
}

$class   = trim((string)($_GET['class'] ?? ''));
$docType = strtoupper(trim((string)($_GET['type'] ?? 'PHOTO'))); // PHOTO, ALL
$missing = ((string)($_GET['missing'] ?? '')) === '1';
$search  = trim((string)($_GET['q'] ?? ''));
$docStat = (string)($_GET['docs'] ?? '');

$where  = ['s.deleted_at IS NULL', 'd.deleted_at IS NULL'];
$params = [];
$types  = '';

if ($class !== '') {
    $where[] = 's.class_name = ?';
    $params[] = $class;
    $types .= 's';
}

if ($docType === 'PHOTO') {
    $where[] = "d.doc_type = 'PHOTO'";
}

if ($search !== '' && mb_strlen($search) <= 64) {
    $like = '%' . str_replace(['%', '_'], ['\%', '\_'], $search) . '%';
    $where[] = '(s.dakhila LIKE ? OR s.stu_name LIKE ? OR s.stu_name_en LIKE ?'
             . ' OR s.forik_no LIKE ? OR s.guardian_mobile LIKE ?)';
    $types .= str_repeat('s', 5);
    array_push($params, $like, $like, $like, $like, $like);
}

if ($docStat === 'done') {
    $where[] = 's.total_docs >= 3';
} elseif ($docStat === 'partial') {
    $where[] = '(s.total_docs > 0 AND s.total_docs < 3)';
} elseif ($docStat === 'edited') {
    $where[] = 's.is_edited = 1';
}

$w = implode(' AND ', $where);

$sql = "SELECT s.dakhila, s.stu_name, s.class_name, s.forik_no,
               d.doc_type, d.storage_path
          FROM students s
          JOIN documents d ON d.dakhila = s.dakhila
         WHERE $w
         ORDER BY " . sql_class_forik_order('s.class_name', 's.forik_no')
         . ", CAST(s.dakhila AS UNSIGNED), s.dakhila, d.doc_type";

$stmt = db()->prepare($sql);
if ($params) {
    $stmt->bind_param($types, ...$params);
}
$stmt->execute();
$res = $stmt->get_result();

if ($res->num_rows === 0) {
    flash('err', 'ডাউনলোড করার মতো কোনো ছবি বা ডকুমেন্ট পাওয়া যায়নি।');
    header('Location: ' . ($_SERVER['HTTP_REFERER'] ?? 'report.php'));
    exit;
}

// অস্থায়ী ZIP তৈরি
$tempZip = tempnam(sys_get_temp_dir(), 'dakhila_zip_');
$zip = new ZipArchive();
if ($zip->open($tempZip, ZipArchive::CREATE | ZipArchive::OVERWRITE) !== true) {
    flash('err', 'ZIP ফাইল তৈরি ব্যর্থ হয়েছে।');
    header('Location: report.php');
    exit;
}

$count = 0;
while ($row = $res->fetch_assoc()) {
    $abs = upload_abs_path((string)$row['storage_path']);
    if ($abs === null || !is_file($abs)) {
        continue;
    }
    
    $dakhila = preg_replace('/[^a-zA-Z0-9_\-]/', '_', (string)$row['dakhila']);
    $cls = trim((string)$row['class_name']);
    $folder = $cls !== '' ? preg_replace('/[\\/\\\\:*?"<>|]/', '_', $cls) : 'Unassigned';
    $ext = pathinfo($abs, PATHINFO_EXTENSION);
    $type = (string)$row['doc_type'];

    // জিপ ফাইলের অভ্যন্তরে পাথ ও ফাইলের নাম
    // উদাহরণ: নাহুম/1001_PHOTO.jpg অথবা এক ক্লাস হলে সরাসরি 1001_মুহাম্মদ.jpg
    $stuName = preg_replace('/[\\/\\\\:*?"<>|]/', '_', trim((string)$row['stu_name']));
    if ($docType === 'PHOTO') {
        $entryName = "{$folder}/{$dakhila}_{$stuName}.{$ext}";
    } else {
        $entryName = "{$folder}/{$dakhila}_{$type}.{$ext}";
    }

    $zip->addFile($abs, $entryName);
    $count++;
}

$zip->close();

if ($count === 0) {
    @unlink($tempZip);
    flash('err', 'ডিস্কে কোনো সংরক্ষিত ছবি পাওয়া যায়নি।');
    header('Location: ' . ($_SERVER['HTTP_REFERER'] ?? 'report.php'));
    exit;
}

$outName = 'photos_' . ($class !== '' ? preg_replace('/[^a-zA-Z0-9_\-\x{0980}-\x{09FF}]/u', '_', $class) : 'all') . '_' . date('Ymd_His') . '.zip';

header('Content-Type: application/zip');
header('Content-Disposition: attachment; filename="' . $outName . '"');
header('Content-Length: ' . filesize($tempZip));
header('Cache-Control: no-cache, no-store, must-revalidate');
header('Pragma: no-cache');
header('Expires: 0');
header('X-Content-Type-Options: nosniff');

if (ob_get_level()) {
    ob_end_clean();
}

readfile($tempZip);
@unlink($tempZip);
exit;
