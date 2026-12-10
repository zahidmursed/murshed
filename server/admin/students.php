<?php
/**
 * admin/students.php — ছাত্র-তালিকা (লাইভ ফিল্টার + ক্লাস-লেভেল ক্রম)।
 *
 * * **ক্রম:** `class_level` → জামাত → ফরিক → দাখিলা; SL পুরো তালিকায় ধারাবাহিক (১…N)।
 * * **লাইভ ফিল্টার** (`fragment=rows`): সার্চ/সিলেক্ট বদলালেই পেজ রিলোড ছাড়া তালিকা।
 * * **কুইক-চিপ:** ছবি বাকি · ডক ৩/৩ · ডক নেই · মোবাইল নেই · সম্পাদিত।
 * * **সুবিধা:** বর্তমান ফিল্টারের দাখিলা-তালিকা কপি, Excel/CSV, প্রিন্ট, লিংক।
 * * **বাল্ক:** নির্বাচিত/সব ফিল্টার — শ্রেণি/ফরিক, ডক-যাচাই, ডক-হিসাব রিফ্রেশ, CSV।
 * * ডক-ব্যাজ (PHOTO/BIRTH/FORM), জেলা/থানা, "কী নেই" ফিল্টার — অপরিবর্তিত।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/_audit_lib.php';
$user = require_admin_panel();

/** সেভড-ভিউ টেবিল (প্রতি অ্যাডমিনের জন্য আলাদা; additive, idempotent)। */
function saved_views_ensure(): void
{
    static $done = false;
    if ($done) { return; }
    db()->query("CREATE TABLE IF NOT EXISTS admin_saved_views (
        id INT AUTO_INCREMENT PRIMARY KEY,
        user_id CHAR(36) NOT NULL,
        page VARCHAR(32) NOT NULL,
        name VARCHAR(80) NOT NULL,
        query TEXT NOT NULL,
        created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        KEY idx_sv_user (user_id, page)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci");
    $done = true;
}
saved_views_ensure();

/** ফেজ ১: status-মানের বাংলা লেবেল (on/off + ভবিষ্যতের মান)। */
function stu_status_label(string $s): string
{
    switch ($s) {
        case 'active':      return 'সক্রিয়';
        case 'inactive':    return 'নিষ্ক্রিয়';
        case 'left':        return 'চলে গেছে';
        case 'graduated':   return 'তাকমিল';
        case 'transferred': return 'স্থানান্তরিত';
        case 'suspended':   return 'বহিষ্কৃত';
        default:            return $s;
    }
}

/* ------------------------------------------------------------- ফিল্টার ---- */
$q      = trim((string)($_GET['q'] ?? ''));
$class  = trim((string)($_GET['class'] ?? ''));
$level  = trim((string)($_GET['level'] ?? ''));
$father = trim((string)($_GET['father'] ?? ''));
$dist   = trim((string)($_GET['dist'] ?? ''));
$thana  = trim((string)($_GET['ps'] ?? ''));
$docStat = (string)($_GET['docs'] ?? '');
$missingKey = (string)($_GET['missing'] ?? '');
$quick  = (string)($_GET['quick'] ?? '');
// ফেজ ১: ছাত্র-স্ট্যাটাস ফিল্টার (অন/অফ)
$statusF = (string)($_GET['status'] ?? '');
if (!in_array($statusF, ['', 'active', 'inactive', 'left', 'graduated',
                         'transferred', 'suspended'], true)) {
    $statusF = '';
}
$perOk  = [25, 50, 100, 200];
$inPer  = (int)($_GET['per'] ?? 50);
$per    = in_array($inPer, $perOk, true) ? $inPer : 50;
$page   = max(1, (int)($_GET['page'] ?? 1));

$MISSING = [
    'class'   => ['ক্লাস',       "class_name = '' OR class_name IS NULL"],
    'father'  => ['পিতার নাম',  "father_name = '' OR father_name IS NULL"],
    'mother'  => ['মাতার নাম',  "mother_name = '' OR mother_name IS NULL"],
    'mobile'  => ['মোবাইল',     "guardian_mobile = '' OR guardian_mobile IS NULL"],
    'birth'   => ['জন্ম তারিখ',  "birth_date = '' OR birth_date IS NULL"],
    'addr'    => ['ঠিকানা',      "address_vill = '' OR address_vill IS NULL"],
    'en'      => ['ইংরেজি নাম', "stu_name_en = '' OR stu_name_en IS NULL"],
    'ar'      => ['আরবি নাম',   "stu_name_ar = '' OR stu_name_ar IS NULL"],
    'result'  => ['ফলাফল',      "avg_num_final = '' OR avg_num_final IS NULL"],
    'photo'   => ['ছবি তোলা বাকি', 'is_captured = 0'],
    'doc'     => ['ডক আংশিক/নেই', 'total_docs < 3'],
];

if (!in_array($quick, ['', 'photo', 'docs3', 'docs0', 'mobile', 'edited', 'off'], true)) {
    $quick = '';
}
if ($quick === 'off') { $statusF = 'inactive'; }
if (!in_array($docStat, ['', 'done', 'partial', 'none', 'edited'], true)) { $docStat = ''; }
if ($quick === 'photo')  { $missingKey = 'photo'; }
if ($quick === 'mobile') { $missingKey = 'mobile'; }
if ($quick === 'docs3')  { $docStat = 'done'; }
if ($quick === 'docs0')  { $docStat = 'none'; }
if ($quick === 'edited') { $docStat = 'edited'; }
if ($missingKey !== '1' && !isset($MISSING[$missingKey])) { $missingKey = ''; }

$where  = ['deleted_at IS NULL'];
$params = [];
$types  = '';
if ($class !== '') {
    $where[] = 'class_name = ?';
    $params[] = $class;
    $types .= 's';
}
if ($level !== '') {
    $where[] = 'class_level = ?';
    $params[] = $level;
    $types .= 's';
}
if ($q !== '' && mb_strlen($q) <= 64) {
    $where[] = '(dakhila LIKE ? OR stu_name LIKE ? OR stu_name_en LIKE ?'
             . ' OR stu_name_ar LIKE ? OR forik_no LIKE ? OR guardian_mobile LIKE ?'
             . ' OR father_name LIKE ? OR mother_name LIKE ?'
             . ' OR address_vill LIKE ? OR address_dist LIKE ?)';
    $like = '%' . str_replace(['%', '_'], ['\%', '\_'], $q) . '%';
    $types .= str_repeat('s', 10);
    array_push($params, $like, $like, $like, $like, $like, $like, $like, $like, $like, $like);
}
if ($father !== '' && mb_strlen($father) <= 64) {
    $where[] = '(father_name LIKE ? OR father_name_en LIKE ? OR father_name_ar LIKE ?'
             . ' OR mother_name LIKE ? OR mother_name_en LIKE ? OR mother_name_ar LIKE ?)';
    $like = '%' . str_replace(['%', '_'], ['\%', '\_'], $father) . '%';
    $types .= 'ssssss';
    array_push($params, $like, $like, $like, $like, $like, $like);
}
if ($dist !== '') {
    $where[] = 'address_dist = ?';
    $params[] = $dist;
    $types .= 's';
}
if ($thana !== '') {
    $where[] = 'address_ps = ?';
    $params[] = $thana;
    $types .= 's';
}
if ($statusF !== '') {
    $where[] = 'status = ?';
    $params[] = $statusF;
    $types .= 's';
}
if ($docStat === 'done') {
    $where[] = 'total_docs >= 3';
} elseif ($docStat === 'partial') {
    $where[] = '(total_docs > 0 AND total_docs < 3)';
} elseif ($docStat === 'none') {
    $where[] = 'total_docs = 0';
} elseif ($docStat === 'edited') {
    $where[] = 'is_edited = 1';
}
$missingLbl = '';
if ($missingKey === '1') {
    $where[] = 'total_docs < 3';
    $missingLbl = '৩ ডকের কম';
} elseif ($missingKey !== '') {
    $where[] = '(' . $MISSING[$missingKey][1] . ')';
    $missingLbl = $MISSING[$missingKey][0];
}
$w = implode(' AND ', $where);
$filterParams = $params;
$filterTypes = $types;

/* ---------------------------------------------------------------- URL ---- */
$urlParams = function (array $over = []) use ($q, $class, $level, $father, $dist, $thana,
                                              $docStat, $missingKey, $quick, $per,
                                              $statusF): array {
    $p = array_merge([
        'q' => $q, 'class' => $class, 'level' => $level, 'father' => $father,
        'dist' => $dist, 'ps' => $thana, 'docs' => $docStat,
        'missing' => $missingKey, 'quick' => $quick, 'status' => $statusF,
        'per' => $per !== 50 ? $per : '',
    ], $over);
    return array_filter($p, static function ($v) { return $v !== '' && $v !== null; });
};
$qs = function (array $over = []) use ($urlParams): string {
    $p = $urlParams($over);
    return 'students.php' . ($p ? '?' . http_build_query($p) : '');
};
$frag = function (array $over = []) use ($urlParams): string {
    $p = $urlParams($over);
    $p['fragment'] = 'rows';
    return 'students.php?' . http_build_query($p);
};

/* ------------------------------------------------------ বাল্ক অ্যাকশন ---- */
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $act = (string)($_POST['act'] ?? '');
    $scope = ((string)($_POST['scope'] ?? 'selected')) === 'filtered' ? 'filtered' : 'selected';

    // ---- সেভড ভিউ (নাম দেওয়া ফিল্টার-প্রিসেট) ----
    if ($act === 'save_view') {
        $name = trim((string)($_POST['view_name'] ?? ''));
        if ($name === '' || mb_strlen($name) > 60) {
            flash('ভিউ-এর নাম দিন (সর্বোচ্চ ৬০ অক্ষর)', 'err');
            redirect($qs());
        }
        $query = http_build_query($urlParams());
        $st = db()->prepare('INSERT INTO admin_saved_views (user_id, page, name, query)
                             VALUES (?, \'students\', ?, ?)');
        $st->bind_param('sss', $user['id'], $name, $query);
        $st->execute();
        $st->close();
        flash('✓ ভিউ «' . $name . '» সেভ হয়েছে');
        redirect($qs());
    }
    if ($act === 'delete_view') {
        $vid = (int)($_POST['view_id'] ?? 0);
        if ($vid > 0) {
            $st = db()->prepare('DELETE FROM admin_saved_views WHERE id = ? AND user_id = ?');
            $st->bind_param('is', $vid, $user['id']);
            $st->execute();
            $st->close();
            flash('ভিউ মুছে ফেলা হয়েছে');
        }
        redirect($qs());
    }

    // ---- ফেজ ১: ছাত্র অন/অফ স্ট্যাটাস (সারি-ভিত্তিক) ----
    // status ছাড়া `deleted_at` সিঙ্ক-টুম্বস্টোন (ফোন থেকে বাদ) — তাই অন/অফ
    // আলাদা: ছাত্র তালিকায়/রিপোর্টে থাকবে, শুধু নিষ্ক্রিয় দেখানো হবে।
    if ($act === 'status_set') {
        $dkh = trim((string)($_POST['dakhila'] ?? ''));
        $to  = (string)($_POST['to'] ?? '');
        $allowed = ['active', 'inactive', 'left', 'graduated',
                    'transferred', 'suspended'];
        if ($dkh === '' || strlen($dkh) > 64 || !in_array($to, $allowed, true)) {
            flash('স্ট্যাটাস বদলানো যায়নি (ভুল অনুরোধ)', 'err');
            redirect($qs());
        }
        $st = db()->prepare('SELECT status FROM students
                              WHERE dakhila = ? AND deleted_at IS NULL LIMIT 1');
        $st->bind_param('s', $dkh);
        $st->execute();
        $old = $st->get_result()->fetch_assoc();
        $st->close();
        if (!$old) {
            flash('ছাত্র পাওয়া যায়নি: ' . $dkh, 'err');
            redirect($qs());
        }
        $oldStatus = (string)($old['status'] ?? 'active');
        if ($oldStatus !== $to) {
            $up = db()->prepare(
                'UPDATE students SET status = ?, status_date = CURDATE(),
                        updated_at = NOW()
                  WHERE dakhila = ? AND deleted_at IS NULL');
            $up->bind_param('ss', $to, $dkh);
            $up->execute();
            $up->close();
            if (function_exists('audit_add')) {
                audit_add($dkh, 'status', 'status', $oldStatus, $to);
            }
        }
        flash('✓ ' . $dkh . ' — স্ট্যাটাস: ' . stu_status_label($to));
        redirect($qs(['page' => $page > 1 ? $page : '']));
    }

    $ids = [];
    if ($scope === 'selected') {
        foreach ((array)($_POST['ids'] ?? []) as $v) {
            $v = trim((string)$v);
            if ($v !== '' && strlen($v) <= 64) { $ids[$v] = true; }
        }
        $ids = array_keys($ids);
        if (!$ids) {
            flash('কোনো ছাত্র নির্বাচন করা হয়নি', 'err');
            redirect($qs());
        }
        if (count($ids) > 5000) { $ids = array_slice($ids, 0, 5000); }
        $ph = implode(',', array_fill(0, count($ids), '?'));
        $targetWhere = "deleted_at IS NULL AND dakhila IN ($ph)";
        $targetParams = $ids;
        $targetTypes = str_repeat('s', count($ids));
    } else {
        $targetWhere = $w;
        $targetParams = $filterParams;
        $targetTypes = $filterTypes;
    }

    if ($act === 'bulk_class') {
        $tc = trim((string)($_POST['target_class'] ?? ''));
        $tf = (string)($_POST['target_forik'] ?? '__keep__');
        if ($tc === '') {
            flash('লক্ষ্য শ্রেণি বাছুন', 'err');
            redirect($qs());
        }
        $st = db()->prepare("SELECT class_level FROM students
                              WHERE class_name = ? AND class_level <> '' LIMIT 1");
        $st->bind_param('s', $tc);
        $st->execute();
        $lvl = (string)($st->get_result()->fetch_assoc()['class_level'] ?? '');
        $st->close();
        if ($lvl === '') {
            flash('লক্ষ্য শ্রেণির লেভেল পাওয়া যায়নি', 'err');
            redirect($qs());
        }
        $sets = 'class_name = ?, class_level = ?, is_edited = 1, updated_at = NOW()';
        $setParams = [$tc, $lvl];
        $setTypes = 'ss';
        if ($tf !== '__keep__') {
            $sets .= ', forik_no = ?';
            $setParams[] = $tf;
            $setTypes .= 's';
        }
        $sql = "UPDATE students SET $sets WHERE $targetWhere";
        $all = array_merge($setParams, $targetParams);
        audit_bulk_class($targetWhere, $targetParams, $targetTypes, $tc, $lvl);
        $stmt = db()->prepare($sql);
        $stmt->bind_param($setTypes . $targetTypes, ...$all);
        $stmt->execute();
        $n = $stmt->affected_rows;
        $stmt->close();
        flash("✓ $n জনের শ্রেণি «$tc»-এ পরিবর্তন হয়েছে"
              . ($tf !== '__keep__' ? ' (ফরিক ' . ($tf === '' ? 'খালি' : $tf) . ')' : ''));
        redirect($qs());
    }

    if ($act === 'bulk_verify' || $act === 'bulk_unverify') {
        $ver = $act === 'bulk_verify' ? 1 : 0;
        $sql = "UPDATE documents SET is_verified = ?, verified_by = ?, updated_at = NOW()
                 WHERE deleted_at IS NULL AND dakhila IN
                       (SELECT dakhila FROM students WHERE $targetWhere)";
        $all = array_merge([$ver, (string)$user['id']], $targetParams);
        $stmt = db()->prepare($sql);
        $stmt->bind_param('is' . $targetTypes, ...$all);
        $stmt->execute();
        $n = $stmt->affected_rows;
        $stmt->close();
        flash('✓ ' . $n . ' টি ডক-সারি ' . ($ver ? 'যাচাইকৃত' : 'অযাচাইকৃত') . ' করা হয়েছে');
        redirect($qs());
    }

    if ($act === 'bulk_recount') {
        $stmt = db()->prepare("SELECT dakhila FROM students WHERE $targetWhere");
        if ($targetParams) { $stmt->bind_param($targetTypes, ...$targetParams); }
        $stmt->execute();
        $ds = [];
        foreach ($stmt->get_result()->fetch_all(MYSQLI_ASSOC) as $r) {
            $ds[] = (string)$r['dakhila'];
        }
        $stmt->close();
        if (count($ds) > 5000) { $ds = array_slice($ds, 0, 5000); }
        foreach ($ds as $d) { refresh_student_doc_counts($d); }
        flash('✓ ' . count($ds) . ' জনের ডক-হিসাব রিফ্রেশ হয়েছে (ছবি/ডক-সংখ্যা)');
        redirect($qs());
    }

    /* নির্বাচিত (বা সব ফিল্টার) ছাত্রদের CSV — সরাসরি ডাউনলোড */
    if ($act === 'bulk_csv') {
        $st = db()->prepare(
            "SELECT dakhila, stu_name, stu_name_en, class_name, class_level, forik_no,
                    father_name, mother_name, guardian_mobile, address_vill, address_po,
                    address_ps, address_dist, is_captured, total_docs, is_edited,
                    status, updated_at
               FROM students WHERE $targetWhere
              ORDER BY (class_level IS NULL OR class_level = ''), CAST(class_level AS UNSIGNED),
                       class_name, CAST(forik_no AS UNSIGNED), forik_no,
                       CAST(dakhila AS UNSIGNED), dakhila");
        if ($targetParams) { $st->bind_param($targetTypes, ...$targetParams); }
        $st->execute();
        $list = $st->get_result()->fetch_all(MYSQLI_ASSOC);
        $st->close();

        $docMap = [];
        if ($list) {
            $dq = db()->prepare(
                "SELECT dakhila, doc_type, is_verified FROM documents
                  WHERE deleted_at IS NULL AND dakhila IN
                        (SELECT dakhila FROM students WHERE $targetWhere)");
            if ($targetParams) { $dq->bind_param($targetTypes, ...$targetParams); }
            $dq->execute();
            foreach ($dq->get_result()->fetch_all(MYSQLI_ASSOC) as $row) {
                $docMap[(string)$row['dakhila']][(string)$row['doc_type']] = $row;
            }
            $dq->close();
        }

        $filename = 'students_' . ($scope === 'filtered' ? 'filtered' : 'selected')
                  . '_' . date('Ymd-His') . '.csv';
        header('Content-Type: text/csv; charset=utf-8');
        header('Content-Disposition: attachment; filename="' . $filename . '"');
        header('Cache-Control: no-store');
        header('X-Content-Type-Options: nosniff');
        $out = fopen('php://output', 'w');
        fwrite($out, "\xEF\xBB\xBF");
        fputcsv($out, ['ক্রম', 'দাখিলা', 'নাম', 'নাম (English)', 'ক্লাস', 'লেভেল', 'ফরিক',
                       'স্ট্যাটাস',
                       'পিতা', 'মাতা', 'মোবাইল', 'গ্রাম', 'ডাকঘর', 'থানা', 'জেলা',
                       'ছবি', 'PHOTO', 'BIRTH', 'FORM', 'মোট ডক', 'সম্পাদিত', 'আপডেট']);
        $i = 0;
        foreach ($list as $r) {
            $i++;
            $d = (string)$r['dakhila'];
            $docCol = static function (string $type) use ($docMap, $d): string {
                $x = $docMap[$d][$type] ?? null;
                if ($x === null) { return 'নেই'; }
                return ((int)$x['is_verified'] === 1) ? 'যাচাইকৃত' : 'যাচাই বাকি';
            };
            fputcsv($out, [
                $i,
                csv_safe($d),
                csv_safe((string)$r['stu_name']),
                csv_safe((string)($r['stu_name_en'] ?? '')),
                csv_safe((string)$r['class_name']),
                csv_safe((string)($r['class_level'] ?? '')),
                csv_safe((string)($r['forik_no'] ?? '')),
                stu_status_label((string)($r['status'] ?? 'active')),
                csv_safe((string)$r['father_name']),
                csv_safe((string)($r['mother_name'] ?? '')),
                csv_safe((string)($r['guardian_mobile'] ?? '')),
                csv_safe((string)($r['address_vill'] ?? '')),
                csv_safe((string)($r['address_po'] ?? '')),
                csv_safe((string)($r['address_ps'] ?? '')),
                csv_safe((string)($r['address_dist'] ?? '')),
                ((int)$r['is_captured'] === 1) ? 'হ্যাঁ' : 'না',
                $docCol('PHOTO'), $docCol('BIRTH'), $docCol('FORM'),
                (int)$r['total_docs'],
                ((int)$r['is_edited'] === 1) ? 'হ্যাঁ' : 'না',
                csv_safe((string)$r['updated_at']),
            ]);
        }
        fclose($out);
        exit;
    }

    flash('অজানা বাল্ক-অ্যাকশন', 'err');
    redirect($qs());
}

/* ---------------------------------------------------------------- ডেটা ---- */
$stmt = db()->prepare("SELECT COUNT(*) AS c FROM students WHERE $w");
if ($filterParams) { $stmt->bind_param($filterTypes, ...$filterParams); }
$stmt->execute();
$total = (int)$stmt->get_result()->fetch_assoc()['c'];
$stmt->close();

$pages = max(1, (int)ceil($total / $per));
$page = min($page, $pages);
$offset = ($page - 1) * $per;

$stmt = db()->prepare(
    "SELECT dakhila, stu_name, stu_name_en, father_name, class_name, class_level,
            forik_no, guardian_mobile, is_captured, total_docs, is_edited, updated_at,
            status, status_date,
            ROW_NUMBER() OVER (
              ORDER BY (class_level IS NULL OR class_level = ''), CAST(class_level AS UNSIGNED),
                       class_name, CAST(forik_no AS UNSIGNED), forik_no,
                       CAST(dakhila AS UNSIGNED), dakhila
            ) AS sl
       FROM students WHERE $w
      ORDER BY (class_level IS NULL OR class_level = ''), CAST(class_level AS UNSIGNED),
               class_name, CAST(forik_no AS UNSIGNED), forik_no,
               CAST(dakhila AS UNSIGNED), dakhila
      LIMIT $per OFFSET $offset");
if ($filterParams) { $stmt->bind_param($filterTypes, ...$filterParams); }
$stmt->execute();
$rows = $stmt->get_result()->fetch_all(MYSQLI_ASSOC);
$stmt->close();

/** প্রতি-লেভেল মোট (সেপারেটর-হেডারের জন্য)। */
$lvlCounts = [];
$stmt = db()->prepare("SELECT class_level AS l, COUNT(*) AS n FROM students
                        WHERE $w GROUP BY class_level");
if ($filterParams) { $stmt->bind_param($filterTypes, ...$filterParams); }
$stmt->execute();
foreach ($stmt->get_result()->fetch_all(MYSQLI_ASSOC) as $r) {
    $lvlCounts[(string)$r['l']] = (int)$r['n'];
}
$stmt->close();

/** এই পেজের ছাত্রদের ডক-অবস্থা। */
$docMap = [];
if ($rows) {
    $keys = [];
    foreach ($rows as $r) {
        $keys[] = "'" . db()->real_escape_string((string)$r['dakhila']) . "'";
    }
    $rs = db()->query(
        'SELECT dakhila, doc_type, is_verified, deleted_at FROM documents
          WHERE dakhila IN (' . implode(',', $keys) . ')');
    while ($d = $rs->fetch_assoc()) {
        $docMap[(string)$d['dakhila']][(string)$d['doc_type']] = $d;
    }
}

/** ডক-ব্যাজ: আছে/যাচাই/deleted। */
function doc_badge(array $docMap, string $dakhila, string $type): string
{
    $d = $docMap[$dakhila][$type] ?? null;
    if ($d === null) {
        return '<span class="badge b-no" title="নেই">—</span>';
    }
    if ($d['deleted_at'] !== null) {
        return '<span class="badge b-mut" title="মুছে ফেলা হয়েছে">✕</span>';
    }
    return ((int)$d['is_verified'] === 1)
        ? '<span class="badge b-ok" title="আছে ও যাচাইকৃত">✓</span>'
        : '<span class="badge b-wait" title="আছে, যাচাই বাকি">●</span>';
}

/* ------------------------------------------------------------ রেন্ডার ---- */
function students_render_results(array $rows, array $docMap, array $lvlCounts,
                                 int $page, int $pages, int $per, int $total,
                                 callable $qs, callable $frag): string
{
    ob_start();
    if (!$rows) {
        echo '<div class="s-empty"><span class="big">🔍</span>'
           . '<b>এই ফিল্টারে কোনো ছাত্র পাওয়া যায়নি</b>'
           . '<p>ফিল্টার বদলান, নয়তো অ্যাপে <b>এখন সিঙ্ক করুন</b> চাপুন।</p>'
           . '<a class="btn" href="students.php">ফিল্টার রিসেট</a></div>';
        return (string)ob_get_clean();
    }
    echo '<div class="twrap"><table class="s-table"><thead><tr>'
       . '<th class="chkcol"><input type="checkbox" id="sChkAll" aria-label="এই পাতার সব নির্বাচন"></th>'
       . '<th class="slcol">ক্রম</th><th>দাখিলা</th><th>নাম</th><th data-col="father">পিতার নাম</th>'
       . '<th data-col="cls">ক্লাস / লেভেল</th><th data-col="forik">ফরিক</th>'
       . '<th data-col="docs">ডক (PHOTO/BIRTH/FORM)</th>'
       . '<th data-col="mobile">মোবাইল</th><th data-col="updated">আপডেট</th><th></th></tr></thead><tbody>';
    $lvlNow = null;
    foreach ($rows as $r) {
        $d = (string)$r['dakhila'];
        $lvl = (string)($r['class_level'] ?? '');
        $stv = (string)($r['status'] ?? 'active');
        if ($stv === '') { $stv = 'active'; }
        if ($lvl !== $lvlNow) {
            $lvlNow = $lvl;
            $lbl = $lvl !== '' ? 'লেভেল ' . h($lvl) : 'লেভেল নেই';
            $cnt = (int)($lvlCounts[$lvl] ?? 0);
            echo '<tr class="s-lvlsep"><td colspan="11"><span>' . $lbl . '</span>'
               . '<small>' . h((string)$r['class_name']) . ' · ' . $cnt . ' জন</small></td></tr>';
        }
        ?>
        <tr class="s-rowlink" data-dakhila="<?= h($d) ?>" title="ক্লিক করে দ্রুত প্রোফাইল দেখুন">
          <td class="chkcol"><input type="checkbox" class="s-chk" name="ids[]"
              value="<?= h($d) ?>" form="sBulkForm" aria-label="<?= h((string)$r['stu_name']) ?> নির্বাচন"></td>
          <td class="slcol" title="ধারাবাহিক ক্রম"><?= (int)$r['sl'] ?></td>
          <td><b><?= h($d) ?></b><?= ((int)$r['is_edited'] === 1) ? ' <span class="badge b-mut">সম্পাদিত</span>' : '' ?></td>
          <td><a href="student.php?dakhila=<?= urlencode($d) ?>"><?= h((string)$r['stu_name']) ?></a>
            <?php if ($stv !== 'active'): ?>
              <span class="badge b-no" title="<?= h(stu_status_label($stv)) ?><?php
                if ((string)($r['status_date'] ?? '') !== ''): ?> · <?= h(dt((string)$r['status_date'])) ?><?php endif; ?>"><?= h(stu_status_label($stv)) ?></span>
            <?php endif; ?>
            <?php if ((string)($r['stu_name_en'] ?? '') !== ''): ?>
              <div class="muted" style="font-size:11px"><?= h((string)$r['stu_name_en']) ?></div>
            <?php endif; ?></td>
          <td data-col="father"><?= h((string)$r['father_name']) ?: '<span class="muted">—</span>' ?></td>
          <td data-col="cls"><?= h((string)$r['class_name']) ?><?php if ($lvl !== ''): ?>
                <span class="lvlbadge">লেভেল <?= h($lvl) ?></span><?php endif; ?></td>
          <td data-col="forik"><?= h((string)$r['forik_no']) ?></td>
          <td data-col="docs"><?= doc_badge($docMap, $d, 'PHOTO') ?> <?= doc_badge($docMap, $d, 'BIRTH') ?> <?= doc_badge($docMap, $d, 'FORM') ?>
              <span class="muted"><?= (int)$r['total_docs'] ?>/3</span></td>
          <td data-col="mobile"><?php if ((string)$r['guardian_mobile'] !== ''): ?>
                <a href="tel:<?= h(preg_replace('/\D+/', '', (string)$r['guardian_mobile'])) ?>"><?= h((string)$r['guardian_mobile']) ?></a>
              <?php else: ?>—<?php endif; ?></td>
          <td data-col="updated" class="muted" style="font-size:12px"><?= dt((string)$r['updated_at']) ?></td>
          <td style="white-space:nowrap">
            <button type="button" class="btn ghost tiny s-quick" data-dakhila="<?= h($d) ?>">দ্রুত</button>
            <a class="btn ghost tiny" href="student.php?dakhila=<?= urlencode($d) ?>">বিস্তারিত</a>
            <form method="post" action="<?= h($qs(['page' => $page > 1 ? $page : ''])) ?>"
                  style="display:inline" data-stu-status>
              <?= csrf_field() ?>
              <input type="hidden" name="act" value="status_set">
              <input type="hidden" name="dakhila" value="<?= h($d) ?>">
              <input type="hidden" name="to" value="<?= $stv === 'active' ? 'inactive' : 'active' ?>">
              <button class="btn ghost tiny" type="submit"
                      title="<?= $stv === 'active' ? 'তালিকা/হাজিরা থেকে নিষ্ক্রিয় করুন (মুছবে না)' : 'আবার সক্রিয় করুন' ?>"><?= $stv === 'active' ? 'অফ' : 'অন' ?></button>
            </form>
          </td>
        </tr>
        <?php
    }
    echo '</tbody></table></div>';

    if ($pages > 1) {
        echo '<div class="pager s-pager">';
        if ($page > 1) {
            echo '<a href="' . h($qs(['page' => $page - 1])) . '" data-frag="'
               . h($frag(['page' => $page - 1])) . '">← আগের</a>';
        }
        $from = max(1, $page - 4);
        $to = min($pages, $page + 4);
        if ($from > 1) { echo '<span class="muted">…</span>'; }
        for ($p = $from; $p <= $to; $p++) {
            echo '<a' . ($p === $page ? ' class="on" aria-current="page"' : '')
               . ' href="' . h($qs(['page' => $p])) . '" data-frag="' . h($frag(['page' => $p])) . '">'
               . $p . '</a>';
        }
        if ($to < $pages) { echo '<span class="muted">…</span>'; }
        if ($page < $pages) {
            echo '<a href="' . h($qs(['page' => $page + 1])) . '" data-frag="'
               . h($frag(['page' => $page + 1])) . '">পরের →</a>';
        }
        echo '<span class="muted" style="font-size:12px">পাতা ' . $page . '/' . $pages
           . ' · এই পাতায় ' . count($rows) . ' জন</span></div>';
    }
    return (string)ob_get_clean();
}

/* ------------------------------------------------------- ফ্র্যাগমেন্ট ---- */
if ((string)($_GET['fragment'] ?? '') === 'rows') {
    header('Content-Type: text/html; charset=utf-8');
    header('Cache-Control: no-store');
    header('X-Robots-Tag: noindex');
    echo students_render_results($rows, $docMap, $lvlCounts, $page, $pages, $per, $total, $qs, $frag);
    echo '<!--META:' . json_encode(['total' => $total, 'page' => $page, 'pages' => $pages,
        'shown' => count($rows)], JSON_UNESCAPED_UNICODE) . '-->';
    exit;
}
if ((string)($_GET['fragment'] ?? '') === 'dakhilas') {
    $st = db()->prepare("SELECT dakhila FROM students WHERE $w
                          ORDER BY (class_level IS NULL OR class_level = ''), CAST(class_level AS UNSIGNED),
                                   class_name, CAST(forik_no AS UNSIGNED), forik_no,
                                   CAST(dakhila AS UNSIGNED), dakhila");
    if ($filterParams) { $st->bind_param($filterTypes, ...$filterParams); }
    $st->execute();
    $out = [];
    foreach ($st->get_result()->fetch_all(MYSQLI_ASSOC) as $r) {
        $out[] = (string)$r['dakhila'];
    }
    header('Content-Type: text/plain; charset=utf-8');
    header('Cache-Control: no-store');
    header('X-Robots-Tag: noindex');
    echo implode("\n", $out);
    exit;
}

/* ------------------------------------------------------- দ্রুত-প্রোফাইল ---- */
if ((string)($_GET['fragment'] ?? '') === 'profile') {
    header('Content-Type: text/html; charset=utf-8');
    header('Cache-Control: no-store');
    header('X-Robots-Tag: noindex');
    $dakhila = trim((string)($_GET['dakhila'] ?? ''));
    if ($dakhila === '' || mb_strlen($dakhila) > 64) {
        echo '<div class="sp-empty">দাখিলা সঠিক নয়।</div>';
        exit;
    }
    $st = db()->prepare('SELECT * FROM students WHERE dakhila = ? LIMIT 1');
    $st->bind_param('s', $dakhila);
    $st->execute();
    $s = $st->get_result()->fetch_assoc();
    $st->close();
    if (!$s) {
        echo '<div class="sp-empty">দাখিলা <b>' . h($dakhila) . '</b> পাওয়া যায়নি।</div>';
        exit;
    }
    $st = db()->prepare(
        "SELECT doc_type, storage_path, mime_type, file_size, is_verified, captured_at, deleted_at
           FROM documents WHERE dakhila = ? ORDER BY FIELD(doc_type, 'PHOTO', 'BIRTH', 'FORM')");
    $st->bind_param('s', $dakhila);
    $st->execute();
    $docs = [];
    foreach ($st->get_result()->fetch_all(MYSQLI_ASSOC) as $drow) {
        $docs[(string)$drow['doc_type']] = $drow;
    }
    $st->close();

    $photo = $docs['PHOTO'] ?? null;
    $hasPhoto = $photo && $photo['deleted_at'] === null && (string)$photo['storage_path'] !== ''
             && strpos((string)$photo['mime_type'], 'image/') === 0
             && upload_abs_path((string)$photo['storage_path']) !== null;
    $name = trim((string)($s['stu_name'] ?? '')) !== '' ? (string)$s['stu_name'] : 'নাম নেই';
    $initial = mb_substr($name, 0, 1);
    $mob = trim((string)($s['guardian_mobile'] ?? ''));
    $digits = preg_replace('/\D+/', '', $mob) ?? '';
    $wa = $digits;
    if ($wa !== '' && strncmp($wa, '0', 1) === 0) { $wa = '880' . substr($wa, 1); }
    elseif ($wa !== '' && strncmp($wa, '880', 3) !== 0) { $wa = '880' . $wa; }
    $addr = array_values(array_filter([
        trim((string)($s['address_vill'] ?? '')),
        trim((string)($s['address_po'] ?? '')),
        trim((string)($s['address_ps'] ?? '')),
        trim((string)($s['address_dist'] ?? '')),
    ], static function ($v) { return $v !== ''; }));
    $val = static function ($v): string {
        $v = trim((string)$v);
        return $v !== '' ? h($v) : '<span class="muted">—</span>';
    };
    ?>
    <div class="sp-top">
      <div class="sp-photo">
        <?php if ($hasPhoto): ?>
          <img src="<?= h('file.php?dakhila=' . urlencode($dakhila) . '&type=PHOTO') ?>" alt="<?= h($name) ?>" loading="lazy">
        <?php else: ?><span><?= h($initial) ?></span><?php endif; ?>
      </div>
      <div class="sp-id">
        <h3><?= h($name) ?></h3>
        <?php if (trim((string)($s['stu_name_en'] ?? '')) !== ''): ?>
          <div class="sp-sub"><?= h((string)$s['stu_name_en']) ?></div>
        <?php endif; ?>
        <div class="sp-sub">দাখিলা <b><?= h($dakhila) ?></b>
          · <?= h((string)$s['class_name']) ?>
          <?php if ((string)($s['class_level'] ?? '') !== ''): ?> · লেভেল <?= h((string)$s['class_level']) ?><?php endif; ?>
          <?php if ((string)($s['forik_no'] ?? '') !== ''): ?> · ফরিক <?= h((string)$s['forik_no']) ?><?php endif; ?>
        </div>
      </div>
    </div>

    <div class="sp-docs">
      <?php foreach (['PHOTO' => '📷 ছবি', 'BIRTH' => '📜 জন্মসনদ', 'FORM' => '📝 ফরম'] as $t => $lbl):
          $dd = $docs[$t] ?? null;
          if (!$dd || $dd['deleted_at'] !== null): ?>
            <span class="badge b-mut"><?= h($lbl) ?> নেই</span>
          <?php elseif ((int)$dd['is_verified'] === 1): ?>
            <span class="badge b-ok"><?= h($lbl) ?> ✓</span>
          <?php else: ?>
            <span class="badge b-wait"><?= h($lbl) ?> ●</span>
          <?php endif; ?>
      <?php endforeach; ?>
      <span class="badge b-mut">মোট <?= (int)($s['total_docs'] ?? 0) ?>/৩</span>
    </div>

    <dl class="sp-kv">
      <dt>পিতা</dt><dd><?= $val($s['father_name'] ?? '') ?></dd>
      <dt>মাতা</dt><dd><?= $val($s['mother_name'] ?? '') ?></dd>
      <dt>মোবাইল</dt><dd><?= $val($mob) ?></dd>
      <dt>ঠিকানা</dt><dd><?= $addr ? implode(' · ', array_map('h', $addr)) : '<span class="muted">—</span>' ?></dd>
      <dt>জন্ম তারিখ</dt><dd><?= $val($s['birth_date'] ?? '') ?></dd>
      <dt>ফলাফল</dt><dd><?= $val($s['avg_num_final'] ?? '') ?></dd>
      <dt>সর্বশেষ আপডেট</dt><dd><?= h(dt((string)($s['updated_at'] ?? ''))) ?></dd>
    </dl>

    <div class="sp-actions">
      <a class="btn tiny" href="student.php?dakhila=<?= urlencode($dakhila) ?>">সম্পূর্ণ পাতা</a>
      <?php if ($digits !== ''): ?>
        <a class="btn tiny ghost" href="tel:<?= h($digits) ?>">📞 কল</a>
      <?php endif; ?>
      <?php if (strlen($wa) >= 10): ?>
        <a class="btn tiny ghost" href="https://wa.me/<?= h($wa) ?>" target="_blank" rel="noopener">WhatsApp</a>
      <?php endif; ?>
      <a class="btn tiny ghost" href="docs_browser.php?p=<?= urlencode('docs/' . $dakhila) ?>">📁 ফোল্ডার</a>
    </div>
    <?php
    exit;
}

/* ----------------------------------------------------------- সামগ্রিক ---- */
$sum = db()->query("SELECT COUNT(*) total,
        SUM(is_captured = 1) captured,
        SUM(total_docs >= 3) docs3,
        SUM(total_docs = 0) docs0,
        SUM(guardian_mobile = '' OR guardian_mobile IS NULL) nomob,
        COUNT(DISTINCT class_name) classes,
        COUNT(DISTINCT class_level) levels
    FROM students WHERE deleted_at IS NULL")->fetch_assoc();
$sumTotal = (int)($sum['total'] ?? 0);
$sumCaptured = (int)($sum['captured'] ?? 0);
$sumDocs3 = (int)($sum['docs3'] ?? 0);
$sumDocs0 = (int)($sum['docs0'] ?? 0);
$sumNomob = (int)($sum['nomob'] ?? 0);
$sumClasses = (int)($sum['classes'] ?? 0);
$sumLevels = (int)($sum['levels'] ?? 0);
$pctCap = $sumTotal ? (int)round($sumCaptured * 100 / $sumTotal) : 0;
$pctDoc = $sumTotal ? (int)round($sumDocs3 * 100 / $sumTotal) : 0;

$classes = db()->query(
    "SELECT class_name, class_level, COUNT(*) n FROM students
      WHERE deleted_at IS NULL AND class_name IS NOT NULL AND class_name <> ''
      GROUP BY class_name, class_level
      ORDER BY CAST(class_level AS UNSIGNED), class_name")->fetch_all(MYSQLI_ASSOC);
$levels = db()->query(
    "SELECT class_level, COUNT(*) n FROM students
      WHERE deleted_at IS NULL AND class_level IS NOT NULL AND class_level <> ''
      GROUP BY class_level ORDER BY CAST(class_level AS UNSIGNED)")->fetch_all(MYSQLI_ASSOC);
$forikList = db()->query(
    "SELECT DISTINCT forik_no FROM students
      WHERE deleted_at IS NULL AND forik_no IS NOT NULL AND forik_no <> ''
      ORDER BY CAST(forik_no AS UNSIGNED), forik_no")->fetch_all(MYSQLI_ASSOC);

$savedViews = [];
$st = db()->prepare("SELECT id, name, query FROM admin_saved_views
                      WHERE user_id = ? AND page = 'students' ORDER BY name, id");
$st->bind_param('s', $user['id']);
$st->execute();
$savedViews = $st->get_result()->fetch_all(MYSQLI_ASSOC);
$st->close();

$geoRows = db()->query(
    "SELECT address_dist AS d, address_ps AS p, COUNT(*) AS c
       FROM students
      WHERE deleted_at IS NULL AND address_dist <> '' AND address_ps <> ''
      GROUP BY address_dist, address_ps
      ORDER BY address_dist, c DESC, address_ps")->fetch_all(MYSQLI_ASSOC);
$distCounts = [];
$thanaByDist = [];
foreach ($geoRows as $g) {
    $d = trim((string)$g['d']);
    $p = trim((string)$g['p']);
    if ($d === '' || $p === '') { continue; }
    $c = (int)$g['c'];
    $distCounts[$d] = ($distCounts[$d] ?? 0) + $c;
    $thanaByDist[$d][$p] = ($thanaByDist[$d][$p] ?? 0) + $c;
}
arsort($distCounts);
$shownThanas = ($dist !== '' && isset($thanaByDist[$dist])) ? [$dist => $thanaByDist[$dist]] : $thanaByDist;

$exportQs = http_build_query(array_filter([
    'class' => $class, 'level' => $level, 'missing' => $missingKey,
    'docs' => $docStat, 'q' => $q, 'father' => $father, 'dist' => $dist, 'ps' => $thana,
    'format' => 'csv',
]));

layout_header('ছাত্র-তালিকা', $user);
?>
<style>
.s-hero{display:flex;flex-wrap:wrap;gap:12px 18px;align-items:center;justify-content:space-between;
  background:linear-gradient(135deg,#0e3b36 0%,#00695c 65%,#0f5a50 100%);color:#fff;
  border-radius:16px;padding:16px 18px;margin:2px 0 14px;box-shadow:0 12px 26px rgba(0,70,62,.18)}
.s-kicker{display:inline-flex;align-items:center;gap:6px;font-size:12px;background:rgba(255,255,255,.16);
  padding:3px 9px;border-radius:999px;margin:0 0 7px}
.s-hero p{margin:0;font-size:13px;line-height:1.65;color:#dcf1ed;max-width:640px}
.s-actions{display:flex;flex-wrap:wrap;gap:6px;align-items:center}
.s-actions .btn{background:rgba(255,255,255,.14);border-color:rgba(255,255,255,.28);color:#fff}
.s-actions .btn:hover{background:rgba(255,255,255,.24)}
.s-kpis{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:10px;margin:0 0 12px}
.s-kpi{display:block;position:relative;background:var(--card);border:1px solid var(--line);
  border-radius:13px;padding:10px 13px;text-decoration:none;color:inherit;overflow:hidden}
.s-kpi::before{content:"";position:absolute;left:0;top:0;bottom:0;width:3px;background:var(--teal)}
.s-kpi.warn::before{background:#ef9a00}.s-kpi.bad::before{background:#c62828}.s-kpi.ok::before{background:#2e7d32}
.s-kpi .k{display:block;font-size:11.5px;color:var(--mut)}
.s-kpi b{display:block;font-size:22px;line-height:1.25}
.s-kpi small{display:block;font-size:11px;color:var(--mut)}
.s-kbar{display:block;height:6px;border-radius:9px;background:#e7efec;overflow:hidden;margin-top:5px}
.s-kbar i{display:block;height:100%;border-radius:9px;background:linear-gradient(90deg,#26a69a,#66bb6a)}
.s-kbar.warn i{background:linear-gradient(90deg,#f9a825,#ef6c00)}
.s-filterbar{position:sticky;top:6px;z-index:15;display:flex;flex-wrap:wrap;gap:7px;align-items:center;
  background:var(--card);border:1px solid var(--line);border-radius:13px;padding:9px 11px;
  margin:0 0 8px;box-shadow:0 4px 14px rgba(16,32,31,.05)}
.s-filterbar input[type=search]{flex:1 1 200px;min-width:140px}
.s-filterbar input[type=text]{max-width:180px}
.s-filterbar select{max-width:165px;padding:6px 7px;font-size:12.5px}
.s-chips{display:flex;flex-wrap:wrap;gap:6px;align-items:center;margin:0 0 10px}
.s-chip{display:inline-flex;align-items:center;gap:5px;padding:4px 10px;border-radius:999px;
  border:1px solid var(--line);background:#fff;color:#33463f;font-size:12px;text-decoration:none}
.s-chip:hover{border-color:var(--teal)}
.s-chip.on{background:var(--teal);border-color:var(--teal);color:#fff;font-weight:700}
.s-resbar{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;font-size:12.5px;
  color:var(--mut);margin:0 0 8px}
.s-resbar b{color:var(--ink)}
.s-resbar .spacer{flex:1}
.s-pop{position:relative}
.s-pop > summary{list-style:none;cursor:pointer;font-size:12px;padding:4px 9px;
  border:1px solid var(--line);border-radius:999px;background:#fff;color:#33463f;white-space:nowrap}
.s-pop > summary::-webkit-details-marker{display:none}
.s-pop[open] > summary{border-color:var(--teal);color:var(--teal-2)}
.s-pop-body{position:absolute;right:0;top:calc(100% + 6px);z-index:45;background:var(--card);
  border:1px solid var(--line);border-radius:11px;padding:10px;min-width:230px;
  max-width:calc(100vw - 24px);max-height:60vh;overflow:auto;
  box-shadow:0 12px 30px rgba(0,0,0,.16);font-size:12.5px}
.s-view-save{display:flex;gap:5px;margin:0 0 7px}
.s-view-save input{flex:1;min-width:0;padding:5px 7px;font-size:12px}
.s-view-row{display:flex;align-items:center;gap:8px;justify-content:space-between;
  padding:4px 0;border-top:1px dashed var(--line)}
.s-view-row a{text-decoration:none;color:var(--teal-2);overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.s-view-del{border:0;background:transparent;color:var(--err);cursor:pointer;font-size:16px;line-height:1;padding:0 3px}
.s-cols-pop label{display:flex;gap:6px;align-items:center;padding:3px 0;cursor:pointer}
.s-table.compact th,.s-table.compact td{padding:3px 5px;font-size:11.5px}
.s-table.compact .lvlbadge{font-size:9.5px;padding:0 5px}
.twrap{overflow-x:auto;border-radius:10px}
.s-table{min-width:900px}
.s-table thead th{background:#f2f7f5;font-size:12px;white-space:nowrap}
.s-table tbody tr:hover{background:#f7fbfa}
tr.s-rowlink{cursor:pointer}
tr.s-rowlink:focus-within{outline:2px solid var(--teal);outline-offset:-2px}
.slcol{width:44px;text-align:right;color:var(--mut);font-variant-numeric:tabular-nums;
  font-size:12px;padding-right:6px;white-space:nowrap}
.chkcol{width:34px;text-align:center;padding-right:0}
.s-bulk{position:fixed;left:50%;bottom:12px;transform:translateX(-50%);z-index:75;
  display:flex;flex-wrap:wrap;gap:6px;align-items:center;background:var(--card);
  border:1px solid var(--line);border-radius:12px;padding:8px 10px;max-width:96vw;
  box-shadow:0 12px 34px rgba(0,0,0,.22)}
.s-bulk[hidden]{display:none}
.s-bulk .cnt{font-size:13px;white-space:nowrap}
.s-bulk .cnt b{font-size:16px;color:var(--teal-2)}
.s-bulk select{padding:5px 7px;font-size:12.5px;max-width:190px}
.s-bulk .btn{white-space:nowrap}
.s-bulk .all{font-size:12px;display:inline-flex;gap:4px;align-items:center;white-space:nowrap}
td.slcol{font-weight:700;color:#5b6b66}
.lvlbadge{display:inline-block;margin-left:5px;font-size:10.5px;padding:1px 6px;
  border-radius:999px;background:#eef4f2;color:#33463f;border:1px solid var(--line);white-space:nowrap}
tr.s-lvlsep td{background:#e9f3f1;border-top:2px solid #cfe4df;padding:6px 10px;font-size:12.5px}
tr.s-lvlsep span{font-weight:800;color:var(--teal-2)}
tr.s-lvlsep small{color:var(--mut);margin-left:8px}
.s-empty{background:var(--card);border:1px dashed var(--line);border-radius:14px;
  padding:34px 18px;text-align:center;color:var(--mut)}
.s-empty .big{display:block;font-size:30px;margin-bottom:4px}
.s-empty b{color:var(--ink)}
.s-empty p{font-size:13px;margin:6px 0 12px}
.s-toasts{position:fixed;right:16px;bottom:16px;z-index:80;display:grid;gap:8px;max-width:92vw}
.s-toast{background:#10312c;color:#eafff9;padding:10px 13px;border-radius:10px;font-size:13px;
  box-shadow:0 10px 28px rgba(0,0,0,.24)}
.s-toast.err{background:#4a1613}
/* দ্রুত-প্রোফাইল ড্রয়ার */
.s-drawer{position:fixed;inset:0;z-index:90}
.s-drawer[hidden]{display:none}
.s-drawer-bg{position:absolute;inset:0;background:rgba(10,20,18,.45)}
.s-drawer-panel{position:absolute;top:0;right:0;bottom:0;width:min(440px,94vw);background:var(--card);
  padding:18px;overflow:auto;box-shadow:-12px 0 34px rgba(0,0,0,.22);animation:sSlide .18s ease}
@keyframes sSlide{from{transform:translateX(28px);opacity:.6}}
.s-drawer-x{position:absolute;top:8px;right:10px;width:32px;height:32px;border:0;border-radius:50%;
  background:transparent;color:var(--mut);font-size:22px;cursor:pointer}
.s-drawer-x:hover{background:#80808014;color:var(--ink)}
.sp-top{display:flex;gap:12px;align-items:flex-start;margin:2px 0 10px;padding-right:24px}
.sp-photo{width:92px;height:92px;border-radius:14px;overflow:hidden;background:#eef4f2;
  display:grid;place-items:center;font-size:34px;font-weight:800;color:var(--teal-2);flex:0 0 auto}
.sp-photo img{width:100%;height:100%;object-fit:cover}
.sp-id h3{margin:4px 0 3px;font-size:17px;line-height:1.3}
.sp-sub{font-size:12px;color:var(--mut);line-height:1.5}
.sp-docs{display:flex;gap:5px;flex-wrap:wrap;margin:8px 0 10px}
.sp-kv{display:grid;grid-template-columns:96px 1fr;gap:5px 9px;font-size:12.5px;margin:0 0 12px}
.sp-kv dt{color:var(--mut)}
.sp-kv dd{margin:0;word-break:break-word}
.sp-actions{display:flex;gap:6px;flex-wrap:wrap;border-top:1px solid var(--line);padding-top:10px}
.sp-empty{padding:30px 12px;text-align:center;color:var(--mut)}
#sResults{transition:opacity .15s}
#sResults.loading{opacity:.45;pointer-events:none}
.s-kbd{font-family:ui-monospace,Consolas,monospace;font-size:11px;background:#eef4f2;
  border:1px solid var(--line);border-bottom-width:2px;border-radius:5px;padding:0 4px}
@media (max-width:720px){
  .s-filterbar{position:static}
  .s-filterbar select,.s-filterbar input[type=text]{max-width:none;flex:1 1 120px}
  .s-kpi b{font-size:20px}
  .s-table{min-width:760px}
}
@media print{
  .s-filterbar,.s-chips,.s-actions,.s-resbar,.s-hero,.s-kpis,.pager,.s-toasts{display:none!important}
  .twrap{overflow:visible}
  .s-table{min-width:0;font-size:11px}
  .s-table th,.s-table td{padding:4px 5px}
  tr.s-lvlsep td{background:#eee!important}
}
</style>

<section class="s-hero">
  <div>
    <p class="s-kicker">🎓 ছাত্র-তালিকা · ক্লাস-লেভেল ক্রম</p>
    <p>দাখিলা, নাম, পিতা-মাতা, ঠিকানা, ডক-অবস্থা — এক জায়গায়। লাইভ সার্চ,
      কুইক-ফিল্টার, দাখিলা-তালিকা কপি ও এক্সপোর্ট।</p>
  </div>
  <div class="s-actions">
    <a class="btn" href="report.php?<?= h($exportQs) ?>">📥 Excel/CSV</a>
    <button type="button" class="btn" id="sCopyDakhila">📋 দাখিলা কপি</button>
    <button type="button" class="btn" id="sCopyLink">🔗 লিংক কপি</button>
    <button type="button" class="btn" id="sPrint">🖨 প্রিন্ট</button>
  </div>
</section>

<div class="s-kpis">
  <a class="s-kpi" href="students.php">
    <span class="k">মোট ছাত্র</span><b><?= $sumTotal ?></b>
    <small><?= $sumLevels ?> লেভেল · <?= $sumClasses ?> ক্লাস</small>
  </a>
  <a class="s-kpi <?= $pctCap < 80 ? 'warn' : 'ok' ?>"
     title="ছবি বাকি <?= max(0, $sumTotal - $sumCaptured) ?> জন দেখুন"
     href="<?= h($qs(['missing' => 'photo', 'quick' => 'photo', 'docs' => ''])) ?>">
    <span class="k">ছবি তোলা হয়েছে</span><b><?= $pctCap ?>%</b>
    <small><?= $sumCaptured ?>/<?= $sumTotal ?> · বাকি <?= max(0, $sumTotal - $sumCaptured) ?></small>
    <span class="s-kbar <?= $pctCap < 80 ? 'warn' : '' ?>"><i style="width:<?= $pctCap ?>%"></i></span>
  </a>
  <a class="s-kpi <?= $pctDoc < 80 ? 'warn' : 'ok' ?>" href="<?= h($qs(['docs' => 'done', 'quick' => 'docs3', 'missing' => ''])) ?>">
    <span class="k">ডক ৩/৩ সম্পূর্ণ</span><b><?= $pctDoc ?>%</b>
    <small><?= $sumDocs3 ?>/<?= $sumTotal ?> · বাকি <?= max(0, $sumTotal - $sumDocs3) ?></small>
    <span class="s-kbar <?= $pctDoc < 80 ? 'warn' : '' ?>"><i style="width:<?= $pctDoc ?>%"></i></span>
  </a>
  <a class="s-kpi bad" href="<?= h($qs(['docs' => 'none', 'quick' => 'docs0', 'missing' => ''])) ?>">
    <span class="k">কোনো ডক নেই</span><b><?= $sumDocs0 ?></b>
    <small>৩টি ডকের একটিও নেই</small>
  </a>
  <a class="s-kpi <?= $sumNomob > 0 ? 'warn' : 'ok' ?>" href="<?= h($qs(['missing' => 'mobile', 'quick' => 'mobile', 'docs' => ''])) ?>">
    <span class="k">মোবাইল নেই</span><b><?= $sumNomob ?></b>
    <small>অভিভাবকের নম্বর বাকি</small>
  </a>
</div>

<form method="get" class="s-filterbar" id="sFilter" role="search">
  <input type="hidden" name="quick" id="sQuick" value="<?= h($quick) ?>">
  <input type="search" name="q" value="<?= h($q) ?>" placeholder="🔍 দাখিলা / নাম / ফরিক / মোবাইল / ঠিকানা"
         autocomplete="off" aria-label="ছাত্র খুঁজুন">
  <input type="text" name="father" value="<?= h($father) ?>" placeholder="👨 পিতা/মাতার নাম"
         aria-label="পিতা/মাতার নাম">
  <select name="class" aria-label="ক্লাস">
    <option value="">সব ক্লাস</option>
    <?php foreach ($classes as $c): $cn = (string)$c['class_name']; ?>
      <option value="<?= h($cn) ?>"<?= $cn === $class ? ' selected' : '' ?>>
        <?= h($cn) ?> (<?= (int)$c['n'] ?>)</option>
    <?php endforeach; ?>
  </select>
  <select name="status" aria-label="স্ট্যাটাস">
    <option value="">সব স্ট্যাটাস</option>
    <option value="active"<?= $statusF === 'active' ? ' selected' : '' ?>>সক্রিয় (অন)</option>
    <option value="inactive"<?= $statusF === 'inactive' ? ' selected' : '' ?>>নিষ্ক্রিয় (অফ)</option>
  </select>
  <select name="level" aria-label="লেভেল">
    <option value="">সব লেভেল</option>
    <?php foreach ($levels as $l): $ln = (string)$l['class_level']; ?>
      <option value="<?= h($ln) ?>"<?= $ln === $level ? ' selected' : '' ?>>লেভেল <?= h($ln) ?> (<?= (int)$l['n'] ?>)</option>
    <?php endforeach; ?>
  </select>
  <select name="docs" aria-label="ডক-স্ট্যাটাস">
    <option value="">সব ডক</option>
    <option value="done"<?= $docStat === 'done' ? ' selected' : '' ?>>৩/৩ সম্পূর্ণ</option>
    <option value="partial"<?= $docStat === 'partial' ? ' selected' : '' ?>>আংশিক (১-২)</option>
    <option value="none"<?= $docStat === 'none' ? ' selected' : '' ?>>কোনো ডক নেই</option>
    <option value="edited"<?= $docStat === 'edited' ? ' selected' : '' ?>>সম্পাদিত</option>
  </select>
  <select name="missing" aria-label="কী নেই">
    <option value="">সবাই</option>
    <option value="1"<?= $missingKey === '1' ? ' selected' : '' ?>>৩ ডকের কম</option>
    <?php foreach ($MISSING as $k => [$lbl, $cond]): ?>
      <option value="<?= h($k) ?>"<?= $missingKey === $k ? ' selected' : '' ?>><?= h($lbl) ?> নেই</option>
    <?php endforeach; ?>
  </select>
  <select name="dist" aria-label="জেলা">
    <option value="">সব জেলা</option>
    <?php foreach ($distCounts as $dn => $dc): ?>
      <option value="<?= h($dn) ?>"<?= $dn === $dist ? ' selected' : '' ?>><?= h($dn) ?> (<?= $dc ?>)</option>
    <?php endforeach; ?>
  </select>
  <select name="ps" aria-label="থানা">
    <option value="">সব থানা</option>
    <?php foreach ($shownThanas as $gd => $ts): ?>
      <?php if (count($shownThanas) > 1): ?><optgroup label="<?= h($gd) ?>"><?php endif; ?>
      <?php foreach ($ts as $tn => $tc): ?>
        <option value="<?= h($tn) ?>"<?= $tn === $thana ? ' selected' : '' ?>><?= h($tn) ?> (<?= $tc ?>)</option>
      <?php endforeach; ?>
      <?php if (count($shownThanas) > 1): ?></optgroup><?php endif; ?>
    <?php endforeach; ?>
  </select>
  <select name="per" aria-label="প্রতি পৃষ্ঠায়">
    <?php foreach ($perOk as $pn): ?>
      <option value="<?= $pn ?>"<?= $per === $pn ? ' selected' : '' ?>><?= $pn ?> / পৃষ্ঠা</option>
    <?php endforeach; ?>
  </select>
  <button class="btn" type="submit">ফিল্টার</button>
  <a class="btn ghost" href="students.php">রিসেট</a>
</form>

<div class="s-chips" id="sChips">
  <a class="s-chip<?= $quick === '' ? ' on' : '' ?>" href="students.php" data-quick="">সব</a>
  <a class="s-chip<?= $quick === 'photo' ? ' on' : '' ?>" href="<?= h($qs(['quick' => 'photo', 'missing' => 'photo', 'docs' => ''])) ?>" data-quick="photo">📷 ছবি বাকি</a>
  <a class="s-chip<?= $quick === 'docs3' ? ' on' : '' ?>" href="<?= h($qs(['quick' => 'docs3', 'docs' => 'done', 'missing' => ''])) ?>" data-quick="docs3">✅ ডক ৩/৩</a>
  <a class="s-chip<?= $quick === 'docs0' ? ' on' : '' ?>" href="<?= h($qs(['quick' => 'docs0', 'docs' => 'none', 'missing' => ''])) ?>" data-quick="docs0">⛔ ডক নেই</a>
  <a class="s-chip<?= $quick === 'mobile' ? ' on' : '' ?>" href="<?= h($qs(['quick' => 'mobile', 'missing' => 'mobile', 'docs' => ''])) ?>" data-quick="mobile">📱 মোবাইল নেই</a>
  <a class="s-chip<?= $quick === 'edited' ? ' on' : '' ?>" href="<?= h($qs(['quick' => 'edited', 'docs' => 'edited', 'missing' => ''])) ?>" data-quick="edited">✏️ সম্পাদিত</a>
  <a class="s-chip<?= $statusF === 'inactive' ? ' on' : '' ?>" href="<?= h($qs(['quick' => 'off', 'status' => 'inactive'])) ?>" data-quick="off">⏸️ নিষ্ক্রিয় (অফ)</a>
</div>

<div class="s-resbar">
  <span>দেখানো <b id="sShown"><?= count($rows) ?></b> / মোট <b id="sTotal"><?= $total ?></b></span>
  <span id="sPage" class="muted">পৃষ্ঠা <?= $page ?>/<?= $pages ?></span>

  <details class="s-pop" id="sViewsPop">
    <summary>📌 ভিউ (<?= count($savedViews) ?>)</summary>
    <div class="s-pop-body">
      <form method="post" class="s-view-save" action="<?= h($qs()) ?>">
        <?= csrf_field() ?>
        <input type="text" name="view_name" maxlength="60" placeholder="ভিউ-এর নাম (যেমন: ছবি বাকি ক্লাস ৫)">
        <button class="btn tiny" name="act" value="save_view">সেভ</button>
      </form>
      <?php if (!$savedViews): ?>
        <div class="muted">এখনো কোনো সেভড ভিউ নেই।</div>
      <?php endif; ?>
      <?php foreach ($savedViews as $v): ?>
        <div class="s-view-row">
          <a href="students.php?<?= h((string)$v['query']) ?>" title="<?= h((string)$v['name']) ?>"><?= h((string)$v['name']) ?></a>
          <form method="post" action="<?= h($qs()) ?>" onsubmit="return confirm('এই ভিউ মুছে ফেলবেন?')">
            <?= csrf_field() ?>
            <input type="hidden" name="view_id" value="<?= (int)$v['id'] ?>">
            <button class="s-view-del" name="act" value="delete_view" title="ভিউ মুছুন">×</button>
          </form>
        </div>
      <?php endforeach; ?>
    </div>
  </details>

  <details class="s-pop" id="sColsPop">
    <summary>⚙️ কলাম</summary>
    <div class="s-pop-body s-cols-pop">
      <label><input type="checkbox" data-col="father" checked> পিতার নাম</label>
      <label><input type="checkbox" data-col="cls" checked> ক্লাস / লেভেল</label>
      <label><input type="checkbox" data-col="forik" checked> ফরিক</label>
      <label><input type="checkbox" data-col="docs" checked> ডক-ব্যাজ</label>
      <label><input type="checkbox" data-col="mobile" checked> মোবাইল</label>
      <label><input type="checkbox" data-col="updated" checked> আপডেট</label>
      <div class="muted" style="font-size:11px;margin-top:4px">পছন্দ ব্রাউজারে মনে থাকবে।</div>
    </div>
  </details>
  <button type="button" class="btn ghost tiny" id="sDense">ঘন</button>

  <span class="spacer"></span>
  <span class="muted">লাইভ ফিল্টার · <span class="s-kbd">/</span> সার্চ</span>
</div>

<form method="post" id="sBulkForm" class="s-bulk" hidden
      action="<?= h($qs()) ?>">
  <?= csrf_field() ?>
  <input type="hidden" name="scope" id="sBulkScope" value="selected">
  <span class="cnt"><b id="sBulkN">0</b> নির্বাচিত</span>
  <select name="act" id="sBulkAct" required aria-label="বাল্ক কাজ">
    <option value="">কাজ বাছুন…</option>
    <option value="bulk_class">শ্রেণি / ফরিক পরিবর্তন</option>
    <option value="bulk_verify">ডক যাচাইকৃত চিহ্নিত</option>
    <option value="bulk_unverify">ডক যাচাই বাতিল</option>
    <option value="bulk_recount">ডক-হিসাব রিফ্রেশ</option>
    <option value="bulk_csv">⬇ নির্বাচিতদের CSV</option>
  </select>
  <span id="sClassFields" hidden>
    <select name="target_class" id="sTargetClass" aria-label="লক্ষ্য শ্রেণি">
      <option value="">লক্ষ্য শ্রেণি</option>
      <?php foreach ($classes as $c): ?>
        <option value="<?= h((string)$c['class_name']) ?>">
          <?= h((string)$c['class_name']) ?> (লেভেল <?= h((string)$c['class_level']) ?>)</option>
      <?php endforeach; ?>
    </select>
    <select name="target_forik" aria-label="ফরিক">
      <option value="__keep__">ফরিক অপরিবর্তিত</option>
      <option value="">ফরিক খালি</option>
      <?php foreach ($forikList as $f): $fv = (string)$f['forik_no']; ?>
        <option value="<?= h($fv) ?>">ফরিক <?= h($fv) ?></option>
      <?php endforeach; ?>
    </select>
  </span>
  <label class="all"><input type="checkbox" id="sBulkAll"> সব ফিল্টার</label>
  <button class="btn" type="submit">প্রয়োগ</button>
  <button class="btn ghost" type="button" id="sBulkClear">বাতিল</button>
</form>

<div id="sResults" data-total="<?= $total ?>">
  <?= students_render_results($rows, $docMap, $lvlCounts, $page, $pages, $per, $total, $qs, $frag) ?>
</div>

<div class="s-drawer" id="sDrawer" hidden>
  <div class="s-drawer-bg" data-sclose></div>
  <aside class="s-drawer-panel" role="dialog" aria-modal="true" aria-label="ছাত্রের সংক্ষিপ্ত প্রোফাইল">
    <button type="button" class="s-drawer-x" data-sclose aria-label="বন্ধ করুন">×</button>
    <div id="sDrawerBody"></div>
  </aside>
</div>

<div id="sToasts" class="s-toasts"></div>
<script src="assets/students_admin.js"></script>
<?php layout_footer(); ?>
