<?php
/**
 * Jamiatussunnah Apps API — **হোস্টিং কনফিগ টেমপ্লেট** (ITnut BDIX Business)।
 * ---------------------------------------------------------------------------
 * এটি `server/api/config.php`-এর হুবহু কপি, শুধু ডিপ্লয়-মানগুলো বদলানো।
 * নিয়ম: হোস্টিংয়ে `api/config.php` হিসেবে এই ফাইলটি আপলোড করুন (নাম বদলে
 * `config.php`), তারপর নিচের ▼▼▼ ঘরের DB-তথ্য আপনার cPanel-এর মান দিয়ে পূরণ করুন।
 * সাবডোমেইন: jamiatussunnah.charkamlapurmadrasa.com
 * ⚠️ এই ফাইলে DB-পাসওয়ার্ড থাকে — কখনো git-এ কমিট করবেন না, পাবলিক শেয়ার নয়।
 */

// ▼▼▼ আপনার cPanel-এর ডাটাবেজ-তথ্য দিয়ে পূরণ করুন ▼▼▼
// cPanel → MySQL Databases: একটি DB ও ইউজার বানিয়ে সব প্রিভিলেজ দিন।
// DB_HOST সাধারণত 'localhost' (cPanel-এ লোকাল DB); দূর হলে হোস্টনাম দিন।
const DB_HOST = 'localhost';
const DB_NAME = 'PUT_DB_NAME';       // যেমন: charkaml_jamiatussunnah
const DB_USER = 'PUT_DB_USER';       // যেমন: charkaml_jsun
const DB_PASS = 'PUT_DB_PASSWORD';   // ইউজার-বানানোর সময় সেট করা পাসওয়ার্ড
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

/**
 * অতিরিক্ত ws-Origin হোস্ট (LAN-এর বাইরে সাজানোর সময়)।
 * LAN-স্কোপে খালি-ই ঠিক: `ws_origin_ok()` localhost/`.local`/প্রাইভেট IP
 * নিজেই চেনে (V3 #৫৯)। উদাহরণ: ['school.example.edu']
 */
const WS_EXTRA_ORIGINS = ['jamiatussunnah.charkamlapurmadrasa.com'];

/**
 * WebRTC ICE-সার্ভার (STUN/TURN) — **ইন্টারনেট/শেয়ার্ড-হোস্টিং কলের জন্য**।
 * ---------------------------------------------------------------------------
 * LAN-স্কোপে ডিফল্ট `[]` — অর্থাৎ আগের আচরণই বহাল (শুধু host-candidate,
 * কোনো STUN/TURN নেই)। ফোনের অ্যাপ (`call_ice.php`) ও ব্রাউজার প্যানেল
 * (call.php/chat.php → rtc.js) দুই জায়গাই এই মান টেনে নেয়, তাই TURN-এর
 * username/credential **APK-তে হার্ডকোড হয় না** — সার্ভারেই থাকে।
 *
 * ইন্টারনেটে তুললে সেট করুন (উদাহরণ):
 *   const ICE_SERVERS = [
 *     ['urls' => 'stun:stun.l.google.com:19302'],
 *     ['urls' => 'turn:turn.example.com:3478',
 *      'username' => 'USER', 'credential' => 'PASS'],
 *   ];
 * ⚠️ শেয়ার্ড হোস্টিংয়ে নিজস্ব coturn চালানো যায় না (root নেই) — বাইরের
 * TURN-সেবা (যেমন metered.ca-র ফ্রি টিয়ার) লাগবে। শুধু STUN দিলে একই NAT-এর
 * ভেতরে চলে, ভিন্ন NAT/মোবাইল-ডেটায় প্রায়ই TURN লাগে।
 * খালি রাখলে অ্যাপ/প্যানেল আগের LAN-only আচরণেই ফিরে যায় — কিছু ভাঙে না।
 */
