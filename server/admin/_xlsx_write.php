<?php
/**
 * admin/_xlsx_write.php — ছোট xlsx-লেখক (কোনো লাইব্রেরি ছাড়াই)।
 *
 * `.xlsx` আসলে একটি ZIP যার ভেতরে XML — তাই `ZipArchive` দিয়েই লেখা যায়
 * (Composer/PhpSpreadsheet লাগে না, cPanel-এ `composer install` করতে হয় না)।
 *
 * সমর্থিত: সাধারণ লেখা (inlineStr), সংখ্যা, বোল্ড-শিরোনাম, বরফ-করা প্রথম
 * সারি (freeze pane) ও কলাম-প্রস্থ। সূত্র/ছবি/একাধিক শিট নেই — তালিকা
 * এক্সপোর্টের জন্য যা দরকার, ঠিক তা-ই।
 */
declare(strict_types=1);

/** XML-নিরাপদ লেখা (কন্ট্রোল-ক্যারেক্টার বাদ — নইলে Excel ফাইল খুলবে না) */
function xlsx_esc(string $s): string
{
    // অসমর্থিত কন্ট্রোল-ক্যারেক্টার (tab/newline ছাড়া) বাদ দেওয়া জরুরি
    $s = preg_replace('/[\x00-\x08\x0B\x0C\x0E-\x1F]/u', '', $s) ?? '';
    if (mb_strlen($s) > 32000) $s = mb_substr($s, 0, 32000);
    return htmlspecialchars($s, ENT_XML1 | ENT_QUOTES, 'UTF-8');
}

/** কলাম-সংখ্যা → অক্ষ (0 → A, 26 → AA) */
function xlsx_col(int $i): string
{
    $s = '';
    $i++;
    while ($i > 0) {
        $m = ($i - 1) % 26;
        $s = chr(65 + $m) . $s;
        $i = (int)(($i - $m) / 26);
    }
    return $s;
}

/** একটি মান কি সংখ্যা-সেল হওয়া উচিত? (মোবাইল/দাখিলা লেখা-ই থাকুক) */
function xlsx_is_number($v): bool
{
    if (is_int($v) || is_float($v)) return true;
    if (!is_string($v)) return false;
    $t = trim($v);
    if ($t === '') return false;
    // শূন্য দিয়ে শুরু (০২৮১) বা + থাকলে লেখা হিসেবে রাখা ভালো
    if ($t[0] === '+' || ($t[0] === '0' && strlen($t) > 1)) return false;
    return is_numeric($t);
}

/**
 * xlsx তৈরি করে সরাসরি ব্রাউজারে পাঠায় (download)।
 *
 * @param string $filename  ফাইলের নাম (.xlsx)
 * @param array  $rows      [[মান, মান…], …] — প্রথম সারি শিরোনাম
 * @param array  $opts      sheet (নাম), widths (কলাম-প্রস্থ), boldHeader (bool)
 */
