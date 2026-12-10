<?php
/**
 * GET pull.php?since=YYYY-MM-DD HH:MM:SS
 * হেডার: Authorization: Bearer <token>
 * → {ok, now, students:[...], documents:[...]}  (deleted_at-সহ soft-delete প্রচার)
 * `since` না দিলে সব সক্রিয় রেকর্ড (প্রথম সিঙ্ক)।
 */
require_once __DIR__ . '/config.php';

$user = require_user();

$since = $_GET['since'] ?? null;
$students  = [];
$documents = [];
$teachers = []; // v16: শিক্ষক-তালিকা ও তাঁদের ছবি (সবসময় থাকে, খালি হতে পারে)
$teacherDocs = []; // v17: শিক্ষকের ডকুমেন্ট (ভোটার আইডি/ফরম)

// `teacher_docs` টেবিল এখনো না থাকলে (পুরনো স্কিমা) শুধু টেবিলটি বাদ দিই
// — ফোনের নতুন সিঙ্ক-ক্লায়েন্ট টেবিল না দেখে চুপচাপ চলে।
$hasTDoc = (int)(db()->query(
    "SELECT COUNT(*) AS c FROM information_schema.tables
     WHERE table_schema = DATABASE() AND table_name = 'teacher_docs'"
)->fetch_assoc()['c'] ?? 0) > 0;

// সার্ভারের সময় আগে নেওয়া হয়: `since` হিসেবে এটাই ফেরত যায়, আর পরে নিলে
// কুয়েরির মাঝ-ফাঁকে আপডেট হওয়া রেকর্ড পরের delta-তে চিরকালের মতো বাদ পড়ত
// (SELECT-এর পরে কিন্তু NOW()-এর আগে লেখা রো কোনো রেসপন্সেই আসত না)।
$now = db()->query('SELECT NOW() AS n')->fetch_assoc()['n'];

if ($since && preg_match('/^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}/', $since)) {
    // delta: শুধু `since`-এর পরে বদলানো রেকর্ড (মুছে-ফেলা/soft-delete-ও ধরা পড়ে)
    $ts = str_replace('T', ' ', substr($since, 0, 19));
    $stmt = db()->prepare('SELECT * FROM students WHERE updated_at > ? ORDER BY updated_at');
    $stmt->bind_param('s', $ts);
    $stmt->execute();
    $students = $stmt->get_result()->fetch_all(MYSQLI_ASSOC);

    $stmt = db()->prepare('SELECT * FROM documents WHERE updated_at > ? ORDER BY updated_at');
    $stmt->bind_param('s', $ts);
    $stmt->execute();
    $documents = $stmt->get_result()->fetch_all(MYSQLI_ASSOC);

    // শিক্ষক-তালিকা + ছবি — একই ডেল্টা নিয়মে
    $stmt = db()->prepare('SELECT * FROM teachers WHERE updated_at > ? ORDER BY updated_at');
    $stmt->bind_param('s', $ts);
    $stmt->execute();
    $teachers = $stmt->get_result()->fetch_all(MYSQLI_ASSOC);
} else {
    // প্রথম সিঙ্ক: সব (deleted_at NULL হোক বা না হোক — ফোনে মুছে-ফেলার প্রচার দরকার)
    $students = db()->query('SELECT * FROM students ORDER BY dakhila')
        ->fetch_all(MYSQLI_ASSOC);
    $documents = db()->query('SELECT * FROM documents ORDER BY dakhila, doc_type')
        ->fetch_all(MYSQLI_ASSOC);
    $teachers = db()->query('SELECT * FROM teachers ORDER BY ' . sql_class_forik_order('class_name', 'forik'))
        ->fetch_all(MYSQLI_ASSOC);
}
if ($hasTDoc) {
    if ($since && preg_match('/^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}/', $since)) {
        $ts = str_replace('T', ' ', substr($since, 0, 19));
        $stmt = db()->prepare('SELECT * FROM teacher_docs WHERE updated_at > ? ORDER BY updated_at');
        $stmt->bind_param('s', $ts);
        $stmt->execute();
        $teacherDocs = $stmt->get_result()->fetch_all(MYSQLI_ASSOC);
    } else {
        $teacherDocs = db()->query(
            'SELECT * FROM teacher_docs ORDER BY ' . sql_class_forik_order('class_name', 'forik') . ', doc_type')
            ->fetch_all(MYSQLI_ASSOC);
    }
}

// সার্ভারের সময় — উপরে নেওয়া `$now`-ই ফেরত যায় (delta-র জন্য)
// সার্ভারের সময় — উপরে নেওয়া `$now`-ই ফেরত যায় (delta-র জন্য)

// ---- সার্ভার-সাইড সিঙ্ক-সেশন রেকর্ড ----
// এটি আগে কখনোই হত না (টেবিল ছিল, কেউ লেখত না) — ফলে অ্যাডমিনের "সিঙ্ক লগ"
// পেজ সবসময় খালি থাকত। এখন প্রতিটি pull-এ একটি সারি যায়, তাই কে কখন
// কত ডেটা নিয়েছে তা দেখা যায়। লেখা ব্যর্থ হলেও pull চলবে (সিঙ্ক ভাঙা উচিত নয়)।
try {
    $st = db()->prepare(
        'INSERT INTO sync_log (user_id, device_id, device_manufacturer, device_model,
                               android_version, sdk_int, app_version, abi, ip,
                               students_rev, documents_rev, failures)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)');
    // bind_param()-এ ভ্যারিয়েবল দিতে হয় (by-reference) — ক্যাস্ট-এক্সপ্রেশন
    // দিলে PHP fatal দেয়, আর চারপাশের try/catch সেটি লুকিয়ে দেয়।
    $sUid  = (string)($user['id'] ?? '');
    $sDev  = (string)($user['tk_device_id'] ?? '');
    $sMfr  = (string)($user['tk_device_manufacturer'] ?? '');
    $sMod  = (string)($user['tk_device_model'] ?? '');
    $sAnd  = (string)($user['tk_android_version'] ?? '');
    $iSdk  = (int)($user['tk_sdk_int'] ?? 0);
    $sApp  = (string)($user['tk_app_version'] ?? '');
    $sAbi  = (string)($user['tk_abi'] ?? '');
    $sIp   = substr((string)($_SERVER['REMOTE_ADDR'] ?? ''), 0, 45);
    $iStu  = count($students);
    $iDoc  = count($documents);
    $st->bind_param('sssssisssii', $sUid, $sDev, $sMfr, $sMod, $sAnd,
        $iSdk, $sApp, $sAbi, $sIp, $iStu, $iDoc);
    $st->execute();
    $st->close();
} catch (Throwable $e) {
    // নীরবে এড়ানো
}

json_out([
    'ok'        => true,
    'now'       => $now,
    'students'  => $students,
    'documents' => $documents,
    'teachers'  => $teachers,
    'teacher_docs' => $teacherDocs,
]);