const ICE_SERVERS = [
    // পাবলিক STUN — সঙ্গে সঙ্গে কাজ করে (একই NAT-এর ভেতরে কল ধরে)
    ['urls' => 'stun:stun.l.google.com:19302'],
    // ▼ ভিন্ন NAT/মোবাইল-ডেটায় কল ধরতে TURN প্রায়ই বাধ্য। বাইরের TURN-সেবা
    //   (যেমন metered.ca ফ্রি টিয়ার) থেকে পাওয়া মান নিচের লাইনে বসান ও আনকমেন্ট করুন:
    // ['urls' => 'turn:turn.YOURPROVIDER.com:3478',
    //  'username' => 'PUT_TURN_USER', 'credential' => 'PUT_TURN_PASS'],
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
    if ((int)($user['is_suspended'] ?? 0) === 1) {
        fail('ACCOUNT_SUSPENDED', 'আপনার অ্যাকাউন্টটি স্থগিত রাখা হয়েছে। কর্তৃপক্ষের সাথে যোগাযোগ করুন।', 403);
    }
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
 * PASSWORD_ALGO — নতুন/আপগ্রেড হ্যাশে কোন অ্যালোরিদম:
 *   'argon2id' (ডিফল্ট, F2) → PHP-তে libsodium সমর্থন থাকলে ব্যবহার হয়; না-থাকলে
 *             স্বয়ংক্রিয়ভাবে bcrypt-এ নামে (লগইন ভাঙে না)। মাপা: এই পিসির
 *             PHP ৭.৪.৩৩-এ argon2id চলে, ৬৪ MiB/৪ টাইম = ~৯৪ মি.সে./লগইন।
 *   'bcrypt'  → পুরনো আচরণ (PASSWORD_DEFAULT)।
 * PASSWORD_STORAGE:
 *   'hash'  (ডিফল্ট, F2-এর পর) → **শুধু হ্যাশ**। লগইন যাচাই সবসময় হ্যাশ দিয়েই
 *             হয় (`password_verify`) — অর্থাৎ DB ফাঁস হলেও পাসওয়ার্ড পড়া যায় না।
 *   'plain' → ঐতিহাসিক মোড: হ্যাশের *সাথে* `users.password_plain`-এ মানুষ-পাঠ্য
 *             কপিও রাখত, যাতে অ্যাডমিন শিক্ষককে পাসওয়ার্ড বলে দিতে পারেন।
 *             ⚠️ এটি নিরাপত্তা-ফাঁদ: ডাম্প/phpMyAdmin/ব্যাকআপ ফাঁস = সব পাসওয়ার্ড
 *             সরাসরি পাঠযোগ্য, শিক্ষক অন্য জায়গায় একই পাসওয়ার্ড ব্যবহার করলে
 *             সেগুলোও পড়ে। মোড বন্ধ করলেও **আগ থেকে জমা প্লেইন কপি `NULL` না করা
 *             পর্যন্ত ডেটাবেসে থেকে যায়** — সেটি এই টুল দিয়ে করুন:
 *             `php tool/password-migrate-argon2.php --scrub`
 * মাইগ্রেশন (পাসওয়ার্ড না জেনেই, কারণ প্লেইন কপি ছিল):
 *   php tool/password-migrate-argon2.php            → অডিট (কিছু লেখে না)
 *   php tool/password-migrate-argon2.php --apply    → সবার হ্যাশ argon2id-এ উঠে
 *   php tool/password-migrate-argon2.php --scrub    → প্লেইন কপি NULL (আগে ব্যাকআপ)
 * ========================================================================== */
const PASSWORD_ALGO = 'argon2id';
const PASSWORD_STORAGE = 'hash';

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
    $algo = pw_algo();
    $opts = pw_algo_options();
    $hash = $opts === [] ? password_hash($plain, $algo) : password_hash($plain, $algo, $opts);
    $keepPlain = pw_plain_enabled() && pw_ensure_plain_column();
    return [
        'hash'  => $hash,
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
 * লগইন যাচাই — **সবসময় হ্যাশ দিয়ে** (`password_verify`)। F2-এর আগে প্লেইন কপি
 * থাকলে সেটিই তুলনা হতো, অর্থাৎ হ্যাশ কখনো যাচাইই হতো না — সেটি বন্ধ।
 *
 * মিলে গেলে হ্যাশ আজকের নীতিতে (argon2id) আপগ্রেড হয়, ইউজার কিছু না-করেই;
 * ফলে মাইগ্রেশন ধাপে-ধাপে স্বয়ংক্রিয়। হ্যাশ কলাম একেবারে খালি (আগেকার
 * ইনস্টল) — শুধু সেখানেই প্লেইন কপি দিয়ে মিলিয়ে সঙ্গে সঙ্গে হ্যাশ বসানো হয়।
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
