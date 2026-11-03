<?php
/**
 * GET realtime_tail.php?since_seq=0   (লুপব্যাক + `uploads/realtime.key` লাগে)
 * → {ok, now, max_seq, events:[{seq, conv, author, kind, deleted}]}
 *
 * Node সার্ভারের "নতুন বার্তা হয়েছে কি না" ডেটা-সোর্স। **নোটিফিকেশন-বাস**,
 * কনটেন্ট-বাস নয়: এখানে বার্তার `body` নেই — শুধু কোন কথোপকথনে কোন seq
 * এসেছে। ক্লায়েন্ট সেটি পেলে নিজের টোকেন দিয়ে `messages_pull.php` থেকে
 * দৃশ্য-অনুযায়ী বার্তা টানে (§৪.১)।
 *
 * `seq` এখানে **গ্লোবাল** (`messages.id`) — প্রতি-conv সিকোয়েন্স নয়, কারণ
 * টেইল-কার্সর একটির বেশি হলে প্রতি সকেটে আলাদা কার্সর বহন করতে হতো।
 * ক্লায়েন্ট-পুল `messages.seq` (conv-প্রতি) ব্যবহার করে, সেটা আলাদা — মিশিয়ে
 * ফেলবেন না।
 */
require_once __DIR__ . '/_realtime_lib.php';

realtime_authorize((string)($_GET['key'] ?? ''));

$since = max(0, (int)($_GET['since_seq'] ?? 0));
$limit = min(500, max(1, (int)($_GET['limit'] ?? 200)));

$st = db()->prepare(
    'SELECT id, seq, conversation_id, author_user_id, kind, deleted_at
       FROM messages WHERE id > ? ORDER BY id ASC LIMIT ' . $limit);
$st->bind_param('i', $since);
$st->execute();
$events = [];
$maxId = $since;
foreach ($st->get_result() as $r) {
    $maxId = max($maxId, (int)$r['id']);
    $events[] = [
        'id'     => (int)$r['id'],
        'seq'    => (int)$r['seq'],
        'conv'   => $r['conversation_id'],
        'author' => $r['author_user_id'],
        'kind'   => $r['kind'],
        'deleted' => !empty($r['deleted_at']),
    ];
}
$st->close();

json_out([
    'ok'      => true,
    'now'     => db()->query('SELECT NOW() AS n')->fetch_assoc()['n'],
    'max_id'  => $maxId,
    'events'  => $events,
]);
