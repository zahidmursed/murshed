<?php
/**
 * tool/admin-inbox-check.php — P৩ অ্যাডমিন ইনবক্সের গেট (চেক T-৫/T-৬ + N-১৩)।
 *
 * প্রমাণ করে:
 *  A1/A2 RESTconv + এতিম conv তৈরি (F11 প্রস্তুতি)
 *  A3 teacher প্যানেল/বার্তা দেখে না
 *  A4 admin লগইন হয় (সেশন+CSRF)
 *  A5 **গ্রুপের বার্তা এস্কেপড** দেখায় (XSS বন্ধ), কনটেন্ট দেখা যায়
 *  A6 CSRF-বিহীন POST → 400
 *  A7 এতিম-পার্জ (F11) → ০ এতিম
 *  A8 **N-১৩: ১-to-১ বার্তার body কোথাও আসে না** (থ্রেড ও তালিকা দুতেই)
 *  A9 ১-to-১-এর মেটাডেটা (প্রেরক/সময়/সদস্য) বজায় থাকে
 *  A10–A12 **সার্ভার-সাইড খোঁজ** (ধাপ ৩c): গ্রুপের লেখা মিলায়, ১-to-১-এর লেখা
 *       খোঁজা হয় না (N-১৩ খোঁজেও), মেটাডেটায় (সদস্যের নাম) খোঁজ চলে
 *  A13/A14 **`admin/chat_files.php`** (T-১৭/F১১): অ্যাডমিন ডিস্ক/কোটা/ভাঙা-ফাইল
 *       দেখে, শিক্ষক দেখে না
 *  A15–A20 **`comm_ajax.php`** (যোগাযোগ কেন্দ্রের লাইভ JSON API): ছাড়া-সেশনে ৪০১,
 *       N-১৩ (direct body কুয়েরিতেই NULL), গ্রুপ-কনটেন্ট দেখায়, ডেল্টা-পল
 *       (`after=<seq>`), read-only (অজানা অ্যাকশন → ৪০৪), দুই পাতার
 *       comm.css/লাইভ-লেয়ার ওয়্যারিং ও CSS সার্ভ হওয়া
 *  A21/A22 **`chat_files.php?format=json`**: অ্যাডমিনকে বৈধ শুধু-পড়া JSON,
 *       শিক্ষক JSON মোডেও কিছু পায় না
 *  A26–A29 **লাইভ ডেল্টায় ইন-প্লেস বদল** (`since_evt` → `changes[]`; #৭১):
 *           সংশোধন/রি-কল বিনা-নতুন-seq-এ ফেরে, direct-এ লেখা নেই, JS কার্সর খরচ করে
 *  A23–A25 **বার্তা-কন্ট্রোল**: সংশোধিত বার্তায় API/পাতায় `edited`+«সংশোধিত»
 *       ব্যাজ, আর ১-to-১ বার্তা সংশোধনের পরও N-১৩ অক্ষুণ্ণ (লেখা ফেরে না)
 *
 * চালালে যা তৈরি হয়: ৩টি টেস্ট-ইউজার (`inbox_*test@invalid.local`) + ২টি conv +
 * কয়েকটি বার্তা; শেষে সব মুছে যায়।
 */
declare(strict_types=1);
$m = new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
$m->set_charset('utf8mb4');
$BASE = 'http://127.0.0.1/Jamiatussunnah_apps';
$DIRECT_MARKER = 'DIRECT-MARKER-9132';
$GROUP_MARKER  = 'GROUP-MARKER-4471';

function req(string $url, ?array $post = null, ?string &$jar = null): array {
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 20,
        CURLOPT_FOLLOWLOCATION => true,
        CURLOPT_COOKIEJAR => $jar, CURLOPT_COOKIEFILE => $jar ?: '',
    ]);
    if ($post !== null) {
        curl_setopt($ch, CURLOPT_POST, true);
        curl_setopt($ch, CURLOPT_POSTFIELDS, http_build_query($post));
    }
    $b = curl_exec($ch); $c = curl_getinfo($ch, CURLINFO_HTTP_CODE); curl_close($ch);
    return ['code' => $c, 'body' => (string)$b];
}
function apiPost(string $url, array $json, string $token): array {
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true, CURLOPT_POST => true, CURLOPT_TIMEOUT => 20,
        CURLOPT_HTTPHEADER => ['Content-Type: application/json', 'Authorization: Bearer ' . $token],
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
    echo str_pad($id, 8) . ($ok ? 'PASS ' : 'FAIL ') . str_pad($what, 44) . '| ' . $got . "\n";
    if (!$ok) $fails++;
};

