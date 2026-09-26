<?php
/**
 * admin/report_form.php — একজন ছাত্রের প্রিন্টযোগ্য রিপোর্ট ফরম।
 *
 * মোবাইলের `student_report_screen.dart` + `report_form_print_view.dart`-এর
 * ওয়েব-সমানতা: একই ক্রম, ছবি-সহ ৩টি ডক, স্বাক্ষর-ঘর ও প্রিন্ট CSS।
 * `?photo=0` দিলে ডক-ছবিগুলো লুকানো হয় (টেক্সট-ওলো প্রিন্ট)।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
$user = require_admin_panel();

$dakhila = trim((string)($_GET['dakhila'] ?? ''));
if ($dakhila === '' || mb_strlen($dakhila) > 64) {
    http_response_code(400);
    exit('দাখিলা নম্বর সঠিক নয়।');
}
$withPhoto = ((string)($_GET['photo'] ?? '1')) !== '0';

$st = db()->prepare('SELECT * FROM students WHERE dakhila = ? LIMIT 1');
$st->bind_param('s', $dakhila);
$st->execute();
$s = $st->get_result()->fetch_assoc();
if (!$s) {
    http_response_code(404);
    exit('ছাত্র পাওয়া যায়নি।');
}

$st = db()->prepare(
    "SELECT d.* FROM documents d
       WHERE d.dakhila = ? AND d.deleted_at IS NULL
      ORDER BY FIELD(d.doc_type, 'PHOTO', 'BIRTH', 'FORM')");
$st->bind_param('s', $dakhila);
$st->execute();
$docs = [];
foreach ($st->get_result()->fetch_all(MYSQLI_ASSOC) as $row) {
    $docs[(string)$row['doc_type']] = $row;
}

/** ডক-ছবির এমবেড করা data-URI — ফাইল না থাকলে null। */
function doc_img(array $doc): ?string
{
    $abs = upload_abs_path($doc['storage_path'] ?? null);
    if ($abs === null) {
        return null;
    }
    $mime = (string)($doc['mime_type'] ?? '');
    if ($mime === '' || strpos($mime, 'image/') !== 0) {
        return null;
    }
    $data = @file_get_contents($abs);
    if ($data === false || strlen($data) === 0) {
        return null;
    }
    return 'data:' . $mime . ';base64,' . base64_encode($data);
}

$address = trim(implode(', ', array_filter([
    (string)$s['address_vill'], (string)$s['address_po'],
    (string)$s['address_ps'], (string)$s['address_dist'],
], static fn($v) => trim($v) !== '')));

