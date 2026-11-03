<?php
/**
 * tool/file-check.php — P৭/ধাপ ৪ গেট: **চ্যাটের ফাইল** (F৯ আপলোদ + F১০ যাচাই)।
 *
 *   php tool/file-check.php
 *   BASE=http://127.0.0.1/Jamiatussunnah_apps/api php tool/file-check.php
 *
 * মাপা হয় (প্রতিটি A-নং গেট): 401/403 (সদস্যপদ), oversize, blocked-ext,
 * টুকরোর আসল সাইজ, ম্যাজিক-বাইট স্পুফ, resume-তালিকা, commit-এ ছুটো টুকরো,
 * SHA256 না মিললে `failed` + ব্লক মুছে যাওয়া, happy-path commit, ফাইল-বার্তা
 * (seq + pull-এ attachment), dedupe, Range 206/416, outsider 403,
 * `uploads/` সরাসরি URL 404, কোটা 507, ২৪ ঘণ্টা পুরোনো অসমাপ্ত আপলোদ purge,
 * গ্রুপ-থেকে-বের-হওয়া সদস্য 403, শেষে সাময়িক ডেটা + ডিস্ক-অবশিষ্টাংশ পরিষ্কার।
 *
 * ⚠️ এই গেট **টাইল ফাইল লেখে**: `uploads/attachments/<test id>/…` — সব গেটের
 * পর সেটি মুছে যায়; `attachments` টেবিলেও শুধু `file_*test@invalid.local`
 * ইউজারের সারিই মোছা হয়। আসল ফিল্ড-ডেটা (ইউজার/কথোপকথন/বার্তা) স্ন্যাপশট
 * করে মিলিয়ে দেখা হয় অক্ষত আছে কি না।
 */
declare(strict_types=1);
require __DIR__ . '/../server/api/_file_lib.php';   // FILE_* ধ্রুবকগুলোর জন্য

$BASE = getenv('BASE') ?: 'http://127.0.0.1/Jamiatussunnah_apps/api';
$UPLOADS = realpath(__DIR__ . '/../uploads') ?: (dirname(__DIR__) . '/uploads');

$fails = 0;
$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    printf("%-4s %s %-46s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) $fails++;
};

/** HTTP কল — PUT/POST/GET একই ফাংশনে; হেডারও ফেরত দেয় (Range চেকের জন্য)। */
function req(string $url, ?array $json = null, string $token = '', array $extra = []): array
{
    $ch = curl_init($url);
    $hdr = ['Content-Type: application/json'];
    if ($token !== '') {
        $hdr[] = 'Authorization: Bearer ' . $token;
    }
    $def = [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT        => 120,
        CURLOPT_HEADER         => true,
        CURLOPT_HTTPHEADER     => $hdr,
    ];
    // ⚠️ array_merge() **int-key পুনঃসংখ্যা করে ফেলে** — CURLOPT_* পূর্ণসংখ্যা
    // হওয়ায় অপশনগুলো ভেসে যেত (সব রিপোন ০)। union (`+`) কী রাখে, বামপক্ষ জিতে:
    // $extra-কে বামে রেখেছি যাতে Range/PUT হেডার আসল মানই ব্যবহার হয়।
    // $extra-তে নিজের CURLOPT_HTTPHEADER থাকলে সেটি $def-এর হেডার-তালিকাকে
    // বদলে দেয় — তাই Bearer সেখানে যোগ করতে হয়, নইলে PUT/Range কল ৪০১ পায়।
    if ($token !== '' && isset($extra[CURLOPT_HTTPHEADER])
        && is_array($extra[CURLOPT_HTTPHEADER])) {
        $extra[CURLOPT_HTTPHEADER][] = 'Authorization: Bearer ' . $token;
    }
    curl_setopt_array($ch, $extra + $def);
    if ($json !== null) {
        curl_setopt($ch, CURLOPT_POST, true);
        curl_setopt($ch, CURLOPT_POSTFIELDS,
            json_encode($json, JSON_UNESCAPED_UNICODE));
    }
    $raw = curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $hs   = (int)curl_getinfo($ch, CURLINFO_HEADER_SIZE);
    curl_close($ch);
    $all = (string)$raw;
    $head = substr($all, 0, $hs);
    $body = substr($all, $hs);
    preg_match_all('/^([A-Za-z0-9-]+):\s*(.*)$/mi', $head, $hm, PREG_SET_ORDER);
    $h = [];
    foreach ($hm as $x) {
        $h[strtolower($x[1])] = trim($x[2]);
    }
    $j = json_decode($body, true);
    return ['code' => $code, 'json' => is_array($j) ? $j : null,
            'body' => $body, 'len' => strlen($body), 'headers' => $h];
}
function api(string $file, ?array $json = null, string $token = '', array $extra = []): array
{
    return req($GLOBALS['BASE'] . '/' . $file, $json, $token, $extra);
}
function uuid(): string
{
    $h = bin2hex(random_bytes(20));
    return sprintf('%s-%s-%s-%s-%s', substr($h, 0, 8), substr($h, 8, 4),
        substr($h, 12, 4), substr($h, 16, 4), substr($h, 20, 12));
}

