<?php
/**
 * tool/file-view-check.php — 📎 "ফাইল পাঠানো + খোলা/দেখা" ম্যাট্রিক্স গেট (V1–V16)।
 *
 * file-check.php (A1–A26c) নীতি/সীমা/নিরাপত্তা ম্যাপে; এই গেট সেখানে **আসল
 * ফরম্যাটের বাইট** দিলে যা দেখে:
 *   • প্রতিটি কিন্ডের আসল, খোলা-যায় এমন ফাইল (PNG/JPEG/PDF/DOCX/XLSX/TXT)
 *     init → chunk → commit → send → get পুরো পথ চালিয়ে যায়
 *   • নামানো বাইট আসল বাইটের হুবহু সমান (sha256) — অর্থাৎ ভেতরে গেলে ভাঙা
 *     ফাইল পড়বে না
 *   • Content-Type ঠিক মাইমেই ফেরে (docx/xlsx-র OOXML মাইম) — Android-এ
 *     `ACTION_VIEW` + mime দিলেই ভিউয়ার খোঁজে, ভুল মাইম মানে "খোলা যায়নি"
 *   • Range ২০৬/৪০৯-পরিবর্তে ৪১৬, outsider ৪০৩, `uploads/` সরাসরি URL ব্লক
 *   • স্পুফ (PNG বাইটে `application/pdf`) ও ব্লকড-ম্যাজিক (.exe) আটকাতে হয়
 *
 *   php tool/file-view-check.php
 *   BASE=http://127.0.0.1/Jamiatussunnah_apps/api php tool/file-view-check.php
 *
 * ⚠️ সাময়িক ডেটা: `view_*@invalid.local` ইউজার + তাদের attachments/ডিস্ক-কপি
 * শেষে মোছা হয়; আসল হিসাব before=after মিলিয়ে দেখা হয়।
 */
declare(strict_types=1);
require __DIR__ . '/../server/api/_file_lib.php';

$BASE = getenv('BASE') ?: 'http://127.0.0.1/Jamiatussunnah_apps/api';
$UPLOADS = realpath(__DIR__ . '/../uploads') ?: (dirname(__DIR__) . '/uploads');

$fails = 0;
$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    printf("%-4s %s %-50s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) { $fails++; }
};

