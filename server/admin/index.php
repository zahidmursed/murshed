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
            COALESCE(SUM(total_docs), 0) AS docs
       FROM students WHERE deleted_at IS NULL")->fetch_assoc();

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

layout_header('ড্যাশবোর্ড', $user);
?>
<div class="cards">
  <div class="card"><div class="k">মোট ছাত্র</div><div class="v"><?= (int)$tot['total'] ?></div>
    <div class="s">সক্রিয় (deleted নয়)</div></div>
  <div class="card"><div class="k">ছবি তোলা হয়েছে</div><div class="v"><?= (int)$tot['captured'] ?></div>
    <div class="s"><?= h(pct((int)$tot['captured'], (int)$tot['total'])) ?> সম্পন্ন</div></div>
  <div class="card"><div class="k">ছবি বাকি</div>
    <div class="v"><?= (int)$tot['total'] - (int)$tot['captured'] ?></div>
    <div class="s">তোলা বাকি শিক্ষার্থী</div></div>
  <div class="card"><div class="k">সম্পূর্ণ (৩/৩ ডক)</div><div class="v"><?= (int)$tot['complete'] ?></div>
    <div class="s"><?= h(pct((int)$tot['complete'], (int)$tot['total'])) ?></div></div>
  <div class="card"><div class="k">সার্ভারে ডক</div><div class="v"><?= $docsTotal ?></div>
    <div class="s"><?= h(human_size($docsBytes)) ?> মোট ফাইল</div></div>
  <div class="card"><div class="k">যাচাই বাকি</div><div class="v"><?= $docsUnverified ?></div>
    <div class="s">admin-approve (is_verified) বাকি</div></div>
</div>

<h2>ডকুমেন্ট স্লট</h2>
<table>
  <thead><tr><th>স্লট</th><th>সার্ভারে আছে</th><th>যাচাই হয়েছে</th><th>মোট আকার</th></tr></thead>
  <tbody>
  <?php foreach ($docByType as $type => $r): ?>
    <tr>
      <td><b><?= h($type) ?></b></td>
      <td><?= $r === null ? '0' : (int)$r['c'] ?></td>
      <td><?= $r === null ? '—' : (int)$r['v'] . ' / ' . (int)$r['c'] ?></td>
      <td><?= $r === null ? '—' : h(human_size((int)$r['bytes'])) ?></td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>

<h2>শেষ সিঙ্ক</h2>
<p class="muted">
  <?php if ($lastSync): ?>
    <?= h((string)($lastSync['full_name'] ?? '—')) ?> ·
    ডিভাইস <?= h((string)$lastSync['device_id']) ?> ·
    <?= h((string)$lastSync['synced_at']) ?> ·
    students_rev=<?= (int)$lastSync['students_rev'] ?> ·
    documents_rev=<?= (int)$lastSync['documents_rev'] ?> ·
    ব্যর্থ=<?= (int)$lastSync['failures'] ?>
  <?php else: ?>
    এখনো কোনো সিঙ্ক-সেশন নেই (অ্যাপ থেকে লগইন করে সিঙ্ক করলে এখানে দেখা যাবে)।
  <?php endif; ?>
  · ছবি পাঠিয়েছেন এমন ইউজার: <?= $uploaders ?>
</p>

<h2>ক্লাসভিত্তিক অগ্রগতি</h2>
<table>
  <thead><tr><th>ক্লাস</th><th>মোট</th><th>ছবি</th><th>প্রগ্রেস</th><th>ডক (স্লট-মোট)</th><th>৩/৩</th><th></th></tr></thead>
  <tbody>
  <?php foreach ($byClass as $c): $t = (int)$c['total']; $cap = (int)$c['captured']; ?>
    <tr>
      <td><?= h((string)($c['class_name'] === '' || $c['class_name'] === null ? '(ক্লাস নেই)' : $c['class_name'])) ?></td>
      <td><?= $t ?></td>
      <td><?= $cap ?></td>
      <td><div class="bar"><i style="width:<?= $t > 0 ? (int)round($cap * 100 / $t) : 0 ?>%"></i></div></td>
      <td><?= (int)$c['docs'] ?></td>
      <td><?= (int)$c['complete'] ?></td>
      <td><a href="students.php?class=<?= urlencode((string)$c['class_name']) ?>&amp;missing=1">বাকিরা →</a></td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>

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
