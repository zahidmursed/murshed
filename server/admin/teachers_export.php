<?php
/**
 * admin/teachers_export.php — শিক্ষক-তালিকা এক্সেল/CSV-তে রপ্তানি।
 *
 *   ?fmt=xlsx (ডিফল্ট) | ?fmt=csv
 *
 * ঠিক সেই ফিল্টার মেনে যা `teachers.php`-এ দেখানো হচ্ছে (q, class, forik,
 * dept, flag, photos) — ফলে যা দেখা যায়, ঠিক তাই এক্সপোর্ট হয়।
 *
 * পাথ-নিরাপত্তা: শুধু DB-তে নিবন্ধিত পথ কলামে বসায় — কোনো ফাইল রিড হয় না।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_teachers_query.php';
require_once __DIR__ . '/_xlsx_write.php';
require_admin_panel();

$fmt  = ((string)($_GET['fmt'] ?? 'xlsx')) === 'csv' ? 'csv' : 'xlsx';
$f    = teachers_filter($_GET);
$rows = teachers_fetch($f['where'], $f['params'], $f['types']);   // সব, পেজ ছাড়া
$docRows = teachers_docs_map();

$head = ['ক্রম', 'বিভাগ', 'জামাত', 'ফরিক', 'নাম', 'নাম (English)', 'UID', 'পদবি',
         'মোবাইল', 'ছবি আছে', 'ছবির সময়', 'তুলেছেন', 'ভোটার আইডি', 'ফরম'];

$sheet = [$head];
$sl = 1;
foreach ($rows as $t) {
    $key = $t['class_name'] . "\x1f" . $t['forik'];
    $docs = $docRows[$key] ?? [];
    $sheet[] = [
        $sl++,
        (string)($t['department'] ?: ''),
        (string)$t['class_name'],
        $t['forik'] === '' ? 'পুরো জামাত' : (string)$t['forik'],
        (string)($t['name_bn'] ?: ''),
        (string)($t['name_en'] ?: ''),
        !empty($t['uid']) ? (int)$t['uid'] : '',   // প্রাতিষ্ঠানিক UID
        (string)($t['designation'] ?: ''),
        (string)($t['mobile'] ?? ''),        // ০ দিয়ে শুরু — লেখাই থাকবে
        !empty($t['photo_path']) ? 'হ্যাঁ' : 'না',
        (string)($t['photo_at'] ?? ''),
        (string)($t['photo_by_name'] ?? ''),
        !empty($docs['VOTER_ID']['storage_path']) ? 'আছে' : '',
        !empty($docs['FORM']['storage_path']) ? 'আছে' : '',
    ];
}

// ফাইলের নামে তারিখ দিলে পরে চেনা যায়
$suffix = date('Ymd-His');
$safe = $f['class'] !== ''
    ? '_' . preg_replace('/[^\p{L}\p{N}]+/u', '-', $f['class'])
    : '';

if ($fmt === 'csv') {
    csv_send("teacher_list{$safe}_{$suffix}.csv", $sheet);
}

xlsx_send("teacher_list{$safe}_{$suffix}.xlsx", $sheet, [
    'sheet'    => 'শিক্ষক তালিকা',
    'widths'   => [6, 22, 24, 12, 30, 30, 8, 22, 16, 12, 20, 22, 14, 10],
    'boldHeader' => true,
]);
