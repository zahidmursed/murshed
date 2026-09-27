<?php
/**
 * admin/results_template.php — খালি ফাইলের নমুনা (টেমপ্লেট) তৈরি করে পাঠায়।
 *
 *   ?f=csv  → টেক্সট (এক্সেলেও খোলা যায়)
 *   ?f=xlsx → আসল এক্সেল-ফাইল (ZipArchive + XML, কোনো লাইব্রেরি ছাড়া)
 *
 * কেন আলাদা ফাইল রাখা হলো না: প্রজেক্টের রুট `.htaccess` স্বাভাবিকভাবেই
 * `.xlsx/.xls` ফাইল **ডাউনলোড বন্ধ** রাখে (সোর্স-কোড সুরক্ষা)। সেই নিয়ম
 * দুর্বল না করেই টেমপ্লেট PHP দিয়ে তৈরি করে পাঠানো হচ্ছে।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_admin_panel();

$fmt = ((string)($_GET['f'] ?? 'xlsx')) === 'csv' ? 'csv' : 'xlsx';
$name = $fmt === 'csv' ? 'results_template.csv' : 'results_template.xlsx';

// মাত্র শিরোনাম-সারি + দুটি নমুনা-সারি (আসল দাখিলা নম্বর বসিয়ে ফাইল করুন)
$rows = [
    ['দাখিলা', 'প্রাপ্ত নম্বর'],
    ['281', ''],
    ['282', ''],
];

if ($fmt === 'csv') {
    header('Content-Type: text/csv; charset=UTF-8');
    header('Content-Disposition: attachment; filename="' . $name . '"');
    header('Cache-Control: no-store');
    // BOM, যাতে এক্সেলে খুললে বাংলা ঠিকমতো দেখায়
    echo "\xEF\xBB\xBF";
    $out = fopen('php://output', 'w');
    foreach ($rows as $r) {
        fputcsv($out, $r);
    }
    fclose($out);
    exit;
}

// ---- xlsx (একটি ছোট ZIP প্যাকেজ) ----
if (!class_exists('ZipArchive')) {
    flash('এই সার্ভারে zip extension নেই — php.ini-তে extension=zip চালু করুন।', 'err');
    redirect('import_results.php');
}

$tmp = tempnam(sys_get_temp_dir(), 'tpl');
$zip = new ZipArchive();
$zip->open($tmp, ZipArchive::CREATE | ZipArchive::OVERWRITE);

$sheet = '';
$r = 1;
foreach ($rows as $row) {
    $sheet .= '<row r="' . $r . '">';
    $col = 'A';
    foreach ($row as $v) {
        $sheet .= '<c r="' . $col . $r . '" t="inlineStr"><is><t>'
            . htmlspecialchars((string)$v, ENT_XML1 | ENT_QUOTES, 'UTF-8')
            . '</t></is></c>';
        $col++;
    }
    $sheet .= '</row>';
    $r++;
}

$zip->addFromString('[Content_Types].xml',
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    . '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
    . '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
    . '<Default Extension="xml" ContentType="application/xml"/>'
    . '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
    . '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
    . '</Types>');
$zip->addFromString('_rels/.rels',
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    . '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    . '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
    . '</Relationships>');
$zip->addFromString('xl/workbook.xml',
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    . '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"'
    . ' xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
    . '<sheets><sheet name="নম্বর" sheetId="1" r:id="rId1"/></sheets></workbook>');
$zip->addFromString('xl/_rels/workbook.xml.rels',
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    . '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    . '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
    . '</Relationships>');
$zip->addFromString('xl/worksheets/sheet1.xml',
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    . '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
    . '<sheetData>' . $sheet . '</sheetData></worksheet>');
$zip->close();

header('Content-Type: application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
header('Content-Disposition: attachment; filename="' . $name . '"');
header('Content-Length: ' . (string)filesize($tmp));
header('Cache-Control: no-store');
readfile($tmp);
@unlink($tmp);
exit;
