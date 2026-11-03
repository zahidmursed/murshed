<?php
/**
 * admin/attendance_report.php — হাজিরা-রিপোর্ট: সামারী ও ক্লাস>ফরিক ম্যাট্রিক্স।
 *
 * পরিকল্পনা: PLAN-ATTENDANCE.md (পর্যায় ৩)।
 *
 *   * ফিল্টার: শুরু–শেষ তারিখ (ডিফল্ট চলতি মাস, ≤৩৬৬ দিন), ক্লাস→ফরিক
 *     (cascading), ট্যাব (সামারী | ক্লাস>ফরিক), শুধু অনুপস্থিত (ম্যাট্রিক্স)।
 *   * সামারী: KPI কার্ড (ক্লিকযোগ্য) + ক্লাসভিত্তিক প্রোগ্রেস-বার + ১৪ দিনের ট্রেন্ড।
 *   * ম্যাট্রিক্স: ছাত্র × তারিখ (P/A/L), ক্লাস→ফরিক গ্রুপ (teachers.php-র
 *     ধাঁচের গ্রুপ-কার্ড), স্টিকি হেডার।
 *   * `?format=csv` → UTF-8 BOM সহ stream-CSV (csv_safe — report.php ধাঁচে)।
 *   * প্রিন্ট → `@media print` ফিল্টার/টুলবার লুকায়; সব কোয়েরি
 *     `_attendance_query.php`-তে (সিঙ্গেল-সোর্স)।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_attendance_query.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

$f = attendance_report_filter($_GET);

// ------------------------------------------------------- CSV এক্সপোর্ট -----
if ((string)($_GET['format'] ?? '') === 'csv') {
    header('Content-Type: text/csv; charset=utf-8');
    header('Content-Disposition: attachment; filename="attendance_' . $f['tab']
         . '_' . $f['from'] . '_' . $f['to'] . '.csv"');
    header('Cache-Control: no-cache, no-store, must-revalidate');
    header('X-Content-Type-Options: nosniff');
    if (ob_get_level()) {
        ob_end_clean();
    }
    $out = fopen('php://output', 'wb');
    fwrite($out, "\xEF\xBB\xBF");   // Excel UTF-8 BOM

    if ($f['tab'] === 'matrix') {
        $mx = attendance_report_matrix($f);
        $head = ['দাখিলা', 'নাম', 'ক্লাস', 'ফরিক'];
        foreach ($mx['dates'] as $d) {
            $head[] = $d;                       // পূর্ণ ISO-তারিখ — Excel-এ তারিখ হিসেবে বসে
        }
        array_push($head, 'উপস্থিত', 'মোট', 'শতাংশ');
        fputcsv($out, array_map('csv_safe', $head));
        foreach ($mx['rows'] as $r) {
            $line = [csv_safe($r['dakhila']), csv_safe($r['stu_name']),
                     csv_safe($r['g_class']), csv_safe($r['g_forik'])];
            foreach ($mx['dates'] as $d) {
                $line[] = $r['marks'][$d] ?? '';
            }
            $line[] = (string)$r['p'];
            $line[] = (string)$r['m'];
            $line[] = $r['m'] > 0 ? (string)round(100 * $r['p'] / $r['m'], 1) : '';
            fputcsv($out, array_map('csv_safe', $line));
        }
    } else {
        fputcsv($out, array_map('csv_safe',
            ['ক্লাস', 'দিন', 'মার্ক', 'উপস্থিত', 'অনুপস্থিত', 'ছুটি', 'শতাংশ']));
        foreach (attendance_report_summary($f) as $s) {
            fputcsv($out, array_map('csv_safe', [
                $s['class_name'] !== '' ? $s['class_name'] : '(ক্লাস নেই)',
                (string)$s['days_marked'], (string)$s['marks'],
                (string)$s['present'], (string)$s['absent'], (string)$s['leave'],
                (string)$s['pct'],
            ]));
        }
    }
    fclose($out);
    exit;
}
// ------------------------------------------------------------- ডেটা লোড ---
$classes = attendance_class_options();
$foriks  = attendance_forik_options($f['class']);
$days = (int)floor((strtotime($f['to']) - strtotime($f['from'])) / 86400) + 1;
$goMark = 'attendance.php?' . http_build_query(array_filter([
    'date' => $f['to'], 'class' => $f['class'], 'forik' => $f['forik'],
]));

$sumRows = null;
$trend   = null;
$mx      = null;
$tot = ['classes' => 0, 'marks' => 0, 'present' => 0, 'absent' => 0,
        'leave' => 0, 'pct' => 0.0, 'maxDays' => 1];
$todayP = 0;
$todayN = 0;

if ($f['tab'] === 'matrix') {
    $mx = attendance_report_matrix($f);
} else {
    $sumRows = attendance_report_summary($f);
    $trend   = attendance_report_trend($f);
    foreach ($sumRows as $s) {
        $tot['classes']++;
        $tot['marks']   += $s['marks'];
        $tot['present'] += $s['present'];
        $tot['absent']  += $s['absent'];
        $tot['leave']   += $s['leave'];
        $tot['maxDays']  = max($tot['maxDays'], $s['days_marked']);
    }
    $tot['pct'] = $tot['marks'] > 0
        ? round(100 * $tot['present'] / $tot['marks'], 1) : 0.0;

    // আজকের অগ্রগতি (স্কোপ-সহ) — আলাদা KPI
    $tp = [];
    $tt = '';
    $ts = attendance_scope_sql('a', $f['class'], $f['forik'], $tp, $tt);
    $st = db()->prepare(
        "SELECT COALESCE(SUM(status = 'P'), 0) AS p, COUNT(*) AS n
           FROM attendance a
          WHERE att_date = ? AND period = ''"
        . ($ts !== '' ? " AND $ts" : ''));
    array_unshift($tp, date('Y-m-d'));
    $st->bind_param('s' . $tt, ...$tp);
    $st->execute();
    $td = $st->get_result()->fetch_assoc();
    $todayP = (int)($td['p'] ?? 0);
    $todayN = (int)($td['n'] ?? 0);
}

layout_header('হাজিরা রিপোর্ট', $user);
?>
<?php if ($f['clamped']): ?>
  <div class="flash err">রিপোর্ট-রেঞ্জ ৩৬৬ দিনের বেশি হতে পারে না — শুরু-তারিখ
    <?= h($f['from']) ?> করে দেওয়া হয়েছে।</div>
<?php endif; ?>

<div class="rp-tabs">
  <a class="btn<?= $f['tab'] === 'summary' ? '' : ' ghost' ?>"
     href="attendance_report.php<?= h(attendance_report_keep_qs($f, ['tab' => 'summary'])) ?>">📊 সামারী</a>
  <a class="btn<?= $f['tab'] === 'matrix' ? '' : ' ghost' ?>"
     href="attendance_report.php<?= h(attendance_report_keep_qs($f, ['tab' => 'matrix'])) ?>">▦ ক্লাস&gt;ফরিক</a>
  <span class="muted" style="font-size:12px;margin-left:auto">
    <?= h($f['from']) ?> → <?= h($f['to']) ?> (<?= $days ?> দিন)
    <?php if ($f['class'] !== ''): ?> · <?= h($f['class']) ?><?php endif; ?>
    <?php if ($f['forik'] !== ''): ?>
      · ফরিক <?= h($f['forik'] === 'none' ? 'ছাড়া' : $f['forik']) ?>
    <?php endif; ?>
    <?php if ($f['absent']): ?> · শুধু অনুপস্থিত<?php endif; ?>
  </span>
</div>

<form class="filters" method="get">
  <input type="date" name="from" value="<?= h($f['from']) ?>" title="শুরু">
  <span class="muted">→</span>
  <input type="date" name="to" value="<?= h($f['to']) ?>" title="শেষ">
  <a class="btn ghost tiny" title="চলতি মাসের প্রথম দিন থেকে আজ"
     href="attendance_report.php<?= h(attendance_report_keep_qs($f, [
         'from' => date('Y-m-01'), 'to' => date('Y-m-d')])) ?>">চলতি মাস</a>

  <select name="class" onchange="this.form.submit()" title="ক্লাস">
    <option value="">সব ক্লাস</option>
    <?php foreach ($classes as $c): $cn = (string)$c['class_name']; ?>
      <option value="<?= h($cn) ?>"<?= $cn === $f['class'] ? ' selected' : '' ?>>
        <?= h($cn) ?> (<?= (int)$c['total'] ?>)</option>
    <?php endforeach; ?>
  </select>
  <select name="forik" onchange="this.form.submit()" title="ফরিক"
          <?= $f['class'] === '' ? 'disabled' : '' ?>>
    <option value="">সব ফরিক</option>
    <?php if ($f['class'] !== ''): ?>
      <option value="none"<?= $f['forik'] === 'none' ? ' selected' : '' ?>>ফরিক ছাড়া (পুরো ক্লাস)</option>
      <?php foreach ($foriks as $fr): $fn = (string)$fr['forik_no']; ?>
        <option value="<?= h($fn) ?>"<?= $fn === $f['forik'] ? ' selected' : '' ?>>
          ফরিক <?= h($fn) ?> (<?= (int)$fr['total'] ?>)</option>
      <?php endforeach; ?>
    <?php endif; ?>
  </select>

  <label title="ম্যাট্রিক্স-ট্যাবে প্রযোজ্য: রেঞ্জে অন্তত একবার অনুপস্থিত ছাত্র">
    <input type="checkbox" name="absent" value="1"<?= $f['absent'] ? ' checked' : '' ?>>
    শুধু অনুপস্থিত</label>
  <input type="hidden" name="tab" value="<?= h($f['tab']) ?>">
  <button type="submit">দেখুন</button>
  <a class="btn ghost" href="attendance_report.php">রিসেট</a>
</form>

<div class="toolbar">
  <a class="btn" href="attendance_report.php<?= h(attendance_report_keep_qs($f, ['format' => 'csv'])) ?>">
    ⬇ CSV (<?= h($f['tab']) === 'matrix' ? 'ম্যাট্রিক্স' : 'সামারী' ?>)</a>
  <button type="button" class="btn ghost" onclick="window.print()">🖨 প্রিন্ট</button>
  <a class="btn ghost" href="<?= h($goMark) ?>">✏️ এই দিনের হাজিরা নিন</a>
  <span class="muted" style="font-size:12px">
    <?= $f['tab'] === 'matrix' && $mx !== null
        ? count($mx['rows']) . ' জন ছাত্র · ' . count($mx['dates']) . ' তারিখ-কলাম'
        : '' ?>
    CSV-তে বাংলা ও পূর্ণ তারিখ অক্ষত থাকে · প্রিন্টে ফিল্টার লুকিয়ে যায়
  </span>
</div>
<?php if ($f['tab'] === 'summary'): /* ======================= সামারী ===== */ ?>
<?php if (!$sumRows): ?>
  <div class="att-empty">
    <p style="margin:0 0 8px"><b>এই রেঞ্জে (<?= h($f['from']) ?> → <?= h($f['to']) ?>) কোনো হাজিরা নেই।</b></p>
    <p style="margin:0;font-size:13px">তারিখ বা ফিল্টার বদলে দেখুন — অথবা আজকের হাজিরা নিন।</p>
    <p style="margin:10px 0 0">
      <a class="btn" href="<?= h($goMark) ?>">✏️ হাজিরা নিন</a>
      <a class="btn ghost" href="attendance_report.php">রিসেট</a>
    </p>
  </div>
