<?php
/**
 * tool/pull-cursor-check.php — পুল-কার্সরের সত্যতা (টাস্ক #৮০)
 *
 * কেন: `messages_pull.php` একটি **গ্লোবাল** `since_seq` নেয়, অথচ
 * `messages.seq` হলো **প্রতি-কথোপকথনের** ক্রম (`uq_msg_conv_seq`)। ফলে একটি
 * বড়-সeq কথোপকথন থাকলে নতুন/ছোট-সeq কথোপকথনের বার্তা কার্সরের নিচে পড়ে
 * গেলে **চিরকাল বাদ যায়** — ফোনে নোটিফিকেশন/তালিকার প্রিভিউ আসে (সার্ভার-
 * জনিত), কিন্তু থ্রেড খুললে কিছু দেখায় না (লোকাল DB-তে বার্তা আসেনি)।
 *
 * প্রতিকার: `after_id=<messages.id>` (গ্লোবাল monotonic) — পুরোনো `since_seq`
 * পথ পুরোনো APK-দের জন্য অক্ষত।
 *
 * চালালে: php tool/pull-cursor-check.php
 */
declare(strict_types=1);
$m = new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
$m->set_charset('utf8mb4');
$BASE = 'http://127.0.0.1/Jamiatussunnah_apps/api';

$fails = 0;
$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    echo str_pad($id, 6) . ($ok ? 'PASS ' : 'FAIL ') . str_pad($what, 46) . '| ' . $got . "\n";
    if (!$ok) $fails++;
};

function uuid(): string {
    $h = bin2hex(random_bytes(20));
    return sprintf('%s-%s-%s-%s-%s', substr($h, 0, 8), substr($h, 8, 4),
        substr($h, 12, 4), substr($h, 16, 4), substr($h, 20, 12));
}
function post(string $file, array $json, string $token = ''): array {
    $ch = curl_init($GLOBALS['BASE'] . '/' . $file);
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_POST => true,
        CURLOPT_TIMEOUT => 20,
        CURLOPT_HTTPHEADER => ['Content-Type: application/json', 'Authorization: Bearer ' . $token],
        CURLOPT_POSTFIELDS => json_encode($json, JSON_UNESCAPED_UNICODE)]);
    $b = curl_exec($ch); $c = curl_getinfo($ch, CURLINFO_HTTP_CODE); curl_close($ch);
    return ['code' => $c, 'json' => json_decode((string)$b, true)];
}
function getq(string $file, array $params, string $token = ''): array {
    $url = $GLOBALS['BASE'] . '/' . $file . '?' . http_build_query($params);
    $ch = curl_init($url);
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 20,
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $token]]);
    $b = curl_exec($ch); $c = curl_getinfo($ch, CURLINFO_HTTP_CODE); curl_close($ch);
    return ['code' => $c, 'json' => json_decode((string)$b, true)];
}
function makeUser(mysqli $m, string $email, string $name): array {
    $id = uuid();
    $st = $m->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                       VALUES (?, ?, ?, ?, ?, NOW())');
    $hash = password_hash(bin2hex(random_bytes(16)), PASSWORD_DEFAULT);
    $role = 'teacher';
    $st->bind_param('sssss', $id, $email, $name, $role, $hash);
    $st->execute();
    $token = 'TESTPULL' . substr(bin2hex(random_bytes(16)), 0, 22);
    $tk = $m->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                        VALUES (?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))');
    $dev = 'pull-cursor';
    $tk->bind_param('sss', $token, $id, $dev);
    $tk->execute();
    return ['id' => $id, 'token' => $token];
}

$A = makeUser($m, 'pull_a_test@invalid.local', 'PULL-এ');
$B = makeUser($m, 'pull_b_test@invalid.local', 'PULL-বি');
$X = makeUser($m, 'pull_x_test@invalid.local', 'PULL-এক্স');   // সদস্য নয়

// ---- কথোপকথন ১ (A↔B): ৪টি বার্তা → seq 1..4 ----------------------------
$o1 = post('conversations_open.php', ['peer_user_id' => $B['id']], $A['token']);
$conv1 = (string)($o1['json']['conversation']['id'] ?? '');
for ($i = 1; $i <= 4; $i++) {
    post('messages_send.php', ['conversation_id' => $conv1,
        'client_msg_id' => uuid(), 'body' => "কনভ-১ বার্তা $i"], $A['token']);
}

// ---- পুল #১: গ্লোবাল কার্সর শূন্য থেকে ----------------------------------
$p1 = getq('messages_pull.php', ['since_seq' => 0], $A['token']);
$rows1 = (array)($p1['json']['messages'] ?? []);
$maxSeq1 = (int)($p1['json']['max_seq'] ?? 0);
$maxId1 = (int)($p1['json']['max_id'] ?? -1);
$gate('C1', 'সেটআপ + প্রথম পুল (since_seq=0) ৪টি বার্তা', $conv1 !== '' && count($rows1) === 4 && $maxSeq1 === 4,
    'conv=' . substr($conv1, 0, 8) . ' rows=' . count($rows1) . ' max_seq=' . $maxSeq1 . ' max_id=' . $maxId1);

// ---- কথোপকথন ২ (নতুন গ্রুপ): seq আবার ১ থেকে শুরু ---------------------
$g = post('group_create.php', ['title' => 'PULL-গেট-গ্রুপ', 'member_ids' => [$B['id']]], $A['token']);
$conv2 = (string)($g['json']['conversation']['id'] ?? '');
post('messages_send.php', ['conversation_id' => $conv2, 'client_msg_id' => uuid(),
    'body' => 'গ্রুপের প্রথম বার্তা'], $A['token']);
