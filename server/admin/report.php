<?php
/**
 * admin/report.php — অগ্রগতি/মিসিং রিপোর্ট। `?format=csv` দিলে Excel-বান্ধব CSV
 * (UTF-8 BOM, ফর্মুলা-ইনজেকশন sanitized) স্ট্রিম হয় (পুরো রোস্টার, মেমোরি-নিরাপদ)।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

$class   = trim((string)($_GET['class'] ?? ''));
$missing = ((string)($_GET['missing'] ?? '')) === '1';
$format  = (string)($_GET['format'] ?? '');

$where  = ['s.deleted_at IS NULL'];
$params = [];
$types  = '';
if ($class !== '') {
    $where[] = 's.class_name = ?';
    $params[] = $class;
    $types .= 's';
}
if ($missing) {
    $where[] = 's.total_docs < 3';
}
$w = implode(' AND ', $where);

$select = "SELECT s.dakhila, s.stu_name, s.class_name, s.forik_no, s.father_name,
                  s.guardian_mobile, s.total_docs, s.updated_at,
                  MAX(CASE WHEN d.doc_type = 'PHOTO' AND d.deleted_at IS NULL THEN 1 ELSE 0 END) AS has_photo,
                  MAX(CASE WHEN d.doc_type = 'BIRTH' AND d.deleted_at IS NULL THEN 1 ELSE 0 END) AS has_birth,
                  MAX(CASE WHEN d.doc_type = 'FORM'  AND d.deleted_at IS NULL THEN 1 ELSE 0 END) AS has_form,
                  MAX(CASE WHEN d.deleted_at IS NULL AND d.is_verified = 1 THEN 1 ELSE 0 END) AS any_verified
             FROM students s
             LEFT JOIN documents d ON d.dakhila = s.dakhila
            WHERE $w
            GROUP BY s.dakhila, s.stu_name, s.class_name, s.forik_no, s.father_name,
                     s.guardian_mobile, s.total_docs, s.updated_at
            ORDER BY CAST(s.dakhila AS UNSIGNED), s.dakhila";

// ------------------------------------------------------------------ CSV ----
if ($format === 'csv') {
    $stmt = db()->prepare($select);
    if ($params) {
        $stmt->bind_param($types, ...$params);
    }
    $stmt->execute();
    $res = $stmt->get_result();

    header('Content-Type: text/csv; charset=utf-8');
    header('Content-Disposition: attachment; filename="dakhila_report_' . date('Ymd-His') . '.csv"');
    header('X-Content-Type-Options: nosniff');

    $out = fopen('php://output', 'wb');
    fwrite($out, "\xEF\xBB\xBF");   // BOM — Excel-এ বাংলা ঠিক দেখায়
    fputcsv($out, ['Dakhila', 'Name', 'Class', 'Forik', 'Father', 'Mobile',
        'Photo', 'Birth', 'Form', 'MissingCount', 'Verified', 'LastUpdate']);
    while ($r = $res->fetch_assoc()) {
        $missingCount = 3 - ((int)$r['has_photo'] + (int)$r['has_birth'] + (int)$r['has_form']);
        fputcsv($out, [
            csv_safe((string)$r['dakhila']),
            csv_safe((string)$r['stu_name']),
            csv_safe((string)$r['class_name']),
            csv_safe((string)$r['forik_no']),
            csv_safe((string)$r['father_name']),
            csv_safe((string)$r['guardian_mobile']),
            (int)$r['has_photo'] === 1 ? 'yes' : 'no',
            (int)$r['has_birth'] === 1 ? 'yes' : 'no',
            (int)$r['has_form'] === 1 ? 'yes' : 'no',
            $missingCount,
            (int)$r['any_verified'] === 1 ? 'yes' : 'no',
            (string)$r['updated_at'],
        ]);
    }
    fclose($out);
    exit;
}

// ------------------------------------------------------------ সারসংক্ষেপ ----
$stmt = db()->prepare(
    "SELECT COUNT(*) AS total,
            COALESCE(SUM(s.is_captured = 1), 0) AS photo,
            COALESCE(SUM(s.total_docs >= 3), 0) AS complete
       FROM students s WHERE $w");
if ($params) {
    $stmt->bind_param($types, ...$params);
}
$stmt->execute();
$sum = $stmt->get_result()->fetch_assoc();

$stmt = db()->prepare($select . ' LIMIT 100');
if ($params) {
    $stmt->bind_param($types, ...$params);
}
$stmt->execute();
$preview = $stmt->get_result()->fetch_all(MYSQLI_ASSOC);

$classes = db()->query(
    "SELECT DISTINCT class_name FROM students
      WHERE deleted_at IS NULL AND class_name IS NOT NULL AND class_name <> ''
      ORDER BY class_name")->fetch_all(MYSQLI_ASSOC);

$csvQuery = http_build_query(array_filter([
    'class'   => $class,
    'missing' => $missing ? '1' : '',
    'format'  => 'csv',
]));

layout_header('রিপোর্ট', $user);
?>
<form class="filters" method="get">
  <select name="class">
    <option value="">সব ক্লাস</option>
    <?php foreach ($classes as $c): $cn = (string)$c['class_name']; ?>
      <option value="<?= h($cn) ?>"<?= $cn === $class ? ' selected' : '' ?>><?= h($cn) ?></option>
    <?php endforeach; ?>
  </select>
  <label><input type="checkbox" name="missing" value="1"<?= $missing ? ' checked' : '' ?>> শুধু অসম্পূর্ণ (৩ ডকের কম)</label>
  <button type="submit">দেখুন</button>
  <a class="btn" href="report.php?<?= h($csvQuery) ?>">⬇ CSV নামান</a>
</form>

<div class="cards">
  <div class="card"><div class="k">স্কোপে ছাত্র</div><div class="v"><?= (int)$sum['total'] ?></div></div>
  <div class="card"><div class="k">ছবি হয়েছে</div><div class="v"><?= (int)$sum['photo'] ?></div>
    <div class="s"><?= h(pct((int)$sum['photo'], (int)$sum['total'])) ?></div></div>
  <div class="card"><div class="k">৩/৩ সম্পূর্ণ</div><div class="v"><?= (int)$sum['complete'] ?></div></div>
  <div class="card"><div class="k">অসম্পূর্ণ</div><div class="v"><?= max(0, (int)$sum['total'] - (int)$sum['complete']) ?></div></div>
</div>

<h2>প্রিভিউ (প্রথম ১০০ রো — পূর্ণ তালিকা CSV-তে)</h2>
<table>
  <thead><tr><th>দাখিলা</th><th>নাম</th><th>ক্লাস</th><th>ফরিক</th><th>পিতা</th><th>মোবাইল</th>
    <th>PHOTO</th><th>BIRTH</th><th>FORM</th><th>বাকি</th><th>আপডেট</th></tr></thead>
  <tbody>
  <?php foreach ($preview as $r):
      $m = 3 - ((int)$r['has_photo'] + (int)$r['has_birth'] + (int)$r['has_form']); ?>
    <tr>
      <td><a href="student.php?dakhila=<?= urlencode((string)$r['dakhila']) ?>"><b><?= h((string)$r['dakhila']) ?></b></a></td>
      <td><?= h((string)$r['stu_name']) ?></td>
      <td><?= h((string)$r['class_name']) ?></td>
      <td><?= h((string)$r['forik_no']) ?></td>
      <td><?= h((string)$r['father_name']) ?></td>
      <td><?= h((string)$r['guardian_mobile']) ?></td>
      <td><?= (int)$r['has_photo'] === 1 ? '✓' : '—' ?></td>
      <td><?= (int)$r['has_birth'] === 1 ? '✓' : '—' ?></td>
      <td><?= (int)$r['has_form'] === 1 ? '✓' : '—' ?></td>
      <td><?= $m > 0 ? '<span class="badge b-wait">' . $m . '</span>' : '<span class="badge b-ok">0</span>' ?></td>
      <td><?= dt((string)$r['updated_at']) ?></td>
    </tr>
  <?php endforeach; ?>
  <?php if (!$preview): ?>
    <tr><td colspan="11" class="muted">কোনো রেকর্ড নেই।</td></tr>
  <?php endif; ?>
  </tbody>
</table>
<?php layout_footer(); ?>
