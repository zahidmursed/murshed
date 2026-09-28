<?php
/**
 * POST push_teachers.php          হেডার: Authorization: Bearer <token>
 * বডি (JSON): {"teachers":[{"class_name":"…","forik":"1",
 *                          "name_bn":"…","name_en":"…","mobile":"…",
 *                          "uid":132,"department":"কিতাব বিভাগ",
 *                          "designation":"মুহাদ্দিস"}, …]}
 *
 * শিক্ষক-তালিকা (নাম/মোবাইল + প্রাতিষ্ঠানিক UID/বিভাগ/পদবি) সার্ভারে পাঠায় —
 * **ছবি ছাড়াই**। আগে শুধু `push_teacher.php` (ছবিসহ) সার্ভারে সারি বানাত,
 * ফলে ছবি-নেই শিক্ষক কখনো admin-প্যানেলে দেখা যেত না। এখন অ্যাপ প্রতিবার
 * সিঙ্কে পুরো তালিকা একসাথে পাঠায় (ছোট তালিকা — একটি JSON রিকোয়েস্ট)।
 *
 * ছবির কলাম ছোঁয়া হয় না (photo_path/mime/size/sha/photo_at/photo_by) —
 * ফলে ছবি-আপলোড পথের কাজ নষ্ট হয় না।
 *
 * নিরাপত্তা: টোকেন-গার্ড (লগইন করা যে কেউ — অ্যাপ মূলত শিক্ষকের ফোনেই
 * চলে), প্রতি ব্যাচ ৫০০ সারি, দৈর্ঘ্য-সীমা, ইনপুট-যাচাই ও ছেঁকে দেওয়া,
 * prepared-statement।
 */
require_once __DIR__ . '/config.php';

$user = require_user();
// টোকেন-যাচাই যথেষ্ট — অ্যাপ **শিক্ষকের** ফোন থেকেই সিঙ্ক করে, তাই admin-এর
// বাধ্যতামূলক হলে ফিচারটি কখনো কাজই করত না। এখানে যে ডিগ্রিতে তথ্য
// লেখা হচ্ছে (`push_doc`/`push_teacher`-এর মতোই) সেই স্তরেই রাখা হলো —
// ছবির কলাম কখনো ছোঁয়া হয় না, শুধু নাম/মোবাইল হালনাগাদ হয়।

$in     = body();
$list   = $in['teachers'] ?? ($in['rows'] ?? []);
$isList = is_array($list);

$rows = [];
if ($isList) {
    // PHP 7.4-সামঞ্জস্য: array_is_list() 8.1+ — নিজে চেক করি
    $isSeq = array_keys($list) === range(0, count($list) - 1);
    $rows  = $isSeq ? $list : [];
} elseif (isset($in['class_name']) || isset($in['className'])) {
    $rows = [$in]; // একটি শিক্ষককে একাও পাঠানো যাবে
}

if (!$rows) {
    json_out(['ok' => false, 'error' => 'EMPTY', 'saved' => 0], 400);
}

$rows = array_slice($rows, 0, 500);

$clean = function (array $r): ?array {
    $cls = trim((string)($r['class_name'] ?? $r['className'] ?? ''));
    $frk = trim((string)($r['forik'] ?? $r['forik_no'] ?? ''));
    if ($cls === '' || mb_strlen($cls) > 150 || mb_strlen($frk) > 32) return null;
    $pick = function ($k1, $k2) use ($r): string {
        $v = trim((string)($r[$k1] ?? $r[$k2] ?? ''));
        if (mb_strlen($v) > 190) $v = mb_substr($v, 0, 190);
        // কন্ট্রোল-ক্যারেক্টার বাদ (ডিসপ্লে-এ নষ্ট লেখা যায় না)
        return trim(preg_replace('/[\x00-\x1F\x7F]/u', '', $v) ?? '');
    };
    // প্রাতিষ্ঠানিক UID — সংখ্যা না হলে (বা ০/ঋণাত্মক) null
    $uidRaw = trim((string)($r['uid'] ?? $r['UID'] ?? $r['uid_no'] ?? ''));
    $uid    = ($uidRaw !== '' && ctype_digit($uidRaw) && (int)$uidRaw > 0)
        ? (int)$uidRaw : null;
    return [
        $cls,
        $frk,
        $pick('name_bn', 'nameBn'),
        $pick('name_en', 'nameEn'),
        mb_substr(preg_replace('/[^0-9+]/', '', (string)($r['mobile'] ?? '')) ?? '', 0, 32),
        $uid,
        $pick('department', 'dept'),
        $pick('designation', 'desig'),
    ];
};

$sql = 'INSERT INTO teachers
          (class_name, forik, name_bn, name_en, mobile, uid, department, designation)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE
          name_bn = CASE
                      WHEN VALUES(name_bn) = \'\' THEN name_bn
                      WHEN VALUES(name_bn) = name_bn   THEN name_bn
                      ELSE VALUES(name_bn) END,
          name_en = CASE
                      WHEN VALUES(name_en) = \'\' THEN name_en
                      WHEN VALUES(name_en) = name_en   THEN name_en
                      ELSE VALUES(name_en) END,
          mobile  = CASE
                      WHEN VALUES(mobile) = \'\' THEN mobile
                      WHEN VALUES(mobile)  = mobile   THEN mobile
                      ELSE VALUES(mobile)  END,
          uid = COALESCE(VALUES(uid), uid),
          department = CASE
                      WHEN VALUES(department) = \'\' THEN department
                      WHEN VALUES(department) = department THEN department
                      ELSE VALUES(department) END,
          designation = CASE
                      WHEN VALUES(designation) = \'\' THEN designation
                      WHEN VALUES(designation) = designation THEN designation
                      ELSE VALUES(designation) END';
// শেষ CASE-গুলো একই মান দিলে কোনো কলাম বদলায় না ⇒ `updated_at`
// (ON UPDATE CURRENT_TIMESTAMP) নড়ে না ⇒ pull-এর delta-সিঙ্ক নষ্ট হয় না।

$st = db()->prepare($sql);
$saved = 0; $skipped = 0;
foreach ($rows as $r) {
    if (!is_array($r)) { $skipped++; continue; }
    $c = $clean($r);
    if ($c === null) { $skipped++; continue; }
    $st->bind_param('sssssiss', $c[0], $c[1], $c[2], $c[3], $c[4],
                    $c[5], $c[6], $c[7]);
    if ($st->execute()) $saved++; else $skipped++;
}
$st->close();

json_out(['ok' => true, 'saved' => $saved, 'skipped' => $skipped]);
