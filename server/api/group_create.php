<?php
/**
 * POST group_create.php  {title, member_ids:[uuid,…]}
 * হেডার: Authorization: Bearer <token>   (অনুমতি: admin ও শিক্ষকই — সিদ্ধান্ত N-৮)
 * → {ok, conversation:{id,title,peers}}
 *
 * গ্রুপ **ইনভাইট-ভিত্তিক**, পাবলিক জয়েন-কোড নয়: যাকে যোগ করা হয় সে-ই দেখে।
 * নতুন সদস্যের `visible_from_seq` তৈরির মুহূর্তের seq — তাই কেউ পরে এলে
 * আগের বার্তা পায় না (N-৯)।
 */
require_once __DIR__ . '/_chat_lib.php';

$user = require_user();
$b    = body();

$title = trim((string)($b['title'] ?? ''));
if ($title === '') {
    fail('ARGS', 'গ্রুপের নাম দিন', 400);
}
if (mb_strlen($title) > 120) {
    fail('TOO_LONG', 'নাম সর্বোচ্চ ১২০ অক্ষর', 400);
}

$raw  = $b['member_ids'] ?? [];
if (!is_array($raw)) {
    fail('ARGS', 'member_ids একটি তালিকা হতে হবে', 400);
}
$ids = [];
foreach ($raw as $x) {
    $x = strtolower(trim((string)$x));
    if (preg_match('/^[0-9a-f-]{36}$/', $x) && $x !== $user['id']) {
        $ids[$x] = $x;
    }
}
$ids = array_values($ids);
if (!$ids) {
    fail('NO_MEMBERS', 'কমপক্ষে একজন সদস্য বেছে নিন', 400);
}
if (count($ids) > 30) {
    fail('TOO_MANY', 'এক গ্রুপে সর্বোচ্চ ৩০ জন (P১-এর সীমা)', 400);
}

// সবাই আসলেই `users`-এ আছে কি না — এক কুয়েরিতে
$in = implode(',', array_fill(0, count($ids), '?'));
$st = db()->prepare('SELECT id, full_name FROM users WHERE id IN (' . $in . ')');
$st->bind_param(str_repeat('s', count($ids)), ...$ids);
$st->execute();
$found = [];
foreach ($st->get_result() as $r) {
    $found[$r['id']] = $r['full_name'];
}
$st->close();
$missing = array_values(array_diff($ids, array_keys($found)));
if ($missing) {
    fail('NO_USER', count($missing) . ' জনের ইউজার খুঁজে পাওয়া যায়নি', 404);
}

$convId = uuid4();
$me     = $user['id'];
$by     = $me;

db()->begin_transaction();
try {
    $c = db()->prepare(
        'INSERT INTO conversations (id, kind, title, created_by, last_msg_seq)
         VALUES (?, \'group\', ?, ?, 0)');
    $c->bind_param('sss', $convId, $title, $by);
    $c->execute();
    $c->close();

    // খুলသူ = owner; বাকিরা member (দুজনের visible_from_seq = 0 → শুরু থেকেই)
    $m = db()->prepare(
        'INSERT INTO conversation_members
           (conversation_id, user_id, member_role, joined_at, visible_from_seq)
         VALUES (?, ?, ?, NOW(), 0)');
    $role = 'owner';
    $m->bind_param('sss', $convId, $me, $role);
    $m->execute();
    $role = 'member';
    foreach ($ids as $pid) {
        $m->bind_param('sss', $convId, $pid, $role);
        $m->execute();
    }
    $m->close();

    $sys = $user['full_name'] . ' গ্রুপটি তৈরি করেছেন';
    chat_add_system_message($convId, $me, $sys);

    db()->commit();
} catch (Throwable $e) {
    db()->rollback();
    fail('CREATE_FAILED', 'গ্রুপ খোলা যায়নি', 500);
}

json_out([
    'ok'          => true,
    'conversation' => [
        'id'    => $convId,
        'kind'  => 'group',
        'title' => $title,
        'peers' => chat_members($convId, $me),
    ],
]);
