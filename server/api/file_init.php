<?php
/**
 * POST file_init.php  {conversation_id, file_name?, mime_type?, size_bytes?, sha256?, attachment_id?}
 * হেডার: Authorization: Bearer <token>
 * → নতুন আপলোদ: {ok, attachment_id, chunk_size, chunk_count, uploaded:[], quota_left}
 * → রিজিউম   : {ok, attachment_id, state, chunk_size, chunk_count, uploaded:[…]}
 *
 * দুটি কাজ এক এন্ডপয়েন্টে (F৯):
 *  1. **আপলোদ-লাইসেন্স** — সার্ভার ঠিক করে কোন ফাইল, কত টুকরোয়, কোন সাইজে
 *     যাবে (ক্লায়েন্টের `chunk_size` দাবি শোনা হয় না: FILE_CHUNK_SIZEই চূড়ান্ত)।
 *  2. **রিজিউম** — ইতিমধ্যে `attachment_id` পাঠালে নতুন সারি হয় না; যে
 *     টুকরোগুলো ডিস্কে পূর্ণ-সাইজে আছে সেগুলোর ইনডেক্স ফেরত যায়, অ্যাপ
 *     বাকিগুলোই আবার পাঠায় (মোবাইলে নেট ছেড়ে গেলে পুরো ফাইল আবার না পাঠানো)।
 *
 * যাচাইক্রম: সদস্যপদ → এক্সটেনশন-ব্লক → কিন্ড-সীমা → কোটা → সারি তৈরি।
 * এর সঙ্গে ২৪ ঘণ্টার বেশি পুরোনো অসমাপ্ত আপলোদ আমর্টাইজডভাবে মুছে যায়।
 */
require_once __DIR__ . '/_file_lib.php';

$user   = require_user();
$b      = body();
$convId = substr(trim((string)($b['conversation_id'] ?? '')), 0, 36);

// কথোপকথন-সদস্যপদ সব পথেই লাগে (নিজের আপলোদ হলেও: conv ছাড়া ফাইল মানে নেই)
chat_membership($user, $convId);

// ---------------------------------------------------------------------------
// ১) রিজিউম মোড: attachment_id দিয়ে আগে-নেওয়া আপলোদের বাকি টুকরো
// ---------------------------------------------------------------------------
$resume = file_id_param($b['attachment_id'] ?? '');
if ($resume !== '') {
    $att = file_attachment($resume);
    file_attachment_access($user, $att, true);
    if ((string)$att['conversation_id'] !== $convId) {
        fail('ARGS', 'ফাইলটি অন্য কথোপকথনের', 400);
    }
    if ((string)$att['state'] === 'failed') {
        fail('UPLOAD_FAILED', 'আপলোদটি বাতিল হয়েছে — আবার নতুন করে পাঠান', 409);
    }
    $uploaded = (string)$att['state'] === 'ready'
        ? range(0, (int)$att['chunk_count'] - 1)
        : file_uploaded_indices($att);
    json_out([
        'ok'            => true,
        'attachment_id' => $att['id'],
        'state'         => $att['state'],
        'chunk_size'    => (int)$att['chunk_size'],
        'chunk_count'   => (int)$att['chunk_count'],
        'uploaded'      => array_values($uploaded),
        'resume'        => true,
    ]);
}

// ---------------------------------------------------------------------------
// ২) নতুন আপলোদ
// ---------------------------------------------------------------------------
$name = file_norm_name((string)($b['file_name'] ?? 'file'));
$mime = strtolower(trim((string)($b['mime_type'] ?? '')));
$size = (int)($b['size_bytes'] ?? 0);
$sha  = strtolower(trim((string)($b['sha256'] ?? '')));

if ($sha !== '' && !preg_match('/^[0-9a-f]{64}$/', $sha)) {
    fail('ARGS', 'sha256 ৬৪-অক্ষরের হেক্স হতে হবে', 400);
}
if (file_ext_blocked($name)) {
    fail('BLOCKED_EXT', 'এই ধরনের ফাইল পাঠানো যায় না (স্ক্রিপ্ট/এক্সিকিউটেবল)', 415);
}
$kind = file_kind_of($mime, $name);
$limit = (int)FILE_MAX_BYTES[$kind];
if ($size <= 0) {
    fail('ARGS', 'ফাইলের সাইজ ঠিক নয়', 400);
}
if ($size > $limit) {
    fail('TOO_LARGE',
        'ফাইল অনেক বড় — ' . $kind . '-এর সীমা ' . (int)($limit / 1048576) . 'MB', 413);
}
$chunks = intdiv($size + FILE_CHUNK_SIZE - 1, FILE_CHUNK_SIZE);
if ($chunks > FILE_MAX_CHUNKS) {
    fail('TOO_LARGE', 'ফাইল অনেক বড় (সর্বোচ্চ ' . FILE_MAX_CHUNKS . ' টুকরো)', 413);
}

$uid  = (string)$user['id'];
$used = file_quota_used($uid);
if ($used + $size > FILE_QUOTA_BYTES) {
    fail('QUOTA_FULL',
        'আপনার জায়গা শেষ (' . (int)(FILE_QUOTA_BYTES / 1048576) . 'MB) — পুরোনো ফাইল মুছুন', 507);
}

$attId = uuid4();
$ins = db()->prepare(
    'INSERT INTO attachments
       (id, conversation_id, uploader_user_id, kind, file_name, mime_type,
        size_bytes, chunk_size, chunk_count, declared_sha256, state)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, \'uploading\')');
// ১০টি প্লেসহোল্ডার — state লিটারেল। bind_param-এ কনস্ট্যান্ট দেওয়া যায় না
// (reference দরকার), তাই FILE_CHUNK_SIZE আগে ভ্যারিয়েবলে ধরা হয়।
$decl      = $sha === '' ? null : $sha;
$mimeOut   = $mime === '' ? 'application/octet-stream' : $mime;
$chunkSize = FILE_CHUNK_SIZE;
$ins->bind_param('ssssssiiis', $attId, $convId, $uid, $kind, $name, $mimeOut,
    $size, $chunkSize, $chunks, $decl);
$ins->execute();
$ins->close();

$dir = file_store_dir($attId);
if (!is_dir($dir) && !@mkdir($dir, 0775, true)) {
    $cl = db()->prepare('DELETE FROM attachments WHERE id = ?');
    $cl->bind_param('s', $attId);
    $cl->execute();
    $cl->close();
    fail('STORE_FAILED', 'আপলোদ-ফোল্ডার খোলা যায়নি — uploads/attachments/ লিখযোগ্য?', 500);
}

file_purge_stale();      // আমর্টাইজড ক্লিনআপ (ক্রন লাগে না)
file_purge_orphans(60);  // F১১-এর বাকি অর্ধ: বার্তা-নেই/ব্যর্থ/মোছা ফাইলের ডিস্ক-কপি

json_out([
    'ok'            => true,
    'attachment_id' => $attId,
    'state'         => 'uploading',
    'chunk_size'    => FILE_CHUNK_SIZE,
    'chunk_count'   => $chunks,
    'uploaded'      => [],
    'quota_left'    => max(0, FILE_QUOTA_BYTES - $used - $size),
    'kind'          => $kind,
]);