<?php else: ?>

<div class="cards">
  <a class="card" style="text-decoration:none;color:inherit"
     href="attendance_report.php<?= h(attendance_report_keep_qs($f, ['tab' => 'matrix'])) ?>">
    <div class="k">মোট ক্লাস</div><div class="v"><?= $tot['classes'] ?></div>
    <div class="s">ম্যাট্রিক্সে দেখুন →</div></a>
  <a class="card" style="text-decoration:none;color:inherit"
     href="attendance_report.php<?= h(attendance_report_keep_qs($f, ['tab' => 'matrix'])) ?>">
    <div class="k">গড় উপস্থিতি</div>
    <div class="v" style="color:<?= $tot['pct'] >= 90 ? 'var(--ok)' : ($tot['pct'] >= 75 ? 'var(--warn)' : 'var(--err)') ?>">
      <?= h($tot['pct']) ?>%</div>
    <div class="s"><?= number_format($tot['present']) ?>/<?= number_format($tot['marks']) ?> মার্ক</div></a>
  <a class="card" style="text-decoration:none;color:inherit"
     href="attendance_report.php<?= h(attendance_report_keep_qs($f, [
         'from' => date('Y-m-d'), 'to' => date('Y-m-d'), 'tab' => 'summary'])) ?>">
    <div class="k">আজ (<?= h(date('Y-m-d')) ?>)</div>
    <div class="v"><?= $todayN > 0 ? h(round(100 * $todayP / $todayN, 1)) . '%' : '—' ?></div>
    <div class="s"><?= $todayN > 0 ? $todayP . '/' . $todayN . ' উপস্থিত' : 'আজকের হাজিরা নেই' ?></div></a>
  <a class="card" style="text-decoration:none;color:inherit"
     href="attendance_report.php<?= h(attendance_report_keep_qs($f, [
         'tab' => 'matrix', 'absent' => '1'])) ?>">
    <div class="k">অনুপস্থিতি-ঘটনা</div>
    <div class="v" style="color:<?= $tot['absent'] > 0 ? 'var(--err)' : 'var(--ok)' ?>">
      <?= number_format($tot['absent']) ?></div>
    <div class="s">ছুটি <?= number_format($tot['leave']) ?> · কে আছে →</div></a>
