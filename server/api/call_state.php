<?php
/**
 * POST call_state.php  {call_id, state, end_reason?}
 * হেডার: Authorization: Bearer <token>
 * → {ok, state, duration_s, deduped:bool}
 *
 * বুলেটপ্রুফ-অর্ডারিং: ফোন নেট ছেড়ে দিয়ে একই ইভেন্ট দুবার পাঠাতে পারে, অথবা
 * 'active'-এর পরে বিলম্বে 'ringing' আসতে পারে। নিয়ম:
 *  * একই অবস্থা আবার → 200 `{deduped:true}` (অবস্থা-লেখা হয় না)
 *  * **টাস্ক #৯০:** সেই `deduped` পথেও `avg_rtt_ms`/`max_jitter_ms`/`packet_loss`
 *    আসলে সেগুলো লেখা হয় (`call_stats_write()`), উত্তরে `stats_updated:true` —
 *    এটি **অবস্থা-ইভেন্ট নয়**, `call_events`-এ সারি বাড়ে না
 *  * অবস্থা **চূড়ান্ত** (ended/missed/declined/canceled/failed) হয়ে গেলে পরে
 *    অন্য কিছু → 409 ENDED (রেকর্ড আর নড়াতে দেওয়া হয় না; মাপও না)
 *  * মানচিত্রে-না-থাকা রূপান্তর → 400 BAD_TRANSITION
 *  * `duration_s` সার্ভার-ঘড়িতে (`connected_at → NOW()`), ফোনের ঘড়ি নয়
 */
require_once __DIR__ . '/_call_lib.php';

$user = require_user();
$b    = body();
$callId = substr(trim((string)($b['call_id'] ?? '')), 0, 36);
$to     = strtolower(trim((string)($b['state'] ?? '')));
$reason = substr(trim((string)($b['end_reason'] ?? '')), 0, 40);
$avgRtt = isset($b['avg_rtt_ms']) ? max(0, min(10000, (int)$b['avg_rtt_ms'])) : null;
$maxJitter = isset($b['max_jitter_ms']) ? max(0, min(10000, (int)$b['max_jitter_ms'])) : null;
$pktLoss = isset($b['packet_loss']) ? max(0, min(1000000, (int)$b['packet_loss'])) : null;
$me     = $user['id'];

$allowedStates = ['active', 'declined', 'missed', 'canceled', 'ended', 'failed'];
if (!in_array($to, $allowedStates, true)) {
    fail('ARGS', 'অবস্থা ঠিক নয় (' . implode('|', $allowedStates) . ')', 400);
}

$row = call_row($callId);
if (!$row) {
    fail('NOT_FOUND', 'কল খুঁজে পাওয়া যায়নি', 404);
}
if (!call_is_member($row, $me)) {
    // ১-to-১: caller/callee; গ্রুপ: অংশগ্রহণকারী-তালিকা (`call_participants`)
    fail('NOT_MEMBER', 'আপনি এই কলের পক্ষ নন', 403);
}

call_expire_stale($me);
if ((string)($row['callee_user_id'] ?? '') !== '' && $row['callee_user_id'] !== $me) {
    call_expire_stale((string)$row['callee_user_id']);
}
// গ্রুপ কল (P৯): প্রতি অংশগ্রহণকারীর আটকে-থাকা রিং/কলও একই নিয়মে পরিষ্কার
foreach (call_participant_ids($callId) as $pid) {
    if ($pid !== $me) { call_expire_stale($pid); }
}
// শেষের-আগে-একবার-পড়া: এক্সপায়ার সারিকেও বদলাতে পারে
$from = (string)$row['state'];
$row  = call_row($callId) ?? $row;
$from = (string)$row['state'];

