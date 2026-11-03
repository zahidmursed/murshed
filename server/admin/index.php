<?php
/**
 * admin/index.php — ড্যাশবোর্ড: মোট/তোলা/বাকি, ডক-স্লট হিসাব, ক্লাসভিত্তিক
 * অগ্রগতি, সাম্প্রতিক আপলোড ও শেষ সিঙ্ক-সেশন।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

$tot = db()->query(
    "SELECT COUNT(*) AS total,
            COALESCE(SUM(is_captured = 1), 0) AS captured,
            COALESCE(SUM(total_docs >= 3), 0) AS complete,
            COALESCE(SUM(total_docs), 0) AS docs,
            COALESCE(SUM(is_edited = 1), 0) AS edited
       FROM students WHERE deleted_at IS NULL")->fetch_assoc();

$deleted = (int)(db()->query(
    "SELECT COUNT(*) AS c FROM students WHERE deleted_at IS NOT NULL")
    ->fetch_assoc()['c'] ?? 0);

$docByType = ['PHOTO' => null, 'BIRTH' => null, 'FORM' => null];
$rs = db()->query(
    "SELECT doc_type, COUNT(*) AS c, COALESCE(SUM(is_verified = 1), 0) AS v,
            COALESCE(SUM(file_size), 0) AS bytes
       FROM documents WHERE deleted_at IS NULL GROUP BY doc_type");
while ($r = $rs->fetch_assoc()) {
    $docByType[(string)$r['doc_type']] = $r;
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
$uploaders = (int)(db()->query(
    "SELECT COUNT(DISTINCT captured_by) AS c FROM documents
      WHERE deleted_at IS NULL AND captured_by IS NOT NULL")->fetch_assoc()['c'] ?? 0);

$lastSync = db()->query(
    "SELECT l.*, u.full_name FROM sync_log l
       LEFT JOIN users u ON u.id = l.user_id
      ORDER BY l.synced_at DESC LIMIT 1")->fetch_assoc();

$byClass = db()->query(
    "SELECT class_name, COUNT(*) AS total,
            COALESCE(SUM(is_captured = 1), 0) AS captured,
            COALESCE(SUM(total_docs), 0) AS docs,
            COALESCE(SUM(total_docs >= 3), 0) AS complete
       FROM students WHERE deleted_at IS NULL GROUP BY class_name
      ORDER BY MIN(CAST(NULLIF(class_level, '') AS UNSIGNED)) IS NULL,
               MIN(CAST(NULLIF(class_level, '') AS UNSIGNED)), class_name")->fetch_all(MYSQLI_ASSOC);

$recent = db()->query(
    "SELECT d.dakhila, d.doc_type, d.captured_at, d.is_verified,
            s.stu_name, s.class_name, u.full_name AS by_name
       FROM documents d
       LEFT JOIN students s ON s.dakhila = d.dakhila
       LEFT JOIN users u ON u.id = d.captured_by
      WHERE d.deleted_at IS NULL AND d.captured_at IS NOT NULL
      ORDER BY d.captured_at DESC LIMIT 12")->fetch_all(MYSQLI_ASSOC);
// চার্টের জন্য সর্বোচ্চ কলাম — বারের আকার মাপার ভিত্তি
$classMax = 0;
foreach ($byClass as $c) {
    $classMax = max($classMax, (int)$c['total']);
}

// --- আপলোডের গতি (ধারাবাহিক সর্বশেষ ১৪ দিন) ---
$trend = db()->query(
    "SELECT DATE(captured_at) AS d, COUNT(*) AS c
       FROM documents
      WHERE deleted_at IS NULL AND captured_at IS NOT NULL
      GROUP BY DATE(captured_at) ORDER BY d DESC LIMIT 14")->fetch_all(MYSQLI_ASSOC);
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
$attRows = db()->query(
    "SELECT COUNT(*) AS marked,
            COALESCE(SUM(status = 'P'), 0) AS present,
            COALESCE(SUM(status = 'A'), 0) AS absent,
            COUNT(DISTINCT class_name) AS classes
       FROM attendance
      WHERE att_date = CURDATE() AND period = ''")->fetch_assoc() ?: [];
$attMarked  = (int)($attRows['marked'] ?? 0);
$attPresent = (int)($attRows['present'] ?? 0);
$attAbsent  = (int)($attRows['absent'] ?? 0);
$attClasses = (int)($attRows['classes'] ?? 0);
$attClassAll = (int)(db()->query(
    "SELECT COUNT(DISTINCT class_name) AS c FROM students
      WHERE deleted_at IS NULL AND class_name IS NOT NULL AND class_name <> ''")
    ->fetch_assoc()['c'] ?? 0);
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

layout_header('ড্যাশবোর্ড', $user);
?>
<!-- ===== KPI কার্ড ===== -->
<div class="kpis">
  <a class="kpi" href="attendance.php?date=today" title="আজকের হাজিরা নিন">
    <span class="ki">📅</span>
    <span class="kv"><?= $attMarked ?></span>
    <span class="kk">আজকের হাজিরা</span>
    <span class="ks">
      <span class="badge <?= $attBadge ?>"><?= h($attText) ?></span>
      <?php if ($attMarked > 0): ?>✓ <?= $attPresent ?> · ✕ <?= $attAbsent ?><?php endif; ?>
    </span>
    <span class="kbar"><i style="width:<?= $attBarPct ?>%"></i></span>
  </a>
  <a class="kpi" href="students.php">
    <span class="ki">👥</span>
    <span class="kv"><?= $totalStudents ?></span>
    <span class="kk">মোট ছাত্র</span>
    <span class="ks"><?= $deleted > 0 ? "$deleted জন নিষ্ক্রিয়" : 'সব সক্রিয়' ?></span>
  </a>
  <a class="kpi" href="students.php?missing=photo">
    <span class="ki">📷</span>
    <span class="kv"><?= (int)$tot['captured'] ?></span>
    <span class="kk">ছবি তোলা হয়েছে</span>
    <span class="ks"><?= h(pct((int)$tot['captured'], $totalStudents)) ?> সম্পন্ন</span>
    <span class="kbar"><i style="width:<?= $totalStudents > 0 ? (int)round((int)$tot['captured'] * 100 / $totalStudents) : 0 ?>%"></i></span>
  </a>
  <a class="kpi" href="students.php?docs=none">
    <span class="ki">📄</span>
    <span class="kv"><?= max(0, $totalStudents - (int)$tot['captured']) ?></span>
    <span class="kk">ছবি বাকি</span>
    <span class="ks">এখনই তুলতে পারেন</span>
  </a>
  <a class="kpi" href="report.php?docs=done">
    <span class="ki">✅</span>
    <span class="kv"><?= (int)$tot['complete'] ?></span>
    <span class="kk">সম্পূর্ণ (৩/৩ ডক)</span>
    <span class="ks"><?= h(pct((int)$tot['complete'], $totalStudents)) ?></span>
    <span class="kbar"><i style="width:<?= $totalStudents > 0 ? (int)round((int)$tot['complete'] * 100 / $totalStudents) : 0 ?>%"></i></span>
  </a>
  <a class="kpi" href="report.php?docs=none">
    <span class="ki">🗂️</span>
    <span class="kv"><?= $docsTotal ?></span>
    <span class="kk">সার্ভারে ডকুমেন্ট</span>
    <span class="ks"><?= h(human_size($docsBytes)) ?></span>
  </a>
  <a class="kpi" href="sync_log.php">
    <span class="ki">🔄</span>
    <span class="kv"><?= $docsTotal - $docsUnverified ?></span>
    <span class="kk">যাচাই হয়েছে</span>
    <span class="ks"><?= $docsUnverified ?> টি বাকি · <?= $uploaders ?> জন ইউজার</span>
    <span class="kbar"><i style="width:<?= $docsTotal > 0 ? (int)round(($docsTotal - $docsUnverified) * 100 / $docsTotal) : 0 ?>%"></i></span>
  </a>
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

<h2>সাম্প্রতিক আপলোড</h2>
<?php if (!$recent): ?>
  <p class="muted">এখনো কোনো ছবি/ডক আপলোড হয়নি।</p>
<?php else: ?>
  <table>
    <thead><tr><th>সময়</th><th>দাখিলা</th><th>নাম</th><th>ক্লাস</th><th>স্লট</th><th>পাঠিয়েছেন</th><th>যাচাই</th></tr></thead>
    <tbody>
    <?php foreach ($recent as $r): ?>
      <tr>
        <td><?= h((string)$r['captured_at']) ?></td>
        <td><a href="student.php?dakhila=<?= urlencode((string)$r['dakhila']) ?>"><?= h((string)$r['dakhila']) ?></a></td>
        <td><?= h((string)($r['stu_name'] ?? '')) ?></td>
        <td><?= h((string)($r['class_name'] ?? '')) ?></td>
        <td><?= h((string)$r['doc_type']) ?></td>
        <td><?= h((string)($r['by_name'] ?? '—')) ?></td>
        <td><?= ((int)$r['is_verified'] === 1) ? '<span class="badge b-ok">হ্যাঁ</span>' : '<span class="badge b-wait">বাকি</span>' ?></td>
      </tr>
    <?php endforeach; ?>
    </tbody>
  </table>
<?php endif; ?>
<?php layout_footer(); ?>
