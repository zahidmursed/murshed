<?php
/**
 * api/_file_lib.php — চ্যাটের ফাইল (P৭) আপলোদ/ডাউনলোদের সাধারণ অংশ।
 *
 * পরিকল্পনা: PLAN-MESSAGING-CALL.md §৪.৭ + PLAN-MESSAGING-CALL-V4-REVIEW-ROADMAP.md
 * (ধাপ ৪, F৯ + F১০)। নীতি চারটি:
 *
 *  1. **টুকরো-আপলোদ, রিজিওনেবল** — ফাইল FILE_CHUNK_SIZE-এর টুকরোয় আসে
 *     (raw PUT, multipart নয় — PHP-র `upload_max_filesize`/`post_max_size`
 *     সেটিংসেই ৫০MB ভিডিও আটকে যেত)। প্রতি টুকরো প্রথমে `.tmp` লেখা হয়ে
 *     তারপর rename হয়, তাই "এই টুকরোটা আছে" মানেই "পূর্ণ ও ঠিক সাইজে আছে"।
 *     মাঝপথে লাইন গেলে অ্যাপ একই `attachment_id`- দিয়ে `file_init.php`
 *     ডাকলে বাকি টুকরোর তালিকাই পায় (resume)।
 *  2. **সার্ভার-যাচাই, ক্লায়েন্ট-দাবি নয়** — সাইজ/কিন্ড/মাইম সব দাবি; সার্ভার
 *     প্রতি টুকরোর প্রকৃত বাইট-সংখ্যা মেপে, মিলিয়ে, তারপর পুরো ফাইলের
 *     SHA256 স্ট্রিম-হ্যাশ করে। দাবি-হ্যাশ না মিললে ফাইল `failed` হয় এবং
 *     মার্জড ব্লক মুছে যায় — আধা-লেখা ফাইল কখনো `ready` হয় না।
 *  3. **ম্যাজিক-বাইট** — `Content-Type`/এক্সটেনশন লিখে কিছু হয় না; প্রথম
 *     টুকরোর হেড দেখে প্রকৃত ফরম্যাট ধরা হয়। এক্সিকিউটেবল/স্ক্রিপ্ট
 *     সিগনেচার (MZ, ELF, #!) আর অজানা ফরম্যাট — দুই-ই বাতিল।
 *  4. **সদস্যপদই অনুমতি** — আপলোদকারী ও ডাউনলোডকারী দুজনেরই ওই
 *     কথোপকথনে সক্রিয় সদস্যতা লাগে। ফাইল-id/URL জানা অনুমতি নয়
 *     (`uploads/` URL-থেকেও ব্লকড — সব ট্র্যাফিক `file_get.php` দিয়ে)।
 *
 * `api/.htaccess`-এর `^_`-নয় (ফাইলটি include-মাত্র; ব্রাউজারে খোলা যায় না)।
 */
declare(strict_types=1);

require_once __DIR__ . '/_chat_lib.php';

/** এক টুকরোর সাইজ (১MB) — মোবাইল LAN-এ রিট্রাই-খরচ কম রেখে স্ট্রিম করার ভারসাম্য। */
const FILE_CHUNK_SIZE = 1048576;

/** সর্বোচ্চ টুকরো-সংখ্যা (২০০ × ১MB = ২০০MB;_kind_ সীমা তার আগেই লাগে)। */
const FILE_MAX_CHUNKS = 200;

/** প্রতি-কিন্ড সর্বোচ্চ আকার (F৯-এর সুপারিশ: ছবি ১০ / ভিডিও ৫০ / ডকুমেন্ট ২০MB)। */
const FILE_MAX_BYTES = [
    'image'    => 10485760,
    'video'    => 52428800,
    'audio'    => 20971520,
    'document' => 20971520,
];

/** এক ইউজারের মোট ডিস্ক-কোটা (ready + uploading মিলিয়ে)। */
const FILE_QUOTA_BYTES = 524288000; // ৫০০MB

/** অসমাপ্ত আপলোদ এত ঘণ্টা পর পরিষ্কার হয় (ডিস্কে অব্যবহৃত ফাইল জমে থাকবে না)। */
const FILE_STALE_HOURS = 24;