// ---- টেস্ট ইউজার: দুই শিক্ষক + এক অ্যাডমিন (পাসওয়ার্ড গেটের জানা) ----------
// ⚠️ নিজের নেমস্পেস — `chat_%_test@invalid.local` **নয়**। মাপা (২০২৬-১১-০৮):
// `chat-test-users.php`-এর তৈরি ফিক্সচার (`chat_a_test`…) `realtime-check.js` ও
// `throttle-check.php` দুইয়েই লাগে; এই গেটই সেগুলো মুছে দিত, তাই ইনবক্স-গেট
// আগে চালালে throttle/realtime মিথ্যা-লাল হতো (আসলে ফিক্সচার-সংঘর্ষ)।
$m->query("DELETE FROM users WHERE email LIKE 'inbox\\_%test@invalid.local'");
$mk = function (string $email, string $name, string $role, string $pass) use ($m): string {
    $id = uuid();
    $st = $m->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                       VALUES (?, ?, ?, ?, ?, NOW())');
    $h = password_hash($pass, PASSWORD_DEFAULT);
    $st->bind_param('sssss', $id, $email, $name, $role, $h);
    $st->execute();
    $st->close();
    return $id;
};
$tokOf = function (string $uid) use ($m): string {
    $t = 'TESTADMIN' . substr(bin2hex(random_bytes(14)), 0, 17);
    $st = $m->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                       VALUES (?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))');
    $dev = 'gate-probe';
    $st->bind_param('sss', $t, $uid, $dev);
    $st->execute();
    $st->close();
    return $t;
};
$aId  = $mk('inbox_a_test@invalid.local', 'গেট-আ', 'teacher', 'x');
$bId  = $mk('inbox_b_test@invalid.local', 'গেট-ব', 'teacher', 'x');
$adId = $mk('inbox_admin_test@invalid.local', 'গেট-অ্যাডমিন', 'admin', 'Gate-Pass!2026');
$aTok = $tokOf($aId); $bTok = $tokOf($bId);

// ---- ১) direct conv-এ মার্কারসহ বার্তা ------------------------------------
$open = apiPost("$BASE/api/conversations_open.php", ['peer_user_id' => $bId], $aTok);
$direct = $open['json']['conversation']['id'] ?? '';
$gate('A1', 'direct conv খোলা (REST)', $direct !== '', 'conv=' . $direct);
apiPost("$BASE/api/messages_send.php", [
    'conversation_id' => $direct, 'client_msg_id' => uuid(),
    'body' => "<img src=x onerror=alert(1)> $DIRECT_MARKER",
], $aTok);

// ---- ২) গ্রুপ conv-এ মার্কারসহ বার্তা -------------------------------------
$grp = apiPost("$BASE/api/group_create.php",
    ['title' => 'গেট গ্রুপ', 'member_ids' => [$bId]], $aTok);
$group = $grp['json']['conversation']['id'] ?? '';
$gate('A2', 'group conv খোলা (REST)', $group !== '', 'group=' . $group);
apiPost("$BASE/api/messages_send.php", [
    'conversation_id' => $group, 'client_msg_id' => uuid(),
    'body' => "<img src=x onerror=alert(2)> $GROUP_MARKER",
], $aTok);