</div>
<div class="grid2" style="margin-top:14px">
  <section class="panel">
    <h2>১৪ দিনের উপস্থিতি-ট্রেন্ড
      <span class="muted">শতাংশ · শেষ দিন <?= h($f['to']) ?></span></h2>
    <div class="chart">
      <div class="trend" style="grid-template-columns:repeat(auto-fit, minmax(34px, 1fr))">
        <?php foreach ($trend as $t): $pct = $t['pct']; ?>
          <div class="tcol">
            <span class="sv"><?= $pct !== null ? (int)$pct . '%' : '–' ?></span>
            <span class="bar" style="height:<?= $pct !== null ? max(3, (int)$pct) : 3 ?>%">
              <i style="background:<?= $pct === null ? '#cfd8dc'
                  : ($pct >= 90 ? 'linear-gradient(180deg,#26a69a,#4db6ac)'
                  : ($pct >= 75 ? 'linear-gradient(180deg,#ffb300,#ffca28)'
                  : 'linear-gradient(180deg,#e53935,#ef5350)')) ?>"></i></span>
            <span class="muted" style="font-size:10px"><?= h(substr($t['d'], 8)) ?></span>
          </div>
        <?php endforeach; ?>
      </div>
    </div>
    <p class="legend"><i class="l1"></i> দৈনিক উপস্থিতিশতাংশ (৯০%+ সবুজ · ৭৫%+ হলুদ · তার কম লাল)</p>
  </section>

  <section class="panel">
    <h2>এখানে কাজ বাকি <span class="muted">সর্বনিম্ন শতাংশ আগে</span></h2>
    <?php $shown = 0; foreach ($sumRows as $s):
        if ($shown >= 6 || $s['pct'] >= 100) { continue; }
        $shown++;
        $cls = $s['class_name'] !== '' ? $s['class_name'] : '(ক্লাস নেই)'; ?>
      <div class="todo">
        <span class="td"><?= h($cls) ?></span>
        <span class="tb"><i style="width:<?= (int)$s['pct'] ?>%"></i></span>
        <span class="tn"><?= h($s['pct']) ?>% · বাকি <?= $s['marks'] - $s['present'] ?> মার্ক</span>
        <a href="attendance_report.php<?= h(attendance_report_keep_qs($f, [
            'tab' => 'matrix', 'class' => $s['class_name']])) ?>">→</a>
      </div>
    <?php endforeach; ?>
    <?php if ($shown === 0): ?>
      <p class="allgood">🎉 সব ক্লাসের উপস্থিতি ১০০%।</p>
    <?php endif; ?>
  </section>
