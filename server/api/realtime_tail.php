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

// ⚠️ **দুই নামই স্বীকার** (২০২৬-১১-০৪-এ ধরা পড়া লাইভ বাগ): Node কুরসর পাঠাত
// `since_id=`, আর PHP পড়ত শুধু `since_seq=` → কার্সর **কখনো প্রয়োগ হতো না**, তাই
// প্রতি টেইলে (৪০০ মি.সে.) প্রথম ২০০টি ইভেন্টই ফেরত আসত, আর Node সেগুলো
// বারবার সাবস্ক্রাইবারদের কাছে `message:new` হিসেবে ছাড়ত → প্রতিটি ফোন/ট্যাব
// প্রায়-অবিচ্ছিন্নভাবে আবার পুল করত। মাপা: `since_id=999999` → 200 ইভেন্ট,
// `since_seq=999999` → `[]`। পুরোনো কলার ভাঙ না-আজের জন্য দুই কী-ই পড়া হয়।
$since = max(0, (int)($_GET['since_seq'] ?? $_GET['since_id'] ?? 0));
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

/* --- পরিবর্তন-ইভেন্ট (সংশোধন/রি-কল) — **দ্বিতীয় কার্সর** `since_evt` ------------
 * ইন-প্লেস UPDATE-তে `messages.id`/`seq` বদলায় না, তাই উপরের টেইল সেটি দেখে না।
 * `message_events`-এর নিজস্ব `id AUTO_INCREMENT` থাকায় এখানে আলাদা কার্সর চলে;
 * ফেরত যায় শুধু (conv, seq, type) — বার্তার লেখা কখনো নয় (N-৪)। */
$sinceEvt = max(0, (int)($_GET['since_evt'] ?? 0));
$es = db()->prepare(
    'SELECT id, conversation_id, message_seq, type FROM message_events
      WHERE id > ? ORDER BY id ASC LIMIT ' . $limit);
$es->bind_param('i', $sinceEvt);
$es->execute();
$changes = [];
$maxEvt = $sinceEvt;
foreach ($es->get_result() as $e) {
    $maxEvt = max($maxEvt, (int)$e['id']);
    $changes[] = [
        'id'   => (int)$e['id'],
        'conv' => (string)$e['conversation_id'],
        'seq'  => (int)$e['message_seq'],
        'type' => (string)$e['type'],
    ];
}
$es->close();

/* --- সার্ভার-পাঠানো কল-সিগন্যাল (অ্যাডমিনের «জোর করে শেষ») — তৃতীয় কার্সর --- */
$sinceSig = max(0, (int)($_GET['since_sig'] ?? 0));
$ss = db()->prepare(
    'SELECT id, call_id, conversation_id, to_user_id, event, actor_user_id
       FROM call_signals WHERE id > ? ORDER BY id ASC LIMIT ' . $limit);
$ss->bind_param('i', $sinceSig);
$ss->execute();
$signals = [];
$maxSig = $sinceSig;
foreach ($ss->get_result() as $s) {
    $maxSig = max($maxSig, (int)$s['id']);
    $signals[] = [
        'id'    => (int)$s['id'],
        'call'  => (string)$s['call_id'],
        'conv'  => (string)$s['conversation_id'],
        'to'    => (string)$s['to_user_id'],
        'event' => (string)$s['event'],
        'from'  => (string)$s['actor_user_id'],
    ];
}
$ss->close();

json_out([
    'ok'         => true,
    'now'        => db()->query('SELECT NOW() AS n')->fetch_assoc()['n'],
    'max_id'     => $maxId,
    'events'     => $events,
    'max_evt_id' => $maxEvt,
    'changes'    => $changes,
    'max_sig_id' => $maxSig,
    'signals'    => $signals,
]);
