<?php
/**
 * Jamiatussunnah Apps API — হোস্টিং কনফিগ **টেমপ্লেট**।
 *
 * এই ফাইলটি `tool/deploy/build-hosting-zip.php` ডিপ্লয়-জিপ বানানোর সময়
 * `api/config.php` হিসেবে বসায় — অর্থাৎ এটি git-এ ট্র্যাকড (পাবলিক রিপো)।
 * তাই **এখানে কোনো আসল সিক্রেট থাকা চলবে না**; `tool/secrets-check.php`
 * গেট ঠিক সেটাই পাহারা দেয়।
 *
 * আসল মান দুটি জায়গা থেকে আসে:
 *   ১. `tool/deploy/config-hosting.local.php` — লোকাল/ডিপ্লয়-মেশিনে রাখা
 *      ফাইল, gitignore-কৃত। থাকলে নিচে `require` হয়ে সব ধ্রুবক আগেই
 *      define করে দেয় (তাই টেমপ্লেটের প্লেসহোল্ডার আর প্রয়োগ হয় না)।
 *   ২. হোস্টিংয়ে হাতে বসানো — টেমপ্লেটের `PUT_*` মানগুলো বদলে।
 *
 * টেমপ্লেটে প্লেসহোল্ডার থাকলে `build-hosting-zip.php`-এর নিজস্ব যাচাই
 * ("config DB বসানো", "config Pusher Secret বসানো") ফেল করবে — অর্থাৎ
 * ভুলে প্লেসহোল্ডারসহ জিপ বানানো যাবে না।
 */

// ▼▼▼ লোকাল/ডিপ্লয়-মেশিনের আসল মান (gitignore-কৃত — কমিটে যায় না) ▼▼▼
$__localCfg = __DIR__ . '/config-hosting.local.php';
if (is_file($__localCfg)) {
    require $__localCfg;
}
unset($__localCfg);
// ▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲

// ▼▼▼ আপনার পরিবেশ অনুযায়ী বদলান (হোস্টিং ও লোকাল অটো-ডিটেক্ট) ▼▼▼
$httpHost = $_SERVER['HTTP_HOST'] ?? ($_SERVER['SERVER_NAME'] ?? '');
if (stripos($httpHost, 'jamiatussunnah.charkamlapurmadrasa.com') !== false) {
    // লাইভ cPanel হোস্টিং
    defined('DB_HOST') || define('DB_HOST', 'localhost');
    defined('DB_NAME') || define('DB_NAME', 'jaaebcph_jamiatussunnah');
    defined('DB_USER') || define('DB_USER', 'jaaebcph_jamiatussunnah');
    defined('DB_PASS') || define('DB_PASS', 'PUT_DB_PASS');
} else {
    // লোকাল XAMPP / ডেভেলপমেন্ট
    defined('DB_HOST') || define('DB_HOST', '127.0.0.1');
    defined('DB_NAME') || define('DB_NAME', 'dakhila_camera');
    defined('DB_USER') || define('DB_USER', 'root');
    defined('DB_PASS') || define('DB_PASS', '');
}
// ▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲▲

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// Pusher Channels — রিয়েলটাইম চ্যাট নোটিফিকেশন (Node.js ছাড়া)
// App ID / cluster গোপন নয়; key পাবলিক (ব্রাউজারেও যায়)। শুধু secret গোপন।
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
defined('PUSHER_ENABLED') || define('PUSHER_ENABLED', true);
defined('PUSHER_APP_ID')  || define('PUSHER_APP_ID',  '2211099');
defined('PUSHER_KEY')     || define('PUSHER_KEY',     'PUT_PUSHER_KEY');
defined('PUSHER_SECRET')  || define('PUSHER_SECRET',  'PUT_PUSHER_SECRET');
defined('PUSHER_CLUSTER') || define('PUSHER_CLUSTER', 'ap1');
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

// কখনোই PHP এরর/ওয়ার্নিং সরাসরি রেসপন্সে দেখানো হয় না:
//  * ফাইল-পাথ, SQL খণ্ড বা DB-বিবরণ লিক করে (XAMPP-এ display_errors ডিফল্টে On)
//  * JSON-এর আগে কোনো আউটপুট গেলে অ্যাপের `_decode` "BAD_JSON" ত্রুটি দেখায়
// এরর লগে লেখা থাকে (php_error.log) — ডিবাগে সেটাই দেখুন, বন্ধ করবেন না।
ini_set('display_errors', '0');
ini_set('display_startup_errors', '0');
error_reporting(E_ALL);

