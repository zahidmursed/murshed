<?php
/**
 * admin/index.php — ড্যাশবোর্ড: মোট/তোলা/বাকি, ডক-স্লট হিসাব, ক্লাসভিত্তিক
 * অগ্রগতি, সাম্প্রতিক আপলোড ও শেষ সিঙ্ক-সেশন।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/_settings_lib.php';
require_once __DIR__ . '/_accounts_query.php';
require_once __DIR__ . '/../api/_pusher_lib.php';
$user = require_admin_panel();
date_default_timezone_set('Asia/Dhaka');

// হিসাব: এই মাসের জমা/খরচ/ব্যালেন্স (টেবিল না থাকলে null — কার্ড দেখাই না)
$accKpi = null;
try {
    $accKpi = accounts_month_kpis();
} catch (Throwable $e) {
    error_log('admin/index accKpi: ' . $e->getMessage());
    $accKpi = null;
}

$tot = ['total' => 0, 'captured' => 0, 'complete' => 0, 'docs' => 0, 'edited' => 0];
try {
    $rTot = db()->query(
        "SELECT COUNT(*) AS total,
                COALESCE(SUM(is_captured = 1), 0) AS captured,
                COALESCE(SUM(total_docs >= 3), 0) AS complete,
                COALESCE(SUM(total_docs), 0) AS docs,
                COALESCE(SUM(is_edited = 1), 0) AS edited
           FROM students WHERE deleted_at IS NULL")->fetch_assoc();
    if ($rTot) {
        $tot = $rTot;
    }
} catch (Throwable $e) {
    error_log('admin/index tot: ' . $e->getMessage());
}

$deleted = 0;
try {
    $deleted = (int)(db()->query(
        "SELECT COUNT(*) AS c FROM students WHERE deleted_at IS NOT NULL")
        ->fetch_assoc()['c'] ?? 0);
} catch (Throwable $e) {
    error_log('admin/index deleted: ' . $e->getMessage());
}

$docByType = ['PHOTO' => null, 'BIRTH' => null, 'FORM' => null];
try {
    $rs = db()->query(
        "SELECT doc_type, COUNT(*) AS c, COALESCE(SUM(is_verified = 1), 0) AS v,
                COALESCE(SUM(file_size), 0) AS bytes
           FROM documents WHERE deleted_at IS NULL GROUP BY doc_type");
    if ($rs) {
        while ($r = $rs->fetch_assoc()) {
            $docByType[(string)$r['doc_type']] = $r;
        }
    }
} catch (Throwable $e) {
    error_log('admin/index docByType: ' . $e->getMessage());
}
$docsTotal = 0;
$docsBytes = 0;
$docsUnverified = 0;
foreach ($docByType as $r) {
    if ($r === null) {
        continue;
    }
    $docsTotal += (int)$r['c'];
    $docsBytes += (int)$r['bytes'];
    $docsUnverified += (int)$r['c'] - (int)$r['v'];
}
$uploaders = 0;
try {
    $uploaders = (int)(db()->query(
        "SELECT COUNT(DISTINCT captured_by) AS c FROM documents
          WHERE deleted_at IS NULL AND captured_by IS NOT NULL")->fetch_assoc()['c'] ?? 0);
} catch (Throwable $e) {
    error_log('admin/index uploaders: ' . $e->getMessage());
}

$lastSync = null;
try {
    $lastSync = db()->query(
        "SELECT l.*, u.full_name FROM sync_log l
           LEFT JOIN users u ON u.id = l.user_id
          ORDER BY l.synced_at DESC LIMIT 1")->fetch_assoc();
} catch (Throwable $e) {
    error_log('admin/index lastSync: ' . $e->getMessage());
}

$byClass = [];
try {
    $byClass = db()->query(
        "SELECT class_name, COUNT(*) AS total,
                COALESCE(SUM(is_captured = 1), 0) AS captured,
                COALESCE(SUM(total_docs), 0) AS docs,
                COALESCE(SUM(total_docs >= 3), 0) AS complete
           FROM students WHERE deleted_at IS NULL GROUP BY class_name
          ORDER BY MIN(CAST(NULLIF(class_level, '') AS UNSIGNED)) IS NULL,
                   MIN(CAST(NULLIF(class_level, '') AS UNSIGNED)), class_name")->fetch_all(MYSQLI_ASSOC);
} catch (Throwable $e) {
    error_log('admin/index byClass: ' . $e->getMessage());
    try {
        $byClass = db()->query(
            "SELECT class_name, COUNT(*) AS total,
                    COALESCE(SUM(is_captured = 1), 0) AS captured,
                    COALESCE(SUM(total_docs), 0) AS docs,
                    COALESCE(SUM(total_docs >= 3), 0) AS complete
               FROM students WHERE deleted_at IS NULL GROUP BY class_name
              ORDER BY " . sql_class_order('class_name'))->fetch_all(MYSQLI_ASSOC);
    } catch (Throwable $e2) {
        $byClass = [];
    }
}

$recent = [];
try {
    $recent = db()->query(
        "SELECT d.dakhila, d.doc_type, d.captured_at, d.is_verified,
                s.stu_name, s.class_name, u.full_name AS by_name
           FROM documents d
           LEFT JOIN students s ON s.dakhila = d.dakhila
           LEFT JOIN users u ON u.id = d.captured_by
          WHERE d.deleted_at IS NULL AND d.captured_at IS NOT NULL
          ORDER BY d.captured_at DESC LIMIT 12")->fetch_all(MYSQLI_ASSOC);
} catch (Throwable $e) {
    error_log('admin/index recent: ' . $e->getMessage());
}
// চার্টের জন্য সর্বোচ্চ কলাম — বারের আকার মাপার ভিত্তি
$classMax = 0;
foreach ($byClass as $c) {
    $classMax = max($classMax, (int)$c['total']);
}

// --- আপলোডের গতি (ধারাবাহিক সর্বশেষ ১৪ দিন) ---
$trend = [];
try {
    $trend = db()->query(
        "SELECT DATE(captured_at) AS d, COUNT(*) AS c
           FROM documents
          WHERE deleted_at IS NULL AND captured_at IS NOT NULL
          GROUP BY DATE(captured_at) ORDER BY d DESC LIMIT 14")->fetch_all(MYSQLI_ASSOC);
} catch (Throwable $e) {
    error_log('admin/index trend: ' . $e->getMessage());
}
$trend = array_reverse($trend);
$trendMax = 0;
foreach ($trend as $t) {
    $trendMax = max($trendMax, (int)$t['c']);
}

// সবচেয়ে কম অগ্রগতির ক্লাসগুলো আগে — এখানেই অ্যাকশন দরকার
$needWork = $byClass;
usort($needWork, static function ($a, $b) {
    $pa = (int)$a['total'] > 0 ? (int)$a['captured'] / (int)$a['total'] : 1.0;
    $pb = (int)$b['total'] > 0 ? (int)$b['captured'] / (int)$b['total'] : 1.0;
    return $pa <=> $pb;
});

// --- ডেটা-স্বাস্থ্য: কোন ক্ষেত্রে তথ্য নেই ---
$healthRows = [];
try {
    $healthRows = db()->query(
        "SELECT
            COALESCE(SUM(class_name = '' OR class_name IS NULL), 0)           AS c_class,
            COALESCE(SUM(father_name = '' OR father_name IS NULL), 0)         AS c_father,
            COALESCE(SUM(mother_name = '' OR mother_name IS NULL), 0)         AS c_mother,
            COALESCE(SUM(guardian_mobile = '' OR guardian_mobile IS NULL), 0) AS c_mobile,
            COALESCE(SUM(birth_date = '' OR birth_date IS NULL), 0)           AS c_birth,
            COALESCE(SUM(address_vill = '' OR address_vill IS NULL), 0)       AS c_addr,
            COALESCE(SUM(stu_name_en = '' OR stu_name_en IS NULL), 0)         AS c_en,
            COALESCE(SUM(stu_name_ar = '' OR stu_name_ar IS NULL), 0)         AS c_ar,
            COALESCE(SUM(avg_num_final = '' OR avg_num_final IS NULL), 0)     AS c_result
           FROM students WHERE deleted_at IS NULL")->fetch_assoc() ?: [];
} catch (Throwable $e) {
    error_log('admin/index healthRows: ' . $e->getMessage());
}

$totalStudents = (int)($tot['total'] ?? 0);
$health = [
    ['ক্লাস',          'class_name',      (int)($healthRows['c_class']  ?? 0), 'students.php?missing=class'],
    ['পিতার নাম',     'father_name',     (int)($healthRows['c_father'] ?? 0), 'students.php?missing=father'],
    ['মাতার নাম',     'mother_name',     (int)($healthRows['c_mother'] ?? 0), 'students.php?missing=mother'],
    ['মোবাইল',        'guardian_mobile', (int)($healthRows['c_mobile'] ?? 0), 'students.php?missing=mobile'],
    ['জন্ম তারিখ',     'birth_date',      (int)($healthRows['c_birth']  ?? 0), 'students.php?missing=birth'],
    ['ঠিকানা',         'address_vill',    (int)($healthRows['c_addr']   ?? 0), 'students.php?missing=addr'],
    ['ইংরেজি নাম',    'stu_name_en',     (int)($healthRows['c_en']     ?? 0), 'students.php?missing=en'],
    ['আরবি নাম',      'stu_name_ar',     (int)($healthRows['c_ar']     ?? 0), 'students.php?missing=ar'],
    ['ফলাফল',         'avg_num_final',   (int)($healthRows['c_result'] ?? 0), 'students.php?missing=result'],
];
$healthBad = 0;
foreach ($health as $hh) {
    $healthBad += $hh[2];
}



// --- আজকের হাজিরা (PLAN-ATTENDANCE.md পর্যায় ৪) ---
$attRows = [];
try {
    $attRows = db()->query(
        "SELECT COUNT(*) AS marked,
                COALESCE(SUM(status = 'P'), 0) AS present,
                COALESCE(SUM(status = 'A'), 0) AS absent,
                COUNT(DISTINCT class_name) AS classes
           FROM attendance
          WHERE att_date = CURDATE() AND period = ''")->fetch_assoc() ?: [];
} catch (Throwable $e) {
    error_log('admin/index attRows: ' . $e->getMessage());
}
$attMarked  = (int)($attRows['marked'] ?? 0);
$attPresent = (int)($attRows['present'] ?? 0);
$attAbsent  = (int)($attRows['absent'] ?? 0);
$attClasses = (int)($attRows['classes'] ?? 0);
$attClassAll = 0;
try {
    $attClassAll = (int)(db()->query(
        "SELECT COUNT(DISTINCT class_name) AS c FROM students
          WHERE deleted_at IS NULL AND class_name IS NOT NULL AND class_name <> ''")
        ->fetch_assoc()['c'] ?? 0);
} catch (Throwable $e) {
    error_log('admin/index attClassAll: ' . $e->getMessage());
}
$attDoneAll = ($attClassAll > 0 && $attClasses >= $attClassAll);
// ব্যাজের অবস্থা: শুরু হয়নি → আংশিক → সম্পূর্ণ
if ($attMarked === 0) {
    $attBadge = 'b-wait';
    $attText  = 'শুরু হয়নি';
} elseif ($attDoneAll) {
    $attBadge = 'b-ok';
    $attText  = '🎉 সম্পূর্ণ';
} else {
    $attBadge = 'b-wait';
    $attText  = $attClasses . '/' . $attClassAll . ' ক্লাস';
}
$attBarPct = $attClassAll > 0 ? (int)round(100 * $attClasses / $attClassAll) : 0;

/* ------------------------------------------- আজ vs গতকাল + সার্ভার-হেলথ ---- */
$todayPhotos = 0;
$yestPhotos  = 0;
$todayDocs   = 0;
$yestDocs    = 0;
$dbBytes     = 0;
try {
    $todayPhotos = (int)(db()->query(
        "SELECT COUNT(DISTINCT dakhila) c FROM documents
          WHERE deleted_at IS NULL AND doc_type = 'PHOTO' AND captured_at >= CURDATE()")
        ->fetch_assoc()['c'] ?? 0);
    $yestPhotos = (int)(db()->query(
        "SELECT COUNT(DISTINCT dakhila) c FROM documents
          WHERE deleted_at IS NULL AND doc_type = 'PHOTO'
            AND captured_at >= DATE_SUB(CURDATE(), INTERVAL 1 DAY) AND captured_at < CURDATE()")
        ->fetch_assoc()['c'] ?? 0);
    $todayDocs = (int)(db()->query(
        "SELECT COUNT(*) c FROM documents
          WHERE deleted_at IS NULL AND captured_at >= CURDATE()")
        ->fetch_assoc()['c'] ?? 0);
    $yestDocs = (int)(db()->query(
        "SELECT COUNT(*) c FROM documents
          WHERE deleted_at IS NULL AND captured_at >= DATE_SUB(CURDATE(), INTERVAL 1 DAY)
            AND captured_at < CURDATE()")
        ->fetch_assoc()['c'] ?? 0);
    $dbBytes = (int)(db()->query(
        "SELECT COALESCE(SUM(data_length + index_length),0) b
           FROM information_schema.tables WHERE table_schema = DATABASE()")
        ->fetch_assoc()['b'] ?? 0);
} catch (Throwable $e) {
    error_log('admin/index stats: ' . $e->getMessage());
}
$diskFree  = @disk_free_space(__DIR__) ?: 0;
$diskTotal = @disk_total_space(__DIR__) ?: 0;
$diskPct   = $diskTotal > 0 ? (int)round($diskFree * 100 / $diskTotal) : 0;
$diskTotalH = human_size($diskTotal);
$tPctP = $yestPhotos > 0 ? min(100, (int)round($todayPhotos * 100 / $yestPhotos)) : ($todayPhotos > 0 ? 100 : 0);
$tPctD = $yestDocs > 0 ? min(100, (int)round($todayDocs * 100 / $yestDocs)) : ($todayDocs > 0 ? 100 : 0);

$backupAt = null;
$backupFiles = array_merge(
    glob(__DIR__ . '/../_db_backup/dakhila_backup_*.sql') ?: [],
    glob(__DIR__ . '/../_db_backup/*.zip') ?: []
);
foreach ($backupFiles as $bf) {
    if (!is_file($bf)) { continue; }
    $mt = (int)filemtime($bf);
    if ($backupAt === null || $mt > $backupAt) { $backupAt = $mt; }
}
$backupAgeH = $backupAt ? (int)floor((time() - $backupAt) / 3600) : null;
$syncAgeH = $lastSync ? (int)floor((time() - strtotime((string)$lastSync['synced_at'])) / 3600) : null;

$rt = null;
$ctx = stream_context_create(['http' => ['timeout' => 0.45, 'ignore_errors' => true]]);
$rawRt = @file_get_contents('http://127.0.0.1:8090/health', false, $ctx);
if ($rawRt !== false) { $rt = json_decode($rawRt, true); }
$rtOk = is_array($rt) && ($rt['ok'] ?? false) === true;

// Pusher চালু থাকলে ws না থাকলেও রিয়েলটাইম OK
$isPusher = (function_exists('pusher_enabled') && pusher_enabled())
         || (function_exists('pusher_active')  && pusher_active());

if (!$rtOk && $isPusher) {
    $rtOk = true;
    $rt   = ['ok' => true, 'mode' => 'pusher', 'sockets' => 0, 'users' => 0];
}

$alerts = [];
$thSync   = (int)settings_get('alert_sync_hours', '24');
$thBackup = (int)settings_get('alert_backup_hours', '168');
$thUnver  = (int)settings_get('alert_unverified', '100');
$thDisk   = (int)settings_get('alert_disk_pct', '10');
if (!$rtOk && !$isPusher) {
    // #১০০: শেয়ার্ড হোস্টিংয়ে Node ws থাকে না — এটি ত্রুটি নয়; প্যানেলের
    // চ্যাট ৪-সে. পোলে, কল HTTP সিগন্যাল-আউটবক্সে চলে। বিভ্রান্তিকর
    // «সার্ভার বন্ধ» বাদ।
    // Pusher চালু থাকলে এই সতর্কতা দেখানো হয় না।
    $alerts[] = ['warn', 'রিয়েলটাইম (ws) বন্ধ — পোলিং মোড',
                 'চ্যাট ৪-সে. পোলে; ব্রাউজার-কল HTTP সিগন্যালে চলে'];
}
if ($backupAt === null) {
    // এই সতর্কতা সার্ভারে **জমা** ব্যাকআপ-ফাইলের; cPanel/ডাউনলোড-ব্যাকআপ আলাদা
    $alerts[] = ['warn', 'সার্ভারে DB ব্যাকআপ ফাইল নেই',
                 'backup.php → ডাউনলোড (অথবা cPanel → Backup)'];
} elseif ($backupAgeH !== null && $backupAgeH > $thBackup) {
    $alerts[] = ['warn', 'শেষ ব্যাকআপ ' . intdiv($backupAgeH, 24) . ' দিন আগে', 'backup.php'];
}
if ($syncAgeH !== null && $syncAgeH > $thSync) {
    $alerts[] = ['warn', 'শেষ সিঙ্ক ' . $syncAgeH . ' ঘণ্টা আগে', 'sync_log.php'];
}
if ($docsUnverified > $thUnver) {
    $alerts[] = ['info', $docsUnverified . ' টি ডক যাচাই বাকি', 'report.php?docs=partial'];
}
if ($diskTotal > 0 && $diskPct < $thDisk) {
    $alerts[] = ['err', 'ডিস্ক প্রায় ভরা — ' . $diskPct . '% খালি', 'backup.php'];
}

/* ------------------------------------------------ ডেটা-কোয়ালিটি (ধাপ ৪) ---- */
$qRow = [];
try {
    $qRow = db()->query(
        "SELECT COUNT(*) total,
                COALESCE(SUM(is_captured = 1),0) photo,
                COALESCE(SUM(total_docs >= 3),0) docs,
                COALESCE(SUM(guardian_mobile <> ''),0) mobile,
                COALESCE(SUM(father_name <> '' AND mother_name <> ''),0) parents,
                COALESCE(SUM(address_vill <> '' AND address_ps <> '' AND address_dist <> ''),0) addr,
                COALESCE(SUM(birth_date <> ''),0) birth,
                COALESCE(SUM(avg_num_final <> ''),0) result
           FROM students WHERE deleted_at IS NULL")->fetch_assoc() ?: [];
} catch (Throwable $e) {
    error_log('admin/index qRow: ' . $e->getMessage());
}
$qTotal   = max(1, (int)($qRow['total'] ?? 0));
$qScore   = 0.0;
$qParts   = [
    'photo'   => ['ছবি',            25, 'students.php?missing=photo'],
    'docs'    => ['ডক ৩/৩',         25, 'students.php?docs=partial'],
    'mobile'  => ['মোবাইল',         15, 'students.php?missing=mobile'],
    'parents' => ['পিতা ও মাতা',    15, 'students.php?missing=father'],
    'addr'    => ['ঠিকানা',         10, 'students.php?missing=addr'],
    'birth'   => ['জন্ম তারিখ',      5, 'students.php?missing=birth'],
    'result'  => ['ফলাফল',           5, 'students.php?missing=result'],
];
$qPct = [];
foreach ($qParts as $key => [$lbl, $wt, $lnk]) {
    $p = (int)round(((int)($qRow[$key] ?? 0)) * 100 / $qTotal);
    $qPct[$key] = $p;
    $qScore += $p * $wt / 100;
}
$qScore = (int)round($qScore);
$qGrade = $qScore >= 85 ? 'A' : ($qScore >= 70 ? 'B' : ($qScore >= 50 ? 'C' : 'D'));
$qGradeLbl = ['A' => 'চমৎকার', 'B' => 'ভালো', 'C' => 'উন্নতি দরকার', 'D' => 'দ্রুত কাজ দরকার'][$qGrade];

$qClass = [];
try {
    $qClass = db()->query(
        "SELECT class_name, class_level, COUNT(*) total,
                COALESCE(SUM(is_captured = 1),0) photo,
                COALESCE(SUM(total_docs >= 3),0) docs,
                COALESCE(SUM(guardian_mobile <> ''),0) mobile,
                COALESCE(SUM(father_name <> '' AND mother_name <> ''),0) parents,
                COALESCE(SUM(address_vill <> '' AND address_ps <> '' AND address_dist <> ''),0) addr,
                COALESCE(SUM(birth_date <> ''),0) birth,
                COALESCE(SUM(avg_num_final <> ''),0) result
           FROM students WHERE deleted_at IS NULL
          GROUP BY class_name, class_level")->fetch_all(MYSQLI_ASSOC);
} catch (Throwable $e) {
    error_log('admin/index qClass: ' . $e->getMessage());
}
foreach ($qClass as &$qc) {
    $tt = max(1, (int)$qc['total']);
    $sc = 0.0;
    foreach ($qParts as $key => [$lbl, $wt, $lnk]) {
        $sc += ((int)($qc[$key] ?? 0)) * 100 / $tt * $wt / 100;
    }
    $qc['score'] = (int)round($sc);
    $qc['need'] = max(0, (int)$qc['total'] - (int)($qc['photo'] ?? 0));   // প্রধান বাকি: ছবি
}
unset($qc);
usort($qClass, static function ($a, $b) { return ($a['score'] ?? 0) <=> ($b['score'] ?? 0); });

$tq = [];
$tqDocs = 0;
try {
    $tq = db()->query(
        "SELECT COUNT(*) total,
                COALESCE(SUM(photo_path IS NOT NULL AND photo_path <> ''),0) photo,
                COALESCE(SUM(mobile IS NOT NULL AND mobile <> ''),0) mobile
           FROM teachers")->fetch_assoc() ?: [];
    $tqDocs = (int)(db()->query(
        "SELECT COUNT(*) c FROM teachers t WHERE EXISTS
           (SELECT 1 FROM teacher_docs d WHERE d.class_name = t.class_name
              AND d.forik = t.forik AND d.storage_path IS NOT NULL AND d.storage_path <> '')")
        ->fetch_assoc()['c'] ?? 0);
} catch (Throwable $e) {
    error_log('admin/index tq: ' . $e->getMessage());
}
$tqTotal = max(1, (int)($tq['total'] ?? 0));
$tqScore = (int)round(((int)($tq['photo'] ?? 0) * 100 / $tqTotal) * 0.4
                    + ($tqDocs * 100 / $tqTotal) * 0.4
                    + ((int)($tq['mobile'] ?? 0) * 100 / $tqTotal) * 0.2);

/* --------------------------------------------------- লাইভ JSON (ধাপ ১) ---- */
if ((string)($_GET['format'] ?? '') === 'json') {
    header('Content-Type: application/json; charset=utf-8');
    header('Cache-Control: no-store');
    header('X-Robots-Tag: noindex');
    $activity = [];
    foreach ($recent as $r) {
        $activity[] = [
            'key' => (string)$r['captured_at'] . '|' . (string)$r['dakhila'] . '|' . (string)$r['doc_type'],
            'at' => (string)$r['captured_at'],
            'dakhila' => (string)$r['dakhila'],
            'name' => (string)($r['stu_name'] ?? ''),
            'class' => (string)($r['class_name'] ?? ''),
            'type' => (string)$r['doc_type'],
            'by' => (string)($r['by_name'] ?? ''),
            'verified' => (int)$r['is_verified'],
        ];
    }
    echo json_encode([
        'ok' => true,
        'at' => date('H:i:s'),
        'students' => [
            'total' => $totalStudents,
            'captured' => (int)$tot['captured'],
            'pending' => max(0, $totalStudents - (int)$tot['captured']),
            'complete' => (int)$tot['complete'],
            'deleted' => $deleted,
        ],
        'docs' => [
            'total' => $docsTotal,
            'verified' => $docsTotal - $docsUnverified,
            'unverified' => $docsUnverified,
            'bytes' => $docsBytes,
            'bytes_h' => human_size($docsBytes),
            'uploaders' => $uploaders,
        ],
        'attendance' => [
            'marked' => $attMarked,
            'present' => $attPresent,
            'absent' => $attAbsent,
            'classes' => $attClasses,
            'class_all' => $attClassAll,
            'pct' => $attBarPct,
            'done' => $attDoneAll,
        ],
        'today' => [
            'photos' => $todayPhotos, 'photos_y' => $yestPhotos,
            'photos_delta' => $todayPhotos - $yestPhotos,
            'docs' => $todayDocs, 'docs_y' => $yestDocs,
            'docs_delta' => $todayDocs - $yestDocs,
        ],
        'server' => [
            'rt_ok'   => $rtOk,
            'rt_mode' => $rt['mode'] ?? ($rtOk ? 'ws' : 'polling'),
            'sockets' => (int)($rt['sockets'] ?? 0),
            'users'   => (int)($rt['users'] ?? 0),
            'db_bytes' => $dbBytes,
            'db_h' => human_size($dbBytes),
            'disk_free' => $diskFree,
            'disk_h' => human_size($diskFree),
            'disk_total_h' => $diskTotalH,
            'disk_pct' => $diskPct,
            'backup_age_h' => $backupAgeH,
            'sync_age_h' => $syncAgeH,
        ],
        'alerts' => array_map(static function (array $a): array {
            return ['level' => $a[0], 'text' => $a[1], 'link' => $a[2]];
        }, $alerts),
        'quality' => [
            'score' => $qScore,
            'grade' => $qGrade,
            'grade_label' => $qGradeLbl,
            'parts' => $qPct,
            'teachers' => [
                'score' => $tqScore,
                'total' => (int)($tq['total'] ?? 0),
                'photo' => (int)($tq['photo'] ?? 0),
                'docs' => $tqDocs,
                'mobile' => (int)($tq['mobile'] ?? 0),
            ],
        ],
        'activity' => $activity,
    ], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}

layout_header('ড্যাশবোর্ড', $user);
?>
<style>
.dash-live{display:flex;flex-wrap:wrap;gap:9px 13px;align-items:center;background:var(--card);
  border:1px solid var(--line);border-radius:12px;padding:8px 12px;margin:0 0 14px}
.dash-dot{width:9px;height:9px;border-radius:50%;background:#ffb74d;display:inline-block}
.dash-dot.on{background:#2e7d32;box-shadow:0 0 0 0 rgba(46,125,50,.45);animation:dashPulse 2.1s infinite}
.dash-dot.err{background:#c62828;animation:none}
@keyframes dashPulse{0%{box-shadow:0 0 0 0 rgba(46,125,50,.4)}70%{box-shadow:0 0 0 8px rgba(46,125,50,0)}100%{box-shadow:0 0 0 0 rgba(46,125,50,0)}}
.dash-switch{display:inline-flex;align-items:center;gap:6px;cursor:pointer;font-size:12.5px;color:var(--mut)}
.dash-switch input{position:absolute;opacity:0;width:1px;height:1px}
.dash-switch span{width:32px;height:18px;border-radius:999px;background:#dbe5e2;position:relative;display:inline-block;transition:background .15s}
.dash-switch span::after{content:"";position:absolute;top:2px;left:2px;width:14px;height:14px;border-radius:50%;background:#fff;transition:transform .15s}
.dash-switch input:checked + span{background:#26a69a}
.dash-switch input:checked + span::after{transform:translateX(14px)}
.dash-upd{font-size:12px;color:var(--mut)}
.dash-toasts{position:fixed;right:16px;bottom:16px;z-index:80;display:grid;gap:8px;max-width:92vw}
.dash-toast{background:#10312c;color:#eafff9;padding:10px 13px;border-radius:10px;font-size:13px;
  box-shadow:0 10px 28px rgba(0,0,0,.24)}
.dash-toast.err{background:#4a1613}
tr.feed-new{animation:feedFlash 2.4s ease}
@keyframes feedFlash{0%{background:#d7f3e2}100%{background:transparent}}
.dash-alerts{display:flex;flex-wrap:wrap;gap:6px;align-items:center;margin:0 0 14px;font-size:12px}
.dash-alerts .n{font-weight:800;color:#7a4a00}
.dash-alerts a{text-decoration:none;padding:3px 9px;border-radius:999px;border:1px solid var(--line);background:#fff}
.da-err{color:#8a1f18;border-color:#f0c9c5!important;background:#fdf0ef!important}
.da-warn{color:#7a4a00;border-color:#f0dcb0!important;background:#fff8e6!important}
.da-info{color:#245c50;border-color:#cfe6df!important;background:#eef7f4!important}
.tday{display:grid;gap:12px;margin-top:6px}
.trow{display:grid;grid-template-columns:80px 64px 64px 1fr;gap:8px;align-items:center;font-size:13px}
.trow .lab{color:var(--mut)}
.trow b{font-size:18px}
.trow .delta{font-size:12px;font-weight:700}
.trow .delta.pos{color:#1b7f4b}.trow .delta.neg{color:#b3261e}.trow .delta.zero{color:var(--mut)}
.trow .bar{grid-column:1/-1;height:6px;border-radius:9px;background:#e7efec;overflow:hidden;margin-top:-6px}
.trow .bar i{display:block;height:100%;border-radius:9px;background:linear-gradient(90deg,#26a69a,#66bb6a)}
.trow .bar i.warn{background:linear-gradient(90deg,#f9a825,#ef6c00)}
.srv-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(132px,1fr));gap:8px;margin-top:6px}
.srv{background:#f8fbfa;border:1px solid var(--line);border-radius:10px;padding:7px 9px}
.srv .sl{display:block;font-size:11px;color:var(--mut)}
.srv b{display:block;font-size:15px;line-height:1.35}
.srv small{color:var(--mut);font-size:10.5px;display:block}
.srv.bad b{color:var(--err)}.srv.warn b{color:var(--warn)}.srv.ok b{color:var(--ok)}
.q-wrap{display:grid;grid-template-columns:110px 1fr;gap:12px 18px;align-items:center}
@media(max-width:640px){.q-wrap{grid-template-columns:1fr}}
.q-ring{width:96px;height:96px;border-radius:50%;display:grid;place-items:center;position:relative;
  background:conic-gradient(var(--teal) calc(var(--p) * 1%), #e7efec 0)}
.q-ring::before{content:"";position:absolute;inset:9px;background:var(--card);border-radius:50%}
.q-ring b{position:relative;font-size:26px;line-height:1}
.q-ring small{position:relative;display:block;font-size:10px;color:var(--mut);text-align:center}
.q-ring.grade-D{background:conic-gradient(#c62828 calc(var(--p) * 1%), #e7efec 0)}
.q-ring.grade-C{background:conic-gradient(#ef9a00 calc(var(--p) * 1%), #e7efec 0)}
.q-ring.grade-B{background:conic-gradient(#4db6ac calc(var(--p) * 1%), #e7efec 0)}
.q-mid b{font-size:16px}
.q-teach{margin-top:8px;font-size:12.5px;background:#f8fbfa;border:1px solid var(--line);
  border-radius:9px;padding:6px 9px;display:inline-block}
.q-parts{grid-column:1/-1;display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr));gap:5px 16px}
.q-part{display:grid;grid-template-columns:78px 1fr 44px;gap:7px;align-items:center;
  text-decoration:none;color:inherit;font-size:12px;padding:2px 0}
.q-part:hover .qbar{outline:2px solid #cfe6df}
.qbar{height:7px;border-radius:9px;background:#e7efec;overflow:hidden}
.qbar i{display:block;height:100%;border-radius:9px;background:linear-gradient(90deg,#26a69a,#66bb6a)}
.qbar i.warn{background:linear-gradient(90deg,#f9a825,#ef6c00)}
.q-part b{text-align:right;font-variant-numeric:tabular-nums}
.qtable{font-size:12.5px}
.qtable td,.qtable th{padding:5px 7px}
.q-badge{display:inline-block;min-width:32px;text-align:center;padding:1px 6px;border-radius:999px;
  font-weight:800;font-size:11.5px;background:#eef4f2;color:#33463f}
.q-badge.g-A{background:#e3f4ea;color:#1b7f4b}.q-badge.g-B{background:#e6f5f2;color:#00695c}
.q-badge.g-C{background:#fff4e0;color:#b26a00}.q-badge.g-D{background:#fdeceb;color:#b3261e}
</style>

<div class="dash-live">
  <span class="dash-dot" id="dashDot"></span>
  <b id="dashStatus">লাইভ</b>
  <label class="dash-switch" title="প্রতি ১৫ সেকেন্ডে নিজে থেকে হালনাগাদ">
    <input type="checkbox" id="dashAuto" checked><span></span>স্বয়ংক্রিয়
  </label>
  <span class="dash-upd" id="dashUpdated">এইমাত্র</span>
  <button type="button" class="btn ghost tiny" id="dashRefresh">↻ রিফ্রেশ</button>
  <a class="btn ghost tiny" href="alert_settings.php">⚙️ থ্রেশহোল্ড</a>
  <span style="flex:1"></span>
  <span class="muted" style="font-size:11.5px">নতুন আপলোড/হাজিরা স্বয়ংক্রিয়ভাবে আসবে</span>
</div>

<?php /* alerts: JS-ও এই ব্লকটি হালনাগাদ করে */ ?>
<div class="dash-alerts" id="dashAlerts"<?= $alerts ? '' : ' hidden' ?>>
  <span class="n" id="dashAlertN">⚠️ <?= count($alerts) ?>টি নজর</span>
  <?php foreach ($alerts as [$lvl, $txt, $lnk]): ?>
    <a class="da-<?= h($lvl) ?>" href="<?= h($lnk) ?>" title="বিস্তারিত"><?= h($txt) ?></a>
  <?php endforeach; ?>
</div>

<!-- ===== KPI কার্ড ===== -->
<div class="kpis">
  <a class="kpi" href="attendance.php?date=today" title="আজকের হাজিরা নিন">
    <span class="ki">📅</span>
    <span class="kv" id="kAtt"><?= $attMarked ?></span>
    <span class="kk">আজকের হাজিরা</span>
    <span class="ks">
      <span class="badge <?= $attBadge ?>" id="kAttBadge"><?= h($attText) ?></span>
      <span id="kAttSub"><?php if ($attMarked > 0): ?>✓ <?= $attPresent ?> · ✕ <?= $attAbsent ?><?php endif; ?></span>
    </span>
    <span class="kbar"><i id="kAttBar" style="width:<?= $attBarPct ?>%"></i></span>
  </a>
  <a class="kpi" href="students.php">
    <span class="ki">👥</span>
    <span class="kv" id="kTotal"><?= $totalStudents ?></span>
    <span class="kk">মোট ছাত্র</span>
    <span class="ks" id="kTotalSub"><?= $deleted > 0 ? "$deleted জন নিষ্ক্রিয়" : 'সব সক্রিয়' ?></span>
  </a>
  <a class="kpi" href="students.php?missing=photo">
    <span class="ki">📷</span>
    <span class="kv" id="kCaptured"><?= (int)$tot['captured'] ?></span>
    <span class="kk">ছবি তোলা হয়েছে</span>
    <span class="ks" id="kCapturedSub"><?= h(pct((int)$tot['captured'], $totalStudents)) ?> সম্পন্ন</span>
    <span class="kbar"><i id="kCapturedBar" style="width:<?= $totalStudents > 0 ? (int)round((int)$tot['captured'] * 100 / $totalStudents) : 0 ?>%"></i></span>
  </a>
  <a class="kpi" href="students.php?docs=none">
    <span class="ki">📄</span>
    <span class="kv" id="kPending"><?= max(0, $totalStudents - (int)$tot['captured']) ?></span>
    <span class="kk">ছবি বাকি</span>
    <span class="ks">এখনই তুলতে পারেন</span>
  </a>
  <a class="kpi" href="report.php?docs=done">
    <span class="ki">✅</span>
    <span class="kv" id="kComplete"><?= (int)$tot['complete'] ?></span>
    <span class="kk">সম্পূর্ণ (৩/৩ ডক)</span>
    <span class="ks" id="kCompleteSub"><?= h(pct((int)$tot['complete'], $totalStudents)) ?></span>
    <span class="kbar"><i id="kCompleteBar" style="width:<?= $totalStudents > 0 ? (int)round((int)$tot['complete'] * 100 / $totalStudents) : 0 ?>%"></i></span>
  </a>
  <a class="kpi" href="report.php?docs=none">
    <span class="ki">🗂️</span>
    <span class="kv" id="kDocs"><?= $docsTotal ?></span>
    <span class="kk">সার্ভারে ডকুমেন্ট</span>
    <span class="ks" id="kDocsSub"><?= h(human_size($docsBytes)) ?></span>
  </a>
  <a class="kpi" href="sync_log.php">
    <span class="ki">🔄</span>
    <span class="kv" id="kVerified"><?= $docsTotal - $docsUnverified ?></span>
    <span class="kk">যাচাই হয়েছে</span>
    <span class="ks" id="kVerifiedSub"><?= $docsUnverified ?> টি বাকি · <?= $uploaders ?> জন ইউজার</span>
    <span class="kbar"><i id="kVerifiedBar" style="width:<?= $docsTotal > 0 ? (int)round(($docsTotal - $docsUnverified) * 100 / $docsTotal) : 0 ?>%"></i></span>
  </a>
  <?php if ($accKpi !== null): ?>
  <a class="kpi" href="account_entry.php?tab=income" title="এই মাসের হিসাব — আদায়">
    <span class="ki">💵</span>
    <span class="kv">৳ <?= accounts_money($accKpi['income']) ?></span>
    <span class="kk">এই মাসের জমা</span>
    <span class="ks"><?= h($accKpi['from']) ?> → <?= h($accKpi['to']) ?></span>
  </a>
  <a class="kpi" href="account_entry.php?tab=expense" title="এই মাসের হিসাব — খরচ">
    <span class="ki">🧾</span>
    <span class="kv">৳ <?= accounts_money($accKpi['expense']) ?></span>
    <span class="kk">এই মাসের খরচ</span>
    <span class="ks"><?= h($accKpi['from']) ?> → <?= h($accKpi['to']) ?></span>
  </a>
  <a class="kpi" href="account_report.php<?= h('?' . http_build_query(['from' => $accKpi['from'], 'to' => $accKpi['to']])) ?>"
     title="হিসাব রিপোর্ট খুলুন">
    <span class="ki">⚖️</span>
    <span class="kv" style="color:<?= $accKpi['balance'] < 0 ? 'var(--err)' : 'var(--ok)' ?>">৳ <?= accounts_money($accKpi['balance']) ?></span>
    <span class="kk">ব্যালেন্স</span>
    <span class="ks">জমা − খরচ</span>
  </a>
  <?php endif; ?>
</div>

<!-- ===== দ্রুত কাজ ===== -->
<div class="quick">
  <span class="ql">দ্রুত কাজ</span>
  <a href="attendance.php?date=today">📅 আজকের হাজিরা</a>
  <a href="attendance_report.php">📊 হাজিরা রিপোর্ট</a>
  <a href="students.php?missing=photo">📷 ছবি বাকিরা</a>
  <a href="report.php?docs=partial">⚠️ আংশিক ডক</a>
  <a href="report.php?docs=none">❌ কোনো ডক নেই</a>
  <a href="report.php?format=csv">⬇️ সব ডাটা CSV</a>
  <a href="students.php?docs=edited">✏️ সম্পাদিত ছাত্র</a>
  <a href="sync_log.php">🔄 সিঙ্ক লগ</a>
</div>

<div class="grid2">
  <section class="panel">
    <h2>আজকের অগ্রগতি <span class="muted">গতকালের তুলনায়</span></h2>
    <?php
      $dp = $todayPhotos - $yestPhotos;
      $dd = $todayDocs - $yestDocs;
      $clsP = $dp > 0 ? 'pos' : ($dp < 0 ? 'neg' : 'zero');
      $clsD = $dd > 0 ? 'pos' : ($dd < 0 ? 'neg' : 'zero');
    ?>
    <div class="tday">
      <div class="trow">
        <span class="lab">📷 নতুন ছবি</span>
        <b id="tPhotos"><?= $todayPhotos ?></b>
        <span class="delta <?= $clsP ?>" id="tPhotosDelta"><?= ($dp > 0 ? '+' : '') . $dp ?></span>
        <span class="muted">গতকাল <b id="tPhotosY"><?= $yestPhotos ?></b></span>
        <span class="bar"><i id="tPhotosBar" class="<?= $tPctP < 100 ? 'warn' : '' ?>" style="width:<?= $tPctP ?>%"></i></span>
      </div>
      <div class="trow">
        <span class="lab">📄 নতুন ডক</span>
        <b id="tDocs"><?= $todayDocs ?></b>
        <span class="delta <?= $clsD ?>" id="tDocsDelta"><?= ($dd > 0 ? '+' : '') . $dd ?></span>
        <span class="muted">গতকাল <b id="tDocsY"><?= $yestDocs ?></b></span>
        <span class="bar"><i id="tDocsBar" class="<?= $tPctD < 100 ? 'warn' : '' ?>" style="width:<?= $tPctD ?>%"></i></span>
      </div>
    </div>
    <p class="muted" style="font-size:11.5px;margin:8px 0 0">লক্ষ্য: গতকালের সমান বা বেশি।</p>
  </section>

  <section class="panel">
    <h2>সার্ভার-হেলথ <span class="muted">লাইভ</span></h2>
    <div class="srv-grid">
      <div class="srv <?= $rtOk ? 'ok' : 'bad' ?>">
        <span class="sl">রিয়েলটাইম</span>
        <?php
        $rtMode = $rt['mode'] ?? ($rtOk ? ($isPusher ? 'pusher' : 'ws') : 'polling');
        if ($rtOk) {
            if ($rtMode === 'pusher') {
                $rtHeadline = 'Pusher ⚡';
                $rtSub = 'Pusher লাইভ · Cluster ' . (defined('PUSHER_CLUSTER') ? PUSHER_CLUSTER : 'ap1');
            } else {
                $rtHeadline = 'চালু';
                $rtSub = (int)($rt['sockets'] ?? 0) . ' সকেট · ' . (int)($rt['users'] ?? 0) . ' ইউজার';
            }
        } else {
            $rtHeadline = 'বন্ধ';
            $rtSub = 'সার্ভার সাড়া দেয় না';
        }
        ?>
        <b id="hRt"><?= htmlspecialchars($rtHeadline) ?></b>
        <small id="hRtSub"><?= htmlspecialchars($rtSub) ?></small>
      </div>
      <div class="srv">
        <span class="sl">ডেটাবেস</span>
        <b id="hDb"><?= h(human_size($dbBytes)) ?></b>
        <small>MySQL আকার</small>
      </div>
      <div class="srv <?= $diskPct < 10 ? 'bad' : ($diskPct < 20 ? 'warn' : '') ?>">
        <span class="sl">ডিস্ক খালি</span>
        <b id="hDisk"><?= $diskPct ?>%</b>
        <small id="hDiskSub"><?= h(human_size($diskFree)) ?> / <?= h($diskTotalH) ?></small>
      </div>
      <div class="srv <?= $backupAgeH === null || $backupAgeH > 168 ? 'warn' : '' ?>">
        <span class="sl">শেষ ব্যাকআপ</span>
        <b id="hBackup"><?= $backupAgeH === null ? 'নেই' : ($backupAgeH < 1 ? 'এইমাত্র' : ($backupAgeH < 24 ? $backupAgeH . ' ঘণ্টা' : intdiv($backupAgeH, 24) . ' দিন')) ?></b>
        <small><a href="backup.php">ব্যাকআপ নিন</a></small>
      </div>
      <div class="srv <?= $syncAgeH !== null && $syncAgeH > 24 ? 'warn' : '' ?>">
        <span class="sl">শেষ সিঙ্ক</span>
        <b id="hSync"><?= $syncAgeH === null ? 'নেই' : ($syncAgeH < 1 ? 'এইমাত্র' : ($syncAgeH < 24 ? $syncAgeH . ' ঘণ্টা' : intdiv($syncAgeH, 24) . ' দিন')) ?></b>
        <small><a href="sync_log.php">সিঙ্ক লগ</a></small>
      </div>
    </div>
  </section>
</div>

<section class="panel">
  <h2>ডেটা-কোয়ালিটি স্কোর <span class="muted">ভারিত: ছবি ২৫ · ডক ২৫ · মোবাইল ১৫ · পিতা-মাতা ১৫ · ঠিকানা ১০ · জন্ম ৫ · ফলাফল ৫</span></h2>
  <div class="q-wrap">
    <div class="q-ring grade-<?= h($qGrade) ?>" id="qRing" style="--p:<?= $qScore ?>">
      <b id="qScore"><?= $qScore ?></b><small>/১০০</small>
    </div>
    <div class="q-mid">
      <b id="qGrade"><?= h($qGradeLbl) ?> (<?= h($qGrade) ?>)</b>
      <div class="muted" style="font-size:12px">স্কোর ৮৫+ = A · ৭০+ = B · ৫০+ = C</div>
      <div class="q-teach">👨‍🏫 শিক্ষক-মান: <b id="qTeach"><?= $tqScore ?>/১০০</b>
        · ছবি <b id="qTeachPhoto"><?= (int)($tq['photo'] ?? 0) ?></b>/<?= (int)($tq['total'] ?? 0) ?>
        · ডক <b id="qTeachDocs"><?= $tqDocs ?></b>
        <a href="teachers.php" style="margin-left:6px">দেখুন →</a></div>
    </div>
    <div class="q-parts">
      <?php foreach ($qParts as $key => [$lbl, $wt, $lnk]): ?>
        <a class="q-part" href="<?= h($lnk) ?>" title="<?= h($lbl) ?> — <?= $qPct[$key] ?>% (ওজন <?= $wt ?>%)">
          <span><?= h($lbl) ?></span>
          <span class="qbar"><i id="qp-<?= h($key) ?>" class="<?= $qPct[$key] < 80 ? 'warn' : '' ?>" style="width:<?= $qPct[$key] ?>%"></i></span>
          <b id="qp-<?= h($key) ?>-n"><?= $qPct[$key] ?>%</b>
        </a>
      <?php endforeach; ?>
    </div>
  </div>
</section>

<section class="panel">
  <h2>ক্লাসভিত্তিক ডেটা-মান <span class="muted">স্কোর কম আগে — যেখানে কাজ বাকি</span></h2>
  <div style="max-height:360px;overflow:auto">
    <table class="qtable">
      <thead><tr><th>ক্লাস</th><th>ছাত্র</th><th>স্কোর</th><th>ছবি</th><th>ডক ৩/৩</th><th>মোবাইল</th></tr></thead>
      <tbody>
      <?php foreach ($qClass as $qc):
          $ct = max(1, (int)$qc['total']);
          $pp = (int)round((int)$qc['photo'] * 100 / $ct);
          $pd = (int)round((int)$qc['docs'] * 100 / $ct);
          $pm = (int)round((int)$qc['mobile'] * 100 / $ct);
          $g = $qc['score'] >= 85 ? 'A' : ($qc['score'] >= 70 ? 'B' : ($qc['score'] >= 50 ? 'C' : 'D')); ?>
        <tr>
          <td><a href="students.php?class=<?= urlencode((string)$qc['class_name']) ?>"><?= h((string)($qc['class_name'] ?: '(ক্লাস নেই)')) ?></a>
            <?php if ((string)$qc['class_level'] !== ''): ?><span class="muted" style="font-size:10.5px">লেভেল <?= h((string)$qc['class_level']) ?></span><?php endif; ?></td>
          <td><?= (int)$qc['total'] ?></td>
          <td><span class="q-badge g-<?= $g ?>"><?= (int)$qc['score'] ?></span></td>
          <td><?= $pp ?>%</td>
          <td><?= $pd ?>%</td>
          <td><?= $pm ?>%</td>
        </tr>
      <?php endforeach; ?>
      </tbody>
    </table>
  </div>
</section>

<div class="grid2">
  <!-- ===== ডকুমেন্ট স্লট ===== -->
  <section class="panel">
    <h2>ডকুমেন্ট স্লট</h2>
    <?php foreach ($docByType as $type => $r):
        $c  = $r === null ? 0 : (int)$r['c'];
        $v  = $r === null ? 0 : (int)$r['v'];
        $by = $r === null ? 0 : (int)$r['bytes']; ?>
      <div class="slot">
        <div class="sh">
          <b><?= h($type) ?></b>
          <span class="badge <?= $c > 0 && $v === $c ? 'b-ok' : ($v > 0 ? 'b-wait' : 'b-mut') ?>">
            <?= $v ?>/<?= $c ?> যাচাই
          </span>
        </div>
        <div class="bar"><i style="width:<?= $totalStudents > 0 ? (int)round($c * 100 / $totalStudents) : 0 ?>%"></i></div>
        <div class="s"><?= $c ?> টি · <?= h(human_size($by)) ?></div>
      </div>
    <?php endforeach; ?>
  </section>

  <!-- ===== আপলোডের গতি ===== -->
  <section class="panel">
    <h2>আপলোডের গতি <span class="muted">সর্বশেষ ১৪ দিন</span></h2>
    <?php if (!$trend): ?>
      <p class="muted">এখনো কোনো আপলোড হয়নি।</p>
    <?php else: ?>
      <div class="trend">
        <?php foreach ($trend as $t): $c = (int)$t['c']; ?>
          <div class="tcol" title="<?= h((string)$t['d']) ?> — <?= $c ?> টি">
            <div class="tbar" style="height:<?= $trendMax > 0 ? max(4, (int)round($c * 100 / $trendMax)) : 4 ?>%"></div>
            <span class="tl"><?= h(date('j M', strtotime((string)$t['d']))) ?></span>
          </div>
        <?php endforeach; ?>
      </div>
    <?php endif; ?>
  </section>
</div>

<!-- ===== শেষ সিঙ্ক ===== -->
<section class="panel">
  <h2>শেষ সিঙ্ক</h2>
  <?php if ($lastSync): ?>
    <div class="sync">
      <div class="sy"><span class="sk">যিনি</span><span class="sv"><?= h((string)($lastSync['full_name'] ?? '—')) ?></span></div>
      <div class="sy"><span class="sk">ডিভাইস</span><span class="sv mono"><?= h((string)$lastSync['device_id']) ?></span></div>
      <div class="sy"><span class="sk">সময়</span><span class="sv"><?= h((string)$lastSync['synced_at']) ?></span></div>
      <div class="sy"><span class="sk">students_rev</span><span class="sv mono"><?= (int)$lastSync['students_rev'] ?></span></div>
      <div class="sy"><span class="sk">documents_rev</span><span class="sv mono"><?= (int)$lastSync['documents_rev'] ?></span></div>
      <div class="sy"><span class="sk">ব্যর্থ</span><span class="sv mono"><?= (int)$lastSync['failures'] ?></span></div>
    </div>
  <?php else: ?>
    <p class="muted">এখনো কোনো সিঙ্ক-সেশন নেই (অ্যাপ থেকে লগইন করে সিঙ্ক করলে এখানে দেখা যাবে)।</p>
  <?php endif; ?>
</section>

<!-- ===== ক্লাস-অগ্রগতি (বার চার্ট) ===== -->
<section class="panel">
  <h2>ক্লাসভিত্তিক অগ্রগতি <span class="muted"><?= count($byClass) ?> ক্লাস</span></h2>
  <div class="chart">
    <?php foreach ($byClass as $c):
        $t   = (int)$c['total'];
        $cap = (int)$c['captured'];
        $p   = $t > 0 ? (int)round($cap * 100 / $t) : 0;
        $w   = $classMax > 0 ? (int)round($t * 100 / $classMax) : 0;
        $cls = (string)($c['class_name'] ?: '(ক্লাস নেই)'); ?>
      <div class="crow" title="<?= h($cls) ?> — <?= $cap ?>/<?= $t ?> (<?= $p ?>%)">
        <span class="cl"><?= h($cls) ?></span>
        <span class="ct"><i class="cw" style="width:<?= max(2, $w) ?>%"></i></span>
        <span class="cp"><i class="cf" style="width:<?= $p ?>%"></i><b><?= $p ?>%</b></span>
        <span class="cn"><?= $cap ?>/<?= $t ?></span>
      </div>
    <?php endforeach; ?>
  </div>
  <p class="legend">
    <i class="l1"></i> মোট ছাত্রের অনুপাত &nbsp;·&nbsp;
    <i class="l2"></i> ছবি তোলা হয়েছে
  </p>
</section>

<div class="grid2">
  <!-- ===== তথ্য যা নেই ===== -->
  <section class="panel">
    <h2>তথ্য-স্বাস্থ্য <span class="muted"><?= $totalStudents ?> জনের মধ্যে যা খালি</span></h2>
    <?php if ($healthBad === 0): ?>
      <p class="allgood">🎉 সব ছাত্রের তথ্য পূর্ণ — কোনো ঘর খালি নেই।</p>
    <?php else: ?>
      <div class="health">
        <?php foreach ($health as [$label, $col, $missing, $link]): ?>
          <a class="hrow" href="<?= h($link) ?>">
            <span class="hl"><?= h($label) ?></span>
            <span class="hb"><i style="width:<?= $totalStudents > 0 ? (int)round($missing * 100 / $totalStudents) : 0 ?>%"></i></span>
            <span class="hn"><?= $missing ?></span>
          </a>
        <?php endforeach; ?>
      </div>
    <?php endif; ?>
  </section>

  <!-- ===== এখনই যা দরকার ===== -->
  <section class="panel">
    <h2>এখনই যা দরকার</h2>
    <?php /* আজকের হাজিরা — সবচেয়ে জরুরি দৈনিক কাজ আগে (পর্যায় ৪) */ ?>
    <?php if ($attMarked === 0): ?>
      <div class="todo">
        <span class="td">📅 আজকের হাজিরা</span>
        <span class="tb"><i style="width:0%"></i></span>
        <span class="tn">শুরু হয়নি — এখনই নিন</span>
        <a href="attendance.php?date=today" title="হাজিরা নিন">→</a>
      </div>
    <?php elseif (!$attDoneAll): ?>
      <div class="todo">
        <span class="td">📅 আজকের হাজিরা</span>
        <span class="tb"><i style="width:<?= $attBarPct ?>%"></i></span>
        <span class="tn"><?= $attClasses ?>/<?= $attClassAll ?> ক্লাস · <?= $attMarked ?> জন মার্ক</span>
        <a href="attendance.php?date=today" title="বাকি ক্লাসের হাজিরা নিন">→</a>
      </div>
    <?php else: ?>
      <p class="allgood">🎉 আজকের হাজিরা সব ক্লাসে সম্পূর্ণ — <?= $attMarked ?> জন
        (✓ <?= $attPresent ?>)। <a href="attendance_report.php">রিপোর্ট →</a></p>
    <?php endif; ?>
    <?php
    $shown = 0;
    $todoTotal = 0;
    foreach ($needWork as $c):
        $t   = (int)$c['total'];
        $cap = (int)$c['captured'];
        if ($t === 0 || $cap >= $t) {
            continue;   // শুধু অসম্পূর্ণ ক্লাস
        }
        $todoTotal++;
        if ($shown >= 8) {
            continue;   // বাকিগুলো শুধু সংখ্যায়
        }
        $shown++;
        $cls = (string)($c['class_name'] ?: '(ক্লাস নেই)');
    ?>
      <div class="todo">
        <span class="td"><?= h($cls) ?></span>
        <span class="tb"><i style="width:<?= (int)round($cap * 100 / $t) ?>%"></i></span>
        <span class="tn"><?= $t - $cap ?> জন বাকি</span>
        <a href="students.php?class=<?= urlencode((string)$c['class_name']) ?>&amp;missing=1">→</a>
      </div>
    <?php endforeach; ?>
    <?php if ($todoTotal === 0): ?>
      <p class="allgood">🎉 সব ক্লাসের ছবি সম্পূর্ণ হয়েছে।</p>
    <?php elseif ($todoTotal > $shown): ?>
      <p class="muted" style="margin:8px 0 0">
        আরও <?= $todoTotal - $shown ?> ক্লাস বাকি —
        <a href="students.php?missing=1">সব দেখুন →</a>
      </p>
    <?php endif; ?>
  </section>
</div>

<h2>লাইভ অ্যাক্টিভিটি <span class="muted" style="font-weight:400;font-size:12px">সর্বশেষ ১২টি</span></h2>
<div style="overflow-x:auto">
<table>
  <thead><tr><th>সময়</th><th>দাখিলা</th><th>নাম</th><th>ক্লাস</th><th>স্লট</th><th>পাঠিয়েছেন</th><th>যাচাই</th></tr></thead>
  <tbody id="liveFeed">
  <?php foreach ($recent as $r):
      $key = (string)$r['captured_at'] . '|' . (string)$r['dakhila'] . '|' . (string)$r['doc_type']; ?>
    <tr data-key="<?= h($key) ?>">
      <td><?= h((string)$r['captured_at']) ?></td>
      <td><a href="student.php?dakhila=<?= urlencode((string)$r['dakhila']) ?>"><?= h((string)$r['dakhila']) ?></a></td>
      <td><?= h((string)($r['stu_name'] ?? '')) ?></td>
      <td><?= h((string)($r['class_name'] ?? '')) ?></td>
      <td><?= h((string)$r['doc_type']) ?></td>
      <td><?= h((string)($r['by_name'] ?? '—')) ?></td>
      <td><?= ((int)$r['is_verified'] === 1) ? '<span class="badge b-ok">হ্যাঁ</span>' : '<span class="badge b-wait">বাকি</span>' ?></td>
    </tr>
  <?php endforeach; ?>
  <?php if (!$recent): ?>
    <tr id="feedEmpty"><td colspan="7" class="muted">এখনো কোনো ছবি/ডক আপলোড হয়নি।</td></tr>
  <?php endif; ?>
  </tbody>
</table>
</div>
<div id="dashToasts" class="dash-toasts"></div>
<script src="assets/dashboard_live.js"></script>
<?php layout_footer(); ?>
