<?php
/**
 * tool/status-sync-check.php — ফেজ ১ (ছাত্র অন/অফ স্ট্যাটাস + অ্যাপ-সিঙ্ক)
 * এর read-only PASS/FAIL গেট।
 *
 * ব্যবহার (লোকাল — api/config.php-এর DB_* ব্যবহার করে):
 *   php tool/status-sync-check.php
 *
 * ব্যবহার (লাইভ — শুধু env, কখনো স্ক্রিপ্টে পাসওয়ার্ড নয়):
 *   STA_DB_HOST=... STA_DB_NAME=... STA_DB_USER=... STA_DB_PASS=... \
 *   php tool/status-sync-check.php --live
 *
 * নীতি:
 *   * **কোনো ডেটা লেখে না** — কেবল SELECT + সোর্স-ফাইল পড়া (static check)।
 *   * স্বাভাবিক ব্যতিক্রম WARN — FAIL নয় (যেমন অডিট-টেবিল তখনো তৈরি হয়নি)।
 *   * exit code: 0 = কোনো FAIL নেই, 1 = FAIL আছে, 2 = সংযোগ/আর্গুমেন্ট সমস্যা।
 */

declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    http_response_code(403);
    echo "CLI থেকে চালান: php tool/status-sync-check.php\n";
    exit(2);
}

$live = in_array('--live', $argv ?? [], true);

if ($live) {
    $host = (string)getenv('STA_DB_HOST');
    $name = (string)getenv('STA_DB_NAME');
    $user = (string)getenv('STA_DB_USER');
    $pass = (string)getenv('STA_DB_PASS');
    if ($host === '' || $name === '' || $user === '') {
        fwrite(STDERR, "লাইভ মোডে STA_DB_HOST, STA_DB_NAME, STA_DB_USER অবশ্যই দিন।\n");
        exit(2);
    }
    $modeLabel = 'লাইভ (read-only)';
} else {
    $cfg = __DIR__ . '/../api/config.php';
    if (!is_file($cfg)) {
        fwrite(STDERR, "api/config.php পাওয়া যায়নি — লোকাল মোডের জন্য দরকার।\n");
        exit(2);
    }
    require_once $cfg;
    $host = defined('DB_HOST') ? DB_HOST : '127.0.0.1';
    $name = defined('DB_NAME') ? DB_NAME : '';
    $user = defined('DB_USER') ? DB_USER : '';
    $pass = defined('DB_PASS') ? DB_PASS : '';
    $modeLabel = 'লোকাল';
}

echo "=== ফেজ ১ স্ট্যাটাস-সিঙ্ক গেট ($modeLabel) ===\n";
echo "DB: $name @ $host\n\n";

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

const STU_STATUSES = ['active', 'inactive', 'left', 'graduated',
                      'transferred', 'suspended'];