post('messages_send.php', ['conversation_id' => $conv2, 'client_msg_id' => uuid(),
    'body' => 'গ্রুপের দ্বিতীয় বার্তা'], $A['token']);

// পুরোনো পথ (পুরোনো APK): গ্লোবাল since_seq=4 → গ্রুপের seq 1,2 বাদ পড়ে
$legacy = getq('messages_pull.php', ['since_seq' => $maxSeq1], $A['token']);
$legacyRows = (array)($legacy['json']['messages'] ?? []);
$legacyConvs = array_unique(array_column($legacyRows, 'conv'));
$gate('C2', 'বাগ-প্রত্যাশা (পুরোনো পথ অক্ষত): since_seq=4 গ্রুপের বার্তা বাদ দেয়',
    !in_array($conv2, $legacyConvs, true),
    'rows=' . count($legacyRows) . ' convs=[' . implode(',', array_map(fn($c) => substr((string)$c, 0, 6), $legacyConvs)) . ']');

// নতুন পথ: id-কার্সর → সব নতুন বার্তা আসে, ছোট seq হলেও
$byId = getq('messages_pull.php', ['after_id' => $maxId1], $A['token']);
$idRows = (array)($byId['json']['messages'] ?? []);
$gotGroup = 0;   // গ্রুপের সারি (সিস্টেম-বার্তাসহ ৩টি)
foreach ($idRows as $r) { if ((string)($r['conv'] ?? '') === $conv2) { $gotGroup++; } }
$gate('C3', 'after_id (messages.id কার্সর) কেবল নতুন সারি ফেরায়',
    $maxId1 > 0 && $gotGroup === 3 && count($idRows) === 3
      && (int)($byId['json']['max_id'] ?? 0) > $maxId1,
    'max_id(১)=' . $maxId1 . ' rows=' . count($idRows) . ' গ্রুপ=' . $gotGroup
    . ' max_id(২)=' . (int)($byId['json']['max_id'] ?? -1));

// idempotency + এগোনো কার্সর: একই after_id দুবার → একই ফল; নতুন কার্সর → খালি
$maxId2 = (int)($byId['json']['max_id'] ?? 0);
$again = getq('messages_pull.php', ['after_id' => $maxId1], $A['token']);
$drained = getq('messages_pull.php', ['after_id' => $maxId2], $A['token']);
$gate('C4', 'after_id idempotent + কার্সর এগোলে খালি',
    count((array)($again['json']['messages'] ?? [])) === count($idRows)
      && count((array)($drained['json']['messages'] ?? [])) === 0 && $maxId2 > $maxId1,
    'আবার=' . count((array)($again['json']['messages'] ?? [])) . ' তারপর='
    . count((array)($drained['json']['messages'] ?? [])) . " id {$maxId1}→{$maxId2}");

// নিরাপত্তা: id-কার্সরেও সদস্যপদ-শর্ত অটুট (এক্স = গ্রুপের সদস্য নয়)
$xPull = getq('messages_pull.php', ['after_id' => 0], $X['token']);
$xLeak = false;
foreach ((array)($xPull['json']['messages'] ?? []) as $r) {
    if ((string)($r['conv'] ?? '') === $conv2) { $xLeak = true; }
}
$gate('C5', 'non-member: after_id পাশ দিয়েও গ্রুপের বার্তা পায় না', !$xLeak,
    'rows=' . count((array)($xPull['json']['messages'] ?? [])) . ' leak=' . var_export($xLeak, true));

// মোছা-প্রচার: id-কার্সরেও soft-delete একই সারিতেই (ডুপ-পুল নয়) — seq-ভিত্তিক
// লক্ষ্য-পুনরানয়ন (`seqs=`) সঙ্গে সঙ্গে চলবে কি না
$d = post('messages_delete.php', ['conversation_id' => $conv2, 'seq' => 1, 'mode' => 'everyone'], $A['token']);
$tg = getq('messages_pull.php', ['conversation_id' => $conv2, 'since_seq' => 0, 'seqs' => '1'], $B['token']);
$tgRow = (array)($tg['json']['messages'] ?? []);
$gate('C6', 'রি-কলের পর লক্ষ্য-পুল (seqs=) deleted:true ফেরায়',
    ($d['json']['ok'] ?? false) === true && count($tgRow) === 1 && ($tgRow[0]['deleted'] ?? null) === true,
    'del=' . var_export($d['json']['ok'] ?? null, true) . ' rows=' . count($tgRow)
    . ' deleted=' . var_export($tgRow[0]['deleted'] ?? null, true));

// ---- পরিষ্কার ----------------------------------------------------------
$m->query("DELETE FROM users WHERE email LIKE 'pull\\_%test@invalid.local'");
$m->query("DELETE FROM login_attempts WHERE email LIKE 'pull\\_%test@invalid.local'");
$m->query('DELETE c FROM conversations c LEFT JOIN conversation_members x
             ON x.conversation_id = c.id WHERE x.conversation_id IS NULL');
$left = (int)$m->query("SELECT COUNT(*) c FROM users WHERE email LIKE 'pull\\_%test@invalid.local'")->fetch_assoc()['c'];
echo "\nটেস্ট-ইউজার বাকি = $left\n";
echo ($fails === 0 ? "PULL_CURSOR_GATES_PASS\n" : "GATE_FAILURES=$fails\n");
exit($fails === 0 ? 0 : 1);