// ---------------------------------------------------------------------------
// সাময়িক ডেটা — আগে মুছে পরিষ্কার শুরু
// ---------------------------------------------------------------------------
$emails = ['file_a_test@invalid.local', 'file_b_test@invalid.local',
           'file_out_test@invalid.local'];
$like = "email LIKE 'file\\_%test@invalid.local'";
function wipe(): void
{
    global $UPLOADS, $like;
    $testAttIds = [];
    $res = db()->query("SELECT a.id FROM attachments a LEFT JOIN users u ON a.uploader_user_id = u.id WHERE u.email LIKE 'file\\_%test@invalid.local'");
    if ($res) {
        while ($r = $res->fetch_assoc()) {
            $testAttIds[] = $r['id'];
        }
    }
    db()->query("DELETE FROM users WHERE $like");   // FK CASCADE → conv/mem/messages/attachments
    foreach ($testAttIds as $aid) {
        $d = $UPLOADS . '/attachments/' . $aid;
        if (is_dir($d)) {
            foreach (glob($d . '/*') ?: [] as $f) {
                @unlink($f);
            }
            @rmdir($d);
        }
    }
}
wipe();

$snapUsers = (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'];
$snapConvs = (int)db()->query('SELECT COUNT(*) c FROM conversations')->fetch_assoc()['c'];
$snapMsgs  = (int)db()->query('SELECT COUNT(*) c FROM messages')->fetch_assoc()['c'];
$snapAtts  = (int)db()->query('SELECT COUNT(*) c FROM attachments')->fetch_assoc()['c'];

// F১১-পার্জ **আসল-ডেটা-অক্ষত** পরীক্ষাটি সঠিক রাখতে: শুধু যেগুলোর একটি
// **জীবিত বার্তা আছে** সেগুলোর আইডি-সেটই স্ন্যাপশট (গেটের নিজের পার্জ লাইন
// বার্তা-নেই কপি মোছে — সেটিই তো তার কাজ, তাই সংখ্যা-সমান দাবি ভুল হতো)।
$snapLiveIds = [];
$res = db()->query("SELECT a.id FROM attachments a
                      JOIN messages m ON m.attachment_id = a.id AND m.deleted_at IS NULL
                      JOIN users u ON u.id = a.uploader_user_id
                     WHERE u.email NOT LIKE 'file\\_%test@invalid.local'");
if ($res) {
    while ($r = $res->fetch_assoc()) {
        $snapLiveIds[] = $r['id'];
    }
}

$mk = function (string $email, string $name) {
    $uid = uuid();
    $p   = pw_store(bin2hex(random_bytes(8)));
    $st  = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash)
                          VALUES (?, ?, ?, ?, ?)');
    $role = 'teacher';
    $st->bind_param('sssss', $uid, $email, $name, $role, $p['hash']);
    $st->execute();
    $st->close();
    $tok = 'FILETEST' . substr(bin2hex(random_bytes(16)), 0, 24);
    $tk  = db()->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                          VALUES (?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))');
    $dev = 'file-gate';
    $tk->bind_param('sss', $tok, $uid, $dev);
    $tk->execute();
    $tk->close();
    return [$uid, $tok];
};
list($aId, $aTok) = $mk($emails[0], 'ফাইল-পরীক্ষা ক');
list($bId, $bTok) = $mk($emails[1], 'ফাইল-পরীক্ষা খ');
list($oId, $oTok) = $mk($emails[2], 'ফাইল-বাইরের');

