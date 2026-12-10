<?php
/**
 * tool/group-call-check.php — P৯ গ্রুপ কল (mesh ≤৪) গেট: সার্ভার-পক্ষের প্রমাণ
 *
 *   php tool/group-call-check.php
 *
 * নকশা: PLAN-GROUP-CALL-MESH.md। ফোনে ৩+ জনের **আসল অডিও** এখানে মাপা যায় না
 * (ল্যাবে ২ ফোন); এটি সেই অংশটা মাপে যেখানে সার্ভারই সত্য — আমন্ত্রণ, সীমা,
 * প্রতি-অংশগ্রহণকারীর রাজ্য, সামগ্রিক অবস্থা-নির্ণয়, ব্যস্ততা, টাইমআউট, অডিট।
 *
 *  G1   ৫ সাময়িক ইউজার (A–E) + টোকেন + গ্রুপ conv (A–D সদস্য, E বাইরে)
 *  G2   call_create (A → B,C,D) → group:true, ৪টি অংশগ্রহণকারী, সেশন ringing
 *  G3   creator-এর সারি active, আমন্ত্রিতদেরা ringing (সামগ্রিক অবস্থা নির্ণয়ের ভিত্তি)
 *  G2b  ring টেকসই: আমন্ত্রিতদের প্রত্যেকের `call_signals` সারি + group/mode payload
 *  G2c  পুনঃসংযোগে `ws_auth.php`-এর `pending_rings`-এ হারানো রিং ফেরে
 *  G4   B accept → সেশন active + connected_at (প্রথম উত্তর)
 *  G5   C decline → সেশন active-ই থাকে (কেউ একজন তো আছেন)
 *  G6   B left → সেশন active (D এখনো রিং-এ) — "একজন ছাড়লেই কল শেষ" নয়
 *  G7   D decline → সবাই শেষ → সেশন ended (`all_left`), সবার সারি বন্ধ
 *  G8   তালিকা না-দিলে বাকি সব সদস্যকে ডাকে → ৪+১ = ৫ → **409 CALL_FULL**
 *  G9   ঠিক ৩ জন (সীমার নিচে ছাড়াই) → 200, participants=4
 *  G10  কলে থাকা অবস্থায় অন্য ইউজার সেই মানুষটিকে ডাকলে **CALLEE_BUSY**
 *       (ব্যস্ততা-জিজ্ঞাসা participant-টেবিল দেখে — এটিই P৯-এর মূল নতুন অক্ষর)
 *  G11  conv-এর বাইরের ইউজার (E) আমন্ত্রণ → 403 NOT_IN_CONV
 *  G12  E (সদস্য নয়) conv-তে কল খুলতে গেলে 403
 *  G13  অংশগ্রহণকারী নন এমন ইউজার call_peer → 403 NOT_PARTICIPANT
 *  G14  ১-to-১ কলে call_peer → 400 NOT_GROUP (পুরোনো পথ অক্ষুণ্ণ)
 *  G15  রিং-টাইমআউট: কেউ না-ধরলে সেশন `missed` + সবার সারি `missed`
 *  G16  চূড়ান্ত অবস্থার পরে লেখা → 409 ENDED (অডিট অখণ্ড)
 *  G17  সাময়িক সব মোছা (CASCADE) — আসল ইউজার/কথোপকথন/কল অক্ষত
 */
declare(strict_types=1);
require __DIR__ . '/../server/api/_call_lib.php';

$BASE = getenv('BASE') ?: 'http://127.0.0.1/Jamiatussunnah_apps/api';
$fails = 0;
$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    printf("%-4s %s %-56s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) { $fails++; }
};

function api(string $file, ?array $json, string $token = ''): array
{
    $ch = curl_init($GLOBALS['BASE'] . '/' . $file);
    $hdr = ['Content-Type: application/json'];
    if ($token !== '') { $hdr[] = 'Authorization: Bearer ' . $token; }
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 25,
        CURLOPT_HTTPHEADER => $hdr,
    ]);
    if ($json !== null) {
        curl_setopt($ch, CURLOPT_POST, true);
        curl_setopt($ch, CURLOPT_POSTFIELDS, json_encode($json, JSON_UNESCAPED_UNICODE));
    }
    $b = curl_exec($ch);
    $c = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    return ['code' => $c, 'json' => json_decode((string)$b, true)];
}

