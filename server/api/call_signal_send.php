<?php
/**
 * POST call_signal_send.php  {call_id, event, to, payload?}
 * হেডার: Authorization: Bearer <token>
 * → {ok, id}
 *
 * **কেন (টাস্ক #৮৭):** কলের সিগন্যাল (`ring`/`offer`/`answer`/`ice`/`accept`/
 * `hangup`/`cancel` …) আজও **শুধু WebSocket**-এ দিয়ে যেত। অ্যাপের পোলিং-
 * ফলব্যাকের `MessageSource.send()` কিন্তু ফাঁকা (`chat_service.dart:42,89`),
 * মানে ws বিচ্ছিন্ন ফোনের সিগন্যাল **ডিভাইসের ভেতরেই নষ্ট হয়**: ডাকিনী নিজের
 * পক্ষে কল খুলতে পারে (`call_create.php` REST-তে চলে), অথচ ওপাশে ডাক পৌঁছায়
 * না, ৪৫ সে. পর `ring_timeout` (মাপা ০৭/Nov — 192.168.100.242 প্রতি ৪ সে.
 * `messages_pull.php` + প্রতি ৫ সে. `call_signals_pull.php`, অথচ node-লগে তার
 * `AUTH_OK` নেই; ৫টি ডাকই `missed/ring_timeout`)।
 *
 * **কী করে:** সিগন্যালটি `call_signals` আউটবক্সে বসিয়ে দেয়। সেখান থেকে
 *  - Node-র টেইল (`realtime_tail.php`, কার্সর `since_sig`) ws-সংযুক্ত গন্তব্যে
 *    **৪০০ মি.সে.-এর** মধ্যেই `signal` ফ্রেম পাঠায়, আর
 *  - গন্তব্য পুলিং-মোডে থাকলে `call_signals_pull.php` নিজের সারিগুলোই ফেরত দেয়।
 * দুই পাথেই আকৃতি এক (ws-ফ্রেম), তাই ক্লায়েন্টে `CallService.handleSignal()`
 * ছাড়া দ্বিতীয় ব্যাখ্যা-লজিক লাগে না।
 *
 * **নীতি:**
 *  1. **যারা কলে আছে তারাই শুধু** — `call_is_member($session, আমি)` না-হলে 403,
 *     গন্তব্যও অংশগ্রহণকারী হতে হবে (নিজেকে পাঠানো উপেক্ষিত)।
 *  2. **সেশন-ভিত্তিক, কনভারসেশন-অনুমান নয়** — `conv` এখান থেকে নেওয়া হয়,
 *     ক্লায়েন্টের দেওয়া মান বিশ্বাস নয়।
 *  3. `extra` (ফ্রেমের বাকি চাবি) **সীমিত** (২৪,০০০ বাইট) ও JSON-এ রূপান্তরিত; SDP/ICE ছাড়া আর
 *     কিছু এখানে বসে না, তাই বার্তার কনটেন্ট এই পথে যায় না (N-13 অক্ষুণ্ণ)।
 *  4. **শেষ-হওয়া কলে মিডিয়া-সিগন্যাল বাদ** — `ring`/`offer`/`answer`/
 *     `ice` চূড়ান্ত সেশনে 409 `SIGNAL_CLOSED`; `hangup`/`cancel`/`bye`/`ack`
 *     ইত্যাদি অ-ক্ষতিকৃত (dedupe ক্লায়েন্টের স্টেট-মেশিনেই)।
 *  5. ফ্লাড-সীমা: প্রতি ইউজার ৬০ সেকেন্ডে ৬০টি সারি → 429 `SIGNAL_RATE_LIMITED`
 *     (ভাঙা ক্লায়েন্ট আউটবক্স ভরে দেবে না)।
 *
 * পড়া = মোছা **নয়** (K22-এর মতোই): অ্যাডমিনের «জোর করে শেষ», Node-র টেইল ও
 * অন্য ডিভাইসের পুল একই সারি থেকে বঞ্চিত হয় না। পুরোনো সারি পরিষ্কার আগে থেকেই
 * থাকা সুইপ/মেয়াদের কাজ।
 */
require_once __DIR__ . '/_call_lib.php';

$user = require_user();
$me   = $user['id'];
$b    = body();

$callId = substr(trim((string)($b['call_id'] ?? '')), 0, 36);
$event  = strtolower(trim((string)($b['event'] ?? '')));
$to     = substr(trim((string)($b['to'] ?? '')), 0, 36);

// অ্যাপ যে ১৩টি ইভেন্টই পাঠায় (`call_service.dart`) — তালিকার বাইরে 400।
$allowed = ['ring', 'accept', 'answer', 'offer', 'ice', 'hangup', 'cancel',
            'decline', 'busy', 'bye', 'ack', 'roster', 'ice_restart'];
if ($callId === '' || $event === '' || $to === '') {
    fail('ARGS', 'call_id, event, to — তিনটিই লাগবে', 400);
}
if (!in_array($event, $allowed, true)) {
    fail('ARGS', 'অজানা সিগন্যাল-ইভেন্ট: ' . $event, 400);
}

