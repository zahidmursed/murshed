<?php
/**
 * tool/call-ice-check.php — STUN/TURN ইনজেকশনের গেট (I1–I8, ২০২৬-১১-০৮)।
 *
 * প্রমাণ করে (ইন্টারনেট/শেয়ার্ড-হোস্টিং কলের ভিত্তি):
 *  I1 ছাড়া-টোকেনে call_ice.php → 401 (TURN-ক্রেডেনশিয়াল প্রকাশ্যে নয়)
 *  I2 টোকেনে call_ice.php → ok + ice_servers === সার্ভড config-এর ice_servers()
 *     (LAN-এ দুটোই খালি; config বদলালে endpoint-ও বদলায় — একই সোর্স)
 *  I3 ice_servers() স্যানিটাইজার: STUN/TURN ঠিক শেপে যায়, urls-ছাড়া এন্ট্রি বাদ
 *  I4 call.php অ্যাডমিন-পাতায় `const ICE_SERVERS` + `iceServers: ICE_SERVERS` ইনজেক্ট
 *  I5 chat.php-এর CHAT_CFG-তে `iceServers` কী আছে
 *  I6 সার্ভড rtc.js: cfg.iceServers পড়ে + RTCPeerConnection-এ this.iceServers বসায়
 *  I7 সার্ভড chat_live.js: initCalls-এ CFG.iceServers পাস করে
 *  I8 মিরর: সোর্স↔সার্ভড ৬ ফাইল হুবহু (ডিপ্লয়-ড্রিফট ধরে)
 *
 * নেগেটিভ কন্ট্রোল: `--negative` → সার্ভড rtc.js-এর `this.iceServers` মুছে
 * `iceServers: []` করা হয় → I6 লাল হয়, ফিরিয়ে আবার সবুজ (লাইনটি এই কাজেরই)।
 *
 * চালালে যা তৈরি হয়: ১ টেস্ট-শিক্ষক + ১ টোকেন + অ্যাডমিন লগইন-সেশন; শেষে মোছে।
 */
declare(strict_types=1);
$m = new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
$m->set_charset('utf8mb4');
$BASE = 'http://127.0.0.1/Jamiatussunnah_apps';
$NEG  = in_array('--negative', $argv ?? [], true);
$ROOT = dirname(__DIR__);

function req(string $url, ?array $post = null, ?string $jar = null): array {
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
function apiReq(string $url, string $token): array {
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 20,
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $token],
    ]);
    $b = curl_exec($ch); $c = curl_getinfo($ch, CURLINFO_HTTP_CODE); curl_close($ch);
    return ['code' => $c, 'json' => json_decode((string)$b, true)];
}
$fails = 0;
$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    echo str_pad($id, 8) . ($ok ? 'PASS ' : 'FAIL ') . str_pad($what, 52) . '| ' . $got . "\n";
    if (!$ok) $fails++;
};

// ---- টেস্ট ইউজার + টোকেন ---------------------------------------------------
$m->query("DELETE FROM users WHERE email LIKE 'icegate\\_%test@invalid.local'");
$m->query("DELETE FROM login_attempts WHERE email LIKE 'icegate\\_%test@invalid.local'");
$uid = sprintf('%s-%s-%s-%s-%s', substr($h = bin2hex(random_bytes(20)), 0, 8),
    substr($h, 8, 4), substr($h, 12, 4), substr($h, 16, 4), substr($h, 20, 12));
$st = $m->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                   VALUES (?, ?, ?, ?, ?, NOW())');
$em = 'icegate_t_test@invalid.local'; $nm = 'আইস-গেট-শিক্ষক'; $ro = 'teacher';
$ph = password_hash('x', PASSWORD_DEFAULT);
$st->bind_param('sssss', $uid, $em, $nm, $ro, $ph);
$st->execute(); $st->close();
$tok = 'ICEGATE' . substr(bin2hex(random_bytes(14)), 0, 17);
$st = $m->prepare("INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                   VALUES (?, ?, 'gate-probe', NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))");
$st->bind_param('ss', $tok, $uid);
$st->execute(); $st->close();