/** কিন্ড অনুযায়ী গৃহীত MIME-তালিকা (এর বাইরের মান ধরা-মাইমে বদলে যায়)। */
const FILE_ALLOWED_MIMES = [
    'image' => ['image/jpeg', 'image/png', 'image/gif', 'image/bmp', 'image/webp'],
    'video' => ['video/mp4', 'video/quicktime', 'video/webm', 'video/3gpp',
                'video/x-matroska', 'video/mpeg'],
    'audio' => ['audio/mpeg', 'audio/ogg', 'audio/wav', 'audio/x-wav', 'audio/mp4',
                'audio/aac', 'audio/x-m4a', 'audio/flac'],
    'document' => ['application/pdf', 'application/zip', 'application/msword',
                   'text/plain', 'text/csv', 'text/markdown',
                   'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
                   'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
                   'application/vnd.openxmlformats-officedocument.presentationml.presentation',
                   'application/vnd.ms-excel', 'application/vnd.ms-powerpoint'],
];

/** কোনো এক্সটেনশন/ফরম্যাটই নেওয়া হবে না (XSS/স্ক্রিপ্ট-চলানোর ঝুঁকি)। */
const FILE_BLOCKED_EXT = [
    'php','php3','php4','php5','phtml','phar','pl','py','cgi','asp','aspx','jsp',
    'js','ts','sh','bat','cmd','exe','dll','msi','com','scr','apk','jar','html',
    'htm','xhtml','svg','xml','htaccess','key','lnk','vbs','ps1',
];

/**
 * ম্যাজিক-বাইট টেবিল — [প্রিফিক্স, ধরা-কিন্ড, ধরা-মাইম]।
 * ksort-এর দরকার নেই: longest-prefix-first সাজানো (MP4-র ftyp অফসেট আলাদা
 * করে `file_detect()`-এ দেখা হয়)।
 */
function file_signatures(): array
{
    return [
        ["\xFF\xD8\xFF",            'image',    'image/jpeg'],
        ["\x89PNG\r\n\x1A\n",       'image',    'image/png'],
        ["GIF87a",                  'image',    'image/gif'],
        ["GIF89a",                  'image',    'image/gif'],
        ["BM",                      'image',    'image/bmp'],
        ["%PDF",                    'document', 'application/pdf'],
        ["OggS",                    'audio',    'audio/ogg'],
        ["ID3",                     'audio',    'audio/mpeg'],
        ["\xFF\xFB",                'audio',    'audio/mpeg'],
        ["\xFF\xF3",                'audio',    'audio/mpeg'],
        ["\xFF\xF2",                'audio',    'audio/mpeg'],
        ["\xFF\xFA",                'audio',    'audio/mpeg'],
        ["\x1A\x45\xDF\xA3",        'video',    'video/webm'],
        ["PK\x03\x04",              'document', 'application/zip'],
        ["RIFF",                    'mixed',    null],  // WEBP / WAVE — ৮..১২ দেখে
    ];
}

/** এক্সিকিউটেবল/স্ক্রিপ্ট সিগনেচার — দেখলেই বাতিল, ঘোষিত কিন্ড যাই হোক। */
function file_executable_signatures(): array
{
    return [
        "MZ",                // PE/DOS
        "\x7FELF",           // ELF
        "\xFE\xED\xFA\xCE",  // Mach-O
        "#!",                // shebang
        "<script",           // ইনলাইন HTML/JS (ছোট-হেড কেস-ইনসেনসিটিভ)
        "<?php",
        "\xCA\xFE\xBA\xBE",  // Java class
    ];
}

/** `file_get_contents`-সদৃশ কিন্তু নির্দিষ্ট সংখ্যক বাইট (হেড-স্নিফ)। */
function file_head_bytes(string $abs, int $n): string
{
    $f = @fopen($abs, 'rb');
    if ($f === false) {
        return '';
    }
    $s = fread($f, $n);
    fclose($f);
    return $s === false ? '' : $s;
}

/**
 * হেড বাইট → প্রকৃত ফরম্যাট। ফেরত ['kind'=>..,'mime'=>..] বা null (অজানা)।
 */
