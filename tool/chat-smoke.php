<?php
/**
 * tool/chat-smoke.php — P১ চ্যাট API-র লাইভ গেট-সি (চেক T-১/T-২/T-৫ + N-৯)।
 *
 * চলবে এভাবে:  php tool/chat-test-users.php   (test ইউজার)
 *               php tool/chat-smoke.php        (গেট চালানো)
 *               php tool/chat-test-users.php --cleanup
 *
 * প্রতিটি গেট ASCII-আউটপুটে PASS/FAIL ছাপে; শেষ লাইনে FAIL গুণে দেয়।
 */
$base = 'http://localhost/Jamiatussunnah_apps/api';
$m = new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
$m->set_charset('utf8mb4');

function tok(mysqli $m, string $email): array {
    $st = $m->prepare("SELECT u.id, t.token FROM users u JOIN auth_tokens t ON t.user_id=u.id
                        WHERE u.email = ? ORDER BY t.created_at DESC LIMIT 1");
    $st->bind_param('s', $email);
    $st->execute();
    $r = $st->get_result()->fetch_assoc();
    return $r ? [$r['id'], $r['token']] : ['', ''];
}
function call(string $method, string $url, array $headers, $json = null): array {
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT        => 15,
        CURLOPT_HTTPHEADER     => $headers,
    ]);
    if ($method === 'POST') {
        curl_setopt($ch, CURLOPT_POST, true);
        if ($json !== null) {
            curl_setopt($ch, CURLOPT_POSTFIELDS, json_encode($json, JSON_UNESCAPED_UNICODE));
        }
    }
    $body = curl_exec($ch);
    $code = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $err  = curl_error($ch);
    curl_close($ch);
    $dec = json_decode((string)$body, true);
    return ['code' => $code, 'json' => is_array($dec) ? $dec : null, 'raw' => $body, 'err' => $err];
}
function hdr(string $token = ''): array {
    $h = ['Accept: application/json', 'Content-Type: application/json; charset=utf-8'];
    if ($token !== '') $h[] = 'Authorization: Bearer ' . $token;
    return $h;
}

$fails = 0;
function gate(string $id, string $what, bool $ok, string $got): void {
    global $fails;
    echo str_pad($id, 7) . ($ok ? 'PASS ' : 'FAIL ') . str_pad($what, 46) . ' | ' . $got . "\n";
    if (!$ok) $fails++;
}

[$aId, $aTok] = tok($m, 'chat_a_test@invalid.local');
[$bId, $bTok] = tok($m, 'chat_b_test@invalid.local');
[$cId, $cTok] = tok($m, 'chat_c_test@invalid.local');
if ($aId === '' || $bId === '' || $cId === '') {
    echo "GATE0   FAIL প্রথমে test ইউজার বানাতে হবে (A/B/C)\n";
    exit(1);
}

// T0 — সার্ভার ধরা পড়েছে?
$r = call('GET', "$base/ping.php", hdr());
gate('T0', 'ping.php 200', $r['code'] === 200, 'HTTP ' . $r['code'] . ($r['err'] ? ' ' . $r['err'] : ''));
if ($r['code'] !== 200) { echo "সার্ভার/পাথ ঠিক নয় — পরের গেটগুলো অর্থহীন\n"; exit(1); }

// T5.1 — টোকেন ছাড়া 401 (খালি 200 নয়)
$r = call('GET', "$base/conversations_list.php", hdr());
gate('T5.1', 'no-token list -> 401 NO_TOKEN', $r['code'] === 401 && ($r['json']['error'] ?? '') === 'NO_TOKEN',
     'HTTP ' . $r['code'] . ' err=' . ($r['json']['error'] ?? 'null'));

// T1.1 — direct conv খোলা
$r = call('POST', "$base/conversations_open.php", hdr($aTok), ['peer_user_id' => $bId]);
$conv = $r['json']['conversation']['id'] ?? '';
gate('T1.1', 'open direct conv', $r['code'] === 200 && $conv !== '', 'conv=' . $conv);

// T1.2 — জোড়া নর্মালাইজেশন: B থেকে খুললেও একই conv
$r2 = call('POST', "$base/conversations_open.php", hdr($bTok), ['peer_user_id' => $aId]);
gate('T1.2', 'same pair -> same conv (uq_conv_pair)',
     ($r2['json']['conversation']['id'] ?? '') === $conv,
     'conv=' . ($r2['json']['conversation']['id'] ?? '-'));

// T1.3 — নিজের সাথে খোলা যায় না
$r = call('POST', "$base/conversations_open.php", hdr($aTok), ['peer_user_id' => $aId]);
gate('T1.3', 'self chat -> 400 SELF_CHAT', $r['code'] === 400 && ($r['json']['error'] ?? '') === 'SELF_CHAT',
     'HTTP ' . $r['code'] . ' err=' . ($r['json']['error'] ?? '-'));

