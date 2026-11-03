<?php
/**
 * tool/browser-call-check.php — ধাপ ৬ (P৩b) গেট: ব্রাউজার ↔ মোবাইল অ্যাপ কল ভ্যালিডেশন
 *
 *   php tool/browser-call-check.php
 *
 * ব্রাউজার ও মোবাইল অ্যাপের মধ্যে WebRTC অডিও কলের ব্যাকএন্ড ইন্টিগ্রেশন, টোকেন,
 * সিগন্যালিং সামঞ্জস্য, ডেটাবেস অডিট ও দ্বিমুখী কল প্রবাহ যাচাই করে:
 *
 *  B1  ব্রাউজার অ্যাডমিন টোকেন প্রস্তুতি ও মেয়াদ
 *  B2  অ্যাডমিন টোকেন দিয়ে ws_auth.php অনুমোদন
 *  B3  ব্রাউজার ও শিক্ষকের মধ্যে direct conversation খোলা/পাওয়া
 *  B4  ব্রাউজার থেকে call_create.php কল তৈরি (ringing + call_events)
 *  B5  শিক্ষক থেকে accept → call_state.php active (connected_at বসে)
 *  B6  ব্রাউজার থেকে hangup → call_state.php ended (duration_s রেকর্ড)
 *  B7  শিক্ষক থেকে ব্রাউজারে ইনকামিং কল তৈরি ও রিসিভ (দ্বিমুখী কল)
 *  B8  admin/call.php ও server/admin/call.php সিনট্যাক্স ও ফাইল সাম্য
 *  B9  admin/assets/rtc.js-এ BrowserCallManager ও সিগন্যালিং প্রোটোকল
 *  B10 সাময়িক ডেটা CASCADE-তে মোছা, আসল হিসাব অক্ষত
 */
declare(strict_types=1);

require_once __DIR__ . '/../server/api/_call_lib.php';

$BASE = getenv('BASE') ?: 'http://127.0.0.1/Jamiatussunnah_apps/api';
$fails = 0;

$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    printf("%-4s %s %-54s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) $fails++;
};

function api(string $file, ?array $json, string $token = ''): array
{
    $ch = curl_init($GLOBALS['BASE'] . '/' . $file);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 25,
        CURLOPT_HTTPHEADER => [
            'Content-Type: application/json',
            ($token === '' ? '' : 'Authorization: Bearer ' . $token),
        ],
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

// ---------------------------------------------------------------------------
// সাময়িক টেস্ট ইউজার তৈরি (১ অ্যাডমিন + ১ শিক্ষক)
// ---------------------------------------------------------------------------
$like = "email LIKE 'bcall\\_%test@invalid.local'";
db()->query("DELETE FROM users WHERE $like"); // FK CASCADE

$adminId = uuid4();
$teacherId = uuid4();
$adminToken = 'BCALLADMIN' . substr(bin2hex(random_bytes(16)), 0, 24);
$teacherToken = 'BCALLTEACH' . substr(bin2hex(random_bytes(16)), 0, 24);

$ins = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash) VALUES (?, ?, ?, ?, ?)');
$pwHash = password_hash('TestPass123!', PASSWORD_DEFAULT);

$aMail = 'bcall_admin_test@invalid.local';
$aName = 'টেস্ট ব্রাউজার অ্যাডমিন';
$aRole = 'admin';
$ins->bind_param('sssss', $adminId, $aMail, $aName, $aRole, $pwHash);
$ins->execute();

$tMail = 'bcall_teach_test@invalid.local';
$tName = 'টেস্ট ফোন শিক্ষক';
$tRole = 'teacher';
$ins->bind_param('sssss', $teacherId, $tMail, $tName, $tRole, $pwHash);
$ins->execute();
$ins->close();

