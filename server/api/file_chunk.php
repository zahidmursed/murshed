<?php
/**
 * PUT file_chunk.php?id=<attachment_id>&index=<0-based>
 * হেডার: Authorization: Bearer <token>, [X-Chunk-Sha256: <প্রতি-টুকরোর হ্যাশ>]
 * বডি  : raw application/octet-stream (multipart নয়)
 * → {ok, index, received, total, next}
 *
 * কেন raw PUT: `upload_max_filesize`/`post_max_size` (api/.htaccess-এ ১২/১৪MB)
 * multipart POST-কে আটকায়, কিন্তু টুকরো-টুকরো raw বডি সেই সীমার বাইরে —
 * তাই ৫০MB ভিডিও ১MB টুকরোয় আসে, প্রতি অনুরোধ ছোট ও রিট্রাই-যোগ্য।
 *
 * তিনটি কড়া যাচাই (ক্লায়েন্টের কথা ধরে নেওয়া হয় না):
 *  1. **টুকরোর আসল সাইজ** — প্রত্যাশিত বাইট-সংখ্যা না মিললে (শেষ টুকরো
 *     ছাড়া সবগুলো FILE_CHUNK_SIZE) লেখা মুছে 413।
 *  2. **পারমাণবিক লেখা** — আগে `<index>.part.tmp`, সম্পূর্ণ হলে rename।
 *     তাই `file_uploaded_indices()` কেবল পূর্ণ টুকরোই দেখে; মাঝপথে ক্র্যাশ
 *     করলে সেই টুকরোটা আবার পাঠাতে হয় — আধা-লেখা টুকরো কখনো গণনা হয় না।
 *  3. **প্রথম টুকরোতেই ম্যাজিক-বাইট** — ঘোষিত MIME/এক্সটেনশন আর আসল বাইট
 *     না মিললে (বা এক্সিকিউটেবল হলে) এখানেই 415; বাকি ৪৯ টুকরোর ব্যান্ডউইথ
 *     নষ্ট হয় না এবং রো `failed` হয়ে বাকি টুকরো মুছে যায়।
 */
require_once __DIR__ . '/_file_lib.php';

$user  = require_user();
$id    = file_id_param($_GET['id'] ?? '');
$index = isset($_GET['index']) ? (int)$_GET['index'] : -1;

$att = file_attachment($id);
file_attachment_access($user, $att, true);

if ((string)$att['state'] !== 'uploading') {
    fail('BAD_STATE', 'এই আপলোদ আর চালু নেই (state=' . $att['state'] . ')', 409);
}
$expect = file_chunk_len($att, $index);
if ($expect < 0) {
    fail('ARGS', 'টুকরোর ইনডেক্স ০–' . ((int)$att['chunk_count'] - 1) . '-এর মধ্যে হতে হবে', 400);
}

$dir = file_store_dir($id);
if (!is_dir($dir) && !@mkdir($dir, 0775, true)) {
    fail('STORE_FAILED', 'আপলোদ-ফোল্ডার খোলা যায়নি', 500);
}
$part = file_part_path($id, $index);
$tmp  = $part . '.tmp';

// আগে-থাকা টুকরো: পুনরায় পাঠালে ওইটুকুই লেখা হয় (idempotent retry)
$written = file_stream_body_to($tmp, $expect);
if ($written !== $expect) {
    @unlink($tmp);
    fail('CHUNK_SIZE',
        'টুকরো ' . $index . ': ' . $written . ' বাইট এসেছে, প্রত্যাশিত ' . $expect, 413);
}

$chunkSha = strtolower(trim((string)($_SERVER['HTTP_X_CHUNK_SHA256'] ?? '')));
if ($chunkSha !== '' && preg_match('/^[0-9a-f]{64}$/', $chunkSha)) {
    $real = hash_file('sha256', $tmp);
    if ($real === false || !hash_equals($chunkSha, $real)) {
        @unlink($tmp);
        fail('CHUNK_HASH', 'টুকরো ' . $index . '-এর হ্যাশ মেলেনি — আবার পাঠান', 400);
    }
}

if (!@rename($tmp, $part)) {
    @unlink($tmp);
    fail('STORE_FAILED', 'টুকরো ডিস্কে বসানো যায়নি', 500);
}

// --- প্রথম টুকরো = ফাইলের হেড → ম্যাজিক-বাইট যাচাই (F১০) ---
if ($index === 0) {
    $head = file_head_bytes($part, 512);
    $v = file_validate_head($head, (string)$att['kind'], (string)$att['mime_type']);
    if (!$v['ok']) {
        file_clear_parts($id);
        $st = db()->prepare("UPDATE attachments SET state = 'failed' WHERE id = ?");
        $st->bind_param('s', $id);
        $st->execute();
        $st->close();
        $why = $v['reason'] === 'EXECUTABLE'
            ? 'ফাইলটি এক্সিকিউটেবল/স্ক্রিপ্ট — চ্যাটে পাঠানো যাবে না'
            : ($v['reason'] === 'KIND_MISMATCH'
                ? 'ফাইলের আসল ফরম্যাট দাবিকৃত ধরনের সঙ্গে মিলছে না'
                : 'ফাইলের ফরম্যাট চেনা গেল না');
        fail('BAD_FORMAT', $why, 415);
    }
    // বাইট-থেকে-ধরা MIME-ই চূড়ান্ত (ক্লায়েন্ট-ঘোষণা নয়)
    $up = db()->prepare('UPDATE attachments SET kind = ?, mime_type = ? WHERE id = ?');
    $k  = (string)$v['kind'];
    $m  = (string)$v['mime'];
    $up->bind_param('sss', $k, $m, $id);
    $up->execute();
    $up->close();
}

$uploaded = file_uploaded_indices($att);
$received = count($uploaded);
$next     = file_first_missing($att, $uploaded);
$flip = db()->prepare('UPDATE attachments SET updated_at = NOW() WHERE id = ?');
$flip->bind_param('s', $id);
$flip->execute();
$flip->close();

json_out([
    'ok'       => true,
    'index'    => $index,
    'received' => $received,
    'total'    => (int)$att['chunk_count'],
    'next'     => $next,
    'done'     => $next === null,
]);
