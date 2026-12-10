<?php
/**
 * tool/chat-clear-check.php — "চ্যাট হিস্টোরি ক্লিয়ার" এর লাইভ-গেট (লোকাল সার্ভার)।
 *
 * ঘটনা: মোবাইলে "চ্যাট ক্লিয়ার" চাপলে হিস্টোরি মুছত না। প্রমাণ করে:
 *  CL1 টোকেন ছাড়া clear → 401
 *  CL2 mode=mine → 200; ক্লিয়ারকারীর full-pull-এ পুরোনো বার্তা আসে না,
 *      **অন্য সদস্যের** পুলে অক্ষত (নিজের-জন্য মানে নিজের-জন্য)
 *  CL3 ক্লিয়ার-পরে তালিকার preview খালি, unread 0
 *  CL4 mode=everyone (মালিক) → 200 (আগে ভেতরের ভুল ইভেন্ট-লগে 400 হতো)
 *  CL5 everyone-এর পরে **সব সদস্যের** visible এগোয় → পুরোনো বার্তা আর আসে না
 *  CL6 সার্ভারে সারি শুধু soft-delete (অডিট/ব্যাকআপ নষ্ট হয় না)
 *
 *   php tool/chat-clear-check.php
 *   BASE=http://localhost/Jamiatussunnah_apps php tool/chat-clear-check.php
 *
 *   লাইভে (নিরাপদ; আসল কথোপকথন ছোঁয় না):
 *   BASE=https://jamiatussunnah.charkamlapurmadrasa.com \
 *   EMAIL=you@example.com PASSWORD=*** php tool/chat-clear-check.php
 *   — ঐচ্ছিক: CONV=<টেস্ট-চ্যাট-id> CONFIRM=1 দিলে নিজের-দৃষ্টিতে আসল
 *     ক্লিয়ারও যাচাই হয় (অন্য কারও কপি অক্ষত থাকে)।
 *
 * ⚠️ লোকাল মোড শুধু mclr_* টেস্ট-ইউজার/কথোপকথন নিয়ে কাজ করে; শেষে সব মোছে।
 *    লাইভ মোডে লগইনে বানানো টোকেনের device_id="chat-clear-gate" (পরে মোছা যায়)।
 */
declare(strict_types=1);

$BASE = getenv('BASE') ?: 'http://127.0.0.1/Jamiatussunnah_apps';
$isLocal = (bool)preg_match('~^https?://(127\.0\.0\.1|localhost|\[::1\])~i', $BASE);
$m = null;
$fails = 0;

// লাইভ HTTPS-এ XAMPP PHP-curl-এর ডিফল্ট CA থাকে না
$caFile = '';
foreach ([
    (string)(getenv('CA') ?: ''),
    dirname(PHP_BINARY, 2) . DIRECTORY_SEPARATOR . 'apache' . DIRECTORY_SEPARATOR . 'bin' . DIRECTORY_SEPARATOR . 'curl-ca-bundle.crt',
    __DIR__ . DIRECTORY_SEPARATOR . 'lan-tls' . DIRECTORY_SEPARATOR . 'dakhila-lan-ca.crt',
] as $cand) {
    if ($cand !== '' && is_file($cand)) { $caFile = $cand; break; }
}

function req(string $url, ?array $post = null, ?string $token = null): array
{
    global $caFile;
    $ch = curl_init($url);
    $hdr = [];
    if ($token !== null) { $hdr[] = 'Authorization: Bearer ' . $token; }
    if ($post !== null) { $hdr[] = 'Content-Type: application/json'; }
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT        => 25,
        CURLOPT_CONNECTTIMEOUT => 12,
        CURLOPT_HTTPHEADER     => $hdr,
    ]);
    if ($caFile !== '') { curl_setopt($ch, CURLOPT_CAINFO, $caFile); }
    if ($post !== null) {
        curl_setopt($ch, CURLOPT_POST, true);
        curl_setopt($ch, CURLOPT_POSTFIELDS, json_encode($post, JSON_UNESCAPED_UNICODE));
    }
    $b = curl_exec($ch);
    $c = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    return ['code' => $c, 'body' => (string)$b, 'json' => json_decode((string)$b, true)];
}
function uuid(): string
{
    $h = bin2hex(random_bytes(20));
    return sprintf('%s-%s-%s-%s-%s', substr($h, 0, 8), substr($h, 8, 4),
        substr($h, 12, 4), substr($h, 16, 4), substr($h, 20, 12));
}
$gate = static function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    printf("%-4s %s %s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) { $fails++; }
};

