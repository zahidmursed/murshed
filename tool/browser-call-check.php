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
 *  B10 মেশ-গ্রুপ সেশন অ্যাডমিন ইতিহাস-কুয়েরিতে দেখায় (peer_names/peer_count)
 *  B11 rtc.js: রিং-অ্যাক পাঠায় + `ack`/`signal:unconfirmed` শোনে (R-৯)
 *  B12 rtc.js: গ্রুপ-রিং প্রত্যাখ্যান করে (১-to-১ প্যানেল, সেশন ভাঙে না)
 *  B13 call.php: ইনলাইন নোটিশ এলিমেন্ট + onNotice ওয়্যারড (alert নয়)
 *  B14 সাময়িক ডেটা CASCADE-তে মোছা, আসল হিসাব অক্ষত
 *  B15 কল.php-র আসল রেন্ডার (লাগইন-সিমুলেশন): warning শূন্য + গ্রুপ ব্যাজ
 *  B17 অ্যাডমিন «জোর করে শেষ» (call_force_end): রাজ্য+end_reason, সিগন্যাল
 *      আউটবক্স, ডেডাপ/নন-এক্সিস্টেন্ট নিরাপদ, ফর্মে CSRF
 *  B18 tail: call_signals → `signals[]` (ফোনে hangup পৌঁছানোর পথ)
 *  B19 প্রতি-অংশগ্রহণকারীর `end_reason` → `call_peer.php`-এর `peers[]` +
 *      প্যানেলের `calls`-কুয়েরির `peer_states` (#৮১; SQL ফাইল থেকে বেছে নেওয়া)
 *
 * ⚠️ B10 **পাতার আসল SQL-ই** `server/admin/call.php` থেকে বেছে নিয়ে চালায় —
 * কপিকৃত কুয়েরি পরীক্ষা করলে গেট নিজের ভুলে সবুজ থাকতে পারে (এই প্যাটার্ন
 * আগে বারবার ধরা পড়েছে)।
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

// B10: মেশ-গ্রুপ সেশন (callee_user_id NULL) অ্যাডমিন ইতিহাসে আসে কি না
$grpConv = uuid4();
$gc = db()->prepare("INSERT INTO conversations (id, kind, user_a, user_b, created_by, title, last_msg_seq)
                     VALUES (?, 'group', NULL, NULL, ?, 'পরীক্ষা গ্রুপ', 0)");
$gc->bind_param('ss', $grpConv, $adminId); $gc->execute(); $gc->close();
foreach ([$adminId, $teacherId] as $m) {
    $cm = db()->prepare("INSERT INTO conversation_members (conversation_id, user_id, member_role, joined_at)
                        VALUES (?, ?, 'member', NOW())");
    $cm->bind_param('ss', $grpConv, $m); $cm->execute(); $cm->close();
}
$grpCreate = api('call_create.php', ['conversation_id' => $grpConv, 'mode' => 'audio',
    'callee_user_ids' => [$teacherId]], $adminToken);
$grpId = (string)($grpCreate['json']['call_id'] ?? ($grpCreate['json']['id'] ?? ''));
$grpRow = db()->query("SELECT callee_user_id FROM call_sessions WHERE id = '" . db()->real_escape_string($grpId) . "'")->fetch_assoc();
$grpIsGroup = $grpId !== '' && is_array($grpRow) && $grpRow['callee_user_id'] === null;
// পাতার আসল কুয়েরিটি একই ফাইল থেকে তুলে নিয়ে চালাই (কপি নয়)
$pageSrc = (string)file_get_contents(__DIR__ . '/../server/admin/call.php');
$histSql = '';
if (preg_match('/\$histRes = db\(\)->query\("(.*?)"\);/s', $pageSrc, $mm)) { $histSql = $mm[1]; }
$histRows = $histSql === '' ? [] : db()->query($histSql)->fetch_all(MYSQLI_ASSOC);
$found = null;
foreach ($histRows as $r) { if (($r['id'] ?? '') === $grpId) { $found = $r; break; } }
$gate('B10', 'গ্রুপ সেশন অ্যাডমিন ইতিহাস-কুয়েরিতে (পাতার আসল SQL)',
    $grpIsGroup && $histSql !== '' && $found !== null && (int)($found['peer_count'] ?? 0) >= 1
        && trim((string)($found['peer_names'] ?? '')) !== '',
    'create=' . $grpCreate['code'] . ' null_callee=' . ($grpIsGroup ? 'yes' : 'no') .
    ' rows=' . count($histRows) . ' matched=' . ($found !== null ? 'yes' : 'no') .
    ' peers=' . (int)($found['peer_count'] ?? 0) . ' names=' . mb_substr((string)($found['peer_names'] ?? '-'), 0, 34));
// B19: প্রতি-অংশগ্রহণকারীর **কারণ** (`end_reason`) API-তে ফেরে কি না, আর
// প্যানেলের `calls`-কুয়েরি সেটি `peer_states`-এ দেখায় কি না — গ্রুপ কলে
// «কে যোগ দেয়নি» বনাম «যোগ দিয়েও মিডিয়া খোলেনি» এদিয়েই আলাদা হবে (#৮১)।
// কুয়েরিটি `server/admin/comm_ajax.php` থেকে বেছে নেওয়া (কপি পরীক্ষা নয়)।
$grpPeer = $grpId === '' ? ['code' => 0, 'json' => []] : api('call_peer.php',
    ['call_id' => $grpId, 'state' => 'declined', 'end_reason' => 'permission_denied'],
    $teacherToken);
$apiReason = null;
foreach (($grpPeer['json']['peers'] ?? []) as $pRow) {
    if ((string)($pRow['user_id'] ?? '') === $teacherId) {
        $apiReason = $pRow['end_reason'] ?? null;
    }
}
$ajaxSrc = (string)file_get_contents(__DIR__ . '/../server/admin/comm_ajax.php');
$callsSql = '';
if (preg_match('/\$res = \$db->query\("(SELECT c\.id, c\.mode.*?)"\);/s', $ajaxSrc, $mA)) {
    $callsSql = $mA[1];
}
$callsRows = $callsSql === '' ? [] : db()->query($callsSql)->fetch_all(MYSQLI_ASSOC);
$grpStates = '';
foreach ($callsRows as $r) {
    if ((string)($r['id'] ?? '') === $grpId) { $grpStates = (string)($r['peer_states'] ?? ''); }
}
$gate('B19', 'peer `end_reason` → API + প্যানেলের `peer_states`-এ কারণ',
    ($grpPeer['code'] === 200) && $apiReason === 'permission_denied'
        && strpos($grpStates, 'declined/permission_denied') !== false
        && strpos($grpStates, 'active') !== false,
    'HTTP ' . $grpPeer['code'] . ' api_reason=' . var_export($apiReason, true)
        . ' panel=' . ($grpStates === '' ? '—' : mb_substr($grpStates, 0, 60)));

// গ্রুপ সেশন বন্ধ করা (সারি থাকে, ইতিহাসে দেখানোর জন্য; B14-এ CASCADE-তে যাবে)
if ($grpId !== '') {
    api('call_state.php', ['call_id' => $grpId, 'state' => 'ended', 'end_reason' => 'hangup'], $adminToken);
}

// B11–B12: rtc.js-তে R-৯ অ্যাক-প্রোটোকল ও গ্রুপ-রিং প্রত্যাখ্যান
$hasAckSend = strpos($jsContent, "event: 'ack'") !== false;
$hasAckCase = strpos($jsContent, "case 'ack':") !== false;
$hasUnconfirmed = strpos($jsContent, 'signal:unconfirmed') !== false;
$gate('B11', 'rtc.js: রিং-অ্যাক পাঠায় + `ack`/`signal:unconfirmed` হ্যান্ডলার',
    $hasAckSend && $hasAckCase && $hasUnconfirmed,
    'ack_send=' . ($hasAckSend ? 'yes' : 'no') . ' ack_case=' . ($hasAckCase ? 'yes' : 'no') .
    ' unconfirmed=' . ($hasUnconfirmed ? 'yes' : 'no'));
$hasGroupRefuse = strpos($jsContent, 'm.group') !== false;
$gate('B12', 'rtc.js: গ্রুপ-রিং অস্বীকার করে (ব্রাউজার প্যানেল ১-to-১)', $hasGroupRefuse,
    'group_guard=' . ($hasGroupRefuse ? 'yes' : 'no'));

// B13: কল.php-তে ইনলাইন নোটিশ (ফোনের UI-এর সমমান; alert নয়)
$hasNoticeDom = strpos($pageSrc, 'id="callNotice"') !== false;
$hasNoticeHook = strpos($pageSrc, 'onNotice:') !== false;
$gate('B13', 'call.php: callNotice এলিমেন্ট + onNotice ওয়্যারড',
    $hasNoticeDom && $hasNoticeHook, 'dom=' . ($hasNoticeDom ? 'yes' : 'no') .
    ' hook=' . ($hasNoticeHook ? 'yes' : 'no'));

// B15: পাতা সত্যিই রেন্ডার হয় কি না — আলাদা প্রসেসে (এই গেট `server/api/config.php`
// লোড করে, আর `admin/call.php` → `api/config.php` লোড করে: একই প্রসেসে
// `json_out()` ডিক্লেয়ার দ্বৈত হয় = Fatal error, দেখা গেছিল)। প্রসেস-বিচ্ছিন্ন করলে
// ঠিক ওয়েব-সার্ভের মতোই রেন্ডার দেখা যায়, কোনো সিমুলাসন-ক্লাশ ছাড়াই।
$harness = <<<'PHP'
<?php
// টেম্পোরারি রেন্ডার-হারনেস: অ্যাডমিন সেশন বসিয়ে admin/call.php CLI-এ রেন্ডার
$page = $argv[1] ?? '';
$uid  = $argv[2] ?? '';
if (!is_file($page)) { fwrite(STDERR, "harness: page not found
"); exit(2); }
if (session_status() !== PHP_SESSION_ACTIVE) { session_start(); }
$_SESSION['uid'] = $uid;
$_SERVER['REQUEST_METHOD'] = 'GET';
$_SERVER['REMOTE_ADDR'] = '127.0.0.1';
chdir(dirname($page));
ob_start();
include $page;
$out = (string)ob_get_clean();
fwrite(STDOUT, $out);
PHP;
$hb = sys_get_temp_dir() . '/bcall_render.php';
file_put_contents($hb, $harness);
// B10-এর গ্রুপ সেশনটি এখনো live → ইতিহাসে "গ্রুপ N জন" আসার কথা
$cmd = 'php ' . escapeshellarg($hb) . ' ' . escapeshellarg($callPhp1) . ' '
     . escapeshellarg($adminId) . ' 2>' . escapeshellarg(sys_get_temp_dir() . '/bcall_render.err');
$html = (string)shell_exec($cmd);
$htmlErr = trim((string)@file_get_contents(sys_get_temp_dir() . '/bcall_render.err'));
@unlink($hb);
@unlink(sys_get_temp_dir() . '/bcall_render.err');
// PHP-এর আসল error/notice-এর/forms: "... : ... in <file> on line <n>" — সাধারণ
// substring ব্যবহার করলে পাতার নিজের JS-এর `onNotice:` লাইন "Notice:" মিলে
// ফল-পজিটিভ দেয় (দেখা গেছিল → সংশোধিত)
$foundBad = [];
if (preg_match('/(Fatal error|Parse error|Warning|Notice|Deprecated):.*? on line d+/i', $html, $mm)) { $foundBad[] = 'html:' . $mm[1]; }
if (preg_match('/(Fatal error|Parse error|Warning|Notice|Deprecated):.*? on line d+/i', $htmlErr, $me)) { $foundBad[] = 'stderr:' . $me[1]; }
if (trim($htmlErr) !== '' && count($foundBad) === 0) { $foundBad[] = 'stderr_text'; }
$showsGroup = strpos($html, 'গ্রুপ') !== false && strpos($html, 'টেস্ট ফোন শিক্ষক') !== false;
$gate('B15', 'call.php আসল রেন্ডার (প্রসেস-বিচ্ছিন্ন): ০ warning + গ্রুপ ব্যাজ',
    strlen($html) > 1500 && count($foundBad) === 0 && $showsGroup,
    'bytes=' . strlen($html) . ' issues=' . (count($foundBad) ? implode(',', $foundBad) : '0') .
    ' stderr=' . mb_substr(preg_replace('/s+/u', ' ', $htmlErr), 0, 70) .
    ' group_row=' . ($showsGroup ? 'yes' : 'no'));

// B16: বার্তা-লগ পাতাও একইভাবে রেন্ডার হয় (নতুন লাইভ লেয়ার যেন কিছু না ভাঙে)
$msgPhp = __DIR__ . '/../admin/messages.php';
$hb2 = sys_get_temp_dir() . '/bcall_render_msg.php';
file_put_contents($hb2, $harness);
$cmd2 = 'php ' . escapeshellarg($hb2) . ' ' . escapeshellarg($msgPhp) . ' ' . escapeshellarg($adminId) .
         ' 2>' . escapeshellarg(sys_get_temp_dir() . '/bcall_render_msg.err');
$msgHtml = (string)shell_exec($cmd2);
$msgErr = trim((string)@file_get_contents(sys_get_temp_dir() . '/bcall_render_msg.err'));
@unlink($hb2);
@unlink(sys_get_temp_dir() . '/bcall_render_msg.err');
$msgBad = [];
if (preg_match('/(Fatal error|Parse error|Warning|Notice|Deprecated):.* on line d+/i', $msgHtml, $m1)) { $msgBad[] = $m1[1]; }
if (preg_match('/(Fatal error|Parse error|Warning|Notice|Deprecated):.* on line d+/i', $msgErr, $m2)) { $msgBad[] = $m2[1]; }
$gate('B16', 'messages.php আসল রেন্ডার: ০ PHP issue + লাইভ হুক আছে',
    strlen($msgHtml) > 1500 && count($msgBad) === 0
      && strpos($msgHtml, 'বার্তা লগ') !== false
      && strpos($msgHtml, 'comm_ajax.php') !== false && strpos($msgHtml, 'comm.css') !== false,
    'bytes=' . strlen($msgHtml) . ' issues=' . (count($msgBad) ? implode(',', $msgBad) : '0') .
    ' stderr=' . mb_substr(preg_replace('/s+/u', ' ', $msgErr), 0, 60));
// B17: অ্যাডমিনের «জোর করে শেষ» — লাইব্রেরি-স্তরে রাজ্য+সিগন্যাল, HTTP-স্তরে CSRF
$forceSid = 'gate-force-' . substr(bin2hex(random_bytes(6)), 0, 12);
db()->query("INSERT INTO call_sessions (id, conversation_id, caller_user_id, callee_user_id,
            mode, state, started_at) VALUES ('$forceSid', '$convId', '$adminId', '$teacherId',
            'audio', 'active', NOW())");
$fr = call_force_end($forceSid, $adminId);
$sigN = (int)db()->query("SELECT COUNT(*) c FROM call_signals WHERE call_id = '$forceSid'")->fetch_assoc()['c'];
$sRow = db()->query("SELECT state, end_reason, duration_s FROM call_sessions WHERE id = '$forceSid'")->fetch_assoc();
$dedup = call_force_end($forceSid, $adminId);          // দ্বিতীয়বার → deduped, নতুন সিগন্যাল নয়
$noCall = call_force_end('নেই-এমন-আইডি', $adminId);
$callPhp = (string)file_get_contents(__DIR__ . '/../server/admin/call.php');
$gate('B17', 'অ্যাডমিন «জোর করে শেষ»: ended+admin_end, সিগন্যাল আউটবক্স, ডেডাপ/'
    . 'নন-এক্সিস্টেন্ট নিরাপদ, ফর্মে CSRF + রেসপন্সে সিগন্যাল পড়া যায়',
    ($fr['ok'] ?? false) === true && ($fr['state'] ?? '') === 'ended'
      && (string)$sRow['state'] === 'ended' && (string)$sRow['end_reason'] === 'admin_end'
      && $sigN === 1 && ($dedup['deduped'] ?? false) === true
      && ($noCall['ok'] ?? true) === false && (string)($noCall['error'] ?? '') === 'NO_CALL'
      && strpos($callPhp, 'csrf_verify()') !== false
      && strpos($callPhp, 'name="act" value="end_call"') !== false
      && strpos($callPhp, 'csrf_field()') !== false,
    'state=' . (string)$sRow['state'] . '/' . (string)$sRow['end_reason'] .
    ' signals=' . $sigN . ' dedup=' . var_export($dedup['deduped'] ?? null, true) .
    ' no_call=' . (string)($noCall['error'] ?? '-'));

// B18: Node-এর টেইল সত্যিই সিগন্যালটি পায় (PHP→Node একমাত্র পথ = টেইল-পোলিং)
$key = trim((string)@file_get_contents(__DIR__ . '/../uploads/realtime.key'));
$tail = api('realtime_tail.php?since_seq=0&since_evt=0&since_sig=0&key='
    . rawurlencode((string)$key), null, '');
$sigSeen = false;
foreach (($tail['json']['signals'] ?? []) as $sRow2) {
    if ((string)($sRow2['call'] ?? '') === $forceSid
        && (string)($sRow2['event'] ?? '') === 'hangup'
        && (string)($sRow2['to'] ?? '') === $teacherId) { $sigSeen = true; }
}
$gate('B18', 'tail: `call_signals` → `signals[]` (ফোনে hangup যাওয়ার পথ খোলা)',
    ($tail['code'] === 200) && $sigSeen && isset($tail['json']['max_sig_id']),
    'HTTP ' . $tail['code'] . ' signals=' . count($tail['json']['signals'] ?? []) .
    ' force_seen=' . var_export($sigSeen, true));
db()->query("DELETE FROM call_signals WHERE call_id = '$forceSid'");
db()->query("DELETE FROM call_sessions WHERE id = '$forceSid'");

// B14: সাময়িক ডেটা মোছা ও আসল হিসাব অক্ষুণ্ণতা
// (সেশন-গণনা ধরে নেওয়া "-2" ভুল হতো: B4/B7-এর পাশাপাশি B10-এর গ্রুপ সেশনও
// তৈরি হয় → যে-দুই ইউজারের সেশনই মোছে, সেগুলোই গুনে ধরা হয়)
$tmpIds = "'" . db()->real_escape_string($adminId) . "','" . db()->real_escape_string($teacherId) . "'";
$tmpCalls = (int)db()->query("SELECT COUNT(*) c FROM call_sessions
                              WHERE caller_user_id IN ($tmpIds) OR callee_user_id IN ($tmpIds)")->fetch_assoc()['c'];
$tmpConvs = (int)db()->query("SELECT COUNT(DISTINCT conversation_id) c FROM call_sessions
                              WHERE caller_user_id IN ($tmpIds)")->fetch_assoc()['c'];
$snapUsers = (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'] - 2;
$snapCalls = (int)db()->query('SELECT COUNT(*) c FROM call_sessions')->fetch_assoc()['c'] - $tmpCalls;
db()->query("DELETE FROM users WHERE $like"); // CASCADE
// গ্রুপ কথোপকথনের user_a/user_b NULL-এ যায় (ON DELETE SET NULL) → সদস্য-নেই
// সারি থেকে গেলে `conversations` টেবিলে বর্জ্য জমে (আগেও এমন বর্জ্য দেখা গেছে)
db()->query('DELETE c FROM conversations c
             LEFT JOIN conversation_members m ON m.conversation_id = c.id
            WHERE m.conversation_id IS NULL');
$nowUsers = (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'];
$nowCalls = (int)db()->query('SELECT COUNT(*) c FROM call_sessions')->fetch_assoc()['c'];
$gate('B14', 'সাময়িক টেস্ট ডেটা মোছা ও আসল হিসাব অক্ষত',
    $nowUsers === $snapUsers && $nowCalls === $snapCalls,
    'users=' . $snapUsers . '→' . $nowUsers . ' calls=' . $snapCalls . '→' . $nowCalls .
    ' (temporary_calls=' . $tmpCalls . ' in ' . $tmpConvs . ' conv)');

echo PHP_EOL . ($fails === 0 ? 'BROWSER_CALL_GATES_PASS' : 'BROWSER_CALL_GATE_FAILURES=' . $fails) . PHP_EOL;
exit($fails === 0 ? 0 : 1);