</div>

<h2>ক্লাসভিত্তিক সারাংশ
  <span class="muted"><?= $tot['classes'] ?> ক্লাস · <?= number_format($tot['marks']) ?> মার্ক</span></h2>
<div class="mxwrap">
<table>
  <thead>
    <tr>
      <th>ক্লাস</th><th>মার্ক-করা দিন</th><th>উপস্থিতি</th>
      <th>✓ P</th><th>✕ A</th><th>ছুটি</th><th>মোট মার্ক</th><th></th>
    </tr>
  </thead>
  <tbody>
  <?php foreach ($sumRows as $s):
      $cls = $s['class_name'] !== '' ? $s['class_name'] : '(ক্লাস নেই)';
      $wd  = (int)round(100 * $s['days_marked'] / max(1, $tot['maxDays']));
      $pct = (int)$s['pct']; ?>
    <tr>
      <td><b><?= h($cls) ?></b></td>
      <td class="rp-bar">
        <span class="mono" style="min-width:22px"><?= $s['days_marked'] ?></span>
        <span class="bar" style="min-width:50px"><i style="width:<?= $wd ?>%"></i></span>
      </td>
      <td class="rp-bar">
        <span class="mono" style="min-width:44px"><?= h($s['pct']) ?>%</span>
        <span class="bar" style="min-width:70px"><i style="width:<?= $pct ?>%;background:
          linear-gradient(90deg,<?= $pct >= 90 ? '#26a69a,#4db6ac'
            : ($pct >= 75 ? '#ffb300,#ffca28' : '#e53935,#ef5350') ?>)"></i></span>
      </td>
      <td style="color:var(--ok);font-weight:700"><?= number_format($s['present']) ?></td>
      <td style="color:var(--err);font-weight:700"><?= number_format($s['absent']) ?></td>
      <td style="color:var(--warn)"><?= number_format($s['leave']) ?></td>
      <td class="mono"><?= number_format($s['marks']) ?></td>
      <td class="rp-norow">
        <a class="btn ghost tiny" title="এই ক্লাসের ম্যাট্রিক্স"
           href="attendance_report.php<?= h(attendance_report_keep_qs($f, [
               'tab' => 'matrix', 'class' => $s['class_name']])) ?>">▦</a>
        <a class="btn ghost tiny" title="হাজিরা নিন"
           href="attendance.php<?= h('?' . http_build_query(array_filter([
               'date' => $f['to'], 'class' => $s['class_name']]))) ?>">✏️</a>
      </td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>
