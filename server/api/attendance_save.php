<?php
/**
 * POST attendance_save.php   (JSON বডি)
 * হেডার: Authorization: Bearer <token>
 *
 * বডি:
 *   {
 *     "date": "2026-11-16",
 *     "rows": [
 *       {"dakhila": "281", "status": "P"},   // উপস্থিত
 *       {"dakhila": "282", "status": "A"},   // অনুপস্থিত
 *       {"dakhila": "283", "status": "L"},   // ছুটি
 *       {"dakhila": "284", "status": "D"}    // মার্ক মুছুন (ডিবিতে 'D' বসে না)
 *     ]
 *   }
 * → {ok, date, saved, deleted, skipped}
 *
 * কেন এই এন্ডপয়েন্ট: অ্যাপের «হাজিরা» স্ক্রিন অফলাইনে মার্ক জমিয়ে পরে
 * এখানেই পাঠাবে। সেভ-লজিক **নতুন করে লেখা হয়নি** — অ্যাডমিন-প্যানেলের
 * `_attendance_query.php`-এর `attendance_save()`-ই পুনর্ব্যবহার করা হচ্ছে,
 * তাই অ্যাপ ও প্যানেলের আচরণ (UNIQUE(att_date,period,dakhila) upsert,
 * class/forik স্ন্যাপশট, নিষ্ক্রিয় ছাত্র বাদ) হুবহু এক।
 *
 * অনুমতি: যেকোনো লগইন-করা স্টাফ (teacher/admin)। `marked_by`-তে ব্যবহারকারীর
 * id লেখা হয়, তাই কে কখন মার্ক দিলেন তার অডিট থাকে। ক্লাস-ভিত্তিক অনুমতি
 * (শিক্ষক শুধু নিজের ক্লাস) পরবর্তী ধাপ — তখন নতুন অ্যাসাইনমেন্ট-টেবিল লাগবে।
 */
require_once __DIR__ . '/config.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    fail('METHOD', 'POST প্রয়োজন', 405);
}

$user = require_user();

// অ্যাডমিন-প্যানেলের হুবহু সেভ-লজিক (attendee/admin দুই জায়গায় একই নিয়ম)।
require_once dirname(__DIR__) . '/admin/_attendance_query.php';

$b = body();

$date = attendance_valid_date((string)($b['date'] ?? ''));
if ($date === null) {
    fail('ARGS', 'date=YYYY-MM-DD (বা today) দিন', 400);
}

$rows = $b['rows'] ?? null;
if (!is_array($rows)) {
    fail('ARGS', 'rows অ্যারে দিন', 400);
}

// এক পেজের পুরো রোস্টারও যেতে পারে; তার বেশি মানে ক্লায়েন্ট-বাগ/অপব্যবহার।
if (count($rows) > 1000) {
    fail('ARGS', 'একবারে সর্বোচ্চ ১০০০ সারি', 413);
}

// শুধু দরকারি দুটি ফিল্ড রাখি — অজানা কী ভেতরে ঢুকতে দিই না।
$clean = [];
foreach ($rows as $r) {
    if (!is_array($r)) {
        continue;
    }
    $clean[] = [
        'dakhila' => (string)($r['dakhila'] ?? ''),
        'status'  => (string)($r['status'] ?? ''),
    ];
}

$res = attendance_save($date, $clean, (string)($user['id'] ?? ''));
if (isset($res['error'])) {
    // attendance_save ট্রানজেকশন-রোলব্যাক করে; ব্যবহারকারীকে আসল কারণ দেখানো
    // নিরাপদ (এটি SQL-বিবরণ নয়, বাংলা বার্তা)।
    fail('SAVE', (string)$res['error'], 500);
}

json_out([
    'ok'      => true,
    'date'    => $date,
    'saved'   => (int)($res['saved'] ?? 0),
    'deleted' => (int)($res['deleted'] ?? 0),
    'skipped' => (int)($res['skipped'] ?? 0),
]);