function file_detect(string $head): ?array
{
    if ($head === '') {
        return null;
    }
    foreach (file_signatures() as $sig) {
        list($prefix, $kind, $mime) = $sig;
        if (strncmp($head, $prefix, strlen($prefix)) !== 0) {
            continue;
        }
        if ($kind === 'mixed') {
            // RIFF….WEBP (ছবি) / RIFF….WAVE (অডিও)
            $tag = substr($head, 8, 4);
            if ($tag === 'WEBP') {
                return ['kind' => 'image',    'mime' => 'image/webp'];
            }
            if ($tag === 'WAVE') {
                return ['kind' => 'audio',    'mime' => 'audio/wav'];
            }
            return null;
        }
        return ['kind' => $kind, 'mime' => $mime];
    }
    // MP4/MOV/M4A: ৪-byte লেংথ + 'ftyp'
    if (strlen($head) >= 12 && substr($head, 4, 4) === 'ftyp') {
        $brand = substr($head, 8, 4);
        if ($brand === 'M4A ' || $brand === 'm4a ') {
            return ['kind' => 'audio', 'mime' => 'audio/mp4'];
        }
        return ['kind' => 'video', 'mime' => 'video/mp4'];
    }
    return null;
}

/**
 * সাধারণ টেক্সট ফাইল (.txt/.csv/.md) — বঙ্গ-অক্ষরে UTF-8 বহু-বাইট সিকোয়েন্স থাকে,
 * তাই "প্রিন্টেবল ASCII" ধরা চলে না। নীতি: NUL বা কন্ট্রোল-বাইট (\t \n \r ছাড়া)
 * থাকলে সেটি বাইনারি ধরা হয়, না থাকলে টেক্সট।
 */
function file_looks_text(string $head): bool
{
    if ($head === '' || strpos($head, "\x00") !== false) {
        return false;
    }
    $len = strlen($head);
    for ($i = 0; $i < $len; $i++) {
        $o = ord($head[$i]);
        if ($o === 9 || $o === 10 || $o === 13) {
            continue;
        }
        if ($o < 32) {
            return false;
        }
    }
    return true;
}

/**
 * হেড যাচাই + চূড়ান্ত (kind, mime) ঠিক করা।
 * ফেরত: ['ok'=>bool,'kind'=>string,'mime'=>string,'reason'=>string,'detected'=>?array]
 */
function file_validate_head(string $head, string $declaredKind, string $declaredMime): array
{
    foreach (file_executable_signatures() as $x) {
        if (strncmp($head, $x, strlen($x)) === 0) {
            return ['ok' => false, 'kind' => $declaredKind, 'mime' => $declaredMime,
                    'reason' => 'EXECUTABLE', 'detected' => null];
        }
    }
    $det = file_detect($head);
    if ($det === null) {
        // টেক্সটভিত্তিক ডকুমেন্ট (.txt/.csv/.md)-র কোনো ম্যাজিক নেই — প্রিন্টেবল হলে চলবে
        if ($declaredKind === 'document' && file_looks_text($head)
            && (strncmp($declaredMime, 'text/', 5) === 0 || $declaredMime === '')) {
            $mime = in_array($declaredMime, FILE_ALLOWED_MIMES['document'], true)
                ? $declaredMime : 'text/plain';
            return ['ok' => true, 'kind' => 'document', 'mime' => $mime,
                    'reason' => '', 'detected' => ['kind' => 'document', 'mime' => $mime]];
        }
        return ['ok' => false, 'kind' => $declaredKind, 'mime' => $declaredMime,
                'reason' => 'UNKNOWN_FORMAT', 'detected' => null];
    }
    // ঘোষিত বনাম প্রকৃত — অডিও/ভিডিও কনটেইনার (ftyp/Matroska) একই রেকর্ডিং ধরে
    // রাখে, তাই এই জোড়ার মধ্যে অদলবদল সহনশীল; বাকি সব কিন্ড-বেমানান বাতিল
    $av = ['audio', 'video'];
    $cross = in_array($declaredKind, $av, true) && in_array($det['kind'], $av, true);
    if ($det['kind'] !== $declaredKind && !$cross) {
        return ['ok' => false, 'kind' => $declaredKind, 'mime' => $declaredMime,
                'reason' => 'KIND_MISMATCH', 'detected' => $det];
    }
    $kind = $declaredKind;
    $declaredOk = $declaredMime !== '' && in_array($declaredMime, FILE_ALLOWED_MIMES[$kind], true);
    $kindPrefix = $kind . '/';
    $plen = strlen($kindPrefix);
    // মাইম ঠিক করা: **বাইটই প্রমাণ** — ধরা-মাইমই বসে। ঘোষিতটি কেবল দুই জায়গায়
    // টেকে: (ক) ZIP কনটেইনার (docx/xlsx/pptx — বাইট দিয়ে বোঝা যায় না কোন
    // অফিস-ফাইল), (খ) অডিও/ভিডিও ক্রস-কিন্ড (mp4 ব্র্যান্ড দুই-এর কাজেই লাগে)।
    if ($det['mime'] === 'application/zip') {
        $mime = $declaredOk ? $declaredMime : 'application/zip';
    } elseif ($declaredOk && strncmp($declaredMime, $kindPrefix, $plen) === 0
             && strncmp((string)$det['mime'], $kindPrefix, $plen) !== 0) {
        $mime = $declaredMime;
    } else {
        $mime = ($det['mime'] !== null && $det['mime'] !== '')
            ? (string)$det['mime'] : 'application/octet-stream';
    }
    return ['ok' => true, 'kind' => $kind, 'mime' => $mime, 'reason' => '', 'detected' => $det];
}

