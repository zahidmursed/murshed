<?php
/**
 * POST messages_read.php  {conversation_id, read_seq}
 * হেডার: Authorization: Bearer <token>
 * → {ok, read_seq}
 *
 * "পড়া" = প্রতি-ইউজার একটি পয়েন্টার, প্রতি-বার্তার receipt নয় — গ্রুপে সেটি
 * O(N²) লেখা লাগাত। GREATEST দিয়ে লেখা হয়, তাই পুরোনো/আউট-অফ-অর্ডার কল
 * (ইন্টারনেট দৌড়ে) কখনো পড়া অবস্থান **পেছিয়ে** দেয় না।
 */
require_once __DIR__ . '/_chat_lib.php';
require_once __DIR__ . '/_pusher_lib.php';

$user = require_user();
$b    = body();

$convId = substr(trim((string)($b['conversation_id'] ?? '')), 0, 36);
$seq    = max(0, (int)($b['read_seq'] ?? 0));

$ctx  = chat_membership($user, $convId);
$max  = (int)$ctx['conversation']['last_msg_seq'];
$from = (int)$ctx['member']['visible_from_seq'];
if ($seq > $max) {
    $seq = $max;               // ভবিষ্যতের seq দিলে বর্তমানে নামিয়ে আনা হয়
}

$uid = $user['id'];
$st = db()->prepare(
    'INSERT INTO conversation_reads (conversation_id, user_id, read_seq)
     VALUES (?, ?, ?)
     ON DUPLICATE KEY UPDATE read_seq = GREATEST(read_seq, VALUES(read_seq))');
$st->bind_param('ssi', $convId, $uid, $seq);
$st->execute();
$st->close();

// ফেরত দেওয়া হয় **যা সত্যিই স্টোর হয়েছে** — রিকোয়েস্টের মান নয়। নাহলে
// ক্লায়েন্ট ভেবে বসবে পড়া অবস্থান পেছিয়ে গেছে (গেট T2.5-এ ধরা পড়া ত্রুটি)।
$back = db()->prepare('SELECT read_seq FROM conversation_reads
                        WHERE conversation_id = ? AND user_id = ? LIMIT 1');
$back->bind_param('ss', $convId, $uid);
$back->execute();
$stored = (int)($back->get_result()->fetch_assoc()['read_seq'] ?? 0);
$back->close();

// Pusher read-receipt — ওপাশকে "দেখা হয়েছে ✓✓" আপডেট জানানো
pusher_read($convId, $uid, $stored);

json_out(['ok' => true, 'read_seq' => $stored, 'visible_from_seq' => $from]);
