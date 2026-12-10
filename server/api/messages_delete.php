<?php
/**
 * POST messages_delete.php  {conversation_id, seq, mode?:'everyone'|'mine'}
 * হেডার: Authorization: Bearer <token>
 * → {ok, seq, mode, deleted_at}
 *
 * দুই মোড, দুই আলাদা দায়িত্ব:
 *
 *  * `everyone` (ডিফল্ট) — **রি-কল**: `messages.deleted_at = NOW()`, সবার ফোনে
 *    বার্তাটি ছায়ায় বদলায়। শর্ত: নিজের বার্তা, `CHAT_RECALL_WINDOW_S` (ডিফল্ট
 *    ২ মিনিট) এর ভেতরে, সার্ভার-ঘড়ি। ফাইল-বার্তা হলে সংযুক্তিও `deleted`
 *    অবস্থায় যায়; ব্লব-ডিস্কের কপি F১১ অটো-পার্জে পরে মোছে (সাথে সাথে নয়)।
 *  * `mine` — **শুধু আমার ফোনে লুকানো**: সার্ভারে বার্তা অক্ষত থাকে, অন্যের
 *    কিছুই বদলায় না; লেখে শুধু একটি সারি — `message_hides (message_id, user_id)`।
 *    `messages_pull.php` ও `conversations_list.php` সেই সারি দেখে বার্তাটি বাদ
 *    দেয়, তাই **আগের/পরের বাকি সব বার্তা থেকে যায়**।
 *    ⚠️ প্রথম খসরা (`conversation_members.visible_from_seq` এগিয়ে দেওয়া) বাতিল:
 *    এক বার্তা লুকাতে গিয়ে সেই সদস্যের পুরো ইতিহাস লুকে যেত (মাপা)।
 */
require_once __DIR__ . '/_chat_lib.php';
require_once __DIR__ . '/_pusher_lib.php';

$user   = require_user();
$b      = body();
$convId = substr(trim((string)($b['conversation_id'] ?? '')), 0, 36);
$seq    = (int)($b['seq'] ?? 0);
$mode   = strtolower(trim((string)($b['mode'] ?? 'everyone'))) === 'mine' ? 'mine' : 'everyone';

if ($convId === '' || $seq < 1) {
    fail('ARGS', 'conversation_id ও seq লাগবে', 400);
}

$ctx  = chat_membership($user, $convId);
$meId = $user['id'];

$st = db()->prepare("SELECT id, seq, author_user_id, kind, deleted_at, attachment_id,
                            TIMESTAMPDIFF(SECOND, created_at, NOW()) AS age_s
                       FROM messages WHERE conversation_id = ? AND seq = ? LIMIT 1");
$st->bind_param('si', $convId, $seq);
$st->execute();
$msg = $st->get_result()->fetch_assoc();
$st->close();

if (!$msg) { fail('NOT_FOUND', 'এই seq-এর বার্তা নেই', 404); }
if (!empty($msg['deleted_at']) && $mode === 'everyone') {
    json_out(['ok' => true, 'seq' => $seq, 'mode' => $mode, 'already' => true,
              'deleted_at' => (string)$msg['deleted_at']]);
}

if ($mode === 'mine') {
    // **প্রতি-বার্তা হাইড** (`message_hides`) — নিজের ছাড়া কারও কিছু বদলায় না,
    // সার্ভারে সারি অক্ষত থাকে, আর **ওপাশের বার্তাগুলোও থেকে যায়**।
    // (প্রথম খসরায় `visible_from_seq` এগিয়ে দেওয়া হয়েছিল — সেটি এক বার্তা
    // লুকাতে গিয়ে সেই সদস্যের পুরো ইতিহাস লুকে দিত; মাপা, তাই বদলানো হলো।)
    db()->begin_transaction();
    try {
        $hid = db()->prepare('INSERT IGNORE INTO message_hides (message_id, user_id) VALUES (?, ?)');
        $mid = (int)$msg['id'];
        $hid->bind_param('is', $mid, $meId);
        $hid->execute();
        $hid->close();
        db()->commit();
    } catch (mysqli_sql_exception $e) {
        db()->rollback();
        fail('HIDE_FAILED', 'লুকানো যায়নি — আবার চেষ্টা করুন', 500);
    }
    // লোকাল কপিও সঙ্গে সঙ্গে ছায়ায় বদলায় (অ্যাপ-পক্ষ) — তাই ইভেন্টে `deleted`
    // নয়, ক্লায়েন্ট এই রেসপন্স দেখেই নিজের সারি লুকিয়ে রাখে।
    json_out(['ok' => true, 'seq' => $seq, 'mode' => 'mine',
              'server_row_kept' => true, 'hidden_for_me' => true]);
}

/* ---- everyone: রি-কল (নিজের বার্তা ২ মিনিটে, অথবা admin যে কোনো সময়) ---- */
$isAdmin = ($user['role'] ?? '') === 'admin';
if (!$isAdmin) {
    if ((string)$msg['author_user_id'] !== (string)$meId) {
        fail('NOT_AUTHOR', 'নিজের বার্তা ছাড়া কেউ ফিরিয়ে নিতে পারে না', 403);
    }
    if ((int)$msg['age_s'] > CHAT_RECALL_WINDOW_S) {
        fail('RECALL_WINDOW',
            'রি-কলের সময় শেষ (' . CHAT_RECALL_WINDOW_S . ' সেকেন্ড)', 400);
    }
}

db()->begin_transaction();
try {
    $up = db()->prepare('UPDATE messages SET deleted_at = NOW()
                          WHERE conversation_id = ? AND seq = ?
                            AND (? = \'admin\' OR author_user_id = ?) AND deleted_at IS NULL');
    $role = (string)($user['role'] ?? '');
    $up->bind_param('siss', $convId, $seq, $role, $meId);
    $up->execute();
    $mine = $up->affected_rows > 0;
    $up->close();
    if (!$mine) { db()->rollback(); fail('NOOP', 'বার্তা মোসা যায়নি', 409); }

    // ফাইল-বার্তা: সংযুক্তিও মোছা-চিহ্নিত (ডিস্ক-কপি F১১ পরে পরিষ্কার করবে)
    if (!empty($msg['attachment_id'])) {
        $aid = (string)$msg['attachment_id'];
        $ad = db()->prepare("UPDATE attachments SET state = 'deleted'
                              WHERE id = ? AND state = 'ready'");
        $ad->bind_param('s', $aid);
        $ad->execute();
        $ad->close();
    }

    chat_log_message_event($convId, $seq, $msg['id'], 'deleted', $meId);
    db()->commit();
} catch (mysqli_sql_exception $e) {
    db()->rollback();
    fail('DELETE_FAILED', 'মোছা যায়নি — আবার চেষ্টা করুন', 500);
}

$now = db()->query('SELECT NOW() AS n')->fetch_assoc()['n'];

// Pusher trigger — everyone মোডে সবাইকে জানানো হয়
pusher_message_changed($convId, $seq, 'deleted');

json_out(['ok' => true, 'seq' => $seq, 'mode' => 'everyone', 'deleted_at' => $now]);