/** MIME + এক্সটেনশন থেকে দাবিকৃত কিন্ড (অ্যাপ যা পাঠায় সেটিই, যাচাই পরে)। */
function file_kind_of(string $mime, string $name): string
{
    $m = strtolower(trim($mime));
    if (strncmp($m, 'image/', 6) === 0)  { return 'image'; }
    if (strncmp($m, 'video/', 6) === 0)  { return 'video'; }
    if (strncmp($m, 'audio/', 6) === 0)  { return 'audio'; }
    $ext = strtolower(pathinfo($name, PATHINFO_EXTENSION));
    if (in_array($ext, ['jpg','jpeg','png','gif','bmp','webp'], true)) { return 'image'; }
    if (in_array($ext, ['mp4','mov','webm','mkv','3gp','avi','mpeg','mpg'], true)) { return 'video'; }
    if (in_array($ext, ['mp3','ogg','wav','m4a','aac','flac'], true)) { return 'audio'; }
    return 'document';
}

/** নাম পরিষ্কার: পাথ/কন্ট্রোল-ক্যারেক্টার বাদ, সর্বোচ্চ ১৯০ অক্ষর। */
function file_norm_name(string $raw): string
{
    $n = str_replace('\\', '/', $raw);
    $n = basename($n);
    $n = preg_replace('/[\x00-\x1F\x7F]/u', '', $n) ?? '';
    $n = trim($n);
    if ($n === '' || $n === '.' || $n === '..') {
        $n = 'file';
    }
    if (function_exists('iconv')) {
        $t = @iconv('UTF-8', 'UTF-8//IGNORE', $n);
        if (is_string($t)) { $n = $t; }
    }
    if (strlen($n) > 190) {
        $ext = strtolower(pathinfo($n, PATHINFO_EXTENSION));
        $base = substr(pathinfo($n, PATHINFO_FILENAME), 0, max(1, 180 - strlen($ext)));
        $n = $ext === '' ? $base : $base . '.' . $ext;
    }
    return $n;
}

/** নিষিদ্ধ এক্সটেনশন? (ছোট-হেড ম্যাজিক-চেকের আগেই দরজা বন্ধ) */
function file_ext_blocked(string $name): bool
{
    $ext = strtolower(pathinfo($name, PATHINFO_EXTENSION));
    return $ext !== '' && in_array($ext, FILE_BLOCKED_EXT, true);
}

/** আপলোদ-ডির: uploads/attachments/<id>/ (টুকরো) ও blob (চূড়ান্ত)। */
function file_store_dir(string $id): string
{
    return rtrim(UPLOAD_DIR, '/\\') . DIRECTORY_SEPARATOR . 'attachments'
        . DIRECTORY_SEPARATOR . $id;
}

