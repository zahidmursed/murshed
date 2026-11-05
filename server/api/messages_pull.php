<?php
/**
 * GET messages_pull.php?since_seq=0 | after_id=0 [&conversation_id=…]
 * হেডার: Authorization: Bearer <token>
 * → {ok, now, max_seq, max_id, messages:[{seq,conv,author,body,…}], reads:{conv:seq}}
 *
 * P১-এর পুল-ভিত্তিক ডেলিভারি (৩-৫ সেকেন্ড পরপর অ্যাপ থেকে আসে)। চারটি নীতি:
 *
 *  * **কার্সর দুই প্রকার** — `after_id` = `messages.id`-এর **গ্লোবাল** মনোটোনিক
 *    কার্সর (সঠিক পথ, #৮০); `since_seq` = পুরোনো APK-দের পথ, যেখানে seq
 *    আসলে প্রতি-কথোপকথনের হওয়ায় নতুন/ছোট-seq কথোপকথন বাদ পড়ে (মাপা:
 *    `tool/pull-cursor-check.php` C2)। দুটোই থাকলে `after_id` জয়ী।
 *  * **দৃশ্যতা** — `m.seq > cm.visible_from_seq` (strict): যোগ দেওয়ার আগের বার্তা
 *    কখনো ফেরত যায় না (সিদ্ধান্ত N-৯)।
 *  * **soft-delete প্রচার** — মোছা বার্তা `deleted:true` সহ আসে, তাই ফোনের
 *    লোকাল কপিও মুছে যায় (না এলে সার্ভারে-মোছা বার্তা ফোনে চিরকাল থেকে যেত)।
 *  * **লক্ষ্য-পুনরানয়ন** — `conversation_id` + `seqs=` ইন-প্লেস এডিট/রি-কলের
 *    জন্য (সেগুলো কার্সরের নিচে থাকে)।
 */
require_once __DIR__ . '/_chat_lib.php';

$user = require_user();
$uid  = $user['id'];

$since = isset($_GET['since_seq']) ? max(0, (int)$_GET['since_seq']) : 0;
/**
 * `after_id=<messages.id>` — **গ্লোবাল মনোটোনিক কার্সর** (টাস্ক #৮০)।
 *
 * কেন দরকার: `messages.seq` হলো **প্রতি-কথোপকথনের** ক্রম (`uq_msg_conv_seq`),
 * অথচ পুরোনো `since_seq` সেই সংখ্যাটিই গ্লোবাল কার্সর ধরে চলে। ফলে একটি
 * বড়-seq কথোপকথন থাকলে নতুন/ছোট-seq কথোপকথনের বার্তা কার্সরের নিচে পড়ে
 * গেলে চিরকাল বাদ যায় — ফোনে নোটিফিকেশন/তালিকার প্রিভিউ আসে (সার্ভার-জনিত),
 * কিন্তু থ্রেড খুললে কিছু দেখায় না (লোকাল DB-তে বার্তাটুকু আসেনি)। মাপা:
 * `php tool/pull-cursor-check.php` C2/C3।
 *
 * পুরোনো APK (+79-এর আগে) `since_seq`-ই পাঠাবে — সেই পথ অপরিবর্তিত।
 * দুটোই থাকলে `after_id` জয়ী।
 */
$afterId = array_key_exists('after_id', $_GET) ? max(0, (int)$_GET['after_id']) : null;
$only  = substr(trim((string)($_GET['conversation_id'] ?? '')), 0, 36);

/*
 * `seqs=12,13` — **লক্ষ্য-বসানো পুনরানয়ন** (ধাপ ১): সংশোধন/রি-কল ইন-প্লেস UPDATE,
 * তাই সেগুলোর seq কার্সরের **নিচে** থাকে এবং সাধারণ পুলে ফেরত আসে না। ক্লায়েন্ট
 * `realtime_tail.php`-এর `changes[]` দেখে এই seq-গুলোই চায় — সেক্ষেত্রে কার্সর
 * শর্ত বাদ, কিন্তু **সদস্যপদ + `visible_from_seq` শর্ত অটুট** (N-৯), তাই কেউ
 * অন্যের/যোগ-দেওয়ার-আগের বার্তা এই পাশ দিয়েও পড়তে পারে না। সর্বোচ্চ ৫০টি seq।
 */
$seqList = [];
if (isset($_GET['seqs']) && (string)$_GET['seqs'] !== '') {
    foreach (explode(',', (string)$_GET['seqs']) as $s) {
        $s = (int)trim($s);
        if ($s >= 1) { $seqList[] = $s; }
    }
    $seqList = array_values(array_unique($seqList));
    if (count($seqList) > 50) { $seqList = array_slice($seqList, 0, 50); }
}
$targeted = $seqList !== [] && $only !== '';

// পুল-কোয়েরি `uq_msg_conv_seq`-এর (conversation_id, seq) প্রিফিক্স ইনডেক্স
// ব্যবহার করে — সদস্যতার জয়েন ছোট (direct-এ ২, গ্রুপে কয়েকজন), তাই সস্তা।
$sql = 'SELECT m.id, m.conversation_id, m.seq, m.author_user_id, m.client_msg_id,
               m.kind, m.body, m.reply_to_seq, m.created_at, m.edited_at, m.deleted_at,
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
           AND NOT EXISTS (SELECT 1 FROM message_hides h
                            WHERE h.message_id = m.id AND h.user_id = ?)
         WHERE ' . ($targeted
            ? 'm.conversation_id = ? AND m.seq IN (' . implode(',', $seqList) . ')'
            : ($afterId !== null ? 'm.id > ?' : 'm.seq > ?'));
// প্লেসহোল্ডারের ক্রম: JOIN-এ `cm.user_id = ?`, তারপর হাইড-চেক্ট `h.user_id = ?`,
// তারপর WHERE-টির মান।
$types  = 'ss';
$params = [$uid, $uid];
if ($targeted) {
    $types .= 's';
    $params[] = $only;
} else {
    $types .= 'i';
    $params[] = $afterId !== null ? $afterId : $since;
    if ($only !== '') {
        $sql   .= ' AND m.conversation_id = ?';
        $types .= 's';
        $params[] = $only;
    }
}
// id-কার্সরে `id`-এর ক্রমেই নিতে হবে (গ্লোবাল মনোটোনিক); seq-কার্সরে আগের নিয়মই।
$sql .= ' ORDER BY ' . ($afterId !== null ? 'm.id' : 'm.seq') . ' ASC LIMIT 500';

$st = db()->prepare($sql);
$st->bind_param($types, ...$params);
$st->execute();
$messages = [];
$maxId = 0;
foreach ($st->get_result() as $r) {
    if ((int)$r['id'] > $maxId) { $maxId = (int)$r['id']; }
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
    // নতুন কার্সর (`after_id`) এখান থেকে নেওয়া হয়; সারি না-থাকলে incoming
    // কার্সরই ফেরে — যাতে ক্লায়েন্ট পুরোনো মান হারায় না
    'max_id'   => $maxId ?: (int)($afterId ?? 0),
    'messages' => $messages,
    'reads'    => (object)$reads,
]);
