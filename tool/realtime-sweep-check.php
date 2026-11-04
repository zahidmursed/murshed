<?php
/**
 * tool/realtime-sweep-check.php — `realtime_sweep.php` + Node-র সুইপ-টাইমারের গেট
 *
 * কী ধরে: (S1) কী-বিহীন ডাক বাতাস, (S2) কীসহ ডাক ২০০ ও কাউন্ট, (S3) **আটকে-থাকা
 * `ringing` সারি সত্যিই `missed/ring_timeout` হয়** (গ্রুপ হলে participant-সারিও),
 * (S4) নিজের সারি মোছা, আসল হিসাব অক্ষত।
 *
 * কেন দরকার: `call_expire_stale()` লেজি — ইউজার নিজে কল-API না-ডাকলে পুরোনো
 * `ringing` ঝুলে থাকে। ম্যাপা (২০২৬-১১-০৪ সকাল): রাতের এক ডাক ১১ ঘণ্টা `ringing`
 * ছিল, অ্যাডমিন-কার্ড "চলতি কল" দেখাচ্ছিল আর সেই ইউজারের নতুন ডাক `BUSY` পেত।
 *
 * চালান: php tool/realtime-sweep-check.php
 */
require_once __DIR__ . '/../server/api/config.php';

$m = db();
$m->set_charset('utf8mb4');
$fail = 0;
$note = function (string $id, string $what, bool $ok, string $got) use (&$fail): void {
    printf("%-4s %s %-46s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) $fail++;
};

$base = getenv('API_BASE') ?: 'http://127.0.0.1/Jamiatussunnah_apps/api';
$keyFile = __DIR__ . '/../uploads/realtime.key';           // ওয়েবরুটের কপি (PHP এটিই পড়ে)
if (!is_file($keyFile)) { $keyFile = __DIR__ . '/../server/uploads/realtime.key'; }
$key = trim((string)@file_get_contents($keyFile));

$get = function (string $qs) use ($base) {
    $ch = curl_init($base . '/realtime_sweep.php' . $qs);
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 15]);
    $raw = curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    $j = json_decode((string)$raw, true);
    return ['code' => $code, 'json' => is_array($j) ? $j : []];
};

$one = function (string $sql) use ($m): int {
    $r = $m->query($sql);
    return $r ? (int)$r->fetch_row()[0] : -1;
};
$uuid = function () use ($m): string {
    $h = bin2hex(random_bytes(16));
    return sprintf('%s-%s-%s-%s-%s', substr($h, 0, 8), substr($h, 8, 4),
        substr($h, 12, 4), substr($h, 16, 4), substr($h, 20, 12));
};

$usersBefore = $one('SELECT COUNT(*) FROM users');

// --- S1: কী ছাড়া অনুমোদন নয় ---------------------------------------------
$r = $get('?');
$note('S1', 'কী ছাড়া ডাক → ৪০১/৪০৩ (লুপব্যাক-একমাত্র এন্ডপয়েন্ট)',
    in_array($r['code'], [401, 403], true), 'http=' . $r['code']);

if ($key === '' || $r['code'] === 0) {
    $note('S1b', 'কী-ফাইল পাওয়া গেছে', false, 'uploads/realtime.key নেই — প্রথমে একটি ws কানেক্ট/গেট চালান');
    echo PHP_EOL . "SWEEP_GATE_FAILURES=" . ($fail + 1) . PHP_EOL;
    exit(1);
}

// --- S2: কী সহ ডাক -------------------------------------------------------
$r = $get('?key=' . urlencode($key));
$okShape = $r['code'] === 200 && ($r['json']['ok'] ?? false) === true
    && isset($r['json']['ringing_after'], $r['json']['active_after'], $r['json']['users']);
$note('S2', 'কী সহ ডাক → ২০০ {ok, users, ringing_*, active_*}',
    $okShape, 'http=' . $r['code'] . ' users=' . ($r['json']['users'] ?? '-')
    . ' ringing=' . ($r['json']['ringing_before'] ?? '-') . '→' . ($r['json']['ringing_after'] ?? '-'));

// --- S3: আটকে-থাকা ringing সারি (১-to-১ + গ্রুপ দুটোই) ----------------
$a = $uuid(); $b = $uuid(); $c = $uuid();
$emails = ['sweep_a_' . substr($a, 0, 6) . '@invalid.local',
           'sweep_b_' . substr($a, 0, 6) . '@invalid.local',
           'sweep_c_' . substr($a, 0, 6) . '@invalid.local'];
