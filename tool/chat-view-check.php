<?php
/**
 * tool/chat-view-check.php — «লাইভ চ্যাট» পাতার গেট (CV1–CV10, ২০২৬-১১-০৮)।
 *
 * প্রমাণ করে:
 *  CV1 ছাড়া-সেশনে chat.php লগইনে ফেরত পাঠায় (কনটেন্ট ফাঁস নয়)
 *  CV2 শিক্ষক লগইন প্রত্যাখ্যাত (login.php admin-only), কনটেন্ট/টোকেন ফাঁস নেই
 *  CV3 অ্যাডমিন-সেশনে পাতা রেন্ডর + ওয়্যারিং (chat_live.js/rtc.js/CHAT_CFG/মেনু)
 *  CV4 **দুই-দিকের রাউন্ডট্রিপ**: পাতার নিজের টোকেনে অ্যাডমিন→শিক্ষক বার্তা,
 *      শিক্ষকের পুলে প্রাপ্তি, শিক্ষকের উত্তর অ্যাডমিনের পুলে (যে পথ পাতা চালায়)
 *  CV5 সদস্যপদ: অ্যাডমিন অন্যের কথোপকথনে পাঠাতে/পড়তে পারে না (403/খালি পুল)
 *  CV6 **N-১৩ অটুট**: comm_ajax-এ direct body কুয়েরিতেই NULL, বার্তা-লগেও নেই
 *  CV7 ws লাইভ-পুশ: পাতার টোকেনে `ready`+সদস্যপদ, বার্তা এলে `message:new` ফ্রেম
 *  CV8 পড়া-রসিদ: messages_read → ওপাশের conversations_list-এ peer_read বাড়ে
 *  CV9 সংশোধন/রি-কল ইন-প্লেস: লক্ষ্য-পুলে edited/deleted চিহ্ন (লাইভ-লেয়ারের পথ)
 *  CV10 মিরর: সোর্স↔সার্ভড কপি হুবহু (ডিপ্লয়-ড্রিফট ধরে)
 *
 * নেগেটিভ কন্ট্রোল: `--negative` → সার্ভড chat.php-র ওয়্যারিং মুছে দেখায় CV3
 * লাল হয়, ফিরিয়ে আবার সবুজ (ফাইলটি এই গেটের নিজের, অন্যের কাজ নয়)।
 * `--no-ws` → CV7 বাদ (Node বন্ধ থাকলে; ছাপে, নীরবে পাস নয়)।
 *
 * চালালে যা তৈরি হয়: ৩ টেস্ট-ইউজার (cvchat_*test@invalid.local) + ২ conv +
 * কয়েকটি বার্তা; শেষে সব মোছে।
 */
declare(strict_types=1);
$m = new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
$m->set_charset('utf8mb4');
$BASE = 'http://127.0.0.1/Jamiatussunnah_apps';
$NO_WS = in_array('--no-ws', $argv ?? [], true);
$NEG   = in_array('--negative', $argv ?? [], true);
$M1 = 'CV-M1-' . bin2hex(random_bytes(4));
$M2 = 'CV-M2-' . bin2hex(random_bytes(4));
$M3 = 'CV-M3-' . bin2hex(random_bytes(4));
$M4 = 'CV-M4-' . bin2hex(random_bytes(4));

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
function apiReq(string $url, ?array $json, string $token): array {
    $ch = curl_init($url);
    $hdr = ['Authorization: Bearer ' . $token];
    $opts = [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 20];
    if ($json !== null) {
        $hdr[] = 'Content-Type: application/json';
        $opts[CURLOPT_POST] = true;
        $opts[CURLOPT_POSTFIELDS] = json_encode($json, JSON_UNESCAPED_UNICODE);
    }
    $opts[CURLOPT_HTTPHEADER] = $hdr;
    curl_setopt_array($ch, $opts);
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
    echo str_pad($id, 8) . ($ok ? 'PASS ' : 'FAIL ') . str_pad($what, 48) . '| ' . $got . "\n";
    if (!$ok) $fails++;
};

