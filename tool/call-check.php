<?php
/**
 * tool/call-check.php — P৪ কল-স্টেট ব্যাকএন্ডের গেট (চেক T-৫ + কল-নিয়ম)।
 *
 * চালালে: ৩টি টেস্ট-ইউজার (`call_*test@invalid.local`) + কয়েকটি সেশন তৈরি হয়,
 * শেষে সব মুছে যায় (`call_events` FK CASCADE — F12)।
 *
 * মাপা হয়: 401 / 403 NOT_MEMBER / গ্রুপ-কল 400 / ringing→active→ended ক্রম /
 * ডুপ-ইভেন্ট dedupe / অবৈধ রূপান্তর 400 / চূড়ান্ত-পরে 409 / BUSY 409 /
 * রিং-টাইমআউট এক্সপায়ার (SQL-সময় পিছিয়ে) / সর্বোচ্চ-মেয়াদ এক্সপায়ার /
 * duration_s সার্ভার-ঘড়িতে / call_events-অডিট সংখ্যা / **K21–K22: সিগন্যাল-
 * পোলিং এন্ডপয়েন্ট** (নিজের-সারি-সীমা, ws-ফ্রেম আকৃতি, কার্সর, read-only) /
 * **K25–K26: গুণমানের মাপ** (অবস্থা-অপরিবর্তিত পোস্টেও বসে, অডিট-সারি বাড়ে না,
 * আংশিক মাপ আগের মান রাখে, চূড়ান্ত-রেকর্ড আর নড়ে না) /
 * **K27–K28: শেষ-লেখার নিয়ম** (ধরা-না-হওয়া কলে `missed`/`canceled` — `ringing`-এ
 * `ended` সত্যিই 400; `failed`-এ কারণ `end_reason`-এ ৪০ অক্ষরে কাটা অবস্থায় বসে) /
 * ক্লিনআপ।
 *
 *   php tool/call-check.php
 *
 * ⚠️ K15 "সব সারণি ০" দাবি **করে না** — এই পিসিতে দুই ফোনের আসল
 * কথোপকথন/কল-রেকর্ড আছে। দাবি: এই রানের টেস্ট-সারিগুলো CASCADE-তে মুছে গেছে,
 * আসল ডেটা অক্ষত।
 */
declare(strict_types=1);
$m = new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
$m->set_charset('utf8mb4');
$BASE = 'http://127.0.0.1/Jamiatussunnah_apps/api';

function api(string $file, array $json, string $token = ''): array {
    $ch = curl_init($GLOBALS['BASE'] . '/' . $file);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true, CURLOPT_POST => true, CURLOPT_TIMEOUT => 20,
        CURLOPT_HTTPHEADER => ['Content-Type: application/json',
                               'Authorization: Bearer ' . $token],
        CURLOPT_POSTFIELDS => json_encode($json, JSON_UNESCAPED_UNICODE),
    ]);
    $b = curl_exec($ch); $c = curl_getinfo($ch, CURLINFO_HTTP_CODE); curl_close($ch);
    return ['code' => $c, 'json' => json_decode((string)$b, true)];
}
function uuid(): string {
    $h = bin2hex(random_bytes(20));
    return sprintf('%s-%s-%s-%s-%s', substr($h, 0, 8), substr($h, 8, 4),
        substr($h, 12, 4), substr($h, 16, 4), substr($h, 20, 12));
}

$fails = 0;
$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    echo str_pad($id, 6) . ($ok ? 'PASS ' : 'FAIL ') . str_pad($what, 42) . '| ' . $got . "\n";
    if (!$ok) $fails++;
};

/** সাময়িক ইউজার + ১ দিনের টোকেন (chat-test-users.php-এরই প্যাটার্ন)। */
function makeUser(mysqli $m, string $email, string $name): array {
    $id = uuid();
    $st = $m->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                       VALUES (?, ?, ?, ?, ?, NOW())');
    $hash = password_hash(bin2hex(random_bytes(16)), PASSWORD_DEFAULT);
    $role = 'teacher';
    $st->bind_param('sssss', $id, $email, $name, $role, $hash);
    $st->execute();
    $token = 'TESTCALL' . substr(bin2hex(random_bytes(16)), 0, 24);
    $tk = $m->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                       VALUES (?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))');
    $dev = 'call-probe';
    $tk->bind_param('sss', $token, $id, $dev);
    $tk->execute();
    return ['id' => $id, 'token' => $token];
}

$beforeReal = (int)$m->query('SELECT COUNT(*) c FROM call_sessions')->fetch_assoc()['c'];

// ---- সেটআপ: A/B/C + ১-to-১ (A-B) ও গ্রুপ (A+B+C) কথোপকথন ----
$A = makeUser($m, 'call_a_test@invalid.local', 'TEST-কল-আ');
$B = makeUser($m, 'call_b_test@invalid.local', 'TEST-কল-বি');
$C = makeUser($m, 'call_c_test@invalid.local', 'TEST-কল-সি');

$open = api('conversations_open.php', ['peer_user_id' => $B['id']], $A['token']);
$conv = (string)($open['json']['conversation']['id'] ?? '');
$grp  = api('group_create.php', ['title' => 'কল-গেট গ্রুপ', 'member_ids' => [$B['id'], $C['id']]], $A['token']);
$gConv = (string)($grp['json']['conversation']['id'] ?? '');
$gate('K0', 'সেটআপ: ৩ ইউজার + direct ও গ্রুপ conv', $conv !== '' && $gConv !== '',
    'conv=' . substr($conv, 0, 8) . ' group=' . substr($gConv, 0, 8));

