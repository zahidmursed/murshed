<?php
/**
 * tool/video-call-check.php — P৬ ভিডিও কল গেট চেক
 *
 * পরীক্ষা করে:
 *  V1: call_create.php mode='video' → DB-তে mode='video'
 *  V2: ভিডিও কলে call_state.php active→ended চক্র
 *  V3: call_create.php mode='audio' → mode='audio' (পশ্চাৎ সামঞ্জস্য)
 *  V4: mode অনুপস্থিত → ডিফল্ট 'audio'
 *  V5: অবৈধ mode → ডিফল্ট 'audio'
 *  V6: admin/assets/rtc.js-এ placeVideoCall মেথড আছে
 *  V7: server/admin/assets/rtc.js-ও সিঙ্ক (একই ফাইল)
 *  V8: পরিষ্কার — টেস্ট ডেটা মুছে ফেলা (CASCADE + অক্ষত মূল ডেটা)
 *
 *   php tool/video-call-check.php
 */
declare(strict_types=1);

$m = new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
$m->set_charset('utf8mb4');
$BASE = 'http://127.0.0.1/Jamiatussunnah_apps/api';
$ROOT = dirname(__DIR__);

// আগের কোনো ঝুলন্ত টেস্ট ইউজার থাকলে সাফ করে নেওয়া
$m->query("DELETE FROM users WHERE email LIKE 'vcall_%@invalid.local'");
$m->query('DELETE c FROM conversations c LEFT JOIN conversation_members x
             ON x.conversation_id = c.id WHERE x.conversation_id IS NULL');

function api_v(string $file, array $json, string $token = ''): array {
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

function uuid_v(): string {
    $h = bin2hex(random_bytes(20));
    return sprintf('%s-%s-%s-%s-%s', substr($h, 0, 8), substr($h, 8, 4),
        substr($h, 12, 4), substr($h, 16, 4), substr($h, 20, 12));
}

$fails = 0;
$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    echo str_pad($id, 6) . ($ok ? 'PASS ' : 'FAIL ') . str_pad($what, 44) . '| ' . $got . "\n";
    if (!$ok) $fails++;
};

function makeUser_v(mysqli $m, string $email, string $name): array {
    $id = uuid_v();
    $st = $m->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                       VALUES (?, ?, ?, ?, ?, NOW())');
    $hash = password_hash(bin2hex(random_bytes(16)), PASSWORD_DEFAULT);
    $role = 'teacher';
    $st->bind_param('sssss', $id, $email, $name, $role, $hash);
    $st->execute(); $st->close();

    $token = 'TESTVC' . substr(bin2hex(random_bytes(16)), 0, 24);
    $tk = $m->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                       VALUES (?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))');
    $dev = 'video-probe';
    $tk->bind_param('sss', $token, $id, $dev);
    $tk->execute(); $tk->close();

    return ['id' => $id, 'token' => $token, 'email' => $email];
}

$beforeReal = (int)$m->query('SELECT COUNT(*) c FROM call_sessions')->fetch_assoc()['c'];

$suffix = substr(md5((string)microtime(true)), 0, 6);
$uA = makeUser_v($m, "vcall_a_{$suffix}@invalid.local", "ভিডিও কলার");
$uB = makeUser_v($m, "vcall_b_{$suffix}@invalid.local", "ভিডিও ক্যালি");

// কনভার্সেশন তৈরি (conversations_open.php ব্যবহার করে)
$open = api_v('conversations_open.php', ['peer_user_id' => $uB['id']], $uA['token']);
$convId = (string)($open['json']['conversation']['id'] ?? '');

$tmpCallIds = [];

// ─── V1: mode='video' → DB ───────────────────────────────────────────────────
$r = api_v('call_create.php', [
    'conversation_id' => $convId,
    'callee_user_id'  => $uB['id'],
    'mode'            => 'video',
], $uA['token']);

$ok1 = ($r['code'] === 200) && !empty($r['json']['call_id']);
$cid1 = $r['json']['call_id'] ?? '';
if ($cid1) $tmpCallIds[] = $cid1;

$dbMode1 = '';
if ($cid1) {
    $st = $m->prepare('SELECT mode FROM call_sessions WHERE id=?');
    $st->bind_param('s', $cid1); $st->execute();
    $row = $st->get_result()->fetch_assoc(); $st->close();
    $dbMode1 = $row['mode'] ?? '';
}
$gate('V1', "mode='video' → DB mode='video'", $ok1 && $dbMode1 === 'video',
    "HTTP={$r['code']} call_id={$cid1} db_mode={$dbMode1}");

// ─── V2: ভিডিও কলে state চক্র (active → ended) ──────────────────────────────
$rState = api_v('call_state.php', [
    'call_id' => $cid1,
    'state'   => 'active',
], $uB['token']);
$activeOk = ($rState['code'] === 200) && ($rState['json']['ok'] ?? false);

$rEnd = api_v('call_state.php', [
    'call_id'    => $cid1,
    'state'      => 'ended',
    'end_reason' => 'hangup',
], $uA['token']);
$endOk = ($rEnd['code'] === 200) && ($rEnd['json']['ok'] ?? false);

$st = $m->prepare('SELECT state FROM call_sessions WHERE id=?');
$st->bind_param('s', $cid1); $st->execute();
$stateRow = $st->get_result()->fetch_assoc(); $st->close();
$finalState = $stateRow['state'] ?? '';

$gate('V2', "video call state: active→ended চক্র",
    $activeOk && $endOk && $finalState === 'ended',
    "active={$rState['code']} end={$rEnd['code']} final={$finalState}");

