<?php
/**
 * POST file_send.php  {attachment_id, client_msg_id, body?}
 * হেডার: Authorization: Bearer <token>
 * → {ok, seq, created_at, deduped:bool}
 *
 * কমিট-হওয়া (`ready`) ফাইলটিকে কথোপকথনের বার্তা বানায় — `messages`-এ
 * `kind='attachment'` + `attachment_id` (বাংলা ক্যাপশন `body`-এ)। বাকি সব
 * `messages_send.php`-এর মতোই: সার্ভার-নির্ধারিত seq (`chat_next_seq()` লক
 * করে), `client_msg_id` ইডেম্পোটেন্সি (অফলাইন কিউ/রিট্রাইতে ডাবল বার্তা হয় না),
 * আর নিজের পাঠানো বার্তা = নিজের কাছে পড়া।
 *
 * `body` না থাকলে শূন্য ক্যাপশন — ফাইল-বার্তা খালি বডি নিয়েও বৈধ, তাই
 * `chat_clean_body()` এখানে ডাকা হয় না ( সেটি খালি বডি 400 দেয়)।
 */
require_once __DIR__ . '/_file_lib.php';

$user = require_user();
$b    = body();

$attId = file_id_param($b['attachment_id'] ?? '');
$cid   = strtolower(trim((string)($b['client_msg_id'] ?? '')));
if (!preg_match('/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/', $cid)) {
    fail('ARGS', 'client_msg_id একটি UUID হতে হবে', 400);
}

$att = file_attachment($attId);
file_attachment_access($user, $att, true);   // আপলোদকারী + সদস্যপদ
if ((string)$att['state'] !== 'ready') {
    fail('NOT_READY', 'ফাইলটি এখনো আপলোদ শেষ করেনি', 409);
}
$convId = (string)$att['conversation_id'];

$caption = trim((string)($b['body'] ?? ''));
if ($caption !== '' && mb_strlen($caption) > CHAT_MAX_BODY) {
    fail('TOO_LONG', 'ক্যাপশন সর্বোচ্চ ' . CHAT_MAX_BODY . ' অক্ষর', 400);
}
if ($caption === '') {
    $caption = null;
}

// রিট্রাই? আগেই যা-লেখা বার্তাটাই ফেরত দিন — seq নষ্ট হয় না, ডাবল বার্তাও হয় না
$st = db()->prepare('SELECT seq, created_at FROM messages WHERE client_msg_id = ? LIMIT 1');
$st->bind_param('s', $cid);
$st->execute();
$dup = $st->get_result()->fetch_assoc();
$st->close();
if ($dup) {
    json_out([
        'ok'         => true,
        'seq'        => (int)$dup['seq'],
        'created_at' => $dup['created_at'],
        'deduped'    => true,
    ]);
}

$uid  = (string)$user['id'];
$done = false;
for ($try = 0; $try < 3 && !$done; $try++) {
    db()->begin_transaction();
    try {
        $seq  = chat_next_seq($convId);
        $body = $caption;
        $ins = db()->prepare(
            'INSERT INTO messages
               (conversation_id, seq, author_user_id, client_msg_id, kind, body, attachment_id)
             VALUES (?, ?, ?, ?, \'attachment\', ?, ?)');
        $ins->bind_param('sissss', $convId, $seq, $uid, $cid, $body, $attId);
        $ins->execute();
        $ins->close();

        $rd = db()->prepare(
            'INSERT INTO conversation_reads (conversation_id, user_id, read_seq)
             VALUES (?, ?, ?)
             ON DUPLICATE KEY UPDATE read_seq = GREATEST(read_seq, VALUES(read_seq))');
        $rd->bind_param('ssi', $convId, $uid, $seq);
        $rd->execute();
        $rd->close();

        db()->commit();
        $done   = true;
        $outSeq = $seq;
    } catch (mysqli_sql_exception $e) {
        db()->rollback();
        if (stripos($e->getMessage(), 'Duplicate entry') !== false) {
            $st = db()->prepare('SELECT seq, created_at FROM messages
                                  WHERE client_msg_id = ? LIMIT 1');
            $st->bind_param('s', $cid);
            $st->execute();
            $again = $st->get_result()->fetch_assoc();
            $st->close();
            if ($again) {
                json_out([
                    'ok'         => true,
                    'seq'        => (int)$again['seq'],
                    'created_at' => $again['created_at'],
                    'deduped'    => true,
                ]);
            }
        }
        if ($try === 2) {
            fail('SEND_FAILED', 'ফাইল-বার্তা পাঠানো যায়নি — আবার চেষ্টা করুন', 500);
        }
        usleep(40000);
    }
}

json_out([
    'ok'         => true,
    'seq'        => (int)$outSeq,
    'created_at' => db()->query('SELECT NOW() AS n')->fetch_assoc()['n'],
    'deduped'    => false,
    'attachment' => file_att_out($att),
]);