// ---- K18: conversations_open.php-এর peers-এ `is_me` আছে কি না (মূল-কারণ-গেট) ----
// অনুমান-বাগ: `chat_members()` আউটপুটে `is_me` না-থাকলে অ্যাপ
// `peers.firstWhere((p) => !p.isMe)` দিয়ে **নিজেকেই** প্রতিপক্ষ ধরে →
// কল চাপলে 403 «এই ব্যক্তি এই কথোপকথনে নেই»। অ্যাপ ঠিক সেই ফিল্ডটিই পড়ে।
$openPeers = $open['json']['conversation']['peers'] ?? [];
$meTrue = array_values(array_filter($openPeers, fn($p) => ($p['is_me'] ?? null) === true));
$meNames = array_map(fn($p) => (string)($p['id'] ?? '-'), $meTrue);
$gate('K18', 'conversations_open: peers-এ ঠিক ১ জন is_me=true (আমি)',
    count($openPeers) >= 2 && count($meTrue) === 1 && (string)($meTrue[0]['id'] ?? '') === $A['id'],
    'peers=' . count($openPeers) . ' is_me_সত্য=' . count($meTrue)
    . ' [' . implode(',', array_map(fn($p) => substr((string)($p['id'] ?? ''), 0, 4)
        . ':' . var_export($p['is_me'] ?? '(নেই)', true), $openPeers)) . ']');

// ---- K19: গ্রুপ তৈরির উত্তরেও `is_me` (একই ফাংশন-ফাঁক) ----
$grpPeers = $grp['json']['conversation']['peers'] ?? [];
$grpMe = count(array_filter($grpPeers, fn($p) => ($p['is_me'] ?? null) === true));
$gate('K19', 'group_create: peers-এ ঠিক ১ জন is_me=true', $grpMe === 1,
    'peers=' . count($grpPeers) . ' is_me_সত্য=' . $grpMe);

// ---- K1: call_create → ringing ----
$r = api('call_create.php', ['conversation_id' => $conv, 'callee_user_id' => $B['id']], $A['token']);
$callId = (string)($r['json']['call_id'] ?? '');
$gate('K1', 'call_create → ringing + call_id', $r['code'] === 200 && ($r['json']['state'] ?? '') === 'ringing' && $callId !== '',
    'HTTP ' . $r['code'] . ' state=' . ($r['json']['state'] ?? '-') . ' call=' . substr($callId, 0, 8));

// ---- K2: টোকেন ছাড়া → 401 ----
$noTok = api('call_create.php', ['conversation_id' => $conv, 'callee_user_id' => $B['id']]);
$gate('K2', 'টোকেন ছাড়া → 401 (খালি 200 নয়)', $noTok['code'] === 401, 'HTTP ' . $noTok['code']);

// ---- K3: কথোপকথনের বাইরের ইউজার → 403 ----
$out = api('call_create.php', ['conversation_id' => $conv, 'callee_user_id' => $B['id']], $C['token']);
$gate('K3', 'নন-সদস্য → 403', $out['code'] === 403, 'HTTP ' . $out['code'] . ' error=' . ($out['json']['error'] ?? '-'));

// ---- K4: গ্রুপ conv এখন **অস্বীকৃত নয়** (P৯ চালু) ----
// আগে এখানে 400 `GROUP_CALL_LATER` ফিরত। এখন গ্রুপ পথ সক্রিয় — এই গেটের
// মুখ্য প্রমাণ `tool/group-call-check.php` (G1–G17); এখানে শুধু রিগ্রেশন দেখা হয়
// যে পুরোনো "পরের ধাপে" অস্বীকৃতি আর আসে না (এই মুহূর্তে A-র খোলা কল থাকায়
// দ্বিতীয়-ব্যস্ততার 409 আসে — সেটিও গ্রুপ-পথেরই প্রমাণ)।
$g = api('call_create.php', ['conversation_id' => $gConv, 'callee_user_id' => $B['id']], $A['token']);
$gate('K4', 'গ্রুপ conv → `GROUP_CALL_LATER` আর না (P৯ সক্রিয়)',
    ($g['json']['error'] ?? '') !== 'GROUP_CALL_LATER' && in_array($g['code'], [200, 403, 409], true),
    'HTTP ' . $g['code'] . ' error=' . ($g['json']['error'] ?? '-'));

// ---- K5: ডাকিনীর আরেকটি খোলা কল → 409 ALREADY_CALLING ----
$again = api('call_create.php', ['conversation_id' => $conv, 'callee_user_id' => $B['id']], $A['token']);
$gate('K5', 'দ্বিতীয় কল (নিজের খোলা আছে) → 409', $again['code'] === 409 && ($again['json']['error'] ?? '') === 'ALREADY_CALLING',
    'HTTP ' . $again['code'] . ' error=' . ($again['json']['error'] ?? '-'));

// ---- K6: পক্ষ না-হওয়া ইউজার state পাঠাতে পারে না → 403 ----
$bad = api('call_state.php', ['call_id' => $callId, 'state' => 'active'], $C['token']);
$gate('K6', 'তৃতীয় পক্ষ call_state → 403 NOT_MEMBER', $bad['code'] === 403, 'HTTP ' . $bad['code'] . ' error=' . ($bad['json']['error'] ?? '-'));

// ---- K7: ক্যালি ধরলো → active, connected_at বসে ----
$act = api('call_state.php', ['call_id' => $callId, 'state' => 'active'], $B['token']);
$row = $m->query("SELECT state, connected_at FROM call_sessions WHERE id='" . $m->real_escape_string($callId) . "'")->fetch_assoc();
$gate('K7', 'ringing → active (সার্ভারে connected_at)', $act['code'] === 200 && ($row['state'] ?? '') === 'active' && !empty($row['connected_at']),
    'HTTP ' . $act['code'] . ' state=' . ($row['state'] ?? '-') . ' connected=' . ($row['connected_at'] ?? '-'));

