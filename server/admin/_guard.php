<?php
/**
 * admin/_guard.php — ওয়েব-অ্যাডমিন প্যানেলের সাধারণ bootstrap (প্রতিটি পেজের
 * শুরুতেই include হয়)।
 *
 * * `../api/config.php` থেকে db() ও helpers আসে (display_errors বন্ধও ওখানেই)
 * * সেশন-কুকি: HttpOnly + SameSite=Lax (LAN-এও CSRF/স্ক্রিপ্ট-চুরি কমায়)
 * * login + **admin role** বাধ্যতামূলক
 * * সব POST-এ CSRF টোকেন যাচাই; সব আউটপুট HTML-escape
 * * আপলোড-ফাইলের পাথ realpath দিয়ে যাচাই (path-traversal অসম্ভব)
 * * সরল brute-force থ্রোটল (৫ ভুল → ৫ মিনিট)
 *
 * নিরাপত্তা: এই ফাইল সরাসরি ব্রাউজারে খোলা যায় না (`admin/.htaccess`-এ `^_` ব্লকড)।
 */
declare(strict_types=1);

require_once __DIR__ . '/../api/config.php';
require_once __DIR__ . '/../api/_user_audit_lib.php';

if (session_status() !== PHP_SESSION_ACTIVE) {
    $https = (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off');
    session_name('dakhila_admin');

    // পুরনো /admin পাথের কুকি থাকলে ব্রাউজার থেকে মুছে ফেলার হেডার পাঠাই (পাথ / এ স্থানান্তরের দ্বন্দ্ব দূর করতে)
    if (!empty($_COOKIE['dakhila_admin']) && !headers_sent()) {
        setcookie('dakhila_admin', '', [
            'expires'  => time() - 3600,
            'path'     => '/admin',
            'secure'   => $https,
            'httponly' => true,
            'samesite' => 'Lax',
        ]);
    }

    // path ফিক্সড রাখা হয়েছে — যেকোনো IP/hostname থেকে একই session চলবে
    // (dynamic dirname ব্যবহারে ভিন্ন URL-এ session মিলত না)
    session_set_cookie_params([
        'lifetime' => 0,
        'path'     => '/', // URL-রুট — /dakhila_camera/admin ও /Jamiatussunnah_apps/admin উভয়েই সেশন চলবে
        'httponly' => true,
        'samesite' => 'Lax',
        'secure'   => $https,
    ]);
    session_start();
}

/**
 * প্যানেল-সেশনের নিষ্ক্রিয়-সময়সীমা (২০২৬-১১-১৮ সিদ্ধান্ত: ৮ ঘণ্টা)।
 * শেয়ার্ড কম্পিউটারে ট্যাব খোলা রেখে চলে গেলেও অ্যাকাউন্ট সুরক্ষিত থাকে।
 */
const ADMIN_IDLE_SECONDS = 8 * 3600;
if (!empty($_SESSION['uid'])) {
    $last = (int)($_SESSION['last_activity'] ?? 0);
    if ($last > 0 && (time() - $last) > ADMIN_IDLE_SECONDS) {
        $savedCsrf = $_SESSION['csrf'] ?? null;
        $_SESSION = [];
        session_regenerate_id(true);
        if ($savedCsrf !== null) {
            $_SESSION['csrf'] = $savedCsrf;
        }
        $_SESSION['idle_expired'] = 1;
    } else {
        $_SESSION['last_activity'] = time();
    }
}

/** লগইন করা ইউজার (না থাকলে null)। */
function admin_user(): ?array
{
    static $cached = false;
    static $user = null;
    if ($cached) {
        return $user;
    }
    $cached = true;
    $uid = $_SESSION['uid'] ?? null;
    if (!is_string($uid) || $uid === '') {
        return null;
    }
    $stmt = db()->prepare('SELECT * FROM users WHERE id = ? LIMIT 1');
    $stmt->bind_param('s', $uid);
    $stmt->execute();
    $row = $stmt->get_result()->fetch_assoc();
    // আর্কাইভড/স্থগিত অ্যাকাউন্ট — প্যানেল-সেশনও অকার্যকর (২০২৬-১১-১৮)
    if ($row && (!empty($row['archived_at']) || (int)($row['is_suspended'] ?? 0) === 1)) {
        unset($_SESSION['uid']);
        $row = null;
    }
    $user = $row ? [
        'id'        => $row['id'],
        'email'     => $row['email'],
        'full_name' => $row['full_name'],
        'role'      => $row['role'],
        'username'  => $row['username'] ?? '',
    ] : null;
    return $user;
}

/** admin না হলে প্যানেল দেখাবে না। রিটার্ন: ইউজার-রো। */
function require_admin_panel(): array
{
    $u = admin_user();
    if ($u === null) {
        header('Location: login.php');
        exit;
    }
    if (($u['role'] ?? '') !== 'admin') {
        http_response_code(403);
        header('Content-Type: text/html; charset=utf-8');
        echo '<!doctype html><meta charset="utf-8"><p style="font:16px system-ui;padding:24px">'
            . 'এই প্যানেল কেবল <b>admin</b> ব্যবহারকারীর জন্য। '
            . '<a href="logout.php">লগআউট</a></p>';
        exit;
    }
    return $u;
}

/** HTML escape (XSS প্রতিরোধ)। */
function h($s): string
{
    return htmlspecialchars((string)$s, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8');
}

function redirect(string $to): void
{
    header('Location: ' . $to);
    exit;
}

// ---------------------------------------------------------------- CSRF ------
function csrf_token(): string
{
    if (empty($_SESSION['csrf'])) {
        $_SESSION['csrf'] = bin2hex(random_bytes(32));
    }
    return (string)$_SESSION['csrf'];
}

function csrf_field(): string
{
    return '<input type="hidden" name="csrf" value="' . h(csrf_token()) . '">';
}

/** POST-এ CSRF বাধ্যতামূলক — না মিললে 400। */
function csrf_verify(): void
{
    $sent = (string)($_POST['csrf'] ?? '');
    $have = (string)($_SESSION['csrf'] ?? '');
    if ($have === '' || $sent === '' || !hash_equals($have, $sent)) {
        http_response_code(400);
        exit('CSRF যাচাই ব্যর্থ — পেজ রিফ্রেশ করে আবার চেষ্টা করুন।');
    }
}

// --------------------------------------------------------------- flash ------
function flash(string $msg, string $type = 'ok'): void
{
    $_SESSION['flash'] = ['m' => $msg, 't' => $type];
}

function take_flash(): ?array
{
    $f = $_SESSION['flash'] ?? null;
    unset($_SESSION['flash']);
    return is_array($f) ? $f : null;
}

// ------------------------------------------------------- পাথ ও ফরম্যাট ------
/**
 * `documents.storage_path` (যেমন `docs/554/PHOTO.png`) → ডিস্কের নিরাপদ
 * absolute path। ফাইল না থাকলে বা UPLOAD_DIR-এর বাইরে হলে null (traversal আটকায়)।
 */
function upload_abs_path(?string $storage): ?string
{
    $storage = str_replace('\\', '/', trim((string)$storage));
    if ($storage === '' || strpos($storage, '..') !== false) {
        return null;
    }
    $root = realpath(UPLOAD_DIR);
    if ($root === false) {
        return null;
    }
    $real = realpath($root . '/' . ltrim($storage, '/'));
    if ($real === false || !is_file($real)) {
        return null;
    }
    $rootN = str_replace('\\', '/', $root);
    $realN = str_replace('\\', '/', $real);
    if (strpos($realN, $rootN . '/') !== 0) {
        return null;
    }
    return $real;
}

function human_size($bytes): string
{
    $b = (int)$bytes;
    if ($b <= 0) {
        return '—';
    }
    if ($b < 1024) {
        return $b . ' B';
    }
    if ($b < 1048576) {
        return round($b / 1024, 1) . ' KB';
    }
    return round($b / 1048576, 2) . ' MB';
}

function dt($v): string
{
    $s = trim((string)$v);
    return $s === '' ? '—' : h($s);
}

function pct(int $part, int $total): string
{
    return $total > 0 ? round($part * 100 / $total, 1) . '%' : '—';
}

// ---------------------------------------------------------- ছাত্রের ফিল্ড ----
/**
 * ওয়েব-অ্যাডমিন থেকে সম্পাদনা-যোগ্য ছাত্রের ফিল্ড → [কলাম => সর্বোচ্চ দৈর্ঘ্য]।
 *
 * একটাই তালিকা ব্যবহার করি ফর্ম রেন্ডার ও POST সেভ — তাই যোগ/বাদ দেওয়া
 * এক জায়গা। মোবাইলের `student_edit_screen.dart`-এর হেডার-ফিল্ডের সাথে মিলিয়ে।
 *
 * নিরাপত্তা: কলাম-নাম ডাটাবেস থেকে আসা allow-list, কখনো ইউজার ইনপুট নয়।
 */
function student_editable_fields(): array
{
    return [
        'stu_name'          => 190,
        'stu_name_en'       => 190,
        'stu_name_ar'       => 190,
        'father_name'       => 190,
        'father_name_en'    => 190,
        'father_name_ar'    => 190,
        'mother_name'       => 190,
        'mother_name_en'    => 190,
        'mother_name_ar'    => 190,
        'class_name'        => 190,
        'class_level'       => 64,
        'forik_no'          => 32,
        'dakhila_year'      => 16,
        'marhala'           => 190,
        'exam_year'         => 16,
        'birth_date'        => 32,
        'birth_certificate_no' => 64,
        'guardian_mobile'   => 32,
        'address_vill'      => 190,
        'address_po'        => 190,
        'address_ps'        => 190,
        'address_dist'      => 190,
        'avg_num_month'     => 32,
        'avg_num_1st'       => 32,
        'avg_num_2nd'       => 32,
        'avg_num_final'     => 32,
    ];
}

/** ফাঁকা মান ড্যাশ দেখায় (মোবাইলের `_d()`-এর সমান)। */
function dv($v): string
{
    $s = trim((string)$v);
    return $s === '' ? '—' : h($s);
}

// ------------------------------------------------------------ throttle ------
/** IP+ইমেইল ভিত্তিক ভুল-লগইনের হিসাব (schema বদল ছাড়াই, temp-এ ফাইল)। */
function throttle_file(string $bucket): string
{
    $dir = sys_get_temp_dir() . '/dakhila_admin_throttle';
    if (!is_dir($dir)) {
        @mkdir($dir, 0700, true);
    }
    return $dir . '/' . sha1($bucket) . '.json';
}

function throttle_state(string $bucket): array
{
    $f = throttle_file($bucket);
    if (!is_file($f)) {
        return ['hits' => 0, 'until' => 0];
    }
    $j = json_decode((string)@file_get_contents($f), true);
    return is_array($j) ? $j : ['hits' => 0, 'until' => 0];
}

function throttle_fail(string $bucket): void
{
    $s = throttle_state($bucket);
    $s['hits'] = (int)($s['hits'] ?? 0) + 1;
    if ($s['hits'] >= 5) {
        $s['until'] = time() + 300; // ৫ ভুল → ৫ মিনিট ব্লক
        $s['hits'] = 0;
    }
    @file_put_contents(throttle_file($bucket), json_encode($s));
}

/** ব্লকড থাকলে বাকি সেকেন্ড, নইলে 0। */
function throttle_blocked(string $bucket): int
{
    $s = throttle_state($bucket);
    $until = (int)($s['until'] ?? 0);
    return $until > time() ? $until - time() : 0;
}

function throttle_clear(string $bucket): void
{
    @unlink(throttle_file($bucket));
}

/** না-মোছা (active) ডকুমেন্ট থেকে students-এর ক্যাশ-কলাম হালনাগাদ। */
function refresh_student_doc_counts(string $dakhila): void
{
    $stmt = db()->prepare(
        "UPDATE students s SET
           s.is_captured = IF(EXISTS (SELECT 1 FROM documents d
               WHERE d.dakhila = s.dakhila AND d.doc_type = 'PHOTO' AND d.deleted_at IS NULL), 1, 0),
           s.total_docs = (SELECT COUNT(*) FROM documents d
               WHERE d.dakhila = s.dakhila AND d.deleted_at IS NULL)
         WHERE s.dakhila = ?");
    $stmt->bind_param('s', $dakhila);
    $stmt->execute();
}

// ------------------------------------------------------- ডকুমেন্ট আপলোড ------
/** ডকুমেন্টের জন্য ডিরেক্টরি নিশ্চিত করে (uploads/docs/<dakhila>/)। */
function ensure_doc_dir(string $dakhila): string {
    $root = realpath(UPLOAD_DIR);
    if ($root === false) {
        @mkdir(UPLOAD_DIR, 0755, true);
        $root = realpath(UPLOAD_DIR);
    }
    $dir = $root . '/docs/' . $dakhila;
    if (!is_dir($dir)) {
        @mkdir($dir, 0755, true);
    }
    return $dir;
}

/**
 * আপলোড করা ফাইল যাচাই ও সেভ করে।
 * রিটার্ন: ['storage_path' => ..., 'mime_type' => ..., 'file_size' => ..., 'file_sha256' => ..., 'ext' => ...]
 * ব্যর্থ হলে Exception ফেলে।
 */
function save_uploaded_doc(array $file, string $dakhila, string $docType): array {
    $allowed = [
        'image/jpeg'   => 'jpg',
        'image/png'    => 'png',
        'application/pdf' => 'pdf',
    ];
    $maxSize = 5 * 1024 * 1024; // ৫ MB

    $err = (int)($file['error'] ?? UPLOAD_ERR_OK);
    if ($err !== UPLOAD_ERR_OK) {
        switch ($err) {
            case UPLOAD_ERR_INI_SIZE:
            case UPLOAD_ERR_FORM_SIZE:
                $msg = 'ফাইলটি খুব বড়।'; break;
            case UPLOAD_ERR_PARTIAL:
                $msg = 'আপলোড আধফে বন্ধ হয়ে গেল।'; break;
            case UPLOAD_ERR_NO_FILE:
                $msg = 'কোনো ফাইল পাওয়া যায়নি।'; break;
            case UPLOAD_ERR_NO_TMP_DIR:
                $msg = 'সার্ভারের অস্থায়ী ফোল্ডার নেই।'; break;
            case UPLOAD_ERR_CANT_WRITE:
                $msg = 'ফাইল লেখা গেল না।'; break;
            case UPLOAD_ERR_EXTENSION:
                $msg = 'পিএইচএক্সটেনশন আপলোড বন্ধ করেছে।'; break;
            default:
                $msg = 'আপলোডে অজানা ত্রুটি (কোড ' . $err . ')।'; break;
        }
        throw new Exception($msg);
    }
    $tmp = $file['tmp_name'] ?? '';
    if (!is_uploaded_file($tmp)) {
        throw new Exception('অকার্যকর আপলোড ফাইল।');
    }
    $finfo = new \finfo(\FILEINFO_MIME_TYPE);
    $mime = $finfo->file($tmp);
    if (!array_key_exists($mime, $allowed)) {
        throw new Exception('শুধু JPG, PNG বা PDF আপলোড করা যাবে। পাওয়া গেছে: ' . h($mime));
    }
    $size = (int)filesize($tmp);
    if ($size === 0 || $size > $maxSize) {
        throw new Exception('ফাইলের আকার ৫ মেবির কম হতে হবে।');
    }
    $sha = hash_file('sha256', $tmp);
    $ext = $allowed[$mime];
    $dir = ensure_doc_dir($dakhila);
    $abs = $dir . '/' . $docType . '.' . $ext;
    if (!move_uploaded_file($tmp, $abs)) {
        throw new Exception('ফাইল ডিস্কে সেভ করা যায়নি।');
    }
    $rel = 'docs/' . $dakhila . '/' . $docType . '.' . $ext;
    return [
        'storage_path' => $rel,
        'mime_type'    => $mime,
        'file_size'    => $size,
        'file_sha256'  => $sha,
        'ext'          => $ext,
    ];
}

/** CSV ঘরে ফর্মুলা-ইনজেকশন এড়ানো (=, +, -, @ দিয়ে শুরু হলে ' দিয়ে এগিয়ে দিই)। */
function csv_safe($v): string
{
    $v = (string)$v;
    if ($v !== '' && strpos('=+-@', $v[0]) !== false) {
        return "'" . $v;
    }
    return $v;
}
