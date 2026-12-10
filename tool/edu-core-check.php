<?php
/**
 * tool/edu-core-check.php — একাডেমিক কোর মাইগ্রেশনের read-only PASS/FAIL গেট
 *
 * ব্যবহার (লোকাল — api/config.php-এর DB_* ব্যবহার করে):
 *   php tool/edu-core-check.php
 *
 * ব্যবহার (লাইভ — শুধু env, কখনো স্ক্রিপ্টে পাসওয়ার্ড নয়):
 *   EDU_DB_HOST=... EDU_DB_NAME=... EDU_DB_USER=... EDU_DB_PASS=... \
 *   php tool/edu-core-check.php --live
 *
 * নীতি:
 *   * এই স্ক্রিপ্ট **কোনো ডেটা লেখে না** — কেবল SELECT।
 *   * টেবিল/কলাম না থাকলে ক্র্যাশ না করে FAIL দেখায়।
 *   * পরিচিত ব্যতিক্রম (ফাঁকা ক্লাস, স্টাফ-বিভাগ, লিগ্যাসি রুম) WARN — FAIL নয়।
 *   * exit code: 0 = সব PASS, 1 = কোনো FAIL, 2 = সংযোগ/আর্গুমেন্ট সমস্যা।
 */

declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    http_response_code(403);
    echo "CLI থেকে চালান: php tool/edu-core-check.php\n";
    exit(2);
}

$live = in_array('--live', $argv ?? [], true);