function out(string $tag, string $id, string $label, string $detail = ''): void
{
    $line = '[' . $tag . '] ' . str_pad($id, 3) . ' ' . $label;
    if ($detail !== '') { $line .= ' — ' . $detail; }
    echo $line . "\n";
}
function check(string $id, string $label, bool $ok, string $detail = ''): void
{
    global $passCount, $failCount;
    if ($ok) { $passCount++; out('PASS', $id, $label, $detail); }
    else     { $failCount++; out('FAIL', $id, $label, $detail); }
}
function warn(string $id, string $label, string $detail = ''): void
{
    global $warnCount; $warnCount++; out('WARN', $id, $label, $detail);
}
function info(string $id, string $label, string $detail = ''): void
{
    out('INFO', $id, $label, $detail);
}
function skip(string $id, string $label, string $detail = ''): void
{
    global $skipCount; $skipCount++; out('SKIP', $id, $label, $detail);
}
function columnExists(mysqli $db, string $t, string $c): bool
{
    $t = $db->real_escape_string($t);
    $c = $db->real_escape_string($c);
    $r = $db->query("SELECT COUNT(*) AS n FROM information_schema.COLUMNS
                     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = '$t'
                       AND COLUMN_NAME = '$c'");
    if (!$r) { return false; }
    $row = $r->fetch_assoc();
    $r->free();
    return ((int)($row['n'] ?? 0)) > 0;
}
function one(mysqli $db, string $sql)
{
    $r = $db->query($sql);
    if (!$r) { return null; }
    $row = $r->fetch_assoc();
    $r->free();
    return $row;
}
/** @return string|null ফাইলের বিষয়বস্তু; না থাকলে null */
function srcFile(string $rel): ?string
{
    $f = __DIR__ . '/../' . $rel;
    return is_file($f) ? (string)file_get_contents($f) : null;
}

/* ---------------------------------------------------------------- DB ---- */
$hasStatus = columnExists($db, 'students', 'status');
check('P1', 'students.status কলাম', $hasStatus,
    $hasStatus ? 'আছে' : 'নেই — migration-academic-core-20261118.sql চালান');
check('P1b', 'status_date · status_note কলাম',
    columnExists($db, 'students', 'status_date')
    && columnExists($db, 'students', 'status_note'));

if ($hasStatus) {
    $nulls = one($db, 'SELECT COUNT(*) AS n FROM students WHERE status IS NULL');
    check('P2', 'status NULL নয়', ((int)($nulls['n'] ?? -1)) === 0,
        'NULL: ' . (int)($nulls['n'] ?? -1));

    $inList = "'" . implode("','", STU_STATUSES) . "'";
    $bad = one($db, "SELECT COUNT(*) AS n FROM students
                      WHERE status NOT IN ($inList)");
    check('P3', 'status মান অনুমোদিত তালিকায়', ((int)($bad['n'] ?? -1)) === 0,
        'অননুমোদিত: ' . (int)($bad['n'] ?? -1));

    $dist = [];
    $r = $db->query('SELECT status, COUNT(*) AS n FROM students
                      WHERE deleted_at IS NULL GROUP BY status ORDER BY status');
    while ($r && ($row = $r->fetch_assoc())) {
        $dist[] = $row['status'] . '=' . $row['n'];
    }
    info('P4', 'status বিতরণ (live)', implode(', ', $dist));

    // admin অন/অফ করলে updated_at বদলায় — pull-delta এটাই ধরে
    $u = one($db, "SHOW COLUMNS FROM students LIKE 'updated_at'");
    check('P5', 'updated_at delta-সিঙ্কে আছে',
        $u !== null && stripos((string)($u['Extra'] ?? ''), 'on update') !== false,
        'ON UPDATE CURRENT_TIMESTAMP');

    $auditExists = (int)(one($db,
        "SELECT COUNT(*) AS n FROM information_schema.TABLES
          WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'student_audit'")['n'] ?? 0) > 0;
    if ($auditExists) {
        $au = one($db, "SELECT COUNT(*) AS n FROM student_audit WHERE action = 'status'");
        info('P6', 'অডিট-লগ (status)', 'সারি: ' . (int)($au['n'] ?? 0));
    } else {
        warn('P6', 'student_audit টেবিল এখনো নেই',
            'প্রথম admin অন/অফ করলেই স্বয়ংক্রিয় তৈরি হবে');
    }
} else {
    skip('P2', 'status NULL/মান/বিতরণ', 'কলাম অনুপস্থিত');
    skip('P3', 'status মান যাচাই', 'কলাম অনুপস্থিত');
    skip('P4', 'status বিতরণ', 'কলাম অনুপস্থিত');
    skip('P5', 'updated_at delta', 'কলাম অনুপস্থিত');
    skip('P6', 'অডিট-লগ', 'কলাম অনুপস্থিত');
}

/* ------------------------------------------------------- static checks --- */
$admin = srcFile('admin/students.php');
if ($admin === null) {
    skip('S1', 'admin স্ট্যাটাস UI', 'admin/students.php পাওয়া যায়নি');
} else {
    $okAct = strpos($admin, "act === 'status_set'") !== false;
    $okWhitelist = strpos($admin, "'inactive'") !== false
        && strpos($admin, 'audit_add(') !== false;
    check('S1', 'admin প্যানেলে status_set অ্যাকশন + অডিট', $okAct && $okWhitelist,
        $okAct ? ($okWhitelist ? 'ok' : 'অডিট কল নেই') : 'status_set নেই');
}

$push = srcFile('api/push_students.php');
if ($push === null) {
    skip('S2', 'push স্ট্যাটাস লেখে না', 'api/push_students.php পাওয়া যায়নি');
} else {
    // STUDENT_COLUMNS ব্লকের ভেতরে 'status' নেই — অ্যাপ-আপলোড admin-এর অন/অফ
    // চাপা দিতে পারবে না
    $m = [];
    preg_match('/const STUDENT_COLUMNS = \[(.*?)\];/s', $push, $m);
    $colsBlock = $m[1] ?? '';
    check('S2', 'push-আপলোড status লেখে না', $colsBlock !== ''
        && strpos($colsBlock, "'status'") === false,
        $colsBlock === '' ? 'কলাম-ব্লক পাওয়া যায়নি' : 'STUDENT_COLUMNS-এ status নেই');
}

$pull = srcFile('api/pull.php');
if ($pull === null) {
    skip('S3', 'pull-এ status আসে', 'api/pull.php পাওয়া যায়নি');
} else {
    check('S3', 'pull পুরো students-রো পাঠায় (status সহ)',
        (bool)preg_match('/SELECT \* FROM students/', $pull));
}

$app = srcFile('lib/db/database_helper.dart');
if ($app === null) {
    skip('S4', 'অ্যাপ স্কিমা/সিঙ্ক-ম্যাপিং', 'lib/db/database_helper.dart পাওয়া যায়নি');
} else {
    $verOk = (bool)preg_match('/schemaVersion\s*=\s*(\d+)/', $app, $vm)
        && (int)$vm[1] >= 30;
    preg_match('/_serverStudentCols\s*=\s*\[(.*?)\];/s', $app, $sm);
    preg_match('/_serverResultCols\s*=\s*\[(.*?)\];/s', $app, $rm);
    $hasCol = isset($sm[1]) && strpos($sm[1], "'status'") !== false;
    $hasAuth = isset($rm[1]) && strpos($rm[1], "'status'") !== false;
    check('S4', 'অ্যাপ DB v30+ ও status সিঙ্ক-কলাম', $verOk && $hasCol,
        'schemaVersion=' . ($vm[1] ?? '?') . ', cols=' . ($hasCol ? 'ok' : 'নেই'));
    check('S5', 'is_edited রেকর্ডেও status সার্ভার-কর্তৃত্ব', $hasAuth,
        $hasAuth ? '_serverResultCols-এ status আছে' : '_serverResultCols-এ status নেই');
}

/* ------------------------------------------- ফেজ ১ — রোস্টার/ফিল্টার ----- */
$att = srcFile('admin/_attendance_query.php');
if ($att === null) {
    skip('S6', 'অ্যাডমিন হাজিরা-রোস্টার active-only', 'admin/_attendance_query.php নেই');
} else {
    $roster = (bool)preg_match('/function attendance_roster.*?s\.status = \'active\'/s', $att);
    check('S6', 'অ্যাডমিন হাজিরা-রোস্টারে inactive বাদ', $roster,
        $roster ? 'ok' : 'attendance_roster-এ status-ফিল্টার নেই');
}

// হিসাব মডিউল (ধাপ ১, ২০২৬-১১-১৯) পুনঃস্থাপিত — ক্যানোনিকাল ও মিরর দুই জায়গায়
// থাকা চাই (একই লজিক `_accounts_query.php` থেকে; পুরোনো `accounts.php` নেই)।
$accPresent = true;
foreach ([
    'server/admin/_accounts_query.php', 'admin/_accounts_query.php',
    'server/admin/account_entry.php', 'admin/account_entry.php',
    'server/admin/account_report.php', 'admin/account_report.php',
    'server/api/accounts_pull.php', 'api/accounts_pull.php',
    'server/api/account_entry_save.php', 'api/account_entry_save.php',
] as $af) {
    if (srcFile($af) === null) { $accPresent = false; break; }
}
$accOldGone = srcFile('server/admin/accounts.php') === null
    && srcFile('admin/accounts.php') === null
    && srcFile('server/admin/account_entry-2.php') === null
    && srcFile('admin/account_entry-2.php') === null;
check('S7', 'হিসাব মডিউল উপস্থিত (ক্যানোনিকাল + মিরর); পুরোনো accounts.php নেই',
    $accPresent && $accOldGone,
    ($accPresent ? '' : 'হিসাব-ফাইল অনুপস্থিত ') . ($accOldGone ? '' : '+ পুরোনো accounts.php এখনো আছে'));

// ফিচার-গেট: পুরোনো «মডিউল-বাদ» গেটের স্থলে ফিচার-প্রমাণ গেট
check('S7b', 'ফিচার-গেট tool/accounts-feature-check.php আছে',
    srcFile('tool/accounts-feature-check.php') !== null
        && srcFile('tool/accounts-app-check.php') === null,
    'accounts-feature-check.php=' . (srcFile('tool/accounts-feature-check.php') !== null ? 'আছে' : 'নেই')
        . ', accounts-app-check.php=' . (srcFile('tool/accounts-app-check.php') !== null ? 'এখনো আছে' : 'সরানো'));

$appAtt = srcFile('lib/screens/attendance_screen.dart');
if ($appAtt === null) {
    skip('S8', 'অ্যাপ হাজিরা-রোস্টার active-only', 'attendance_screen.dart নেই');
} else {
    check('S8', 'অ্যাপ হাজিরা-রোস্টারে isActive ফিল্টার',
        strpos($appAtt, 's.isActive') !== false);
}

$appList = srcFile('lib/providers/student_provider.dart');
$appUi = srcFile('lib/screens/list_screen.dart');
if ($appList === null || $appUi === null) {
    skip('S9', 'অ্যাপ স্ট্যাটাস-ফিল্টার UI', 'প্রোভাইডার/লিস্ট-স্ক্রিন নেই');
} else {
    $provOk = strpos($appList, 'selectedStatus') !== false
        && strpos($appList, 's.isActive') !== false;
    $uiOk = strpos($appUi, "'inactive'") !== false
        && strpos($appUi, 'setStatus(') !== false;
    check('S9', 'অ্যাপে «সব/সক্রিয়/নিষ্ক্রিয়» ফিল্টার', $provOk && $uiOk,
        'provider=' . ($provOk ? 'ok' : 'নেই') . ', UI=' . ($uiOk ? 'ok' : 'নেই'));
}

// অ্যাপে হিসাব এখনো যোগ হয়নি (ধাপ ১ = কেবল প্যানেল; ধাপ ২-এ ফোন-ফাইল আসবে)।
// ধাপ ২ সম্পন্ন হলে এই নিরীক্ষাটি «উপস্থিতি»-তে উল্টাবে।
$appAccGone = srcFile('lib/screens/accounts_screen.dart') === null
    && srcFile('lib/providers/accounts_provider.dart') === null
    && srcFile('lib/services/accounts_service.dart') === null
    && srcFile('lib/db/accounts_dao.dart') === null
    && srcFile('lib/models/account_models.dart') === null;
check('S10', 'অ্যাপে হিসাব-ফাইল এখনো নেই (ধাপ ২-এ আসবে)', $appAccGone,
    $appAccGone ? 'ok (ধাপ ১ = প্যানেল)' : 'কোনো accounts ফাইল আগেভাগেই আছে');

/* -------------------------------------------------------------- summary -- */
echo "\n--------------------------------------------------------\n";
echo "PASS $passCount  FAIL $failCount  WARN $warnCount  SKIP $skipCount\n";
echo "কোনো ডেটা লেখা হয়নি (read-only)।\n";

exit($failCount > 0 ? 1 : 0);