// ---- K8: ডুপ active → deduped, অডিটে বাড়েনি ----
$evBefore = (int)$m->query("SELECT COUNT(*) c FROM call_events WHERE call_id='" . $m->real_escape_string($callId) . "'")->fetch_assoc()['c'];
$dup = api('call_state.php', ['call_id' => $callId, 'state' => 'active'], $B['token']);
$evAfter = (int)$m->query("SELECT COUNT(*) c FROM call_events WHERE call_id='" . $m->real_escape_string($callId) . "'")->fetch_assoc()['c'];
$gate('K8', 'ডুপ active → 200 deduped, অডিট অক্ষত', $dup['code'] === 200 && (($dup['json']['deduped'] ?? false) === true) && $evAfter === $evBefore,
    'HTTP ' . $dup['code'] . ' deduped=' . var_export($dup['json']['deduped'] ?? null, true) . ' events=' . $evBefore . '->' . $evAfter);

// ---- K9: মানচিত্রে-না-থাকা রূপান্তর → 400 BAD_TRANSITION ----
$ill = api('call_state.php', ['call_id' => $callId, 'state' => 'declined'], $A['token']);
$gate('K9', 'active → declined অবৈধ → 400', $ill['code'] === 400 && ($ill['json']['error'] ?? '') === 'BAD_TRANSITION',
    'HTTP ' . $ill['code'] . ' error=' . ($ill['json']['error'] ?? '-'));

// ---- K10: B এই মুহূর্তে BUSY → A যে আরেকজনে ডাকলে 409 CALLEE_BUSY ----
$C2 = makeUser($m, 'call_d_test@invalid.local', 'TEST-কল-ডি');
$conv2 = api('conversations_open.php', ['peer_user_id' => $B['id']], $C2['token']);
$c2id = (string)($conv2['json']['conversation']['id'] ?? '');
$busy = api('call_create.php', ['conversation_id' => $c2id, 'callee_user_id' => $B['id']], $C2['token']);
$gate('K10', 'ব্যস্ত ক্যালি → 409 CALLEE_BUSY', $busy['code'] === 409 && ($busy['json']['error'] ?? '') === 'CALLEE_BUSY',
    'HTTP ' . $busy['code'] . ' error=' . ($busy['json']['error'] ?? '-'));

// ---- K11: ended → duration_s সার্ভার-ঘড়িতে, end_reason বসে ----
$end = api('call_state.php', ['call_id' => $callId, 'state' => 'ended', 'end_reason' => 'hangup'], $A['token']);
$row = $m->query("SELECT state, end_reason, duration_s FROM call_sessions WHERE id='" . $m->real_escape_string($callId) . "'")->fetch_assoc();
$gate('K11', 'active → ended (hangup), duration_s সার্ভার-ঘড়িতে', $end['code'] === 200 && ($row['state'] ?? '') === 'ended'
    && ($row['end_reason'] ?? '') === 'hangup' && (int)$row['duration_s'] >= 0,
    'state=' . ($row['state'] ?? '-') . ' reason=' . ($row['end_reason'] ?? '-') . ' duration=' . ($row['duration_s'] ?? '-'));

// ---- K12: চূড়ান্ত অবস্থার পরে আর নড়ে না → 409 ENDED ----
$late = api('call_state.php', ['call_id' => $callId, 'state' => 'active'], $B['token']);
$gate('K12', 'চূড়ান্ত-পরে call_state → 409 ENDED', $late['code'] === 409 && ($late['json']['error'] ?? '') === 'ENDED',
    'HTTP ' . $late['code'] . ' error=' . ($late['json']['error'] ?? '-'));

