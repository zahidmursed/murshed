<?php
/**
 * POST messages_send.php  {conversation_id, client_msg_id, body, reply_to_seq?}
 * হেডার: Authorization: Bearer <token>
 * → {ok, seq, created_at, deduped:bool}
 *
 * তিনটি গ্যারান্টি (ক্লায়েন্টে বিশ্বাস করা হয় না):
 *  1. **সদস্যপদ** — না থাকলে 403 `NOT_MEMBER` (left_at বসলে `LEFT_CONVERSATION`)।
 *  2. **seq সার্ভার-নির্ধারিত** — `chat_next_seq()` কথোপকথনের সারি লক করে
 *     (`SELECT … FOR UPDATE`), তাই দুইজন একই সাথে পাঠালেও ক্রম টুটো না।
 *  3. **ইডেম্পোটেন্সি** — একই `client_msg_id` আবার এলে **নতুন বার্তা তৈরি হয়
 *     না**, আগেরটিই ফেরত যায় (`deduped:true`)। অফলাইন কিউ/রিট্রাই এতেই নিরাপদ।
 */
require_once __DIR__ . '/_chat_lib.php';
require_once __DIR__ . '/_pusher_lib.php';

$user  = require_user();
$b     = body();
$convId = substr(trim((string)($b['conversation_id'] ?? '')), 0, 36);
$cid    = strtolower(trim((string)($b['client_msg_id'] ?? '')));

if (!preg_match('/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/', $cid)) {
    fail('ARGS', 'client_msg_id একটি UUID হতে হবে', 400);
}
$body = chat_clean_body($b['body'] ?? '');

$ctx = chat_membership($user, $convId);
$conv = $ctx['conversation'];
$mRole = $ctx['member']['member_role'] ?? 'member';
$isGlobalAdmin = ($user['role'] ?? '') === 'admin';

// শুধুমাত্র অ্যাডমিন ঘোষণা মোড চালু থাকলে সাধারণ সদস্যরা বার্তা দিতে পারবে না
if ((int)($conv['is_announcement_only'] ?? 0) === 1 && !$isGlobalAdmin && !in_array($mRole, ['owner', 'admin'], true)) {
    fail('ANNOUNCEMENT_ONLY', 'এই গ্রুপে শুধুমাত্র অ্যাডমিন বার্তা দিতে পারবেন (Announcement Only)।', 403);
}

// --- রিট্রাই? আগেই ফেরত দিন — seq নষ্ট হবে না, ডাবল বার্তাও হবে না ---
$st = db()->prepare('SELECT seq, created_at FROM messages
                      WHERE client_msg_id = ? LIMIT 1');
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

$replyTo = isset($b['reply_to_seq']) && $b['reply_to_seq'] !== ''
    ? (int)$b['reply_to_seq'] : null;
if ($replyTo !== null && ($replyTo < 1 || $replyTo > (int)$conv['last_msg_seq'])) {
    fail('ARGS', 'reply_to_seq এই কথোপকথনে নেই', 400);
}

$uid  = $user['id'];
$done = false;
for ($try = 0; $try < 3 && !$done; $try++) {
    db()->begin_transaction();
    try {
        $seq = chat_next_seq($convId);
        $ins = db()->prepare(
            'INSERT INTO messages
               (conversation_id, seq, author_user_id, client_msg_id, kind, body, reply_to_seq)
             VALUES (?, ?, ?, ?, \'text\', ?, ?)');
        // bind_param ভ্যারিয়েবল দিতে হয় (by-reference) — তাই আগে নাম দিই
        $bodyS = $body;
        $reply = $replyTo;
        $ins->bind_param('sisssi', $convId, $seq, $uid, $cid, $bodyS, $reply);
        $ins->execute();
        $ins->close();

        // নিজের পাঠানো বার্তা = নিজের কাছে পড়া
        $rd = db()->prepare(
            'INSERT INTO conversation_reads (conversation_id, user_id, read_seq)
             VALUES (?, ?, ?)
             ON DUPLICATE KEY UPDATE read_seq = GREATEST(read_seq, VALUES(read_seq))');
        $rd->bind_param('ssi', $convId, $uid, $seq);
        $rd->execute();
        $rd->close();

        db()->commit();
        $done = true;
        $outSeq = $seq;
    } catch (mysqli_sql_exception $e) {
        db()->rollback();
        // 1062: হয় client_msg_id (দ্বৈত রিট্রাই দৌড়ে), হয় (conv,seq) (লক-রেস)
        $msg = $e->getMessage();
        if (stripos($msg, 'Duplicate entry') !== false) {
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
            fail('SEND_FAILED', 'বার্তা পাঠানো যায়নি — আবার চেষ্টা করুন', 500);
        }
        usleep(40000); // ৪০ মি.সে. — লক ছেড়ে দেওয়ার সুযোগ
    }
}

$createdAt = db()->query('SELECT NOW() AS n')->fetch_assoc()['n'];

// Pusher trigger — নোটিশ পাঠানো হয় (কনটেন্ট নয়); ব্যর্থ হলেও রেসপন্স আটকায় না
pusher_new_message($convId);

json_out([
    'ok'         => true,
    'seq'        => (int)$outSeq,
    'created_at' => $createdAt,
    'deduped'    => false,
]);