function xlsx_send(string $filename, array $rows, array $opts = []): void
{
    if (!class_exists('ZipArchive')) {
        http_response_code(500);
        exit('এই সার্ভারে zip extension নেই (php.ini-তে extension=zip চালু করুন)।');
    }
    $sheetName = (string)($opts['sheet'] ?? 'Sheet1');
    $widths    = $opts['widths'] ?? [];
    $bold      = (bool)($opts['boldHeader'] ?? true);

    $sheetName = preg_replace('/[\\\\\/\?\*\[\]:]/', ' ', $sheetName) ?? 'Sheet1';
    if (mb_strlen($sheetName) > 31) $sheetName = mb_substr($sheetName, 0, 31);

    $sheet = '';
    $r = 1;
    foreach ($rows as $row) {
        $cells = '';
        $c = 0;
        foreach ($row as $v) {
            $ref = xlsx_col($c) . $r;
            $style = ($r === 1 && $bold) ? ' s="1"' : '';
            if ($v === null || $v === '') {
                // খালি ঘর একেবারে বাদ (ছোট ফাইল)
            } elseif (xlsx_is_number($v)) {
                $cells .= '<c r="' . $ref . '"' . $style . '><v>' . xlsx_esc((string)$v) . '</v></c>';
            } else {
                $cells .= '<c r="' . $ref . '"' . $style
                    . ' t="inlineStr"><is><t xml:space="preserve">'
                    . xlsx_esc((string)$v) . '</t></is></c>';
            }
            $c++;
        }
        if ($cells !== '') $sheet .= '<row r="' . $r . '">' . $cells . '</row>';
        $r++;
    }
    if ($sheet === '') $sheet = '<row r="1"/>';

    $cols = '';
    if ($widths) {
        $cols = '<cols>';
        foreach ($widths as $i => $w) {
            $cols .= '<col min="' . ($i + 1) . '" max="' . ($i + 1) . '" width="'
                . (float)$w . '" customWidth="1"/>';
        }
        $cols .= '</cols>';
    }

    $sheetXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        . '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        // প্রথম সারি বরফ করা — বড় তালিকা স্ক্রল করলেও শিরোনাম দেখা যায়
        . '<sheetViews><sheetView workbookViewId="0">'
        . '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>'
        . '</sheetView></sheetViews>'
        . '<sheetFormatPr defaultRowHeight="15"/>'
        . $cols
        . '<sheetData>' . $sheet . '</sheetData></worksheet>';

    $tmp = tempnam(sys_get_temp_dir(), 'xls');
    $zip = new ZipArchive();
    if ($zip->open($tmp, ZipArchive::CREATE | ZipArchive::OVERWRITE) !== true) {
        http_response_code(500);
        exit('ফাইল তৈরি করা যায়নি।');
    }
    $zip->addFromString('[Content_Types].xml',
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        . '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        . '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        . '<Default Extension="xml" ContentType="application/xml"/>'
        . '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        . '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        . '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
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
        . '<sheets><sheet name="' . xlsx_esc($sheetName) . '" sheetId="1" r:id="rId1"/></sheets>'
        . '</workbook>');
    $zip->addFromString('xl/_rels/workbook.xml.rels',
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        . '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        . '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
        . '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
        . '</Relationships>');
    // একটি সাধারণ আর একটি বোল্ড ফন্ট (শিরোনাম-সারির জন্য)
    $zip->addFromString('xl/styles.xml',
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        . '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        . '<fonts count="2">'
        . '<font><sz val="11"/><name val="Calibri"/></font>'
        . '<font><b/><sz val="11"/><name val="Calibri"/></font>'
        . '</fonts>'
        . '<fills count="2">'
        . '<fill><patternFill patternType="none"/></fill>'
        . '<fill><patternFill patternType="gray125"/></fill>'
        . '</fills>'
        . '<borders count="1"><border/></borders>'
        . '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
        . '<cellXfs count="2">'
        . '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
        . '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
        . '</cellXfs>'
        . '</styleSheet>');
    $zip->addFromString('xl/worksheets/sheet1.xml', $sheetXml);
    $zip->close();

    header('Content-Type: application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    header('Content-Disposition: attachment; filename="' . $filename . '"');
    header('Content-Length: ' . (string)filesize($tmp));
    header('Cache-Control: no-store');
    readfile($tmp);
    @unlink($tmp);
    exit;
}

/** একই সারি-তালিকা CSV হিসেবে পাঠায় (এক্সেল ছাড়া দেখার বিকল্প) */
function csv_send(string $filename, array $rows): void
{
    header('Content-Type: text/csv; charset=UTF-8');
    header('Content-Disposition: attachment; filename="' . $filename . '"');
    header('Cache-Control: no-store');
    echo "\xEF\xBB\xBF"; // BOM — এক্সেলে বাংলা ঠিক দেখায়
    $out = fopen('php://output', 'w');
    foreach ($rows as $r) {
        fputcsv($out, $r);
    }
    fclose($out);
    exit;
}