// ============================================================
// লাইভ-মোড: DB ছোঁয়া যায় না ⇒ অ-ধ্বংসাত্মক গেট + ঐচ্ছিক নিজের-চ্যাট
// ============================================================
if (!$isLocal) {
    echo "BASE = $BASE\nমোড = লাইভ\n\n";
    $email  = (string)(getenv('EMAIL') ?: '');
    $pass   = (string)(getenv('PASSWORD') ?: '');
    $token  = (string)(getenv('TOKEN') ?: '');
    $conv   = (string)(getenv('CONV') ?: '');
    $confirm = (string)(getenv('CONFIRM') ?: '');

    if ($token === '' && $email !== '' && $pass !== '') {
        $r = req("$BASE/api/login.php",
            ['email' => $email, 'password' => $pass, 'device_id' => 'chat-clear-gate']);
        $token = (string)($r['json']['token'] ?? '');
        $gate('L1', 'লগইন (ইমেইল/পাসওয়ার্ড)',
            $r['code'] === 200 && $token !== '',
            'http=' . $r['code'] . ($token !== '' ? ' token=পাওয়া গেছে' : ' token=নেই'));
    } else {
        $gate('L1', 'টোকেন আছে', $token !== '',
            $token !== '' ? 'TOKEN env ব্যবহৃত' : 'EMAIL/PASSWORD/TOKEN কিছুই নেই', true);
    }
    if ($token === '') {
        echo "\nটোকেন ছাড়া লাইভ-গেট চলবে না — EMAIL/PASSWORD বা TOKEN দিন।\n";
        exit(2);
    }

    $r = req("$BASE/api/ping.php", null, $token);
    $gate('L2', 'টোকেন বৈধ (ping)', $r['code'] === 200 && (($r['json']['ok'] ?? false) === true),
        'http=' . $r['code']);

    $r = req("$BASE/api/conversation_clear.php",
        ['conversation_id' => '00000000-0000-0000-0000-000000000000', 'mode' => 'mine']);
    $gate('L3', 'টোকেন ছাড়া clear → 401 NO_TOKEN',
        $r['code'] === 401 && (($r['json']['error'] ?? '') === 'NO_TOKEN'),
        'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

    $r = req("$BASE/api/conversation_clear.php",
        ['conversation_id' => '00000000-0000-0000-0000-000000000000', 'mode' => 'mine'], $token);
    $gate('L4', 'conversation_clear.php লাইভে আছে (ভুল আইডি → 403 NOT_MEMBER JSON)',
        $r['code'] === 403 && (($r['json']['error'] ?? '') === 'NOT_MEMBER'),
        'http=' . $r['code'] . ' body=' . substr(trim($r['body']), 0, 60));

    $r = req("$BASE/api/conversation_clear.php", ['mode' => 'mine'], $token);
    $gate('L5', 'conversation_id ছাড়া → 400 ARGS',
        $r['code'] === 400 && (($r['json']['error'] ?? '') === 'ARGS'),
        'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

    $r = req("$BASE/api/conversations_list.php", null, $token);
    $convs = ($r['code'] === 200 && is_array($r['json']['conversations'] ?? null))
        ? $r['json']['conversations'] : [];
    $missing = [];
    foreach ($convs as $c) {
        if (!array_key_exists('visible', $c)) { $missing[] = (string)($c['id'] ?? '?'); }
    }
    if ($convs === []) {
        $gate('L6', 'তালিকায় visible (ক্লিয়ার-সীমা) ফিল্ড', false,
            'কোনো কথোপকথন নেই — অন্য টেস্ট-অ্যাকাউন্ট দিয়ে চালান', true);
    } else {
        $gate('L6', 'তালিকায় visible (ক্লিয়ার-সীমা) ফিল্ড আছে',
            $r['code'] === 200 && $missing === [],
            'কথোপকথন=' . count($convs) . ($missing === [] ? ' সব ঠিক' : ' অনুপস্থিত=' . count($missing)));
    }

    if ($conv !== '' && $confirm === '1') {
        // ঐচ্ছিক: নিজেরই একটি পরীক্ষামূলক চ্যাটের আইডি দিন — শুধু নিজের
        // দৃষ্টিতে ক্লিয়ার হয় (অন্য কারও কিছু মুছবে না)।
        $before = req("$BASE/api/messages_pull.php?since_seq=0&conversation_id=" . rawurlencode($conv), null, $token);
        $nBefore = count($before['json']['messages'] ?? []);
        $r = req("$BASE/api/conversation_clear.php", ['conversation_id' => $conv, 'mode' => 'mine'], $token);
        $after = req("$BASE/api/messages_pull.php?since_seq=0&conversation_id=" . rawurlencode($conv), null, $token);
        $nAfter = count($after['json']['messages'] ?? []);
        $gate('L7', 'নিজের-ক্লিয়ার → 200', $r['code'] === 200 && (($r['json']['ok'] ?? false) === true),
            'http=' . $r['code'] . ' আগে=' . $nBefore . ' খালি-হলো=' . ($nAfter === 0 ? 'হ্যাঁ' : 'না'));
        $gate('L8', 'ক্লিয়ারের পরে নিজের পুলে পুরোনো বার্তা নেই', $nBefore > 0 && $nAfter === 0,
            'আগে=' . $nBefore . ' পরে=' . $nAfter);
    } else {
        $gate('L7', 'ঐচ্ছিক: CONV=<টেস্ট-চ্যাট-id> CONFIRM=1 দিলে নিজের-ক্লিয়ার যাচাই', false,
            'দেওয়া হয়নি', true);
    }

    echo "\nফল: " . ($fails === 0 ? 'সব গেট পাস' : $fails . ' ব্যর্থ') . "\n";
    exit($fails === 0 ? 0 : 1);
}

// ---- লোকাল: টেস্ট-ইউজার ------------------------------------------------
$m = @new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
if ($m->connect_errno) {
    echo "লোকাল DB-তে connect ব্যর্থ: {$m->connect_error}\n";
    exit(2);
}
$m->set_charset('utf8mb4');
$m->query("DELETE FROM users WHERE email LIKE 'mclr\\_%test@invalid.local'");
$mk = static function (string $email, string $name, string $role) use ($m): string {
    $st = $m->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                       VALUES (?, ?, ?, ?, ?, NOW())');
    $id = uuid();
    $h = password_hash('x', PASSWORD_DEFAULT);
    $st->bind_param('sssss', $id, $email, $name, $role, $h);
    $st->execute();
    $st->close();
    return $id;
};
$tokOf = static function (string $uid) use ($m): string {
    $t = 'TESTCLR' . substr(bin2hex(random_bytes(14)), 0, 16);
    $dev = 'gate-clr';
    $st = $m->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                       VALUES (?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))');
    $st->bind_param('sss', $t, $uid, $dev);
    $st->execute();
    $st->close();
    return $t;
};
$aId = $mk('mclr_a_test@invalid.local', 'ক্লিয়ার-আ', 'teacher');
$bId = $mk('mclr_b_test@invalid.local', 'ক্লিয়ার-বি', 'teacher');
$aTok = $tokOf($aId);
$bTok = $tokOf($bId);

$open = req("$BASE/api/conversations_open.php", ['peer_user_id' => $bId], $aTok);
$direct = (string)($open['json']['conversation']['id'] ?? '');
$grp = req("$BASE/api/group_create.php",
    ['title' => 'ক্লিয়ার-গেট গ্রুপ', 'member_ids' => [$bId]], $aTok);
$group = (string)($grp['json']['conversation']['id'] ?? '');
if ($direct === '' || $group === '') {
    $gate('CL0', 'কথোপকথন খোলা', false, 'direct=' . $direct . ' group=' . $group);
    exit(1);
}

function send(string $base, string $conv, string $body, string $tok): int
{
    $r = req("$base/api/messages_send.php",
        ['conversation_id' => $conv, 'client_msg_id' => uuid(), 'body' => $body], $tok);
    return (int)($r['json']['seq'] ?? 0);
}
function pullAll(string $base, string $tok, string $conv): array
{
    $r = req("$base/api/messages_pull.php?since_seq=0&conversation_id=" . rawurlencode($conv), null, $tok);
    return $r['json']['messages'] ?? [];
}
function convRow(string $base, string $tok, string $conv): array
{
    $r = req("$base/api/conversations_list.php", null, $tok);
    foreach (($r['json']['conversations'] ?? []) as $c) {
        if (($c['id'] ?? '') === $conv) return $c;
    }
    return [];
}

// ---- CL1: টোকেন ছাড়া ----
$r = req("$BASE/api/conversation_clear.php",
    ['conversation_id' => $direct, 'mode' => 'mine']);
$gate('CL1', 'টোকেন ছাড়া clear → 401', $r['code'] === 401, 'http=' . $r['code']);

// ---- seed: direct-এ ৩টি বার্তা ----
for ($i = 1; $i <= 3; $i++) { send($BASE, $direct, "পুরোনো বার্তা $i", $aTok); }
$beforeA = pullAll($BASE, $aTok, $direct);
$beforeB = pullAll($BASE, $bTok, $direct);
$gate('CL2a', 'শুরুর অবস্থা: দুই পাশে ৩টি করে', count($beforeA) === 3 && count($beforeB) === 3,
    'A=' . count($beforeA) . ' B=' . count($beforeB));

// ---- CL2: mine clear (A) ----
$r = req("$BASE/api/conversation_clear.php",
    ['conversation_id' => $direct, 'mode' => 'mine'], $aTok);
$afterA = pullAll($BASE, $aTok, $direct);
$afterB = pullAll($BASE, $bTok, $direct);
$gate('CL2b', 'mine clear → 200', $r['code'] === 200 && (($r['json']['ok'] ?? false) === true),
    'http=' . $r['code'] . ' body=' . substr(trim($r['body']), 0, 60));
$gate('CL2c', 'ক্লিয়ারকারীর পুলে পুরোনো বার্তা নেই', $afterA === [] && count($beforeA) === 3,
    'A=' . count($afterA));
$gate('CL2d', 'অন্য সদস্যের পুল অক্ষত (নিজের-জন্য = নিজের-জন্য)', count($afterB) === 3,
    'B=' . count($afterB));

// ---- CL3: তালিকার preview/unread ----
$c = convRow($BASE, $aTok, $direct);
$gate('CL3', 'ক্লিয়ারকারীর preview খালি, unread 0',
    array_key_exists('preview', $c) && $c['preview'] === null
        && (int)($c['unread'] ?? -1) === 0,
    'preview=' . var_export($c['preview'] ?? null, true) . ' unread=' . ($c['unread'] ?? '?'));

// ---- CL4: everyone clear (গ্রুপ-মালিক A) ----
for ($i = 1; $i <= 2; $i++) { send($BASE, $group, "গ্রুপ বার্তা $i", $aTok); }
$gBeforeB = pullAll($BASE, $bTok, $group);
$r = req("$BASE/api/conversation_clear.php",
    ['conversation_id' => $group, 'mode' => 'everyone'], $aTok);
$gate('CL4', 'everyone clear → 200', $r['code'] === 200 && (($r['json']['ok'] ?? false) === true),
    'http=' . $r['code'] . ' body=' . substr(trim($r['body']), 0, 300));

// ---- CL5: সব সদস্যের visible এগিয়েছে ----
$gAfterA = pullAll($BASE, $aTok, $group);
$gAfterB = pullAll($BASE, $bTok, $group);
$gate('CL5', 'everyone-এর পরে কারও পুলে পুরোনো বার্তা নেই',
    $gAfterA === [] && $gAfterB === [] && count($gBeforeB) > 0,
    'A=' . count($gAfterA) . ' B=' . count($gAfterB) . ' আগে-B=' . count($gBeforeB));

// ---- CL6: সারি soft-delete (মোছা হয়নি) ----
$st = $m->prepare('SELECT COUNT(*) n, SUM(deleted_at IS NOT NULL) d FROM messages WHERE conversation_id = ?');
$st->bind_param('s', $group);
$st->execute();
$row = $st->get_result()->fetch_assoc();
$st->close();
$gate('CL6', 'everyone: সারি থাকে, deleted_at বসে (soft)',
    (int)$row['n'] > 0 && (int)$row['d'] === (int)$row['n'],
    'rows=' . $row['n'] . ' deleted=' . $row['d']);

// ---- পরিষ্কার ----
$m->query("DELETE FROM users WHERE email LIKE 'mclr\\_%test@invalid.local'");
echo "\nফল: " . ($fails === 0 ? 'সব গেট পাস' : $fails . ' ব্যর্থ') . "\n";
exit($fails === 0 ? 0 : 1);