$s = call_row($callId);
if (!$s) {
    fail('NOT_FOUND', 'কল খোঁজে পাওয়া যায়নি', 404);
}
if (!call_is_member($s, $me)) {
    fail('NOT_PARTICIPANT', 'আপনি এই কলের অংশগ্রহণকারী নন', 403);
}
if ($to === $me) {
    fail('ARGS', 'নিজেকে সিগন্যাল পাঠানো যায় না', 400);
}

$targets = call_participant_ids($callId);
$targets[] = (string)($s['caller_user_id'] ?? '');
$targets[] = (string)($s['callee_user_id'] ?? '');
$targets = array_values(array_unique(array_filter($targets)));
if (!in_array($to, $targets, true)) {
    fail('NOT_PARTICIPANT', 'গন্তব্য এই কলের অংশগ্রহণকারী নন', 403);
}

// শেষ-হওয়া সেশনে মিডিয়া-সিগন্যালের দরকার নেই (আর লিকও বাড়ে) — শুধু শেষ-করা
// ইভেন্টগুলোই ঢোকে, যাতে দুই পাশের স্ক্রিন ভাঙতে পারে।
$state = (string)($s['state'] ?? '');
if (call_is_final($state)
    && in_array($event, ['ring', 'offer', 'answer', 'ice', 'ice_restart'], true)) {
    fail('SIGNAL_CLOSED', 'এই কলটি ইতিমধ্যে শেষ (' . $state . ')', 409);
}

// ফ্লাড-সীমা (৬০ সে. জানালা, প্রতি ইউজার)
$cnt = db()->prepare('SELECT COUNT(*) c FROM call_signals
                       WHERE actor_user_id = ?
                         AND created_at >= NOW() - INTERVAL 60 SECOND');
$cnt->bind_param('s', $me);
$cnt->execute();
$perMin = (int)$cnt->get_result()->fetch_assoc()['c'];
$cnt->close();
if ($perMin >= 60) {
    fail('SIGNAL_RATE_LIMITED', 'এক মিনিটে অনেক সিগন্যাল — ইন্টারনেট/অ্যাপ চেক করুন', 429);
}

// extra: ws-ফ্রেমের বাকি চাবিগুলো — অর্থাৎ `{type, conv, to, call_id, event}`
// বাদে যা ক্লায়েন্ট পাঠাত (যেমন `{"mode":"video"}` বা
// `{"payload":{"sdp":…,"type":…}}` বা `{"payload":{"candidate":…}}`)। কলামের নাম
// `payload`-ই থাকছে, কিন্তু ভেতরে **ফ্রেমের এক্সট্রা** বসে → টেইল/পুল সেগুলো
    // ফ্রেমে মার্জ করে, তাই ক্লায়েন্টের `CallSignal.parse` দ্বিতীয় ব্যাখ্যা চায় না।
$extraRaw = $b['extra'] ?? $b['payload'] ?? null;   // পুরোনো ক্লায়েন্ট: `payload`
$payloadJson = null;
if ($extraRaw !== null && $extraRaw !== '' && $extraRaw !== []) {
    $norm = is_string($extraRaw) ? json_decode($extraRaw, true) : $extraRaw;
    if (!is_array($norm)) {
        fail('ARGS', 'extra অবশ্যই JSON অবজেক্ট', 400);
    }
    // নিরাপত্তা-প্রান্ত: এই চাবিগুলো সবসময় সার্ভার-নির্ধারিত, ক্লায়েন্ট-প্রদত্ত
    // মান ঢুকতে পারবে না (নইলে `to`/`from` ছদ্মবেশ সম্ভব)।
    foreach (['type', 'conv', 'to', 'call_id', 'event', 'from'] as $reserved) {
        unset($norm[$reserved]);
    }
    $encoded = json_encode($norm, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    if ($encoded === false || $encoded === '[]' || strlen($encoded) > 24000) {
        fail('PAYLOAD_TOO_LARGE', 'extra ২৪ হাজার বাইটের বেশি বা খালি', 413);
    }
    $payloadJson = $encoded;
}

$convId = (string)($s['conversation_id'] ?? '');
$ins = db()->prepare('INSERT INTO call_signals
                        (call_id, conversation_id, to_user_id, event, actor_user_id, payload)
                      VALUES (?, ?, ?, ?, ?, ?)');
$ins->bind_param('ssssss', $callId, $convId, $to, $event, $me, $payloadJson);
$ins->execute();
$newId = (int)db()->insert_id;
$ins->close();

// শেয়ার্ড হোস্টিংয়ে Pusher-এর মাধ্যমে প্রাপককে রিয়েলটাইমে সিগন্যাল নোটিশ জানাই
require_once __DIR__ . '/_pusher_lib.php';
if ($convId !== '' && pusher_enabled()) {
    pusher_trigger("private-conv-$convId", 'signal:new', [
        'call_id' => $callId,
        'to'      => $to,
        'event'   => $event,
    ]);
}

// Node ৪০০ মি.সে.-এর মধ্যেই টেইল করে পৌঁছে দেয় — এখানে তাড়াহুড়োর পুশ লাগে না;
// দেরি মাপতে চাইলে `/health`-এর `sig_id` আর ফোনের পরের পুল দেখা যায়।
json_out(['ok' => true, 'id' => $newId]);