// ---- টেস্ট ইউজার -----------------------------------------------------------
$m->query("DELETE FROM users WHERE email LIKE 'cvchat\\_%test@invalid.local'");
$m->query("DELETE FROM login_attempts WHERE email LIKE 'cvchat\\_%test@invalid.local'");
$mk = function (string $email, string $name, string $role, string $pass) use ($m): string {
    $id = uuid();
    $st = $m->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                       VALUES (?, ?, ?, ?, ?, NOW())');
    $h = password_hash($pass, PASSWORD_DEFAULT);
    $st->bind_param('sssss', $id, $email, $name, $role, $h);
    $st->execute(); $st->close();
    return $id;
};
$tokOf = function (string $uid) use ($m): string {
    $t = 'CVGATE' . substr(bin2hex(random_bytes(14)), 0, 17);
    $st = $m->prepare("INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                       VALUES (?, ?, 'gate-probe', NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))");
    $st->bind_param('ss', $t, $uid);
    $st->execute(); $st->close();
    return $t;
};
$aId  = $mk('cvchat_a_test@invalid.local', 'সিভি-শিক্ষক-আ', 'teacher', 'x');
$bId  = $mk('cvchat_b_test@invalid.local', 'সিভি-শিক্ষক-ব', 'teacher', 'x');
$adId = $mk('cvchat_admin_test@invalid.local', 'সিভি-অ্যাডমিন', 'admin', 'Gate-Pass!2026');
$aTok = $tokOf($aId); $bTok = $tokOf($bId);

$login = function (string $email, string $pass) use ($BASE): array {
    $jar = tempnam(sys_get_temp_dir(), 'cv');
    $lp = req("$BASE/admin/login.php", null, $jar);
    if (!preg_match('/name="csrf" value="([0-9a-f]{64})"/', $lp['body'], $mm)) {
        return [$jar, false];
    }
    req("$BASE/admin/login.php", ['csrf' => $mm[1], 'email' => $email, 'password' => $pass], $jar);
    return [$jar, true];
};

// ---- CV3-এর চেক আলাদা ফাংশনে (নেগেটিভ কন্ট্রোলেও ব্যবহার হয়) ---------------
$checkPage = function (string $jar) use ($BASE): array {
    $p = req("$BASE/admin/chat.php", null, $jar);
    $ok = $p['code'] === 200
        && strpos($p['body'], 'লাইভ চ্যাট') !== false
        && strpos($p['body'], 'assets/chat_live.js') !== false
        && strpos($p['body'], 'assets/rtc.js') !== false
        && strpos($p['body'], 'window.CHAT_CFG') !== false
        && strpos($p['body'], 'href="chat.php"') !== false;
    $cfg = null;
    if (preg_match('/window\.CHAT_CFG = (\{.*?\});/s', $p['body'], $mm)) {
        $cfg = json_decode($mm[1], true);
    }
    return [$ok, 'HTTP ' . $p['code'] . ' cfg=' . ($cfg ? 'yes' : 'no'), $cfg, $p['body']];
};

