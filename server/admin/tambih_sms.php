<?php
/**
 * admin/tambih_sms.php — SMS পাঠানোর ইতিহাস (warning_sms_logs)
 * ustaz → নিজের স্কোপের WARNING-এর লগ; admin → সব
 */
declare(strict_types=1);

require_once __DIR__ . '/_tambih_lib.php';
require_once __DIR__ . '/_layout.php';
$user = require_tambih_user();
$isAdmin = tambih_is_admin($user);

$stF = in_array(($_GET['st'] ?? ''), ['sent', 'failed', 'preview', ''], true) ? (string)($_GET['st'] ?? '') : '';
$from = preg_match('/^\d{4}-\d{2}-\d{2}$/', (string)($_GET['from'] ?? '')) ? (string)$_GET['from'] : date('Y-m-01');
$to   = preg_match('/^\d{4}-\d{2}-\d{2}$/', (string)($_GET['to'] ?? '')) ? (string)$_GET['to'] : date('Y-m-d');
$q    = mb_substr(trim((string)($_GET['q'] ?? '')), 0, 60);

$where = '1=1';
$types = '';
$params = [];

// স্কোপ: w (student_warnings) alias দিয়ে ফিল্টার
$scopeW = tambih_scope_where($user, 'w');
$where .= $scopeW['sql'];
$types .= $scopeW['types'];
$params = array_merge($params, $scopeW['params']);

$where .= ' AND l.sent_at >= ? AND l.sent_at < DATE_ADD(?, INTERVAL 1 DAY)';
$types .= 'ss';
$params[] = $from . ' 00:00:00';
$params[] = $to;
if ($stF !== '') { $where .= ' AND l.status = ?'; $types .= 's'; $params[] = $stF; }
if ($q !== '') {
    $like = '%' . $q . '%';
    $where .= ' AND (l.mobile LIKE ? OR l.message LIKE ? OR s.stu_name LIKE ?)';
    $types .= 'sss';
    array_push($params, $like, $like, $like);
}

$sql = "SELECT l.*, s.stu_name, s.dakhila, c.name AS cls_name, sec.name AS sec_name,
               u.full_name AS sender_name
          FROM warning_sms_logs l
          JOIN student_warnings w ON w.id = l.warning_id
          JOIN students s ON s.dakhila = w.dakhila
          LEFT JOIN classes c ON c.id = w.class_id
          LEFT JOIN sections sec ON sec.id = w.section_id
          LEFT JOIN users u ON u.id = l.sent_by
         WHERE $where
         ORDER BY l.id DESC
         LIMIT 500";
$st = db()->prepare($sql);
if ($types !== '') { $st->bind_param($types, ...$params); }
$st->execute();
$rows = [];
$rr = $st->get_result();
while ($x = $rr->fetch_assoc()) { $rows[] = $x; }
$st->close();

// পরিসংখ্যান
$sumSql = "SELECT l.status, COUNT(*) c FROM warning_sms_logs l
            JOIN student_warnings w ON w.id = l.warning_id
            JOIN students s ON s.dakhila = w.dakhila
            WHERE $where GROUP BY l.status";
$stS = db()->prepare($sumSql);
if ($types !== '') { $stS->bind_param($types, ...$params); }
$stS->execute();
$counts = ['sent' => 0, 'failed' => 0, 'preview' => 0];
$rs = $stS->get_result();
while ($x = $rs->fetch_assoc()) { $counts[$x['status']] = (int)$x['c']; }
$stS->close();

layout_header('তাম্বীহ SMS ইতিহাস', $user);
?>

<div class="cards" style="margin-bottom:14px">
  <div class="card"><div class="k">পাঠানো</div><div class="v"><?= $counts['sent'] ?></div></div>
  <div class="card"><div class="k">ব্যর্থ</div><div class="v"><?= $counts['failed'] ?></div></div>
  <div class="card"><div class="k">প্রিভিউ</div><div class="v"><?= $counts['preview'] ?></div></div>
</div>

<form class="filters" method="get">
  <input type="date" name="from" value="<?= h($from) ?>">
  <input type="date" name="to" value="<?= h($to) ?>">
  <select name="st" onchange="this.form.submit()">
    <option value="">সব অবস্থা</option>
    <?php foreach (['sent' => 'পাঠানো', 'failed' => 'ব্যর্থ', 'preview' => 'প্রিভিউ'] as $k => $v): ?>
      <option value="<?= $k ?>"<?= $stF === $k ? ' selected' : '' ?>><?= $v ?></option>
    <?php endforeach; ?>
  </select>
  <input type="text" name="q" value="<?= h($q) ?>" placeholder="🔍 নম্বর/বার্তা/নাম…" style="min-width:180px">
  <button type="submit">খুঁজুন</button>
  <a class="btn ghost" href="tambih.php">← তাম্বীহ তালিকা</a>
</form>

<?php if (!$rows): ?>
  <p class="muted" style="padding:20px">কোনো SMS লগ পাওয়া যায়নি</p>
<?php else: ?>
<table>
  <thead><tr><th>#</th><th>সময়</th><th>ছাত্র</th><th>নম্বর</th><th>বার্তা</th><th>স্ট্যাটাস</th><th>পাঠিয়েছেন</th><th>উত্তর</th></tr></thead>
  <tbody>
  <?php foreach ($rows as $i => $r): ?>
    <tr>
      <td class="mono"><?= $i + 1 ?></td>
      <td><?= h((string)$r['sent_at']) ?></td>
      <td><a href="tambih_view.php?id=<?= (int)$r['warning_id'] ?>"><?= h((string)$r['stu_name']) ?></a><br>
          <span class="muted" style="font-size:11px"><?= h(trim((string)($r['cls_name'] ?? '') . ' ' . (string)($r['sec_name'] ?? ''))) ?></span></td>
      <td class="mono"><?= h((string)$r['mobile']) ?></td>
      <td style="font-size:12px;max-width:320px"><?= h(mb_substr((string)$r['message'], 0, 140)) ?><?= mb_strlen((string)$r['message']) > 140 ? '…' : '' ?></td>
      <td><?= $r['status'] === 'sent' ? '<span class="badge b-ok">পাঠানো</span>'
           : ($r['status'] === 'failed' ? '<span class="badge b-no">ব্যর্থ</span>'
           : '<span class="badge b-mut">প্রিভিউ</span>') ?></td>
      <td><?= h((string)($r['sender_name'] ?? '—')) ?></td>
      <td class="muted" style="font-size:11px;max-width:200px"><?= h(mb_substr((string)$r['provider_response'], 0, 80)) ?></td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>
<?php endif; ?>
<?php layout_footer(); ?>