// এতিম conv (F11 প্রস্তুতি)
$m->query("INSERT INTO conversations (id, kind, title, created_by, last_msg_seq)
           VALUES ('" . uuid() . "', 'group', 'F11 এতিম', NULL, 0)");

// ---- ৩) teacher প্যানেলে ঢুকতে পারে না ------------------------------------
$jarT = tempnam(sys_get_temp_dir(), 'ck');
$page = req("$BASE/admin/login.php", null, $jarT);
if (!preg_match('/name="csrf" value="([0-9a-f]{64})"/', $page['body'], $mm)) {
    $gate('A3', 'login পেজের CSRF টোকেন', false, 'টোকেন পাওয়া যায়নি');
    echo "GATE_FAILURES=" . (++$fails) . "\n";
    exit(1);
}
req("$BASE/admin/login.php",
    ['csrf' => $mm[1], 'email' => 'inbox_a_test@invalid.local', 'password' => 'x'], $jarT);
$tPage = req("$BASE/admin/messages.php", null, $jarT);
$gate('A3', 'teacher → ইনবক্স/বার্তা দেখে না',
    strpos($tPage['body'], 'বার্তা লগ') === false
      && strpos($tPage['body'], $DIRECT_MARKER) === false
      && stripos($tPage['body'], 'onerror') === false,
    'HTTP ' . $tPage['code']);

// ---- ৪) admin লগইন ---------------------------------------------------------
$jarA = tempnam(sys_get_temp_dir(), 'ck');
req("$BASE/admin/login.php", null, $jarA);
$lp = req("$BASE/admin/login.php", null, $jarA);
if (!preg_match('/name="csrf" value="([0-9a-f]{64})"/', $lp['body'], $mm2)) {
    $gate('A4', 'admin লগইন (CSRF টোকেন)', false, 'টোকেন নেই');
    exit(1);
}
req("$BASE/admin/login.php",
    ['csrf' => $mm2[1], 'email' => 'inbox_admin_test@invalid.local', 'password' => 'Gate-Pass!2026'], $jarA);
$home = req("$BASE/admin/messages.php", null, $jarA);
$gate('A4', 'admin ইনবক্স খোলে', $home['code'] === 200 && strpos($home['body'], 'বার্তা লগ') !== false,
    'HTTP ' . $home['code']);

// ---- ৫) গ্রুপ: কনটেন্ট দেখায় + এস্কেপড ------------------------------------
$g = req("$BASE/admin/messages.php?conv=" . rawurlencode($group), null, $jarA);
$gate('A5', 'গ্রুপ বার্তা দেখায়, এস্কেপড (XSS বন্ধ)',
    $g['code'] === 200
      && strpos($g['body'], $GROUP_MARKER) !== false
      && strpos($g['body'], '&lt;img src=x onerror=alert(2)&gt;') !== false
      && strpos($g['body'], '<img src=x onerror') === false,
    'HTTP ' . $g['code']);

// ---- ৬) CSRF-বিহীন POST -----------------------------------------------
$bad = req("$BASE/admin/messages.php", ['act' => 'purge_orphans'], $jarA);
$gate('A6', 'CSRF-বিহীন POST → 400', $bad['code'] === 400 && strpos($bad['body'], 'CSRF') !== false,
    'HTTP ' . $bad['code']);

// ---- ৭) F11 এতিম-পার্জ --------------------------------------------------
req("$BASE/admin/messages.php", ['act' => 'purge_orphans', 'csrf' => $mm2[1]], $jarA);
$left = (int)$m->query('SELECT COUNT(*) c FROM conversations c WHERE NOT EXISTS
    (SELECT 1 FROM conversation_members x WHERE x.conversation_id = c.id)')->fetch_assoc()['c'];
$gate('A7', 'F11 এতিম-পার্জ → ০ এতিম', $left === 0, "orphans_left=$left");

// ---- ৮) N-১৩: ১-to-১ কনটেন্ট লুকানো ---------------------------------------
$d = req("$BASE/admin/messages.php?conv=" . rawurlencode($direct), null, $jarA);
$gate('A8', 'N-১৩: ১-to-১ body থ্রেডে নেই', $d['code'] === 200
    && strpos($d['body'], $DIRECT_MARKER) === false
    && strpos($d['body'], '<img src=x onerror') === false,
    'HTTP ' . $d['code'] . ' marker=' . var_export(strpos($d['body'], $DIRECT_MARKER) !== false, true) .
    ' raw_payload=' . var_export(strpos($d['body'], '<img src=x onerror') !== false, true));
$gate('A8b', 'N-১৩: তালিকা-পাতায়ও ১-to-১ body নেই',
    strpos($home['body'], $DIRECT_MARKER) === false
      && strpos($home['body'], 'কনটেন্ট গোপন') !== false,
    'marker_found=' . var_export(strpos($home['body'], $DIRECT_MARKER) !== false, true));
$gate('A9', '১-to-১ মেটাডেটা থাকে (প্রেরক/নোটিস)',
    strpos($d['body'], 'গেট-আ') !== false && strpos($d['body'], 'N-১৩') !== false,
    'author_shown=' . var_export(strpos($d['body'], 'গেট-আ') !== false, true));

// ---- গ্রুপের প্রিভিউ তালিকায় থাকে ------------------------------------------
$gate('A9b', 'গ্রুপের প্রিভিউ তালিকায় দেখায়',
    strpos($home['body'], $GROUP_MARKER) !== false, 'preview_ok');

// ---------------------------------------------------------------------------
// A10–A14: ধাপ ৩c (সার্ভার-সাইড খোঁজ) + নতুন ডিস্ক-পাতা (T-১৭/F১১)
// ---------------------------------------------------------------------------
$sg = req("$BASE/admin/messages.php?q=" . rawurlencode($GROUP_MARKER), null, $jarA);
$gate('A10', 'খোঁজ: গ্রুপের **বার্তার লেখা** মিলায় (body LIKE, গ্রুপে)',
    $sg['code'] === 200
      && strpos($sg['body'], 'conv=' . rawurlencode($group)) !== false
      && strpos($sg['body'], 'টি কথোপকথনে মিল') !== false,
    'HTTP ' . $sg['code'] . ' hit='
    . var_export(strpos($sg['body'], 'conv=' . rawurlencode($group)) !== false, true)
    . ' count_head=' . var_export(strpos($sg['body'], 'টি কথোপকথনে মিল') !== false, true)
    . ' bytes=' . strlen($sg['body']));

$sd = req("$BASE/admin/messages.php?q=" . rawurlencode($DIRECT_MARKER), null, $jarA);
// নোট: সার্চ-বাক্স ও লিংক/ডেটা-অ্যাট্রিবিউটে নিজের টাইপ-করা টেক্সট ফেরে; তাই
// এখন **ফলাফল-তালিকার** অংশটুকুই আলাদা করে দেখা হয় (আসল N-১৩ প্রমাণ)।
$pList = strpos($sd['body'], 'id="convList"');
$pFoot = $pList !== false ? strpos($sd['body'], 'msg-listfoot', $pList) : false;
$sdResults = ($pList !== false && $pFoot !== false)
    ? substr($sd['body'], $pList, $pFoot - $pList) : '';
$gate('A11', 'খোঁজ: ১-to-১-এর **লেখা খোঁজা হয় না** (N-১৩ খোঁজেও ফাঁক নেই)',
    $sd['code'] === 200
      && strpos($sd['body'], 'conv=' . rawurlencode($direct)) === false
      && strpos($sdResults, $DIRECT_MARKER) === false
      && stripos($sdResults, 'onerror') === false,
    'direct_link=' . var_export(strpos($sd['body'], 'conv=' . rawurlencode($direct)) !== false, true)
    . ' marker_in_results=' . var_export(strpos($sdResults, $DIRECT_MARKER) !== false, true));

$sn = req("$BASE/admin/messages.php?q=" . rawurlencode('গেট-আ'), null, $jarA);
$gate('A12', 'খোঁজ: মেটাডেটায় চলে (সদস্যের নাম → ১-to-১-ও মিলে)',
    $sn['code'] === 200 && strpos($sn['body'], 'conv=' . rawurlencode($direct)) !== false,
    'hit=' . var_export(strpos($sn['body'], 'conv=' . rawurlencode($direct)) !== false, true));

$cf = req("$BASE/admin/chat_files.php", null, $jarA);
$gate('A13', 'অ্যাডমিন: `chat_files.php` খোলে (ডিস্ক/কোটা/ভাঙা-ফাইল কার্ড)',
    $cf['code'] === 200 && strpos($cf['body'], 'মোট ডেটা') !== false
      && strpos($cf['body'], 'চ্যাট ফাইল') !== false,
    'HTTP ' . $cf['code'] . ' disk_card=' . var_export(strpos($cf['body'], 'মোট ডেটা') !== false, true));

$cfT = req("$BASE/admin/chat_files.php", null, $jarT);
$gate('A14', 'শিক্ষক: `chat_files.php` দেখে না (শুধু admin)',
    strpos($cfT['body'], 'মোট ডেটা') === false && stripos($cfT['body'], 'ডিস্ক পরিস্কার') === false,
    'HTTP ' . $cfT['code']);

// ---------------------------------------------------------------------------
// A15–A20: comm_ajax.php (যোগাযোগ কেন্দ্রের লাইভ JSON API) — N-১৩ ও অ্যাডমিন-দরকার
// ---------------------------------------------------------------------------
$AJAX = "$BASE/admin/comm_ajax.php";
$noJar = null;
$anon = req("$AJAX?action=overview", null, $noJar);
$gate('A15', 'লাইভ API-তে সেশন ছাড়া → ৪০১ JSON (কোনো ডেটা ফেরত নেই)',
    $anon['code'] === 401 && strpos($anon['body'], '"ok":false') !== false
      && strpos($anon['body'], 'GROUP-MARKER') === false,
    'HTTP ' . $anon['code']);

$ov = req("$AJAX?action=overview", null, $jarA);
$ovJ = json_decode($ov['body'], true);
$gate('A16', 'API overview: ইনবক্স-হিসাব + রিয়েলটাইম/কল-কোয়ালিটি এক কলে',
    $ov['code'] === 200 && ($ovJ['ok'] ?? false) === true
      && isset($ovJ['chat']['convs'], $ovJ['calls']['calls']) && array_key_exists('realtime', $ovJ),
    'convs=' . (int)($ovJ['chat']['convs'] ?? -1) . ' msgs=' . (int)($ovJ['chat']['msgs'] ?? -1) .
    ' realtime=' . (is_array($ovJ['realtime'] ?? null) ? 'up' : 'down') .
    ' calls=' . (int)($ovJ['calls']['calls'] ?? -1));

$thrD = req("$AJAX?action=thread&conv=" . rawurlencode($direct), null, $jarA);
$thrDJ = json_decode($thrD['body'], true);
$gate('A17', 'API thread ১-to-১: body কুয়েরিতেই নেই (N-১৩), শুধু মেটাডেটা',
    $thrD['code'] === 200 && ($thrDJ['privacy'] ?? '') === 'metadata_only'
      && strpos($thrD['body'], $DIRECT_MARKER) === false
      && count($thrDJ['messages'] ?? []) >= 1
      && ($thrDJ['messages'][0]['author'] ?? '') !== '',
    'privacy=' . ($thrDJ['privacy'] ?? '-') . ' rows=' . count($thrDJ['messages'] ?? []) .
    ' marker_leak=' . var_export(strpos($thrD['body'], $DIRECT_MARKER) !== false, true));

$thrG = req("$AJAX?action=thread&conv=" . rawurlencode($group), null, $jarA);
$thrGJ = json_decode($thrG['body'], true);
$gate('A18', 'API thread গ্রুপ: লেখা আসে (অ্যাডমিন গ্রুপ-কনটেন্ট দেখতে পারে)',
    ($thrGJ['privacy'] ?? '') === 'group_content' && strpos($thrG['body'], $GROUP_MARKER) !== false,
    'privacy=' . ($thrGJ['privacy'] ?? '-') . ' has_group_marker=' .
    var_export(strpos($thrG['body'], $GROUP_MARKER) !== false, true));

$thrDelta = req("$AJAX?action=thread&conv=" . rawurlencode($group)
    . '&after=' . (int)($thrGJ['last_seq'] ?? 0), null, $jarA);
$thrDeltaJ = json_decode($thrDelta['body'], true);
$gate('A18b', 'API ডেল্টা (after=<seq>): নতুন বার্তা না-থাকলে খালি তালিকা (লাইভ টেইল-পল)',
    is_array($thrDeltaJ) && ($thrDeltaJ['ok'] ?? false) === true
      && count($thrDeltaJ['messages'] ?? []) === 0,
    'after=' . (int)($thrGJ['last_seq'] ?? 0) . ' rows=' . count($thrDeltaJ['messages'] ?? []));

$convJ = json_decode(req("$AJAX?action=conversations", null, $jarA)['body'], true);
$dRow = null;
$gRow = null;
foreach (($convJ['conversations'] ?? []) as $r) {
    if (($r['id'] ?? '') === $direct) { $dRow = $r; }
    if (($r['id'] ?? '') === $group) { $gRow = $r; }
}
// ⚠️ PHP-র `??` NULL-কেও ডিফল্টে বদলে দেয় — তাই NULL-পরীক্ষা `array_key_exists`
// + `=== null` দিয়ে। আগের লেখায় শর্তটি কখনোই সত্য হতে পারত না (মিথ্যা-লাল),
// অর্থাৎ গেট নিজেরই ভুল ছিল — সংশোধনসহ প্রতিবেদনে দেখা গেছে।
$gate('A18c', 'API তালিকা: direct-এ preview NULL, group-এ প্রিভিউ আছে',
    $dRow !== null && $gRow !== null
      && array_key_exists('preview', $dRow) && $dRow['preview'] === null
      && trim((string)($gRow['preview'] ?? '')) !== '',
    'direct_null=' . var_export($dRow !== null && array_key_exists('preview', (array)$dRow) && $dRow['preview'] === null, true) .
    ' group_len=' . mb_strlen(trim((string)($gRow['preview'] ?? ''))));

$bad = req("$AJAX?action=drop_everything", null, $jarA);
$gate('A18d', 'API অজানা অ্যাকশন → ৪০৪; লেখার কোনো পাথ নেই (read-only)',
    $bad['code'] === 404 && strpos($bad['body'], 'UNKNOWN_ACTION') !== false, 'HTTP ' . $bad['code']);

// ---------------------------------------------------------------------------
// A23–A25: বার্তা-কন্ট্রোল (সংশোধন/রি-কল) প্যানেলে ঠিকমতো দেখায় — ধাপ ২
// ---------------------------------------------------------------------------
$ctlTxt = 'A২৩-এর সংশোধন-পরীক্ষা';
$ctlSend = apiPost("$BASE/api/messages_send.php",
    ['conversation_id' => $group, 'client_msg_id' => uuid(), 'body' => $ctlTxt . ' (আগে)'], $aTok);
$ctlSeq = (int)($ctlSend['json']['seq'] ?? 0);
apiPost("$BASE/api/messages_edit.php",
    ['conversation_id' => $group, 'seq' => $ctlSeq, 'body' => $ctlTxt . ' (পরে)'], $aTok);
$thrEd = json_decode(req("$AJAX?action=thread&conv=" . rawurlencode($group) . '&after=0', null, $jarA)['body'], true);
$edRow = null;
foreach (($thrEd['messages'] ?? []) as $rw) {
    if ((int)($rw['seq'] ?? 0) === $ctlSeq) { $edRow = $rw; }
}
$gate('A23', 'API থ্রেড: সংশোধিত বার্তায় edited=true + নতুন লেখা',
    $ctlSeq > 0 && $edRow !== null && ($edRow['edited'] ?? null) === true
      && strpos((string)($edRow['body'] ?? ''), '(পরে)') !== false,
    'seq=' . $ctlSeq . ' edited=' . var_export($edRow['edited'] ?? null, true) .
    ' body=' . mb_substr((string)($edRow['body'] ?? ''), -8));

$pageEd = req("$BASE/admin/messages.php?conv=" . rawurlencode($group), null, $jarA);
$gate('A24', 'প্যানেলের থ্রেডে «সংশোধিত» ব্যাজ ও data-edited দেখায়',
    $pageEd['code'] === 200 && strpos($pageEd['body'], 'সংশোধিত') !== false
      && strpos($pageEd['body'], 'data-edited="1"') !== false,
    'HTTP ' . $pageEd['code'] . ' ব্যাজ=' . var_export(strpos($pageEd['body'], 'সংশোধিত') !== false, true));

// 🔒 N-১৩ এডিটের পরও অটুট: নিজের ১-to-১ বার্তা সংশোধন করলেও প্যানেল/API-তে
// লেখা আসে না (body কুয়েরিতেই NULL)।
apiPost("$BASE/api/messages_edit.php",
    ['conversation_id' => $direct, 'seq' => 1, 'body' => 'এডিটের পরের ১-to-১ লেখা'], $aTok);
$thrD2 = req("$AJAX?action=thread&conv=" . rawurlencode($direct), null, $jarA);
$pageD2 = req("$BASE/admin/messages.php?conv=" . rawurlencode($direct), null, $jarA);
$gate('A25', 'N-১৩ এডিটের পরও অক্ষুণ্ণ (API ও পাতা — দুতেই ১-to-১ লেখা নেই)',
    ($thrD2['code'] === 200) && ($pageD2['code'] === 200)
      && strpos($thrD2['body'], 'এডিটের পরের') === false
      && strpos($pageD2['body'], 'এডিটের পরের') === false
      && strpos($thrD2['body'], $DIRECT_MARKER) === false
      && json_decode($thrD2['body'], true)['privacy'] === 'metadata_only',
    'api_leak=' . var_export(strpos($thrD2['body'], 'এডিটের পরের') !== false, true) .
    ' page_leak=' . var_export(strpos($pageD2['body'], 'এডিটের পরের') !== false, true));

// ---------------------------------------------------------------------------
// A26–A29: লাইভ ডেল্টায় **ইন-প্লেস** বদল (সংশোধন/রি-কল) — টাস্ক #৭১
// আগের সমস্যা: `thread` শুধু `seq > after` ফেরাত, অথচ এডিট/রি-কলে `seq` বাড়ে
// না → খোলা প্যানেল-থ্রেডে ট্যাগ/লেখা রিলোড ছাড়া বদলাত না।
// ---------------------------------------------------------------------------
$liveTxt = 'A২৬ লাইভ-ডেল্টা';
$lSend = apiPost("$BASE/api/messages_send.php",
    ['conversation_id' => $group, 'client_msg_id' => uuid(), 'body' => $liveTxt . ' (মূল)'], $aTok);
$lSeq = (int)($lSend['json']['seq'] ?? 0);
apiPost("$BASE/api/messages_edit.php",
    ['conversation_id' => $group, 'seq' => $lSeq, 'body' => $liveTxt . ' (সংশোধিত)'], $aTok);
$lj = json_decode(req("$AJAX?action=thread&conv=" . rawurlencode($group)
    . '&after=' . $lSeq . '&since_evt=0', null, $jarA)['body'], true);
$lch = null;
foreach ((array)($lj['changes'] ?? []) as $c) {
    if ((int)($c['seq'] ?? 0) === $lSeq) { $lch = $c; }
}
$gate('A26', 'লাইভ ডেল্টা: seq না-বাড়লেও সংশোধন changes[]-এ (নতুন লেখাসহ)',
    $lSeq > 0 && is_array($lch) && ($lch['type'] ?? '') === 'edited'
      && strpos((string)($lch['body'] ?? ''), '(সংশোধিত)') !== false
      && count((array)($lj['messages'] ?? [])) === 0
      && (int)($lj['max_evt'] ?? 0) > 0,
    'seq=' . $lSeq . ' changes=' . count((array)($lj['changes'] ?? []))
    . ' messages=' . count((array)($lj['messages'] ?? []))
    . ' max_evt=' . (int)($lj['max_evt'] ?? 0));

// রি-কল (everyone): কার্সর এগোনো-পরে শুধু এই ইভেন্টটাই ফিরবে
$lDelRaw = req("$AJAX?action=thread&conv=" . rawurlencode($group)
    . '&after=' . $lSeq . '&since_evt=' . (int)($lj['max_evt'] ?? 0), null, $jarA);
apiPost("$BASE/api/messages_delete.php",
    ['conversation_id' => $group, 'seq' => $lSeq, 'mode' => 'everyone'], $aTok);
$afterDel = json_decode(req("$AJAX?action=thread&conv=" . rawurlencode($group)
    . '&after=' . $lSeq . '&since_evt=' . (int)($lj['max_evt'] ?? 0), null, $jarA)['body'], true);
$dch = null;
foreach ((array)($afterDel['changes'] ?? []) as $c) {
    if ((int)($c['seq'] ?? 0) === $lSeq && ($c['type'] ?? '') === 'deleted') { $dch = $c; }
}
$fullAfter = json_decode(req("$AJAX?action=thread&conv=" . rawurlencode($group)
    . '&after=0', null, $jarA)['body'], true);
$softRow = null;
foreach ((array)($fullAfter['messages'] ?? []) as $rw) {
    if ((int)($rw['seq'] ?? 0) === $lSeq) { $softRow = $rw; }
}
$gate('A27', 'লাইভ ডেল্টা: রি-কল changes[]-এ deleted, সফট-সারি অক্ষত (row মুছে না)',
    is_array($dch) && ($dch['deleted'] ?? null) === true
      && is_array($softRow) && ($softRow['deleted'] ?? null) === true,
    'changes=' . count((array)($afterDel['changes'] ?? []))
    . ' সারি-অবস্থান=' . var_export(is_array($softRow), true)
    . ' deleted=' . var_export($softRow['deleted'] ?? null, true));

// 🔒 N-১৩: changes[]-ও লেখা ফেরাতে পারবে না — direct-এ body NULL/অনুপস্থিত
apiPost("$BASE/api/messages_edit.php",
    ['conversation_id' => $direct, 'seq' => 1, 'body' => 'লাইভ-ডেল্টার ১-to-১ লেখা'], $aTok);
$ldRaw = req("$AJAX?action=thread&conv=" . rawurlencode($direct)
    . '&after=0&since_evt=0', null, $jarA);
$ldj = json_decode($ldRaw['body'], true);
$bodyLeak = false;
foreach ((array)($ldj['changes'] ?? []) as $c) {
    if (array_key_exists('body', (array)$c) && (string)$c['body'] !== '') { $bodyLeak = true; }
}
$gate('A28', 'N-১৩ ডেল্টাতেই অক্ষুণ্ণ: direct changes[]-তে লেখা নেই',
    ($ldj['privacy'] ?? '') === 'metadata_only' && !$bodyLeak
      && strpos($ldRaw['body'], 'লাইভ-ডেল্টার') === false,
    'privacy=' . ($ldj['privacy'] ?? '-') . ' changes=' . count((array)($ldj['changes'] ?? []))
    . ' leak=' . var_export($bodyLeak, true));

$admJs = req("$BASE/admin/assets/messages_admin.js");
$gate('A29', 'লাইভ লেয়ার ডেল্টা-কার্সর খরচ করে (since_evt + applyChanges সার্ভ হয়)',
    $admJs['code'] === 200 && strpos($admJs['body'], 'since_evt') !== false
      && strpos($admJs['body'], 'applyChanges') !== false,
    'HTTP ' . $admJs['code'] . ' since_evt='
    . var_export(strpos($admJs['body'], 'since_evt') !== false, true)
    . ' applyChanges=' . var_export(strpos($admJs['body'], 'applyChanges') !== false, true));

// দুই পাতাতেই নতুন শেয়ার্ড লেয়ার + লাইভ পল যুক্ত — সেটি সার্ভ হচ্ছে কি না
$msgPage = req("$BASE/admin/messages.php", null, $jarA);
$callPage = req("$BASE/admin/call.php", null, $jarA);
$gate('A19', 'দুই পাতাতেই comm.css + লাইভ API ওয়্যারড (ডিজাইন/ডায়নামিক লেয়ার)',
    strpos($msgPage['body'], 'assets/comm.css') !== false
      && strpos($msgPage['body'], 'comm_ajax.php') !== false
      && strpos($callPage['body'], 'assets/comm.css') !== false
      && strpos($callPage['body'], 'comm_ajax.php') !== false,
    'messages=' . var_export(strpos($msgPage['body'], 'assets/comm.css') !== false, true) .
    ' call=' . var_export(strpos($callPage['body'], 'assets/comm.css') !== false, true));

$css = req("$BASE/admin/assets/comm.css");
$gate('A20', 'assets/comm.css সার্ভ হয় (ফাঁকা নয়, কম্পোনেন্ট ক্লাসসহ)',
    $css['code'] === 200 && strlen($css['body']) > 1200
      && strpos($css['body'], 'comm-wrap') !== false,
    'HTTP ' . $css['code'] . ' bytes=' . strlen($css['body']));

// chat_files.php-ও লাইভ-প্যানেল: একই পাতা `?format=json`-এ শুধু-পড়া JSON দেয়।
// ⚠️ আগে এখানে `per=5` পাঠিয়ে `count(rows) <= 5` দাবি করা হত। পাতাটি `per`
// হোয়াইটলিস্ট [20,50,100] মেনে চলে, তাই ৫ চাইলে ২০-ই হয় (`chat_files.php:34,51`) —
// ৬ষ্ঠ অ্যাটাচমেন্ট ঢোকার দিন গেট লাল হলো, **কোড-বাগ নয়, গেটের নিজের ভুল দাবি**।
// এখন দাবি সার্ভার-ঘোষিত `per`-এর সঙ্গে মেলে, আর A21b পৃষ্ঠা-গণিত (pages/clamp)
// আলাদা করে মেপে দেখে, যা অ্যাটাচমেন্ট-সংখ্যার ওপর নির্ভর করে না।
$cj = req("$BASE/admin/chat_files.php?format=json&per=20&page=1", null, $jarA);
$cjJ = json_decode((string)$cj['body'], true);
$perEcho = is_array($cjJ) ? (int)($cjJ['per'] ?? 0) : 0;
$totalA  = is_array($cjJ) ? (int)($cjJ['total'] ?? 0) : 0;
$gate('A21', 'chat_files JSON মোড: অ্যাডমিনকে বৈধ JSON (disk/rows/quota) — শুধু পড়া',
    $cj['code'] === 200 && is_array($cjJ) && ($cjJ['ok'] ?? null) === true
      && isset($cjJ['rows'], $cjJ['disk'], $cjJ['quota'])
      && in_array($perEcho, [20, 50, 100], true)
      && count($cjJ['rows']) <= $perEcho
      && $totalA >= count($cjJ['rows']),
    'HTTP ' . $cj['code'] . ' rows=' . (is_array($cjJ) ? count((array)($cjJ['rows'] ?? [])) : 'n/a')
    . ' total=' . $totalA . ' per=' . $perEcho);

// পৃষ্ঠা-গণিত: pages = ceil(total/per) (কমপক্ষে ১), আর চাওয়া page ক্ল্যাম্প হয়
$cjP = req("$BASE/admin/chat_files.php?format=json&per=20&page=2", null, $jarA);
$cjPJ = json_decode((string)$cjP['body'], true);
$wantPages = max(1, (int)ceil($totalA / 20));
$gotPages  = is_array($cjPJ) ? (int)($cjPJ['pages'] ?? -1) : -1;
$gotPage   = is_array($cjPJ) ? (int)($cjPJ['page'] ?? -1) : -1;
$gate('A21b', 'JSON মোডে পৃষ্ঠা-গণিত ঠিক (pages=ceil(total/per), বাউন্ডারির বাইরের '
        . 'page ক্ল্যাম্প হয়, per হোয়াইটলিস্ট)',
    is_array($cjPJ) && ($cjPJ['ok'] ?? null) === true
      && $gotPages === $wantPages && $gotPage === min(2, $wantPages)
      && (int)($cjPJ['per'] ?? 0) === 20,
    'HTTP ' . $cjP['code'] . ' total=' . $totalA . ' pages=' . $gotPages
    . ' (প্রত্যাশিত ' . $wantPages . ') page=' . $gotPage
    . ' (প্রত্যাশিত ' . min(2, $wantPages) . ')');

$cjT = req("$BASE/admin/chat_files.php?format=json", null, $jarT);
$gate('A22', 'শিক্ষক: JSON মোডেও কিছু পায় না (admin-only, N-১৩)',
    strpos($cjT['body'], '"ok":true') === false
      && strpos($cjT['body'], '"rows"') === false
      && stripos($cjT['body'], $DIRECT_MARKER) === false,
    'HTTP ' . $cjT['code'] . ' leak=' . var_export(strpos($cjT['body'], '"rows"') !== false, true));

foreach ([$jarT, $jarA] as $f) { if ($f && is_file($f)) @unlink($f); }

// ---- পরিষ্কার -------------------------------------------------------------
$m->query("DELETE FROM users WHERE email LIKE 'inbox\\_%test@invalid.local'");
$m->query("DELETE FROM login_attempts WHERE email LIKE 'inbox\\_%test@invalid.local'");
$m->query('DELETE c FROM conversations c LEFT JOIN conversation_members x
             ON x.conversation_id = c.id WHERE x.conversation_id IS NULL');
$rest = $m->query('SELECT (SELECT COUNT(*) FROM users) u,
                          (SELECT COUNT(*) FROM conversations) c,
                          (SELECT COUNT(*) FROM messages) msg')->fetch_assoc();
echo "\nCLEANUP users={$rest['u']} conversations={$rest['c']} messages={$rest['msg']}\n";
echo ($fails === 0 ? "ALL_GATES_PASS\n" : "GATE_FAILURES=$fails\n");
exit($fails === 0 ? 0 : 1);