// ---- K13: পুরোনো ringing স্বয়ংক্রিয় missed (ring_timeout) ----
$r = api('call_create.php', ['conversation_id' => $conv, 'callee_user_id' => $B['id']], $A['token']);
$second = (string)($r['json']['call_id'] ?? '');
$m->query("UPDATE call_sessions SET started_at = DATE_SUB(NOW(), INTERVAL 60 SECOND)
           WHERE id = '" . $m->real_escape_string($second) . "'");
api('call_state.php', ['call_id' => $second, 'state' => 'ended'], $A['token']); // expire চালাতে
$row = $m->query("SELECT state, end_reason FROM call_sessions WHERE id='"
    . $m->real_escape_string($second) . "'")->fetch_assoc();
$gate('K13', 'পুরোনো ringing স্বয়ংক্রিয় missed (ring_timeout)',
    ($row['state'] ?? '') === 'missed' && ($row['end_reason'] ?? '') === 'ring_timeout',
    'state=' . ($row['state'] ?? '-') . ' reason=' . ($row['end_reason'] ?? '-'));

// ---- K14: খোলা active ১ ঘণ্টা পেরোলে failed (max_duration) ----
$r = api('call_create.php', ['conversation_id' => $conv, 'callee_user_id' => $B['id']], $A['token']);
$third = (string)($r['json']['call_id'] ?? '');
api('call_state.php', ['call_id' => $third, 'state' => 'active'], $B['token']);
$m->query("UPDATE call_sessions SET connected_at = DATE_SUB(NOW(), INTERVAL 3700 SECOND)
           WHERE id = '" . $m->real_escape_string($third) . "'");
api('call_state.php', ['call_id' => $third, 'state' => 'ended'], $A['token']);
$row = $m->query("SELECT state, end_reason, duration_s FROM call_sessions WHERE id='"
    . $m->real_escape_string($third) . "'")->fetch_assoc();
$gate('K14', 'দীর্ঘ active স্বয়ংক্রিয় failed (max_duration)',
    ($row['state'] ?? '') === 'failed' && ($row['end_reason'] ?? '') === 'max_duration',
    'state=' . ($row['state'] ?? '-') . ' reason=' . ($row['end_reason'] ?? '-') . ' duration=' . ($row['duration_s'] ?? '-'));

// ---- K15: প্রতিটি ট্রানজিশনের অডিট-ছাপ ----
$ev = (int)$m->query("SELECT COUNT(*) c FROM call_events WHERE call_id='"
    . $m->real_escape_string($callId) . "'")->fetch_assoc()['c'];
$gate('K15', 'call_events-এ প্রতি ট্রানজিশনের ছাপ (>=৩)', $ev >= 3, "rows=$ev");

// ---- K17: কল কোয়ালিটি মেট্রিক্স (avg_rtt_ms, max_jitter_ms, packet_loss) সেভ হয় ----
$qCall = api('call_create.php', ['conversation_id' => $conv, 'callee_user_id' => $B['id']], $A['token']);
$qid = (string)($qCall['json']['call_id'] ?? '');
api('call_state.php', ['call_id' => $qid, 'state' => 'active'], $B['token']);
$endQ = api('call_state.php', [
    'call_id' => $qid,
    'state' => 'ended',
    'end_reason' => 'hangup',
    'avg_rtt_ms' => 45,
    'max_jitter_ms' => 12,
    'packet_loss' => 3
], $A['token']);
$qRow = $m->query("SELECT avg_rtt_ms, max_jitter_ms, packet_loss FROM call_sessions WHERE id='" . $m->real_escape_string($qid) . "'")->fetch_assoc();
$gate('K17', 'কল কোয়ালিটি মেট্রিক্স কল_সেশনস-এ সেভ হয়',
    (int)($qRow['avg_rtt_ms'] ?? 0) === 45 && (int)($qRow['max_jitter_ms'] ?? 0) === 12 && (int)($qRow['packet_loss'] ?? 0) === 3,
    'rtt=' . ($qRow['avg_rtt_ms'] ?? '-') . ' jitter=' . ($qRow['max_jitter_ms'] ?? '-') . ' loss=' . ($qRow['packet_loss'] ?? '-'));

// ---- K20: ফোনের অ্যালগরিদম হুবহু নকল করে কল → ভুল-প্রতিপক্ষ 403 হলেই ফেল ----
// `call_screen.dart`: `peers.firstWhere((p) => !p.isMe)` — অর্থাৎ is_me ভুল-থাকলে
// selfcallee। আশা: বেছে-নেওয়া ব্যক্তি A নন, এবং call_create 200 দেয়।
$re = api('conversations_open.php', ['conversation_id' => $conv], $A['token']);
$peers = $re['json']['conversation']['peers'] ?? [];
$picked = '';
foreach ($peers as $p) {
    if (($p['is_me'] ?? null) !== true) { $picked = (string)($p['id'] ?? ''); break; }
}
$pickedOk = ($picked !== '' && $picked !== $A['id']);
$mk = api('call_create.php', ['conversation_id' => $conv, 'callee_user_id' => $picked], $A['token']);
$mkId = (string)($mk['json']['call_id'] ?? '');
if ($mkId !== '') {   // গেট নিজের সেশন শেষ করে রাখে (K16-এর আসল-ডেটা-অক্ষত দাবির জন্য)
    api('call_state.php', ['call_id' => $mkId, 'state' => 'active'], $B['token']);
    api('call_state.php', ['call_id' => $mkId, 'state' => 'ended', 'end_reason' => 'hangup'], $A['token']);
}
$gate('K20', 'ফোনের মতো peer বেছে কল → selfcallee নয়, HTTP 200', $pickedOk && $mk['code'] === 200,
    'picked=' . substr($picked, 0, 8) . ' (আমি=' . substr($A['id'], 0, 8) . ')'
    . ' HTTP ' . $mk['code'] . ' error=' . ($mk['json']['error'] ?? '-'));

// ---- K21/K22: সিগন্যাল-পোলিং এন্ডপয়েন্ট (#৮৩) ------------------------
// ws বিচ্ছিন্ন থাকলে ফোন `call_signals_pull.php`-এর `hangup`/`cancel` টানে।
// এখানে মাপা হয় **পড়ার অর্ধ** (নিজের-সারি-সীমা, কার্সর, read-only); লেখার অর্ধ
// B17/B18 (অ্যাডমিন ফোর্স-এন্ড → আউটবক্স → টেইল) আগেই প্রমাণিত।
$pullUrl = $BASE . '/call_signals_pull.php';
$getSig = function (string $qs, string $token = '') use ($pullUrl): array {
    $ch = curl_init($pullUrl . $qs);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 20,
        CURLOPT_HTTPHEADER => $token === '' ? [] : ['Authorization: Bearer ' . $token],
    ]);
    $b = curl_exec($ch); $c = curl_getinfo($ch, CURLINFO_HTTP_CODE); curl_close($ch);
    return ['code' => $c, 'json' => json_decode((string)$b, true)];
};
// সাময়িক আউটবক্স-সারি: B-র উদ্দেশ্যে একটি `hangup`
$sigRes = $m->query("SELECT id FROM call_sessions WHERE id='" . $m->real_escape_string($mkId) . "'");
$sigRow = $sigRes ? $sigRes->fetch_assoc() : null;
$sigId  = (string)($sigRow['id'] ?? '');
if ($sigId !== '') {
    $ins = $m->prepare("INSERT INTO call_signals (call_id, conversation_id, to_user_id, event, actor_user_id, created_at)
                        VALUES (?, ?, ?, 'hangup', ?, NOW())");
    $ins->bind_param('ssss', $sigId, $conv, $B['id'], $A['id']);
    $ins->execute();
    $ins->close();
}
$noAuth = $getSig('?after_id=0');
$asB    = $getSig('?after_id=0', $B['token']);
$asA    = $getSig('?after_id=0', $A['token']);
$sigsB  = $asB['json']['signals'] ?? [];
$evB    = (string)($sigsB[0]['event'] ?? '');
$shapeOk = $evB === 'hangup'
    && (($sigsB[0]['type'] ?? '') === 'signal')
    && (($sigsB[0]['call_id'] ?? '') === $sigId)
    && (($sigsB[0]['from'] ?? '') === $A['id'])
    && (($sigsB[0]['to'] ?? '') === $B['id']);
$gate('K21', 'call_signals_pull: টোকেন-ছাড়া ৪০১, নিজের সারি ws-ফ্রেম আকৃতিতে, '
        . 'অন্যের টোকেনে ০ সারি',
    $noAuth['code'] === 401 && $asB['code'] === 200 && $shapeOk
        && count($asA['json']['signals'] ?? []) === 0,
    'noauth=' . $noAuth['code'] . ' asB=' . $asB['code'] . ' event=' . ($evB ?: '-')
        . ' asA_rows=' . count($asA['json']['signals'] ?? []));

$maxSig = (int)($asB['json']['max_id'] ?? 0);
$again  = $getSig('?after_id=' . $maxSig, $B['token']);
$stillThere = (int)$m->query("SELECT COUNT(*) c FROM call_signals WHERE id=" . $maxSig)->fetch_assoc()['c'];
$gate('K22', 'কার্সর `max_id`-এর পরে ০ সারি, আর পড়া সত্ত্বেও আউটবক্স-সারি অক্ষত '
        . '(Node-র `since_sig` ভোটা অক্ষুণ্ণ)',
    $again['code'] === 200 && count($again['json']['signals'] ?? []) === 0
        && (int)($again['json']['max_id'] ?? 0) === $maxSig && $stillThere === 1,
    'after=' . $maxSig . ' rows=' . count($again['json']['signals'] ?? [])
        . ' max_id=' . (int)($again['json']['max_id'] ?? -1) . ' row_kept=' . $stillThere);


// ---- K23/K24: সিগন্যালের HTTP পথ (#৮৭) — ws-বিহীন ফোন থেকেও ডাক/SDP পৌঁছায় ----
// `call_signal_send.php` আউটবক্সে সারি লেখে → সেটি ফোনের পুল (`call_signals_pull.php`)
// ও Node-র টেইল (`realtime_tail.php`) দুই-ই পড়ে। K21/K22 পড়ার অর্ধ মেপেছিল; এখানে
// **লেখার অর্ধ + ফ্রেম-মার্জ + প্রত্যাখ্যান** মাপা হয়।
$postSig = function (array $body, string $token) use ($BASE): array {
    $ch = curl_init($BASE . '/call_signal_send.php');
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true, CURLOPT_POST => true, CURLOPT_TIMEOUT => 20,
        CURLOPT_HTTPHEADER => ['Content-Type: application/json',
                               'Authorization: Bearer ' . $token],
        CURLOPT_POSTFIELDS => json_encode($body, JSON_UNESCAPED_UNICODE),
    ]);
    $rb = curl_exec($ch); $rc = curl_getinfo($ch, CURLINFO_HTTP_CODE); curl_close($ch);
    return ['code' => $rc, 'json' => json_decode((string)$rb, true)];
};

