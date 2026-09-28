<?php
/**
 * Dakhila Camera API — সাধারণ কনফিগ (XAMPP)
 * এই ফাইলেই DB-পাসওয়ার্ড; প্রোডাকশনে ওয়েবরুটের বাইরে রাখা ভালো।
 */

// ▼▼▼ আপনার পরিবেশ অনুযায়ী বদলান ▼▼▼
const DB_HOST = '127.0.0.1';
const DB_NAME = 'dakhila_camera';
const DB_USER = 'root';          // XAMPP ডিফল্ট; প্রোডাকশনে আলাদা ইউজার বানান
const DB_PASS = '';              // XAMPP-এ খালি; প্রোডাকশনে অবশ্যই পাসওয়ার্ড
// ▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲

// কখনোই PHP এরর/ওয়ার্নিং সরাসরি রেসপন্সে দেখানো হয় না:
//  * ফাইল-পাথ, SQL খণ্ড বা DB-বিবরণ লিক করে (XAMPP-এ display_errors ডিফল্টে On)
//  * JSON-এর আগে কোনো আউটপুট গেলে অ্যাপের `_decode` "BAD_JSON" ত্রুটি দেখায়
// এরর লগে লেখা থাকে (php_error.log) — ডিবাগে সেটাই দেখুন, বন্ধ করবেন না।
ini_set('display_errors', '0');
ini_set('display_startup_errors', '0');
error_reporting(E_ALL);

/** ছবি-ফাইল রাখার ফোল্ডার (এই api/ ফোল্ডারের পাশে) */
const UPLOAD_DIR = __DIR__ . '/../uploads';

/** টোকেন কত দিন বৈধ (দিন) */
const TOKEN_DAYS = 60;

