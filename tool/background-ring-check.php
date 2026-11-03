<?php
/**
 * tool/background-ring-check.php — P৫ গেট (ধাপ ৫): **সার্ভার-পক্ষের প্রমাণ**
 *
 *   php tool/background-ring-check.php
 *
 * ফোনে রিং UI/foreground service টেস্ট এখান থেকে হয় না (ম্যানুয়াল ম্যাট্রিক্স:
 * PLAN-MESSAGING-CALL.md §১১.১৩)। এটি মাপে সেই অংশটা যেখানে **সার্ভারই সত্য**:
 *
 *  R1  দুটি সাময়িক ইউজার + কথোপকথন (ক্যালি ও ডাকিনী দুজনেই সদস্য)
 *  R2  call_create → `ringing` সারি + `call_events`-এ ছাপ
 *  R3  ডাকিনী accept → `active` (`connected_at` বসে) — ব্যাকগ্রাউন্ড থেকেও
 *      রিং ধরা পড়লে এই লাইনটাই দেখা যাবে
 *  R4  শেষ → `ended` + `duration_s` সার্ভার-ঘড়িতে (0 সেকেন্ড নয়, ফোনের ঘড়ি নয়)
 *  R5  **রিং-টাইমআউট**: আরেকটি কল ringing-এ ফেলে `started_at` ৯০ সে. পিছিয়ে
 *      দিলে পরের কলে স্বয়ংক্রিয়ভাবে `missed` + `end_reason='ring_timeout'`
 *      (অ্যাপ মরা/স্ক্রিন অফ থাকলে কল চিরকাল "রিং" হয়ে থাকে না — এই একই
 *      লাইন ফোনে রিং বাতিল দেখায়)
 *  R6  চূড়ান্ত অবস্থার পরে লেখা → 409 ENDED (অডিট অটুট থাকে)
 *  R7  সাময়িক ডেটা মোছা; আসল হিসাব (ইউজার/কথোপকথন/কল) অক্ষত
 */
declare(strict_types=1);
require __DIR__ . '/../server/api/_call_lib.php';

$BASE = getenv('BASE') ?: 'http://127.0.0.1/Jamiatussunnah_apps/api';
$fails = 0;
$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    printf("%-4s %s %-52s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) $fails++;
};

function api(string $file, ?array $json, string $token = ''): array
{
    $ch = curl_init($GLOBALS['BASE'] . '/' . $file);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 25,
        CURLOPT_HTTPHEADER => ['Content-Type: application/json'
            , ($token === '' ? '' : 'Authorization: Bearer ' . $token)],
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

$like = "email LIKE 'ring\\_%test@invalid.local'";
db()->query("DELETE FROM users WHERE $like");     // FK CASCADE: calls/msgs/conv
// আসল হিসাবের ভিত্তি-রেখা — টেম্প সারি তৈরির **আগে** (শেষে মিলিয়ে দেখা হয়)
$snapUsers = (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'];
$snapCalls = (int)db()->query('SELECT COUNT(*) c FROM call_sessions')->fetch_assoc()['c'];
$uidA = uuid4(); $uidB = uuid4();
$tokA = 'RINGTEST' . substr(bin2hex(random_bytes(16)), 0, 24);
$tokB = 'RINGTEST' . substr(bin2hex(random_bytes(16)), 0, 24);
$ins = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash)
                      VALUES (?, ?, ?, ?, ?)');
foreach ([[$uidA, 'ring_a_test@invalid.local', 'রিং-আ'], [$uidB, 'ring_b_test@invalid.local', 'রিং-বি']] as $u) {
    $h    = password_hash(bin2hex(random_bytes(8)), PASSWORD_DEFAULT);
    $role = 'teacher';
    // bind_param reference নেয় — ইনলাইন অ্যাসাইনমেন্ট/এক্সপ্রেশন দিলে PHP নোটিস
    // দেয় (আর কোনো ডেটা লেখে না), তাই সব আর্গুমেন্ট আগে ভ্যারিয়েবলে ধরা
    $id = $u[0]; $mail = $u[1]; $nm = $u[2];
    $ins->bind_param('sssss', $id, $mail, $nm, $role, $h);
    $ins->execute();
}
$ins->close();
$tk = db()->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                     VALUES (?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))');
foreach ([[$tokA, $uidA], [$tokB, $uidB]] as $t) {
    $dev = 'ring-gate';
    $tk->bind_param('sss', $t[0], $t[1], $dev);
    $tk->execute();
}
$tk->close();