// টেইল `LIMIT`-এর ভেতর পুরোনো সারি এই রানের সারি ঢেকে ফেলে (মাপা: `since_sig=0`
// দিলে নতুন সারি দেখাত না) — তাই কার্সর এই রানের-আগের সর্বোচ্চ id থেকে নেওয়া।
$curSig = (int)$m->query('SELECT COALESCE(MAX(id),0) x FROM call_signals')->fetch_assoc()['x'];
$curMsg = (int)$m->query('SELECT COALESCE(MAX(id),0) x FROM messages')->fetch_assoc()['x'];
$curEvt = (int)$m->query('SELECT COALESCE(MAX(id),0) x FROM message_events')->fetch_assoc()['x'];

$hCall = api('call_create.php', ['conversation_id' => $conv, 'callee_user_id' => $B['id']], $A['token']);
$hId   = (string)($hCall['json']['call_id'] ?? '');
$ringP  = $postSig(['call_id' => $hId, 'event' => 'ring', 'to' => $B['id'],
                    'extra' => ['mode' => 'video']], $A['token']);
$offerP = $postSig(['call_id' => $hId, 'event' => 'offer', 'to' => $B['id'],
                    'extra' => ['payload' => ['sdp' => 'v=0-manual-gate-sdp', 'type' => 'offer']]], $A['token']);
$pullB = $getSig('?after_id=0', $B['token']);
$gotB  = [];
foreach ($pullB['json']['signals'] ?? [] as $f) {
    if (($f['call_id'] ?? '') === $hId) { $gotB[(string)($f['event'] ?? '?')] = $f; }
}
$ringF  = $gotB['ring'] ?? [];
$offerF = $gotB['offer'] ?? [];
$mergeOk = ($ringF['mode'] ?? '') === 'video'
    && (($offerF['payload']['sdp'] ?? '') === 'v=0-manual-gate-sdp')
    && (($offerF['payload']['type'] ?? '') === 'offer')
    && ($ringF['from'] ?? '') === $A['id'] && ($ringF['to'] ?? '') === $B['id'];
// একই গেটেই তিনটি প্রত্যাখ্যান (নেগেটিভ কন্ট্রোল — গেট ফাঁকা-পাস নয়)
$badEv  = $postSig(['call_id' => $hId, 'event' => 'teleport', 'to' => $B['id']], $A['token']);
$outsider = $postSig(['call_id' => $hId, 'event' => 'ring', 'to' => $B['id']], $C['token']);
$selfSig = $postSig(['call_id' => $hId, 'event' => 'ring', 'to' => $A['id']], $A['token']);
$gate('K23', 'call_signal_send: সারি আউটবক্সে + পুল-ফ্রেমে extra মার্জ; অজানা '
        . 'ইভেন্ট/নন-সদস্য/নিজেকে = প্রত্যাখ্যাত',
    $hCall['code'] === 200 && $ringP['code'] === 200 && $offerP['code'] === 200
        && $mergeOk && $badEv['code'] === 400 && $outsider['code'] === 403
        && $selfSig['code'] === 400,
    'ring=' . $ringP['code'] . ' offer=' . $offerP['code']
        . ' mode=' . ($ringF['mode'] ?? '-')
        . ' sdp=' . (($offerF['payload']['sdp'] ?? '') === 'v=0-manual-gate-sdp' ? 'মিলেছে' : 'নেই')
        . ' bad_event=' . $badEv['code'] . ' outsider=' . $outsider['code']
        . ' self=' . $selfSig['code']);