if ($from === $to) {
    // টাস্ক #৯০: অবস্থা একই থাকলেও **মাপ** বসাতে দেওয়া (`call_stats_write`)।
    // আগে এখানে একবারে ফেরত আসত, তাই কল-চলাকালীন প্রতি-৫-সেকেন্ডের
    // গুণমান-পোস্ট (`state:'active'` আবার) কিছুই লিখত না — মাপা: avg_rtt_ms
    // ৯৮/৯৮ NULL, প্যানেলের বিলম্ব/জিটার/হারানো মিটার সবসময় ফাঁকা।
    $statsUpdated = call_stats_write($callId, $avgRtt, $maxJitter, $pktLoss);
    json_out(['ok' => true, 'state' => $from,
              'duration_s' => (int)$row['duration_s'], 'deduped' => true,
              'stats_updated' => $statsUpdated]);
}
if (call_is_final($from)) {
    fail('ENDED', 'এই কল আগেই শেষ হয়েছে (' . $from . ')', 409);
}
if (!call_transition_ok($from, $to)) {
    fail('BAD_TRANSITION', "$from → $to গ্রহণযোগ্য নয়", 400);
}

$st = db()->prepare('UPDATE call_sessions SET state = ? WHERE id = ? AND state = ?');
$st->bind_param('sss', $to, $callId, $from);
$st->execute();
$changed = $st->affected_rows;
$st->close();
if ($changed === 0) {
    // কেউই আগেই বদলে ফেলেছে (দুই পাশ একই সাথে) — বর্তমানটিই ফেরত। মাপ তবু
    // লেখা যায় (অবস্থা চূড়ান্ত না-হলে), নাহলে সেই নমুনাটি হারিয়ে যায়।
    $statsUpdated = call_stats_write($callId, $avgRtt, $maxJitter, $pktLoss);
    $now = call_row($callId);
    json_out(['ok' => true, 'state' => $now['state'],
              'duration_s' => (int)$now['duration_s'], 'deduped' => true,
              'stats_updated' => $statsUpdated]);
}

// সময়-স্ট্যাম্প ও দৈর্ঘ্য (সব prepared statement — SQL কনক্যাট নয়)
if ($to === 'active') {
    $ac = db()->prepare('UPDATE call_sessions SET connected_at = NOW() WHERE id = ?');
    $ac->bind_param('s', $callId);
    $ac->execute();
    $ac->close();
}
if (!call_is_final($to) && ($avgRtt !== null || $maxJitter !== null || $pktLoss !== null)) {
    // #৯০: প্রথমবার-ঠিক-মাপ (ধরা-মুহূর্তেই `state:'active'`-এর সঙ্গে পাঠালে)
    // চূড়ান্ত-লেখার ব্লকে ঢোকে না — সেটি শুধু শেষ-অবস্থার জন্য। এখানে বসানো
    // না-করলে সেই নমুনাটি পুরো কল জুড়ে হারিয়ে যেত।
    call_stats_write($callId, $avgRtt, $maxJitter, $pktLoss);
}
if (call_is_final($to)) {
    $auto = $to;          // কারণ হিসেবে অবস্থাই বসে, কিছু না দিলে
    $en = db()->prepare(
        'UPDATE call_sessions
            SET ended_at = NOW(),
                duration_s = COALESCE(TIMESTAMPDIFF(SECOND, connected_at, NOW()), 0),
                end_reason = COALESCE(NULLIF(?, \'\'), ?),
                avg_rtt_ms = COALESCE(?, avg_rtt_ms),
                max_jitter_ms = COALESCE(?, max_jitter_ms),
                packet_loss = COALESCE(?, packet_loss)
          WHERE id = ?');
    $en->bind_param('ssiiis', $reason, $auto, $avgRtt, $maxJitter, $pktLoss, $callId);
    $en->execute();
    $en->close();
}
call_event($callId, $from, $to, $me);
if (call_is_group($row) && call_is_final($to)) {
    // গ্রুপ: কল শেষ মানে সবার সারিও বন্ধ (নাহলে 'active' participant থেকে যাবে)
    call_peer_forget_all($callId, 'left');
}

$fresh = call_row($callId);
json_out([
    'ok'         => true,
    'state'      => $fresh['state'],
    'duration_s' => (int)$fresh['duration_s'],
    'end_reason' => $fresh['end_reason'],
    'deduped'    => false,
]);
