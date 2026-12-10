<?php
/**
 * GET syllabus_list.php  — পাঠ্যসূচি (সিলেবাস) তালিকা
 * GET syllabus_list.php?class=…&forik=…  — ফিল্টার
 * হেডার: Authorization: Bearer <token>
 *
 * → { ok:true, items:[ {id, class_name, forik_no, title, file_size,
 *                       file_sha256, uploaded_at} ] }
 *
 * নীতি:
 *   * ফাইল-পথ (`storage_path`) কখনো JSON-এ যায় না — ডাউনলোড আলাদা
 *     এন্ডপয়েন্টে (`syllabus_download.php?id=…`) টোকেন-গার্ডের ভেতরে।
 *   * `class` না দিলে সব ক্লাসের তালিকা (অ্যাপ নিজে গ্রুপ করে দেখায়)।
 */
require_once __DIR__ . '/config.php';

$user = require_user();

$className = trim((string)($_GET['class'] ?? ''));
$forik     = trim((string)($_GET['forik'] ?? ''));
if (mb_strlen($className) > 150 || mb_strlen($forik) > 32) {
    fail('ARGS', 'প্যারামিটার সঠিক নয়', 400);
}

$sql   = 'SELECT id, class_name, forik_no, title, file_size, file_sha256,
                 uploaded_at, updated_at
            FROM syllabus_files';
$where = [];
$types = '';
$vals  = [];
if ($className !== '') {
    $where[] = 'class_name = ?';
    $types  .= 's';
    $vals[]  = $className;
    if ($forik !== '') {
        $where[] = 'forik_no = ?';
        $types  .= 's';
        $vals[]  = $forik;
    }
}
if ($where !== []) {
    $sql .= ' WHERE ' . implode(' AND ', $where);
}
$sql .= ' ORDER BY ' . sql_class_forik_order('class_name', 'forik_no');

// টেবিল না-থাকলে `prepare()` false → `false->bind_param()` fatal (500)।
// অ্যাপের কাছে 500 মানে "সার্ভার ভাঙা"; বরং খালি তালিকা + কারণ দেওয়াই ভালো।
$st = @db()->prepare($sql);
if ($st === false) {
    json_out(['ok' => true, 'items' => [], 'warning' => 'SYLLABUS_TABLE_MISSING']);
}
if ($types !== '') {
    $st->bind_param($types, ...$vals);
}
$st->execute();
$res = $st->get_result();

$items = [];
while ($r = $res->fetch_assoc()) {
    $items[] = [
        'id'          => (int)$r['id'],
        'class_name'  => (string)$r['class_name'],
        'forik_no'    => (string)$r['forik_no'],
        'title'       => (string)$r['title'],
        'file_size'   => (int)$r['file_size'],
        'file_sha256' => (string)$r['file_sha256'],
        'uploaded_at' => (string)$r['uploaded_at'],
        'updated_at'  => (string)$r['updated_at'],
    ];
}
$st->close();

json_out(['ok' => true, 'items' => $items]);
