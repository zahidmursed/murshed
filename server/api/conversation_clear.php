<?php
/**
 * POST api/conversation_clear.php — কথোপকথনের বার্তা ইতিহাস ক্লিয়ার / মুছে ফেলা।
 *
 * প্যারামিটার:
 *  - conversation_id: string (আবশ্যক)
 *  - mode: 'mine' | 'everyone' (ঐচ্ছিক, ডিফল্ট 'mine')
 *    * 'mine': শুধু এই ব্যবহারকারীর জন্য সব অতীত বার্তা মুছে ফেলা/লুকানো (visible_from_seq = last_seq)
 *    * 'everyone': সবার জন্য সব বার্তা মোছা (শুধু অ্যাডমিন বা গ্রুপ মালিক করতে পারে)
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
$mode = (string)($b['mode'] ?? 'mine');

if ($mode === 'everyone') {
    $isOwner = ($m['member']['member_role'] ?? '') === 'owner';
    if (!$isAdmin && !$isOwner) {
        fail('FORBIDDEN', 'সবার জন্য বার্তা মোছার অনুমতি শুধুমাত্র অ্যাডমিন বা গ্রুপ মালিকের আছে', 403);
    }

    db()->begin_transaction();
    try {
        $st = db()->prepare('UPDATE messages SET deleted_at = NOW() WHERE conversation_id = ? AND deleted_at IS NULL');
        $st->bind_param('s', $convId);
        $st->execute();
        $affected = $st->affected_rows;
        $st->close();

        // অডিও/ছবি অ্যাটাচমেন্ট থাকলে স্ট্যাটাস ডিলিটেড
        $attSt = db()->prepare("UPDATE attachments a
                                   JOIN messages m ON m.attachment_id = a.id
                                    SET a.state = 'deleted'
                                  WHERE m.conversation_id = ? AND a.state = 'ready'");
        $attSt->bind_param('s', $convId);
        $attSt->execute();
        $attSt->close();

        // সব সদস্যের `visible_from_seq` এগিয়ে দিই — কেবল deleted_at বসালে
        // পুরোনো ডিভাইসে আগের-নামানো বার্তা লোকাল DB-তে চিরকাল থেকে যেত
        // (পুল কার্সর ওগুলোর নিচে চলে যায়)। মিল-যাচাইয়ের মতোই এখন প্রতিটি
        // ফোন নিজের লোকাল কপি প্রুন করতে পারবে।
        $lastSeq = (int)($conv['last_msg_seq'] ?? 0);
        $stV = db()->prepare(
            'UPDATE conversation_members SET visible_from_seq = GREATEST(visible_from_seq, ?)
              WHERE conversation_id = ?');
        $stV->bind_param('is', $lastSeq, $convId);
        $stV->execute();
        $stV->close();

        // ⚠️ এখানে আগে `chat_log_message_event(..., 'cleared', ...)` ডাকা হত —
        // কিন্তু ওই ফাংশন কেবল 'edited'/'deleted' জানে, তাই প্রতিবার
        // fail('ARGS', 400) হয়ে ট্রানজেকশনসহ পুরো ক্লিয়ার ব্যর্থ হতো।
        // ইভেন্ট-টেবিলে 'cleared' ধরন রাখা হলে ভবিষ্যতে ফেরানো যাবে।

        db()->commit();
        json_out(['ok' => true, 'mode' => 'everyone', 'affected' => $affected]);
    } catch (Throwable $e) {
        db()->rollback();
        fail('DB_ERROR', 'বার্তা মুছতে সমস্যা হয়েছে: ' . $e->getMessage(), 500);
    }
}

// ডিফল্ট: শুধু নিজের জন্য ক্লিয়ার (mode = 'mine')
$lastSeq = (int)($conv['last_msg_seq'] ?? 0);

db()->begin_transaction();
try {
    // ১. visible_from_seq আপডেট যাতে ভবিষ্যতে আর পুরোনো মেসেজ না আসে
    $st1 = db()->prepare('UPDATE conversation_members SET visible_from_seq = ? WHERE conversation_id = ? AND user_id = ?');
    $st1->bind_param('iss', $lastSeq, $convId, $uid);
    $st1->execute();
    $st1->close();

    // ২. message_hides-এ যোগ যাতে বর্তমানেরগুলোও এই ইউজারের থেকে সম্পূর্ণ লুকিয়ে যায়
    $st2 = db()->prepare(
        'INSERT IGNORE INTO message_hides (message_id, user_id)
         SELECT id, ? FROM messages WHERE conversation_id = ?'
    );
    $st2->bind_param('ss', $uid, $convId);
    $st2->execute();
    $hidden = $st2->affected_rows;
    $st2->close();

    // ৩. রিড কাউন্টার আপডেট
    $st3 = db()->prepare(
        'INSERT INTO conversation_reads (conversation_id, user_id, read_seq, updated_at)
         VALUES (?, ?, ?, NOW())
         ON DUPLICATE KEY UPDATE read_seq = GREATEST(read_seq, VALUES(read_seq)), updated_at = NOW()'
    );
    $st3->bind_param('ssi', $convId, $uid, $lastSeq);
    $st3->execute();
    $st3->close();

    db()->commit();
    json_out(['ok' => true, 'mode' => 'mine', 'visible_from_seq' => $lastSeq, 'hidden' => $hidden]);
} catch (Throwable $e) {
    db()->rollback();
    fail('DB_ERROR', 'চ্যাট ক্লিয়ার করতে সমস্যা হয়েছে: ' . $e->getMessage(), 500);
}
