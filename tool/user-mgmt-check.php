<?php
/**
 * tool/user-mgmt-check.php — ব্যবহারকারী ও প্রোফাইল ব্যবস্থাপনার read-only গেট
 *
 * ব্যবহার (লোকাল — api/config.php-এর DB_* ব্যবহার করে):
 *   php tool/user-mgmt-check.php
 *
 * ব্যবহার (লাইভ — শুধু env, স্ক্রিপ্টে পাসওয়ার্ড নয়):
 *   USER_DB_HOST=... USER_DB_NAME=... USER_DB_USER=... USER_DB_PASS=... \
 *   php tool/user-mgmt-check.php --live
 *
 * নীতি:
 *   * কোনো ডেটা লেখে না — কেবল SELECT ও ফাইল পড়া।
 *   * U1–U14: স্কিমা, টেবিল, এন্ডপয়েন্ট-সুরক্ষা, অডিট, অ্যাপ-ওয়্যারিং।
 *   * exit: 0 = সব PASS, 1 = কোনো FAIL, 2 = সংযোগ/আর্গুমেন্ট সমস্যা।
 */

declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    http_response_code(403);
    echo "CLI থেকে চালান: php tool/user-mgmt-check.php\n";
    exit(2);
}

$root = dirname(__DIR__);
$live = in_array('--live', $argv ?? [], true);

if ($live) {
    $host = (string)getenv('USER_DB_HOST');
    $name = (string)getenv('USER_DB_NAME');
    $user = (string)getenv('USER_DB_USER');
    $pass = (string)getenv('USER_DB_PASS');
    if ($host === '' || $name === '' || $user === '') {
        fwrite(STDERR, "লাইভ মোডে USER_DB_HOST, USER_DB_NAME, USER_DB_USER অবশ্যই দিন।\n");
        exit(2);
    }
    $modeLabel = 'লাইভ (read-only)';
} else {
    $cfg = $root . '/server/api/config.php';
    if (!is_file($cfg)) {
        fwrite(STDERR, "server/api/config.php পাওয়া যায়নি — লোকাল মোডের জন্য দরকার।\n");
        exit(2);
    }
    require_once $cfg;
    $host = defined('DB_HOST') ? DB_HOST : '127.0.0.1';
    $name = defined('DB_NAME') ? DB_NAME : '';
    $user = defined('DB_USER') ? DB_USER : '';
    $pass = defined('DB_PASS') ? DB_PASS : '';
    $modeLabel = 'লোকাল';
}

mysqli_report(MYSQLI_REPORT_OFF);
$db = @new mysqli($host, $user, $pass, $name);
if ($db->connect_errno) {
    fwrite(STDERR, "DB সংযোগ ব্যর্থ (" . $db->connect_errno . "): " . $db->connect_error . "\n");
    exit(2);
}
$db->set_charset('utf8mb4');

$passCount = 0;
$failCount = 0;
$warnCount = 0;
$skipCount = 0;

function out(string $tag, string $id, string $label, string $detail = ''): void
{
    $line = '[' . $tag . '] ' . str_pad($id, 4) . ' ' . $label;
    if ($detail !== '') {
        $line .= ' — ' . $detail;
    }
    echo $line . "\n";
}

function check(string $id, string $label, bool $ok, string $detail = ''): void
{
    global $passCount, $failCount;
    if ($ok) {
        $passCount++;
        out('PASS', $id, $label, $detail);
    } else {
        $failCount++;
        out('FAIL', $id, $label, $detail);
    }
}

function warn(string $id, string $label, string $detail = ''): void
{
    global $warnCount;
    $warnCount++;
    out('WARN', $id, $label, $detail);
}

function info(string $id, string $label, string $detail = ''): void
{
    out('INFO', $id, $label, $detail);
}

function skip(string $id, string $label, string $detail = ''): void
{
    global $skipCount;
    $skipCount++;
    out('SKIP', $id, $label, $detail);
}

