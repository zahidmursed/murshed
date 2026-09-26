<?php
/**
 * admin/import_results.php — পরীক্ষার গড় নম্বর (মাসিক, ১ম সাময়িক, ২য় সাময়িক, বার্ষিক)
 * বাল্ক CSV থেকে ইমপোর্ট অথবা সরাসরি ওয়েব তালিকা থেকে আপডেট।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

$db = db();
$examCols = [
    'avg_num_month' => 'মাসিক পরীক্ষা',
    'avg_num_1st'   => '১ম সাময়িক',
    'avg_num_2nd'   => '২য় সাময়িক',
    'avg_num_final' => 'বার্ষিক/চূড়ান্ত',
];

// CSV আপলোড প্রসেসিং
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $action = (string)($_POST['action'] ?? '');

    if ($action === 'import_csv') {
        $examType = trim((string)($_POST['exam_type'] ?? ''));
        if (!isset($examCols[$examType])) {
            flash('পরীক্ষার ধরন নির্বাচন সঠিক নয়।', 'err');
            redirect('import_results.php');
        }

        if (!isset($_FILES['csv_file']) || !is_uploaded_file($_FILES['csv_file']['tmp_name'])) {
            flash('অনুগ্রহ করে একটি বৈধ CSV ফাইল আপলোড করুন।', 'err');
            redirect('import_results.php');
        }

        $tmpFile = $_FILES['csv_file']['tmp_name'];
        $handle = fopen($tmpFile, 'r');
        if (!$handle) {
            flash('ফাইলটি খোলা যায়নি।', 'err');
            redirect('import_results.php');
        }

        // BOM রিমুভ (Excel UTF-8 BOM)
        $bom = fread($handle, 3);
        if ($bom !== "\xEF\xBB\xBF") {
            rewind($handle);
        }

        $updatedCount = 0;
        $notFoundCount = 0;
        $skippedCount = 0;
        $rowNum = 0;

        $stmtCheck = $db->prepare('SELECT dakhila FROM students WHERE dakhila = ? LIMIT 1');
        $stmtUpdate = $db->prepare("UPDATE students SET $examType = ?, is_edited = 1, updated_at = NOW() WHERE dakhila = ?");

        while (($row = fgetcsv($handle, 1000, ',')) !== false) {
            $rowNum++;
            if (empty($row) || (count($row) === 1 && trim((string)$row[0]) === '')) {
                continue;
            }

            $firstCol = trim((string)$row[0]);
            if ($rowNum === 1 && (
                stripos($firstCol, 'dakhila') !== false ||
                stripos($firstCol, 'দাখিলা') !== false ||
                stripos($firstCol, 'roll') !== false
            )) {
                continue;
            }

            $dakhila = $firstCol;
            $mark = isset($row[1]) ? trim((string)$row[1]) : '';

            if ($dakhila === '') {
                $skippedCount++;
                continue;
            }

            $stmtCheck->bind_param('s', $dakhila);
            $stmtCheck->execute();
            $res = $stmtCheck->get_result();
            if ($res->num_rows === 0) {
                $notFoundCount++;
                continue;
            }

            if (mb_strlen($mark) > 32) {
                $mark = mb_substr($mark, 0, 32);
            }

            $stmtUpdate->bind_param('ss', $mark, $dakhila);
            $stmtUpdate->execute();
            $updatedCount++;
        }
        fclose($handle);
        $msg = "নম্বর ইমপোর্ট সম্পন্ন: $updatedCount জন শিক্ষার্থীর নম্বর আপডেট হয়েছে।";
        if ($notFoundCount > 0) {
            $msg .= " ($notFoundCount জন দাখিলা নম্বরের ছাত্র ডাটাবেজে পাওয়া যায়নি)";
        }
        flash($msg, 'ok');
        redirect('import_results.php');
    }
}

// ক্লাস ও তালিকা প্রিভিউ
$selectedClass = trim((string)($_GET['class'] ?? ''));
$classesRes = $db->query("SELECT DISTINCT class_name FROM students WHERE class_name <> '' ORDER BY class_name ASC");
$allClasses = [];
while ($cr = $classesRes->fetch_assoc()) {
    $allClasses[] = (string)$cr['class_name'];
}

$students = [];
if ($selectedClass !== '') {
    $st = $db->prepare('SELECT dakhila, stu_name, class_name, forik_no, avg_num_month, avg_num_1st, avg_num_2nd, avg_num_final FROM students WHERE class_name = ? ORDER BY CAST(dakhila AS UNSIGNED) ASC, dakhila ASC LIMIT 200');
    $st->bind_param('s', $selectedClass);
    $st->execute();
    $res = $st->get_result();
    while ($r = $res->fetch_assoc()) {
        $students[] = $r;
    }
}

layout_header('পরীক্ষার নম্বর ব্যবস্থাপনা ও ইমপোর্ট', $user);
?>
<div class="cards" style="margin-bottom: 20px;">
  <div class="card" style="grid-column: 1 / -1;">
    <h3 style="margin-top:0;">📤 CSV ফাইল থেকে বাল্ক নম্বর ইমপোর্ট</h3>
    <p style="font-size:13px; color:var(--mut); margin-bottom:14px;">
      এক্সেল বা শিট থেকে ২-কলামের CSV তৈরি করুন: <strong>১ম কলাম: দাখিলা নম্বর</strong>, <strong>২য় কলাম: প্রাপ্ত নম্বর</strong>।<br>
      ইমপোর্ট করার সাথে সাথে অ্যাপে সিঙ্ক করলেই সব শিক্ষকের মোবাইলেও স্বয়ংক্রিয়ভাবে নম্বর চলে যাবে।
    </p>

    <form method="post" enctype="multipart/form-data" style="display:flex; flex-wrap:wrap; gap:12px; align-items:flex-end;">
      <?= csrf_input() ?>
      <input type="hidden" name="action" value="import_csv">

      <div>
        <label style="display:block; font-size:12px; font-weight:bold; margin-bottom:4px;">পরীক্ষার ধরন:</label>
        <select name="exam_type" required style="padding:8px 12px; min-width:180px;">
          <?php foreach ($examCols as $k => $lbl): ?>
            <option value="<?= h($k) ?>"><?= h($lbl) ?></option>
          <?php endforeach; ?>
        </select>
      </div>

      <div>
        <label style="display:block; font-size:12px; font-weight:bold; margin-bottom:4px;">CSV ফাইল (.csv):</label>
        <input type="file" name="csv_file" accept=".csv,text/csv" required style="padding:6px;">
      </div>

      <div>
        <button type="submit" class="btn" onclick="return confirm('নির্বাচিত পরীক্ষার নম্বর আপডেট করতে চান?');">
          📥 নম্বর ইমপোর্ট করুন
        </button>
      </div>
    </form>
  </div>
</div>

<h2>🔍 ক্লাসভিত্তিক ফলাফলের বিবরণী</h2>
<form method="get" class="filters">
  <label style="font-weight:bold; font-size:13px;">ক্লাস নির্বাচন করুন:</label>
  <select name="class" onchange="this.form.submit()">
    <option value="">-- ক্লাস বেছে নিন --</option>
    <?php foreach ($allClasses as $c): ?>
      <option value="<?= h($c) ?>"<?= $selectedClass === $c ? ' selected' : '' ?>><?= h($c) ?></option>
    <?php endforeach; ?>
  </select>
  <?php if ($selectedClass !== ''): ?>
    <a href="import_results.php" class="btn" style="background:#eceff1; color:var(--ink); border-color:#cfd8dc;">রিসেট</a>
  <?php endif; ?>
</form>

<?php if ($selectedClass === ''): ?>
  <p style="color:var(--mut); padding:20px 0;">ফলাফল দেখতে বা যাচাই করতে উপরের ড্রপডাউন থেকে যেকোনো একটি ক্লাস নির্বাচন করুন।</p>
<?php else: ?>
  <p style="font-size:13px; color:var(--mut);">মোট শিক্ষার্থী: <strong><?= count($students) ?></strong> জন (ক্লাস: <?= h($selectedClass) ?>)</p>
  <table>
    <thead>
      <tr>
        <th>দাখিলা</th>
        <th>নাম</th>
        <th>ফরিক</th>
        <th>মাসিক পরীক্ষা</th>
        <th>১ম সাময়িক</th>
        <th>২য় সাময়িক</th>
        <th>বার্ষিক/চূড়ান্ত</th>
        <th>অ্যাকশন</th>
      </tr>
    </thead>
    <tbody>
      <?php if (empty($students)): ?>
        <tr><td colspan="8" style="text-align:center; color:var(--mut); padding:16px;">এই ক্লাসে কোনো শিক্ষার্থী পাওয়া যায়নি।</td></tr>
      <?php else: ?>
        <?php foreach ($students as $st): ?>
          <tr>
            <td><strong><?= h((string)$st['dakhila']) ?></strong></td>
            <td><a href="student.php?dakhila=<?= urlencode((string)$st['dakhila']) ?>"><?= h((string)$st['stu_name']) ?></a></td>
            <td><?= dv($st['forik_no']) ?></td>
            <td><span class="badge <?= trim((string)$st['avg_num_month']) !== '' ? 'b-ok' : 'b-mut' ?>"><?= dv($st['avg_num_month']) ?></span></td>
            <td><span class="badge <?= trim((string)$st['avg_num_1st']) !== '' ? 'b-ok' : 'b-mut' ?>"><?= dv($st['avg_num_1st']) ?></span></td>
            <td><span class="badge <?= trim((string)$st['avg_num_2nd']) !== '' ? 'b-ok' : 'b-mut' ?>"><?= dv($st['avg_num_2nd']) ?></span></td>
            <td><span class="badge <?= trim((string)$st['avg_num_final']) !== '' ? 'b-ok' : 'b-mut' ?>"><?= dv($st['avg_num_final']) ?></span></td>
            <td>
              <a href="student.php?dakhila=<?= urlencode((string)$st['dakhila']) ?>" style="font-size:12px;">সম্পাদনা</a>
            </td>
          </tr>
        <?php endforeach; ?>
      <?php endif; ?>
    </tbody>
  </table>
<?php endif; ?>

<?php layout_footer(); ?>