// শেষ-হওয়া সেশনে মিডিয়া-সিগন্যাল 409, আর Node-র টেইল সেই ফ্রেমটি `frame`-এ
// মার্জ-অবস্থায়ই দেখায় (ws-যাত্রী ঠিক পুল-যাত্রীর ফ্রেমই পাবে)।
// `ringing`-সরাসরি `ended` হয় না (K4-এর রূপান্তর-নিয়ম), তাই আগে B সক্রিয় করে
// তারপর A শেষ করে — না-হলে সেশন `ringing`-ই থাকত আর 409 আসত না (মাপা ফেল)।
api('call_state.php', ['call_id' => $hId, 'state' => 'active'], $B['token']);
api('call_state.php', ['call_id' => $hId, 'state' => 'ended', 'end_reason' => 'hangup'], $A['token']);
$lateP = $postSig(['call_id' => $hId, 'event' => 'offer', 'to' => $B['id'],
                   'extra' => ['payload' => ['sdp' => 'x', 'type' => 'offer']]], $A['token']);
$tailKey = trim((string)@file_get_contents(__DIR__ . '/../uploads/realtime.key'));
$getTail = function (string $qs) use ($BASE, $tailKey): array {
    $ch = curl_init($BASE . '/realtime_tail.php' . $qs . '&key=' . rawurlencode($tailKey));
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 20]);
    $rb = curl_exec($ch); $rc = curl_getinfo($ch, CURLINFO_HTTP_CODE); curl_close($ch);
    return ['code' => $rc, 'json' => json_decode((string)$rb, true)];
};
$tail = $getTail('?since_seq=' . $curMsg . '&since_evt=' . $curEvt . '&since_sig=' . $curSig);
$tailRing = null;
$tailRows = 0;
foreach (($tail['json']['signals'] ?? []) as $sRow) {
    if ((string)($sRow['call'] ?? '') !== $hId) { continue; }
    $tailRows++;
    if ((string)($sRow['event'] ?? '') === 'ring') { $tailRing = $sRow['frame'] ?? []; }
}
$gate('K24', 'শেষ-হওয়া কলে offer → 409 SIGNAL_CLOSED; টেইল-ফ্রেমেও `mode` মার্জ '
        . '(ws-যাত্রী ও পুল-যাত্রী একই আকৃতি পায়)',
    $lateP['code'] === 409 && ($lateP['json']['error'] ?? '') === 'SIGNAL_CLOSED'
        && ($tailRing['mode'] ?? '') === 'video' && $tailRows >= 2
        && ($tailRing['to'] ?? '') === $B['id'],
    'late=' . $lateP['code'] . '/' . ($lateP['json']['error'] ?? '-')
        . ' tail_rows=' . $tailRows . ' tail_mode=' . ($tailRing['mode'] ?? '-')
        . ' tail_to=' . substr((string)($tailRing['to'] ?? '-'), 0, 8));

// ---- K25/K26: গুণমানের মাপ সার্ভারে বসে (টাস্ক #৯০) ----------------
// মাপা পুরোনো আচরণ দুটি: (১) অ্যাপের `sampleQuality()` কখনো POST করত না
// (লেখার একমাত্র পথ ছিল `hangup()`-এর ট্যাপ), (২) অবস্থা একই থাকলে
// `call_state.php` স্ট্যাটস উপেক্ষা করে `deduped` ফেরত দিত। ফল: প্যানেলের
// বিলম্ব/জিটার/হারানো মিটার সর্বদা ফাঁকা — মাপা `call_sessions.avg_rtt_ms`
// ৯৮/৯৮ NULL।
$kq = api('call_create.php', ['conversation_id' => $conv, 'callee_user_id' => $B['id']], $A['token']);
$kqId = (string)($kq['json']['call_id'] ?? '');
api('call_state.php', ['call_id' => $kqId, 'state' => 'active'], $B['token']);

$statRow = function (string $id) use ($m): array {
    return $m->query("SELECT state, end_reason, duration_s, avg_rtt_ms, max_jitter_ms, packet_loss"
        . " FROM call_sessions WHERE id='" . $m->real_escape_string($id) . "'")
        ->fetch_assoc() ?: [];
};
$evCount = function (string $id) use ($m): int {
    return (int)$m->query("SELECT COUNT(*) c FROM call_events WHERE call_id='"
        . $m->real_escape_string($id) . "'")->fetch_assoc()['c'];
};

// অ্যাপের প্রতি-৫-সেকেন্ডের পোস্ট: `state` অপরিবর্তিত, শুধু মাপ
$evBefore = $evCount($kqId);
$s1 = api('call_state.php', ['call_id' => $kqId, 'state' => 'active',
                             'avg_rtt_ms' => 180, 'max_jitter_ms' => 24,
                             'packet_loss' => 7], $A['token']);
$r1 = $statRow($kqId);
$evAfter = $evCount($kqId);
$gate('K25', 'মাপ-পোস্ট (`state` একই) রেকর্ডে বসে, তবু deduped + অডিট-সারি বাড়ে না',
    $kqId !== '' && $s1['code'] === 200
        && ($s1['json']['deduped'] ?? false) === true
        && ($s1['json']['stats_updated'] ?? false) === true
        && (string)($r1['state'] ?? '') === 'active'
        && (int)($r1['avg_rtt_ms'] ?? -1) === 180
        && (int)($r1['max_jitter_ms'] ?? -1) === 24
        && (int)($r1['packet_loss'] ?? -1) === 7
        && $evAfter === $evBefore,
    'HTTP=' . $s1['code'] . ' deduped=' . var_export($s1['json']['deduped'] ?? null, true)
        . ' stats=' . var_export($s1['json']['stats_updated'] ?? null, true)
        . ' rtt/jit/loss=' . ($r1['avg_rtt_ms'] ?? '-') . '/' . ($r1['max_jitter_ms'] ?? '-')
        . '/' . ($r1['packet_loss'] ?? '-') . ' events=' . $evBefore . '→' . $evAfter);

