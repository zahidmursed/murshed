<?php
/**
 * GET accounts_pull.php?from=YYYY-MM-DD&to=YYYY-MM-DD&class=&forik=&kind=&category=&campaign=
 * হেডার: Authorization: Bearer <token>
 * → {ok, from, to, now, clamped, truncated, categories, accounts,
 *    campaigns, campaign_students, summary, entries}
 *
 * কাজ: ফোন-অ্যাপের হিসাব-ক্যাশে হালনাগাদ (হাজিরার `attendance_pull.php`-র মডেল)।
 * অ্যাপ এখান থেকে খাত, রুম-খাতা (ব্যালেন্স সহ), চাঁদা ও ব্যতিক্রম-হার, সারাংশ
 * (জমা/খরচ/ব্যালেন্স) এবং এন্ট্রি — সব এক অনুরোধে টেনে নিতে পারে।
 *
 * ফিল্টার:
 *   * class  — ক্লাস-নাম; খালি = সব।
 *   * forik  — `none` = ফরিক-ছাড়া; খালি = সব।
 *   * kind   — `income` | `expense`; খালি = দুটোই (কেবল `entries` ছাঁকে)।
 *   * category / campaign — এন্ট্রি ও সারাংশ ছাঁকে (id; ০ = সব)।
 *   * from / to — না-দিলে চলতি মাস; উল্টো হলে অদলবদল; ৩৬৫ দিনের বেশি হলে clamp।
 *
 * লজিক **নতুন করে লেখা হয়নি** — অ্যাডমিন-প্যানেলের `_accounts_query.php`-এর
 * হুবহু ফাংশন (accounts_categories/list/campaign_options/campaign_students/
 * summary/entries) ডাকা হয়, তাই প্যানেল ও অ্যাপ সর্বদা একই ফল দেয়। ব্যালেন্স
 * কোথাও সংরক্ষিত নয় — সব অ-void Σ(জমা − খরচ) থেকে।
 *
 * অনুমতি: যেকোনো লগইন-করা স্টাফ (teacher/admin)। ক্লাস-ভিত্তিক অনুমতি
 * (শিক্ষক শুধু নিজ ক্লাস-ফরিক) পরবর্তী ধাপ — হাজিরার মতোই নতুন অ্যাসাইনমেন্ট
 * টেবিল লাগবে।
 */
require_once __DIR__ . '/config.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'GET') {
    fail('METHOD', 'GET প্রয়োজন', 405);
}

$user = require_user();

// অ্যাডমিন-প্যানেলের হুবহু হিসাব-লজিক (প্যানেল/রিপোর্ট/অ্যাপ একই সিঙ্গেল সোর্স)।
require_once dirname(__DIR__) . '/admin/_accounts_query.php';

// হিসাব-টেবিল এখনো না-বসলে অ্যাপকে স্পষ্ট জানানো — «সার্ভার হালনাগাদ বাকি»।
if (!accounts_tables_ready()) {
    fail('DB_MIGRATION', 'সার্ভারে হিসাব-টেবিল এখনো বসানো হয়নি।', 503);
}

// ── তারিখ-রেঞ্জ (হাজিরার নিয়মই) ────────────────────────────────────────────
$fromRaw = trim((string)($_GET['from'] ?? ''));
$toRaw   = trim((string)($_GET['to'] ?? ''));

$from = $fromRaw === '' ? date('Y-m-01') : accounts_valid_date($fromRaw);
$to   = $toRaw   === '' ? date('Y-m-d')  : accounts_valid_date($toRaw);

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
    $from    = date('Y-m-d', strtotime($to . ' -365 days'));
    $clamped = true;
}

// ── স্কোপ ও ফিল্টার (অতি-লম্বা মান কেটে ফেলা হয়) ────────────────────────────
$class = trim((string)($_GET['class'] ?? ''));
if (mb_strlen($class) > 190) {
    $class = mb_substr($class, 0, 190);
}
$forik = trim((string)($_GET['forik'] ?? ''));
if ($forik !== '' && $forik !== 'none' && mb_strlen($forik) > 32) {
    $forik = '';
}
$kind = trim((string)($_GET['kind'] ?? ''));
if ($kind !== 'income' && $kind !== 'expense') {
    $kind = '';
}
$category = (int)($_GET['category'] ?? 0);
$campaign = (int)($_GET['campaign'] ?? 0);

// লাইব্রেরি-ফাংশনগুলোর প্রত্যাশিত $f-আকৃতি (একই অ্যারে সবাই পড়ে)।
$f = ['class' => $class, 'forik' => $forik, 'from' => $from, 'to' => $to,
      'kind' => $kind, 'category' => $category, 'campaign' => $campaign];

// সার্ভার-সময় আগে (কুয়েরির পরে নিলে মাঝ-ফাঁকে লেখা সারি পরের পুলে বাদ পড়ত)।
$now = (string)(db()->query('SELECT NOW() AS n')->fetch_assoc()['n'] ?? '');

// এন্ট্রি — সর্বশেষ ২০০০; বেশি হলে কেটে `truncated` জানানো হয়, যাতে অ্যাপ
// ছোট রেঞ্জে আবার চাইতে পারে (হাজিরা-পুলের হুবহু নীতি)।
$cap     = 2000;
$entries = accounts_entries($f, $cap + 1);
$truncated = count($entries) > $cap;
if ($truncated) {
    array_pop($entries);
}

json_out([
    'ok'        => true,
    'from'      => $from,
    'to'        => $to,
    'now'       => $now,
    'clamped'   => $clamped,
    'truncated' => $truncated,
    // ক্যাশে: খাত (আয়/ব্যয় আলাদা তালিকা)
    'categories'        => accounts_categories(''),
    // ক্যাশে: রুম/তহবিল + সর্বকালীন ব্যালেন্স (স্কোপ-অনুযায়ী)
    'accounts'          => accounts_list($f),
    // ক্যাশে: চাঁদা ও প্রতি-ছাত্র ব্যতিক্রম-হার
    'campaigns'         => accounts_campaign_options(),
    'campaign_students' => accounts_campaign_students(0),
    // রেঞ্জ+স্কোপে জমা/খরচ/ব্যালেন্স + ক্যাটাগরি/রুম-ভাঙা
    'summary'           => accounts_summary($f),
    // রেঞ্জ+স্কোপ+kind/খাত/চাঁদায় এন্ট্রি (void বাদ)
    'entries'           => $entries,
]);
