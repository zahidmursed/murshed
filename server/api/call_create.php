<?php
/**
 * POST call_create.php
 *   ১-to-১ : {conversation_id, callee_user_id?, mode?: 'audio'|'video'}
 *   গ্রুপ  : {conversation_id, callee_user_ids?:[…], mode?}   (তালিকা না-দিলে = বাকি সব সদস্য)
 * হেডার: Authorization: Bearer <token>
 *   → ১-to-১ : {ok, call_id, mode, state:'ringing', callee}
 *   → গ্রুপ   : {ok, call_id, mode, state:'ringing', group:true, peers:[…], max_peers}
 *
 * P৪ (অডিও) · P৬ (১-to-১ ভিডিও) · P৯ (গ্রুপ mesh ≤৪)। কল সেশনের-row এখানেই তৈরি হয়;
 * SDP/ICE রিলে WebSocket-এ (`signal`), DB-তে সেটি আসে না (§৪.২)।
 *
 * দখল-নিয়ম: (ক) প্রেরক conv-এর সদস্য (খ) আমন্ত্রিতরা সেই conv-এর **সক্রিয়** সদস্য
 * (গ) কারো একটির বেশি খোলা কল চলে না — সব পাশেই 409
 * (ঘ) গ্রুপে ডাকিনীসহ সর্বোচ্চ `CALL_MAX_PEERS` (৪) — ছাড়লে 409 `CALL_FULL`।
 *
 * নকশা: `PLAN-GROUP-CALL-MESH.md` (সেশন-সারি একই থাকে, প্রতি-ব্যক্তি `call_participants`-এ)।
 */
require_once __DIR__ . '/_call_lib.php';

$user = require_user();
$b    = body();
$convId = substr(trim((string)($b['conversation_id'] ?? '')), 0, 36);
if ($convId === '') {
    $calleeParam = substr(trim((string)($b['callee_user_id'] ?? '')), 0, 36);
    if ($calleeParam !== '') {
        $cRes = chat_open_direct($user['id'], $calleeParam);
        $convId = $cRes['id'];
    }
}
$ctx  = chat_membership($user, $convId);
$conv = $ctx['conversation'];
$me   = $user['id'];

$mode = strtolower(trim((string)($b['mode'] ?? 'audio')));
if (!in_array($mode, ['audio', 'video'], true)) {
    $mode = 'audio';                        // অবৈধ মান → ডিফল্ট (পুরোনো আচরণই)
}