$docCount = count($docs);
$e = static fn($v) => h((string)$v);
$dl = static fn($v) => (trim((string)$v) === '' ? '—' : h((string)$v));
?>
<!doctype html>
<html lang="bn">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>রিপোর্ট ফরম · <?= $e($dakhila) ?></title>
<link rel="stylesheet" href="style.css">
<style>
  body { background: #fff; }
  .sheet { max-width: 900px; margin: 0 auto; padding: 16px; }
  .toolbar { max-width: 900px; margin: 0 auto; padding: 10px 16px 0;
    display: flex; gap: 8px; flex-wrap: wrap; }
  .rf-head { display: flex; justify-content: space-between; align-items: flex-start;
    border-bottom: 2px solid var(--teal-2); padding-bottom: 10px; margin-bottom: 14px; }
  .rf-head h1 { margin: 0; font-size: 20px; }
  /* --- প্রতিষ্ঠান-ব্র্যান্ডিং (প্রিন্টেও থাকে) --- */
  .rf-brand { display: flex; align-items: center; gap: 12px; }
  .rf-logo { width: 58px; height: 58px; flex: 0 0 58px; border-radius: 12px;
    display: flex; align-items: center; justify-content: center; font-size: 30px;
    background: linear-gradient(140deg, #e0f2f1, #b2dfdb);
    border: 1px solid #80cbc4; }
  .rf-brand-t h1 { font-size: 19px; line-height: 1.25; }
  .rf-brand-t .rf-sub { color: var(--teal-2); font-size: 13px; font-weight: 600; }
  .rf-brand-t .rf-meta { color: var(--mut); font-size: 12px; margin-top: 2px; }
  .rf-id { text-align: right; }
  .rf-id .rf-no { font-size: 19px; font-weight: 700; }
  .rf-id .rf-lbl { color: var(--mut); font-size: 12px; }
  /* ছোট প্রিন্টে লোগো-টেক্সট ঠিক থাকে */
  @media print {
    .rf-logo { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
  }
  .rf-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(280px, 1fr));
    gap: 10px; margin-bottom: 14px; }
  .rf-box { border: 1px solid var(--line); border-radius: 10px; padding: 8px 10px; }
  .rf-box h2 { margin: 0 0 6px; font-size: 14px; color: var(--teal-2); }
  .rf-row { display: grid; grid-template-columns: 130px 1fr; gap: 3px 8px; font-size: 13px; }
  .rf-row span:first-child { color: var(--mut); }
  .rf-docs { display: grid; grid-template-columns: repeat(3, 1fr); gap: 12px; }
  .rf-doc { border: 1px solid var(--line); border-radius: 10px; padding: 8px; text-align: center; }
  .rf-doc img { max-width: 100%; height: 190px; object-fit: contain; border-radius: 6px; }
  .rf-doc .none { color: var(--mut); font-size: 13px; padding: 60px 0; }
  .rf-sign { display: grid; grid-template-columns: repeat(3, 1fr); gap: 20px;
    margin-top: 40px; font-size: 13px; text-align: center; }
  .rf-sign div { border-top: 1px solid var(--ink); padding-top: 5px; }
  @media print {
    .toolbar, .foot { display: none !important; }
    .rf-doc { page-break-inside: avoid; }
    body { font-size: 12px; }
  }
</style>
</head>
<body>
<div class="toolbar">
  <a class="btn ghost" href="student.php?dakhila=<?= urlencode($dakhila) ?>">← ছাত্র-পাতায় ফিরুন</a>
  <button onclick="window.print()">🖨 প্রিন্ট / PDF সংরক্ষণ</button>
  <a class="btn ghost" href="report_form.php?dakhila=<?= urlencode($dakhila) ?>&amp;photo=<?= $withPhoto ? '0' : '1' ?>">
    <?= $withPhoto ? 'ছবি লুকান (টেক্সট-ওলো)' : 'ছবি দেখান' ?></a>
</div>

<div class="sheet">
  <div class="rf-head">
    <div class="rf-brand">
      <span class="rf-logo" aria-hidden="true">📸</span>
      <div class="rf-brand-t">
        <h1>শিক্ষার্থী রিপোর্ট ফরম</h1>
        <div class="rf-sub">দাখিলা ক্যাম্পাস · ছাত্র তথ্য ও ডকুমেন্ট</div>
        <div class="rf-meta">
          <?= $e($s['class_name'] !== '' ? (string)$s['class_name'] : 'ক্লাস উল্লেখ নেই') ?>
          <?= trim((string)$s['marhala']) !== '' ? ' · ' . $e((string)$s['marhala']) : '' ?>
        </div>
      </div>
    </div>
    <div class="rf-id">
      <div class="rf-lbl">দাখিলা নম্বর</div>
      <div class="rf-no"><?= $e($dakhila) ?></div>
      <span class="badge b-<?= $docCount >= 3 ? 'ok' : 'wait' ?>">ডক <?= $docCount ?>/3</span>
      <div class="rf-lbl" style="margin-top:4px">তৈরি: <?= $e(date('Y-m-d')) ?></div>
    </div>
  </div>

  <div class="rf-grid">
    <div class="rf-box"><h2>পরিচয়</h2>
      <div class="rf-row">
        <span>নাম (বাংলা)</span><span><b><?= $dl($s['stu_name']) ?></b></span>
        <span>নাম (English)</span><span><?= $dl($s['stu_name_en']) ?></span>
        <span>নাম (عربي)</span><span><?= $dl($s['stu_name_ar']) ?></span>
        <span>ক্লাস / লেভেল</span><span><?= $dl($s['class_name']) ?> · <?= $dl($s['class_level']) ?></span>
        <span>ফরিক</span><span><?= $dl($s['forik_no']) ?></span>
        <span>দাখিলা বছর</span><span><?= $dl($s['dakhila_year']) ?></span>
      </div></div>

    <div class="rf-box"><h2>পরিবার ও যোগাযোগ</h2>
      <div class="rf-row">
        <span>পিতা</span><span><?= $dl($s['father_name']) ?></span>
        <span>পিতা (English)</span><span><?= $dl($s['father_name_en']) ?></span>
        <span>মাতা</span><span><?= $dl($s['mother_name']) ?></span>
        <span>মাতা (English)</span><span><?= $dl($s['mother_name_en']) ?></span>
        <span>অভিভাবক</span><span><?= $dl($s['guardian_mobile']) ?></span>
        <span>ঠিকানা</span><span><?= $address === '' ? '—' : h($address) ?></span>
      </div></div>

    <div class="rf-box"><h2>জন্ম ও নম্বর</h2>
      <div class="rf-row">
        <span>জন্ম তারিখ</span><span><?= $dl($s['birth_date']) ?></span>
        <span>জন্মসনদ নং</span><span><?= $dl($s['birth_certificate_no']) ?></span>
        <span>মারহালা</span><span><?= $dl($s['marhala']) ?></span>
        <span>পরীক্ষার বছর</span><span><?= $dl($s['exam_year']) ?></span>
        <span>মাসিক</span><span><?= $dl($s['avg_num_month']) ?></span>
        <span>প্রথম সাময়িক</span><span><?= $dl($s['avg_num_1st']) ?></span>
        <span>দ্বিতীয় সাময়িক</span><span><?= $dl($s['avg_num_2nd']) ?></span>
        <span>বার্ষিক</span><span><?= $dl($s['avg_num_final']) ?></span>
      </div></div>
  </div>

  <h2>ডকুমেন্ট (<?= $docCount ?>/৩)</h2>
  <div class="rf-docs">
    <?php
    $labels = ['PHOTO' => '📷 ছবি', 'BIRTH' => '📜 জন্মসনদ', 'FORM' => '📝 ফরম'];
    foreach ($labels as $type => $label):
        $d = $docs[$type] ?? null;
        $img = ($withPhoto && $d !== null) ? doc_img($d) : null;
    ?>
      <div class="rf-doc">
        <div style="font-weight:700;font-size:13px;margin-bottom:6px"><?= h($label) ?></div>
        <?php if ($img !== null): ?>
          <img src="<?= $img ?>" alt="<?= h($type) ?>">
          <div style="font-size:11px;color:var(--mut);margin-top:4px">যাচাই: <?= ((int)$d['is_verified'] === 1) ? 'হ্যাঁ ✓' : 'না' ?></div>
        <?php elseif ($d !== null): ?>
          <div class="none">📄 ফাইল আছে (ছবি নয়)</div>
        <?php else: ?>
          <div class="none">সার্ভারে আসেনি</div>
        <?php endif; ?>
      </div>
    <?php endforeach; ?>
  </div>

  <div class="rf-sign">
    <div>ছাত্রের স্বাক্ষর</div>
    <div>শিক্ষকের স্বাক্ষর</div>
    <div>প্রধানের স্বাক্ষর</div>
  </div>
</div>
</body>
</html>