// ── সময়-অঞ্চল (P0.4) ────────────────────────────────────────────────────────
// হোস্টিংয়ের PHP ডিফল্ট UTC হলে MySQL-এর `NOW()` (ঢাকা) থেকে ৬ ঘণ্টা পিছিয়ে
// গণনা হতো — হাজিরা ০০:০০–০৫:৫৯-এ গতকালের তারিখে বসত, লিংকও আগে মেয়াদোত্তীর্ণ
// হতো। তাই পুরো সার্ভার-পক্ষ এখানেই পিন করা হলো (admin/api/tool সব config.php
// হয়ে যায়)।
date_default_timezone_set('Asia/Dhaka');

// ── mbstring polyfill ────────────────────────────────────────────────────────
// শেয়ার্ড হোস্টিংয়ে mbstring extension বন্ধ থাকতে পারে (PHP 8.x ini-select)।
// নিচের stub-গুলো সেই ক্ষেত্রে UTF-8 নিরাপদ বিকল্প দেয়।
// mbstring থাকলে এই ব্লক কোনো প্রভাব ফেলে না।
if (!defined('MB_CASE_UPPER')) define('MB_CASE_UPPER', 0);
if (!defined('MB_CASE_LOWER')) define('MB_CASE_LOWER', 1);
if (!defined('MB_CASE_TITLE')) define('MB_CASE_TITLE', 2);

if (!function_exists('mb_strlen')) {
    function mb_strlen(string $s, string $enc = 'UTF-8'): int {
        // UTF-8 character count via preg (PCRE always available)
        return (int)preg_match_all('/./su', $s);
    }
}
if (!function_exists('mb_substr')) {
    function mb_substr(string $s, int $start, ?int $length = null, string $enc = 'UTF-8'): string {
        $pattern = $length === null
            ? '/\X/su'
            : '/\X/su';
        preg_match_all('/\X/su', $s, $m);
        $chars = $m[0];
        $slice = $length === null
            ? array_slice($chars, $start)
            : array_slice($chars, $start, $length);
        return implode('', $slice);
    }
}
if (!function_exists('mb_strtolower')) {
    function mb_strtolower(string $s, string $enc = 'UTF-8'): string {
        return strtolower($s); // ASCII-safe; full Unicode needs iconv/intl
    }
}
if (!function_exists('mb_strtoupper')) {
    function mb_strtoupper(string $s, string $enc = 'UTF-8'): string {
        return strtoupper($s);
    }
}
if (!function_exists('mb_convert_case')) {
    function mb_convert_case(string $s, int $mode, string $enc = 'UTF-8'): string {
        return $mode === MB_CASE_UPPER ? strtoupper($s)
             : ($mode === MB_CASE_LOWER ? strtolower($s) : ucwords(strtolower($s)));
    }
}
if (!function_exists('mb_convert_encoding')) {
    function mb_convert_encoding(string $s, string $to, string $from = 'UTF-8'): string {
        // iconv ফলব্যাক; না-পেলে হুবহু ফেরায়
        if (function_exists('iconv')) {
            $r = @iconv($from, $to . '//IGNORE', $s);
            return $r === false ? $s : $r;
        }
        return $s;
    }
}
if (!function_exists('mb_strpos')) {
    function mb_strpos(string $h, string $n, int $offset = 0, string $enc = 'UTF-8') {
        return strpos($h, $n, $offset);
    }
}
// ── mbstring polyfill শেষ ───────────────────────────────────────────────────

/** ছবি-ফাইল রাখার ফোল্ডার (এই api/ ফোল্ডারের পাশে) */
const UPLOAD_DIR = __DIR__ . '/../uploads';

/** টোকেন কত দিন বৈধ (দিন) */
const TOKEN_DAYS = 60;

