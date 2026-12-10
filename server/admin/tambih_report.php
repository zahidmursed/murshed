<?php
/**
 * admin/tambih_report.php — তাম্বীহ রিপোর্ট ও বিশ্লেষণ:
 *  * জামাতভিত্তিক বণ্টন · মাসভিত্তিক ট্রেন্ড · মাত্রা/ধরন/ব্যবস্থা
 *  * ছাত্রভিত্তিক · ustazভিত্তিক · ফলো-আপ অবস্থা
 *  * সব চার্ট CSS-বার; servlet-সাইড স্কোপ (ustaz → নিজের ক্লাস)
 */
declare(strict_types=1);

require_once __DIR__ . '/_tambih_lib.php';
require_once __DIR__ . '/_layout.php';
$user = require_tambih_user();
$isAdmin = tambih_is_admin($user);

$from = preg_match('/^\d{4}-\d{2}-\d{2}$/', (string)($_GET['from'] ?? '')) ? (string)$_GET['from'] : date('Y-m-01');
$to   = preg_match('/^\d{4}-\d{2}-\d{2}$/', (string)($_GET['to'] ?? '')) ? (string)$_GET['to'] : date('Y-m-d');

$scopeW = tambih_scope_where($user, 'w');
$baseWhere = "w.deleted_at IS NULL AND w.warning_date BETWEEN ? AND ?" . $scopeW['sql'];
$baseTypes = 'ss' . $scopeW['types'];
$baseParams = [$from, $to];
// scope params after the two dates? scopeW['params'] is appended after 'ss' — order matters
$baseParams = array_merge($baseParams, $scopeW['params']);

function rep_query(string $sql, string $types, array $params): array {
    $st = db()->prepare($sql);
    if ($types !== '') { $st->bind_param($types, ...$params); }
    $st->execute();
    $rows = [];
    $r = $st->get_result();
    while ($x = $r->fetch_assoc()) { $rows[] = $x; }
    $st->close();
    return $rows;
}

$join = "FROM student_warnings w
         LEFT JOIN classes c ON c.id = w.class_id
         LEFT JOIN sections sec ON sec.id = w.section_id
         LEFT JOIN students s ON s.dakhila = w.dakhila
         LEFT JOIN warning_categories wc ON wc.id = w.category_id
         LEFT JOIN warning_actions wa ON wa.id = w.action_id
         LEFT JOIN users u ON u.id = w.created_by
         WHERE $baseWhere";

// মোট
$total = (int)(rep_query("SELECT COUNT(*) c $join", $baseTypes, $baseParams)[0]['c'] ?? 0);

// polishing: severity split
$sevRows = rep_query("SELECT w.severity, COUNT(*) c $join GROUP BY w.severity", $baseTypes, $baseParams);
$sev = ['light' => 0, 'medium' => 0, 'serious' => 0];
foreach ($sevRows as $r) { $sev[$r['severity']] = (int)$r['c']; }

