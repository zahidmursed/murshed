<?php
/**
 * GET messages_pull.php?since_seq=0 [&conversation_id=…]
 * হেডার: Authorization: Bearer <token>
 * → {ok, now, max_seq, messages:[{seq,conv,author,body,…}], reads:{conv:seq}}
 *
 * P১-এর পুল-ভিত্তিক ডেলিভারি (৩-৫ সেকেন্ড পরপর অ্যাপ থেকে আসে)। তিনটি নীতি:
 *
 *  * **global cursor** — `since_seq` সব কথোপকথন মিলিয়ে সর্বোচ্চ দেখা seq;
 *    একটি অনুরোধেই সব নতুন বার্তা আসে (প্রতি conv-এর জন্য আলাদা কল লাগে না)।
 *  * **দৃশ্যতা** — `m.seq > cm.visible_from_seq` (strict): যোগ দেওয়ার আগের বার্তা
 *    কখনো ফেরত যায় না (সিদ্ধান্ত N-৯)।
 *  * **soft-delete প্রচার** — মোছা বার্তা `deleted:true` সহ আসে, তাই ফোনের
 *    লোকাল কপিও মুছে যায় (না এলে সার্ভারে-মোছা বার্তা ফোনে চিরকাল থেকে যেত)।
 */
require_once __DIR__ . '/_chat_lib.php';

$user = require_user();
$uid  = $user['id'];

$since = isset($_GET['since_seq']) ? max(0, (int)$_GET['since_seq']) : 0;
$only  = substr(trim((string)($_GET['conversation_id'] ?? '')), 0, 36);

// পুল-কোয়েরি `uq_msg_conv_seq`-এর (conversation_id, seq) প্রিফিক্স ইনডেক্স
// ব্যবহার করে — সদস্যতার জয়েন ছোট (direct-এ ২, গ্রুপে কয়েকজন), তাই সস্তা।
$sql = 'SELECT m.conversation_id, m.seq, m.author_user_id, m.client_msg_id,
               m.kind, m.body, m.reply_to_seq, m.created_at, m.deleted_at,
               m.attachment_id,
               a.kind AS att_kind, a.file_name AS att_name, a.mime_type AS att_mime,
               a.size_bytes AS att_size, a.sha256 AS att_sha, a.state AS att_state
          FROM messages m
          LEFT JOIN attachments a ON a.id = m.attachment_id
          JOIN conversation_members cm
            ON cm.conversation_id = m.conversation_id
           AND cm.user_id = ?
           AND cm.left_at IS NULL
           AND m.seq >  cm.visible_from_seq
         WHERE m.seq > ?';
$types = 'si';
$params = [$uid, $since];
if ($only !== '') {
    $sql   .= ' AND m.conversation_id = ?';
    $types .= 's';
    $params[] = $only;
}
$sql .= ' ORDER BY m.seq ASC LIMIT 500';

$st = db()->prepare($sql);
$st->bind_param($types, ...$params);
$st->execute();
$messages = [];
foreach ($st->get_result() as $r) {
    $messages[] = chat_msg_out($r);
}
$st->close();

$reads = [];
$rs = db()->prepare('SELECT conversation_id, read_seq FROM conversation_reads
                     WHERE user_id = ?');
$rs->bind_param('s', $uid);
$rs->execute();
foreach ($rs->get_result() as $r) {
    $reads[$r['conversation_id']] = (int)$r['read_seq'];
}
$rs->close();

$now = db()->query('SELECT NOW() AS n')->fetch_assoc()['n'];
$maxSeq = 0;
foreach ($messages as $m) {
    if ($m['seq'] > $maxSeq) {
        $maxSeq = $m['seq'];
    }
}
json_out([
    'ok'       => true,
    'now'      => $now,
    // ক্লায়েন্ট `since_seq`-এর বদলে এটি ব্যবহার করলে ঠিক-ঠিক পরের ক্রম থেকে যায়
    'max_seq'  => $maxSeq ?: $since,
    'messages' => $messages,
    'reads'    => (object)$reads,
]);