// ------------------------------------------------------------- গ্রুপ কল (P৯)
if ($conv['kind'] !== 'direct') {
    $names = [];                            // id → নাম (সক্রিয় সদস্য, নিজেকে বাদে)
    foreach (chat_members($convId) as $mm) {
        if ((string)$mm['id'] === $me) { continue; }
        $names[(string)$mm['id']] = (string)$mm['name'];
    }
    if (!$names) {
        fail('NO_CALLEE', 'গ্রুপে ডাকার জন্য আর একজন সক্রিয় সদস্য দরকার', 400);
    }

    $ask = [];
    $raw = $b['callee_user_ids'] ?? null;
    if (is_array($raw)) {
        foreach ($raw as $x) {
            $x = trim((string)$x);
            if ($x !== '') { $ask[] = $x; }
        }
    } else {
        $one = trim((string)($b['callee_user_id'] ?? ''));
        if ($one !== '') { $ask[] = $one; }
    }
    if ($ask === []) {
        $ask = array_keys($names);          // তালিকা না-দিলে বাকি সবাই
    }
    $ask = array_values(array_unique($ask));

    foreach ($ask as $uid) {
        if (!isset($names[$uid])) {
            fail('NOT_IN_CONV', 'যাঁকে ডাকা হয়েছে তিনি এই কথোপকথনের সক্রিয় সদস্য নন', 403);
        }
    }
    $total = 1 + count($ask);                // ডাকিনী + আমন্ত্রিত
    if ($total > CALL_MAX_PEERS) {
        fail('CALL_FULL',
            'এক কলে সর্বোচ্চ ' . CALL_MAX_PEERS . ' জন (mesh) — '
            . ($total - CALL_MAX_PEERS) . ' জন কম ডাকুন', 409);
    }

    call_expire_stale($me);
    // force-cancel caller এর আটকে-থাকা ringing calls (5+ সেকেন্ড পুরনো)
    $sfg = db()->prepare(
        "UPDATE call_sessions SET state='canceled', ended_at=NOW(), end_reason='force_cancel_new_call'
          WHERE state='ringing' AND caller_user_id=? AND started_at < DATE_SUB(NOW(), INTERVAL 5 SECOND)");
    $sfg->bind_param('s', $me);
    $sfg->execute();
    $sfg->close();
    if (call_open_session($me) !== null) {
        fail('ALREADY_CALLING', 'আপনার একটি কল চলছে — আগে শেষ করুন', 409);
    }
    foreach ($ask as $uid) {
        call_expire_stale($uid);
        if (call_open_session($uid) !== null) {
            fail('CALLEE_BUSY', ($names[$uid] ?: 'ওপাশের ব্যক্তি') . ' এখন কলে আছেন', 409);
        }
    }

    $callId = uuid4();
    // callee_user_id = NULL → গ্রুপ সেশন (§২০ মাইগ্রেশন এটিই খুলে দিয়েছে)
    $st = db()->prepare(
        'INSERT INTO call_sessions (id, conversation_id, caller_user_id, callee_user_id,
                                    mode, state, started_at, duration_s)
         VALUES (?, ?, ?, NULL, ?, \'ringing\', NOW(), 0)');
    $st->bind_param('ssss', $callId, $convId, $me, $mode);
    $st->execute();
    $st->close();

    $added = call_add_participants($callId, $me, $ask);
    // রিং **টেকসই** করো (মাপা ০৭/১১ গ্রুপ-ব্যর্থতা): অ্যাপের ws-রিং শুধু
    // তৎক্ষণাৎ পৌঁছায়; সকেট বন্ধ/Doze হলে ডাক চিরতরে হারাত। সার্ভার-সারি থাকলে
    // Node টেইল/Pusher/পোলিং তিন পথেই যায়, আর reconnect-এ `pending_rings` ফেরায়।
    $ringRows = call_ring_outbox($callId, $convId, $me, $mode, $ask);
    call_event($callId, 'create', 'ringing', $me);

    $peers = [];
    foreach (call_participants($callId) as $p) {
        $uid = (string)$p['user_id'];
        $peers[] = [
            'user_id' => $uid,
            'role'    => (string)$p['role'],
            'state'   => (string)$p['state'],
            'name'    => $uid === $me ? (string)$user['full_name'] : (string)($names[$uid] ?? ''),
        ];
    }
    json_out([
        'ok'             => true,
        'call_id'        => $callId,
        'mode'           => $mode,
        'state'          => 'ringing',
        'group'          => true,
        'peers'          => $peers,
        'invited'        => max(0, count($ask)),
        'participants'   => $added,
        'ring_outbox'    => $ringRows,
        'max_peers'      => CALL_MAX_PEERS,
        'ring_timeout_s' => CALL_RING_TIMEOUT,
    ]);
}

// ------------------------------------------------------------ ১-to-১ (P৪/P৬)
$callee = $conv['user_a'] === $me ? $conv['user_b'] : $conv['user_a'];
if ($callee === null || $callee === '' || $callee === $me) {
    fail('NO_CALLEE', 'প্রতিপক্ষ পাওয়া যায়নি', 400);
}
$asked = substr(trim((string)($b['callee_user_id'] ?? '')), 0, 36);
if ($asked !== '' && $asked !== $callee) {
    // অ্যাপ `peers` থেকে প্রতিপক্ষ বেছে নেয় (`is_me` দেখে); `chat_members()`-তে
    // সেই ফিল্ড না-থাকলে সে **নিজেকেই** প্রতিপক্ষ ধরত → এই 403 (মাপা: গেট K20)।
    // দুটি অবস্থা আলাদা করে বার্তা, যাতে সাপোর্টে এক লাইনে বোঝা যায়।
    if ($asked === $me) {
        fail('NOT_IN_CONV',
            'নিজেকেই প্রতিপক্ষ হিসেবে পাঠানো হয়েছে — অ্যাপ হালনাগাদ করুন'
            . ' (পরে: সংস্করণ ৭৭) বা বার্তা-তালিকা টেনে আবার চেষ্টা করুন', 403);
    }
    fail('NOT_IN_CONV',
        'এই ব্যক্তি এই কথোপকথনের ওপাশের পক্ষ নন — বার্তা-তালিকা টেনে'
        . ' আবার চেষ্টা করুন', 403);
}

call_expire_stale($me);
call_expire_stale($callee);

// ─── Force-cancel caller-এর যেকোনো আটকে-থাকা call ──────────────────────
// `call_expire_stale()` শুধু CALL_RING_TIMEOUT (45s) পার হওয়া calls ধরে।
// কিন্তু browser-এ getUserMedia/offer fail হলে call DB-তে 'ringing' থেকে যায়
// অথবা tab reload করলে hangup পৌঁছায় না — তাই ≤ 45s আটকে-থাকা call-ও
// এখানে force-cancel করা হচ্ছে।
$stForce = db()->prepare(
    "UPDATE call_sessions
        SET state = 'canceled', ended_at = NOW(), end_reason = 'force_cancel_new_call'
      WHERE state = 'ringing'
        AND caller_user_id = ?
        AND started_at < DATE_SUB(NOW(), INTERVAL 5 SECOND)");
$stForce->bind_param('s', $me);
$stForce->execute();
$stForce->close();

if (call_open_session($me) !== null) {
    fail('ALREADY_CALLING', 'আপনার একটি কল চলছে — আগে শেষ করুন', 409);
}
if (call_open_session($callee) !== null) {
    fail('CALLEE_BUSY', 'ওপাশের ব্যক্তি এখন কলে আছেন', 409);
}

$callId = uuid4();
$st = db()->prepare(
    'INSERT INTO call_sessions (id, conversation_id, caller_user_id, callee_user_id,
                                mode, state, started_at, duration_s)
     VALUES (?, ?, ?, ?, ?, \'ringing\', NOW(), 0)');
$st->bind_param('sssss', $callId, $convId, $me, $callee, $mode);
$st->execute();
$st->close();
call_event($callId, 'create', 'ringing', $me);

json_out([
    'ok'        => true,
    'call_id'   => $callId,
    'mode'      => $mode,
    'state'     => 'ringing',
    'callee'    => $callee,
    'ring_timeout_s' => CALL_RING_TIMEOUT,
]);
