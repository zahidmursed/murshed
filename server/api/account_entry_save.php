<?php
/**
 * POST account_entry_save.php   (JSON বডি)
 * হেডার: Authorization: Bearer <token>
 *
 * বডি:
 *   {
 *     "date": "2026-11-19",          // ঐচ্ছিক; না-দিলে আজ (সার্ভার-তারিখ)
 *     "rows": [
 *       {"kind":"income",  "dakhila":"281", "category_id":1,
 *        "campaign_id":0, "amount":500, "note":"", "class":"নাহবেমীর", "forik":"মিযান"},
 *       {"kind":"expense", "category_id":7, "amount":1200,
 *        "note":"বিদ্যুৎ বিল", "class":"নাহবেমীর", "forik":""}
 *     ]
 *   }
 * → {ok, date, saved, skipped, errors:{সারি-ইনডেক্স:বার্তা}, ids:{সারি-ইনডেক্স:এন্ট্রি-id}}
 *
 * কেন এই এন্ডপয়েন্ট: অ্যাপের «হিসাব» স্ক্রিন অফলাইনে এন্ট্রি জমিয়ে পরে এখানেই
 * পাঠায়। সেভ-লজিক **নতুন করে লেখা হয়নি** — অ্যাডমিন-প্যানেলের
 * `_accounts_query.php`-এর `accounts_save()`-ই পুনর্ব্যবহার করা হচ্ছে, তাই
 * অ্যাপ ও প্যানেলের আচরণ (ছাত্রের class/forik থেকে রুম-স্ন্যাপশট, খরচে কেন্দ্রীয়
 * তহবিল, বন্ধ চাঁদায় জমা বাতিল, void-নীতি) হুবহু এক।
 *
 * `date`: অফলাইন-এন্ট্রি পরে সিঙ্ক হলে জমা-দিনটি অটুট রাখতে অ্যাপ তারিখ পাঠাতে
 * পারে; প্যানেল পাঠায় না — তখন সার্ভার-আজ ধরা হয় (§৩.৭)। ভুল হলে 400।
 *
 * অনুমতি: যেকোনো লগইন-করা স্টাফ (teacher/admin)। `created_by`-তে ব্যবহারকারীর
 * id বসে, তাই কে কখন এন্ট্রি করলেন তার অডিট থাকে। ক্লাস-ভিত্তিক অনুমতি (শিক্ষক
 * শুধু নিজ ক্লাস-ফরিক) পরবর্তী ধাপ — তখন নতুন অ্যাসাইনমেন্ট-টেবিল লাগবে।
 */
require_once __DIR__ . '/config.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    fail('METHOD', 'POST প্রয়োজন', 405);
}

$user = require_user();

// অ্যাডমিন-প্যানেলের হুবহু সেভ-লজিক (অ্যাপ/প্যানেল দুই জায়গায় একই নিয়ম)।
require_once dirname(__DIR__) . '/admin/_accounts_query.php';

// হিসাব-টেবিল এখনো না-বসলে স্পষ্ট 503 — অ্যাপ «সার্ভার হালনাগাদ বাকি» বুঝবে।
if (!accounts_tables_ready()) {
    fail('DB_MIGRATION', 'সার্ভারে হিসাব-টেবিল এখনো বসানো হয়নি।', 503);
}

$b = body();

// তারিখ ঐচ্ছিক — না-দিলে accounts_save() নিজেই আজ ধরে নেয়।
$date = null;
if (isset($b['date']) && (string)$b['date'] !== '') {
    $date = accounts_valid_date((string)$b['date']);
    if ($date === null) {
        fail('ARGS', 'date=YYYY-MM-DD দিন (অথবা বাদ দিন — আজ ধরা হবে)।', 400);
    }
}

$rows = $b['rows'] ?? null;
if (!is_array($rows)) {
    fail('ARGS', 'rows অ্যারে দিন', 400);
}
// একবারে সর্বোচ্চ ৫০০ সারি (অ্যাপের এক সিঙ্ক-ব্যাচ); বেশি মানে ক্লায়েন্ট-বাগ।
if (count($rows) > 500) {
    fail('ARGS', 'একবারে সর্বোচ্চ ৫০০ সারি', 413);
}

// শুধু জ্ঞাত কী রাখি — অজানা ফিল্ড ভেতরে ঢুকতে দিই না (হাজিরা-মডেলের নীতি)।
$clean = [];
foreach ($rows as $r) {
    if (!is_array($r)) {
        continue;
    }
    $clean[] = [
        'kind'        => ((string)($r['kind'] ?? '')) === 'expense' ? 'expense' : 'income',
        'dakhila'     => trim((string)($r['dakhila'] ?? '')),
        'category_id' => (int)($r['category_id'] ?? 0),
        'campaign_id' => (int)($r['campaign_id'] ?? 0),
        'amount'      => (float)($r['amount'] ?? 0),
        'note'        => trim((string)($r['note'] ?? '')),
        'class'       => trim((string)($r['class'] ?? '')),
        'forik'       => trim((string)($r['forik'] ?? '')),
    ];
}

$res = accounts_save($clean, (string)($user['id'] ?? ''), $date);
if (isset($res['errors']['_'])) {
    // accounts_save ট্রানজেকশন-রোলব্যাক করেছে; হাজিরা-সেভ-এর মতোই আসল কারণ
    // জানানো হয় (এটি ব্যবহারকারীর ইনপুট-বিবরণ নয়, ব্যর্থতার বার্তা)।
    fail('SAVE', (string)$res['errors']['_'], 500);
}

json_out([
    'ok'      => true,
    'date'    => $date ?? date('Y-m-d'),
    'saved'   => (int)($res['saved'] ?? 0),
    'skipped' => (int)($res['skipped'] ?? 0),
    // খালি হলেও অবজেক্ট ({}) — যাতে অ্যাপে সবসময় একই আকৃতি মেলে।
    'errors'  => (object)($res['errors'] ?? []),
    'ids'     => (object)($res['ids'] ?? []),
]);