/** DB থেকে সেশন + অংশগ্রহণকারীর অবস্থা পড়া */
function snap(string $callId): array
{
    $cid = db()->real_escape_string($callId);
    $s = db()->query("SELECT state, connected_at, ended_at, duration_s, end_reason, callee_user_id
                        FROM call_sessions WHERE id='$cid'")->fetch_assoc() ?: [];
    $p = db()->query("SELECT user_id, role, state FROM call_participants WHERE call_id='$cid'")
            ->fetch_all(MYSQLI_ASSOC);
    $by = [];
    foreach ($p as $r) { $by[(string)$r['role'] . ':' . substr((string)$r['user_id'], 0, 6)] = $r['state']; }
    $counts = ['ringing' => 0, 'active' => 0, 'declined' => 0, 'missed' => 0, 'left' => 0];
    foreach ($p as $r) { $counts[(string)$r['state']] = ($counts[(string)$r['state']] ?? 0) + 1; }
    return ['session' => $s, 'peers' => $p, 'counts' => $counts, 'map' => $by];
}

// ------------------------------------------------------------- সাময়িক ডেটা
$like = "email LIKE 'mesh\\_%test@invalid.local'";
db()->query("DELETE FROM users WHERE $like");        // FK CASCADE: sessions/participants/conv
$snapUsers   = (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'];
$snapConvs   = (int)db()->query('SELECT COUNT(*) c FROM conversations')->fetch_assoc()['c'];
$snapCalls   = (int)db()->query('SELECT COUNT(*) c FROM call_sessions')->fetch_assoc()['c'];
$snapMsgs    = (int)db()->query('SELECT COUNT(*) c FROM messages')->fetch_assoc()['c'];

$people = [
    ['mesh_a_test@invalid.local', 'মেশ-আ'],
    ['mesh_b_test@invalid.local', 'মেশ-বি'],
    ['mesh_c_test@invalid.local', 'মেশ-সি'],
    ['mesh_d_test@invalid.local', 'মেশ-ডি'],
    ['mesh_e_test@invalid.local', 'মেশ-ই (বাইরে)'],
];
$U = []; $T = [];
$ins  = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash)
                       VALUES (?, ?, ?, ?, ?)');
$tk   = db()->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                        VALUES (?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))');
foreach ($people as $i => $p) {
    $id = uuid4();
    $h  = password_hash(bin2hex(random_bytes(8)), PASSWORD_DEFAULT);
    $role = 'teacher';
    $mail = $p[0]; $nm = $p[1];
    $ins->bind_param('sssss', $id, $mail, $nm, $role, $h);
    $ins->execute();
    $U[$i] = $id;
    $tok = 'MESHGATE' . substr(bin2hex(random_bytes(14)), 0, 20);
    $dev = 'mesh-gate';
    $tk->bind_param('sss', $tok, $id, $dev);
    $tk->execute();
    $T[$i] = $tok;
}
$ins->close(); $tk->close();

