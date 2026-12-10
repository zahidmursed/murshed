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
$levelR  = trim((string)($_GET['level'] ?? ''));
$missing = ((string)($_GET['missing'] ?? '')) === '1';
$format  = (string)($_GET['format'] ?? '');
$search  = trim((string)($_GET['q'] ?? ''));
$fatherR = trim((string)($_GET['father'] ?? ''));
$distR   = trim((string)($_GET['dist'] ?? ''));
$thanaR  = trim((string)($_GET['ps'] ?? ''));
$docStat = (string)($_GET['docs'] ?? '');   // '', 'done', 'partial', 'none'

$where  = ['s.deleted_at IS NULL'];
$params = [];
$types  = '';
if ($class !== '') {
    $where[] = 's.class_name = ?';
    $params[] = $class;
    $types .= 's';
}
if ($levelR !== '') {
    $where[] = 's.class_level = ?';
    $params[] = $levelR;
    $types .= 's';
}
// সার্চ — দাখিলা/নাম/ফরিক/মোবাইল/পিতা-মাতার যেকোনো একটিতে
if ($search !== '' && mb_strlen($search) <= 64) {
    $like = '%' . str_replace(['%', '_'], ['\%', '\_'], $search) . '%';
    $where[] = '(s.dakhila LIKE ? OR s.stu_name LIKE ? OR s.stu_name_en LIKE ?'
             . ' OR s.forik_no LIKE ? OR s.guardian_mobile LIKE ?'
             . ' OR s.father_name LIKE ? OR s.mother_name LIKE ?)';
    $types .= str_repeat('s', 7);
    array_push($params, $like, $like, $like, $like, $like, $like, $like);
}
// students.php-এর হিসাব হুবহু অনুসরণ করে পিতা/মাতার নাম ও ঠিকানার ফিল্টার
if ($fatherR !== '' && mb_strlen($fatherR) <= 64) {
    $like = '%' . str_replace(['%', '_'], ['\%', '\_'], $fatherR) . '%';
    $where[] = '(s.father_name LIKE ? OR s.father_name_en LIKE ? OR s.father_name_ar LIKE ?'
             . ' OR s.mother_name LIKE ? OR s.mother_name_en LIKE ? OR s.mother_name_ar LIKE ?)';
    $types .= 'ssssss';
    array_push($params, $like, $like, $like, $like, $like, $like);
}
if ($distR !== '') {
    $where[] = 's.address_dist = ?';
    $params[] = $distR;
    $types .= 's';
}
if ($thanaR !== '') {
    $where[] = 's.address_ps = ?';
    $params[] = $thanaR;
    $types .= 's';
}
// ডক-স্ট্যাটাস ফিল্টার (মোবাইলের ৩/৩-এর ধারণা)
if ($docStat === 'done') {
    $where[] = 's.total_docs >= 3';
} elseif ($docStat === 'partial') {
    $where[] = '(s.total_docs > 0 AND s.total_docs < 3)';
} elseif ($docStat === 'none') {
    $where[] = 's.total_docs = 0';
} elseif ($docStat === 'edited') {
    $where[] = 's.is_edited = 1';
}

$MISSING_REPORT = [
    'class'   => "s.class_name = '' OR s.class_name IS NULL",
    'father'  => "s.father_name = '' OR s.father_name IS NULL",
    'mother'  => "s.mother_name = '' OR s.mother_name IS NULL",
    'mobile'  => "s.guardian_mobile = '' OR s.guardian_mobile IS NULL",
    'birth'   => "s.birth_date = '' OR s.birth_date IS NULL",
    'addr'    => "s.address_vill = '' OR s.address_vill IS NULL",
    'en'      => "s.stu_name_en = '' OR s.stu_name_en IS NULL",
    'ar'      => "s.stu_name_ar = '' OR s.stu_name_ar IS NULL",
    'result'  => "s.avg_num_final = '' OR s.avg_num_final IS NULL",
    'photo'   => "s.is_captured = 0",
    'doc'     => "s.total_docs < 3",
];
$rawMissing = (string)($_GET['missing'] ?? '');
if ($rawMissing !== '' && $rawMissing !== '0') {
    if (isset($MISSING_REPORT[$rawMissing])) {
        $where[] = '(' . $MISSING_REPORT[$rawMissing] . ')';
    } else {
        $where[] = 's.total_docs < 3';
    }
}
$w = implode(' AND ', $where);