/** JSON রেসপন্স + বন্ধ */
function json_out(array $data, int $code = 200): void {
    http_response_code($code);
    header('Content-Type: application/json; charset=utf-8');
    echo json_encode($data, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}

function fail(string $code, string $message, int $http = 400): void {
    json_out(['ok' => false, 'error' => $code, 'message' => $message], $http);
}

/** MySQLi সংযোগ (utf8mb4) */
function db(): mysqli {
    static $db = null;
    if ($db === null) {
        mysqli_report(MYSQLI_REPORT_ERROR | MYSQLI_REPORT_STRICT);
        try {
            $db = new mysqli(DB_HOST, DB_USER, DB_PASS, DB_NAME);
            $db->set_charset('utf8mb4');
        } catch (mysqli_sql_exception $e) {
            fail('DB_ERROR', 'ডাটাবেজ সংযোগ ব্যর্থ — config.php যাচাই করুন', 500);
        }
    }
    return $db;
}

/** POST-বডি JSON পড়া */
function body(): array {
    $raw = file_get_contents('php://input');
    if ($raw === '' || $raw === false) return [];
    $j = json_decode($raw, true);
    return is_array($j) ? $j : [];
}

/** Authorization: Bearer <token> → users-রো (না মিললে 401) */
function require_user(): array {
    $hdr = $_SERVER['HTTP_AUTHORIZATION'] ?? ($_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? '');
    if (!preg_match('/Bearer\s+(\S+)/i', $hdr, $m)) {
        fail('NO_TOKEN', 'লগইন প্রয়োজন', 401);
    }
    $token = $m[1];
    $stmt = db()->prepare(
        'SELECT u.*, t.device_id AS tk_device_id, t.device_manufacturer AS tk_device_manufacturer,
                t.device_model AS tk_device_model, t.android_version AS tk_android_version,
                t.sdk_int AS tk_sdk_int, t.app_version AS tk_app_version,
                t.abi AS tk_abi, t.last_seen_at AS tk_last_seen_at
           FROM auth_tokens t JOIN users u ON u.id = t.user_id
          WHERE t.token = ? AND t.expires_at > NOW() LIMIT 1');
    $stmt->bind_param('s', $token);
    $stmt->execute();
    $user = $stmt->get_result()->fetch_assoc();
    if (!$user) fail('BAD_TOKEN', 'সেশন শেষ — আবার লগইন করুন', 401);
    touch_last_seen($token, $user);
    return $user;
}

/**
 * টোকেন-ভিত্তিক সেশনের "শেষ দেখা" হালনাগাদ (অ্যাপ কতদিন পরে সিঙ্ক করেছে)।
 *
 * প্রতিটি অনুরোধে UPDATE লেখা টেবিল-লক নিতে পারে, তাই একই মিনিটে আবার লেখা
 * হয় না — ছোট ট্রাফিকে ঝামেলা হয় না, তবু সময় হালনাগাদ থাকে।
 */
function touch_last_seen(string $token, array $user): void
{
    static $touched = [];
    $bucket = (int)(time() / 300);
    if (isset($touched[$bucket])) {
        return;
    }
    $touched[$bucket] = true;
    try {
        $st = db()->prepare('UPDATE auth_tokens
                             SET last_seen_at = NOW(),
                                 device_manufacturer = COALESCE(NULLIF(?, \'\'), device_manufacturer),
                                 device_model        = COALESCE(NULLIF(?, \'\'), device_model),
                                 android_version     = COALESCE(NULLIF(?, \'\'), android_version),
                                 sdk_int             = COALESCE(NULLIF(?, 0), sdk_int),
                                 app_version        = COALESCE(NULLIF(?, \'\'), app_version),
                                 abi                 = COALESCE(NULLIF(?, \'\'), abi)
                           WHERE token = ?');
        // bind_param()-এ ভ্যারিয়েবল দিতে হয় (by-reference) — ক্যাস্ট-এক্সপ্রেশন
        // দিলে PHP fatal দেয়, আর try/catch সেটি লুকিয়ে দেয়।
        $mfr  = (string)($user['tk_device_manufacturer'] ?? '');
        $mod  = (string)($user['tk_device_model'] ?? '');
        $andr = (string)($user['tk_android_version'] ?? '');
        $sdk  = (int)($user['tk_sdk_int'] ?? 0);
        $app  = (string)($user['tk_app_version'] ?? '');
        $abi  = (string)($user['tk_abi'] ?? '');
        $st->bind_param('sssisss', $mfr, $mod, $andr, $sdk, $app, $abi, $token);
        $st->execute();
        $st->close();
    } catch (Throwable $e) {
        // পুরোনো স্কিমায় কলাম না থাকলে — সিঙ্ক যেন ভাঙে না, তাই নীরবে এড়ানো
    }
}

/** admin না হলে 403 */
function require_admin(array $user): void {
    if (($user['role'] ?? '') !== 'admin') {
        fail('FORBIDDEN', 'কেবল admin-এর অনুমতি আছে', 403);
    }
}

function uuid4(): string {
    $b = random_bytes(16);
    $b[6] = chr((ord($b[6]) & 0x0f) | 0x40);
    $b[8] = chr((ord($b[8]) & 0x3f) | 0x80);
    return vsprintf('%s%s-%s-%s-%s-%s%s%s', str_split(bin2hex($b), 4));
}

function new_token(): string {
    return bin2hex(random_bytes(32));
}

/* ==========================================================================
 * পাসওয়ার্ড সংরক্ষণ-নীতি  (⚠️ নিরাপত্তা-সংশ্লিষ্ট — ভালো করে পড়ে বদলান)
 * --------------------------------------------------------------------------
 * PASSWORD_STORAGE:
 *   'plain' → bcrypt হ্যাশের **সাথে** `users.password_plain` কলামে মানুষ-পাঠ্য
 *             কপিও রাখা হয়। উদ্দেশ্য: অফিস/অ্যাডমিন শিক্ষককে পাসওয়ার্ড দেখে
 *             বলতে পারে। ⚠️ ঝুঁকি: DB-ডাম্প / phpMyAdmin / ব্যাকআপ ফাঁস হলে
 *             পাসওয়ার্ড সরাসরি পড়া যায় — এবং লোকটি অন্য জায়গায় একই পাসওয়ার্ড
 *             ব্যবহার করলে (যেমন ব্যক্তিগত জিমেইল) সেই অ্যাকাউন্টও ঝুঁকিতে পড়ে।
 *             তাই: `api/config.php` ওয়েবরুটের বাইরে রাখুন, DB-ইউজারের পাসওয়ার্ড
 *             দিন, ডাম্প ফাইল ওয়েবরুটে রাখবেন না, এবং HTTPS ব্যবহার করুন।
 *   'hash'  → শুধু bcrypt (ডিফল্ট নিরাপদ আচরণ)। ফিরে যেতে চাইলে এখানে 'hash'
 *             দিন — পুরনো পাসওয়ার্ড হ্যাশ থেকেই কাজ করতে থাকবে।
 * ========================================================================== */
const PASSWORD_STORAGE = 'plain';

/** আসল পাসওয়ার্ড দেখা/রাখার সুবিধা চালু আছে কি না (প্যানেলে সতর্কবার্তার জন্য)। */
function pw_plain_enabled(): bool
{
    return PASSWORD_STORAGE === 'plain';
}

/** `users.password_plain` কলামটি আছে কি না (পুরনো ইনস্টলে না-ও থাকতে পারে)। */
function pw_plain_column_exists(): bool
{
    static $has = null;
    if ($has === null) {
        try {
            $r = db()->query("SHOW COLUMNS FROM users LIKE 'password_plain'");
            $has = $r !== false && $r->num_rows > 0;
        } catch (Throwable $e) {
            $has = false;
        }
    }
    return $has;
}

/** কলামটি না থাকলে নিজে থেকে তৈরি করে দেয় (পুরোনো ইনস্টল থেকে স্কিমা বদলের জন্য)। */
function pw_ensure_plain_column(): bool
{
    if (pw_plain_column_exists()) {
        return true;
    }
    try {
        db()->query("ALTER TABLE users ADD COLUMN password_plain VARCHAR(190) NULL AFTER password_hash");
        return true;
    } catch (Throwable $e) {
        return pw_plain_column_exists();
    }
}

/** নতুন/বদলানো পাসওয়ার্ড সংরক্ষণের মান — ['hash' => ..., 'plain' => ...|null] */
function pw_store(string $plain): array
{
    $keepPlain = pw_plain_enabled() && pw_ensure_plain_column();
    return [
        'hash'  => password_hash($plain, PASSWORD_DEFAULT),
        'plain' => $keepPlain ? $plain : null,
    ];
}

/**
 * users-এর পাসওয়ার্ড দুই-ফিল্ড (hash + plain) একসঙ্গে লেখে।
 * কলাম না থাকলে শুধু hash লেখা হয় (পুরোনো স্কিমা-সহ সার্ভারও চলবে)।
 */
function pw_save(string $uid, string $plain): void
{
    $p = pw_store($plain);
    if (($p['plain'] ?? null) !== null) {
        $st = db()->prepare('UPDATE users SET password_hash = ?, password_plain = ? WHERE id = ?');
        $st->bind_param('sss', $p['hash'], $p['plain'], $uid);
    } else {
        $st = db()->prepare('UPDATE users SET password_hash = ? WHERE id = ?');
        $st->bind_param('ss', $p['hash'], $uid);
    }
    $st->execute();
}

/**
 * লগইন-যাচাই। plaintext কপি থাকলে সেটিই (hash_equals — timing-safe), নইলে
 * bcrypt হ্যাশ। হ্যাশে মিলে গেলে এবং plaintext কপি খালি থাকলে **এখুনি কপিটা
 * লিখে রাখা হয়** (পুরনো ইনস্টলের স্বয়ংক্রিয় মাইগ্রেশন)।
 */
function pw_check(array $row, string $plain): bool
{
    if ($plain === '') {
        return false;
    }
    $stored = (string)($row['password_plain'] ?? '');
    if ($stored !== '') {
        return hash_equals($stored, $plain);
    }
    $hash = (string)($row['password_hash'] ?? '');
    if ($hash === '' || !password_verify($plain, $hash)) {
        return false;
    }
    if (pw_plain_enabled() && pw_ensure_plain_column() && !empty($row['id'])) {
        try {
            $st = db()->prepare('UPDATE users SET password_plain = ? WHERE id = ?');
            $uid = (string)$row['id'];
            $st->bind_param('ss', $plain, $uid);
            $st->execute();
        } catch (Throwable $e) {
            // মাইগ্রেশন ব্যর্থ হলেও লগইন আটকাবে না
        }
    }
    return true;
}
