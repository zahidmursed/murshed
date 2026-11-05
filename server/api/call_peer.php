<?php
/**
 * POST call_peer.php  {call_id, state:'active'|'declined'|'left', end_reason?}
 * হেডার: Authorization: Bearer <token>
 * → {ok, state, session_state, duration_s, peers:[…], deduped}
 *
 * P৯ (গ্রুপ কল) — **প্রতি-অংশগ্রহণকারীর** অবস্থা এখানেই বদলায় (নিজের জন্যই কেবল)।
 * সামগ্রিক সেশন-অবস্থা (`call_sessions.state`) এখান থেকে `call_resolve_session()`
 * দিয়ে হিসাব হয় (§৩-এর নিয়ম), তাই UI-র "কে কে আছেন" এক কলতেই মিলিয়ে যায়।
 *
 * কেন আলাদা এন্ডপয়েন্ট: `call_state.php` = *সেশনের* অবস্থা (কারো এক ছাড়লেই পুরো
 * কল শেষ হওয়ার কথা নয়); গ্রুপে প্রতি-ব্যক্তির `ringing→active→left` আলাদা সত্য।
 * ১-to-১ কলে এই এন্ডপয়েন্টে অংশগ্রহণকারী-সারি না-থাকায় `NOT_PARTICIPANT` 403 —
 * পুরোনো ক্লায়েন্ট পুরোনো পথই ব্যবহার করে, কিছু ভাঙে না।
 */
require_once __DIR__ . '/_call_lib.php';

$user = require_user();
$b    = body();
$callId = substr(trim((string)($b['call_id'] ?? '')), 0, 36);
$to     = strtolower(trim((string)($b['state'] ?? '')));
$reason = substr(trim((string)($b['end_reason'] ?? '')), 0, 40);
$me     = $user['id'];

$allowed = ['active', 'declined', 'left'];
if (!in_array($to, $allowed, true)) {
    fail('ARGS', 'অবস্থা ঠিক নয় (' . implode('|', $allowed) . ')', 400);
}

$s = call_row($callId);
if (!$s) {
    fail('NOT_FOUND', 'কল খোঁজে পাওয়া যায়নি', 404);
}
if (!call_is_group($s)) {
    fail('NOT_GROUP', 'এটি ১-to-১ কল — `call_state.php` ব্যবহার করুন', 400);
}
if (!call_is_member($s, $me)) {
    fail('NOT_PARTICIPANT', 'আপনি এই কলের অংশগ্রহণকারী নন', 403);
}

call_expire_stale($me);

$res = call_peer_set($callId, $me, $to, $reason === '' ? null : $reason);
if ($res[0] === false) {
    // অংশগ্রহণকারী হারানো/ভুল রূপান্তর — দুটোই স্পষ্ট কোডে ফেরত
    if ($res[1] === 'NOT_PARTICIPANT') {
        fail('NOT_PARTICIPANT', 'আপনি এই কলের অংশগ্রহণকারী নন', 403);
    }
    fail('BAD_TRANSITION', 'এই অবস্থা-পরিবর্তন গ্রহণযোগ্য নয়: ' . $res[1], 400);
}

$fresh = call_resolve_session($callId, $me);
$peers = [];
foreach (call_participants($callId) as $p) {
    // `end_reason` = কেন ছেড়েছে/কেন যোগ দেয়নি (টাস্ক #৮১: ফোনে "ধরুন" ব্যর্থ
    // হলে কারণটি এখানেই লেখে, তাই প্যানেল/DB থেকেই আলাদা করা যায়)
    $peers[] = ['user_id'    => (string)$p['user_id'],
                'role'       => (string)$p['role'],
                'state'      => (string)$p['state'],
                'end_reason' => $p['end_reason'] !== null ? (string)$p['end_reason'] : null];
}
json_out([
    'ok'            => true,
    'state'         => $to,
    'session_state' => (string)($fresh['state'] ?? ''),
    'duration_s'    => (int)($fresh['duration_s'] ?? 0),
    'peers'         => $peers,
    'deduped'       => ($res[1] === 'deduped'),
]);