$uuid = function (): string {
    $h = bin2hex(random_bytes(16));
    return sprintf('%s-%s-%s-%s-%s', substr($h,0,8), substr($h,8,4), substr($h,12,4),
                   substr($h,16,4), substr($h,20,12));
};

// T-১ — seq ক্রমধারা: ৩টা বার্তা পাঠিয়ে 1,2,3 (বা prev+1) ক্রমে আসে কি না দেখা
$seqs = [];
$cid1 = $uuid();
foreach ([['hello-1', $cid1], ['hello-2', $uuid()], ['hello-3', $uuid()]] as $x) {
    $rr = call('POST', "$base/messages_send.php", hdr($aTok),
        ['conversation_id' => $conv, 'client_msg_id' => $x[1], 'body' => $x[0]]);
    $seqs[] = $rr['json']['seq'] ?? -1;
}
$mono = true;
for ($i = 1; $i < count($seqs); $i++) {
    if ($seqs[$i] !== $seqs[$i-1] + 1) $mono = false;
}
gate('T1.4', 'seq monotonic +1 (3 sends)', $mono, implode(',', $seqs));

// T-২ — একই client_msg_id আবার → deduped, নতুন seq নয়
$r = call('POST', "$base/messages_send.php", hdr($aTok),
    ['conversation_id' => $conv, 'client_msg_id' => $cid1, 'body' => 'hello-1']);
gate('T2', 'retry same client_msg_id -> deduped, seq unchanged',
     ($r['json']['deduped'] ?? false) === true && ($r['json']['seq'] ?? -1) === $seqs[0],
     'seq=' . ($r['json']['seq'] ?? '-') . ' deduped=' . var_export($r['json']['deduped'] ?? null, true));

// DB-তে সত্যিই ১ কপি?
$cnt = $m->query("SELECT COUNT(*) c FROM messages WHERE client_msg_id='$cid1'")->fetch_assoc()['c'];
gate('T2.1', 'duplicate stored 0 extra rows', (int)$cnt === 1, "rows=$cnt");

// T5.2 — খালি বার্তা
$r = call('POST', "$base/messages_send.php", hdr($aTok),
    ['conversation_id' => $conv, 'client_msg_id' => $uuid(), 'body' => '   ']);
gate('T5.2', 'empty body -> 400 EMPTY_BODY', $r['code'] === 400 && ($r['json']['error'] ?? '') === 'EMPTY_BODY',
     'HTTP ' . $r['code'] . ' err=' . ($r['json']['error'] ?? '-'));

// T5.3 — ৪,০০০+ অক্ষর
$r = call('POST', "$base/messages_send.php", hdr($aTok),
    ['conversation_id' => $conv, 'client_msg_id' => $uuid(), 'body' => str_repeat('ক', 4001)]);
gate('T5.3', '4001 chars -> 400 TOO_LONG', $r['code'] === 400 && ($r['json']['error'] ?? '') === 'TOO_LONG',
     'HTTP ' . $r['code'] . ' err=' . ($r['json']['error'] ?? '-'));

// T5.4 — non-member pull/সend → 403
$r = call('GET', "$base/messages_pull.php?conversation_id=$conv&since_seq=0", hdr($cTok));
$n = count($r['json']['messages'] ?? []);
gate('T5.4', 'non-member pull -> 0 messages', $r['code'] === 200 && $n === 0, 'HTTP '.$r['code']." got=$n");
$r = call('POST', "$base/messages_send.php", hdr($cTok),
    ['conversation_id' => $conv, 'client_msg_id' => $uuid(), 'body' => 'ঢুকবো']);
gate('T5.5', 'non-member send -> 403 NOT_MEMBER', $r['code'] === 403,
     'HTTP ' . $r['code'] . ' err=' . ($r['json']['error'] ?? '-'));

// B পুল করলে A-র ৩টা বার্তা ক্রমে আসে?
$r = call('GET', "$base/messages_pull.php?since_seq=0", hdr($bTok));
$msgs = $r['json']['messages'] ?? [];
$inConv = array_values(array_filter($msgs, fn($x) => $x['conv'] === $conv));
$gotSeq = array_column($inConv, 'seq');
$sawAll = count(array_intersect([$seqs[0], $seqs[1], $seqs[2]], $gotSeq)) === 3;
$sorted = $gotSeq === (function($g){sort($g);return $g;})($gotSeq);
gate('T1.5', 'peer pull sees 3 messages in order', $sawAll && $sorted,
     'seqs=' . implode(',', array_slice($gotSeq, 0, 6)));