</div>
<?php endif; // $sumRows ?>
<?php else: /* ================================================= ম্যাট্রিক্স == */ ?>
<?php if (!$mx['rows']): ?>
  <div class="att-empty">
    <?php if ($mx['dates'] === []): ?>
      <p style="margin:0 0 8px"><b>এই রেঞ্জে (<?= h($f['from']) ?> → <?= h($f['to']) ?>) কোনো হাজিরা নেই।</b></p>
      <p style="margin:10px 0 0">
        <a class="btn" href="<?= h($goMark) ?>">✏️ হাজিরা নিন</a>
        <a class="btn ghost" href="attendance_report.php">রিসেট</a>
      </p>
    <?php else: ?>
      <p style="margin:0 0 8px">
        <b><?= $f['absent'] ? 'শুধু অনুপস্থিত ফিল্টারে' : 'এই ফিল্টারে' ?> কোনো ছাত্র নেই।</b></p>
      <p style="margin:0">
        <?php if ($f['absent']): ?>
          <a class="btn" href="attendance_report.php<?= h(attendance_report_keep_qs($f, ['absent' => ''])) ?>">সব ছাত্র দেখুন</a>
        <?php endif; ?>
        <a class="btn ghost" href="attendance_report.php">রিসেট</a>
      </p>
    <?php endif; ?>
  </div>
