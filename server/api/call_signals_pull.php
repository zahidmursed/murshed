<?php
/**
 * GET call_signals_pull.php?after_id=<call_signals.id>
 * হেডার: Authorization: Bearer <token>
 * → { ok, max_id, signals: [ {type:'signal', event, call_id, conv, from, to} ] }
 *
 * **কেন আলাদা এন্ডপয়েন্ট (টাস্ক #৮৩):** কল-সিগন্যাল (`hangup`/`cancel`/`bye`/
 * `accept`…) এর আগে শুধু WebSocket-এ দিয়েই যেত — অ্যাপের পোলিং-ফলব্যাক
 * `messages_pull.php` তোলে, সিগন্যাল নয় (মাপা: `lib/`-এ `realtime_tail`-এর
 * কোনো কল নেই)। ফলে ওপাশের ফোনের ws বিচ্ছিন্ন থাকলে (Doze-জমা, নেটওয়ার্ক
 * ছেঁড়া, রি-কানেক্টের মাঝের জানালা) সে কাটলে/বাতিল করলেও এই পাশের স্ক্রিন
 * ৪৫ সেকেন্ড পর্যন্ত "রিং হচ্ছে…" দেখাতেই থাকত।
 *
 * `realtime_tail.php` এই কাজে চলে না: সেটি **shared-key-সুরক্ষিত** এবং Node-র
 * নিজের পোলিং-চ্যানেল — ওই কী ফোনের APK-তে ঢুকানো মানে প্রতিটি ফোনকে সিগন্যাল
 * আউটবক্সের পড়া অধিকার দেওয়া। তাই এখানে Bearer-টোকেন + নিজের-সারি-সীমা।
 *
 * নীতি:
 *  1. **শুধু নিজের** উদ্দেশ্যের সারি (`to_user_id = আমি`) — অন্যের কলের কিছু
 *     ফেরে না, ইভেন্ট/নাম্বারও নয়।
 *  2. **পড়া = মোছা নয়** (read-only)। Node-র আউটবক্স-ভোটা (`since_sig`) অক্ষুণ্ণ
 *     থাকে, তাই ফোন টানলেও ব্রাউজার-প্যানেল/রিয়েলটাইম কিছু হারায় না; একই
 *     কার্সরে বারবার টানা আইডেমপোটেন্ট (শুধু `id > after_id`)।
 *  3. **৬০ সেকেন্ডের জানালা** — অ্যাপ রিস্টার্টে `after_id=0` দিলেও মাসেরা পুরোনো
 *     `hangup` রিপ্লে হয়ে চলতে-থাকা নতুন কল কাটবে না (স্টেট-মেশিন নিজেও
 *     `end(id:)`-তে অন্য `call_id`র ইভেন্ট উপেক্ষা করে — দ্বৈত সুরক্ষা)।
 *  4. আউটপুট ঠিক **ws-এর `signal` ফ্রেমের আকৃতিতে** → ক্লায়েন্ট সেই এক
 *     `CallService.handleSignal()` পথেই চালায়, দ্বিতীয় ব্যাখ্যা-লজিক নয়।
 */
require_once __DIR__ . '/_call_lib.php';

$user  = require_user();
$me    = $user['id'];
$after = isset($_GET['after_id']) ? max(0, (int)$_GET['after_id']) : 0;

$st = db()->prepare(
    "SELECT s.id, s.call_id, s.conversation_id, s.event, s.actor_user_id, s.payload
       FROM call_signals s
       JOIN call_sessions cs ON cs.id = s.call_id
      WHERE s.to_user_id = ? AND s.id > ?
        AND s.created_at >= NOW() - INTERVAL 60 SECOND
        AND NOT (s.event = 'ring'
                 AND (cs.state NOT IN ('ringing','active')
                      OR cs.started_at < NOW() - INTERVAL 30 SECOND))
      ORDER BY s.id ASC
      LIMIT 50");
$st->bind_param('si', $me, $after);
$st->execute();

$maxId   = $after;
$signals = [];
foreach ($st->get_result() as $r) {
    $id = (int)$r['id'];
    if ($id > $maxId) { $maxId = $id; }
    // `payload` = ফ্রেমের বাকি চাবি ({"mode":"video"} / {"payload":{"sdp":…}}),
    // `call_signal_send.php` যা লেখে। খালি হলে পুরোনো আচরণ (শুধু ইভেন্ট)।
    $extra = null;
    if ($r['payload'] !== null && $r['payload'] !== '') {
        $d = json_decode($r['payload'], true);
        if (is_array($d)) { $extra = $d; }
    }
    $signals[] = array_merge([
        'type'    => 'signal',
        'event'   => (string)$r['event'],
        'call_id' => (string)$r['call_id'],
        'conv'    => (string)$r['conversation_id'],
        'from'    => (string)$r['actor_user_id'],
        'to'      => (string)$me,
    ], $extra ?? []);
}
$st->close();

// `server_time` শুধু ডিবাগের জন্য (ফোনের ঘড়ির সঙ্গে সার্ভার-জানালা মেলানো যায়);
// সিগন্যাল ছাড়া আর কিছু এখান থেকে বের হয় না — সেশন-অবস্থা `call_state.php`/
// প্যানেলের কাজ, এই এন্ডপয়েন্ট কেবল নিজের আউটবক্স-সারি পড়ে।
json_out([
    'ok'       => true,
    'max_id'   => $maxId,
    'signals'  => $signals,
    'server_time' => date('c'),
]);