function file_part_path(string $id, int $index): string
{
    return file_store_dir($id) . DIRECTORY_SEPARATOR . sprintf('%05d.part', $index);
}

/** শেষ টুকরোর প্রত্যাশিত সাইজ (বাকি সব FILE_CHUNK_SIZE)। */
function file_chunk_len(array $att, int $index): int
{
    $size  = (int)$att['size_bytes'];
    $cs    = (int)$att['chunk_size'];
    $count = (int)$att['chunk_count'];
    if ($index < 0 || $index >= $count) {
        return -1;
    }
    if ($index === $count - 1) {
        $last = $size - $cs * ($count - 1);
        return $last > 0 ? $last : $cs;
    }
    return $cs;
}

/**
 * বর্তমানে **সম্পূর্ণ ও সঠিক সাইজে** থাকা টুকরোগুলোর ইনডেক্স (resume-এর তালিকা)।
 * `.tmp` কখনো গণনা হয় না — সেটি লেখা-চলছে অবস্থা।
 */
function file_uploaded_indices(array $att): array
{
    $dir = file_store_dir((string)$att['id']);
    if (!is_dir($dir)) {
        return [];
    }
    $out = [];
    $count = (int)$att['chunk_count'];
    for ($i = 0; $i < $count; $i++) {
        $p = file_part_path((string)$att['id'], $i);
        if (is_file($p) && filesize($p) === file_chunk_len($att, $i)) {
            $out[] = $i;
        }
    }
    return $out;
}

/** প্রথম যে টুকরোটি এখনো নেই (সব থাকলে null) — `file_chunk.php`-এর 'next'। */
function file_first_missing(array $att, array $uploaded): ?int
{
    $have = array_flip($uploaded);
    for ($i = 0; $i < (int)$att['chunk_count']; $i++) {
        if (!isset($have[$i])) {
            return $i;
        }
    }
    return null;
}

/** টুকরো + অসম্পূর্ণ মার্জ ফাইল মুছে দেয় (ব্যর্থ commit / স্টেল রো)। */
function file_clear_parts(string $id): void
{
    $dir = file_store_dir($id);
    if (!is_dir($dir)) {
        return;
    }
    foreach (glob($dir . DIRECTORY_SEPARATOR . '*') ?: [] as $f) {
        if (is_file($f)) {
            @unlink($f);
        }
    }
    @rmdir($dir);
}

function file_attachment(string $id): array
{
    if ($id === '' || strlen($id) > 36) {
        fail('ARGS', 'ফাইলের আইডি ঠিক নয়', 400);
    }
    $st = db()->prepare('SELECT * FROM attachments WHERE id = ? LIMIT 1');
    $st->bind_param('s', $id);
    $st->execute();
    $row = $st->get_result()->fetch_assoc();
    $st->close();
    if (!$row) {
        fail('NO_FILE', 'ফাইলটি খুঁজে পাওয়া যায়নি', 404);
    }
    return $row;
}

/** আপলোদকারী + সদস্যপদ — দুই-ই লাগে; না মিললে 403 (ফাইল-id জানা অনুমতি নয়)। */
function file_attachment_access(array $user, array $att, bool $mustBeUploader): void
{
    chat_membership($user, (string)$att['conversation_id']);
    if ($mustBeUploader && (string)$att['uploader_user_id'] !== (string)$user['id']) {
        fail('NOT_OWNER', 'এই ফাইলটি আপনার আপলোদ নয়', 403);
    }
}