// অ্যাডমিন লগইন (I4/I5 পাতা-রেন্ডরের জন্য)
$adminEmail = 'icegate_admin_test@invalid.local';
$st = $m->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                   VALUES (?, ?, ?, ?, ?, NOW())');
$aid = sprintf('%s-%s-%s-%s-%s', substr($h = bin2hex(random_bytes(20)), 0, 8),
    substr($h, 8, 4), substr($h, 12, 4), substr($h, 16, 4), substr($h, 20, 12));
$anm = 'আইস-গেট-অ্যাডমিন'; $aro = 'admin'; $aph = password_hash('Gate-Pass!2026', PASSWORD_DEFAULT);
$st->bind_param('sssss', $aid, $adminEmail, $anm, $aro, $aph);
$st->execute(); $st->close();
$jar = tempnam(sys_get_temp_dir(), 'ice');
$lp = req("$BASE/admin/login.php", null, $jar);
$adminOk = false;
if (preg_match('/name="csrf" value="([0-9a-f]{64})"/', $lp['body'], $mm)) {
    req("$BASE/admin/login.php", ['csrf' => $mm[1], 'email' => $adminEmail, 'password' => 'Gate-Pass!2026'], $jar);
    $adminOk = true;
}

// ---- I6-এর চেক আলাদা ফাংশনে (নেগেটিভ কন্ট্রোলেও ব্যবহার হয়) -----------------
$rtcFile = "$ROOT/admin/assets/rtc.js";
$checkRtc = function () use ($rtcFile): array {
    $js = (string)file_get_contents($rtcFile);
    $reads = strpos($js, 'cfg.iceServers') !== false;
    $uses  = strpos($js, 'iceServers: this.iceServers') !== false;
    return [$reads && $uses, 'reads=' . ($reads ? 'yes' : 'no') . ' uses=' . ($uses ? 'yes' : 'no')];
};

// ---- নেগেটিভ কন্ট্রোল মোড --------------------------------------------------
if ($NEG) {
    [$baseOk, $baseGot] = $checkRtc();
    if (!$baseOk) { echo "NEG_SETUP_FAIL baseline I6 আগে থেকেই লাল ($baseGot)\n"; exit(1); }
    $orig = (string)file_get_contents($rtcFile);
    $sab  = str_replace('iceServers: this.iceServers', 'iceServers: []', $orig);
    file_put_contents($rtcFile, $sab);
    [$negOk, $negGot] = $checkRtc();
    file_put_contents($rtcFile, $orig);   // ফিরিয়ে আনি
    [$restOk] = $checkRtc();
    $pass = (!$negOk && $restOk);
    echo 'NEGCTRL ' . ($pass ? 'PASS ' : 'FAIL ') . "sabotage→I6 লাল=" . ($negOk ? 'no' : 'yes')
        . " restore→সবুজ=" . ($restOk ? 'yes' : 'no') . "\n";
    // ক্লিনআপ
    $m->query("DELETE FROM auth_tokens WHERE user_id IN ('$uid','$aid')");
    $m->query("DELETE FROM users WHERE email LIKE 'icegate\\_%test@invalid.local'");
    echo $pass ? "NEGCTRL_PASS\n" : "NEGCTRL_FAIL\n";
    exit($pass ? 0 : 1);
}

// ---- I1: টোকেন ছাড়া 401 ----------------------------------------------------
$r = apiReq("$BASE/api/call_ice.php", '');
$gate('I1', 'call_ice টোকেন-ছাড়া 401', $r['code'] === 401, 'HTTP ' . $r['code']);

// ---- I2: টোকেনে config-এর মানই ফেরে ----------------------------------------
require_once "$ROOT/api/config.php";   // ice_servers() + ICE_SERVERS (সার্ভড)
$expected = ice_servers();
$r = apiReq("$BASE/api/call_ice.php", $tok);
$got = $r['json']['ice_servers'] ?? null;
$same = is_array($got) && json_encode($got) === json_encode($expected);
$gate('I2', 'call_ice টোকেনে ok + config-সম মান', $r['code'] === 200
    && ($r['json']['ok'] ?? false) === true && $same,
    'HTTP ' . $r['code'] . ' servers=' . count((array)$got) . ' expected=' . count($expected));