/**
 * অতিরিক্ত ws-Origin হোস্ট (LAN-এর বাইরে সাজানোর সময়)।
 * LAN-স্কোপে খালি-ই ঠিক: `ws_origin_ok()` localhost/`.local`/প্রাইভেট IP
 * নিজেই চেনে (V3 #৫৯)। উদাহরণ: ['school.example.edu']
 */
const WS_EXTRA_ORIGINS = ['jamiatussunnah.charkamlapurmadrasa.com'];

/**
 * WebRTC ICE-সার্ভার (STUN/TURN) — **ইন্টারনেট/শেয়ার্ড-হোস্টিং কলের জন্য**।
 * ---------------------------------------------------------------------------
 * ফোনের অ্যাপ (`call_ice.php`, টোকেন-সুরক্ষিত) ও ব্রাউজার প্যানেল
 * (call.php/chat.php → rtc.js) দুই জায়গাই এই মান টেনে নেয়, তাই TURN-এর
 * username/credential **APK/JS-এ হার্ডকোড হয় না** — কেবল সার্ভারেই থাকে।
 * এখানে Metered-এর ফ্রি টিয়ার (২০ GB/মাস) সেট করা: STUN + TURN (UDP/TCP/TLS)।
 * credential ঘোরাতে হলে dashboard.metered.ca → TURN → Credentials থেকে নতুনটা
 * নিয়ে শুধু নিচের ব্লক বদলান; অ্যাপে কিছু বদলানো/রিবিল্ড করা লাগবে না।
 * খালি `[]` রাখলে অ্যাপ/প্যানেল LAN-only আচরণে (host-candidate) ফিরে যায়।
 */
const ICE_SERVERS = [
    // Metered TURN (ফ্রি টিয়ার: ২০ GB/মাস, workspace: jamiatussunnah_apps)।
    // ভিন্ন NAT/মোবাইল-ডেটায় STUN ব্যর্থ হলে TURN রিলে করে; `turns:` (TLS 443)
    // কর্পোরেট/অফিস ফায়ারওয়ালেও পার হয়।
    // ⚠️ credential বদলালে কেবল এই ব্লকটাই বদলাতে হবে — APK-তে কিছু হার্ডকোড নেই,
    // অ্যাপ/প্যানেল `call_ice.php` থেকেই টানে।
    ['urls' => 'stun:stun.relay.metered.ca:80'],
    ['urls' => 'turn:global.relay.metered.ca:80',
     'username' => '8b73865024e36b513120f5bd', 'credential' => 'HH2lZvPOg17QUPxe'],
    ['urls' => 'turn:global.relay.metered.ca:80?transport=tcp',
     'username' => '8b73865024e36b513120f5bd', 'credential' => 'HH2lZvPOg17QUPxe'],
    ['urls' => 'turn:global.relay.metered.ca:443',
     'username' => '8b73865024e36b513120f5bd', 'credential' => 'HH2lZvPOg17QUPxe'],
    ['urls' => 'turns:global.relay.metered.ca:443?transport=tcp',
     'username' => '8b73865024e36b513120f5bd', 'credential' => 'HH2lZvPOg17QUPxe'],
    // Google STUN (Metered-এ সমস্যা হলেও ICE যেন দাঁড়ায়)
    ['urls' => 'stun:stun.l.google.com:19302'],
    ['urls' => 'stun:stun1.l.google.com:19302'],
];

/**
 * ICE_SERVERS-কে স্যানিটাইজড অ্যারে হিসেবে ফেরায় (ভুল শেপ বাদ)।
 * `$src` দিলে সেই মান ধরে (গেট-টেস্টের জন্য); না-দিলে লাইভ ICE_SERVERS কনস্ট।
 */
function ice_servers(?array $src = null): array {
    $out = [];
    foreach (($src ?? (array)ICE_SERVERS) as $s) {
        if (!is_array($s) || empty($s['urls'])) continue;
        $row = ['urls' => $s['urls']];
        if (isset($s['username']))   $row['username']   = (string)$s['username'];
        if (isset($s['credential'])) $row['credential'] = (string)$s['credential'];
        $out[] = $row;
    }
    return $out;
}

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

