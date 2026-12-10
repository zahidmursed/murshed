<?php
/**
 * POST messages_edit.php  {conversation_id, seq, body}
 * হেডার: Authorization: Bearer <token>
 * → {ok, seq, edited_at, body}
 *
 * নীতি (ক্লায়েন্টে বিশ্বাস নেই):
 *  1. **শুধু নিজের বার্তা** — `author_user_id` মিলতেই হবে, না হলে 403 `NOT_AUTHOR`।
 *  2. **সদস্যপদ** — গ্রুপ থেকে বের হলে আর এডিট করা যায় না (`chat_membership`)।
 *  3. **সময়-জানালা** — `CHAT_EDIT_WINDOW_S` (ডিফল্ট ৫ মিনিট); ফোনের ঘড়ি নয়,
 *     **সার্ভার-ঘড়ি** (`TIMESTAMPDIFF(created_at, NOW())`) — গ্রন্থগত কারণ
 *     `admin` গেটেও PHP/DB টাইমজোন আলাদা হওয়ায় PHP `time()` বিভ্রান্তিকর (T-৪০)।
 *  4. **সিস্টেম/মোছা/ফাইল-বার্তা এডিট হয় না** — শুধু `kind='text'`।
 *  5. **নোটিফিকেশন-আউটবক্স** — UPDATE করে `message_events`-এ `edited` সারি বসে,
 *     কারণ পুল/টেইল দুটোই কার্সর-ভিত্তিক: একটি ইন-প্লেস UPDATE ওপাশের ডিভাইসের
 *     কাছে **পরবর্তী পূর্ণ-সিঙ্ক না-হওয়া পর্যন্ত অদৃশ্য** থাকত।
 *
 * বডি না-বদলালেও 200 ফেরে, তবে `changed:false` ইভেন্ট সারি বসে না।
 */
require_once __DIR__ . '/_chat_lib.php';
require_once __DIR__ . '/_pusher_lib.php';

$user   = require_user();
$b      = body();
$convId = substr(trim((string)($b['conversation_id'] ?? '')), 0, 36);
$seq    = (int)($b['seq'] ?? 0);

if ($convId === '' || $seq < 1) {
    fail('ARGS', 'conversation_id ও seq লাগবে', 400);
}
$body = chat_clean_body($b['body'] ?? '');

$ctx  = chat_membership($user, $convId);
$meId = $user['id'];

$st = db()->prepare("SELECT id, seq, author_user_id, kind, body, created_at, deleted_at,
                            TIMESTAMPDIFF(SECOND, created_at, NOW()) AS age_s
                       FROM messages WHERE conversation_id = ? AND seq = ? LIMIT 1");
$st->bind_param('si', $convId, $seq);
$st->execute();
$msg = $st->get_result()->fetch_assoc();
$st->close();

if (!$msg) { fail('NOT_FOUND', 'এই seq-এর বার্তা নেই', 404); }
if ((string)$msg['author_user_id'] !== (string)$meId) {
    fail('NOT_AUTHOR', 'নিজের বার্তা ছাড়া কেউ বদলাতে পারে না', 403);
}
if (!empty($msg['deleted_at'])) { fail('DELETED', 'মোছা বার্তা সংশোধন করা যায় না', 400); }
if ((string)$msg['kind'] !== 'text') {
    fail('KIND', 'শুধু লেখার বার্তা সংশোধন হয় (ফাইল/সিস্টেম নয়)', 400);
}
if ((int)$msg['age_s'] > CHAT_EDIT_WINDOW_S) {
    fail('EDIT_WINDOW',
        'সংশোধনের সময় শেষ (' . CHAT_EDIT_WINDOW_S . ' সেকেন্ড)', 400);
}

$changed = (string)$msg['body'] !== $body;

if ($changed) {
    db()->begin_transaction();
    try {
        $up = db()->prepare('UPDATE messages SET body = ?, edited_at = NOW()
                              WHERE conversation_id = ? AND seq = ?
                                AND author_user_id = ? AND deleted_at IS NULL');
        $up->bind_param('ssis', $body, $convId, $seq, $meId);
        $up->execute();
        $mine = $up->affected_rows > 0;
        $up->close();
        if (!$mine) { db()->rollback(); fail('NOOP', 'বার্তা বদলানো যায়নি', 409); }

        chat_log_message_event($convId, $seq, $msg['id'], 'edited', $meId);
        db()->commit();
    } catch (mysqli_sql_exception $e) {
        db()->rollback();
        fail('EDIT_FAILED', 'সংশোধন ব্যর্থ — আবার চেষ্টা করুন', 500);
    }
}

$now = db()->query('SELECT NOW() AS n')->fetch_assoc()['n'];

// Pusher trigger — changed হলেই পাঠানো হয় (নো-অপ এডিটে নয়)
if ($changed) {
    pusher_message_changed($convId, $seq, 'edited');
}

json_out([
    'ok'        => true,
    'seq'       => $seq,
    'conv'      => $convId,
    'changed'   => $changed,
    'body'      => $body,
    'edited_at' => $changed ? $now : null,
]);