/** ইউজারের ব্যবহৃত কোটা (ready + uploading মিলিয়ে)। */
function file_quota_used(string $uid): int
{
    $st = db()->prepare("SELECT COALESCE(SUM(size_bytes),0) AS s FROM attachments
                          WHERE uploader_user_id = ?
                            AND state IN ('ready','uploading')");
    $st->bind_param('s', $uid);
    $st->execute();
    $s = (int)$st->get_result()->fetch_assoc()['s'];
    $st->close();
    return $s;
}

/**
 * আমর্টাইজড ক্লিনআপ: FILE_STALE_HOURS ঘণ্টার বেশি 'uploading' রো + ডিস্ক-ফাইল
 * মুছে দেয়। `file_init.php`-এর সঙ্গে চলে (আলাদা ক্রন লাগে না), ত্রুটি নীরবে উপেক্ষা।
 */
function file_purge_stale(): int
{
    $st = db()->prepare(
        "SELECT id FROM attachments
          WHERE state = 'uploading'
            AND created_at < DATE_SUB(NOW(), INTERVAL " . (int)FILE_STALE_HOURS . " HOUR)
          LIMIT 50");
    $st->execute();
    $ids = [];
    foreach ($st->get_result() as $r) {
        $ids[] = (string)$r['id'];
    }
    $st->close();
    if (!$ids) {
        return 0;
    }
    $in = implode(',', array_fill(0, count($ids), '?'));
    $del = db()->prepare("DELETE FROM attachments WHERE id IN ($in)");
    $del->bind_param(str_repeat('s', count($ids)), ...$ids);
    $del->execute();
    $del->close();
    foreach ($ids as $id) {
        file_clear_parts($id);
    }
    return count($ids);
}

/**
 * নির্দিষ্ট attachment-গুলোর সারি + ডিস্ক-কপি মুছে দেয় (F১১-এর এক জায়গা)।
 * `messages.attachment_id` FK `ON DELETE SET NULL`, তাই কোনো বার্তা ভাঙে না।
 * ফেরত: মোছা সারির সংখ্যা।
 */
function file_forget(array $ids): int
{
    $ids = array_values(array_filter(array_map('strval', $ids), function ($x) {
        return strlen($x) === 36;
    }));
    if (!$ids) {
        return 0;
    }
    $in = implode(',', array_fill(0, count($ids), '?'));
    $del = db()->prepare("DELETE FROM attachments WHERE id IN ($in)");
    $del->bind_param(str_repeat('s', count($ids)), ...$ids);
    $del->execute();
    $n = (int)$del->affected_rows;
    $del->close();
    foreach ($ids as $id) {
        file_clear_parts($id);          // টুকরো + মার্জ-ফাইল দুটোই এই ডিরে
    }
    return $n;
}

/**
 * F১১-এর বাকি অর্ধ — অর্বান/মরা ফাইলের আমর্টাইজড পার্জ:
 *  (ক) কোনো **জীবিত** বার্তা (`deleted_at IS NULL`) তাকে ধরে না, আর commit
 *      হয়ে `$graceMinutes` (ডিফল্ট ৬০ মিনিট) কেটে গেছে — ধরে রাখার কারণ:
 *      নেট-বিছিন্ন দ্বিতীয় `file_send` রিট্রাই/অফলাইন-কিউ ফ্ল্যাশ।
 *  (খ) `failed` স্টেট FILE_STALE_HOURS ঘণ্টার বেশি পুরোনো।
 *  (গ) `deleted` স্টেট — যেকোনো বয়সে।
 * `uploading` এখানে ছোঁয়া হয় না (সেটি `file_purge_stale`-এর এলাকা)।
 * ফেরত: মোছা সারির সংখ্যা।
 */
function file_purge_orphans(int $graceMinutes = 60): int
{
    $grace = max(5, min(40320, $graceMinutes));       // ৫ মিনিট … ৪ সপ্তাহ
    $st = db()->prepare(
        "SELECT a.id FROM attachments a
           LEFT JOIN messages m ON m.attachment_id = a.id AND m.deleted_at IS NULL
          WHERE a.state <> 'uploading'
            AND m.id IS NULL
            AND ( a.state IN ('failed','deleted')
                  OR (a.state = 'ready'
                      AND COALESCE(a.committed_at, a.created_at)
                          < DATE_SUB(NOW(), INTERVAL $grace MINUTE)) )
          LIMIT 200");
    $st->execute();
    $ids = [];
    foreach ($st->get_result() as $r) {
        $ids[] = (string)$r['id'];
    }
    $st->close();
    return file_forget($ids);
}

/**
 * অ্যাডমিন `users.php`-এর ডিলিট-ফ্লো: ইউজার মোছার **আগে** ডাকা হয় —
 * `uploader_user_id` FK CASCADE-তে সারি চলে যায় কিন্তু ডিস্ক-ফাইল থেকে যায়,
 * তাই আগেই সারি+ফাইল দুটোই পরিষ্কার করা হয়।
 * ফেরত: ['rows' => সারি, 'bytes' => বাইট]
 */
function file_purge_user_files(string $uid): array
{
    $st = db()->prepare('SELECT id, size_bytes FROM attachments WHERE uploader_user_id = ?');
    $st->bind_param('s', $uid);
    $st->execute();
    $ids = [];
    $bytes = 0;
    foreach ($st->get_result() as $r) {
        $ids[] = (string)$r['id'];
        $bytes += (int)$r['size_bytes'];
    }
    $st->close();
    return ['rows' => file_forget($ids), 'bytes' => $bytes];
}

/**
 * অ্যাডমিন ডিস্ক-পাতা (`admin/chat_files.php`) + কোটা-বারের সংখ্যা-সার।
 * `du` চালানো হয় না — DB-র `size_bytes`-ই হিসাবের ভিত (আপলোদের সময় লেখা),
 * তাই বড় ডিরেও এক কুয়েরিতেই আসে।
 */
function file_disk_stats(): array{
    $byState = [];
    $r = db()->query("SELECT state, COUNT(*) AS n, COALESCE(SUM(size_bytes),0) AS b
                        FROM attachments GROUP BY state");
    foreach ($r as $row) {
        $byState[(string)$row['state']] = ['n' => (int)$row['n'], 'b' => (int)$row['b']];
    }
    $top = [];
    $r = db()->query("SELECT a.uploader_user_id, u.email, u.full_name,
                             COUNT(*) AS n, COALESCE(SUM(a.size_bytes),0) AS b
                        FROM attachments a JOIN users u ON u.id = a.uploader_user_id
                       GROUP BY a.uploader_user_id, u.email, u.full_name
                       ORDER BY b DESC LIMIT 12");
    foreach ($r as $row) {
        $top[] = ['uid' => (string)$row['uploader_user_id'], 'email' => (string)$row['email'],
                  'name' => (string)$row['full_name'], 'n' => (int)$row['n'], 'b' => (int)$row['b']];
    }
    $orphans = (int)(db()->query(
        "SELECT COUNT(*) n FROM attachments a
           LEFT JOIN messages m ON m.attachment_id = a.id AND m.deleted_at IS NULL
          WHERE a.state <> 'uploading' AND m.id IS NULL")->fetch_assoc()['n'] ?? 0);
    $stale = (int)(db()->query(
        "SELECT COUNT(*) n FROM attachments
          WHERE state = 'uploading'
            AND created_at < DATE_SUB(NOW(), INTERVAL " . (int)FILE_STALE_HOURS . " HOUR)")->fetch_assoc()['n'] ?? 0);
    $total = 0;
    foreach ($byState as $s) {
        $total += $s['b'];
    }
    return ['by_state' => $byState, 'top' => $top, 'orphans' => $orphans,
            'stale' => $stale, 'total_bytes' => $total, 'quota_bytes' => (int)FILE_QUOTA_BYTES,
            'missing_blob' => file_missing_blobs()];
}

/**
 * "রো আছে, ফাইল নেই" ধরা — `ready` বলতে DB-তে লেখা কিন্তু ডিস্কে blob-টি
 * হারানো (আপলোদ-ডির হাতে মুছে গেছে, ডিস্ক বদলানো হয়েছে, ইনস্টল-মাইগ্রেশনে
 * uploads/ সরানো হয়েছে…)। ফোনে তখন বাবল ট্যাপ করলে ৪০৪/ত্রুটি আসে, তাই
 * অ্যাডমিনে এটি দেখানোই আসল ডায়াগনোসিস (`admin/chat_files.php`)।
 *
 * `uploading`/`failed` দেখা হয় না — তাদের blob না-থাকা স্বাভাবিক।
 * ফেরত: আইডির তালিকা (সর্বোচ্চ ২০০ ধরে।)
 */
function file_missing_blobs(): array
{
    $root = realpath(UPLOAD_DIR);
    if ($root === false) {
        return [];                       // আপলোড-রুট নেই — মাপা সম্ভব না
    }
    $missing = [];
    $r = db()->query("SELECT id, storage_path FROM attachments
                       WHERE state = 'ready' AND storage_path IS NOT NULL
                       ORDER BY created_at DESC LIMIT 500");
    foreach ($r as $row) {
        $rel = str_replace('/', DIRECTORY_SEPARATOR, (string)$row['storage_path']);
        $abs = realpath($root . DIRECTORY_SEPARATOR . $rel);
        // realpath-র ফল আপলোড-রুটের ভেতরই হতে হবে (ট্রাইভার্সাল সুরক্ষা)
        if ($abs === false || strpos($abs, $root) !== 0 || !is_file($abs)) {
            $missing[] = (string)$row['id'];
        }
    }
    return $missing;
}

/**
 * "রো আছে, ফাইল নেই" সারিগুলো `failed` করে দেয় — বার্তা/ফাইল-মেটাডেটা রাখবে
 * (অডিট অক্ষত), কিন্তু অ্যাপ আর "ডাউনলোড করব?" বলে ভাঙা ফাইলে ট্যাপ করাবে না।
 *
 * `$only` দিলে **শুধু সেই আইডিগুলোর** ভেতর থেকে ভাঙা খোঁজে (গেট নিজের সাময়িক
 * সারি নিয়ে খেলা করবে, আসল ডেটা ছুঁবে না — এই কারণেই প্যারামিটারটি দরকার)।
 * ফেরত: বদলানো সারির সংখ্যা।
 */
function file_mark_missing_failed(array $only = []): int
{
    $ids = file_missing_blobs();
    if ($only) {
        $only = array_map('strval', $only);
        $ids = array_values(array_intersect($ids, $only));
    }
    if (!$ids) {
        return 0;
    }
    $in = implode(',', array_fill(0, count($ids), '?'));
    $st = db()->prepare("UPDATE attachments SET state='failed' WHERE id IN ($in)");
    $st->bind_param(str_repeat('s', count($ids)), ...$ids);
    $st->execute();
    $n = (int)$st->affected_rows;
    $st->close();
    return $n;
}

/**
 * PUT-বডি (raw) → ফাইলে স্ট্রিম; লেখা বাইট ফেরত। `$limit`-এর বেশি এলে ঠিক সেখানে
 *ই থামে (টুকরোর declared সাইজের বাইরে গেলে ফাঁকা জায়গা নেই)।
 */
function file_stream_body_to(string $dest, int $limit): int
{
    $in = fopen('php://input', 'rb');
    if ($in === false) {
        fail('READ_FAILED', 'আপলোদ-বডি পড়া যায়নি', 400);
    }
    $out = @fopen($dest, 'wb');
    if ($out === false) {
        fclose($in);
        fail('STORE_FAILED', 'ডিস্কে লেখা যায়নি — uploads/attachments/ লিখযোগ্য?', 500);
    }
    $written = 0;
    while (!feof($in)) {
        $want = $limit - $written;
        if ($want <= 0) {
            break;
        }
        $buf = fread($in, $want > 262144 ? 262144 : $want);
        if ($buf === false || $buf === '') {
            break;
        }
        $n = fwrite($out, $buf);
        if ($n === false) {
            fclose($in); fclose($out); @unlink($dest);
            fail('STORE_FAILED', 'ডিস্কে লেখা ব্যর্থ', 500);
        }
        $written += $n;
    }
    fclose($in);
    fclose($out);
    return $written;
}

/** ইনপুট JSON ফিল্ড থেকে ছোট id (36) নর্মালাইজ। */
function file_id_param($raw): string
{
    return substr(trim((string)$raw), 0, 36);
}

/** অ্যাকাউন্ট-আউটপুট: অ্যাপ যা দেখাবে (সাইজ মানব-বোধক করে নয় — অ্যাপই করবে)। */
function file_att_out(array $a): array
{
    return [
        'id'         => $a['id'],
        'conv'       => $a['conversation_id'],
        'kind'       => $a['kind'],
        'name'       => $a['file_name'],
        'mime'       => $a['mime_type'],
        'size'       => (int)$a['size_bytes'],
        'sha256'     => (string)($a['sha256'] ?? ''),
        'state'      => $a['state'],
        'chunk_size' => (int)$a['chunk_size'],
        'chunks'     => (int)$a['chunk_count'],
    ];
}