// আংশিক মাপ (জিটার-মাত্র): বাকি দুটি আগের মানই থাকবে — COALESCE, মোছা নয়
api('call_state.php', ['call_id' => $kqId, 'state' => 'active', 'max_jitter_ms' => 31], $A['token']);
$r2 = $statRow($kqId);
// শেষ-পথ (`ended`) মাপসহ; তারপর চূড়ান্ত-রেকর্ডে মাপ বসে কি না (দুই পথই)
$s3 = api('call_state.php', ['call_id' => $kqId, 'state' => 'ended',
                             'end_reason' => 'remote_hangup', 'avg_rtt_ms' => 500], $B['token']);
$s4 = api('call_state.php', ['call_id' => $kqId, 'state' => 'ended', 'avg_rtt_ms' => 9999], $A['token']);
$s5 = api('call_state.php', ['call_id' => $kqId, 'state' => 'missed', 'packet_loss' => 9999], $A['token']);
$r3 = $statRow($kqId);
$gate('K26', 'আংশিক মাপ আগের মান রাখে; শেষ-পথের মাপ বসে; চূড়ান্ত-রেকর্ড নড়ে না '
        . '(একই অবস্থা → 200 ও stats_updated:false, অন্য অবস্থা → 409)',
    (int)($r2['avg_rtt_ms'] ?? -1) === 180 && (int)($r2['max_jitter_ms'] ?? -1) === 31
        && (int)($r2['packet_loss'] ?? -1) === 7
        && $s3['code'] === 200 && (int)($r3['avg_rtt_ms'] ?? -1) === 500
        && (string)($r3['end_reason'] ?? '') === 'remote_hangup'
        && $s4['code'] === 200 && ($s4['json']['stats_updated'] ?? true) === false
        && $s5['code'] === 409
        && (int)($r3['avg_rtt_ms'] ?? -1) === 500 && (int)($r3['packet_loss'] ?? -1) === 7,
    'partial=' . ($r2['avg_rtt_ms'] ?? '-') . '/' . ($r2['max_jitter_ms'] ?? '-')
        . '/' . ($r2['packet_loss'] ?? '-')
        . ' ended=' . $s3['code'] . '→rtt' . ($r3['avg_rtt_ms'] ?? '-')
        . ' same_state_after_final=' . $s4['code'] . '/'
        . var_export($s4['json']['stats_updated'] ?? null, true)
        . ' other_state=' . $s5['code'] . '/' . ($s5['json']['error'] ?? '-'));

// ---- K27/K28: শেষ-লেখার নিয়ম (#৯৩ নয়েজ-ফিক্স + #৯৪ কারণ) ----------------
// K27 অ্যাপের `CallMachine.endStateForReport()` লজিক হুবহু নকল করে চারটি পথ
// চালায়। পুরোনো আচরণ সব জায়গায় `ended` পাঠাত, অথচ `CALL_TRANSITIONS`-এ
// `ringing → ended` নেই → লগে `400 BAD_TRANSITION` (মাপা ০৭/Nov: ফোনের IP
// থেকে `call_state.php`-এ ২৫ বার; ০৪/Nov ৫, ০৫/Nov ১৭)।
$endStateFor = fn(bool $connected, bool $byCaller): string
    => $connected ? 'ended' : ($byCaller ? 'canceled' : 'missed');
$newCall = function () use ($conv, $A, $B): string {
    $r = api('call_create.php',
        ['conversation_id' => $conv, 'callee_user_id' => $B['id']], $A['token']);
    return (string)($r['json']['call_id'] ?? '');
};
$readRow = function (string $id) use ($m): array {
    return $m->query("SELECT state, end_reason, ended_at, duration_s, avg_rtt_ms"
        . " FROM call_sessions WHERE id='" . $m->real_escape_string($id) . "'")
        ->fetch_assoc() ?: [];
};

$k27a = $newCall();   // (ক) ক্যালি, ধরেনি → `missed`
$r27a = api('call_state.php', ['call_id' => $k27a, 'state' => $endStateFor(false, false),
                               'end_reason' => 'remote_hangup'], $B['token']);
$k27b = $newCall();   // (খ) ডাকিনী নিজের ডাক বাতিল → `canceled`
$r27b = api('call_state.php', ['call_id' => $k27b, 'state' => $endStateFor(false, true)], $A['token']);
$k27c = $newCall();   // (গ) ধরার পর → `ended` (মাপসহ, #৯০-এর সঙ্গে সহ-অ্যালাইন)
api('call_state.php', ['call_id' => $k27c, 'state' => 'active'], $B['token']);
$r27c = api('call_state.php', ['call_id' => $k27c, 'state' => $endStateFor(true, true),
                               'end_reason' => 'hangup', 'avg_rtt_ms' => 60], $A['token']);
$k27d = $newCall();   // (ঘ) পুরোনো আচরণটিই ভুল ছিল — `ringing`-এ `ended` অস্বীকৃত
$r27d = api('call_state.php', ['call_id' => $k27d, 'state' => 'ended',
                               'end_reason' => 'remote_hangup'], $B['token']);
api('call_state.php', ['call_id' => $k27d, 'state' => 'canceled'], $A['token']);
$gate('K27', 'ফোনের state-বাছা (missed/canceled/ended) তিনটিই 200; `ringing`-এ '
        . '`ended` সত্যিই 400 BAD_TRANSITION (নয়েজের কারণ প্রমাণিত)',
    $k27a !== '' && $r27a['code'] === 200 && ($r27a['json']['state'] ?? '') === 'missed'
        && $r27b['code'] === 200 && ($r27b['json']['state'] ?? '') === 'canceled'
        && $r27c['code'] === 200 && ($r27c['json']['state'] ?? '') === 'ended'
        && (int)($readRow($k27c)['avg_rtt_ms'] ?? -1) === 60
        && $r27d['code'] === 400 && ($r27d['json']['error'] ?? '') === 'BAD_TRANSITION',
    'missed=' . $r27a['code'] . ' canceled=' . $r27b['code']
        . ' ended=' . $r27c['code'] . '/' . ($r27c['json']['state'] ?? '-')
        . ' ringing+ended=' . $r27d['code'] . '/' . ($r27d['json']['error'] ?? '-'));