/* ---------------------------------------------------------------- ক্লাস-ক্রম ----
 * একাডেমিক ক্রম = `classes.level` (২ … ২৫)। ক্লাসের নামের বর্ণানুক্রমে সাজালে
 * "আদব" সবার আগে চলে আসে — যা মাদ্রাসার প্রকৃত ক্রম নয়। তাই সব ফরম/রিপোর্টে
 * ক্লাস সাজাতে নিচের হেল্পারগুলো ব্যবহার করুন (আলাদা করে ORDER BY class_name
 * লিখবেন না — `tool/class-order-check.php` তা ধরে ফেলে)।
 *
 * দুটি ভিন্ন ইন্টারফেস, কারণ দুই জায়গায় দুই রকম ডেটা:
 *   ১) students/teachers — ক্লাস-নাম VARCHAR, তাই JOIN করে level বের করতে হয়।
 *   ২) classes-ই মূল সোর্স — সেখানে সরাসরি `sort`/`level` কলাম আছে।
 * ---------------------------------------------------------------------------- */

/** ক্লাস-নাম → লেভেল ম্যাপ (একবারই লোড, তারপর মেমো)। */
function class_level_map(): array
{
    static $map = null;
    if ($map !== null) {
        return $map;
    }
    $map = [];
    try {
        // ক্রম জরুরি: FIELD() যে ক্রমে নাম পায়, সেই ক্রমেই সাজায়
        $res = db()->query('SELECT name, level FROM classes ORDER BY level, sort, name');
        while ($r = $res->fetch_assoc()) {
            $map[(string)$r['name']] = (int)$r['level'];
        }
    } catch (Throwable $e) {
        $map = [];   // টেবিল না থাকলে কলার নিজের ফলব্যাক ব্যবহার করবে
    }
    return $map;
}

/**
 * `$col` (ক্লাস-নামের VARCHAR কলাম) — একাডেমিক লেভেল অনুযায়ী সাজানোর ORDER BY।
 *
 * `$col` কখনো ইউজার-ইনপুট হতে পারবে না; সব কল-সাইটে হার্ডকোডেড নাম যায়
 * (যেমন `'s.class_name'`)। ম্যাপ না পেলে নামের ক্রমে ফলব্যাক।
 *
 * @return string SQL ORDER BY খণ্ড (কমা-বিচ্ছিন্ন, খালি নয়)
 */
function sql_class_order(string $col = 'class_name', string $dir = 'ASC'): string
{
    $dir = strtoupper($dir) === 'DESC' ? 'DESC' : 'ASC';
    $map = class_level_map();
    if (!$map) {
        return $col . ' ' . $dir;
    }
    // FIELD()-এর প্রথম আর্গুমেন্ট NULL হলে 0 ফেরে → NULL সবার আগে যায়,
    // তাই অজানা/NULL ক্লাসকে CASE দিয়ে আলাদা করে পিছনে পাঠানো হয়েছে।
    // (বন্ধনী-জোড়া বুলিয়ানের পরে ASC লিখলে MariaDB ভুল পার্স করে — তাই CASE।)
    $args = [];
    foreach (array_keys($map) as $n) {
        $args[] = "'" . str_replace(["\\", "'"], ["\\\\", "\\'"], (string)$n) . "'";
    }
    $in = implode(',', $args);
    return 'CASE WHEN ' . $col . ' IN (' . $in . ') THEN 0 ELSE 1 END ' . $dir
         . ', FIELD(' . $col . ', ' . $in . ') ' . $dir
         . ', ' . $col . ' ' . $dir;
}

/** ফরিক/সেকশন নম্বরের প্রাকৃতিক ক্রম (১, ২, …, ১০ — ১, ১০, ২ নয়)। */
function sql_forik_order(string $col = 'forik_no', string $dir = 'ASC'): string
{
    $dir = strtoupper($dir) === 'DESC' ? 'DESC' : 'ASC';
    return '(' . $col . ' IS NULL OR ' . $col . ' = \'\') ASC, '
         . 'CAST(NULLIF(' . $col . ', \'\') AS UNSIGNED) ' . $dir . ', ' . $col . ' ' . $dir;
}

/** ক্লাস-নাম + ফরিক — একসাথে (বেশিরভাগ ফরমে এটাই দরকার)। */
function sql_class_forik_order(string $classCol = 'class_name',
                               string $forikCol = 'forik_no'): string
{
    return sql_class_order($classCol) . ', ' . sql_forik_order($forikCol);
}

