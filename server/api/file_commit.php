<?php
/**
 * POST file_commit.php  {attachment_id}
 * হেডার: Authorization: Bearer <token>
 * → {ok, attachment:{id,kind,name,mime,size,sha256,state:'ready'}, missing?:[…]}
 *
 * commit-এর কাজ তিনটি, সবগুলো **স্ট্রিম** (পুরো ফাইল কখনো মেমোরিতে ওঠে না):
 *  1. সব টুকরো পূর্ণ-সাইজে আছে কি না দেখা — না থাকলে 400 `INCOMPLETE`-এ
 *     ছুটো ইনডেক্সের তালিকা, অ্যাপ শুধু সেগুলোই আবার পাঠায়।
 *  2. টুকরো ক্রম অনুযায়ী `blob.part`-এ মার্জ করতে করতে SHA256 হিসাব করা।
 *     ক্লায়েন্ট যে হ্যাশ দাবি করেছিল (`declared_sha256`) না মিললে মার্জড
 *     ফাইল মুছে রো `failed` — আধা-লেখা/ছুটো-টুকরো ফাইল কখনো `ready` হয় না।
 *  3. মার্জড ফাইলের হেড আবার ম্যাজিক-বাইটে যাচাই (chunk 0-এ দেখা হয়েছে,
 *     কিন্তু সেটি টুকরোর; এটি পুরো ফাইলের) + আসল সাইজ মাপা।
 *
 * সব ঠিক হলে `blob.part` → `blob` rename (পারমাণবিক), টুকরোগুলো মুছে যায়,
 * রো `ready` + `sha256` + `storage_path` পায়। এরপর `file_send.php` দিয়ে
 * বার্তা হিসেবে পাঠানো যায়।
 */
require_once __DIR__ . '/_file_lib.php';

$user = require_user();
$b    = body();
$id   = file_id_param($b['attachment_id'] ?? '');

$att = file_attachment($id);
file_attachment_access($user, $att, true);

// আগের commit-টাই সফল হয়ে থাকলে পুনরায় কল করলে একই উত্তর (idempotent)
if ((string)$att['state'] === 'ready') {
    json_out(['ok' => true, 'attachment' => file_att_out($att), 'already' => true]);
}
if ((string)$att['state'] !== 'uploading') {
    fail('BAD_STATE', 'এই আপলোদ commit করা যাবে না (state=' . $att['state'] . ')', 409);
}

$uploaded = file_uploaded_indices($att);
$missing  = [];
for ($i = 0; $i < (int)$att['chunk_count']; $i++) {
    if (!in_array($i, $uploaded, true)) {
        $missing[] = $i;
    }
}
if ($missing) {
    // অ্যাপ এই তালিকা দেখে শুধু ছুটো টুকরোগুলোই আবার পাঠায় (resume)
    json_out([
        'ok'      => false,
        'error'   => 'INCOMPLETE',
        'message' => count($missing) . 'টি টুকরো বাকি আছে',
        'missing' => array_slice($missing, 0, 250),
    ], 400);
}

$blobTmp = file_store_dir($id) . DIRECTORY_SEPARATOR . 'blob.part';
$blob    = file_store_dir($id) . DIRECTORY_SEPARATOR . 'blob';

$out = @fopen($blobTmp, 'wb');
if ($out === false) {
    fail('STORE_FAILED', 'মার্জ ফাইল খোলা যায়নি', 500);
}
$ctx  = hash_init('sha256');
$total = 0;
foreach (range(0, (int)$att['chunk_count'] - 1) as $i) {
    $in = @fopen(file_part_path($id, $i), 'rb');
    if ($in === false) {
        fclose($out);
        @unlink($blobTmp);
        fail('INCOMPLETE', 'টুকরো ' . $i . ' পাওয়া যায়নি', 400);
    }
    while (!feof($in)) {
        $buf = fread($in, 262144);
        if ($buf === false || $buf === '') {
            break;
        }
        fwrite($out, $buf);
        hash_update($ctx, $buf);
        $total += strlen($buf);
    }
    fclose($in);
}
fclose($out);
$serverSha = hash_final($ctx);

$failIt = function (string $code, string $msg, int $http) use ($id, $blobTmp): void {
    @unlink($blobTmp);
    file_clear_parts($id);
    $st = db()->prepare("UPDATE attachments SET state = 'failed' WHERE id = ?");
    $st->bind_param('s', $id);
    $st->execute();
    $st->close();
    fail($code, $msg, $http);
};

if ($total !== (int)$att['size_bytes']) {
    $failIt('SIZE_MISMATCH',
        'মার্জড সাইজ ' . $total . ' বাইট, দাবি ' . (int)$att['size_bytes'] . ' বাইট', 400);
}
$declared = strtolower((string)($att['declared_sha256'] ?? ''));
if ($declared !== '' && !hash_equals($declared, $serverSha)) {
    $failIt('HASH_MISMATCH',
        'ফাইলের হ্যাশ মিলেনি — আবার পাঠান (অসম্পূর্ণ/দূষিত আপলোদ)', 400);
}
$head = file_head_bytes($blobTmp, 512);
$v = file_validate_head($head, (string)$att['kind'], (string)$att['mime_type']);
if (!$v['ok']) {
    $failIt('BAD_FORMAT', 'ফাইলের ফরম্যাট যাচাই করা যায়নি (' . $v['reason'] . ')', 415);
}

if (!@rename($blobTmp, $blob)) {
    $failIt('STORE_FAILED', 'ফাইল ডিস্কে বসানো যায়নি', 500);
}

$rel = 'attachments/' . $id . '/blob';
$sha = $serverSha;
$k   = (string)$v['kind'];
$m   = (string)$v['mime'];
$up = db()->prepare(
    "UPDATE attachments
        SET state = 'ready', sha256 = ?, kind = ?, mime_type = ?, storage_path = ?,
            committed_at = NOW()
      WHERE id = ?");
$up->bind_param('sssss', $sha, $k, $m, $rel, $id);
$up->execute();
$up->close();

// টুকরোগুলো আর লাগে না — blob ফাইলটাই চূড়ান্ত
foreach (range(0, (int)$att['chunk_count'] - 1) as $i) {
    $p = file_part_path($id, $i);
    if (is_file($p)) {
        @unlink($p);
    }
}

$att = file_attachment($id);
json_out(['ok' => true, 'attachment' => file_att_out($att)]);