// K28: `failed`-এ **কারণ** টিকে থাকে (#৯৪)। আগে সব `failed` কারণহীন যেত,
// তাই ০৭/Nov-এর ৩টি ভিডিও কল «কেন ভাঙল» (মাইক/ক্যামেরা বনাম SDP বনাম ICE)
// কোনো লগেই বোঝা যাছিল না — অ্যাপ এখন `ice_failed` / `media_init_failed` /
// `sdp_failed:<type>` পাঠায়, সার্ভার ৪০ অক্ষরে কাটে।
$k28 = $newCall();
$r28 = api('call_state.php', ['call_id' => $k28, 'state' => 'failed',
                              'end_reason' => 'ice_failed'], $B['token']);
$row28 = $readRow($k28);
api('call_state.php', ['call_id' => $k28, 'state' => 'failed',
                       'end_reason' => 'media_init_failed'], $B['token']);
$row28b = $readRow($k28);
$k28c = $newCall();
api('call_state.php', ['call_id' => $k28c, 'state' => 'failed',
                       'end_reason' => str_repeat('x', 60)], $B['token']);
$row28c = $readRow($k28c);
api('call_state.php', ['call_id' => $k28c, 'state' => 'canceled'], $A['token']);
$gate('K28', '`failed`-এ কারণ (`end_reason`) বসে; চূড়ান্ত-পরে আগের কারণই '
        . 'থাকে; ৬০-অক্ষরের কারণ ৪০-এ কাটে',
    $r28['code'] === 200 && ($row28['state'] ?? '') === 'failed'
        && ($row28['end_reason'] ?? '') === 'ice_failed'
        && ($row28b['end_reason'] ?? '') === 'ice_failed'
        && $row28b['ended_at'] !== null
        && strlen((string)($row28c['end_reason'] ?? '')) === 40,
    'reason=' . ($row28['end_reason'] ?? '-') . ' re-post=' . ($row28b['end_reason'] ?? '-')
        . ' long_len=' . strlen((string)($row28c['end_reason'] ?? '')));

$m->query("DELETE FROM call_signals WHERE call_id=\x27" . $m->real_escape_string($hId) . "\x27");
// এই পিসিতে আসল ফিল্ড-ডেটা আছে, তাই "সব ০" দাবি নয় — **এই রানের** সারি গেল কি না তাই দেখা
$testIdRows = $m->query("SELECT id FROM call_sessions WHERE caller_user_id IN
    (SELECT id FROM users WHERE email LIKE 'call\\_%test@invalid.local')
    OR callee_user_id IN (SELECT id FROM users WHERE email LIKE 'call\\_%test@invalid.local')")->fetch_all(MYSQLI_ASSOC);
$testIds = array_column($testIdRows, 'id');
$m->query("DELETE FROM users WHERE email LIKE 'call\\_%test@invalid.local'");
$m->query("DELETE FROM login_attempts WHERE email LIKE 'call\\_%test@invalid.local'");
$m->query('DELETE c FROM conversations c LEFT JOIN conversation_members x
             ON x.conversation_id = c.id WHERE x.conversation_id IS NULL');
$gone = 0;
foreach ($testIds as $tid) {
    $n = (int)$m->query("SELECT
        (SELECT COUNT(*) FROM call_sessions WHERE id='" . $m->real_escape_string($tid) . "') +
        (SELECT COUNT(*) FROM call_events WHERE call_id='" . $m->real_escape_string($tid) . "') AS n")
        ->fetch_assoc()['n'];
    if ($n === 0) { $gone++; }
}
$left = count($testIds) - $gone;
$orphans = (int)$m->query('SELECT COUNT(*) c FROM conversations c WHERE NOT EXISTS
    (SELECT 1 FROM conversation_members x WHERE x.conversation_id = c.id)')->fetch_assoc()['c'];
$afterReal = (int)$m->query('SELECT COUNT(*) c FROM call_sessions')->fetch_assoc()['c'];
$convLeft  = (int)$m->query('SELECT COUNT(*) c FROM conversations')->fetch_assoc()['c'];
$usersLeft = (int)$m->query("SELECT COUNT(*) c FROM users
    WHERE email LIKE 'call\\_%test@invalid.local'")->fetch_assoc()['c'];
// K16-এর দাবি **এই রানের সারি** নিয়ে — মোট `call_sessions` গণনার সমতা নয়।
// ২০২৬-১১-০৮-এ মাপা: পাশাপাশি চলা `realtime-check`-এর R29b/R30 এই গেট চলার
// ভেতরেই ২টি কল-সারি বানায় (chat_a_test/chat_c_test) → `after === before`
// মিথ্যা-লাল দিত (১৪৭→১৪৯)। আসল দাবি: এই রানের ৩ ইউজার + তাদের সব
// সেশন/ঘটনা নেই, এতিম কথোপকথন নেই — অন্য প্রসেসের সারি এতে গোনা যায় না।
$gate('K16', 'F12/F11: টেস্ট-সারি CASCADE-তে গেছে, এতিম ০, টেস্ট-ইউজার ০',
    $left === 0 && $orphans === 0 && $usersLeft === 0,
    'test_rows_left=' . $left . '/' . count($testIds) . ' orphans=' . $orphans
    . ' users_left=' . $usersLeft
    . ' call_sessions=' . $beforeReal . '→' . $afterReal . ' (পার্থক্য = অন্য গেট/ফোন)'
    . ' conversations=' . $convLeft);

echo ($fails === 0 ? "ALL_GATES_PASS\n" : "GATE_FAILURES=$fails\n");
exit($fails === 0 ? 0 : 1);