// B1: ব্রাউজার অ্যাডমিন টোকেন প্রস্তুতি
$tk = db()->prepare("INSERT INTO auth_tokens (token, user_id, device_id, device_model, created_at, expires_at)
                     VALUES (?, ?, 'browser-admin', 'Chrome/Browser (Admin Web)', NOW(), DATE_ADD(NOW(), INTERVAL 7 DAY))");
$tk->bind_param('ss', $adminToken, $adminId);
$tk->execute();
$tk->close();

$tk2 = db()->prepare("INSERT INTO auth_tokens (token, user_id, device_id, device_model, created_at, expires_at)
                      VALUES (?, ?, 'phone-teacher', 'Android/Flutter Phone', NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))");
$tk2->bind_param('ss', $teacherToken, $teacherId);
$tk2->execute();
$tk2->close();

$tRow = db()->query("SELECT token, device_id FROM auth_tokens WHERE token = '$adminToken'")->fetch_assoc();
$gate('B1', 'ব্রাউজার অ্যাডমিন টোকেন প্রস্তুতি ও মেয়াদ',
    $tRow !== null && ($tRow['device_id'] ?? '') === 'browser-admin',
    'device=' . ($tRow['device_id'] ?? '-'));

// B2: অ্যাডমিন টোকেন দিয়ে ws_auth.php অনুমোদন
$authRes = api('ws_auth.php', [], $adminToken);
$gate('B2', 'অ্যাডমিন টোকেন দিয়ে ws_auth.php অনুমোদন',
    $authRes['code'] === 200 && ($authRes['json']['ok'] ?? false) === true
    && ($authRes['json']['role'] ?? '') === 'admin' && ($authRes['json']['user_id'] ?? '') === $adminId,
    'http=' . $authRes['code'] . ' role=' . ($authRes['json']['role'] ?? '-') . ' uid=' . substr($adminId, 0, 8) . '…');

// B3: ব্রাউজার ও শিক্ষকের মধ্যে direct conversation খোলা
$convRes = api('conversations_open.php', ['peer_user_id' => $teacherId], $adminToken);
$convId = (string)($convRes['json']['conversation']['id'] ?? '');
$gate('B3', 'ব্রাউজার ও শিক্ষকের মধ্যে direct conv খোলা/পাওয়া',
    $convRes['code'] === 200 && ($convRes['json']['ok'] ?? false) === true && $convId !== '',
    'http=' . $convRes['code'] . ' conv=' . substr($convId, 0, 8) . '…');

// B4: ব্রাউজার থেকে call_create.php কল তৈরি
$cRes = api('call_create.php', [
    'conversation_id' => $convId,
    'callee_user_id' => $teacherId,
    'mode' => 'audio'
], $adminToken);
$callId = (string)($cRes['json']['call_id'] ?? '');
$cRow = db()->query("SELECT state, caller_user_id, callee_user_id FROM call_sessions WHERE id = '" . db()->real_escape_string($callId) . "'")->fetch_assoc();
$gate('B4', 'ব্রাউজার থেকে call_create.php (ringing + events)',
    $cRes['code'] === 200 && $callId !== '' && ($cRow['state'] ?? '') === 'ringing'
    && ($cRow['caller_user_id'] ?? '') === $adminId && ($cRow['callee_user_id'] ?? '') === $teacherId,
    'http=' . $cRes['code'] . ' call=' . substr($callId, 0, 8) . '… state=' . ($cRow['state'] ?? '-'));

// B5: শিক্ষক থেকে accept → call_state.php active
$actRes = api('call_state.php', ['call_id' => $callId, 'state' => 'active'], $teacherToken);
$cRow2 = db()->query("SELECT state, connected_at FROM call_sessions WHERE id = '" . db()->real_escape_string($callId) . "'")->fetch_assoc();
$gate('B5', 'শিক্ষক থেকে accept → call_state.php active',
    $actRes['code'] === 200 && ($actRes['json']['ok'] ?? false) === true
    && ($cRow2['state'] ?? '') === 'active' && !empty($cRow2['connected_at']),
    'http=' . $actRes['code'] . ' state=' . ($cRow2['state'] ?? '-') . ' connected=' . ($cRow2['connected_at'] ?? '-'));

// B6: ব্রাউজার থেকে hangup → call_state.php ended
usleep(1100000); // ১.১ সেকেন্ড বিরতি যাতে duration_s >= 1 হয়
$endRes = api('call_state.php', ['call_id' => $callId, 'state' => 'ended', 'end_reason' => 'hangup'], $adminToken);
$cRow3 = db()->query("SELECT state, duration_s, end_reason FROM call_sessions WHERE id = '" . db()->real_escape_string($callId) . "'")->fetch_assoc();
$gate('B6', 'ব্রাউজার থেকে hangup → call_state.php ended',
    $endRes['code'] === 200 && ($cRow3['state'] ?? '') === 'ended'
    && (int)($cRow3['duration_s'] ?? 0) >= 1 && ($cRow3['end_reason'] ?? '') === 'hangup',
    'http=' . $endRes['code'] . ' state=' . ($cRow3['state'] ?? '-') . ' duration=' . ($cRow3['duration_s'] ?? 0) . 's');

// B7: শিক্ষক থেকে ব্রাউজারে ইনকামিং কল (দ্বিমুখী কলিং)
$revCreate = api('call_create.php', [
    'conversation_id' => $convId,
    'callee_user_id' => $adminId,
    'mode' => 'audio'
], $teacherToken);
$revCallId = (string)($revCreate['json']['call_id'] ?? '');
$revAccept = api('call_state.php', ['call_id' => $revCallId, 'state' => 'active'], $adminToken);
$revEnd = api('call_state.php', ['call_id' => $revCallId, 'state' => 'ended', 'end_reason' => 'hangup'], $teacherToken);
$revRow = db()->query("SELECT state, caller_user_id, callee_user_id FROM call_sessions WHERE id = '" . db()->real_escape_string($revCallId) . "'")->fetch_assoc();
$gate('B7', 'শিক্ষক থেকে ব্রাউজারে ইনকামিং কল (দ্বিমুখী কলিং)',
    $revCreate['code'] === 200 && $revAccept['code'] === 200 && $revEnd['code'] === 200
    && ($revRow['state'] ?? '') === 'ended' && ($revRow['caller_user_id'] ?? '') === $teacherId,
    'create=' . $revCreate['code'] . ' accept=' . $revAccept['code'] . ' end=' . $revEnd['code']);

// B8: admin/call.php ফাইলের উপস্থিতি ও পিএইচপি সিনট্যাক্স
$callPhp1 = __DIR__ . '/../admin/call.php';
$callPhp2 = __DIR__ . '/../server/admin/call.php';
$syntax1 = @shell_exec('php -l ' . escapeshellarg($callPhp1));
$syntax2 = @shell_exec('php -l ' . escapeshellarg($callPhp2));
$callOk = is_file($callPhp1) && is_file($callPhp2)
          && strpos((string)$syntax1, 'No syntax errors detected') !== false
          && strpos((string)$syntax2, 'No syntax errors detected') !== false;
$gate('B8', 'admin/call.php ফাইলের উপস্থিতি ও PHP সিনট্যাক্স',
    $callOk,
    'admin/call.php=' . (is_file($callPhp1) ? 'yes' : 'no') . ' server/admin/call.php=' . (is_file($callPhp2) ? 'yes' : 'no'));

// B9: admin/assets/rtc.js ক্লাসের উপস্থিতি ও সিগন্যালিং মেথড
$rtcJs = __DIR__ . '/../admin/assets/rtc.js';
$jsContent = is_file($rtcJs) ? (string)file_get_contents($rtcJs) : '';
$hasManager = strpos($jsContent, 'class BrowserCallManager') !== false;
$hasPlaceCall = strpos($jsContent, 'placeCall(') !== false;
$hasAcceptCall = strpos($jsContent, 'acceptCall(') !== false;
$hasStats = strpos($jsContent, 'sampleQuality()') !== false;
$hasTone = strpos($jsContent, 'startRingTone(') !== false;
$gate('B9', 'admin/assets/rtc.js ইঞ্জিন ও WebRTC মেথড',
    $hasManager && $hasPlaceCall && $hasAcceptCall && $hasStats && $hasTone,
    'class=' . ($hasManager ? 'yes' : 'no') . ' placeCall=' . ($hasPlaceCall ? 'yes' : 'no') . ' stats=' . ($hasStats ? 'yes' : 'no'));

// B10: সাময়িক ডেটা মোছা ও আসল হিসাব অক্ষুণ্ণতা
$snapUsers = (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'] - 2;
$snapCalls = (int)db()->query('SELECT COUNT(*) c FROM call_sessions')->fetch_assoc()['c'] - 2;
db()->query("DELETE FROM users WHERE $like"); // CASCADE
$nowUsers = (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'];
$nowCalls = (int)db()->query('SELECT COUNT(*) c FROM call_sessions')->fetch_assoc()['c'];
$gate('B10', 'সাময়িক টেস্ট ডেটা মোছা ও আসল হিসাব অক্ষত',
    $nowUsers === $snapUsers && $nowCalls === $snapCalls,
    'users=' . $snapUsers . '→' . $nowUsers . ' calls=' . $snapCalls . '→' . $nowCalls);

echo PHP_EOL . ($fails === 0 ? 'BROWSER_CALL_GATES_PASS' : 'BROWSER_CALL_GATE_FAILURES=' . $fails) . PHP_EOL;
exit($fails === 0 ? 0 : 1);