$names = ['সুইপ-আ (সাময়িক)', 'সুইপ-বি (সাময়িক)', 'সুইপ-সি (সাময়িক)'];
foreach ([$a, $b, $c] as $i => $uid) {
    $st = $m->prepare('INSERT INTO users (id,email,full_name,role,password_hash,created_at)
                       VALUES (?,?,?,?,?,NOW())');
    $hash = password_hash('x', PASSWORD_DEFAULT);
    $role = 'teacher';
    $st->bind_param('sssss', $uid, $emails[$i], $names[$i], $role, $hash);
    $st->execute(); $st->close();
}
// conv দুটো: একটি direct (A→B), একটি group (A→B,C) — সবাই সদস্য
$convs = [];
foreach ([['direct', null], ['group', 'সুইপ গ্রুপ']] as $i => [$kind, $title]) {
    $cid = $uuid();
    $ua = $a;
    $ub = $b;
    if ($kind === 'direct') {
        $st = $m->prepare('INSERT INTO conversations (id, kind, user_a, user_b, created_by, created_at)
                           VALUES (?,?,?,?,?,NOW())');
        $st->bind_param('sssss', $cid, $kind, $ua, $ub, $a);
    } else {
        $st = $m->prepare('INSERT INTO conversations (id, kind, title, created_by, created_at)
                           VALUES (?,?,?,?,NOW())');
        $st->bind_param('ssss', $cid, $kind, $title, $a);
    }
    $st->execute(); $st->close();
    foreach ([$a, $b, $c] as $u) {
        if ($kind === 'direct' && $u === $c) { continue; }
        $st = $m->prepare('INSERT INTO conversation_members (conversation_id, user_id, member_role, joined_at)
                           VALUES (?,?,?,NOW())');
        $mr = ($u === $a) ? 'owner' : 'member';
        $st->bind_param('sss', $cid, $u, $mr);
        $st->execute(); $st->close();
    }
    $convs[] = $cid;
}
$directConv = $convs[0];
$groupConv = $convs[1];

// ৬ মিনিট পুরোনো ringing (টাইমআউট ৪৫ সে.) — দুই সেশন: ১-to-১ ও গ্রুপ
$directCall = $uuid();
$groupCall = $uuid();
$st = $m->prepare("INSERT INTO call_sessions (id, conversation_id, caller_user_id, callee_user_id,
                    mode, state, started_at, duration_s)
                   VALUES (?,?,?,?,'audio','ringing', DATE_SUB(NOW(), INTERVAL 6 MINUTE), 0)");
$audio = 'audio';
$st->bind_param('ssss', $directCall, $directConv, $a, $b);
$st->execute(); $st->close();

$st = $m->prepare("INSERT INTO call_sessions (id, conversation_id, caller_user_id, callee_user_id,
                    mode, state, started_at, duration_s)
                   VALUES (?,?,?,NULL,'audio','ringing', DATE_SUB(NOW(), INTERVAL 6 MINUTE), 0)");
$st->bind_param('sss', $groupCall, $groupConv, $a);
$st->execute(); $st->close();
foreach ([[$b, 'invited'], [$c, 'invited']] as [$u, $role]) {
    $st = $m->prepare("INSERT INTO call_participants (call_id, user_id, role, state)
                       VALUES (?,?,?, 'ringing')");
    $st->bind_param('sss', $groupCall, $u, $role);
    $st->execute(); $st->close();
}

$r = $get('?key=' . urlencode($key));
$j = $r['json'];
$directState = (string)$m->query("SELECT state FROM call_sessions WHERE id='$directCall'")->fetch_row()[0];
$directReason = (string)$m->query("SELECT end_reason FROM call_sessions WHERE id='$directCall'")->fetch_row()[0];
$groupState = (string)$m->query("SELECT state FROM call_sessions WHERE id='$groupCall'")->fetch_row()[0];
$partsOpen = $one("SELECT COUNT(*) FROM call_participants WHERE call_id='$groupCall'
                    AND state IN ('ringing','active')");
$note('S3', '৬ মিনিট পুরোনো ringing → `missed`/`ring_timeout` (১-to-১ ও গ্রুপ)',
    $directState === 'missed' && $directReason === 'ring_timeout' && $groupState === 'missed'
    && $partsOpen === 0,
    'direct=' . $directState . '/' . $directReason . ' group=' . $groupState
    . ' খোলা_participant=' . $partsOpen . ' (রান-কাউন্ট users=' . ($j['users'] ?? '-') . ')');

// --- S4: পরিষ্কার + আসল হিসাব ------------------------------------------
$m->query("DELETE FROM call_participants WHERE call_id IN ('$directCall','$groupCall')");
$m->query("DELETE FROM call_events WHERE call_id IN ('$directCall','$groupCall')");
$m->query("DELETE FROM call_sessions WHERE id IN ('$directCall','$groupCall')");
$m->query("DELETE FROM conversation_members WHERE conversation_id IN ('$directConv','$groupConv')");
$m->query("DELETE FROM conversations WHERE id IN ('$directConv','$groupConv')");
$m->query("DELETE FROM users WHERE id IN ('$a','$b','$c')");
$leftSessions = $one("SELECT COUNT(*) FROM call_sessions WHERE id IN ('$directCall','$groupCall')");
$leftUsers = $one("SELECT COUNT(*) FROM users WHERE id IN ('$a','$b','$c')");
$usersAfter = $one('SELECT COUNT(*) FROM users');
$stillRinging = $one("SELECT COUNT(*) FROM call_sessions WHERE state='ringing'");
$note('S4', 'সাময়িক সব মোছা; আসল হিসাব অক্ষত (ইউজার ' . $usersBefore . '→' . $usersAfter . ')',
    $leftSessions === 0 && $leftUsers === 0 && $usersAfter === $usersBefore,
    'left=' . $leftSessions . '/' . $leftUsers . ' লাইভ ringing এখন=' . $stillRinging);

echo PHP_EOL . ($fail === 0 ? "SWEEP_GATES_PASS\n" : "SWEEP_GATE_FAILURES=$fail\n");
exit($fail === 0 ? 0 : 1);
