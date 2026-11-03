<?php
/**
 * GET file_get.php?id=<attachment_id>   (Range: bytes=a-b সমর্থিত)
 * হেডার: Authorization: Bearer <token>
 * → 200 (পুরো ফাইল) / 206 (অংশ) / 403 NOT_MEMBER / 404 NO_FILE / 409 NOT_READY
 *
 * `uploads/` URL-থেকে ব্লকড (মূল `.htaccess`: RedirectMatch 404), তাই এটিই
 * ফাইল নামানোর একমাত্র পথ — আর এখানে তিনটি জিনিস একসঙ্গে ঘটে:
 *  1. **পরিচয়** — Bearer টোকেন (`require_user()`);
 *  2. **অনুমতি** — ফাইলের কথোপকথনে সক্রিয় সদস্যপদ; না মিললে 403।
 *     ফাইল-id/লিংক জানা = অনুমতি নয় (গ্রুপ থেকে বের হওয়া সদস্যও পায় না)।
 *  3. **Range** — ছোট ফোন-স্টোরেজে বড় ফাইল অর্ধেক থেকে চালিয়ে নামানোর জন্য,
 *     আর ভিডিও/অডিও প্রগ্রেসিভ প্লে। একটিই Range দস্তুর সমর্থিত; ভিন্ন-ফরম্যাট
 *     বা unsatisfiable হলে যথাক্রমে পুরো ফাইল / 416।
 *
 * ফাইল কখনো একসাথে মেমোরিতে ওঠে না — 256KB ব্লকে স্ট্রিম হয়।
 */
require_once __DIR__ . '/_file_lib.php';

$user = require_user();
$id   = file_id_param($_GET['id'] ?? ($_GET['attachment_id'] ?? ''));

$att = file_attachment($id);
file_attachment_access($user, $att, false);   // সদস্যপদই যথেষ্ট; মালিকানা নয়
if ((string)$att['state'] !== 'ready') {
    fail('NOT_READY', 'ফাইলটি এখনো প্রস্তুত নয়', 409);
}

$abs  = realpath(UPLOAD_DIR . '/' . str_replace('/', DIRECTORY_SEPARATOR,
    (string)$att['storage_path']));
$root = realpath(UPLOAD_DIR);
if ($abs === false || $root === false
    || strncmp($abs, $root . DIRECTORY_SEPARATOR, strlen($root) + 1) !== 0
    || !is_file($abs)) {
    fail('NOT_FOUND', 'ফাইলটি ডিস্কে নেই', 404);
}

$size = (int)filesize($abs);
$mime = (string)$att['mime_type'];
// ⚠️ ডিলিমিটার `#` থাকলে ক্যারেক্টার-ক্লাসের ভেতরের `#`-ই প্যাটার্ন শেষ করে
 // দিত (MIME টোকেনে `$&^`-এর মতো চিহ্নও আছে) — ফলে `~...~` ব্যবহার করা হলো
// আর ক্লাসটি সহজ রাখা হলো: অক্ষর/সংখ্যা/`.+-`।
if ($mime === '' || !preg_match('~^[A-Za-z0-9.+-]+/[A-Za-z0-9.+-]+$~', $mime)) {
    $mime = 'application/octet-stream';
}

// --- Range: "bytes=0-1023" (একটিই; একাধিক/ওপেন-এন্ড সাপোর্টেড নয়) ---
$start = 0;
$end   = $size - 1;
$partial = false;
$range = trim((string)($_SERVER['HTTP_RANGE'] ?? ''));
if ($range !== '' && preg_match('/^bytes=(\d*)-(\d*)$/', $range, $m)) {
    if ($m[1] !== '' && $m[2] !== '') {
        $start = (int)$m[1];
        $end   = (int)$m[2];
    } elseif ($m[1] !== '') {          // "bytes=500-" → শেষ অবধি
        $start = (int)$m[1];
        $end   = $size - 1;
    } elseif ($m[2] !== '') {          // "bytes=-200" → শেষ ২০০ বাইট
        $start = max(0, $size - (int)$m[2]);
        $end   = $size - 1;
    }
    if ($start > $end || $start >= $size) {
        header('Content-Range: bytes */' . $size);
        http_response_code(416);
        exit;
    }
    $end = min($end, $size - 1);
    $partial = ($start > 0) || ($end < $size - 1);
}

$len = $end - $start + 1;
$name = str_replace('"', '', (string)$att['file_name']);

if ($partial) {
    header('HTTP/1.1 206 Partial Content');
    header('Content-Range: bytes ' . $start . '-' . $end . '/' . $size);
}
header('Content-Type: ' . $mime);
header('Content-Length: ' . $len);
header('Accept-Ranges: bytes');
header('X-Content-Type-Options: nosniff');
header('Content-Disposition: attachment; filename="' . $name . '"');
$sha = (string)($att['sha256'] ?? '');
if ($sha !== '') {
    header('X-File-Sha256: ' . $sha);
}
header('X-File-Size: ' . $size);
header('X-File-Kind: ' . (string)$att['kind']);
header('Cache-Control: private, max-age=3600');

if (isset($_SERVER['REQUEST_METHOD']) && $_SERVER['REQUEST_METHOD'] === 'HEAD') {
    exit;
}
set_time_limit(0);
@ini_set('output_buffering', '0');
while (ob_get_level() > 0) {
    ob_end_flush();
}

$f = fopen($abs, 'rb');
if ($start > 0) {
    fseek($f, $start);
}
$left = $len;
while ($left > 0 && !feof($f)) {
    $want = $left > 262144 ? 262144 : $left;
    $buf  = fread($f, $want);
    if ($buf === false || $buf === '') {
        break;
    }
    echo $buf;
    $left -= strlen($buf);
    flush();
}
fclose($f);
exit;