// ---- নেগেটিভ কন্ট্রোল মোড --------------------------------------------------
if ($NEG) {
    [$jarA, $okA] = $login('cvchat_admin_test@invalid.local', 'Gate-Pass!2026');
    if (!$okA) { echo "NEG_SETUP_FAIL login\n"; exit(1); }
    [$baseOk, $got] = $checkPage($jarA);
    echo 'NEG baseline CV3: ' . ($baseOk ? 'PASS' : 'FAIL') . ' | ' . $got . "\n";
    $served = __DIR__ . '/../admin/chat.php';
    $orig = (string)file_get_contents($served);
    // ওয়্যারিং ভাঙা: chat_live.js স্ক্রিপ্ট ট্যাগ সরানো (পাতা তখন অচল)
    $broken = str_replace('<script src="assets/chat_live.js"></script>', '', $orig);
    file_put_contents($served, $broken);
    [$brokenOk, $gotB] = $checkPage($jarA);
    echo 'NEG sabotaged CV3: ' . ($brokenOk ? 'PASS (BAD — গেট অন্ধ!)' : 'FAIL (প্রত্যাশিত)') . ' | ' . $gotB . "\n";
    file_put_contents($served, $orig);
    [$restOk, $gotR] = $checkPage($jarA);
    echo 'NEG restored CV3: ' . ($restOk ? 'PASS' : 'FAIL') . ' | ' . $gotR . "\n";
    @unlink($jarA);
    $m->query("DELETE FROM users WHERE email LIKE 'cvchat\\_%test@invalid.local'");
    $m->query("DELETE FROM login_attempts WHERE email LIKE 'cvchat\\_%test@invalid.local'");
    $m->query('DELETE c FROM conversations c LEFT JOIN conversation_members x
                 ON x.conversation_id = c.id WHERE x.conversation_id IS NULL');
    $negOk = $baseOk && !$brokenOk && $restOk;
    echo $negOk ? "NEGCTRL_PASS (ভাঙলে লাল, ফিরালে সবুজ)\n" : "NEGCTRL_FAIL\n";
    exit($negOk ? 0 : 1);
}

// ---- CV1: ছাড়া-সেশন ---------------------------------------------------------
$jar0 = tempnam(sys_get_temp_dir(), 'cv');
$anon = req("$BASE/admin/chat.php", null, $jar0);
$gate('CV1', 'ছাড়া-সেশন → লগইন (কনটেন্ট নেই)',
    strpos($anon['body'], 'window.CHAT_CFG') === false
      && strpos($anon['body'], 'name="csrf"') !== false,
    'HTTP ' . $anon['code'] . ' login_form=' . var_export(strpos($anon['body'], 'name="csrf"') !== false, true));
@unlink($jar0);

// ---- CV2: শিক্ষক-সেশন -------------------------------------------------------
// ⚠️ login.php নিজেই non-admin লগইন ফেরত দেয় (সেশন তৈরি হয় না) — তাই ৪০৩
// প্রত্যাশা করা ভুল হত (০৮/Nov মাপা: লগইন-প্রচেষ্টার পর পাতা লগইন-ফর্মেই
// ফেরে, HTTP 200)। আসল দাবি দুটি: লগইন প্রত্যাখ্যাত + কনটেন্ট/টোকেন ফাঁস নেই।
[$jarT, $okT] = $login('cvchat_a_test@invalid.local', 'x');
$tLogin = req("$BASE/admin/index.php", null, $jarT);
$tPage = req("$BASE/admin/chat.php", null, $jarT);
$gate('CV2', 'শিক্ষক: লগইন প্রত্যাখ্যাত, কনটেন্ট/টোকেন ফাঁস নেই',
    strpos($tLogin['body'], 'name="csrf"') !== false          // সেশন নেই → লগইন ফর্ম
      && strpos($tPage['body'], 'window.CHAT_CFG') === false
      && strpos($tPage['body'], 'assets/chat_live.js') === false,
    'HTTP ' . $tPage['code'] . ' login_form=' . var_export(strpos($tLogin['body'], 'name="csrf"') !== false, true));

// ---- CV3: অ্যাডমিন-সেশন + ওয়্যারিং ------------------------------------------
[$jarA, $okA] = $login('cvchat_admin_test@invalid.local', 'Gate-Pass!2026');
[$pageOk, $pageGot, $cfg, $pageBody] = $checkPage($jarA);
$gate('CV3', 'অ্যাডমিন: পাতা + ওয়্যারিং (js/rtc/CFG/মেনু)', $pageOk && $okA, $pageGot);
$adTok = is_array($cfg) ? (string)($cfg['token'] ?? '') : '';
if ($adTok === '') {
    echo "SETUP_FAIL: CHAT_CFG টোকেন পাওয়া যায়নি — বাকি গেট অর্থহীন\n";
    echo "GATE_FAILURES=" . ($fails + 1) . "\n";
    exit(1);
}

// ---- CV4: দুই-দিকের রাউন্ডট্রিপ (পাতার নিজের টোকেন) -------------------------
$open = apiReq("$BASE/api/conversations_open.php", ['peer_user_id' => $aId], $adTok);
$conv = $open['json']['conversation']['id'] ?? '';
$gate('CV4a', 'অ্যাডমিন→শিক্ষক direct খোলা (পাতার টোকেনে)', $conv !== '', 'conv=' . substr($conv, 0, 8));
$s1 = apiReq("$BASE/api/messages_send.php",
    ['conversation_id' => $conv, 'client_msg_id' => uuid(), 'body' => $M1], $adTok);
$seq1 = (int)($s1['json']['seq'] ?? 0);
$pA = apiReq("$BASE/api/messages_pull.php?after_id=0&conversation_id=" . $conv, null, $aTok);
$gotM1 = false;
foreach (($pA['json']['messages'] ?? []) as $mm) {
    if (($mm['body'] ?? '') === $M1 && ($mm['author'] ?? '') === $adId) $gotM1 = true;
}
$gate('CV4b', 'শিক্ষকের পুলে অ্যাডমিনের বার্তা (লাইভ-পথ)', $seq1 > 0 && $gotM1,
    'seq=' . $seq1 . ' received=' . var_export($gotM1, true));
$s2 = apiReq("$BASE/api/messages_send.php",
    ['conversation_id' => $conv, 'client_msg_id' => uuid(), 'body' => $M2], $aTok);
$seq2 = (int)($s2['json']['seq'] ?? 0);
$pAd = apiReq("$BASE/api/messages_pull.php?after_id=0&conversation_id=" . $conv, null, $adTok);
$gotM2 = false;
foreach (($pAd['json']['messages'] ?? []) as $mm) {
    if (($mm['body'] ?? '') === $M2 && ($mm['author'] ?? '') === $aId) $gotM2 = true;
}
$gate('CV4c', 'অ্যাডমিনের পুলে শিক্ষকের উত্তর (দুই-দিক)', $seq2 > 0 && $gotM2,
    'seq=' . $seq2 . ' received=' . var_export($gotM2, true));

// ---- CV5: সদস্যপদ — অন্যের থ্রেডে অ্যাডমিনের প্রবেশ নেই ---------------------
$openAB = apiReq("$BASE/api/conversations_open.php", ['peer_user_id' => $bId], $aTok);
$convAB = $openAB['json']['conversation']['id'] ?? '';
apiReq("$BASE/api/messages_send.php",
    ['conversation_id' => $convAB, 'client_msg_id' => uuid(), 'body' => $M3], $aTok);
$badSend = apiReq("$BASE/api/messages_send.php",
    ['conversation_id' => $convAB, 'client_msg_id' => uuid(), 'body' => 'ঢোকার চেষ্টা'], $adTok);
$badPull = apiReq("$BASE/api/messages_pull.php?after_id=0&conversation_id=" . $convAB, null, $adTok);
$leak = false;
foreach (($badPull['json']['messages'] ?? []) as $mm) {
    if (($mm['body'] ?? '') === $M3) $leak = true;
}
$gate('CV5', 'সদস্যপদ: অসদস্য-থ্রেডে send=403, pull খালি',
    $badSend['code'] === 403 && ($badSend['json']['error'] ?? '') === 'NOT_MEMBER'
      && !$leak && count($badPull['json']['messages'] ?? []) === 0,
    'send=' . $badSend['code'] . ' pull_rows=' . count($badPull['json']['messages'] ?? []));

// ---- CV6: N-১৩ অটুট (নজরদারি-পথে direct body নেই) ---------------------------
$comm = req("$BASE/admin/comm_ajax.php?action=thread&conv=" . rawurlencode($convAB), null, $jarA);
$cj = json_decode($comm['body'], true);
$bodyNull = true; $hasMarker = false;
foreach (($cj['messages'] ?? []) as $mm) {
    if (($mm['body'] ?? null) !== null) $bodyNull = false;
}
$hasMarker = strpos($comm['body'], $M3) !== false;
$logPage = req("$BASE/admin/messages.php?conv=" . rawurlencode($convAB), null, $jarA);
$gate('CV6', 'N-১৩: comm_ajax/বার্তা-লগে direct body নেই',
    ($cj['privacy'] ?? '') === 'metadata_only' && $bodyNull && !$hasMarker
      && strpos($logPage['body'], $M3) === false,
    'privacy=' . ($cj['privacy'] ?? '?') . ' body_null=' . var_export($bodyNull, true)
      . ' marker=' . var_export($hasMarker, true));

// ---- CV7: ws লাইভ-পুশ (পাতার টোকেনে ready + message:new) --------------------
if ($NO_WS) {
    echo "CV7     SKIP ws লাইভ-পুশ (--no-ws; Node বন্ধ)\n";
} else {
    [$fp, $err] = wsOpen('127.0.0.1', 8090, $adTok);
    if (!$fp) {
        $gate('CV7', 'ws: ready + message:new ফ্রেম', false, 'connect: ' . $err);
    } else {
        $ready = null; $deadline = microtime(true) + 6.0;
        while (microtime(true) < $deadline) {
            $f = wsRead($fp, 2.0);
            if ($f === null) break;
            if (($f['type'] ?? '') === 'ready') { $ready = $f; break; }
        }
        $convListed = $ready && in_array($conv, $ready['conversations'] ?? [], true);
        // শিক্ষক এখন বার্তা পাঠাবে → অ্যাডমিন-সকেটে message:new আসা উচিত
        $s4 = apiReq("$BASE/api/messages_send.php",
            ['conversation_id' => $conv, 'client_msg_id' => uuid(), 'body' => $M4], $aTok);
        $seq4 = (int)($s4['json']['seq'] ?? 0);
        $push = null; $deadline = microtime(true) + 8.0;
        while (microtime(true) < $deadline) {
            $f = wsRead($fp, 2.0);
            if ($f === null) continue;
            if (($f['type'] ?? '') === 'message:new'
                && ($f['conv'] ?? '') === $conv && (int)($f['seq'] ?? 0) === $seq4) {
                $push = $f; break;
            }
        }
        fclose($fp);
        $gate('CV7', 'ws: ready(সদস্যপদ) + message:new লাইভ',
            $convListed && $push !== null && $seq4 > 0,
            'ready_conv=' . var_export((bool)$convListed, true)
              . ' push=' . var_export($push !== null, true) . ' seq=' . $seq4);
    }
}

// ---- CV8: পড়া-রসিদ ----------------------------------------------------------
$rd = apiReq("$BASE/api/messages_read.php", ['conversation_id' => $conv, 'read_seq' => $seq2], $adTok);
$listA = apiReq("$BASE/api/conversations_list.php", null, $aTok);
$peerRead = 0;
foreach (($listA['json']['conversations'] ?? []) as $c) {
    if (($c['id'] ?? '') === $conv) $peerRead = (int)($c['peer_read'] ?? 0);
}
$gate('CV8', 'পড়া-রসিদ: ওপাশের তালিকায় peer_read বাড়ে',
    ($rd['json']['ok'] ?? false) === true && $peerRead >= $seq2,
    'stored=' . ($rd['json']['read_seq'] ?? '?') . ' peer_read=' . $peerRead . ' want>=' . $seq2);

// ---- CV9: সংশোধন/রি-কল ইন-প্লেস (লাইভ-লেয়ারের লক্ষ্য-পুল) -------------------
$editedBody = $M1 . '-EDITED';
$ed = apiReq("$BASE/api/messages_edit.php",
    ['conversation_id' => $conv, 'seq' => $seq1, 'body' => $editedBody], $adTok);
$tp1 = apiReq("$BASE/api/messages_pull.php?conversation_id=" . $conv . '&seqs=' . $seq1, null, $aTok);
$editSeen = false;
foreach (($tp1['json']['messages'] ?? []) as $mm) {
    if (($mm['seq'] ?? 0) === $seq1 && ($mm['body'] ?? '') === $editedBody && !empty($mm['edited'])) $editSeen = true;
}
$del = apiReq("$BASE/api/messages_delete.php",
    ['conversation_id' => $conv, 'seq' => $seq1, 'mode' => 'everyone'], $adTok);
$tp2 = apiReq("$BASE/api/messages_pull.php?conversation_id=" . $conv . '&seqs=' . $seq1, null, $aTok);
$delSeen = false;
foreach (($tp2['json']['messages'] ?? []) as $mm) {
    if (($mm['seq'] ?? 0) === $seq1 && !empty($mm['deleted'])) $delSeen = true;
}
$gate('CV9', 'সংশোধন/রি-কল লক্ষ্য-পুলে চিহ্নসহ ফেরে',
    ($ed['json']['ok'] ?? false) === true && $editSeen
      && ($del['json']['ok'] ?? false) === true && $delSeen,
    'edited=' . var_export($editSeen, true) . ' deleted=' . var_export($delSeen, true));

// ---- CV10: মিরর-অখণ্ডতা ------------------------------------------------------
$root = realpath(__DIR__ . '/..');
$pairs = [
    ['server/admin/chat.php', 'admin/chat.php'],
    ['server/admin/assets/chat_live.js', 'admin/assets/chat_live.js'],
    ['server/admin/_layout.php', 'admin/_layout.php'],
];
$same = true; $detail = [];
foreach ($pairs as [$src, $dst]) {
    $a = $root . '/' . $src; $b = $root . '/' . $dst;
    $eq = is_file($a) && is_file($b) && sha1_file($a) === sha1_file($b);
    if (!$eq) $same = false;
    $detail[] = basename($src) . '=' . ($eq ? 'same' : 'DRIFT');
}
$gate('CV10', 'মিরর: সোর্স↔সার্ভড হুবহু', $same, implode(' ', $detail));

// ---- পরিষ্কার ---------------------------------------------------------------
foreach ([$jarT, $jarA] as $f) { if ($f && is_file($f)) @unlink($f); }
$m->query("DELETE FROM users WHERE email LIKE 'cvchat\\_%test@invalid.local'");
$m->query("DELETE FROM login_attempts WHERE email LIKE 'cvchat\\_%test@invalid.local'");
$m->query('DELETE c FROM conversations c LEFT JOIN conversation_members x
             ON x.conversation_id = c.id WHERE x.conversation_id IS NULL');
$rest = $m->query('SELECT (SELECT COUNT(*) FROM users) u,
                          (SELECT COUNT(*) FROM conversations) c,
                          (SELECT COUNT(*) FROM messages) msg')->fetch_assoc();
echo "\nCLEANUP users={$rest['u']} conversations={$rest['c']} messages={$rest['msg']}\n";
echo ($fails === 0 ? "ALL_GATES_PASS\n" : "GATE_FAILURES=$fails\n");
exit($fails === 0 ? 0 : 1);

// --------------------------------------------------------------- ws হেল্পার ----
/** কাঁচা WebSocket ক্লায়েন্ট (গেটের নিজের — সার্ভার ফ্রেম আনমাস্কড TEXT পাঠায়)। */
function wsOpen(string $host, int $port, string $token): array {
    $fp = @stream_socket_client("tcp://$host:$port", $errno, $errstr, 5);
    if (!$fp) return [null, "connect: $errstr"];
    stream_set_timeout($fp, 5);
    $key = base64_encode(random_bytes(16));
    $req = "GET / HTTP/1.1\r\nHost: $host:$port\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
         . "Sec-WebSocket-Key: $key\r\nSec-WebSocket-Version: 13\r\nOrigin: http://127.0.0.1\r\n\r\n";
    fwrite($fp, $req);
    $hdr = '';
    while (($line = fgets($fp)) !== false) {
        $hdr .= $line;
        if ($line === "\r\n") break;
    }
    if (strpos($hdr, '101') === false) {
        fclose($fp);
        return [null, 'handshake: ' . trim(substr($hdr, 0, 60))];
    }
    wsWrite($fp, json_encode(['type' => 'auth', 'token' => $token]));
    return [$fp, ''];
}
function wsWrite($fp, string $text): void {
    $len = strlen($text);
    $frame = chr(0x81);
    $mask = random_bytes(4);
    if ($len < 126) $frame .= chr(0x80 | $len);
    elseif ($len < 65536) $frame .= chr(0x80 | 126) . pack('n', $len);
    else $frame .= chr(0x80 | 127) . pack('J', $len);
    $frame .= $mask;
    for ($i = 0; $i < $len; $i++) $frame .= $text[$i] ^ $mask[$i % 4];
    fwrite($fp, $frame);
}
function wsRead($fp, float $timeout = 5.0): ?array {
    $r = [$fp]; $w = null; $e = null;
    $sec = (int)$timeout; $usec = (int)(($timeout - $sec) * 1e6);
    if (stream_select($r, $w, $e, $sec, $usec) < 1) return null;
    $b = function (int $n) use ($fp): ?string {
        $out = '';
        while (strlen($out) < $n) {
            $c = fread($fp, $n - strlen($out));
            if ($c === false || $c === '') return null;
            $out .= $c;
        }
        return $out;
    };
    $h = $b(2); if ($h === null) return null;
    $op = ord($h[0]) & 0x0f;
    $masked = (ord($h[1]) & 0x80) !== 0;
    $len = ord($h[1]) & 0x7f;
    if ($len === 126) { $x = $b(2); if ($x === null) return null; $len = unpack('n', $x)[1]; }
    elseif ($len === 127) { $x = $b(8); if ($x === null) return null; $len = unpack('J', $x)[1]; }
    $maskKey = $masked ? $b(4) : '';
    $data = $len > 0 ? $b($len) : '';
    if ($data === null) return null;
    if ($masked) { for ($i = 0; $i < $len; $i++) $data[$i] = $data[$i] ^ $maskKey[$i % 4]; }
    if ($op === 0x9) { // PING → PONG (সার্ভারের লাইভনেস-প্রোব)
        $pong = chr(0x8A) . chr(0x80 | strlen($data)) . random_bytes(4);
        $mk = substr($pong, 2, 4);
        for ($i = 0; $i < strlen($data); $i++) $pong .= $data[$i] ^ $mk[$i % 4];
        fwrite($fp, $pong);
        return wsRead($fp, $timeout);
    }
    if ($op !== 0x1) return ['type' => '(op' . $op . ')'];
    $j = json_decode($data, true);
    return is_array($j) ? $j : ['type' => '(badjson)'];
}