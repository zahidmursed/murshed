<?php
/**
 * tool/chat-clear-admin-check.php — অ্যাডমিন প্যানেলের "কথোপকথন ক্লিয়ার"
 * (admin/messages.php → act=clear_thread)-এর গেট।
 *
 * কেন আলাদা স্ক্রিপ্ট: tool/chat-clear-check.php শুধু API-পথ
 * (api/conversation_clear.php) যাচাই করে। লাইভে এই বাগটি ছিল প্যানেল-পথে —
 *   {"ok": false, "error": "ARGS", "message": "অজানা ইভেন্ট-ধরন: cleared"}
 * অর্থাৎ পুরোনো কোডে chat_log_message_event(...,'cleared',...) কল হতো, যেটি
 * _chat_lib.php চেনে না → 400 → catch(Throwable) পুরো ক্লিয়ার রোলব্যাক।
 * এখন ইভেন্ট-কল বাদ, বদলে সব সদস্যের visible_from_seq এগোয় ⇒ সব ডিভাইসে
 * হিস্টোরি প্রুন হয়।
 *
 *   লোকাল (নিজে টেস্ট-অ্যাডমিন/ইউজার/কথোপকথন বানিয়ে, শেষে মোছে):
 *     php tool/chat-clear-admin-check.php
 *
 *   লাইভ (কেবল অ-ধ্বংসাত্মক ভুল-আইডি POST — আসল কথোপকথন ছোঁয় না):
 *     BASE=https://jamiatussunnah.charkamlapurmadrasa.com \
 *     EMAIL=admin@example.com PASSWORD=*** php tool/chat-clear-admin-check.php
 *
 * গেট:
 *   P1 লগইন পাতা reachable + CSRF ফিল্ড আছে
 *   P2 অ্যাডমিন লগইন সফল (302 → index.php)
 *   P3 messages.php লগইন-অবস্থায় খোলে (200, CSRF টোকেন পাওয়া যায়)
 *   P4 ভুল আইডি clear_thread → 302 (পুরোনো কোডে 400 ARGS হতো), বডিতে
 *      "অজানা ইভেন্ট-ধরন" নেই
 *   P5 ফ্ল্যাশ-বার্তা "Cleared" দেখায় (অ্যাকশন সত্যিই সম্পন্ন)
 *   — লোকাল-only —
 *   P6 আসল টেস্ট-কথোপকথনে clear_thread → 302 + "৩ টি বার্তা"
 *   P7 DB: সব বার্তা soft-delete (সারি থাকে, deleted_at বসে)
 *   P8 DB: সব সদস্যের visible_from_seq ≥ last_msg_seq (সব ডিভাইস প্রুন)
 *   P9 দুই সদস্যের full-pull খালি (পুরোনো ইতিহাস আর আসে না)
 *
 * পাসওয়ার্ড প্রিন্ট হয় না; লোকালে বানানো সব টেস্ট-ডেটা শেষে মোছে।
 */
declare(strict_types=1);

$base  = rtrim(getenv('BASE') ?: 'http://127.0.0.1/Jamiatussunnah_apps', '/');
$email = (string)(getenv('EMAIL') ?: '');
$pass  = (string)(getenv('PASSWORD') ?: '');
$isLocal = (bool)preg_match('~^https?://(127\.0\.0\.1|localhost|\[::1\])~i', $base);

$fails = 0;
$skips = 0;

$caFile = '';
foreach ([
    (string)(getenv('CA') ?: ''),
    dirname(PHP_BINARY, 2) . DIRECTORY_SEPARATOR . 'apache' . DIRECTORY_SEPARATOR . 'bin' . DIRECTORY_SEPARATOR . 'curl-ca-bundle.crt',
    __DIR__ . DIRECTORY_SEPARATOR . 'lan-tls' . DIRECTORY_SEPARATOR . 'dakhila-lan-ca.crt',
] as $cand) {
    if ($cand !== '' && is_file($cand)) { $caFile = $cand; break; }
}

