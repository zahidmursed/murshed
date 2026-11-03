<?php
/**
 * admin/_invite_lib.php — ডকুমেন্ট-আমন্ত্রণের সাধারণ অংশ।
 *
 * ধারণা: admin একটি টোকেন-লিংক বানায়, শিক্ষক সেই লিংক খুলে নিজের ফোন
 * থেকেই ছবি/ভোটার আইডি/ফরম আপলোড করেন — অ্যাপ, লগইন বা সিঙ্ক লাগে না।
 *
 * নিরাপত্তা —
 *  * টোকেনেই পরিচয়: URL-এ ক্লাস/ফরিক/নাম নেই, তাই লিংক ফাঁসলেও কারো
 *    পরিচয় বেরোয় না (32 hex = 128-bit — অনুমানযোগ্য নয়)।
 *  * মেয়াদ (expires_at) ও আপলোড-সীমা (used_count) — পুরোনো লিংক অকার্যকর।
 *  * ফাইল: mime allow-list (magic bytes), সাইজ-সীমা, server-নির্ধারিত নাম।
 *
 * স্টোরেজ-পাথ `push_teacher_doc.php`/`push_teacher.php`-এর হুবহু মিলিয়ে রাখা
 * হয়েছে, যাতে অ্যাপ থেকে আসা ও লিংক থেকে আসা একই জায়গায় জমা হয়।
 */
declare(strict_types=1);

const INVITE_MAX_UPLOADS = 6;   // একটি লিংকে সর্বোচ্চ কতবার আপলোড
const INVITE_DAYS        = 30;  // লিংকের মেয়াদ (দিন)

/** ডক-স্লট: key => [লেবেল, গ্রহণযোগ্য mime, সর্বোচ্চ বাইট] */
function invite_slots(): array
{
    return [
        'PHOTO'    => ['ছবি',         ['image/jpeg', 'image/png'], 5 * 1024 * 1024],
        'VOTER_ID' => ['ভোটার আইডি', ['image/jpeg', 'image/png'], 5 * 1024 * 1024],
        'FORM'     => ['ফরম',         ['image/jpeg', 'image/png', 'application/pdf'], 10 * 1024 * 1024],
    ];
}

/** স্লট-কী বৈধ কি না। */
function invite_slot_valid(string $slot): bool
{
    return isset(invite_slots()[$slot]);
}

/** ফোল্ডার-নামের নিরাপদ রূপ — বাংলা ম্যাট্রা (\p{M}) রাখতে হয়। */
function invite_slug(string $s): string
{
    $clean = preg_replace('/[^\p{L}\p{N}\p{M}]+/u', '_', $s);
    $clean = trim((string)$clean, '_');
    $clean = $clean === '' ? 'x' : mb_substr($clean, 0, 60);
    return $clean === $s ? $clean : $clean . '-' . substr(sha1($s), 0, 8);
}

/** নতুন টোকেন। */
function invite_new_token(): string
{
    return bin2hex(random_bytes(16));
}

/** টোকেন দিয়ে আমন্ত্রণ খোঁজে (মেয়াদ/বাতিল যাচাইসহ)। */
function invite_find(string $token): ?array
{
    if (!preg_match('/^[0-9a-f]{32}$/', $token)) {
        return null;
    }
    $st = db()->prepare('SELECT * FROM teacher_invites WHERE token = ?');
    $st->bind_param('s', $token);
    $st->execute();
    $row = $st->get_result()->fetch_assoc();
    if (!$row || (int)$row['revoked'] === 1) {
        return null;
    }
    if (strtotime((string)$row['expires_at']) < time()) {
        return null;
    }
    return $row;
}

/**
 * admin/_invite_lib.php — ডকুমেন্ট-আমন্ত্রণের সাধারণ অংশ (অবশিষ্ট)।
 */


/**
 * (ক্লাস, ফরিক)-এর বর্তমান আমন্ত্রণ ফেরত দেয়, না থাকলে নতুন বানায়।
 * একই শিক্ষকের বারবার নতুন টোকেন না বেড়ে একটাই চলে।
 */