function tableExists(mysqli $db, string $t): bool
{
    $t = $db->real_escape_string($t);
    $r = $db->query("SELECT COUNT(*) AS c FROM information_schema.TABLES
                     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = '$t'");
    if (!$r) { return false; }
    $row = $r->fetch_assoc();
    $r->free();
    return ((int)($row['c'] ?? 0)) > 0;
}

function columnExists(mysqli $db, string $t, string $c): bool
{
    $t = $db->real_escape_string($t);
    $c = $db->real_escape_string($c);
    $r = $db->query("SELECT COUNT(*) AS c FROM information_schema.COLUMNS
                     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = '$t' AND COLUMN_NAME = '$c'");
    if (!$r) { return false; }
    $row = $r->fetch_assoc();
    $r->free();
    return ((int)($row['c'] ?? 0)) > 0;
}

function one(mysqli $db, string $sql)
{
    $r = $db->query($sql);
    if (!$r) { return null; }
    $row = $r->fetch_row();
    $r->free();
    return $row[0] ?? null;
}

function src(string $path): string
{
    return is_file($path) ? (string)file_get_contents($path) : '';
}

echo "ব্যবহারকারী ও প্রোফাইল গেট — {$modeLabel}\n";
echo "DB: {$name}\n" . str_repeat('-', 56) . "\n";

// ---------------------------------------------------------------------------
// U1 — users-এ প্রোফাইল-কলাম
// ---------------------------------------------------------------------------
$cols = ['username', 'is_suspended', 'last_login_at', 'last_login_ip',
         'must_change_password', 'suspend_reason', 'suspended_at', 'suspended_by',
         'archived_at'];
$missing = [];
foreach ($cols as $c) {
    if (!columnExists($db, 'users', $c)) { $missing[] = $c; }
}
check('U1', 'users-এ ৯টি প্রোফাইল-কলাম', $missing === [],
    $missing === [] ? implode(', ', $cols) : 'নেই: ' . implode(', ', $missing));

// ---------------------------------------------------------------------------
// U2 — সহায়ক টেবিল ও অডিট-অ্যাকশন
// ---------------------------------------------------------------------------
$tables = ['user_audit', 'password_reset_requests', 'password_reset_attempts'];
$tMissing = [];
foreach ($tables as $t) {
    if (!tableExists($db, $t)) { $tMissing[] = $t; }
}
check('U2', 'সহায়ক টেবিল ৩টি', $tMissing === [],
    $tMissing === [] ? implode(', ', $tables) : 'নেই: ' . implode(', ', $tMissing));

$actionsOk = false;
$actDetail = 'user_audit নেই';
if (tableExists($db, 'user_audit')) {
    $r = $db->query("SHOW COLUMNS FROM user_audit LIKE 'action'");
    $row = $r ? $r->fetch_assoc() : null;
    if ($r) { $r->free(); }
    $type = (string)($row['Type'] ?? '');
    $need = ['archive', 'restore', 'suspend', 'unsuspend', 'password_set',
             'password_self', 'role', 'session_revoke', 'reset_issue', 'login'];
    $absent = [];
    foreach ($need as $a) {
        if (strpos($type, "'" . $a . "'") === false) { $absent[] = $a; }
    }
    $actionsOk = $type !== '' && $absent === [];
    $actDetail = $absent === [] ? $type : 'অনুপস্থিত: ' . implode(', ', $absent);
}
check('U3', 'user_audit.action-এ প্রয়োজনীয় মান', $actionsOk, $actDetail);

// ---------------------------------------------------------------------------
// U4 — schema.sql ক্যানোনিকাল ও password_plain মুক্ত
// ---------------------------------------------------------------------------
$schema = src($root . '/server/schema.sql');
$sMissing = [];
foreach ($cols as $c) {
    if (strpos($schema, $c) === false) { $sMissing[] = 'users.' . $c; }
}
foreach ($tables as $t) {
    if (strpos($schema, 'CREATE TABLE IF NOT EXISTS ' . $t) === false
        && strpos($schema, 'CREATE TABLE ' . $t) === false) {
        $sMissing[] = 'table ' . $t;
    }
}
check('U4', 'schema.sql-এ সব কলাম/টেবিল', $sMissing === [],
    $sMissing === [] ? 'ক্যানোনিকাল স্কিমা পূর্ণ' : 'নেই: ' . implode(', ', $sMissing));

check('U5', 'schema.sql-এ password_plain নেই',
    strpos($schema, 'password_plain') === false,
    strpos($schema, 'password_plain') === false ? 'প্লেইনটেক্সট কলাম যোগ হয়নি' : 'আবার যোগ হয়েছে!');

// ---------------------------------------------------------------------------
// U6 — পাসওয়ার্ড-হ্যাশ স্বাস্থ্য
// ---------------------------------------------------------------------------
$hasPlainCol = columnExists($db, 'users', 'password_plain');
$total = (int)(one($db, 'SELECT COUNT(*) FROM users') ?? 0);
$argon = (int)(one($db, "SELECT COUNT(*) FROM users WHERE password_hash LIKE '\$argon2id\$%'") ?? 0);
$legacyEnc = (int)(one($db, "SELECT COUNT(*) FROM users
                              WHERE password_hash = 'ENC' OR password_hash = ''
                                 OR password_hash IS NULL") ?? 0);
check('U6', 'হ্যাশ argon2id', $argon > 0 && $argon === $total - $legacyEnc,
    "{$argon}/{$total} ইউজার argon2id; লিগ্যাসি {$legacyEnc}");

if ($legacyEnc > 0) {
    if ($hasPlainCol) {
        $plain = (int)(one($db, "SELECT COUNT(*) FROM users
                                  WHERE (password_hash IS NULL OR password_hash = '')
                                    AND password_plain IS NOT NULL AND password_plain <> ''") ?? 0);
        warn('U7', 'লিগ্যাসি এনক্রিপ্টেড ইউজার', "{$legacyEnc}টি; প্লেইন-ফিল্ডে {$plain}টি — রোটেশনে argon2id-তে রূপান্তর হবে");
    } else {
        warn('U7', 'লিগ্যাসি হ্যাশ', "{$legacyEnc}টি — রোটেশনে argon2id-তে রূপান্তর হবে");
    }
} else {
    check('U7', 'প্লেইনটেক্সট হ্যাশ নেই', true, 'সব ইউজারের হ্যাশ-ফিল্ড পূরণ');
}

// ---------------------------------------------------------------------------
// U8 — এন্ডপয়েন্ট আছে ও টোকেন-সুরক্ষিত
// ---------------------------------------------------------------------------
$apiFiles = ['me.php', 'account_update.php', 'account_password.php',
             'account_sessions.php', 'account_session_revoke.php',
             'password_reset_request.php', 'logout.php'];
$apiMissing = [];
foreach ($apiFiles as $f) {
    if (!is_file($root . '/server/api/' . $f)) { $apiMissing[] = $f; }
}
check('U8', 'প্রোফাইল-এন্ডপয়েন্ট ৭টি', $apiMissing === [],
    $apiMissing === [] ? implode(', ', $apiFiles) : 'নেই: ' . implode(', ', $apiMissing));

$guarded = true;
$unguarded = [];
foreach (['me.php', 'account_update.php', 'account_password.php',
          'account_sessions.php', 'account_session_revoke.php', 'logout.php'] as $f) {
    $s = src($root . '/server/api/' . $f);
    if (strpos($s, 'require_user()') === false) { $guarded = false; $unguarded[] = $f; }
}
check('U9', 'সব ব্যক্তিগত এন্ডপয়েন্টে require_user()', $guarded,
    $guarded ? '৬টি ফাইল' : 'ছাড়া: ' . implode(', ', $unguarded));

// ---------------------------------------------------------------------------
// U10 — পাসওয়ার্ড/সেশন-বাতিলের নিরাপদ আচরণ (সোর্স-পরীক্ষা)
// ---------------------------------------------------------------------------
$pwSrc = src($root . '/server/api/account_password.php');
check('U10', 'পাসওয়ার্ড বদলে চলমান টোকেন টেকে',
    strpos($pwSrc, 'token <> ?') !== false && strpos($pwSrc, 'must_change_password = 0') !== false,
    'অন্য টোকেন DELETE; must_change_password রিসেট');

$loSrc = src($root . '/server/api/logout.php');
check('U11', 'লগআউট শুধু নিজের টোকেন মুছে',
    strpos($loSrc, 'require_user()') !== false
    && strpos($loSrc, 'AND token = ?') !== false,
    'DELETE ... WHERE user_id = ? AND token = ?');

$loginSrc = src($root . '/server/api/login.php');
check('U12', 'লগইনে last_login + archived/suspend ব্লক',
    strpos($loginSrc, 'last_login_at') !== false
    && strpos($loginSrc, 'archived_at') !== false
    && strpos($loginSrc, 'is_suspended') !== false,
    'login.php');

// ---------------------------------------------------------------------------
// U13 — অ্যাডমিন-প্যানেল সুরক্ষা ও অডিট
// ---------------------------------------------------------------------------
$guard = src($root . '/server/admin/_guard.php');
check('U13', 'প্যানেলে ৮-ঘণ্টা নিষ্ক্রিয়তা-টাইমআউট',
    strpos($guard, 'ADMIN_IDLE_SECONDS') !== false
    && strpos($guard, '8 * 3600') !== false,
    '_guard.php');

$adminsOk = true;
$admDetail = [];
foreach ([
    ['users.php', ['archive', 'restore', 'suspend', 'unsuspend', 'password_set', 'session_revoke', 'role']],
    ['reset_requests.php', ['reset_issue', 'reject']],
    ['registrations.php', ['approve', 'create']],
] as [$f, $acts]) {
    $s = src($root . '/server/admin/' . $f);
    $absent = [];
    foreach ($acts as $a) {
        if (strpos($s, "'" . $a . "'") === false) { $absent[] = $a; }
    }
    if ($absent !== []) { $adminsOk = false; $admDetail[] = $f . ': ' . implode(',', $absent); }
}
check('U14', 'অ্যাডমিন অ্যাকশনে অডিট-কল', $adminsOk,
    $adminsOk ? 'users / reset_requests / registrations' : implode(' · ', $admDetail));

// ---------------------------------------------------------------------------
// U15 — আর্কাইভড ইউজার সার্ভার-সারফেসে লুকায়
// ---------------------------------------------------------------------------
$cfg = src($root . '/server/api/config.php');
$chatUsers = src($root . '/server/api/chat_users.php');
$chatOk = strpos($cfg, 'ACCOUNT_ARCHIVED') !== false
          && strpos($chatUsers, 'archived_at') !== false
          && strpos($guard, 'archived_at') !== false;
check('U15', 'require_user / chat_users / admin_user — archived ব্লক', $chatOk,
    'ACCOUNT_ARCHIVED 403; চ্যাট-তালিকা ও প্যানেল সেশন বাদ');

// ---------------------------------------------------------------------------
// U16 — অ্যাপ-ওয়্যারিং (ফ্লাটার)
// ---------------------------------------------------------------------------
$appOk = true;
$appDetail = [];
$pairs = [
    ['lib/services/sync_api.dart', ['Future<AccountProfile> me', 'accountSessions', 'changePassword', 'requestPasswordReset']],
    ['lib/services/sync_service.dart', ['loadAccount()', 'revokeAccountSession', 'logoutRemote']],
    ['lib/models/sync_models.dart', ['mustChangePassword', 'class AccountProfile', 'class AccountSession']],
    ['lib/screens/sync_screen.dart', ['_promptChangePassword']],
];
foreach ($pairs as [$f, $needles]) {
    $s = src($root . '/' . $f);
    $absent = [];
    foreach ($needles as $n) {
        if (strpos($s, $n) === false) { $absent[] = $n; }
    }
    if ($absent !== []) { $appOk = false; $appDetail[] = $f . ': ' . implode(', ', $absent); }
}
$hasAccountScreen = is_file($root . '/lib/screens/account_screen.dart');
$hasModelTest = is_file($root . '/test/account_model_test.dart');
check('U16', 'অ্যাপ: স্ক্রিন, API, মডেল, টেস্ট',
    $appOk && $hasAccountScreen && $hasModelTest,
    ($appOk && $hasAccountScreen && $hasModelTest)
        ? 'account_screen.dart + account_model_test.dart'
        : trim(implode(' · ', $appDetail) . ($hasAccountScreen ? '' : ' account_screen.dart')));

// ---------------------------------------------------------------------------
// U17 — রিসেট-আবেদন: প্রশ্ন করা হয় না, থ্রোটল আছে
// ---------------------------------------------------------------------------
$rs = src($root . '/server/api/password_reset_request.php');
$rsOk = strpos($rs, 'sameMsg') !== false
        && strpos($rs, 'password_reset_attempts') !== false
        && strpos($rs, '$n >= 5') !== false
        && strpos($rs, 'password_hash') === false;
check('U17', 'রিসেট-আবেদন: অভিন্ন উত্তর + IP-থ্রোটল', $rsOk,
    'user enumeration বন্ধ; ৫/ঘণ্টা; হ্যাশ কখনো নয়');

// ---------------------------------------------------------------------------
// U18 — লাইভ মাইগ্রেশন ফাইল
// ---------------------------------------------------------------------------
$mig = src($root . '/tool/deploy/migration-user-profile-20261118.sql');
$migMissing = [];
foreach (array_diff($cols, ['username']) as $c) {
    if (strpos($mig, $c) === false) { $migMissing[] = $c; }
}
check('U18', 'লাইভ-মাইগ্রেশন ফাইলে নতুন কলামগুলো', $mig !== '' && $migMissing === [],
    $mig === '' ? 'ফাইল নেই' : ($migMissing === []
        ? 'migration-user-profile-20261118.sql (username fix-schema.php-তে)'
        : 'নেই: ' . implode(', ', $migMissing)));

// ---------------------------------------------------------------------------
// তথ্য (FAIL নয়)
// ---------------------------------------------------------------------------
if (columnExists($db, 'users', 'archived_at')) {
    $arch = (int)(one($db, 'SELECT COUNT(*) FROM users WHERE archived_at IS NOT NULL') ?? 0);
    $susp = (int)(one($db, 'SELECT COUNT(*) FROM users WHERE is_suspended = 1') ?? 0);
    info('I1', 'বর্তমান অবস্থা', "ইউজার {$total}; আর্কাইভড {$arch}; স্থগিত {$susp}");
}
if (tableExists($db, 'password_reset_requests')) {
    $pend = (int)(one($db, "SELECT COUNT(*) FROM password_reset_requests WHERE status = 'pending'") ?? 0);
    info('I2', 'অমীমাংসিত রিসেট-আবেদন', (string)$pend);
}
if ($hasPlainCol) {
    warn('I3', 'DB-তে legacy password_plain কলাম এখনো আছে',
        'নতুন স্কিমায় নেই; লাইভে ফাঁকা হলে আলাদা সিদ্ধান্তে DROP করবেন');
}

// ---------------------------------------------------------------------------
// সারসংক্ষেপ
// ---------------------------------------------------------------------------
echo "\n" . str_repeat('-', 56) . "\n";
echo "PASS {$passCount}  FAIL {$failCount}  WARN {$warnCount}  SKIP {$skipCount}\n";
echo "কোনো ডেটা লেখা হয়নি (read-only)।\n";

$db->close();
exit($failCount > 0 ? 1 : 0);
