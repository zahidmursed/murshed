<?php
/**
 * tool/import_students_to_mysql.php
 * ----------------------------------------------------------------
 * অ্যাপের বাইরের (bundled) ছাত্র-তালিকা → সার্ভারের MySQL `students` টেবিলে।
 *
 * কেন দরকার: অ্যাপে admin-অ্যাকাউন্ট দিয়ে তালিকা push করা যায় (`push_students.php`),
 * কিন্তু admin-লগইন/APK ছাড়াই যদি সার্ভারে তালিকা বসানো দরকার হয় (যেমন ফোন থেকে
 * ছবি আপলোড শুরু করার আগে), তখন এই CLI স্ক্রিপ্টটি ব্যবহার করুন। ছবি-আপলোডে
 * admin লাগে না — শুধু ছাত্রটির সার্ভারে থাকা লাগে (`push_doc.php` → NO_STUDENT)।
 *
 * ব্যবহার (রিপো-রুট থেকে):
 *   php tool/import_students_to_mysql.php --out=_db_backup/students.sql
 *   cmd /c "D:\xampp\mysql\bin\mysql.exe -u root --default-character-set=utf8mb4 dakhila_camera < _db_backup\students.sql"
 *
 * নিরাপত্তা-নীতি:
 *   * কখনোই DELETE/TRUNCATE করে না — `ON DUPLICATE KEY UPDATE` (upsert) মাত্র।
 *   * `deleted_at` ছোঁয় না (কেউ softly-delete করা থাকলে সেটাই থাকে)।
 *   * JSON-এর অজানা কলাম (BEFAQ_REG ইত্যাদি) উপেক্ষা করা হয় — সার্ভার স্কিমায় নেই।
 *   * সামারি STDERR-এ যায়, তাই `--out` ছাড়া stdout নিরাপদে redirect করা যায়।
 */

$opts = getopt('', ['in::', 'out::', 'batch::']);
$in   = $opts['in']  ?? __DIR__ . '/../assets/StudentList-2026_Original.json';
$out  = $opts['out'] ?? null;
$batchSize = max(1, (int)($opts['batch'] ?? 200));

// JSON কী → সার্ভার কলাম (schema.sql-এর students টেবিল)
const COLUMN_MAP = [
    'STU_NAME'            => 'stu_name',
    'CLASS_NAME'          => 'class_name',
    'CLASS_LEVEL'         => 'class_level',
    'FORIK_NO'            => 'forik_no',
    'FATHER_NAME'         => 'father_name',
    'MOTHER_NAME'         => 'mother_name',
    'STU_NAME_ENG'        => 'stu_name_en',
    'STU_NAME_ARA'        => 'stu_name_ar',
    'FATHER_NAME_ENG'     => 'father_name_en',
    'FATHER_NAME_ARA'     => 'father_name_ar',
    'MOTHER_NAME_ENG'     => 'mother_name_en',
    'MOTHER_NAME_ARA'     => 'mother_name_ar',
    'BIRTH_DATE'          => 'birth_date',
    'BIRTH_CERTIFICATE_NO' => 'birth_certificate_no',
    'AVG_NUM_MONTH'       => 'avg_num_month',
    'AVG_NUM_1ST'         => 'avg_num_1st',
    'AVG_NUM_2ND'         => 'avg_num_2nd',
    'AVG_NUM_FINAL'       => 'avg_num_final',
    'PAR_ADD_VILL'        => 'address_vill',
    'PAR_ADD_PO'          => 'address_po',
    'PAR_ADD_PS'          => 'address_ps',
    'PAR_ADD_DIST'        => 'address_dist',
    'GAR_MOB_NO'          => 'guardian_mobile',
    'DAKHILA_YEAR'        => 'dakhila_year',
];

const KEY_COLUMN = 'dakhila';

if (!is_file($in)) {
    fwrite(STDERR, "ইনপুট JSON পাওয়া যায়নি: $in\n");
    exit(1);
}
$raw = file_get_contents($in);
$rows = json_decode($raw, true);
if (!is_array($rows)) {
    fwrite(STDERR, "ইনপুট JSON পড়া গেল না (বৈধ অ্যারে নয়)\n");
    exit(1);
}

/** SQL-স্ট্রিং escape (বাংলা/আরবী অক্ষত থাকে — utf8mb4) */
function esc(string $v): string {
    $v = str_replace(["\r\n", "\r", "\n", "\t"], ' ', $v);
    $v = trim($v);
    return "'" . str_replace(['\\', "'"], ['\\\\', "''"], $v) . "'";
}

$cols = [KEY_COLUMN, ...array_values(COLUMN_MAP)];
$updates = implode(', ', array_map(
    fn($c) => "$c = VALUES($c)", array_values(COLUMN_MAP)));

$buffer = [];
$written = 0;
$skipped = 0;
$noDakhila = 0;
$yearCounts = [];

$fh = $out ? fopen($out, 'wb') : STDOUT;
if (!$fh) { fwrite(STDERR, "আউটপুট ফাইল খোলা গেল না: $out\n"); exit(1); }

fwrite($fh, "-- Jamiatussunnah Apps — bundled ছাত্র-তালিকা থেকে সার্ভারের students টেবিলে\n");
fwrite($fh, "-- উৎস: " . basename($in) . " · তৈরি: " . date('Y-m-d H:i:s') . "\n");
fwrite($fh, "SET NAMES utf8mb4;\n\n");

foreach ($rows as $r) {
    if (!is_array($r)) { $skipped++; continue; }
    $key = trim((string)($r['DAKHILA'] ?? ''));
    if ($key === '') { $noDakhila++; continue; }

    $values = [esc($key)];
    foreach (COLUMN_MAP as $jsonKey => $_) {
        if (!array_key_exists($jsonKey, $r)) { $values[] = 'NULL'; continue; }
        $v = $r[$jsonKey];
        if (is_bool($v)) $v = $v ? '1' : '0';
        if ($v === null || $v === '') { $values[] = 'NULL'; continue; }  // খালি = NULL
        $values[] = esc((string)$v);
    }
    $buffer[] = '(' . implode(', ', $values) . ')';
    $written++;
    $y = trim((string)($r['DAKHILA_YEAR'] ?? ''));
    if ($y !== '') $yearCounts[$y] = ($yearCounts[$y] ?? 0) + 1;

    if (count($buffer) >= $batchSize) {
        fwrite($fh, "INSERT INTO students (" . implode(', ', $cols) . ") VALUES\n"
            . implode(",\n", $buffer)
            . "\nON DUPLICATE KEY UPDATE $updates;\n");
        $buffer = [];
    }
}
if ($buffer) {
    fwrite($fh, "INSERT INTO students (" . implode(', ', $cols) . ") VALUES\n"
        . implode(",\n", $buffer)
        . "\nON DUPLICATE KEY UPDATE $updates;\n");
}
if ($out) fclose($fh);

fwrite(STDERR, "✓ SQL তৈরি: $written রো"
    . ($out ? " → $out" : " (stdout)")
    . ($skipped ? " · অ-অ্যারে: $skipped" : '')
    . ($noDakhila ? " · দাখিলা-হীন: $noDakhila" : '') . "\n");
if ($yearCounts) {
    $parts = [];
    foreach ($yearCounts as $y => $c) $parts[] = "$y=$c";
    fwrite(STDERR, "  দাখিলা-বর্ষ: " . implode(', ', $parts) . "\n");
}