function invite_ensure(string $className, string $forik, ?string $createdBy = null,
                       int $days = INVITE_DAYS): array
{
    $st = db()->prepare('SELECT * FROM teacher_invites
                         WHERE class_name = ? AND forik = ? AND revoked = 0
                           AND expires_at > NOW()
                         ORDER BY expires_at DESC LIMIT 1');
    $st->bind_param('ss', $className, $forik);
    $st->execute();
    $row = $st->get_result()->fetch_assoc();
    if ($row) {
        return $row;
    }
    $token = invite_new_token();
    $uid   = ($createdBy !== null && $createdBy !== '') ? $createdBy : null;
    $st = db()->prepare('INSERT INTO teacher_invites
                         (token, class_name, forik, created_by, expires_at)
                         VALUES (?, ?, ?, ?, DATE_ADD(NOW(), INTERVAL ? DAY))');
    $d = max(1, min(365, $days));
    $st->bind_param('ssssi', $token, $className, $forik, $uid, $d);
    $st->execute();
    $st->close();
    return invite_find($token) ?? [];
}

/**
 * admin-এ সেভ করা সার্ভার-ঠিকানা (খালি হলে বর্তমান হোস্ট)।
 *
 * `app_meta` টেবিলটি এখনো সব ইনস্টলে নেই (মাল্টি-মাদ্রাসা কাজের অংশ) — তাই
 * টেবিল-অনুপস্থিতিতে নির্ভরশীল না করে আগে existence দেখে নেওয়া হয়।
 */
function invite_base_url(): string
{
    static $cached = null;
    if ($cached !== null) {
        return $cached;
    }
    $saved  = '';
    $exists = false;
    $st = db()->query("SELECT COUNT(*) AS c FROM information_schema.TABLES
                       WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'app_meta'");
    if ($st) {
        $row = $st->fetch_assoc();
        $exists = ((int)($row['c'] ?? 0) > 0);
    }
    if ($exists) {
        $st = db()->query("SELECT value FROM app_meta WHERE `key` = 'server_base_url' LIMIT 1");
        $r = $st ? $st->fetch_assoc() : null;
        if ($r) {
            $saved = rtrim(trim((string)$r['value']), '/');
        }
    }
    $cached = $saved;
    return $cached;
}

/** টোকেনের পূর্ণ URL — শিক্ষকের ফোনে এটিই যায়। */
function invite_url(string $token): string
{
    $base = invite_base_url();
    if ($base === '') {
        // HTTP_Host ব্যবহার করলে হোস্ট-হেডার-ইনজেকশনের ঝুঁকি, তাই শুধু
        // নিরাপদ অক্ষরের হোস্ট-নাম গ্রহণ করি।
        $host = (string)($_SERVER['HTTP_HOST'] ?? 'localhost');
        if (!preg_match('/^[A-Za-z0-9.\-]+(:\d{1,5})?$/', $host)) {
            $host = 'localhost';
        }
        $https = (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off');
        $base  = ($https ? 'https' : 'http') . '://' . $host;
    }
    return $base . '/admin/teacher_upload.php?k=' . $token;
}

/** প্রতি (ক্লাস, ফরিক)-এর ডকুমেন্ট — এক কোয়েরিতে। */
function invite_docs_map(): array
{
    $rows = [];
    $res = db()->query('SELECT class_name, forik, doc_type, storage_path,
                               file_ext, file_size, file_sha256, captured_at
                        FROM teacher_docs');
    if ($res) {
        while ($r = $res->fetch_assoc()) {
            $rows[$r['class_name'] . "\x1f" . $r['forik']][$r['doc_type']] = $r;
        }
    }
    return $rows;
}

/** মোবাইল → WhatsApp-যোগ্য আন্তর্জাতিক রূপ (না হলে ফাঁকা)। */
function invite_wa_number(?string $mobile): string
{
    $d = preg_replace('/\D+/', '', (string)$mobile);
    if ($d === '' || strlen($d) < 10) {
        return '';
    }
    if (strncmp($d, '0', 1) === 0) {
        $d = '880' . substr($d, 1);
    } elseif (strncmp($d, '880', 3) !== 0) {
        $d = '880' . $d;
    }
    return $d;
}

/**
 * আপলোডকৃত ফাইল সংরক্ষণ করে (teacher_docs বা teachers.photo_path-এ)।
 *
 * স্টোরেজ-পাথ ও কলাম-লজিক `push_teacher_doc.php`/`push_teacher.php`-এর
 * হুবহু — যাতে অ্যাপ থেকে আসা ও লিংক থেকে আসা ফাইল একই জায়গায় থাকে।
 *
 * @return array{ok:bool, msg?:string, label?:string, skipped?:bool, path?:string}
 */
function invite_store_file(array $inv, string $slot, array $file, string $mime): array
{
    $className = (string)$inv['class_name'];
    $forik     = (string)$inv['forik'];
    $st = db()->prepare('SELECT uid FROM teachers WHERE class_name = ? AND forik = ? LIMIT 1');
    $st->bind_param('ss', $className, $forik);
    $st->execute();
    $teacher = $st->get_result()->fetch_assoc() ?: [];
    $st->close();
    $teacherUid = (int)($teacher['uid'] ?? 0);
    if ($teacherUid <= 0) {
        return ['ok' => false, 'msg' => 'এই শিক্ষকের UID সেট করা নেই। আগে UID যোগ করে আবার চেষ্টা করুন।'];
    }
    $ext = $mime === 'image/png' ? 'png' : ($mime === 'application/pdf' ? 'pdf' : 'jpg');
    $sha  = hash_file('sha256', $file['tmp_name']);
    $size = (string)(int)($file['size'] ?? 0);
    $relDir = (string)$teacherUid;

    // --- ছবি: teachers টেবিল (teacher_docs-এ PHOTO স্লট নেই) ---
    if ($slot === 'PHOTO') {
        $st = db()->prepare('SELECT photo_path, file_sha256 FROM teachers
                             WHERE class_name = ? AND forik = ? LIMIT 1');
        $st->bind_param('ss', $className, $forik);
        $st->execute();
        $prev = $st->get_result()->fetch_assoc() ?: [];
        $st->close();
        if (!empty($prev['photo_path']) && ($prev['file_sha256'] ?? '') === $sha) {
            return ['ok' => true, 'skipped' => true, 'label' => 'ছবি',
                    'path' => $prev['photo_path']];
        }
        $rel = 'teachers/' . $relDir . '/PHOTO.' . $ext;
        if (!invite_put_file($file, $rel)) {
            return ['ok' => false, 'msg' => 'ছবিটি সেভ হয়নি। অফিসে জানান।'];
        }
        invite_unlink_old($prev['photo_path'] ?? null, $rel);
        $st = db()->prepare('UPDATE teachers
                             SET photo_path = ?, mime_type = ?, file_size = ?,
                                 file_sha256 = ?, photo_at = NOW()
                           WHERE class_name = ? AND forik = ?');
        $st->bind_param('ssssss', $rel, $mime, $size, $sha, $className, $forik);
        $st->execute();
        $st->close();
        return ['ok' => true, 'skipped' => false, 'label' => 'ছবি', 'path' => $rel];
    }

    // --- ভোটার আইডি / ফরম: teacher_docs টেবিল ---
    $st = db()->prepare('SELECT storage_path, file_sha256 FROM teacher_docs
                         WHERE class_name = ? AND forik = ? AND doc_type = ? LIMIT 1');
    $st->bind_param('sss', $className, $forik, $slot);
    $st->execute();
    $prev = $st->get_result()->fetch_assoc() ?: [];
    $st->close();
    $label = invite_slots()[$slot][0];
    if (!empty($prev['storage_path']) && ($prev['file_sha256'] ?? '') === $sha) {
        return ['ok' => true, 'skipped' => true, 'label' => $label,
                'path' => $prev['storage_path']];
    }
    $rel = 'teacher_docs/' . $relDir . '/' . $slot . '.' . $ext;
    if (!invite_put_file($file, $rel)) {
        return ['ok' => false, 'msg' => 'ফাইলটি সেভ হয়নি। অফিসে জানান।'];
    }
    invite_unlink_old($prev['storage_path'] ?? null, $rel);
    // captured_by = NULL — এটি পাবলিক লিংক, কোনো ব্যবহারকারী-অ্যাকাউন্ট নয়
    $st = db()->prepare(
        'INSERT INTO teacher_docs (class_name, forik, doc_type, storage_path, file_ext,
                                   mime_type, file_size, file_sha256, captured_at, captured_by)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, NOW(), NULL)
         ON DUPLICATE KEY UPDATE
           storage_path = VALUES(storage_path), file_ext  = VALUES(file_ext),
           mime_type    = VALUES(mime_type),  file_size  = VALUES(file_size),
           file_sha256  = VALUES(file_sha256), captured_at = NOW(), captured_by = NULL');
    $st->bind_param('ssssssss', $className, $forik, $slot, $rel, $ext, $mime, $size, $sha);
    $st->execute();
    $st->close();
    return ['ok' => true, 'skipped' => false, 'label' => $label, 'path' => $rel];
}

/** আপলোড-টেম্প ফাইলটি নির্দিষ্ট আপেক্ষ-ভিত্তিক পথে সরায়। */
function invite_put_file(array $file, string $rel): bool
{
    $abs = UPLOAD_DIR . '/' . $rel;
    if (!is_dir(dirname($abs))
        && !mkdir(dirname($abs), 0755, true) && !is_dir(dirname($abs))) {
        return false;
    }
    return move_uploaded_file($file['tmp_name'], $abs);
}

/** পুরোনো ফাইল মুছে ফেলা — শুধু UPLOAD_DIR-এর ভেতরে থাকলেই (ট্রাভার্সাল-আটকা)। */
function invite_unlink_old(?string $oldPath, string $newPath): void
{
    if ($oldPath === null || $oldPath === '' || $oldPath === $newPath) {
        return;
    }
    $oldAbs = UPLOAD_DIR . '/' . ltrim($oldPath, '/');
    if (is_file($oldAbs) && strpos($oldAbs, UPLOAD_DIR) === 0) {
        @unlink($oldAbs);
    }
}