// গ্রুপ conv: A,B,C,D সদস্য; E নয়
$convId = uuid4();
$owner = $U[0];
db()->query("INSERT INTO conversations (id, kind, user_a, user_b, title, created_by, last_msg_seq)
             VALUES ('$convId','group',NULL,NULL,'মেশ-গেট গ্রুপ','$owner',0)");
for ($i = 0; $i <= 3; $i++) {
    $memRole = $i === 0 ? 'owner' : 'member';
    db()->query("INSERT INTO conversation_members (conversation_id, user_id, member_role, joined_at)
                 VALUES ('$convId','{$U[$i]}','$memRole',NOW())");
}
$setupOk = count($U) === 5 && $convId !== '';
$gate('G1', '৫ সাময়িক ইউজার + টোকেন + গ্রুপ conv (E বাইরে)', $setupOk,
    'users=' . count($U) . ' conv=' . substr($convId, 0, 8) . '…');

// ------------------------------------------------------ G2–G3: তৈরি + সারি
$r = api('call_create.php', ['conversation_id' => $convId,
    'callee_user_ids' => [$U[1], $U[2], $U[3]], 'mode' => 'audio'], $T[0]);
$callId = (string)($r['json']['call_id'] ?? '');
$s2 = snap($callId);
$gate('G2', 'A → B,C,D ডাক: group:true, ৪ অংশগ্রহণকারী, সেশন ringing',
    $r['code'] === 200 && ($r['json']['group'] ?? false) === true
    && count($s2['peers']) === 4 && ($s2['session']['state'] ?? '') === 'ringing'
    && ($r['json']['max_peers'] ?? 0) === CALL_MAX_PEERS,
    'http=' . $r['code'] . ' peers=' . count($s2['peers'])
    . ' state=' . ($s2['session']['state'] ?? '-') . ' max=' . ($r['json']['max_peers'] ?? '-'));
$gate('G3', 'creator সারি active, আমন্ত্রিতেরা ringing (গণনার ভিত্তি)',
    ($s2['counts']['active'] ?? 0) === 1 && ($s2['counts']['ringing'] ?? 0) === 3,
    'active=' . ($s2['counts']['active'] ?? 0) . ' ringing=' . ($s2['counts']['ringing'] ?? 0));

// G2b–G2c: টেকসই রিং (মাপা ০৭/১১ ব্যর্থতার মূল কারণ) — রিং শুধু ডাকিনীর
// ws-সকেটে নয়, সার্ভার-আউটবক্সেও, আর পুনঃসংযোগে `pending_rings`-এ ফেরে।
$esc = db()->real_escape_string($callId);
$ringRows = db()->query("SELECT to_user_id, payload FROM call_signals
                          WHERE call_id='$esc' AND event='ring'")->fetch_all(MYSQLI_ASSOC);
$ringTo = array_map(static fn($r) => (string)$r['to_user_id'], $ringRows);
$ringPayload = json_decode((string)($ringRows[0]['payload'] ?? ''), true);
$ringOk = count($ringRows) === 3
    && !array_diff([$U[1], $U[2], $U[3]], $ringTo)
    && is_array($ringPayload) && ($ringPayload['group'] ?? 0) === 1
    && ($ringPayload['mode'] ?? '') === 'audio';
$gate('G2b', 'গ্রুপ ring আউটবক্সে ৩ সারি + group/mode payload',
    $ringOk,
    'rows=' . count($ringRows) . ' to=' . count(array_intersect($ringTo, [$U[1], $U[2], $U[3]]))
    . ' group=' . ($ringPayload['group'] ?? '-') . ' mode=' . ($ringPayload['mode'] ?? '-'));

$wa = api('ws_auth.php', [], $T[1]);          // B-এর পুনঃসংযোগ-অনুমোদন
$pending = is_array($wa['json']['pending_rings'] ?? null) ? $wa['json']['pending_rings'] : [];
$hasRing = false;
foreach ($pending as $f) {
    if (($f['call_id'] ?? '') === $callId && ($f['event'] ?? '') === 'ring') { $hasRing = true; }
}
$gate('G2c', 'পুনঃসংযোগে B pending_rings-এ হারানো রিং পায়',
    $wa['code'] === 200 && $hasRing,
    'http=' . $wa['code'] . ' pending=' . count($pending) . ' hit=' . ($hasRing ? 'হ্যাঁ' : 'না'));

// --------------------------------------------------- G4–G7: প্রতি-ব্যক্তির পথ
$r = api('call_peer.php', ['call_id' => $callId, 'state' => 'active'], $T[1]);
$s = snap($callId);
$gate('G4', 'B accept → সেশন active + connected_at',
    $r['code'] === 200 && ($s['session']['state'] ?? '') === 'active'
    && !empty($s['session']['connected_at'])
    && ($r['json']['session_state'] ?? '') === 'active',
    'http=' . $r['code'] . ' state=' . ($s['session']['state'] ?? '-')
    . ' connected=' . (empty($s['session']['connected_at']) ? 'নেই' : 'হ্যাঁ'));

$r = api('call_peer.php', ['call_id' => $callId, 'state' => 'declined'], $T[2]);
$s = snap($callId);
$gate('G5', 'C decline → সেশন active-ই থাকে (B তো আছেন)',
    $r['code'] === 200 && ($s['session']['state'] ?? '') === 'active'
    && ($s['counts']['declined'] ?? 0) === 1,
    'state=' . ($s['session']['state'] ?? '-') . ' declined=' . ($s['counts']['declined'] ?? 0));

$r = api('call_peer.php', ['call_id' => $callId, 'state' => 'left'], $T[1]);
$s = snap($callId);
$gate('G6', 'B left → সেশন active (D এখনো রিং-এ) — একজন ছাড়লেই শেষ নয়',
    $r['code'] === 200 && ($s['session']['state'] ?? '') === 'active'
    && ($s['counts']['left'] ?? 0) === 1 && ($s['counts']['ringing'] ?? 0) === 1,
    'state=' . ($s['session']['state'] ?? '-') . ' left=' . ($s['counts']['left'] ?? 0)
    . ' ringing=' . ($s['counts']['ringing'] ?? 0));

$r = api('call_peer.php', ['call_id' => $callId, 'state' => 'declined'], $T[3]);
$s = snap($callId);
$gate('G7', 'Dও অস্বীকার → সবাই শেষ → সেশন ended (`all_left`)',
    $r['code'] === 200 && ($s['session']['state'] ?? '') === 'ended'
    && ($s['session']['end_reason'] ?? '') === 'all_left'
    && ($s['counts']['ringing'] ?? 0) === 0 && ($s['counts']['active'] ?? 0) <= 1,
    'state=' . ($s['session']['state'] ?? '-') . ' reason=' . ($s['session']['end_reason'] ?? '-')
    . ' counts=' . json_encode($s['counts']));

// ----------------------------------------------------------- G8–G9: সীমা
$r = api('call_create.php', ['conversation_id' => $convId], $T[0]);   // তালিকা ছাড়া = বাকি ৩ জন + A = ৪
$gate('G8a', 'তালিকা না-দিলে বাকি সব সদস্য ডাকা হয় (সীমার ভেতরে হলে 200)',
    $r['code'] === 200 && count($r['json']['peers'] ?? []) === 4,
    'http=' . $r['code'] . ' peers=' . count($r['json']['peers'] ?? [])
    . ' error=' . ($r['json']['error'] ?? '-'));
$c8 = (string)($r['json']['call_id'] ?? '');
if ($c8 !== '') { api('call_state.php', ['call_id' => $c8, 'state' => 'canceled'], $T[0]); }

// ৫ জন ডাকলে CALL_FULL — conv-এ ৪ জন সদস্য, তাই ৫ম আমন্ত্রণ সম্ভব না;
// সেটা দাঁড় করানোর জন্য **নতুন সদস্য** যোগ করে ৫ জনের তালিকা বানানো হয়।
$extra = uuid4();
$insX = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash) VALUES (?,?,?,?,?)');
$hX = password_hash(bin2hex(random_bytes(8)), PASSWORD_DEFAULT); $roleX = 'teacher';
$nmX = 'মেশ-এফ'; $mailX = 'mesh_f_test@invalid.local';
$insX->bind_param('sssss', $extra, $mailX, $nmX, $roleX, $hX); $insX->execute(); $insX->close();
db()->query("INSERT INTO conversation_members (conversation_id, user_id, member_role, joined_at)
             VALUES ('$convId','$extra','member',NOW())");
$tokX = 'MESHGATEX' . substr(bin2hex(random_bytes(13)), 0, 18);
$tkX = db()->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                      VALUES (?,?,?,NOW(),DATE_ADD(NOW(), INTERVAL 1 DAY))');
$devX = 'mesh-gate';
$tkX->bind_param('sss', $tokX, $extra, $devX); $tkX->execute(); $tkX->close();

$r = api('call_create.php', ['conversation_id' => $convId,
    'callee_user_ids' => [$U[1], $U[2], $U[3], $extra]], $T[0]);
$gate('G8b', 'ডাকিনীসহ ৫ জন → **409 CALL_FULL** (mesh সীমা ' . CALL_MAX_PEERS . ')',
    $r['code'] === 409 && ($r['json']['error'] ?? '') === 'CALL_FULL',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$r = api('call_create.php', ['conversation_id' => $convId,
    'callee_user_ids' => [$U[1], $U[2], $U[3]], 'mode' => 'video'], $T[0]);
$call2 = (string)($r['json']['call_id'] ?? '');
$s = snap($call2);
$gate('G9', 'ঠিক ৩ জন আমন্ত্রণ (মোট ৪) → 200, participants=4, mode=video',
    $r['code'] === 200 && count($s['peers']) === 4 && ($r['json']['mode'] ?? '') === 'video',
    'http=' . $r['code'] . ' peers=' . count($s['peers']) . ' mode=' . ($r['json']['mode'] ?? '-'));

// ------------------------------------------------- G10: ব্যস্ততা (participant)
// (F = কল-২-এর অংশগ্রহণকারী নন, তাইিনি ডাকতে পারবেন — B কিন্তু call2-তে আছেন)
$r = api('call_create.php', ['conversation_id' => $convId, 'callee_user_id' => $U[1]], $tokX);
$gate('G10', 'B কলে থাকলে বাইরের কেউ B-কে ডাকলে CALLEE_BUSY (দেখা হয় participant-টেবিলে)',
    $r['code'] === 409 && ($r['json']['error'] ?? '') === 'CALLEE_BUSY',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));
$r = api('call_create.php', ['conversation_id' => $convId, 'callee_user_id' => $U[1]], $T[0]);
$gate('G10b', 'ডাকিনী নিজেই দ্বিতীয় কল খুলতে পারেন না → ALREADY_CALLING',
    $r['code'] === 409 && ($r['json']['error'] ?? '') === 'ALREADY_CALLING',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

// --------------------------------------------------- G11–G14: অধিগম্যতা
$r = api('call_create.php', ['conversation_id' => $convId, 'callee_user_ids' => [$U[4]]], $T[0]);
$gate('G11', 'conv-এর বাইরের ইউজার আমন্ত্রণ → 403 NOT_IN_CONV',
    $r['code'] === 403 && ($r['json']['error'] ?? '') === 'NOT_IN_CONV',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));
$r = api('call_create.php', ['conversation_id' => $convId], $T[4]);
$gate('G12', 'সদস্য-নই (E) গ্রুপ conv-তে কল খুলতে গেলে 403',
    $r['code'] === 403 && in_array(($r['json']['error'] ?? ''), ['NOT_MEMBER', 'FORBIDDEN'], true),
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));
$r = api('call_peer.php', ['call_id' => $call2, 'state' => 'active'], $T[4]);
$gate('G13', 'অংশগ্রহণকারী নন এমন ইউজারের call_peer → 403 NOT_PARTICIPANT',
    $r['code'] === 403 && ($r['json']['error'] ?? '') === 'NOT_PARTICIPANT',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

// --- call2 বন্ধ করা (creator + বাকিরা ছাড়লে সেশন ended) — পরের ধাপের জন্য সবার
//     ব্যস্ততা-খোলা দরকার, নইলে নতুন কল ALREADY_CALLING পাবে (এটিই G6/G7-এর নিয়ম)
api('call_peer.php', ['call_id' => $call2, 'state' => 'active'], $T[1]);
api('call_peer.php', ['call_id' => $call2, 'state' => 'left'], $T[1]);
api('call_peer.php', ['call_id' => $call2, 'state' => 'left'], $T[2]);
api('call_peer.php', ['call_id' => $call2, 'state' => 'left'], $T[3]);
api('call_peer.php', ['call_id' => $call2, 'state' => 'left'], $T[0]);
$sClose = snap($call2);
$gate('G13b', 'creator ছাড়লে পুরো গ্রুপ কল `ended` + সবার সারি বন্ধ (mesh-এর সমাপ্তি)',
    ($sClose['session']['state'] ?? '') === 'ended'
    && ($sClose['counts']['ringing'] ?? 0) === 0 && ($sClose['counts']['active'] ?? 0) === 0,
    'state=' . ($sClose['session']['state'] ?? '-') . ' counts=' . json_encode($sClose['counts']));

// ১-to-১ কলে call_peer → NOT_GROUP (পুরোনো পথ ঠিক আছে)
$dc = api('conversations_open.php', ['peer_user_id' => $U[1]], $T[0]);
$directId = (string)($dc['json']['conversation']['id'] ?? ($dc['json']['conversation_id'] ?? ''));
$d1 = api('call_create.php', ['conversation_id' => $directId, 'callee_user_id' => $U[1]], $T[0]);
$dcall = (string)($d1['json']['call_id'] ?? '');
$gate('G14-pre', '১-to-১ কল তৈরি (রিগ্রেশন: পুরোনো পথ) → 200 ringing',
    $d1['code'] === 200 && $dcall !== '',
    'http=' . $d1['code'] . ' error=' . ($d1['json']['error'] ?? '-')
    . ' conv=' . substr($directId, 0, 8) . '… call=' . substr($dcall, 0, 8) . '…');
$r = api('call_peer.php', ['call_id' => $dcall, 'state' => 'active'], $T[1]);
$gate('G14', '১-to-১ কলে call_peer → 400 NOT_GROUP (পুরোনো ক্লায়েন্ট পথ অক্ষুণ্ণ)',
    $r['code'] === 400 && ($r['json']['error'] ?? '') === 'NOT_GROUP',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));
api('call_state.php', ['call_id' => $dcall, 'state' => 'canceled'], $T[0]);

// --------------------------------------------- G15: গ্রুপ রিং-টাইমআউট
$g3 = api('call_create.php', ['conversation_id' => $convId,
    'callee_user_ids' => [$U[1], $U[2]], 'mode' => 'audio'], $T[0]);
$call3 = (string)($g3['json']['call_id'] ?? '');
db()->query("UPDATE call_sessions SET started_at = DATE_SUB(NOW(), INTERVAL 90 SECOND)
              WHERE id='" . db()->real_escape_string($call3) . "'");
// কেউ না-ধরলে: ৯০ সে. পরে **প্রথম ছোঁয়াতেই** (এখানে B-এর দেরি-আসা accept)
// সুইপ চলবে — সেশন `missed`, আমন্ত্রিতদের সারি `missed`, আর সেই accept নিজে 400
$late = api('call_peer.php', ['call_id' => $call3, 'state' => 'active'], $T[1]);
$s = snap($call3);
$gate('G15', 'কেউ না-ধরলে টাইমআউটে সেশন `missed` + আমন্ত্রিতদের সারি `missed`',
    ($s['session']['state'] ?? '') === 'missed' && ($s['counts']['missed'] ?? 0) >= 2
    && ($s['session']['end_reason'] ?? '') === 'ring_timeout',
    'create=' . $g3['code'] . ' state=' . ($s['session']['state'] ?? '-')
    . ' missed=' . ($s['counts']['missed'] ?? 0) . ' reason=' . ($s['session']['end_reason'] ?? '-'));
$gate('G15b', 'সুইপের **পরে** পৌঁছানো দেরি-আসা accept → 400 (নিরাপদভাবে বাতিল)',
    $late['code'] === 400 && ($late['json']['error'] ?? '') === 'BAD_TRANSITION',
    'http=' . $late['code'] . ' error=' . ($late['json']['error'] ?? '-'));

// ------------------------------------------------- G16: চূড়ান্ত-পরে লেখা
$r = api('call_state.php', ['call_id' => $call3, 'state' => 'active'], $T[0]);
$gate('G16', 'চূড়ান্ত (missed) অবস্থার পরে accept → 409 ENDED',
    $r['code'] === 409 && ($r['json']['error'] ?? '') === 'ENDED',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

// ------------------------------------------------------- G17: পরিষ্কার
$mineCalls = (int)db()->query("SELECT COUNT(*) c FROM call_sessions WHERE conversation_id='$convId'")->fetch_assoc()['c'];
db()->query("DELETE FROM users WHERE $like");
// সাময়িক কথোপকথন দুটিও মোছা (সদস্য-সারি CASCADE-তে চলে গেলে conv-সারি থাকে —
// F11-এর সেই এতিম-অবস্থা; `messages` তাদের ভেতরে CASCADE-তে যায়)
foreach ([$convId, $directId] as $cid) {
    if ($cid === '') { continue; }
    db()->query("DELETE FROM conversations WHERE id='" . db()->real_escape_string($cid)
        . "' AND NOT EXISTS (SELECT 1 FROM conversation_members m WHERE m.conversation_id = conversations.id)");
}
$leftPart = (int)db()->query('SELECT COUNT(*) c FROM call_participants p
    LEFT JOIN call_sessions s ON s.id = p.call_id WHERE s.id IS NULL')->fetch_assoc()['c'];
$leftCalls = (int)db()->query("SELECT COUNT(*) c FROM call_sessions WHERE conversation_id='$convId'")->fetch_assoc()['c'];
$u = (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'];
$cn = (int)db()->query('SELECT COUNT(*) c FROM conversations')->fetch_assoc()['c'];
$ms = (int)db()->query('SELECT COUNT(*) c FROM messages')->fetch_assoc()['c'];
$cs = (int)db()->query('SELECT COUNT(*) c FROM call_sessions')->fetch_assoc()['c'];
$gate('G17', 'সাময়িক সব মোছা (CASCADE), এতিম participant ০, আসল হিসাব অক্ষত',
    $leftCalls === 0 && $leftPart === 0 && $u === $snapUsers && $cn === $snapConvs
    && $ms === $snapMsgs && $cs === $snapCalls,
    'mine=' . $mineCalls . '→' . $leftCalls . ' orphans=' . $leftPart
    . ' users=' . $snapUsers . '→' . $u . ' conv=' . $snapConvs . '→' . $cn
    . ' msg=' . $snapMsgs . '→' . $ms . ' sessions=' . $snapCalls . '→' . $cs);

echo PHP_EOL . ($fails === 0 ? 'GROUP_CALL_GATES_PASS' : 'GROUP_CALL_GATE_FAILURES=' . $fails) . PHP_EOL;
exit($fails === 0 ? 0 : 1);