if ($live) {
    $host = (string)getenv('EDU_DB_HOST');
    $name = (string)getenv('EDU_DB_NAME');
    $user = (string)getenv('EDU_DB_USER');
    $pass = (string)getenv('EDU_DB_PASS');
    if ($host === '' || $name === '' || $user === '') {
        fwrite(STDERR, "লাইভ মোডে EDU_DB_HOST, EDU_DB_NAME, EDU_DB_USER অবশ্যই দিন।\n");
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
    $r = $db->query("SELECT COUNT(*) AS n FROM information_schema.COLUMNS
                     WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = '$t' AND COLUMN_NAME = '$c'");
    if (!$r) { return false; }
    $row = $r->fetch_assoc();
    $r->free();
    return ((int)($row['n'] ?? 0)) > 0;
}

function one(mysqli $db, string $sql): ?string
{
    $r = $db->query($sql);
    if (!$r) { return null; }
    $row = $r->fetch_row();
    $r->free();
    return $row === null ? null : (string)$row[0];
}

function rows(mysqli $db, string $sql): array
{
    $r = $db->query($sql);
    if (!$r) { return []; }
    $out = [];
    while ($x = $r->fetch_assoc()) { $out[] = $x; }
    $r->free();
    return $out;
}

echo "=== একাডেমিক কোর গেট ({$modeLabel}) ===\n";
echo "DB: {$name} @ {$host}\n\n";

// ---------------------------------------------------------------------------
// G0 — লাইভে বেসলাইন ১০টি টেবিল + ক্যানোনিক্যাল schema.sql-এর ড্রিফট
// ---------------------------------------------------------------------------
$baseline = [
    'announcements', 'feedbacks', 'class_routines', 'class_routine_time',
    'routine_periods', 'student_audit', 'app_settings', 'admin_saved_views',
    'daily_stats', 'call_hides',
];
$missingLive = [];
foreach ($baseline as $t) {
    if (!tableExists($db, $t)) { $missingLive[] = $t; }
}
check('G0', 'লাইভে বেসলাইন ১০টি টেবিল', $missingLive === [],
    $missingLive === [] ? 'সব আছে' : 'নেই: ' . implode(', ', $missingLive));

$schemaFile = dirname(__DIR__) . '/server/schema.sql';
if (is_file($schemaFile)) {
    $schemaSql = (string)file_get_contents($schemaFile);
    $missingSchema = [];
    foreach (array_merge($baseline, [
        'academic_sessions', 'divisions', 'classes', 'sections', 'subjects',
        'class_subjects', 'exams', 'exam_subjects', 'student_enrollments',
    ]) as $t) {
        $pat = '/CREATE TABLE IF NOT EXISTS\s+`?' . preg_quote($t, '/') . '`?\s*\(/';
        if (!preg_match($pat, $schemaSql)) { $missingSchema[] = $t; }
    }
    if ($missingSchema === []) {
        out('PASS', 'G0b', 'server/schema.sql ক্যানোনিক্যাল', 'সব টেবিল আছে');
        $passCount++;
    } else {
        warn('G0b', 'server/schema.sql-এ টেবিল নেই',
            count($missingSchema) . 'টি: ' . implode(', ', $missingSchema)
            . ' — ফেজ ০-এ যোগ করতে হবে (ফ্রেশ ইনস্টলের জন্য)');
    }

    // G0c — লাইভ DB-র প্রতিটি টেবিল schema.sql-এ আছে কি না (উল্টো দিক)
    $dbTables = [];
    foreach (rows($db, "SELECT TABLE_NAME AS t FROM information_schema.TABLES
                         WHERE TABLE_SCHEMA = DATABASE() AND TABLE_TYPE = 'BASE TABLE'") as $r) {
        $dbTables[] = (string)$r['t'];
    }
    $missingInSchema = [];
    foreach ($dbTables as $t) {
        if (!preg_match('/CREATE TABLE IF NOT EXISTS\s+`?' . preg_quote($t, '/') . '`?\s*\(/', $schemaSql)) {
            $missingInSchema[] = $t;
        }
    }
    check('G0c', 'লাইভ DB-র সব টেবিল schema.sql-এ আছে', $missingInSchema === [],
        $missingInSchema === [] ? count($dbTables) . 'টি টেবিলই আছে'
            : 'নেই: ' . implode(', ', $missingInSchema));

    // G0d — students-এর নতুন কলাম + idx_dash_* ইনডেক্স schema.sql-এ
    $stuBlock = null;
    if (preg_match('/CREATE TABLE IF NOT EXISTS\s+`?students`?\s*\((.*?)\)\s*ENGINE=/s',
            $schemaSql, $m)) {
        $stuBlock = $m[1];
    }
    if ($stuBlock === null) {
        skip('G0d', 'students কলাম/ইনডেক্স প্যারিটি', 'students ব্লক পাওয়া যায়নি');
    } else {
        $needCols = ['status', 'status_date', 'status_note',
                     'division_id', 'class_id', 'section_id'];
        $needIdx  = ['idx_dash_class', 'idx_dash_captured', 'idx_dash_level',
                     'idx_students_status', 'idx_students_class_id'];
        $missC = [];
        foreach ($needCols as $c) {
            if (!preg_match('/^\s*`?' . preg_quote($c, '/') . '`?\s+\S/m', $stuBlock)) {
                $missC[] = $c;
            }
        }
        $missI = [];
        foreach ($needIdx as $i) {
            if (strpos($stuBlock, $i) === false) { $missI[] = $i; }
        }
        check('G0d', 'schema.sql-এ students-এর নতুন কলাম ও ইনডেক্স',
            $missC === [] && $missI === [],
            'কলাম-নেই: ' . ($missC === [] ? '0' : implode(',', $missC))
            . ' · ইনডেক্স-নেই: ' . ($missI === [] ? '0' : implode(',', $missI)));
    }

    // G0e — ফেজ ০/১-এ যোগ করা ১৯ টেবিলের কলাম-তালিকা লাইভ DB-র সঙ্গে মিল
    $parity = array_merge($baseline, [
        'academic_sessions', 'divisions', 'classes', 'sections', 'subjects',
        'class_subjects', 'exams', 'exam_subjects', 'student_enrollments',
    ]);
    $colMismatch = [];
    foreach ($parity as $t) {
        if (preg_match('/CREATE TABLE IF NOT EXISTS\s+`?' . preg_quote($t, '/')
                . '`?\s*\((.*?)\)\s*ENGINE=/s', $schemaSql, $mm)) {
            $fileCols = [];
            foreach (explode("\n", $mm[1]) as $line) {
                $line = trim($line);
                if ($line === '' || strpos($line, '--') === 0) { continue; }
                if (preg_match('/^(PRIMARY|UNIQUE|KEY|INDEX|CONSTRAINT)\b/i', $line)) { continue; }
                if (preg_match('/^`?([A-Za-z0-9_]+)`?\s+/', $line, $cm)) {
                    $fileCols[] = $cm[1];
                }
            }
            $dbCols = [];
            foreach (rows($db, "SELECT COLUMN_NAME AS c FROM information_schema.COLUMNS
                                 WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = '"
                                 . $db->real_escape_string($t) . "'") as $r) {
                $dbCols[] = (string)$r['c'];
            }
            $diff = array_values(array_diff($dbCols, $fileCols));
            if ($diff !== []) { $colMismatch[] = $t . '(' . implode('/', $diff) . ')'; }
        }
    }
    check('G0e', 'ফেজ ০/১ টেবিলের কলাম লাইভ-প্যারিটি', $colMismatch === [],
        $colMismatch === [] ? count($parity) . 'টি টেবিল মিলেছে'
            : 'অমিল: ' . implode(', ', $colMismatch));
} else {
    warn('G0b', 'server/schema.sql পাওয়া যায়নি', 'ফাইল-পাথ যাচাই করুন');
}

// ---------------------------------------------------------------------------
// G1 — নতুন টেবিল/কলাম/সেশন
// ---------------------------------------------------------------------------
$newTables = [
    'academic_sessions', 'divisions', 'classes', 'sections', 'subjects',
    'class_subjects', 'exams', 'exam_subjects', 'student_enrollments',
];
$missingNew = [];
foreach ($newTables as $t) {
    if (!tableExists($db, $t)) { $missingNew[] = $t; }
}
check('G1', 'নতুন ৯টি টেবিল', $missingNew === [],
    $missingNew === [] ? 'সব আছে' : 'নেই: ' . implode(', ', $missingNew));
$coreReady = $missingNew === [];

$newCols = ['status', 'status_date', 'status_note', 'division_id', 'class_id', 'section_id'];
$missingCols = [];
foreach ($newCols as $c) {
    if (!columnExists($db, 'students', $c)) { $missingCols[] = $c; }
}
check('G1b', 'students-এ ৬টি নতুন কলাম', $missingCols === [],
    $missingCols === [] ? 'সব আছে' : 'নেই: ' . implode(', ', $missingCols));
$coreReady = $coreReady && $missingCols === [];

if ($coreReady) {
    $current = (int)(one($db, 'SELECT COUNT(*) FROM academic_sessions WHERE is_current = 1') ?? 0);
    check('G1c', 'ঠিক ১টি চলমান সেশন', $current === 1, "is_current=1: {$current}টি");

    $y2026 = (int)(one($db, 'SELECT COUNT(*) FROM academic_sessions WHERE academic_year = 2026') ?? 0);
    check('G1d', '২০২৬ শিক্ষাবর্ষ আছে', $y2026 >= 1, "২০২৬: {$y2026}টি");
} else {
    skip('G1c', 'চলমান সেশন', 'টেবিল/কলাম অনুপস্থিত');
    skip('G1d', '২০২৬ শিক্ষাবর্ষ', 'টেবিল/কলাম অনুপস্থিত');
}

// ---------------------------------------------------------------------------
// G2 — ক্লাস ম্যাপিং
// ---------------------------------------------------------------------------
$legacyClasses = (int)(one($db, "SELECT COUNT(DISTINCT class_name) FROM students
                                WHERE class_name IS NOT NULL AND class_name <> ''") ?? 0);
$masterClasses = $coreReady
    ? (int)(one($db, 'SELECT COUNT(*) FROM classes') ?? 0)
    : 0;

if ($coreReady) {
    $orphanClasses = (int)(one($db, "SELECT COUNT(*) FROM (
            SELECT DISTINCT class_name FROM students
             WHERE class_name IS NOT NULL AND class_name <> ''
        ) s LEFT JOIN classes c ON c.name = s.class_name
        WHERE c.id IS NULL") ?? 0);
    check('G2', 'লিগ্যাসি ক্লাস সবই classes-এ', $orphanClasses === 0,
        "লিগ্যাসি {$legacyClasses}টি, মাস্টার {$masterClasses}টি, মিসিং {$orphanClasses}টি");

    $nullClassId = (int)(one($db, "SELECT COUNT(*) FROM students
                                   WHERE class_name IS NOT NULL AND class_name <> ''
                                     AND class_id IS NULL") ?? 0);
    check('G2b', 'ক্লাস আছে কিন্তু class_id নেই', $nullClassId === 0, "NULL: {$nullClassId}টি");

    $divCount = (int)(one($db, 'SELECT COUNT(*) FROM divisions') ?? 0);
    $seeded = [];
    foreach ([
        'কিতাব বিভাগ', 'হিফজ বিভাগ', 'নাযেরা ও ক্বিরাআত বিভাগ',
        'বোর্ড বিভাগ', 'বিশেষ জামাত',
    ] as $d) {
        $dEsc = $db->real_escape_string($d);
        $n = (int)(one($db, "SELECT COUNT(*) FROM divisions WHERE name = '$dEsc'") ?? 0);
        if ($n === 0) { $seeded[] = $d; }
    }
    check('G2c', '৫টি অনুমোদিত বিভাগ', $seeded === [],
        "মোট {$divCount}টি" . ($seeded === [] ? '' : '; নেই: ' . implode(', ', $seeded)));
} else {
    skip('G2', 'ক্লাস ম্যাপিং', 'কোর টেবিল অনুপস্থিত');
    skip('G2b', 'class_id NULL', 'কোর টেবিল অনুপস্থিত');
    skip('G2c', 'ডিভিশন সিড', 'কোর টেবিল অনুপস্থিত');
}

// ---------------------------------------------------------------------------
// G3 — সেকশন ম্যাপিং
// ---------------------------------------------------------------------------
if ($coreReady) {
    $legacyPairs = (int)(one($db, "SELECT COUNT(*) FROM (
            SELECT DISTINCT class_name, forik_no FROM students
             WHERE class_name <> '' AND forik_no IS NOT NULL AND forik_no <> ''
        ) x") ?? 0);
    $masterSections = (int)(one($db, 'SELECT COUNT(*) FROM sections') ?? 0);

    $orphanPairs = (int)(one($db, "SELECT COUNT(*) FROM (
            SELECT DISTINCT class_name, forik_no FROM students
             WHERE class_name <> '' AND forik_no IS NOT NULL AND forik_no <> ''
        ) s
        JOIN classes c ON c.name = s.class_name
        LEFT JOIN sections sec ON sec.class_id = c.id AND sec.name = s.forik_no
        WHERE sec.id IS NULL") ?? 0);
    check('G3', 'লিগ্যাসি সেকশন সবই sections-এ', $orphanPairs === 0,
        "লিগ্যাসি {$legacyPairs}টি, মাস্টার {$masterSections}টি, মিসিং {$orphanPairs}টি");

    $mismatch = (int)(one($db, "SELECT COUNT(*) FROM students s
        JOIN sections sec ON sec.id = s.section_id
        WHERE s.class_id IS NULL OR s.class_id <> sec.class_id") ?? 0);
    check('G3b', 'section_id ও class_id অসঙ্গতি', $mismatch === 0, "অসঙ্গতি: {$mismatch}টি");
} else {
    skip('G3', 'সেকশন ম্যাপিং', 'কোর টেবিল অনুপস্থিত');
    skip('G3b', 'section_id/class_id', 'কোর টেবিল অনুপস্থিত');
}

// ---------------------------------------------------------------------------
// G4 — এনরোলমেন্ট (চলমান সেশন)
// ---------------------------------------------------------------------------
if ($coreReady) {
    $eligible = (int)(one($db, 'SELECT COUNT(*) FROM students
                                WHERE class_id IS NOT NULL AND deleted_at IS NULL') ?? 0);
    $enrolled = (int)(one($db, 'SELECT COUNT(*) FROM student_enrollments e
                                JOIN academic_sessions ses ON ses.id = e.session_id
                                WHERE ses.is_current = 1') ?? 0);
    check('G4', 'চলমান সেশনের এনরোলমেন্ট', $eligible === $enrolled,
        "যোগ্য {$eligible} জন, এনরোলমেন্ট {$enrolled}টি");

    $dup = (int)(one($db, 'SELECT COUNT(*) FROM (
            SELECT dakhila, session_id, COUNT(*) c FROM student_enrollments
             GROUP BY dakhila, session_id HAVING c > 1
        ) x') ?? 0);
    check('G4b', 'ডুপ্লিকেট এনরোলমেন্ট', $dup === 0, "ডুপ্লিকেট: {$dup}টি");
} else {
    skip('G4', 'এনরোলমেন্ট', 'কোর টেবিল অনুপস্থিত');
    skip('G4b', 'ডুপ্লিকেট এনরোলমেন্ট', 'কোর টেবিল অনুপস্থিত');
}

// ---------------------------------------------------------------------------
// G5 — স্টাটাস
// ---------------------------------------------------------------------------
if ($coreReady) {
    $nullStatus = (int)(one($db, 'SELECT COUNT(*) FROM students WHERE status IS NULL') ?? 0);
    check('G5', 'status NULL নয়', $nullStatus === 0, "NULL: {$nullStatus}টি");

    $dist = rows($db, 'SELECT status, COUNT(*) n FROM students GROUP BY status ORDER BY status');
    $parts = [];
    foreach ($dist as $r) { $parts[] = (string)$r['status'] . '=' . (int)$r['n']; }
    info('G5b', 'status বিতরণ', $parts === [] ? 'কোনো ছাত্র নেই' : implode(', ', $parts));
} else {    skip('G5', 'স্টাটাস', 'কলাম অনুপস্থিত');
}

// ---------------------------------------------------------------------------
// G6 — পরীক্ষা-মাস্টার
// ---------------------------------------------------------------------------
if ($coreReady) {
    $examCount = (int)(one($db, 'SELECT COUNT(*) FROM exams') ?? 0);
    $subjCount = (int)(one($db, 'SELECT COUNT(*) FROM subjects') ?? 0);
    $orphanEs = (int)(one($db, 'SELECT COUNT(*) FROM exam_subjects es
        LEFT JOIN exams e ON e.id = es.exam_id
        LEFT JOIN classes c ON c.id = es.class_id
        LEFT JOIN subjects s ON s.id = es.subject_id
        WHERE e.id IS NULL OR c.id IS NULL OR s.id IS NULL') ?? 0);
    check('G6', 'exam_subjects-এর FK সম্পর্ক', $orphanEs === 0,
        "পরীক্ষা {$examCount}টি, সাবজেক্ট {$subjCount}টি, অনাথ {$orphanEs}টি");
} else {
    skip('G6', 'পরীক্ষা-মাস্টার', 'কোর টেবিল অনুপস্থিত');
}

// ---------------------------------------------------------------------------
// G7 — পুরোনো ডেটা অটুট (ডেটা থাকলে)
// ---------------------------------------------------------------------------
$studentsTotal = (int)(one($db, 'SELECT COUNT(*) FROM students') ?? 0);
if ($studentsTotal > 0) {
    $att = (int)(one($db, 'SELECT COUNT(*) FROM attendance') ?? -1);
    $rt = (int)(one($db, 'SELECT COUNT(*) FROM class_routines') ?? -1);
    $ok = $att >= 0 && $rt >= 0;
    check('G7', 'পুরোনো মডিউলের ডেটা পঠনযোগ্য', $ok,
        "ছাত্র {$studentsTotal}, হাজিরা {$att}, রুটিন {$rt} (হিসাব এখন আলাদা acc_* টেবিলে)");
} else {
    skip('G7', 'পুরোনো ডেটা', 'ছাত্র নেই — ফ্রেশ/খালি DB');
}

// ---------------------------------------------------------------------------
// G8 — পরিচিত ব্যতিক্রম (FAIL নয়, শুধু নজরে)
// ---------------------------------------------------------------------------
if ($studentsTotal > 0) {
    $emptyClass = (int)(one($db, "SELECT COUNT(*) FROM students
                                  WHERE class_name IS NULL OR class_name = ''") ?? 0);
    warn('G8a', 'ফাঁকা ক্লাসের ছাত্র', "{$emptyClass}টি (প্রত্যাশিত ১)");

    $teacherOrphans = (int)(one($db, "SELECT COUNT(DISTINCT t.class_name) FROM teachers t
        WHERE NOT EXISTS (SELECT 1 FROM students s
                          WHERE s.class_name = t.class_name AND s.class_name <> '')") ?? 0);
    warn('G8b', 'শিক্ষকের বিভাগ/স্টাফ-কী (ক্লাস নয়)', "{$teacherOrphans}টি (প্রত্যাশিত ১২)");

    if ($coreReady) {
        $noSection = (int)(one($db, "SELECT COUNT(*) FROM (
                SELECT c.id FROM classes c
                 WHERE NOT EXISTS (SELECT 1 FROM sections sec WHERE sec.class_id = c.id)
            ) x") ?? 0);
        warn('G8d', 'সেকশনহীন ক্লাস', "{$noSection}টি (প্রত্যাশিত ৮)");
    }
} else {
    skip('G8', 'পরিচিত ব্যতিক্রম', 'ছাত্র নেই');
}

// ---------------------------------------------------------------------------
// G9 — ইডেম্পোটেন্সি (read-only স্ক্রিপ্টে মাপা যায় না)
// ---------------------------------------------------------------------------
skip('G9', 'মাইগ্রেশন দুইবার চালানোর পরও একই ফল',
    'মাইগ্রেশন ২য়বার চালিয়ে এই গেট আবার চালান; G1–G8 অপরিবর্তিত থাকতে হবে');

// ---------------------------------------------------------------------------
// সারসংক্ষেপ
// ---------------------------------------------------------------------------
echo "\n" . str_repeat('-', 56) . "\n";
echo "PASS {$passCount}  FAIL {$failCount}  WARN {$warnCount}  SKIP {$skipCount}\n";
echo "কোনো ডেটা লেখা হয়নি (read-only)।\n";

$db->close();
exit($failCount > 0 ? 1 : 0);
