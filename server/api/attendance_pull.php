<?php
/**
 * GET attendance_pull.php?from=YYYY-MM-DD&to=YYYY-MM-DD&class=&forik=
 * হেডার: Authorization: Bearer <token>
 * → {ok, from, to, now, clamped, truncated, marks:[
 *      {att_date, dakhila, class_name, forik_no, status, marked_by,
 *       marked_at, updated_at}, …]}
 *
 * কাজ: অ্যাপের অফলাইন-কপি হালনাগাদ। `class`/`forik` খালি = সব; `forik=none`
 * = ফরিক-ছাড়া ছাত্র। `from`/`to` না দিলে চলতি মাস; উল্টো হলে অদলবদল; ৩৬৬
 * দিনের বেশি হলে `to`-র ৩৬৫ দিন আগে থেকে (অ্যাডমিন-রিপোর্টের নিয়মই)।
 *
 * রেঞ্জ-ভিত্তিক কেন (chat-এর `since` ডেল্টা নয়): হাজিরা মাস/নির্দিষ্ট তারিখ
 * ধরে দেখা হয়, আর `attendance`-এ `updated_at`-এর ইনডেক্স নেই — নতুন ইনডেক্স
 * ছাড়া ডেল্টা-স্ক্যান বড় টেবিলে ধীর হতে পারত। মাসের রেঞ্জ বাউন্ডেড, তাই
 * সর্বদা ঠিক ফল দেয়; অ্যাপ লোকাল `pending=1` সারি কখনো সার্ভারে চাপা দেয় না।
 *
 * `period = ''` কেবল — বর্তমানে দিন-ভিত্তিক হাজিরা; সাবজেক্ট/পিরিয়ড-ভিত্তিক
 * হাজিরা ভবিষ্যতে একই টেবিলে যোগ করা যাবে, তখন `period` প্যারামিটার আসবে।
 */
require_once __DIR__ . '/config.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'GET') {
    fail('METHOD', 'GET প্রয়োজন', 405);
}

$user = require_user();

// তারিখ-যাচাই ও সীমা অ্যাডমিন-প্যানেলের হুবহু ফাংশন দিয়ে — দুই দিকে ভিন্ন
// নিয়ম হলে একই দিন দুই জায়গায় ভিন্ন দেখাত।
require_once dirname(__DIR__) . '/admin/_attendance_query.php';

$fromRaw = trim((string)($_GET['from'] ?? ''));
$toRaw   = trim((string)($_GET['to'] ?? ''));

$from = $fromRaw === '' ? date('Y-m-01') : attendance_valid_date($fromRaw);
$to   = $toRaw === '' ? date('Y-m-d') : attendance_valid_date($toRaw);

if ($from === null || $to === null) {
    fail('ARGS', 'from/to=YYYY-MM-DD দিন', 400);
}

if ($from > $to) {
    $swap = $from;
    $from = $to;
    $to   = $swap;
}

$clamped = false;
if ((int)floor((strtotime($to) - strtotime($from)) / 86400) > 365) {
    $from = date('Y-m-d', strtotime($to . ' -365 days'));
    $clamped = true;
}

// স্কোপ — অ্যাডমিন-ফ্যান্টারের ফিল্টার নিয়ম। অতি-লম্বা মান কেটে ফেলা হয়।
$class = trim((string)($_GET['class'] ?? ''));
if (mb_strlen($class) > 190) {
    $class = mb_substr($class, 0, 190);
}
$forik = trim((string)($_GET['forik'] ?? ''));
if ($forik !== '' && $forik !== 'none' && mb_strlen($forik) > 32) {
    $forik = '';
}

$where  = ["a.period = ''", 'a.att_date BETWEEN ? AND ?'];
$params = [$from, $to];
$types  = 'ss';

if ($class !== '') {
    $where[]  = 'a.class_name = ?';
    $params[] = $class;
    $types   .= 's';
}
if ($forik === 'none') {
    $where[] = "a.forik_no = ''";
} elseif ($forik !== '') {
    $where[]  = 'a.forik_no = ?';
    $params[] = $forik;
    $types   .= 's';
}

// সার্ভার-সময় আগে নেওয়া (কুয়েরির পরে নিলে মাঝ-ফাঁকে লেখা রো পরের পুলে
// বাদ পড়তে পারত — chat/pull-এর একই নীতি)।
$now = (string)(db()->query('SELECT NOW() AS n')->fetch_assoc()['n'] ?? '');

// ২০০০০-এর বেশি হলে ক্লায়েন্টের পক্ষে এক রেসপন্স ভারী; কেটে `truncated`
// জানানো হয়, যাতে অ্যাপ ছোট রেঞ্জে আবার চাইতে পারে।
$cap  = 20000;
$stmt = db()->prepare(
    'SELECT a.att_date, a.dakhila, a.class_name, a.forik_no, a.status,
            a.marked_by, a.marked_at, a.updated_at
       FROM attendance a
      WHERE ' . implode(' AND ', $where) . '
      ORDER BY a.att_date, CAST(a.dakhila AS UNSIGNED), a.dakhila
      LIMIT ' . ($cap + 1));
$stmt->bind_param($types, ...$params);
$stmt->execute();
$marks = $stmt->get_result()->fetch_all(MYSQLI_ASSOC);
$stmt->close();

$truncated = count($marks) > $cap;
if ($truncated) {
    array_pop($marks);
}

json_out([
    'ok'        => true,
    'from'      => $from,
    'to'        => $to,
    'now'       => $now,
    'clamped'   => $clamped,
    'truncated' => $truncated,
    'marks'     => $marks,
]);