// T-২.৫ — read pointer: আগানো যায়, পেছোনো যায় না
$r = call('POST', "$base/messages_read.php", hdr($bTok), ['conversation_id' => $conv, 'read_seq' => $seqs[2]]);
$okA = ($r['json']['read_seq'] ?? -1) === $seqs[2];
$r = call('POST', "$base/messages_read.php", hdr($bTok), ['conversation_id' => $conv, 'read_seq' => 1]);
$okB = ($r['json']['read_seq'] ?? -1) === $seqs[2];
gate('T2.5', 'read_seq GREATEST (no rewind)', $okA && $okB, 'after-rewind=' . ($r['json']['read_seq'] ?? '-'));

// T-৮ — গ্রুপ: খোলা → বার্তা → সি-কে যোগ → সি আগেরটা দেখবে না (N-৯)
$r = call('POST', "$base/group_create.php", hdr($aTok), ['title' => 'TEST গ্রুপ গেট', 'member_ids' => [$bId]]);
$gc = $r['json']['conversation']['id'] ?? '';
gate('T8.1', 'group_create -> conv id + peers>=2', $gc !== '' && count($r['json']['conversation']['peers'] ?? []) >= 2,
     'group=' . $gc);
$gSeq = -1;
if ($gc !== '') {
    $r = call('POST', "$base/messages_send.php", hdr($aTok),
        ['conversation_id' => $gc, 'client_msg_id' => $uuid(), 'body' => 'যোগ দেওয়ার আগে']);
    $gSeq = $r['json']['seq'] ?? -1;
    $r = call('POST', "$base/group_members.php", hdr($aTok),
        ['conversation_id' => $gc, 'action' => 'add', 'user_id' => $cId]);
    $added = ($r['json']['ok'] ?? false) === true;
    gate('T8.2', 'group_members add C', $added, 'HTTP ' . $r['code']);
    $r = call('GET', "$base/messages_pull.php?conversation_id=$gc&since_seq=0", hdr($cTok));
    $seen = array_column($r['json']['messages'] ?? [], 'seq');
    gate('T8.3', 'N-9: C cannot see pre-join message', !in_array($gSeq, $seen, true),
         'C sees seqs=' . implode(',', $seen));
    $r = call('POST', "$base/messages_send.php", hdr($aTok),
        ['conversation_id' => $gc, 'client_msg_id' => $uuid(), 'body' => 'যোগ দেওয়ার পরে']);
    $gSeq2 = $r['json']['seq'] ?? -1;
    $r = call('GET', "$base/messages_pull.php?conversation_id=$gc&since_seq=0", hdr($cTok));
    $seen = array_column($r['json']['messages'] ?? [], 'seq');
    gate('T8.4', 'C sees post-join message', in_array($gSeq2, $seen, true), 'seqs=' . implode(',', $seen));

    // T-১৮ — owner বের হলে উত্তরাধিকার
    $r = call('POST', "$base/group_members.php", hdr($aTok),
        ['conversation_id' => $gc, 'action' => 'leave']);
    $mm = $r['json']['members'] ?? [];
    $owners = array_values(array_filter($mm, fn($x) => ($x['m_role'] ?? '') === 'owner'));
    gate('T8.5', 'T-18: owner left -> someone promoted', count($owners) === 1 && $owners[0]['id'] !== $aId,
         'owner=' . ($owners[0]['id'] ?? '-'));
}

// T-৬ — বডি raw থাকে (XSS-এস্কেপ আউটপুট-সাইডের কাজ: অ্যাডমিন PHP htmlspecialchars,
// আর অ্যাপ Text() — DB-এ এনকোড করে রাখা হয় না)
$r = call('POST', "$base/messages_send.php", hdr($aTok),
    ['conversation_id' => $conv, 'client_msg_id' => $uuid(), 'body' => '<img src=x onerror=alert(1)>']);
$sx = $r['json']['seq'] ?? -1;
$row = $m->query("SELECT body FROM messages WHERE seq=$sx AND conversation_id='$conv'")->fetch_assoc();
gate('T6', 'body stored raw (escape at output, not in DB)',
     ($row['body'] ?? '') === '<img src=x onerror=alert(1)>', 'stored=' . ($row['body'] ?? '-'));

// T-৯ — conversations_list প্রিভিউ/unread/online দেয়
$r = call('GET', "$base/conversations_list.php", hdr($bTok));
$l = $r['json']['conversations'] ?? [];
$hasPreview = false;
foreach ($l as $c) {
    if ($c['id'] === $conv && !empty($c['preview'])) $hasPreview = true;
}
gate('T9', 'list returns preview for my conv', $hasPreview, 'convs=' . count($l));

echo "\n" . ($fails === 0 ? "ALL_GATES_PASS" : "GATE_FAILURES=$fails") . "\n";
exit($fails === 0 ? 0 : 1);