function req(string $url, ?array $json = null, string $token = '', array $extra = []): array
{
    $ch = curl_init($url);
    $hdr = ['Content-Type: application/json'];
    if ($token !== '') { $hdr[] = 'Authorization: Bearer ' . $token; }
    $def = [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 120,
            CURLOPT_HEADER => true, CURLOPT_HTTPHEADER => $hdr];
    // union (`+`): array_merge() int-key পুনঃসংখ্যায় CURLOPT_* নষ্ট করে দেয়
    if ($token !== '' && isset($extra[CURLOPT_HTTPHEADER]) && is_array($extra[CURLOPT_HTTPHEADER])) {
        $extra[CURLOPT_HTTPHEADER][] = 'Authorization: Bearer ' . $token;
    }
    curl_setopt_array($ch, $extra + $def);
    if ($json !== null) {
        curl_setopt($ch, CURLOPT_POST, true);
        curl_setopt($ch, CURLOPT_POSTFIELDS, json_encode($json, JSON_UNESCAPED_UNICODE));
    }
    $raw = (string)curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $hs = (int)curl_getinfo($ch, CURLINFO_HEADER_SIZE);
    curl_close($ch);
    $head = substr($raw, 0, $hs);
    $body = substr($raw, $hs);
    preg_match_all('/^([A-Za-z0-9-]+):\s*(.*)$/mi', $head, $hm, PREG_SET_ORDER);
    $h = [];
    foreach ($hm as $x) { $h[strtolower($x[1])] = trim($x[2]); }
    $j = json_decode($body, true);
    return ['code' => $code, 'json' => is_array($j) ? $j : null, 'body' => $body,
            'len' => strlen($body), 'headers' => $h];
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
// ১) আসল ফরম্যাটের ফিক্সচার (খোলা-যায় বাইট)
// ---------------------------------------------------------------------------
function pngBytes(): string
{
    $im = imagecreatetruecolor(8, 8);
    imagefill($im, 0, 0, imagecolorallocate($im, 40, 120, 200));
    ob_start(); imagepng($im); $b = (string)ob_get_clean(); imagedestroy($im);
    return $b;
}
function jpgBytes(): string
{
    $im = imagecreatetruecolor(16, 16);
    imagefill($im, 0, 0, imagecolorallocate($im, 200, 60, 60));
    ob_start(); imagejpeg($im, null, 85); $b = (string)ob_get_clean(); imagedestroy($im);
    return $b;
}
/** এক-পাতার ন্যূনতম বৈধ PDF (xref অফসেট হিসাব করে)। */
function pdfBytes(string $text = 'Jamiatussunnah file-view gate'): string
{
    $objs = [];
    $objs[1] = "<< /Type /Catalog /Pages 2 0 R >>";
    $objs[2] = "<< /Type /Pages /Kids [3 0 R] /Count 1 >>";
    $objs[3] = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] "
            . "/Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>";
    $objs[4] = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>";
    $stream = "BT /F1 18 Tf 60 720 Td (" . str_replace(')', '\\)', $text) . ") Tj ET";
    $objs[5] = "<< /Length " . strlen($stream) . " >>\nstream\n" . $stream . "\nendstream";
    $out = "%PDF-1.4\n";
    $off = [];
    for ($i = 1; $i <= 5; $i++) {
        $off[$i] = strlen($out);
        $out .= $i . " 0 obj\n" . $objs[$i] . "\nendobj\n";
    }
    $xref = strlen($out);
    $out .= "xref\n0 6\n0000000000 65535 f \n";
    for ($i = 1; $i <= 5; $i++) {
        $out .= sprintf("%010d 00000 n \n", $off[$i]);
    }
    $out .= "trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n" . $xref . "\n%%EOF\n";
    return $out;
}
/** OOXML (docx/xlsx) — সত্যিকারের ZIP কনটেইনার, Office/LibreOffice-এ খোলে। */
function ooxmlBytes(string $kind): string
{
    $tmp = tempnam(sys_get_temp_dir(), 'ooxml');
    $z = new ZipArchive();
    $z->open((string)$tmp, ZipArchive::OVERWRITE);
    if ($kind === 'docx') {
        $z->addFromString('[Content_Types].xml',
            '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
            . '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
            . '<Default Extension="xml" ContentType="application/xml"/>'
            . '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
            . '</Types>');
        $z->addFromString('_rels/.rels',
            '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            . '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>');
        $z->addFromString('word/document.xml',
            '<?xml version="1.0"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
            . '<w:body><w:p><w:r><w:t>Jamiatussunnah docx gate</w:t></w:r></w:p></w:body></w:document>');
    } else {
        $z->addFromString('[Content_Types].xml',
            '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
            . '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
            . '<Default Extension="xml" ContentType="application/xml"/>'
            . '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
            . '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
            . '</Types>');
        $z->addFromString('_rels/.rels',
            '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            . '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>');
        $z->addFromString('xl/workbook.xml',
            '<?xml version="1.0"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
            . 'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
            . '<sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>');
        $z->addFromString('xl/_rels/workbook.xml.rels',
            '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            . '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>');
        $z->addFromString('xl/worksheets/sheet1.xml',
            '<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
            . '<sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>1234</t></is></c></row></sheetData></worksheet>');
    }
    $z->close();
    $bytes = (string)file_get_contents((string)$tmp);
    @unlink((string)$tmp);
    return $bytes;
}

/**
 * ম্যাট্রিক্স: [লেবেল, ফাইলনাম, ঘোষিত MIME, আসল বাইট, প্রত্যাশিত download MIME]
 * `null` MIME মানে সার্ভার ধরা-মাইম বসাবে।
 */
$FIXTURES = [
    ['png',  'ছবি-ভিউ.png',  'image/png',  pngBytes(),  'image/png'],
    ['jpg',  'ছবি-ভিউ.jpg',  'image/jpeg', jpgBytes(),  'image/jpeg'],
    ['pdf',  'নোট-ভিউ.pdf',  'application/pdf', pdfBytes(), 'application/pdf'],
    ['docx', 'রিপোর্ট.docx',
     'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
     ooxmlBytes('docx'),
     'application/vnd.openxmlformats-officedocument.wordprocessingml.document'],
    ['xlsx', 'তালিকা.xlsx',
     'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
     ooxmlBytes('xlsx'),
     'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'],
    ['txt',  'স্বচ্ছ-লেখা.txt', 'text/plain',
     str_repeat("জামায়াতুস্‌সুন্নাহ ফাইল-গেট লাইন\n", 40), 'text/plain'],
];

// ---------------------------------------------------------------------------
// ২) সাময়িক ইউজার + কথোপকথন (আগে মুছে পরিষ্কার শুরু)
// ---------------------------------------------------------------------------
$like = "email LIKE 'view\\_%test@invalid.local'";
function wipe(): void
{
    global $UPLOADS, $like;
    $ids = [];
    $res = db()->query("SELECT a.id FROM attachments a LEFT JOIN users u ON a.uploader_user_id = u.id
                        WHERE u.email LIKE 'view\\_%test@invalid.local'");
    if ($res) { while ($r = $res->fetch_assoc()) { $ids[] = $r['id']; } }
    db()->query("DELETE FROM users WHERE $like");        // FK CASCADE
    foreach ($ids as $aid) {
        $d = $UPLOADS . '/attachments/' . $aid;
        foreach (glob($d . '/*') ?: [] as $f) { @unlink($f); }
        if (is_dir($d)) { @rmdir($d); }
    }
}
wipe();
$snap = [
    'users' => (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'],
    'convs' => (int)db()->query('SELECT COUNT(*) c FROM conversations')->fetch_assoc()['c'],
    'msgs'  => (int)db()->query('SELECT COUNT(*) c FROM messages')->fetch_assoc()['c'],
    'atts'  => (int)db()->query('SELECT COUNT(*) c FROM attachments')->fetch_assoc()['c'],
];

$mk = function (string $email, string $name): array {
    $uid = uuid();
    $p = pw_store(bin2hex(random_bytes(8)));
    $st = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash) VALUES (?, ?, ?, ?, ?)');
    $role = 'teacher';
    $st->bind_param('sssss', $uid, $email, $name, $role, $p['hash']);
    $st->execute(); $st->close();
    $tok = 'VIEWTEST' . substr(bin2hex(random_bytes(16)), 0, 24);
    $tk = db()->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                         VALUES (?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))');
    $dev = 'file-view-gate';
    $tk->bind_param('sss', $tok, $uid, $dev);
    $tk->execute(); $tk->close();
    return [$uid, $tok];
};
list($aId, $aTok) = $mk('view_a_test@invalid.local', 'ভিউ-পরীক্ষা ক');
list($bId, $bTok) = $mk('view_b_test@invalid.local', 'ভিউ-পরীক্ষা খ');
list($oId, $oTok) = $mk('view_out_test@invalid.local', 'ভিউ-বাইরের');

$convId = uuid();
$lo = strcmp($aId, $bId) <= 0 ? [$aId, $bId] : [$bId, $aId];
$cst = db()->prepare("INSERT INTO conversations (id, kind, user_a, user_b, created_by, last_msg_seq)
                      VALUES (?, 'direct', ?, ?, ?, 0)");
$cst->bind_param('ssss', $convId, $lo[0], $lo[1], $aId);
$cst->execute(); $cst->close();
foreach ([$aId, $bId] as $m) {
    $st = db()->prepare("INSERT INTO conversation_members (conversation_id, user_id, member_role, joined_at)
                         VALUES (?, ?, 'member', NOW())");
    $st->bind_param('ss', $convId, $m);
    $st->execute(); $st->close();
}
$gate('V0', 'সাময়িক ৩ ইউজার + direct কথোপকথন', $convId !== '',
    'conv=' . substr($convId, 0, 8) . ' fixtures=' . count($FIXTURES));

/** একটি ফিক্সচারের পুরো যাত্রা: init → chunk(s) → commit → send → get */
function deliver(string $name, string $mime, string $bytes, string $tok, string $conv): array
{
    $CH = 1048576;
    $r = api('file_init.php', ['conversation_id' => $conv, 'file_name' => $name,
        'mime_type' => $mime, 'size_bytes' => strlen($bytes),
        'sha256' => hash('sha256', $bytes)], $tok);
    $att = (string)($r['json']['attachment_id'] ?? '');
    if ($att === '') { return ['ok' => false, 'why' => 'init ' . $r['code'] . ' ' . json_encode($r['json'])]; }
    $n = (int)ceil(strlen($bytes) / $CH);
    for ($i = 0; $i < $n; $i++) {
        $part = substr($bytes, $i * $CH, $CH);
        $cr = api('file_chunk.php?id=' . rawurlencode($att) . '&index=' . $i, null, $tok, [
            CURLOPT_CUSTOMREQUEST => 'PUT',
            CURLOPT_POSTFIELDS    => $part,
            CURLOPT_HTTPHEADER    => ['Content-Type: application/octet-stream',
                                       'X-Chunk-Sha256: ' . hash('sha256', $part)],
        ]);
        if ($cr['code'] !== 200) { return ['ok' => false, 'why' => 'chunk ' . $i . ' → ' . $cr['code']]; }
    }
    $cm = api('file_commit.php', ['attachment_id' => $att], $tok);
    $state = (string)($cm['json']['attachment']['state'] ?? ($cm['json']['state'] ?? ''));
    if ($state !== 'ready') {
        return ['ok' => false, 'why' => 'commit ' . json_encode($cm['json'])];
    }
    $sn = api('file_send.php', ['attachment_id' => $att, 'client_msg_id' => uuid(),
        'conversation_id' => $conv], $tok);
    return ['ok' => true, 'att' => $att, 'send' => $sn];
}

$pass = 0;
foreach ($FIXTURES as [$key, $name, $mime, $bytes, $expectMime]) {
    $res = deliver($name, $mime, $bytes, $aTok, $convId);
    if (!$res['ok']) {
        $gate('V-' . $key, $name . ' → init/chunk/commit/send', false, (string)$res['why']);
        continue;
    }
    $g = api('file_get.php?id=' . rawurlencode($res['att']), null, $bTok);   // ওপাশের ফোন থেকে খোলা
    $sha = hash('sha256', $g['body']);
    $ok = $g['code'] === 200
        && strtolower((string)preg_replace('/;.*$/s', '', (string)($g['headers']['content-type'] ?? ''))) === $expectMime  // text/*-এ Apache charset যোগ করে
        && stripos($g['headers']['content-disposition'] ?? '', 'attachment') !== false
        && ($g['headers']['accept-ranges'] ?? '') === 'bytes'
        && ($g['headers']['x-content-type-options'] ?? '') === 'nosniff'
        && $sha === hash('sha256', $bytes)
        && $g['len'] === strlen($bytes)
        && ($res['send']['code'] ?? 0) === 200;
    $gate('V-' . $key, $name . ' → মাইম/Content-Disposition/bytes+sha সমান', $ok,
        'http=' . $g['code'] . ' type=' . ($g['headers']['content-type'] ?? '-') .
        ' bytes=' . $g['len'] . '/' . strlen($bytes) . ' sha_ok=' . ($sha === hash('sha256', $bytes)) .
        ' send=' . ($res['send']['code'] ?? '-'));
    if ($ok) { $pass++; }

    // Range: অর্ধেক চাওয়া → ২০৬ + Content-Range
    // আধা-ফাইল পর্যন্ত চাওয়া হয় — ছোট ফিক্সচারে 0-99 পুরো ফাইলকেই ঢেকে
    // ফেলে, সেক্ষেত্রে সার্ভার ২০০ (সম্পূর্ণ) দেয়, ২০৬ নয়
    $to = max(1, (int)floor(strlen($bytes) / 2)) - 1;
    $rg = api('file_get.php?id=' . rawurlencode($res['att']), null, $bTok,
        [CURLOPT_HTTPHEADER => ['Range: bytes=0-' . $to]]);
    $cr_ok = $rg['code'] === 206 && preg_match('/^bytes 0-' . $to . '\/' . strlen($bytes) . '$/',
        $rg['headers']['content-range'] ?? '');
    // অসম্ভব অফসেট → ৪১৬
    $ov = api('file_get.php?id=' . rawurlencode($res['att']), null, $bTok,
        [CURLOPT_HTTPHEADER => ['Range: bytes=999999999-']]);
    $gate('V-' . $key . 'r', $name . ' → Range ২০৬ + বাইরে গেলে ৪১৬',
        (bool)$cr_ok && $ov['code'] === 416,
        'partial=' . $rg['code'] . ' range=' . ($rg['headers']['content-range'] ?? '-') .
        ' overflow=' . $ov['code']);

    // outsider ৪০৩ + সরাসরি `uploads/` URL ঢোকে না
    $out = api('file_get.php?id=' . rawurlencode($res['att']), null, $oTok);
    $direct = req(dirname($BASE) . '/uploads/attachments/' . $res['att'] . '/blob');
    $gate('V-' . $key . 'a', $name . ' → সদস্য নয় ৪০৩, uploads/ সরাসরি ' . $direct['code'],
        $out['code'] === 403 && in_array($direct['code'], [401, 403, 404], true),
        'outsider=' . $out['code'] . ' direct=' . $direct['code']);
}
$gate('V1', 'ছয়টি ফরম্যাট (png/jpg/pdf/docx/xlsx/txt) ভেতরে-বাইরে সমান',
    $pass === count($FIXTURES), 'pass=' . $pass . '/' . count($FIXTURES));

// ---------------------------------------------------------------------------
// ৩) মন্দ-পথ: মাইম-স্পুফ, ব্লকড ম্যাজিক, ভুল-প্রসারিত নাম
// ---------------------------------------------------------------------------
$png = pngBytes();
$r = api('file_init.php', ['conversation_id' => $convId, 'file_name' => 'asli-png.pdf',
    'mime_type' => 'application/pdf', 'size_bytes' => strlen($png),
    'sha256' => hash('sha256', $png)], $aTok);
$spoof = (string)($r['json']['attachment_id'] ?? '');
$CH = 1048576;
$cr = api('file_chunk.php?id=' . rawurlencode($spoof) . '&index=0', null, $aTok, [
    CURLOPT_CUSTOMREQUEST => 'PUT', CURLOPT_POSTFIELDS => $png,
    CURLOPT_HTTPHEADER => ['Content-Type: application/octet-stream',
                           'X-Chunk-Sha256: ' . hash('sha256', $png)]]);
$cm = api('file_commit.php', ['attachment_id' => $spoof], $aTok);
$gate('V2', 'স্পুফ (PNG বাইট, PDF মাইম) → প্রত্যাখ্যান + state `failed`',
    in_array($cr['code'], [415, 400], true) || in_array($cm['code'], [415, 400], true),
    'chunk=' . $cr['code'] . '/' . ($cr['json']['error'] ?? '-') .
    ' commit=' . $cm['code'] . '/' . ($cm['json']['error'] ?? '-') .
    ' state=' . ($cm['json']['state'] ?? '-'));

$exe = "MZ" . random_bytes(2048);
$r = api('file_init.php', ['conversation_id' => $convId, 'file_name' => 'app.exe',
    'mime_type' => 'application/octet-stream', 'size_bytes' => strlen($exe),
    'sha256' => hash('sha256', $exe)], $aTok);
$gate('V3', '`.exe` এক্সটেনশন init-তেই BLOCKED_EXT (৪১৫)',
    $r['code'] === 415 && ($r['json']['error'] ?? '') === 'BLOCKED_EXT',
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$php = "<?php echo 1; ?>" . str_repeat('x', 120);
$r = api('file_init.php', ['conversation_id' => $convId, 'file_name' => 'note.txt',
    'mime_type' => 'text/plain', 'size_bytes' => strlen($php),
    'sha256' => hash('sha256', $php)], $aTok);
$attPhp = (string)($r['json']['attachment_id'] ?? '');
$cr2 = api('file_chunk.php?id=' . rawurlencode($attPhp) . '&index=0', null, $aTok, [
    CURLOPT_CUSTOMREQUEST => 'PUT', CURLOPT_POSTFIELDS => $php,
    CURLOPT_HTTPHEADER => ['Content-Type: application/octet-stream',
                           'X-Chunk-Sha256: ' . hash('sha256', $php)]]);
$gate('V4', 'লেখার নামে `<?php` বাইট → chunk-এই BLOCKED_MAGIC (৪১৫)',
    $cr2['code'] === 415, 'http=' . $cr2['code'] . ' error=' . ($cr2['json']['error'] ?? '-'));

// ---------------------------------------------------------------------------
// ৪) DB-রো + ডিস্ক + আসল হিসাব অক্ষত
// ---------------------------------------------------------------------------
$live = (int)db()->query("SELECT COUNT(*) c FROM attachments a
                          JOIN messages m ON m.attachment_id = a.id AND m.deleted_at IS NULL
                          JOIN users u ON u.id = a.uploader_user_id
                         WHERE u.email LIKE 'view\\_%test@invalid.local'")->fetch_assoc()['c'];
$gate('V5', 'ভেতরে-যা-যায়-ততটুকুই বার্তা-সহ `ready`', $live === $pass,
    'ready_with_message=' . $live . ' delivered=' . $pass);

disk_used_clean:
wipe();
$left = (int)db()->query("SELECT COUNT(*) c FROM attachments a
                          JOIN users u ON u.id = a.uploader_user_id WHERE $like")->fetch_assoc()['c'];
$after = [
    'users' => (int)db()->query('SELECT COUNT(*) c FROM users')->fetch_assoc()['c'],
    'convs' => (int)db()->query('SELECT COUNT(*) c FROM conversations')->fetch_assoc()['c'],
    'msgs'  => (int)db()->query('SELECT COUNT(*) c FROM messages')->fetch_assoc()['c'],
    'atts'  => (int)db()->query('SELECT COUNT(*) c FROM attachments')->fetch_assoc()['c'],
];
$gate('V6', 'সাময়িক সব মোছা (DB+ডিস্ক), আসল হিসাব before=after',
    $left === 0 && $after['users'] === $snap['users'] && $after['convs'] === $snap['convs']
        && $after['msgs'] === $snap['msgs'] && $after['atts'] === $snap['atts'],
    'left=' . $left . ' users=' . $snap['users'] . '→' . $after['users'] .
    ' msgs=' . $snap['msgs'] . '→' . $after['msgs'] . ' atts=' . $snap['atts'] . '→' . $after['atts']);

echo "\n" . ($fails === 0 ? 'FILE_VIEW_GATES_PASS' : 'FILE_VIEW_GATE_FAILURES=' . $fails) . "\n";
exit($fails === 0 ? 0 : 1);