// ─── V3: mode='audio' → DB ───────────────────────────────────────────────────
$r2 = api_v('call_create.php', [
    'conversation_id' => $convId,
    'callee_user_id'  => $uB['id'],
    'mode'            => 'audio',
], $uA['token']);
$cid2 = $r2['json']['call_id'] ?? '';
if ($cid2) $tmpCallIds[] = $cid2;
$dbMode2 = '';
if ($cid2) {
    $st = $m->prepare('SELECT mode FROM call_sessions WHERE id=?');
    $st->bind_param('s', $cid2); $st->execute();
    $row = $st->get_result()->fetch_assoc(); $st->close();
    $dbMode2 = $row['mode'] ?? '';
}
$gate('V3', "mode='audio' → DB mode='audio'", $dbMode2 === 'audio',
    "db_mode={$dbMode2}");
if ($cid2) {
    api_v('call_state.php', ['call_id' => $cid2, 'state' => 'canceled', 'end_reason' => 'hangup'], $uA['token']);
}

// ─── V4: mode অনুপস্থিত → ডিফল্ট 'audio' ───────────────────────────────────
$r3 = api_v('call_create.php', [
    'conversation_id' => $convId,
    'callee_user_id'  => $uB['id'],
], $uA['token']);
$cid3 = $r3['json']['call_id'] ?? '';
if ($cid3) $tmpCallIds[] = $cid3;
$dbMode3 = '';
if ($cid3) {
    $st = $m->prepare('SELECT mode FROM call_sessions WHERE id=?');
    $st->bind_param('s', $cid3); $st->execute();
    $row = $st->get_result()->fetch_assoc(); $st->close();
    $dbMode3 = $row['mode'] ?? '';
}
$gate('V4', "mode অনুপস্থিত → default 'audio'", $dbMode3 === 'audio',
    "db_mode={$dbMode3}");
if ($cid3) {
    api_v('call_state.php', ['call_id' => $cid3, 'state' => 'canceled', 'end_reason' => 'hangup'], $uA['token']);
}

// ─── V5: অবৈধ mode → ডিফল্ট 'audio' ────────────────────────────────────────
$r4 = api_v('call_create.php', [
    'conversation_id' => $convId,
    'callee_user_id'  => $uB['id'],
    'mode'            => 'hologram',
], $uA['token']);
$cid4 = $r4['json']['call_id'] ?? '';
if ($cid4) $tmpCallIds[] = $cid4;
$dbMode4 = '';
if ($cid4) {
    $st = $m->prepare('SELECT mode FROM call_sessions WHERE id=?');
    $st->bind_param('s', $cid4); $st->execute();
    $row = $st->get_result()->fetch_assoc(); $st->close();
    $dbMode4 = $row['mode'] ?? '';
}
$gate('V5', "অবৈধ mode → default 'audio'", $dbMode4 === 'audio',
    "db_mode={$dbMode4}");
if ($cid4) {
    api_v('call_state.php', ['call_id' => $cid4, 'state' => 'canceled', 'end_reason' => 'hangup'], $uA['token']);
}

// ─── V6: admin/assets/rtc.js-এ placeVideoCall আছে ───────────────────────────
$rtcFile = $ROOT . '/admin/assets/rtc.js';
$rtcJs = file_exists($rtcFile) ? file_get_contents($rtcFile) : '';
$hasPlaceVideo = (strpos($rtcJs, 'placeVideoCall') !== false);
$hasInitPeerVideo = (strpos($rtcJs, "mode === 'video'") !== false);
$gate('V6', "rtc.js-এ placeVideoCall মেথড আছে",
    $hasPlaceVideo && $hasInitPeerVideo,
    "placeVideoCall=" . ($hasPlaceVideo ? 'yes' : 'no') .
    " video_constraint=" . ($hasInitPeerVideo ? 'yes' : 'no'));

// ─── V7: server/admin/assets/rtc.js সিঙ্ক আছে ───────────────────────────────
$serverRtc = $ROOT . '/server/admin/assets/rtc.js';
$serverJs = file_exists($serverRtc) ? file_get_contents($serverRtc) : '';
$gate('V7', "server/admin/assets/rtc.js সিঙ্ক",
    $serverJs === $rtcJs,
    file_exists($serverRtc) ? 'files match' : 'MISSING');

// ─── V8: পরিষ্কার ────────────────────────────────────────────────────────────
$m->query("DELETE FROM users WHERE email LIKE 'vcall_%@invalid.local'");
$m->query("DELETE FROM login_attempts WHERE email LIKE 'vcall_%@invalid.local'");
$m->query('DELETE c FROM conversations c LEFT JOIN conversation_members x
             ON x.conversation_id = c.id WHERE x.conversation_id IS NULL');

$afterReal = (int)$m->query('SELECT COUNT(*) c FROM call_sessions')->fetch_assoc()['c'];
$orphans = (int)$m->query('SELECT COUNT(*) c FROM conversations c WHERE NOT EXISTS
    (SELECT 1 FROM conversation_members x WHERE x.conversation_id = c.id)')->fetch_assoc()['c'];

$gate('V8', "টেস্ট ডেটা পরিষ্কার (CASCADE + আসল ডেটা অক্ষত)",
    $afterReal === $beforeReal && $orphans === 0,
    "calls={$beforeReal}→{$afterReal} orphans={$orphans}");

// ─── ফলাফল ───────────────────────────────────────────────────────────────────
echo "\n" . ($fails === 0 ? "ALL_VIDEO_GATES_PASS\n" : "GATE_FAILURES=$fails\n");
exit($fails === 0 ? 0 : 1);