$select = "SELECT s.dakhila, s.stu_name, s.stu_name_en, s.stu_name_ar,
                  s.class_name, s.class_level, s.forik_no, s.father_name,
                  s.father_name_en, s.father_name_ar, s.mother_name,
                  s.mother_name_en, s.mother_name_ar, s.guardian_mobile,
                  s.dakhila_year, s.marhala, s.exam_year, s.birth_date,
                  s.birth_certificate_no, s.avg_num_month, s.avg_num_1st,
                  s.avg_num_2nd, s.avg_num_final, s.address_vill, s.address_po,
                  s.address_ps, s.address_dist, s.total_docs, s.updated_at, s.is_edited,
                  MAX(CASE WHEN d.doc_type = 'PHOTO' AND d.deleted_at IS NULL THEN 1 ELSE 0 END) AS has_photo,
                  MAX(CASE WHEN d.doc_type = 'BIRTH' AND d.deleted_at IS NULL THEN 1 ELSE 0 END) AS has_birth,
                  MAX(CASE WHEN d.doc_type = 'FORM'  AND d.deleted_at IS NULL THEN 1 ELSE 0 END) AS has_form,
                  MAX(CASE WHEN d.deleted_at IS NULL AND d.is_verified = 1 THEN 1 ELSE 0 END) AS any_verified
             FROM students s
             LEFT JOIN documents d ON d.dakhila = s.dakhila
            WHERE $w
            GROUP BY s.dakhila, s.stu_name, s.stu_name_en, s.stu_name_ar,
                     s.class_name, s.class_level, s.forik_no, s.father_name,
                     s.father_name_en, s.father_name_ar, s.mother_name,
                     s.mother_name_en, s.mother_name_ar, s.guardian_mobile,
                     s.dakhila_year, s.marhala, s.exam_year, s.birth_date,
                     s.birth_certificate_no, s.avg_num_month, s.avg_num_1st,
                     s.avg_num_2nd, s.avg_num_final, s.address_vill, s.address_po,
                     s.address_ps, s.address_dist, s.total_docs, s.updated_at, s.is_edited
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
    fputcsv($out, ['Dakhila', 'Name', 'NameEn', 'NameAr', 'Class', 'Level', 'Forik',
        'Father', 'FatherEn', 'FatherAr', 'Mother', 'MotherEn', 'MotherAr',
        'Mobile', 'DakhilaYear', 'Marhala', 'ExamYear', 'BirthDate', 'BirthCert',
        'AvgMonth', 'Avg1st', 'Avg2nd', 'AvgFinal',
        'Vill', 'PO', 'PS', 'Dist',
        'Photo', 'Birth', 'Form', 'MissingCount', 'Verified', 'Edited', 'LastUpdate']);
    while ($r = $res->fetch_assoc()) {
        $missingCount = 3 - ((int)$r['has_photo'] + (int)$r['has_birth'] + (int)$r['has_form']);
        fputcsv($out, [
            csv_safe((string)$r['dakhila']),
            csv_safe((string)$r['stu_name']),
            csv_safe((string)$r['stu_name_en']),
            csv_safe((string)$r['stu_name_ar']),
            csv_safe((string)$r['class_name']),
            csv_safe((string)$r['class_level']),
            csv_safe((string)$r['forik_no']),
            csv_safe((string)$r['father_name']),
            csv_safe((string)$r['father_name_en']),
            csv_safe((string)$r['father_name_ar']),
            csv_safe((string)$r['mother_name']),
            csv_safe((string)$r['mother_name_en']),
            csv_safe((string)$r['mother_name_ar']),
            csv_safe((string)$r['guardian_mobile']),
            csv_safe((string)$r['dakhila_year']),
            csv_safe((string)$r['marhala']),
            csv_safe((string)$r['exam_year']),
            csv_safe((string)$r['birth_date']),
            csv_safe((string)$r['birth_certificate_no']),
            csv_safe((string)$r['avg_num_month']),
            csv_safe((string)$r['avg_num_1st']),
            csv_safe((string)$r['avg_num_2nd']),
            csv_safe((string)$r['avg_num_final']),
            csv_safe((string)$r['address_vill']),
            csv_safe((string)$r['address_po']),
            csv_safe((string)$r['address_ps']),
            csv_safe((string)$r['address_dist']),
            (int)$r['has_photo'] === 1 ? 'yes' : 'no',
            (int)$r['has_birth'] === 1 ? 'yes' : 'no',
            (int)$r['has_form'] === 1 ? 'yes' : 'no',
            $missingCount,
            (int)$r['any_verified'] === 1 ? 'yes' : 'no',
            (int)$r['is_edited'] === 1 ? 'yes' : 'no',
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
      ORDER BY " . sql_class_order('class_name'))->fetch_all(MYSQLI_ASSOC);

$csvQuery = http_build_query(array_filter([
    'class'   => $class,
    'missing' => $missing ? '1' : '',
    'docs'    => $docStat,
    'q'       => $search,
    'format'  => 'csv',
]));

$zipQueryPhotos = http_build_query(array_filter([
    'class' => $class,
    'type'  => 'PHOTO',
    'docs'  => $docStat,
    'q'     => $search,
]));

$zipQueryAll = http_build_query(array_filter([
    'class' => $class,
    'type'  => 'ALL',
    'docs'  => $docStat,
    'q'     => $search,
]));

layout_header('রিপোর্ট', $user);
?>
<form class="filters" method="get">
  <input type="text" name="q" value="<?= h($search) ?>" placeholder="🔍 দাখিলা/নাম/ফরিক/মোবাইল…" style="min-width:230px">
  <select name="class">
    <option value="">সব ক্লাস</option>
    <?php foreach ($classes as $c): $cn = (string)$c['class_name']; ?>
      <option value="<?= h($cn) ?>"<?= $cn === $class ? ' selected' : '' ?>><?= h($cn) ?></option>
    <?php endforeach; ?>
  </select>
  <select name="docs">
    <option value="">সব ডক-স্ট্যাটাস</option>
    <option value="done"<?= $docStat === 'done' ? ' selected' : '' ?>>৩/৩ সম্পূর্ণ</option>
    <option value="partial"<?= $docStat === 'partial' ? ' selected' : '' ?>>আংশিক (১-২)</option>
    <option value="none"<?= $docStat === 'none' ? ' selected' : '' ?>>কোনো ডক নেই</option>
  </select>
  <label><input type="checkbox" name="missing" value="1"<?= $missing ? ' checked' : '' ?>> শুধু অসম্পূর্ণ</label>
  <button type="submit">দেখুন</button>
  <?php if ($search !== '' || $class !== '' || $docStat !== '' || $missing): ?>
    <a class="btn ghost" href="report.php">ফিল্টার মুছুন</a>
  <?php endif; ?>
  <a class="btn" href="report.php?<?= h($csvQuery) ?>">⬇ CSV নামান</a>
  <a class="btn ghost" href="download_zip.php?<?= h($zipQueryPhotos) ?>" title="বর্তমান তালিকার শিক্ষার্থীদের পাসপোর্ট ছবি এক জিপ ফাইলে নামান">🖼️ ছবি (ZIP)</a>
  <a class="btn ghost" href="download_zip.php?<?= h($zipQueryAll) ?>" title="সব ধরনের ডকুমেন্ট (ছবি, জন্মনিবন্ধন, ফরম) এক জিপে নামান">📁 সব ডক (ZIP)</a>
</form>

<div class="cards">
  <div class="card"><div class="k">স্কোপে ছাত্র</div><div class="v"><?= (int)$sum['total'] ?></div></div>
  <div class="card"><div class="k">ছবি হয়েছে</div><div class="v"><?= (int)$sum['photo'] ?></div>
    <div class="s"><?= h(pct((int)$sum['photo'], (int)$sum['total'])) ?></div></div>
  <div class="card"><div class="k">৩/৩ সম্পূর্ণ</div><div class="v"><?= (int)$sum['complete'] ?></div></div>
  <div class="card"><div class="k">অসম্পূর্ণ</div><div class="v"><?= max(0, (int)$sum['total'] - (int)$sum['complete']) ?></div></div>
</div>

<h2>প্রিভিউ (প্রথম ১০০ রো — পূর্ণ তালিকা CSV-তে)</h2>
<p class="muted" style="margin:4px 0 8px;font-size:13px">
  মোবাইলের রিপোর্ট ফরমের সব তথ্য: নাম (বাংলা/English/عربي), পিতা-মাতা,
  ঠিকানা, নম্বর, জন্ম ও পরীক্ষার তথ্য — সবকিছু CSV-তে আসে।
</p>
<table>
  <thead><tr>
    <th>দাখিলা</th><th>নাম</th><th>নাম (En)</th><th>ক্লাস</th><th>ফরিক</th>
    <th>পিতা</th><th>মাতা</th><th>মোবাইল</th>
    <th>PHOTO</th><th>BIRTH</th><th>FORM</th><th>বাকি</th><th>আপডেট</th>
  </tr></thead>
  <tbody>
  <?php foreach ($preview as $r):
      $m = 3 - ((int)$r['has_photo'] + (int)$r['has_birth'] + (int)$r['has_form']); ?>
    <tr>
      <td><a href="student.php?dakhila=<?= urlencode((string)$r['dakhila']) ?>"><b><?= h((string)$r['dakhila']) ?></b></a>
        <?= (int)$r['is_edited'] === 1 ? '<br><span class="badge b-mut">সম্পাদিত</span>' : '' ?></td>
      <td><?= h((string)$r['stu_name']) ?><?= dv($r['stu_name_en']) !== '—' ? '<br><span class="muted" style="font-size:12px">' . dv($r['stu_name_en']) . '</span>' : '' ?></td>
      <td><?= dv($r['stu_name_en']) ?></td>
      <td><?= h((string)$r['class_name']) ?></td>
      <td><?= h((string)$r['forik_no']) ?></td>
      <td><?= h((string)$r['father_name']) ?></td>
      <td><?= dv($r['mother_name']) ?></td>
      <td><?= h((string)$r['guardian_mobile']) ?></td>
      <td><?= (int)$r['has_photo'] === 1 ? '✓' : '—' ?></td>
      <td><?= (int)$r['has_birth'] === 1 ? '✓' : '—' ?></td>
      <td><?= (int)$r['has_form'] === 1 ? '✓' : '—' ?></td>
      <td><?= $m > 0 ? '<span class="badge b-wait">' . $m . '</span>' : '<span class="badge b-ok">0</span>' ?></td>
      <td><?= dt((string)$r['updated_at']) ?></td>
    </tr>
  <?php endforeach; ?>
  <?php if (!$preview): ?>
    <tr><td colspan="13" class="muted">কোনো রেকর্ড নেই।</td></tr>
  <?php endif; ?>
  </tbody>
</table>
<?php layout_footer(); ?>