// ---- I3: স্যানিটাইজার (STUN/TURN যায়, urls-ছাড়া বাদ) ------------------------
$sample = [
    ['urls' => 'stun:stun.example.org:3478'],
    ['urls' => 'turn:turn.example.org:3478', 'username' => 'u', 'credential' => 'p'],
    ['nourls' => 'bad'],                 // বাদ যাবে
    'not-an-array',                       // বাদ যাবে
];
$clean = ice_servers($sample);
$i3ok = count($clean) === 2
    && $clean[0]['urls'] === 'stun:stun.example.org:3478'
    && $clean[1]['username'] === 'u' && $clean[1]['credential'] === 'p';
$gate('I3', 'ice_servers() স্যানিটাইজার শেপ', $i3ok, 'kept=' . count($clean) . '/2');

// ---- I4: call.php ইনজেকশন --------------------------------------------------
$cp = $adminOk ? req("$BASE/admin/call.php", null, $jar) : ['code' => 0, 'body' => ''];
$i4ok = $cp['code'] === 200
    && strpos($cp['body'], 'const ICE_SERVERS =') !== false
    && strpos($cp['body'], 'iceServers: ICE_SERVERS') !== false;
$gate('I4', 'call.php-এ ICE_SERVERS ইনজেক্ট+পাস', $i4ok, 'HTTP ' . $cp['code']);

// ---- I5: chat.php CHAT_CFG-তে iceServers -----------------------------------
$chp = $adminOk ? req("$BASE/admin/chat.php", null, $jar) : ['code' => 0, 'body' => ''];
$i5ok = $chp['code'] === 200 && strpos($chp['body'], '"iceServers"') !== false;
$gate('I5', 'chat.php CHAT_CFG-তে iceServers', $i5ok, 'HTTP ' . $chp['code']);

// ---- I6: rtc.js পড়ে+ব্যবহার করে -------------------------------------------
[$i6ok, $i6got] = $checkRtc();
$gate('I6', 'rtc.js cfg.iceServers পড়ে+বসায়', $i6ok, $i6got);

// ---- I7: chat_live.js পাস করে ---------------------------------------------
$cl = (string)file_get_contents("$ROOT/admin/assets/chat_live.js");
$i7ok = strpos($cl, 'iceServers: CFG.iceServers') !== false;
$gate('I7', 'chat_live.js CFG.iceServers পাস', $i7ok, $i7ok ? 'yes' : 'no');

// ---- I8: মিরর --------------------------------------------------------------
$pairs = [
    ['api/config.php', 'server/api/config.php'],
    ['api/call_ice.php', 'server/api/call_ice.php'],
    ['admin/call.php', 'server/admin/call.php'],
    ['admin/chat.php', 'server/admin/chat.php'],
    ['admin/assets/rtc.js', 'server/admin/assets/rtc.js'],
    ['admin/assets/chat_live.js', 'server/admin/assets/chat_live.js'],
];
$drift = [];
foreach ($pairs as [$srv, $src]) {
    if (!is_file("$ROOT/$srv") || !is_file("$ROOT/$src")
        || md5_file("$ROOT/$srv") !== md5_file("$ROOT/$src")) $drift[] = $srv;
}
$gate('I8', 'মিরর সোর্স↔সার্ভড (৬ ফাইল)', $drift === [], $drift === [] ? 'সব হুবহু' : 'ড্রিফট: ' . implode(',', $drift));

// ---- ক্লিনআপ --------------------------------------------------------------
$m->query("DELETE FROM auth_tokens WHERE user_id IN ('$uid','$aid')");
$m->query("DELETE FROM users WHERE email LIKE 'icegate\\_%test@invalid.local'");
$m->query("DELETE FROM login_attempts WHERE email LIKE 'icegate\\_%test@invalid.local'");
$left = (int)$m->query("SELECT COUNT(*) c FROM users WHERE email LIKE 'icegate\\_%test@invalid.local'")->fetch_assoc()['c'];
echo 'icegate_বাকি = ' . $left . " (০ প্রত্যাশিত)\n";
if ($left !== 0) $fails++;

echo $fails === 0 ? "CALL_ICE_GATES_PASS\n" : "GATE_FAILURES=$fails\n";
exit($fails === 0 ? 0 : 1);