// direct কথোপকথন ক↔খ (দুজনেই সক্রিয় সদস্য), বাইরের ইউজার নেই
$convId = uuid();
$cst = db()->prepare("INSERT INTO conversations (id, kind, user_a, user_b, created_by, last_msg_seq)
                      VALUES (?, 'direct', ?, ?, ?, 0)");
$lo = strcmp($aId, $bId) <= 0 ? [$aId, $bId] : [$bId, $aId];
$cst->bind_param('ssss', $convId, $lo[0], $lo[1], $aId);
$cst->execute();
$cst->close();
foreach ([$aId, $bId] as $m) {
    $st = db()->prepare("INSERT INTO conversation_members (conversation_id, user_id, member_role, joined_at)
                         VALUES (?, ?, 'member', NOW())");
    $st->bind_param('ss', $convId, $m);
    $st->execute();
    $st->close();
}
$gate('A1', 'সাময়িক ৩ ইউজার + টোকেন + direct conv', $aId !== '' && $bId !== '' && $convId !== '',
    'conv=' . substr($convId, 0, 8) . '… members=' .
    (int)db()->query("SELECT COUNT(*) c FROM conversation_members WHERE conversation_id='"
    . db()->real_escape_string($convId) . "'")->fetch_assoc()['c']);

/** ২.৫MB "ছবি": আসল JPEG ম্যাজিক + বাকি র‍্যান্ডম বাইট (ম্যাজিক-চেকের জন্য যথেষ্ট)। */
function jpegBytes(int $size): string
{
    $head = "\xFF\xD8\xFF\xE0\x00\x10JFIF\x00\x01\x02\x00\x00\x01\x00\x01\x00\x00";
    $body = '';
    while (strlen($body) < $size - strlen($head)) {
        $body .= random_bytes(4096);
    }
    return substr($head . $body, 0, $size);
}
$SIZE  = 2500000;                 // ৩ টুকরো: 1MB + 1MB + 452976B
$CHUNK = 1048576;
$FILE  = jpegBytes($SIZE);
$SHA   = hash('sha256', $FILE);

// ---------------------------------------------------------------------------
// A2–A5: দরজা-যাচাই (আপলোদ-লাইসেন্সের আগেই আটকানো)
// ---------------------------------------------------------------------------
$r = api('file_init.php', ['conversation_id' => $convId, 'file_name' => 'a.jpg',
    'mime_type' => 'image/jpeg', 'size_bytes' => 4096, 'sha256' => str_repeat('0', 64)]);
$gate('A2', 'টোকেন ছাড়া file_init → ৪০১', $r['code'] === 401 && ($r['json']['error'] ?? '') === 'NO_TOKEN',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$r = api('file_init.php', ['conversation_id' => $convId, 'file_name' => 'a.jpg',
    'mime_type' => 'image/jpeg', 'size_bytes' => 4096], $oTok);
$gate('A3', 'সদস্য-নয় (outsider) → ৪০৩ NOT_MEMBER',
    $r['code'] === 403 && ($r['json']['error'] ?? '') === 'NOT_MEMBER',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$r = api('file_init.php', ['conversation_id' => $convId, 'file_name' => 'big.jpg',
    'mime_type' => 'image/jpeg', 'size_bytes' => 11 * 1048576], $aTok);
$gate('A4', 'ছবি ১১MB (সীমা ১০MB) → ৪১৩ TOO_LARGE',
    $r['code'] === 413 && ($r['json']['error'] ?? '') === 'TOO_LARGE',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$r = api('file_init.php', ['conversation_id' => $convId, 'file_name' => 'shell.php',
    'mime_type' => 'image/png', 'size_bytes' => 4096], $aTok);
$gate('A5', 'এক্সটেনশন .php → ৪১৫ BLOCKED_EXT',
    $r['code'] === 415 && ($r['json']['error'] ?? '') === 'BLOCKED_EXT',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

// ---------------------------------------------------------------------------
// A6–A9: টুকরোর আকার/ইনডেক্স + ম্যাজিক-বাইট স্পুফ
// ---------------------------------------------------------------------------
$r = api('file_init.php', ['conversation_id' => $convId, 'file_name' => 'ছবি-১.jpg',
    'mime_type' => 'image/jpeg', 'size_bytes' => $SIZE, 'sha256' => $SHA], $aTok);
$att1 = (string)($r['json']['attachment_id'] ?? '');
$gate('A6', '২.৫MB ছবি init → ৩ টুকরো × ১MB', $r['code'] === 200 && $att1 !== ''
    && (int)($r['json']['chunk_count'] ?? 0) === 3 && (int)($r['json']['chunk_size'] ?? 0) === $CHUNK,
    'att=' . substr($att1, 0, 8) . '… chunks=' . ($r['json']['chunk_count'] ?? '-')
    . ' quota_left=' . (int)(($r['json']['quota_left'] ?? 0) / 1048576) . 'MB');

$put = function (string $att, int $i, string $data, array $hdr = []) use ($aTok) {
    return api('file_chunk.php?id=' . rawurlencode($att) . '&index=' . $i, null, $aTok, [
        CURLOPT_CUSTOMREQUEST => 'PUT',
        CURLOPT_POSTFIELDS    => $data,
        CURLOPT_HTTPHEADER    => array_merge(['Content-Type: application/octet-stream'], $hdr),
    ]);
};

$r = $put($att1, 0, substr($FILE, 0, 100));
$gate('A7', 'টুকরো ১০০ বাইটে পাঠানো (প্রত্যাশিত ১MB) → ৪১৩',
    $r['code'] === 413 && ($r['json']['error'] ?? '') === 'CHUNK_SIZE',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$r = $put($att1, 9, substr($FILE, 0, 10));
$gate('A8', 'ইনডেক্স ৯ (সীমা ০–২) → ৪০০ ARGS',
    $r['code'] === 400 && ($r['json']['error'] ?? '') === 'ARGS',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

// স্পুফ: ঘোষণা image/jpeg, আসল বাইট %PDF
$r = api('file_init.php', ['conversation_id' => $convId, 'file_name' => 'spoof.pdf',
    'mime_type' => 'image/jpeg', 'size_bytes' => $SIZE], $aTok);
$attSpoof = (string)($r['json']['attachment_id'] ?? '');
$head = str_pad('%PDF-1.4 ' . random_bytes(64), $CHUNK, 'x');
$r = $put($attSpoof, 0, $head);
$row = db()->query("SELECT state FROM attachments WHERE id='" . db()->real_escape_string($attSpoof) . "'")->fetch_assoc();
$dirGone = !is_dir($UPLOADS . '/attachments/' . $attSpoof);
$gate('A9', 'ম্যাজিক-বাইট স্পুফ (PDF→jpg দাবি) → ৪১৫ + failed',
    $r['code'] === 415 && ($r['json']['error'] ?? '') === 'BAD_FORMAT'
    && ($row['state'] ?? '') === 'failed' && $dirGone,
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-')
    . ' state=' . ($row['state'] ?? '-') . ' dir_removed=' . ($dirGone ? 'yes' : 'no')
    . ' msg=' . mb_substr((string)($r['json']['message'] ?? ''), 0, 46));

// ---------------------------------------------------------------------------
// A10–A12: resume-তালিকা, ছুটো টুকরো, হ্যাশ না মিললে কিছুই থাকে না
// ---------------------------------------------------------------------------
$r = $put($att1, 0, substr($FILE, 0, $CHUNK));
$gate('A10a', 'প্রথম টুকরো (আসল JPEG হেড) গৃহীত', $r['code'] === 200
    && (int)($r['json']['received'] ?? 0) === 1 && ($r['json']['done'] ?? false) === false,
    'http=' . $r['code'] . ' received=' . ($r['json']['received'] ?? '-')
    . ' next=' . ($r['json']['next'] ?? '-'));

$r = api('file_init.php', ['conversation_id' => $convId, 'attachment_id' => $att1], $aTok);
$up = $r['json']['uploaded'] ?? [];
$gate('A10b', 'resume: আবার init → uploaded=[0] (একই id)', $r['code'] === 200
    && ($r['json']['resume'] ?? false) === true && $up === [0],
    'uploaded=' . json_encode($up) . ' state=' . ($r['json']['state'] ?? '-'));

$r = api('file_commit.php', ['attachment_id' => $att1], $aTok);
$miss = $r['json']['missing'] ?? [];
$gate('A11', 'commit আগে (২টি বাকি) → ৪০০ INCOMPLETE [1,2]',
    $r['code'] === 400 && ($r['json']['error'] ?? '') === 'INCOMPLETE' && $miss === [1, 2],
    'http=' . $r['code'] . ' missing=' . json_encode($miss));

$r = $put($att1, 1, substr($FILE, $CHUNK, $CHUNK), ['X-Chunk-Sha256: ' . str_repeat('f', 64)]);
$noPart = !is_file($UPLOADS . '/attachments/' . $att1 . '/00001.part')
    && !is_file($UPLOADS . '/attachments/' . $att1 . '/00001.part.tmp');
$gate('A11b', 'ভুল X-Chunk-Sha256 → ৪০০ CHUNK_HASH, টুকরো বসেনি',
    $r['code'] === 400 && ($r['json']['error'] ?? '') === 'CHUNK_HASH' && $noPart,
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-')
    . ' part_written=' . ($noPart ? 'no' : 'YES!'));

$r = $put($att1, 1, substr($FILE, $CHUNK, $CHUNK),
    ['X-Chunk-Sha256: ' . hash('sha256', substr($FILE, $CHUNK, $CHUNK))]);
$r = $put($att1, 2, substr($FILE, 2 * $CHUNK));
$gate('A12', 'বাকি দুটি টুকরো → done=true', ($r['json']['done'] ?? false) === true
    && (int)($r['json']['received'] ?? 0) === 3,
    'received=' . ($r['json']['received'] ?? '-') . ' next=' . var_export($r['json']['next'] ?? null, true));

// হ্যাশ-বেমানান: ভুল declared হ্যাশ দিয়ে নতুন আপলোদ commit করা হয়
$r = api('file_init.php', ['conversation_id' => $convId, 'file_name' => 'hashbad.jpg',
    'mime_type' => 'image/jpeg', 'size_bytes' => $SIZE,
    'sha256' => str_repeat('a', 64)], $aTok);
$attBad = (string)($r['json']['attachment_id'] ?? '');
$put($attBad, 0, substr($FILE, 0, $CHUNK));
$put($attBad, 1, substr($FILE, $CHUNK, $CHUNK));
$put($attBad, 2, substr($FILE, 2 * $CHUNK));
$r = api('file_commit.php', ['attachment_id' => $attBad], $aTok);
$rowBad = db()->query("SELECT state, sha256 FROM attachments WHERE id='"
    . db()->real_escape_string($attBad) . "'")->fetch_assoc();
$noBlob = !is_file($UPLOADS . '/attachments/' . $attBad . '/blob');
$gate('A13', 'declared sha ভুল → ৪০০ HASH_MISMATCH, blob নেই',
    $r['code'] === 400 && ($r['json']['error'] ?? '') === 'HASH_MISMATCH'
    && ($rowBad['state'] ?? '') === 'failed' && ($rowBad['sha256'] ?? '') === '' && $noBlob,
    'http=' . $r['code'] . ' state=' . ($rowBad['state'] ?? '-')
    . ' blob=' . ($noBlob ? 'নেই' : 'আছে!') . ' dir=' . (is_dir($UPLOADS . '/attachments/' . $attBad) ? '_exists' : 'removed'));

// ---------------------------------------------------------------------------
// A14: happy path commit (A10–A12-এর আপলোদটাই)
// ---------------------------------------------------------------------------
$r = api('file_commit.php', ['attachment_id' => $att1], $aTok);
$attRow = db()->query("SELECT * FROM attachments WHERE id='" . db()->real_escape_string($att1) . "'")->fetch_assoc();
$blob = $UPLOADS . '/attachments/' . $att1 . '/blob';
$partsLeft = glob($UPLOADS . '/attachments/' . $att1 . '/*.part') ?: [];
$gate('A14', 'commit সফল → ready, sha256 মিলেছে, টুকরো মোছা',
    $r['code'] === 200 && ($attRow['state'] ?? '') === 'ready'
    && ($attRow['sha256'] ?? '') === $SHA && is_file($blob) && filesize($blob) === $SIZE
    && count($partsLeft) === 0,
    'state=' . ($attRow['state'] ?? '-') . ' sha_ok=' . (($attRow['sha256'] ?? '') === $SHA)
    . ' blob=' . (is_file($blob) ? filesize($blob) : '-') . 'B parts=' . count($partsLeft));

// ---------------------------------------------------------------------------
// A15–A17: ফাইল-বার্তা + pull + dedupe
// ---------------------------------------------------------------------------
$cid1 = uuid();
$r = api('file_send.php', ['attachment_id' => $att1, 'client_msg_id' => $cid1,
    'body' => 'পরীক্ষার ছবি'], $aTok);
$seq1 = (int)($r['json']['seq'] ?? 0);
$gate('A15', 'file_send → kind=attachment বার্তা, seq=' . $seq1,
    $r['code'] === 200 && $seq1 === 1 && ($r['json']['deduped'] ?? true) === false,
    'http=' . $r['code'] . ' seq=' . $seq1
    . ' att=' . mb_substr(json_encode($r['json']['attachment'] ?? null), 0, 60));

$r = api('messages_pull.php?since_seq=0', null, $bTok);
$msg = null;
foreach (($r['json']['messages'] ?? []) as $m) {
    if (($m['client_id'] ?? '') === $cid1) { $msg = $m; }
}
$att = $msg['attachment'] ?? null;
$gate('A16', 'peer pull → attachment {id,name,size,sha} সহ বার্তা',
    $msg !== null && ($msg['kind'] ?? '') === 'attachment' && is_array($att)
    && ($att['id'] ?? '') === $att1 && (int)($att['size'] ?? 0) === $SIZE
    && ($att['sha256'] ?? '') === $SHA && ($att['name'] ?? '') === 'ছবি-১.jpg',
    'kind=' . ($msg['kind'] ?? '-') . ' att=' . mb_substr(json_encode($att, JSON_UNESCAPED_UNICODE), 0, 90));

$r = api('file_send.php', ['attachment_id' => $att1, 'client_msg_id' => $cid1], $aTok);
$gate('A17', 'একই client_msg_id আবার → deduped, দ্বিতীয় বার্তা নেই',
    $r['code'] === 200 && ($r['json']['deduped'] ?? false) === true && (int)$r['json']['seq'] === $seq1,
    'http=' . $r['code'] . ' deduped=' . var_export($r['json']['deduped'] ?? null, true)
    . ' msgs=' . (int)db()->query("SELECT COUNT(*) c FROM messages WHERE conversation_id='"
    . db()->real_escape_string($convId) . "'")->fetch_assoc()['c']);

// ---------------------------------------------------------------------------
// A18–A21: ডাউনলোড — পূর্ণ, Range, outsider, লুকানো পথ
// ---------------------------------------------------------------------------
$r = api('file_get.php?id=' . rawurlencode($att1), null, $bTok);
$gate('A18', 'সদস্য পূর্ণ ডাউনলোড → বাইট হুবহু মিলেছে', $r['code'] === 200
    && $r['len'] === $SIZE && hash('sha256', $r['body']) === $SHA
    && ($r['headers']['content-type'] ?? '') === 'image/jpeg'
    && ($r['headers']['x-file-sha256'] ?? '') === $SHA,
    'http=' . $r['code'] . ' bytes=' . $r['len'] . ' sha_ok=' . (hash('sha256', $r['body']) === $SHA)
    . ' ct=' . ($r['headers']['content-type'] ?? '-'));

$r = req($GLOBALS['BASE'] . '/file_get.php?id=' . rawurlencode($att1), null, $bTok,
    [CURLOPT_HTTPHEADER => ['Range: bytes=1000000-1000009']]);
$okRange = $r['code'] === 206 && $r['len'] === 10
    && $r['body'] === substr($FILE, 1000000, 10)
    && ($r['headers']['content-range'] ?? '') === 'bytes 1000000-1000009/' . $SIZE;
$gate('A19', 'Range 1000000-1000009 → ২০৬ + Content-Range + সঠিক ১০ বাইট', $okRange,
    'http=' . $r['code'] . ' len=' . $r['len'] . ' cr=' . ($r['headers']['content-range'] ?? '-')
    . ' bytes_ok=' . ($r['body'] === substr($FILE, 1000000, 10)));

$r = req($GLOBALS['BASE'] . '/file_get.php?id=' . rawurlencode($att1), null, $bTok,
    [CURLOPT_HTTPHEADER => ['Range: bytes=5-1']]);
$gate('A20', 'অবৈধ Range (৫–১) → ৪১৬', $r['code'] === 416,
    'http=' . $r['code'] . ' cr=' . ($r['headers']['content-range'] ?? '-'));

$r = api('file_get.php?id=' . rawurlencode($att1), null, $oTok);
$gate('A21', 'outsider ডাউনলোড → ৪০৩ NOT_MEMBER',
    $r['code'] === 403 && ($r['json']['error'] ?? '') === 'NOT_MEMBER',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$direct = req(preg_replace('#/api/?$#', '', $GLOBALS['BASE'])
    . '/uploads/attachments/' . $att1 . '/blob');
// ৪০৩ = `uploads/attachments/.htaccess` (Require all denied); ৪০৪ = মূল
// `.htaccess`-এর RedirectMatch। দুটিই "সরাসরি URL-তে ফাইল নেই" — আসল পরীক্ষা
// হলো বাইটগুলো যেন না-ই পাওয়া যায়।
$gate('A22', 'uploads/…/blob সরাসরি URL → ৪০৩/৪০৪ (ব্লকড)',
    in_array($direct['code'], [403, 404], true) && $direct['len'] !== $SIZE,
    'http=' . $direct['code'] . ' bytes=' . $direct['len']
    . ' url=' . preg_replace('#/api/?$#', '', $GLOBALS['BASE'])
    . '/uploads/attachments/' . substr($att1, 0, 8) . '…/blob');

// ---------------------------------------------------------------------------
// A23: কোটা (৫০০MB/ইউজার) — নকল ready সারি দিয়ে পূর্ণ করে দেখা
// ---------------------------------------------------------------------------
$fake = uuid();
$fakeSize = FILE_QUOTA_BYTES - 1048576;
db()->query("INSERT INTO attachments (id, conversation_id, uploader_user_id, kind,
    file_name, mime_type, size_bytes, chunk_size, chunk_count, state, storage_path)
  VALUES ('$fake','$convId','$aId','document','fake.bin','application/octet-stream',
          $fakeSize," . (int)FILE_CHUNK_SIZE . ",1,'ready','x')");
$r = api('file_init.php', ['conversation_id' => $convId, 'file_name' => 'c.jpg',
    'mime_type' => 'image/jpeg', 'size_bytes' => 5 * 1048576], $aTok);
$gate('A23', 'কোটা ৫০০MB পূর্ণ → ৫০৭ QUOTA_FULL',
    $r['code'] === 507 && ($r['json']['error'] ?? '') === 'QUOTA_FULL',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-') . ' msg='
    . mb_substr((string)($r['json']['message'] ?? ''), 0, 40));
db()->query("DELETE FROM attachments WHERE id='" . db()->real_escape_string($fake) . "'");

// ---------------------------------------------------------------------------
// A24: ২৪ ঘণ্টা পুরোনো অসমাপ্ত আপলোদ → পরের init-এ purge (ডিস্কসহ)
// ---------------------------------------------------------------------------
$stale = uuid();
db()->query("INSERT INTO attachments (id, conversation_id, uploader_user_id, kind,
    file_name, mime_type, size_bytes, chunk_size, chunk_count, state, created_at)
  VALUES ('$stale','$convId','$aId','document','stale.bin','application/octet-stream',
          2048," . (int)FILE_CHUNK_SIZE . ",1,'uploading',DATE_SUB(NOW(), INTERVAL 25 HOUR))");
@mkdir($UPLOADS . '/attachments/' . $stale, 0775, true);
file_put_contents($UPLOADS . '/attachments/' . $stale . '/00000.part', 'xx');
api('file_init.php', ['conversation_id' => $convId, 'file_name' => 'd.jpg',
    'mime_type' => 'image/jpeg', 'size_bytes' => 4096], $bTok);   // এই কলেই purge চলে
$goneRow = (int)db()->query("SELECT COUNT(*) c FROM attachments WHERE id='"
    . db()->real_escape_string($stale) . "'")->fetch_assoc()['c'];
$gate('A24', '২৫ ঘণ্টা পুরোনো uploading → পরের init-ে সারি+ডিস্ক মুছে যায়',
    $goneRow === 0 && !is_dir($UPLOADS . '/attachments/' . $stale),
    'row_left=' . $goneRow . ' dir=' . (is_dir($UPLOADS . '/attachments/' . $stale) ? 'exists' : 'removed'));

// ---------------------------------------------------------------------------
// A25: কথোপকথন থেকে বের হয়ে গেলে আর ফাইল পড়া যায় না
// ---------------------------------------------------------------------------
db()->query("UPDATE conversation_members SET left_at = NOW() WHERE conversation_id='"
    . db()->real_escape_string($convId) . "' AND user_id='" . db()->real_escape_string($bId) . "'");
$r = api('file_get.php?id=' . rawurlencode($att1), null, $bTok);
$gate('A25', 'left_at বসানো সদস্যের ডাউনলোড → ৪০৩',
    $r['code'] === 403, 'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

// ---------------------------------------------------------------------------
// A26a: F১১-এর বাকি অর্ধ — বার্তা-নেই `ready` ফাইল + ডিস্ক-কপি পরের আপলোদের
//       সঙ্গে সঙ্গেই যায় (লাইভ পথ: `file_init.php` আমর্টাইজড পার্জ), বার্তা-যুক্তটি থাকে
// ---------------------------------------------------------------------------
$orphan = uuid();
db()->query("INSERT INTO attachments (id, conversation_id, uploader_user_id, kind,
    file_name, mime_type, size_bytes, chunk_size, chunk_count, state, storage_path, committed_at)
  VALUES ('$orphan','$convId','$aId','document','orphan.bin','application/octet-stream',
          4096," . (int)FILE_CHUNK_SIZE . ",1,'ready','x',DATE_SUB(NOW(), INTERVAL 2 HOUR))");
@mkdir($UPLOADS . '/attachments/' . $orphan, 0775, true);
file_put_contents($UPLOADS . '/attachments/' . $orphan . '/00000.part', 'xx');
$r = api('file_init.php', ['conversation_id' => $convId, 'file_name' => 'purgetrig.jpg',
    'mime_type' => 'image/jpeg', 'size_bytes' => 4096], $aTok);
$orphRow = (int)db()->query("SELECT COUNT(*) c FROM attachments WHERE id='"
    . db()->real_escape_string($orphan) . "'")->fetch_assoc()['c'];
$keptRow = (int)db()->query("SELECT COUNT(*) c FROM attachments WHERE id='"
    . db()->real_escape_string($att1) . "'")->fetch_assoc()['c'];
$gate('A26a', 'বার্তা-নেই ready (২ঘণ্টা পুরোনো) → লাইভ init-ে সারি+ডিস্ক মোছে',
    $r['code'] === 200 && $orphRow === 0 && !is_dir($UPLOADS . '/attachments/' . $orphan),
    'init=' . $r['code'] . ' orphan_left=' . $orphRow
    . ' dir=' . (is_dir($UPLOADS . '/attachments/' . $orphan) ? 'exists' : 'removed')
    . ' referenced_left=' . $keptRow);
// সাময়িক init-এর সারিটিও এখন খালি-ডির—পরে wipe সামলাবে
$newInit = (string)($r['json']['attachment_id'] ?? '');
if ($newInit !== '') {
    @array_map('unlink', glob($UPLOADS . '/attachments/' . $newInit . '/*') ?: []);
    @rmdir($UPLOADS . '/attachments/' . $newInit);
}

// ---------------------------------------------------------------------------
// A26b: ইউজার-ডিলিটের আগে `file_purge_user_files` — FK CASCADE সারি নেয়,
//       ডিস্ক-কপি রেখে দেয় না (অ্যাডমিন users.php-এর ফ্লো; কল-সাইড PATH: UPLOAD_DIR)
// ---------------------------------------------------------------------------
$cliUploads = rtrim(UPLOAD_DIR, '/\\');           // এই প্রসেসের আপলোড-রুট
$delUid = uuid();
$st = db()->prepare("INSERT INTO users (id, email, full_name, role, password_hash)
                     VALUES (?, 'file_del_test@invalid.local', 'TEST-ডিলিট', 'teacher', 'x')");
$st->bind_param('s', $delUid);
$st->execute();
$st->close();
$delAtt = uuid();
db()->query("INSERT INTO attachments (id, conversation_id, uploader_user_id, kind,
    file_name, mime_type, size_bytes, chunk_size, chunk_count, state, storage_path, committed_at)
  VALUES ('$delAtt','$convId','$delUid','document','del.bin','application/octet-stream',
          2048," . (int)FILE_CHUNK_SIZE . ",1,'ready','x',NOW())");
@mkdir($cliUploads . '/attachments/' . $delAtt, 0775, true);
file_put_contents($cliUploads . '/attachments/' . $delAtt . '/00000.part', 'yy');
$res = file_purge_user_files($delUid);
$gate('A26b', 'ইউজার-মোছার আগে তার ফাইল-সারি+ডিস্ক-কপি যায় (F১১ হুক)',
    $res['rows'] === 1 && $res['bytes'] === 2048
    && !is_dir($cliUploads . '/attachments/' . $delAtt),
    'rows=' . $res['rows'] . ' bytes=' . $res['bytes']
    . ' dir=' . (is_dir($cliUploads . '/attachments/' . $delAtt) ? 'exists' : 'removed'));
db()->query("DELETE FROM users WHERE id='" . db()->real_escape_string($delUid) . "'");

// ---------------------------------------------------------------------------
// A26c: "রো আছে, ডিস্কে blob নেই" ধরা + `failed` চিহ্ন (ভাঙা-ফাইল কার্ডের ভিত)
//       — গেট **নিজের সারিটুকুই** ছুঁয় (`$only` প্যারামিটারের কারণ এটিই পরীক্ষা)
// ---------------------------------------------------------------------------
$brk = uuid();
db()->query("INSERT INTO attachments (id, conversation_id, uploader_user_id, kind,
    file_name, mime_type, size_bytes, chunk_size, chunk_count, state, storage_path, committed_at)
  VALUES ('$brk','$convId','$aId','document','broken.bin','application/octet-stream',
          1024," . (int)FILE_CHUNK_SIZE . ",1,'ready','attachments/$brk/blob',NOW())");
$detected = in_array($brk, file_missing_blobs(), true);
$marked = file_mark_missing_failed([$brk]);
$row = db()->prepare("SELECT state FROM attachments WHERE id = ?");
$row->bind_param('s', $brk);
$row->execute();
$stateNow = (string)($row->get_result()->fetch_assoc()['state'] ?? '-');
$row->close();
$gate('A26c', 'blob-নেই ready → ধরা + শুধু সেই সারিই failed (অ্যাপ ভাঙা ট্যাপ দেবে না)',
    $detected && $marked === 1 && $stateNow === 'failed',
    'detected=' . var_export($detected, true) . ' marked=' . $marked . ' state=' . $stateNow);
db()->query("DELETE FROM attachments WHERE id='" . db()->real_escape_string($brk) . "'");

// ---------------------------------------------------------------------------
// A26: পরিষ্কার-সবশেষে — সাময়িক ডেটা/ডিস্ক মোছা, আসল হিসাব অক্ষত
// ---------------------------------------------------------------------------
$attBefore = (int)db()->query('SELECT COUNT(*) c FROM attachments')->fetch_assoc()['c'];
wipe();
$leftAtt = (int)db()->query('SELECT COUNT(*) c FROM attachments')->fetch_assoc()['c'];
$leftConv = (int)db()->query('SELECT COUNT(*) c FROM conversations')->fetch_assoc()['c'];
$leftMsg  = (int)db()->query('SELECT COUNT(*) c FROM messages')->fetch_assoc()['c'];
$leftUser = (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'];
$dirs     = glob($UPLOADS . '/attachments/*') ?: [];
// আসল ফাইল হারায়নি? (বার্তা-যুক্ত স্ন্যাপশট-সেটের প্রতিটি আইডি এখনো থাকতে হবে)
$missing = 0;
foreach ($snapLiveIds as $id) {
    $c = (int)db()->query("SELECT COUNT(*) c FROM attachments WHERE id='"
        . db()->real_escape_string($id) . "'")->fetch_assoc()['c'];
    if ($c === 0) { $missing++; }
}
$testAttLeft = (int)db()->query("SELECT COUNT(*) c FROM attachments a
    JOIN users u ON u.id = a.uploader_user_id
   WHERE u.email LIKE 'file\\_%test@invalid.local'")->fetch_assoc()['c'];
$gate('A26', 'সাময়িক সব মোছা; বার্তা-যুক্ত আসল ফাইল অক্ষত (F১১-পার্জ-নিরাপদ)',
    $testAttLeft === 0 && $missing === 0 && $leftConv === $snapConvs
    && $leftMsg === $snapMsgs && $leftUser === $snapUsers,
    'att=' . $attBefore . '→' . $leftAtt . ' test_left=' . $testAttLeft
    . ' live_missing=' . $missing . '/' . count($snapLiveIds)
    . ' conv=' . $snapConvs . '→' . $leftConv . ' msg=' . $snapMsgs . '→' . $leftMsg
    . ' users=' . $snapUsers . '→' . $leftUser . ' dirs=' . count($dirs));

echo PHP_EOL . ($fails === 0 ? 'FILE_GATES_PASS' : 'FILE_GATE_FAILURES=' . $fails) . PHP_EOL;
exit($fails === 0 ? 0 : 1);
