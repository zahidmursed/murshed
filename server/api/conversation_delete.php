<?php
/**
 * POST api/conversation_delete.php — কথোপকথন মুছে ফেলা বা ত্যাগ করা।
 *
 * প্যারামিটার:
 *  - conversation_id: string (আবশ্যক)
 *  - purge: bool (ঐচ্ছিক, শুধু অ্যাডমিন এর জন্য — সম্পূর্ণ ডাটাবেজ থেকে মোছা)
 */
declare(strict_types=1);

require_once __DIR__ . '/_chat_lib.php';

$user = require_user();
$uid  = (string)$user['id'];
$isAdmin = ($user['role'] ?? '') === 'admin';

$raw = file_get_contents('php://input');
$b = json_decode($raw ?: '[]', true) ?: $_POST;

$convId = substr(trim((string)($b['conversation_id'] ?? '')), 0, 36);
if ($convId === '') {
    fail('ARGS', 'conversation_id আবশ্যক', 400);
}

$m = chat_membership($user, $convId);
$conv = $m['conversation'];
$purge = !empty($b['purge']) && $isAdmin;

if ($purge) {
    db()->begin_transaction();
    try {
        $st = db()->prepare('DELETE FROM conversations WHERE id = ?');
        $st->bind_param('s', $convId);
        $st->execute();
        $st->close();
        db()->commit();
        json_out(['ok' => true, 'purged' => true]);
    } catch (Throwable $e) {
        db()->rollback();
        fail('DB_ERROR', 'কথোপকথন স্থায়ীভাবে মুছতে ব্যর্থ: ' . $e->getMessage(), 500);
    }
}

// সাধারণ ইউজারের ক্ষেত্রে
db()->begin_transaction();
try {
    $lastSeq = (int)($conv['last_msg_seq'] ?? 0);
    // ১. left_at = NOW() যাতে লিস্টে আর না আসে
    $st = db()->prepare('UPDATE conversation_members SET left_at = NOW(), visible_from_seq = ? WHERE conversation_id = ? AND user_id = ?');
    $st->bind_param('iss', $lastSeq, $convId, $uid);
    $st->execute();
    $st->close();

    // ২. বিদ্যমান সব বার্তা হাইড
    $st2 = db()->prepare(
        'INSERT IGNORE INTO message_hides (message_id, user_id)
         SELECT id, ? FROM messages WHERE conversation_id = ?'
    );
    $st2->bind_param('ss', $uid, $convId);
    $st2->execute();
    $st2->close();

    // ৩. গ্রুপ হলে নোটিস দেওয়া
    if ($conv['kind'] === 'group') {
        $name = (string)($user['full_name'] ?? 'সদস্য');
        chat_insert_system_message($convId, "«{$name}» গ্রুপ ত্যাগ করেছেন।");
    }

    db()->commit();
    json_out(['ok' => true, 'deleted' => true, 'conversation_id' => $convId]);
} catch (Throwable $e) {
    db()->rollback();
    fail('DB_ERROR', 'কথোপকথন মুছতে সমস্যা হয়েছে: ' . $e->getMessage(), 500);
}