$gate = function (string $id, string $what, bool $ok, string $got, bool $skip = false) use (&$fails, &$skips) {
    if ($skip) {
        printf("%-4s SKIP %s | %s\n", $id, $what, $got);
        $skips++;
        return;
    }
    printf("%-4s %s %s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) { $fails++; }
};

$jar = tempnam(sys_get_temp_dir(), 'admclr');
function http(string $url, ?array $form = null): array
{
    global $caFile, $jar;
    $ch = curl_init($url);
    $headers = [];
    $opts = [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT        => 40,
        CURLOPT_CONNECTTIMEOUT => 12,
        CURLOPT_FOLLOWLOCATION => false,
        CURLOPT_COOKIEJAR      => $jar,
        CURLOPT_COOKIEFILE     => $jar,
        CURLOPT_HTTPHEADER     => ['Accept: text/html,application/json'],
        CURLOPT_HEADERFUNCTION => function ($c, string $line) use (&$headers): int {
            $p = strpos($line, ':');
            if ($p !== false) {
                $headers[strtolower(trim(substr($line, 0, $p)))] = trim(substr($line, $p + 1));
            }
            return strlen($line);
        },
    ];
    if ($caFile !== '') { $opts[CURLOPT_CAINFO] = $caFile; }
    if ($form !== null) {
        $opts[CURLOPT_POST] = true;
        $opts[CURLOPT_POSTFIELDS] = http_build_query($form);
    }
    curl_setopt_array($ch, $opts);
    $body = (string)curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $loc  = (string)curl_getinfo($ch, CURLINFO_REDIRECT_URL);
    $err  = (string)curl_error($ch);
    curl_close($ch);
    return ['code' => $code, 'body' => $body, 'headers' => $headers, 'loc' => $loc, 'err' => $err];
}
function csrfOf(string $html): string
{
    return preg_match('~name="csrf"\s+value="([A-Fa-f0-9]+)"~', $html, $mm) ? $mm[1] : '';
}
function uuid(): string
{
    $h = bin2hex(random_bytes(20));
    return sprintf('%s-%s-%s-%s-%s', substr($h, 0, 8), substr($h, 8, 4),
        substr($h, 12, 4), substr($h, 16, 4), substr($h, 20, 12));
}
/** API JSON helper (লোকাল সেটআপে বার্তা পাঠানো/পুল করার জন্য)। */
function apiReq(string $url, ?array $json = null, ?string $token = null): array
{
    global $caFile;
    $ch = curl_init($url);
    $h = ['Accept: application/json'];
    if ($token !== null) { $h[] = 'Authorization: Bearer ' . $token; }
    $opts = [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 25, CURLOPT_HTTPHEADER => $h];
    if ($caFile !== '') { $opts[CURLOPT_CAINFO] = $caFile; }
    if ($json !== null) {
        $h2 = $h; $h2[] = 'Content-Type: application/json';
        $opts[CURLOPT_HTTPHEADER] = $h2;
        $opts[CURLOPT_POST] = true;
        $opts[CURLOPT_POSTFIELDS] = json_encode($json, JSON_UNESCAPED_UNICODE);
    }
    curl_setopt_array($ch, $opts);
    $b = (string)curl_exec($ch);
    $c = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    return ['code' => $c, 'body' => $b, 'json' => json_decode($b, true)];
}

echo "BASE = $base\n";
echo "মোড = " . ($isLocal ? 'লোকাল (পূর্ণ ফাংশনাল)' : 'লাইভ (কেবল অ-ধ্বংসাত্মক)') . "\n\n";

// ============================================================
// লোকাল-ব্রিজ: টেস্ট অ্যাডমিন + দুই টিচার + কথোপকথন
// ============================================================
$m = null;
$convId = '';
$adminEmail = $email;
$adminPass = $pass;
$cleanup = static function () use (&$m, &$convId): void {};

if ($isLocal) {
    $m = @new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
    if ($m->connect_errno) {
        echo "লোকাল DB-তে connect ব্যর্থ — EMAIL/PASSWORD দিয়ে চালানোর চেষ্টা হবে।\n";
        $m = null;
    }
}
if ($m !== null) {
    $m->set_charset('utf8mb4');
    $m->query("DELETE FROM users WHERE email LIKE 'admclr\\_%test@invalid.local'");

    $mkUser = static function (string $em, string $name, string $role, string $plain) use ($m): string {
        $id = uuid();
        $st = $m->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                           VALUES (?, ?, ?, ?, ?, NOW())');
        $hash = password_hash($plain, PASSWORD_DEFAULT);
        $st->bind_param('sssss', $id, $em, $name, $role, $hash);
        $st->execute();
        $st->close();
        return $id;
    };
    $mkToken = static function (string $uid) use ($m): string {
        $t = 'TESTADM' . substr(bin2hex(random_bytes(14)), 0, 16);
        $dev = 'gate-admclr';
        $st = $m->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                           VALUES (?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))');
        $st->bind_param('sss', $t, $uid, $dev);
        $st->execute();
        $st->close();
        return $t;
    };

    $adminEmail = $email !== '' ? $email : 'admclr_admin_test@invalid.local';
    $adminPass  = $pass  !== '' ? $pass  : 'Gate#' . bin2hex(random_bytes(5));
    if ($email === '') {
        $mkUser($adminEmail, 'গেট অ্যাডমিন', 'admin', $adminPass);
    }
    $aId = $mkUser('admclr_a_test@invalid.local', 'গেট-আ', 'teacher', 'x');
    $bId = $mkUser('admclr_b_test@invalid.local', 'গেট-বি', 'teacher', 'x');
    $aTok = $mkToken($aId);
    $bTok = $mkToken($bId);

    $open = apiReq("$base/api/conversations_open.php", ['peer_user_id' => $bId], $aTok);
    $convId = (string)($open['json']['conversation']['id'] ?? '');
    if ($convId === '') {
        $gate('P0', 'টেস্ট কথোপকথন খোলা', false, 'http=' . $open['code'] . ' body=' . substr($open['body'], 0, 120));
        @unlink($jar);
        exit(1);
    }
    for ($i = 1; $i <= 3; $i++) {
        apiReq("$base/api/messages_send.php", [
            'conversation_id' => $convId,
            'client_msg_id'  => uuid(),
            'body'            => "অ্যাডমিন-ক্লিয়ার গেট বার্তা $i",
        ], $aTok);
    }
    $cleanup = static function () use (&$m, &$convId): void {
        if ($m === null) return;
        if ($convId !== '') {
            $q = $m->prepare('DELETE FROM conversation_members WHERE conversation_id = ?');
            $q->bind_param('s', $convId); $q->execute(); $q->close();
            $q = $m->prepare('DELETE mh FROM message_hides mh
                                JOIN messages m ON m.id = mh.message_id
                               WHERE m.conversation_id = ?');
            $q->bind_param('s', $convId); $q->execute(); $q->close();
            $q = $m->prepare('DELETE FROM conversation_reads WHERE conversation_id = ?');
            $q->bind_param('s', $convId); $q->execute(); $q->close();
            $q = $m->prepare('DELETE FROM messages WHERE conversation_id = ?');
            $q->bind_param('s', $convId); $q->execute(); $q->close();
            $q = $m->prepare('DELETE FROM conversations WHERE id = ?');
            $q->bind_param('s', $convId); $q->execute(); $q->close();
        }
        $m->query("DELETE FROM users WHERE email LIKE 'admclr\\_%test@invalid.local'");
        $m->query("DELETE FROM auth_tokens WHERE device_id = 'gate-admclr'");
    };
} elseif ($email === '' || $pass === '') {
    echo "EMAIL/PASSWORD দরকার (অ্যাডমিন প্যানেলের লগইন)।\n";
    @unlink($jar);
    exit(2);
}

// ============================================================
// P1–P3: প্যানেল লগইন
// ============================================================
$r = http("$base/admin/login.php");
$csrf = csrfOf($r['body']);
$gate('P1', 'লগইন পাতা + CSRF', $r['code'] === 200 && $csrf !== '',
    'http=' . $r['code'] . ' csrf=' . ($csrf !== '' ? 'পাওয়া গেছে' : 'নেই') . ($r['err'] !== '' ? ' err=' . $r['err'] : ''));

$r = http("$base/admin/login.php", ['csrf' => $csrf, 'email' => $adminEmail, 'password' => $adminPass]);
$loginOk = ($r['code'] === 302) && (bool)preg_match('~/admin/index\.php~', $r['loc']);
$gate('P2', 'অ্যাডমিন লগইন সফল (302 → index.php)', $loginOk,
    'http=' . $r['code'] . ' loc=' . ($r['loc'] !== '' ? $r['loc'] : '-'));

$r = http("$base/admin/messages.php");
$csrf = csrfOf($r['body']);
$isAuthed = $r['code'] === 200 && $csrf !== '' && stripos($r['body'], 'login.php') === false;
$gate('P3', 'messages.php লগইন-অবস্থায় + CSRF', $isAuthed,
    'http=' . $r['code'] . ' csrf=' . ($csrf !== '' ? 'পাওয়া গেছে' : 'নেই'));

if (!$isAuthed) {
    $cleanup();
    @unlink($jar);
    echo "\nলগইন ছাড়া বাকি গেট চালানো যায় না — এখানেই থামছি।\n";
    echo "ফল: " . ($fails === 0 ? 'সব গেট পাস' : $fails . ' ব্যর্থ') . "\n";
    exit(1);
}

// ============================================================
// P4–P5: ভুল-আইডি clear_thread (অ-ধ্বংসাত্মক; পুরোনো বাগ ধরার গেট)
// ============================================================
$bogus = '00000000-0000-0000-0000-000000000000';
$r = http("$base/admin/messages.php", ['csrf' => $csrf, 'act' => 'clear_thread', 'conv_id' => $bogus]);
$oldBug = strpos($r['body'], 'অজানা ইভেন্ট-ধরন') !== false;
$ok4 = $r['code'] === 302 && !$oldBug;
$gate('P4', 'clear_thread (ভুল আইডি) → 302, ARGS নয়', $ok4,
    'http=' . $r['code'] . ($oldBug ? ' ⚠️ পুরোনো ফাইল: "অজানা ইভেন্ট-ধরন: cleared"' : ' loc=' . ($r['loc'] !== '' ? $r['loc'] : '-')));

if ($r['loc'] !== '') {
    $r2 = http($r['loc']);
    $sawFlash = stripos($r2['body'], 'Cleared') !== false;
    $gate('P5', 'ফ্ল্যাশ-বার্তা "Cleared" Render', $sawFlash,
        'http=' . $r2['code'] . ' flash=' . ($sawFlash ? 'পাওয়া গেছে' : 'নেই'));
} else {
    $gate('P5', 'ফ্ল্যাশ-বার্তা "Cleared" Render', false, 'redirect নেই');
}

// ============================================================
// P6–P9: লোকাল — আসল কথোপকথনে প্যানেল-ক্লিয়ার ও সব-ডিভাইস প্রুন
// ============================================================
if ($m === null || $convId === '') {
    foreach (['P6' => 'আসল কথোপকথনে ক্লিয়ার', 'P7' => 'DB soft-delete', 'P8' => 'সব সদস্যের visible এগোয়', 'P9' => 'দুই সদস্যের পুল খালি'] as $id => $what) {
        $gate($id, $what, false, 'লোকাল DB নেই — লাইভে ধ্বংসাত্মক, তাই SKIP', true);
    }
} else {
    $r = http("$base/admin/messages.php", ['csrf' => $csrf, 'act' => 'clear_thread', 'conv_id' => $convId]);
    $ok6 = $r['code'] === 302 && strpos($r['body'], 'অজানা ইভেন্ট-ধরন') === false;
    $countTxt = '';
    $r2 = null;
    if ($r['loc'] !== '') {
        $r2 = http($r['loc']);
        $countTxt = preg_match('~কথোপকথনের\s*(\d+)\s*টি~u', $r2['body'], $mm) ? $mm[1] . ' টি' : '?';
    }
    $gate('P6', 'আসল কথোপকথনে প্যানেল-ক্লিয়ার → 302', $ok6 && $countTxt === '3 টি',
        'http=' . $r['code'] . ' ক্লিয়ার=' . $countTxt);

    $st = $m->prepare('SELECT COUNT(*) n, SUM(deleted_at IS NOT NULL) d FROM messages WHERE conversation_id = ?');
    $st->bind_param('s', $convId);
    $st->execute();
    $row = $st->get_result()->fetch_assoc();
    $st->close();
    $gate('P7', 'সব বার্তা soft-delete (সারি থাকে)', (int)$row['n'] === 3 && (int)$row['d'] === 3,
        'rows=' . $row['n'] . ' deleted=' . $row['d']);

    $st = $m->prepare('SELECT c.last_msg_seq ls,
                              (SELECT COUNT(*) FROM conversation_members cm
                                WHERE cm.conversation_id = c.id
                                  AND cm.visible_from_seq >= c.last_msg_seq) ok_n,
                              (SELECT COUNT(*) FROM conversation_members cm
                                WHERE cm.conversation_id = c.id) all_n
                         FROM conversations c WHERE c.id = ?');
    $st->bind_param('s', $convId);
    $st->execute();
    $row = $st->get_result()->fetch_assoc();
    $st->close();
    $gate('P8', 'সব সদস্যের visible_from_seq ≥ last_msg_seq',
        (int)$row['all_n'] > 0 && (int)$row['ok_n'] === (int)$row['all_n'],
        'last_seq=' . $row['ls'] . ' এগিয়েছে=' . $row['ok_n'] . '/' . $row['all_n']);

    $pa = apiReq("$base/api/messages_pull.php?since_seq=0&conversation_id=" . rawurlencode($convId), null, $aTok);
    $pb = apiReq("$base/api/messages_pull.php?since_seq=0&conversation_id=" . rawurlencode($convId), null, $bTok);
    $na = count($pa['json']['messages'] ?? []);
    $nb = count($pb['json']['messages'] ?? []);
    $gate('P9', 'প্যানেল-ক্লিয়ারের পরে দুই সদস্যের পুল খালি', $na === 0 && $nb === 0,
        'A=' . $na . ' B=' . $nb);
}

$cleanup();
@unlink($jar);

echo "\nফল: " . ($fails === 0 ? 'সব গেট পাস' : $fails . ' ব্যর্থ') . ($skips > 0 ? " ({$skips} SKIP)" : '') . "\n";
exit($fails === 0 ? 0 : 1);