<?php else:
  // ক্লাস → ফরিক নেস্টেড গ্রুপ (রো আগে থেকেই এই ক্রমে সাজানো)
  $tree = [];
  foreach ($mx['rows'] as $r) {
      $tree[$r['g_class']][$r['g_forik']][] = $r;
  }
  $no = 0;
  foreach ($tree as $cls => $fors):
      $clsLabel = $cls !== '' ? $cls : '(ক্লাস নেই)';
      $cTotal = 0;
      foreach ($fors as $rs) { $cTotal += count($rs); }
?>
<section class="gcard">
  <h2 class="gtitle">🏫 <?= h($clsLabel) ?>
    <span class="muted"><?= $cTotal ?> জন · <?= count($fors) ?> ফরিক</span></h2>
  <div class="gsub">
  <?php foreach ($fors as $fn => $rs): ?>
    <h3>
      <span class="pill<?= $fn === '' ? ' loose' : '' ?>">
        <?= $fn === '' ? 'ফরিক ছাড়া (পুরো ক্লাস)' : 'ফরিক ' . h($fn) ?></span>
      <span class="muted"><?= count($rs) ?> জন</span>
    </h3>
    <div class="mxwrap">
    <table class="mx">
      <thead>
        <tr>
          <th>#</th><th>দাখিলা</th><th>নাম</th>
          <?php foreach ($mx['dates'] as $d): ?>
            <th title="<?= h($d) ?>"><?= h(substr($d, 5)) ?></th>
          <?php endforeach; ?>
          <th>উপস্থিত/মোট</th><th>%</th>
        </tr>
      </thead>
      <tbody>
      <?php foreach ($rs as $r): $no++; $mk = $r['marks']; ?>
        <tr>
          <td class="muted"><?= $no ?></td>
          <td class="mono"><b><?= h($r['dakhila']) ?></b></td>
          <td><?= h($r['stu_name']) ?></td>
          <?php foreach ($mx['dates'] as $d):
              $s = $mk[$d] ?? '';
              if ($s === 'P')        { echo '<td class="cp" title="উপস্থিত">P</td>'; }
              elseif ($s === 'A')     { echo '<td class="ca" title="অনুপস্থিত">A</td>'; }
              elseif ($s === 'L')     { echo '<td class="clv" title="ছুটি">L</td>'; }
              else                    { echo '<td class="cz" title="মার্ক নেই">–</td>'; }
          endforeach; ?>
          <td class="mono"><?= $r['p'] ?>/<?= $r['m'] ?></td>
          <td class="mono"><?= $r['m'] > 0 ? round(100 * $r['p'] / $r['m'], 1) . '%' : '—' ?></td>
        </tr>
      <?php endforeach; ?>
      </tbody>
    </table>
    </div>
  <?php endforeach; ?>
  </div>
</section>
<?php endforeach; ?>
<p class="muted" style="font-size:12px">
  P = উপস্থিত · A = অনুপস্থিত · L = ছুটি · – = মার্ক নেই ·
  তারিখ-হেডারে মাউস দিলে পূর্ণ তারিখ · কলাম স্টিকি (স্ক্রলে থাকে)।
</p>
<?php endif; // $mx['rows'] ?>
<?php endif; // tab ?>
<?php layout_footer(); ?>