// by class
$classRows = rep_query(
    "SELECT COALESCE(c.name, s.class_name, '(অজানা)') cls, COUNT(*) c,
            SUM(w.severity='serious') serious
     $join GROUP BY cls ORDER BY c DESC LIMIT 30", $baseTypes, $baseParams);

// by month
$monthRows = rep_query(
    "SELECT DATE_FORMAT(w.warning_date, '%Y-%m') m, COUNT(*) c $join
     GROUP BY m ORDER BY m", $baseTypes, $baseParams);

// by category
$catRows = rep_query(
    "SELECT COALESCE(wc.name_bn,'—') cat, COUNT(*) c $join GROUP BY cat ORDER BY c DESC", $baseTypes, $baseParams);

// by action
$actRows = rep_query(
    "SELECT COALESCE(wa.name_bn,'—') act, COUNT(*) c $join GROUP BY act ORDER BY c DESC", $baseTypes, $baseParams);

// by ustaz (teacher_id = entrant)
$teachRows = rep_query(
    "SELECT COALESCE(u.full_name,'—') t, COUNT(*) c $join GROUP BY t ORDER BY c DESC LIMIT 30",
    $baseTypes, $baseParams);

// top students
$stuRows = rep_query(
    "SELECT s.dakhila, s.stu_name, COUNT(*) c,
            SUM(w.severity='serious') serious, SUM(w.severity='medium') medium
     $join GROUP BY s.dakhila, s.stu_name ORDER BY c DESC LIMIT 20", $baseTypes, $baseParams);

// follow-up status
$fuRows = rep_query(
    "SELECT w.followup_status st, COUNT(*) c $join GROUP BY st", $baseTypes, $baseParams);
$fuMap = ['none' => 0, 'pending' => 0, 'done' => 0, 'cancelled' => 0];
foreach ($fuRows as $r) { $fuMap[$r['st']] = (int)$r['c']; }

// sms status
$smsRows = rep_query(
    "SELECT w.sms_status st, COUNT(*) c $join GROUP BY st", $baseTypes, $baseParams);
$smsMap = ['none' => 0, 'pending' => 0, 'sent' => 0, 'failed' => 0];
foreach ($smsRows as $r) { $smsMap[$r['st']] = (int)$r['c']; }

// compare with previous period (same length)
$fromTs = strtotime($from); $toTs = strtotime($to);
$days = max(1, (int)(($toTs - $fromTs) / 86400) + 1);
$pTo = date('Y-m-d', $fromTs - 86400);
$pFrom = date('Y-m-d', $fromTs - $days * 86400);
$prevTotal = (int)(rep_query(
    "SELECT COUNT(*) c FROM student_warnings w
     WHERE w.deleted_at IS NULL AND w.warning_date BETWEEN ? AND ?" . $scopeW['sql'],
    'ss' . $scopeW['types'], array_merge([$pFrom, $pTo], $scopeW['params']))[0]['c'] ?? 0);

// simple bar helper
function bar(int $val, int $max): string {
    $pct = $max > 0 ? round($val * 100 / $max) : 0;
    return '<span class="bar"><i style="width:' . $pct . '%"></i></span>';
}

layout_header('তাম্বীহ রিপোর্ট', $user);
?>

<form class="filters" method="get">
  <input type="date" name="from" value="<?= h($from) ?>">
  <input type="date" name="to" value="<?= h($to) ?>">
  <button type="submit">প্রয়োগ</button>
  <a class="btn ghost" href="tambih_report.php?from=<?= h(date('Y-m-01')) ?>&to=<?= h(date('Y-m-d')) ?>">চলতি মাস</a>
  <a class="btn ghost" href="tambih.php">← তালিকা</a>
</form>

<div class="cards" style="margin-bottom:14px">
  <div class="card"><div class="k">মোট তাম্বীহ</div><div class="v"><?= $total ?></div>
    <div class="s">আগের <?= $days ?> দিনে <?= $prevTotal ?>টি
      <?= $prevTotal > 0 ? '(' . ($total >= $prevTotal ? '+' : '') . round(($total - $prevTotal) * 100 / $prevTotal) . '%)' : '' ?></div></div>
  <div class="card"><div class="k">হালকা</div><div class="v"><?= $sev['light'] ?></div></div>
  <div class="card"><div class="k">মাঝারি</div><div class="v"><?= $sev['medium'] ?></div></div>
  <div class="card"><div class="k">গুরুতর</div><div class="v"><?= $sev['serious'] ?></div></div>
  <div class="card"><div class="k">ফলো-আপ বাকি</div><div class="v"><?= $fuMap['pending'] ?></div></div>
  <div class="card"><div class="k">SMS পাঠানো</div><div class="v"><?= $smsMap['sent'] ?></div>
    <div class="s">ব্যর্থ <?= $smsMap['failed'] ?></div></div>
</div>

<div class="editgrid">
  <fieldset><legend>মাসভিত্তিক ট্রেন্ড</legend>
    <?php if (!$monthRows): ?><p class="muted">কোনো তথ্য নেই</p><?php endif; ?>
    <?php $mMax = max(1, ...array_map(static fn($r) => (int)$r['c'], $monthRows ?: [['c' => 0]])); ?>
    <?php foreach ($monthRows as $r): ?>
      <div style="display:flex;align-items:center;gap:8px;margin:4px 0;font-size:13px">
        <span style="width:60px"><?= h($r['m']) ?></span>
        <?= bar((int)$r['c'], $mMax) ?>
        <b><?= (int)$r['c'] ?></b>
      </div>
    <?php endforeach; ?>
  </fieldset>

  <fieldset><legend>মাত্রা ও ফলো-আপ</legend>
    <p style="font-size:13px;margin:4px 0">হালকা <?= $sev['light'] ?> · মাঝারি <?= $sev['medium'] ?> · গুরুতর <?= $sev['serious'] ?></p>
    <p style="font-size:13px;margin:4px 0">ফলো-আপ: বাকি <?= $fuMap['pending'] ?> · সম্পন্ন <?= $fuMap['done'] ?> · বাতিল <?= $fuMap['cancelled'] ?> · নেই <?= $fuMap['none'] ?></p>
    <p style="font-size:13px;margin:4px 0">SMS: পাঠানো <?= $smsMap['sent'] ?> · ব্যর্থ <?= $smsMap['failed'] ?> · অপেক্ষমাণ <?= $smsMap['pending'] ?> · পাঠানো হয়নি <?= $smsMap['none'] ?></p>
  </fieldset>

  <fieldset><legend>ঘটনার ধরন</legend>
    <table>
      <thead><tr><th>ধরন</th><th>সংখ্যা</th><th></th></tr></thead>
      <tbody>
      <?php $cMax = max(1, ...array_map(static fn($r) => (int)$r['c'], $catRows ?: [['c' => 0]])); ?>
      <?php foreach ($catRows as $r): ?>
        <tr><td><?= h($r['cat']) ?></td><td><?= (int)$r['c'] ?></td><td style="width:40%"><?= bar((int)$r['c'], $cMax) ?></td></tr>
      <?php endforeach; ?>
      </tbody>
    </table>
  </fieldset>

  <fieldset><legend>গৃহীত ব্যবস্থা</legend>
    <table>
      <thead><tr><th>ব্যবস্থা</th><th>সংখ্যা</th><th></th></tr></thead>
      <tbody>
      <?php $aMax = max(1, ...array_map(static fn($r) => (int)$r['c'], $actRows ?: [['c' => 0]])); ?>
      <?php foreach ($actRows as $r): ?>
        <tr><td><?= h($r['act']) ?></td><td><?= (int)$r['c'] ?></td><td style="width:40%"><?= bar((int)$r['c'], $aMax) ?></td></tr>
      <?php endforeach; ?>
      </tbody>
    </table>
  </fieldset>

  <fieldset><legend>ক্লাসভিত্তিক (শীর্ষ ৩০)</legend>
    <table>
      <thead><tr><th>ক্লাস</th><th>মোট</th><th>গুরুতর</th><th></th></tr></thead>
      <tbody>
      <?php $kMax = max(1, ...array_map(static fn($r) => (int)$r['c'], $classRows ?: [['c' => 0]])); ?>
      <?php foreach ($classRows as $r): ?>
        <tr><td><?= h($r['cls']) ?></td><td><?= (int)$r['c'] ?></td><td><?= (int)$r['serious'] ?></td>
            <td style="width:35%"><?= bar((int)$r['c'], $kMax) ?></td></tr>
      <?php endforeach; ?>
      </tbody>
    </table>
  </fieldset>

  <fieldset><legend>উস্তাযভিত্তিক (এন্ট্রি সংখ্যা)</legend>
    <table>
      <thead><tr><th>উস্তায</th><th>এন্ট্রি</th><th></th></tr></thead>
      <tbody>
      <?php $tMax = max(1, ...array_map(static fn($r) => (int)$r['c'], $teachRows ?: [['c' => 0]])); ?>
      <?php foreach ($teachRows as $r): ?>
        <tr><td><?= h($r['t']) ?></td><td><?= (int)$r['c'] ?></td><td style="width:40%"><?= bar((int)$r['c'], $tMax) ?></td></tr>
      <?php endforeach; ?>
      </tbody>
    </table>
  </fieldset>

  <fieldset><legend>সর্বাধিক তাম্বীহপ্রাপ্ত শিক্ষার্থী (শীর্ষ ২০)</legend>
    <table>
      <thead><tr><th>ছাত্র</th><th>দাখিলা</th><th>মোট</th><th>মাঝারি</th><th>গুরুতর</th></tr></thead>
      <tbody>
      <?php foreach ($stuRows as $r): ?>
        <tr>
          <td><a href="student.php?dakhila=<?= urlencode((string)$r['dakhila']) ?>"><?= h((string)$r['stu_name']) ?></a></td>
          <td class="mono"><?= h((string)$r['dakhila']) ?></td>
          <td><?= (int)$r['c'] ?></td><td><?= (int)$r['medium'] ?></td><td><?= (int)$r['serious'] ?></td>
        </tr>
      <?php endforeach; ?>
      </tbody>
    </table>
  </fieldset>
</div>

<?php layout_footer(); ?>
</file_path>
</invoke>