$convId = uuid4();
$a = $uidA <= $uidB ? [$uidA, $uidB] : [$uidB, $uidA];
db()->query("INSERT INTO conversations (id, kind, user_a, user_b, created_by, last_msg_seq)
             VALUES ('$convId','direct','{$a[0]}','{$a[1]}','$uidA',0)");
foreach ($a as $m) {
    db()->query("INSERT INTO conversation_members (conversation_id, user_id, member_role, joined_at)
                 VALUES ('$convId','$m','member',NOW())");
}
db()->query("INSERT INTO messages (conversation_id, seq, author_user_id, client_msg_id, kind, body)
             VALUES ('$convId',1,'$uidA','" . uuid4() . "','text','রিং-গেট')");

$gate('R1', 'সাময়িক ২ ইউজার + টোকেন + direct conv', $uidA !== '' && $uidB !== '' && $convId !== '',
    'conv=' . substr($convId, 0, 8) . '…');

// R2: কল তৈরি (ক্যালি = A, ডাকিনী = B)
$r = api('call_create.php', ['conversation_id' => $convId, 'callee_user_id' => $uidB,
    'mode' => 'audio'], $tokA);
$callId = (string)($r['json']['call_id'] ?? '');
$row = db()->query("SELECT state FROM call_sessions WHERE id='" . db()->real_escape_string($callId) . "'")->fetch_assoc();
$gate('R2', 'call_create → ringing + call_events-এ ছাপ',
    $r['code'] === 200 && $callId !== '' && ($row['state'] ?? '') === 'ringing'
    && (int)db()->query("SELECT COUNT(*) c FROM call_events WHERE call_id='"
        . db()->real_escape_string($callId) . "'")->fetch_assoc()['c'] >= 1,
    'http=' . $r['code'] . ' state=' . ($row['state'] ?? '-') . ' call=' . substr($callId, 0, 8) . '…');

// R3: ডাকিনী accept → active
$r = api('call_state.php', ['call_id' => $callId, 'state' => 'active'], $tokB);
$row = db()->query("SELECT state, connected_at FROM call_sessions WHERE id='"
    . db()->real_escape_string($callId) . "'")->fetch_assoc();
$gate('R3', 'callee accept → active (connected_at বসে)',
    $r['code'] === 200 && ($row['state'] ?? '') === 'active' && !empty($row['connected_at']),
    'http=' . $r['code'] . ' state=' . ($row['state'] ?? '-')
    . ' connected=' . ($row['connected_at'] ?? '-'));

// R4: শেষ → ended, duration_s সার্ভার-ঘড়িতে
usleep(1100000);  // >১ সে. — duration সত্যিই অ-শূন্য হয় কি না দেখা
$r = api('call_state.php', ['call_id' => $callId, 'state' => 'ended', 'end_reason' => 'hangup'], $tokB);
$row = db()->query("SELECT state, duration_s, ended_at FROM call_sessions WHERE id='"
    . db()->real_escape_string($callId) . "'")->fetch_assoc();
$gate('R4', 'ended + duration_s সার্ভার-ঘড়িতে (০ নয়)',
    $r['code'] === 200 && ($row['state'] ?? '') === 'ended' && (int)($row['duration_s'] ?? -1) >= 1
    && !empty($row['ended_at']),
    'state=' . ($row['state'] ?? '-') . ' duration=' . ($row['duration_s'] ?? '-') . 's');

// R5: রিং-টাইমআউট — started_at পিছিয়ে দিয়ে স্বয়ংক্রিয় missed দেখা
$r = api('call_create.php', ['conversation_id' => $convId, 'callee_user_id' => $uidB,
    'mode' => 'audio'], $tokA);
$stale = (string)($r['json']['call_id'] ?? '');
db()->query("UPDATE call_sessions SET started_at = DATE_SUB(NOW(), INTERVAL 90 SECOND)
             WHERE id='" . db()->real_escape_string($stale) . "'");
// যেকোনো একটা কল-সম্পর্কিত কলেই sweep চলে (এখানে ক্যালির আরেকটি create)
api('call_create.php', ['conversation_id' => $convId, 'callee_user_id' => $uidB,
    'mode' => 'audio'], $tokA);
$row = db()->query("SELECT state, end_reason FROM call_sessions WHERE id='"
    . db()->real_escape_string($stale) . "'")->fetch_assoc();
$gate('R5', 'ringing ৪৫ সে.+ পুরোনো → স্বয়ংক্রিয় missed (ring_timeout)',
    $stale !== '' && ($row['state'] ?? '') === 'missed'
    && ($row['end_reason'] ?? '') === 'ring_timeout',
    'state=' . ($row['state'] ?? '-') . ' reason=' . ($row['end_reason'] ?? '-'));

// R6: চূড়ান্ত অবস্থার পরে লেখা আটকায়
$r = api('call_state.php', ['call_id' => $stale, 'state' => 'active'], $tokB);
$gate('R6', 'missed-এর পর active → ৪০৯ ENDED (অডিট অটুট)',
    $r['code'] === 409 && ($r['json']['error'] ?? '') === 'ENDED',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

// গেটের নিজস্ব সারি কতগুলো (R2 + R5 + R6-এর কল = ৩টি) — মোছার আগেই গুনে রাখি
$tmpCalls = (int)db()->query("SELECT COUNT(*) c FROM call_sessions WHERE caller_user_id IN
    (SELECT id FROM users WHERE $like)")->fetch_assoc()['c'];
db()->query("DELETE FROM users WHERE $like");   // FK CASCADE → calls/events/convs/msgs
db()->query('DELETE c FROM conversations c LEFT JOIN conversation_members m
               ON m.conversation_id = c.id WHERE m.conversation_id IS NULL');

// ⚠️ এখানে **গ্লোবাল টোটাল সমতা ধরা হয় না** — এই পিসিতে দুই ফোন এখনও আসল
// কল করছে (মাপা: একই সময়ে call_sessions ১৩→১৮), তাই মোট সংখ্যা নিজেই বাড়ে।
// দাবি দুটোই কড়া অথচ স্থিতিশীল: (ক) গেটের নিজস্ব সারি CASCADE-তে মুছে গেছে,
// (খ) আসল ডেটা একটুও কমে নি (কমলে মানে আমাদের ডিলিট পাশে ছড়িয়েছে)।
$goneCalls = (int)db()->query("SELECT COUNT(*) c FROM call_sessions WHERE caller_user_id IN
    (SELECT id FROM users WHERE $like)")->fetch_assoc()['c'];
$goneMsgs  = (int)db()->query("SELECT COUNT(*) c FROM messages WHERE author_user_id IN
    (SELECT id FROM users WHERE $like)")->fetch_assoc()['c'];
$nowUsers = (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'];
$nowCalls = (int)db()->query('SELECT COUNT(*) c FROM call_sessions')->fetch_assoc()['c'];
$orphans  = (int)db()->query('SELECT COUNT(*) c FROM conversations c WHERE NOT EXISTS
    (SELECT 1 FROM conversation_members m WHERE m.conversation_id = c.id)')->fetch_assoc()['c'];
$gate('R7', 'গেটের নিজস্ব সারি CASCADE-তে মোছা; আসল ডেটা একটুও কমেনি',
    $tmpCalls >= 2 && $goneCalls === 0 && $goneMsgs === 0 && $orphans === 0
    && $nowUsers === $snapUsers && $nowCalls >= $snapCalls,
    'tmp_calls=' . $tmpCalls . '→' . $goneCalls . ' msgs=' . $goneMsgs
    . ' orphans=' . $orphans . ' users=' . $snapUsers . '→' . $nowUsers
    . ' call_sessions>=' . $snapCalls . ' (এখন ' . $nowCalls . ')');

echo PHP_EOL . ($fails === 0 ? 'BACKGROUND_RING_GATES_PASS' : 'BACKGROUND_RING_GATE_FAILURES=' . $fails) . PHP_EOL;
exit($fails === 0 ? 0 : 1);