/**
 * `classes` টেবিলের সারি (id/name/level/sort) — একাডেমিক ক্রমে।
 *
 * `$withCounts` দিলে প্রতিটি ক্লাসে সক্রিয় ছাত্রসংখ্যাও আসে।
 */
function classes_in_order(bool $withCounts = false): array
{
    try {
        if ($withCounts) {
            $res = db()->query(
                "SELECT c.id, c.name, c.display_name, c.level, c.sort,
                        COUNT(s.dakhila) AS students
                   FROM classes c
                   LEFT JOIN students s
                          ON s.class_id = c.id
                         AND s.deleted_at IS NULL
                         AND s.status = 'active'
                  GROUP BY c.id, c.name, c.display_name, c.level, c.sort
                  ORDER BY c.sort, c.level, c.name");
        } else {
            $res = db()->query(
                'SELECT id, name, display_name, level, sort FROM classes
                  ORDER BY sort, level, name');
        }
        return $res ? $res->fetch_all(MYSQLI_ASSOC) : [];
    } catch (Throwable $e) {
        return [];
    }
}

/** feedback/complaint ফিচার পুরোনো DB-তে না থাকলে সংজ্ঞা নিশ্চিত করে। */
function ensure_feedback_table(): void {
    db()->query(
        'CREATE TABLE IF NOT EXISTS feedbacks (
            id INT NOT NULL AUTO_INCREMENT,
            tracking_code VARCHAR(32) NOT NULL,
            type VARCHAR(20) NOT NULL DEFAULT "complaint",
            category VARCHAR(50) NOT NULL DEFAULT "general",
            is_anonymous TINYINT(1) NOT NULL DEFAULT 0,
            user_id VARCHAR(64) DEFAULT NULL,
            user_name VARCHAR(190) DEFAULT NULL,
            user_phone VARCHAR(32) DEFAULT NULL,
            title VARCHAR(190) NOT NULL,
            description TEXT NOT NULL,
            attachment_path VARCHAR(255) DEFAULT NULL,
            status VARCHAR(20) NOT NULL DEFAULT "pending",
            admin_note TEXT DEFAULT NULL,
            created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
            updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
            PRIMARY KEY (id),
            UNIQUE KEY tracking_code (tracking_code),
            KEY idx_fb_user (user_id),
            KEY idx_fb_status (status),
            KEY idx_fb_created (created_at)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci'
    );
}

/** POST-বডি JSON পড়া */
function body(): array {
    $raw = file_get_contents('php://input');
    if ($raw === '' || $raw === false) return !empty($_POST) ? $_POST : [];
    $raw = preg_replace('/^\xEF\xBB\xBF/', '', (string)$raw);
    $j = json_decode((string)$raw, true);
    if (is_array($j)) return $j;
    return !empty($_POST) ? $_POST : [];
}

/** Authorization: Bearer <token> থেকে টোকেন (না থাকলে খালি) */
function bearer_token(): string {
    $hdr = $_SERVER['HTTP_AUTHORIZATION'] ?? ($_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? '');
    return preg_match('/Bearer\s+(\S+)/i', $hdr, $m) ? (string)$m[1] : '';
}

/** Authorization: Bearer <token> → users-রো (না মিললে 401) */
function require_user(): array {
    $token = bearer_token();
    if ($token === '') {
        fail('NO_TOKEN', 'লগইন প্রয়োজন', 401);
    }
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
    if (!empty($user['archived_at'])) {
        fail('ACCOUNT_ARCHIVED', 'এই অ্যাকাউন্টটি আর্কাইভ করা হয়েছে। কর্তৃপক্ষের সাথে যোগাযোগ করুন।', 403);
    }
    if ((int)($user['is_suspended'] ?? 0) === 1) {
        $reason = trim((string)($user['suspend_reason'] ?? ''));
        fail('ACCOUNT_SUSPENDED', 'আপনার অ্যাকাউন্টটি স্থগিত রাখা হয়েছে।'
            . ($reason !== '' ? " কারণ: $reason" : '') . ' কর্তৃপক্ষের সাথে যোগাযোগ করুন।', 403);
    }
    touch_last_seen($token, $user);
    // ক্লায়েন্টে কখনোই পাসওয়ার্ড-হ্যাশ/লেগাসি প্লেইন যায় না
    unset($user['password_hash'], $user['password_plain']);
    return $user;
}

/** Authorization: Bearer <token> → users-রো অথবা null (লগইন ঐচ্ছিক হলে) */
function current_user(): ?array {
    $token = bearer_token();
    if ($token === '') return null;
    try {
        $stmt = db()->prepare(
            'SELECT u.* FROM auth_tokens t JOIN users u ON u.id = t.user_id
              WHERE t.token = ? AND t.expires_at > NOW() LIMIT 1');
        $stmt->bind_param('s', $token);
        $stmt->execute();
        $user = $stmt->get_result()->fetch_assoc();
        if (!$user) return null;
        if (!empty($user['archived_at']) || (int)($user['is_suspended'] ?? 0) === 1) return null;
        touch_last_seen($token, $user);
        unset($user['password_hash'], $user['password_plain']);
        return $user;
    } catch (Throwable $e) {
        return null;
    }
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
 * PASSWORD_ALGO — নতুন/আপগ্রেড হ্যাশে কোন অ্যালোরিদম:
 *   'argon2id' (ডিফল্ট, F2) → PHP-তে libsodium সমর্থন থাকলে ব্যবহার হয়; না-থাকলে
 *             স্বয়ংক্রিয়ভাবে bcrypt-এ নামে (লগইন ভাঙে না)। মাপা: এই পিসির
 *             PHP ৭.৪.৩৩-এ argon2id চলে, ৬৪ MiB/৪ টাইম = ~৯৪ মি.সে./লগইন।
 *   'bcrypt'  → পুরনো আচরণ (PASSWORD_DEFAULT)।
 *
 * P0: **প্লেইন-পাসওয়ার্ড সংরক্ষণ চিরতরে বন্ধ** — 'plain' মোড ও
 * `users.password_plain` কলাম আর নেই। লগইন যাচাই শুধু `password_verify`।
 * পুরোনো ইনস্টলে (কলাম/প্লেইন-কপি এখনো থাকলে) নিঃশেষ করতে:
 *   php tool/password-migrate-argon2.php            → অডিট (কিছু লেখে না)
 *   php tool/password-migrate-argon2.php --apply    → সবার হ্যাশ argon2id-এ উঠে
 *   php tool/password-migrate-argon2.php --verify --drop-column
 *                                                   → ব্যাকআপ → NULL → কলাম DROP
 * ========================================================================== */
const PASSWORD_ALGO = 'argon2id';

/**
 * argon2id সমর্থিত কিনা দেখে আসল PHP কনস্ট্যান্ট ফেরায় (ব্যাকআপ: bcrypt)।
 *
 * নী: PHP ৭.x-এ PASSWORD_ARGON2ID একটি **স্ট্রিং** ('argon2id') আর
 * PASSWORD_DEFAULT একটি int — তাই ফাংশনটির রিটার্ন টাইপ দেওয়া যায় না।
 */
function pw_algo()
{
    if (PASSWORD_ALGO === 'argon2id' && defined('PASSWORD_ARGON2ID')) {
        return PASSWORD_ARGON2ID;
    }
    if (PASSWORD_ALGO === 'argon2i' && defined('PASSWORD_ARGON2I')) {
        return PASSWORD_ARGON2I;
    }
    return PASSWORD_DEFAULT;
}

/**
 * argon2-এর খরচের সীমা — OWASP-এর পরামর্শের কাছাকাছি (৬৪ MiB)।
 * প্রতি লগইনে ~৯০ মি.সে. (মাপা) — লগইন তো দুই-চার মাসে একবার, তাই চলবে;
 * সস্তায় নামাতে চাইলে memory_cost কমান, কিন্তু ৮ MiB-এর নিচে যাবেন না।
 */
function pw_algo_options(): array
{
    $algo = pw_algo();
    if (defined('PASSWORD_ARGON2ID') && $algo === PASSWORD_ARGON2ID) {
        return ['memory_cost' => 65536, 'time_cost' => 4, 'threads' => 2];
    }
    if (defined('PASSWORD_ARGON2I') && $algo === PASSWORD_ARGON2I) {
        return ['memory_cost' => 65536, 'time_cost' => 4, 'threads' => 2];
    }
    return [];
}

/** হ্যাশ থেকে পঠনযোগ্য অ্যালোরিদম-লেবেল (অ্যাডমিন প্যানেল/টুল রিপোর্টে)। */
function pw_algo_of(string $hash): string
{
    if (strpos($hash, '$argon2id$') === 0) return 'argon2id';
    if (strpos($hash, '$argon2i$') === 0)  return 'argon2i';
    if (strpos($hash, '$2y$') === 0 || strpos($hash, '$2b$') === 0) return 'bcrypt';
    return $hash === '' ? 'খালি' : 'অজ্ঞাত';
}

/** বর্তমান নীতিতে হ্যাশটি আপগ্রেড-যোগ্য কি না। */
function pw_needs_upgrade(string $hash): bool
{
    if ($hash === '') {
        return true;
    }
    $opts = pw_algo_options();
    return $opts === []
        ? password_needs_rehash($hash, pw_algo())
        : password_needs_rehash($hash, pw_algo(), $opts);
}

/** নতুন/বদলানো পাসওয়ার্ডের হ্যাশ — P0: প্লেইন কপি আর রাখা হয় না।
 *
 * রিটার্ন-আকৃতি আগের মতোই (`['hash'=>..., 'plain'=>null]`) রাখা হয়েছে, যাতে
 * পুরোনো কল-সাইটগুলো `['hash']` পড়েই চলে — কলাম ড্রপের পরও কিছু ভাঙে না।
 */
function pw_store(string $plain): array
{
    $algo = pw_algo();
    $opts = pw_algo_options();
    $hash = $opts === [] ? password_hash($plain, $algo) : password_hash($plain, $algo, $opts);
    return ['hash' => $hash, 'plain' => null];
}

/**
 * users-এর পাসওয়ার্ড লেখে — **শুধু হ্যাশ** (P0-র পর `password_plain` কলাম নেই)।
 */
function pw_save(string $uid, string $plain): void
{
    $p = pw_store($plain);
    $st = db()->prepare('UPDATE users SET password_hash = ? WHERE id = ?');
    $st->bind_param('ss', $p['hash'], $uid);
    $st->execute();
}

/**
 * লগইন যাচাই — **সবসময় হ্যাশ দিয়ে** (`password_verify`)। F2-এর আগে প্লেইন কপি
 * থাকলে সেটিই তুলনা হতো, অর্থাৎ হ্যাশ কখনো যাচাইই হতো না — সেটি বন্ধ।
 *
 * মিলে গেলে হ্যাশ আজকের নীতিতে (argon2id) আপগ্রেড হয়, ইউজার কিছু না-করেই;
 * ফলে মাইগ্রেশন ধাপে-ধাপে স্বয়ংক্রিয়। নিচের প্লেইন-শাখাটি **কেবল উত্তরাধিকার
 * পাঠ** (পুরোনো ইনস্টল, হ্যাশ খালি + প্লেইন কপি আছে) — কিছু লেখে না; `--drop-column`
 * চালানোর পর কলাম না-থাকায় এই শাখা নিজেই অকার্যকর হয়ে যায়।
 */
function pw_check(array $row, string $plain): bool
{
    if ($plain === '') {
        return false;
    }
    $hash = (string)($row['password_hash'] ?? '');
    if ($hash !== '' && password_verify($plain, $hash)) {
        $uid = (string)($row['id'] ?? '');
        if ($uid !== '' && pw_needs_upgrade($hash)) {
            try {
                pw_save($uid, $plain);
            } catch (Throwable $e) {
                // আপগ্রেড ব্যর্থ হলেও লগইন আটকাবে না
            }
        }
        return true;
    }
    $stored = (string)($row['password_plain'] ?? '');
    $uid2 = (string)($row['id'] ?? '');
    if ($hash === '' && $stored !== '' && $uid2 !== '' && hash_equals($stored, $plain)) {
        try {
            pw_save($uid2, $plain);   // উত্তরাধিকার: এখনই হ্যাশ তৈরি
        } catch (Throwable $e) {
            // হ্যাশ বানাতে না-পারলেও এবারের লগইন চলবে
        }
        return true;
    }
    return false;
}
