<?php
/**
 * admin/student.php — একজন ছাত্রের পূর্ণ পাতা: তথ্য + ৩টি ডক-স্লট (থাম্বনেইল,
 * মেটাডেটা, যাচাই/বাতিল, নরম-মুছে ফেলা/ফিরিয়ে আনা) + ফোনে না-থাকা ডক-রেজিস্ট্রি।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/_audit_lib.php';
$user = require_admin_panel();

$dakhila = trim((string)($_GET['dakhila'] ?? ''));
if ($dakhila === '' || mb_strlen($dakhila) > 64) {
    http_response_code(400);
    exit('দাখিলা নম্বর সঠিক নয়।');
}

// ---------------------------------------------------------- অ্যাকশন (POST) --
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $action = (string)($_POST['action'] ?? '');
    $docId  = (int)($_POST['doc_id'] ?? 0);

    // ---- ছাত্রের তথ্য সম্পাদনা (মোবাইলের ফরমের মতো সব ফিল্ড) ----
    if ($action === 'save_student') {
        $F = student_editable_fields();
        // পোস্টে না-থাকা ফিল্ড যেন ভুলে ডেটা মুছে না যায়: শুধু পাওয়া
        // ফিল্ডগুলোই আপডেট করি (partial update)। অ্যাপের ফর্ম সব পাঠায়,
        // তবু কোনো কারণে কম এলেও পুরনো মান অক্ষত থাকবে।
        $sets = [];
        $types = '';
        $vals  = [];
        $changes = [];
        // ইংরেজি-নামের ফিল্ড — মোবাইলের মতো প্রতিটি শব্দের প্রথম অক্ষর বড় হয়
        $capFields = [
            'stu_name_en' => 1, 'father_name_en' => 1, 'mother_name_en' => 1,
        ];
        foreach ($F as $col => $max) {
            if (!array_key_exists($col, $_POST)) {
                continue;   // পাঠানো হয়নি — অপরিবর্তিত রাখি
            }
            $val = trim((string)$_POST[$col]);
            if (isset($capFields[$col])) {
                $val = mb_convert_case($val, MB_CASE_TITLE, 'UTF-8');
            }
            if (mb_strlen($val) > $max) {
                $val = mb_substr($val, 0, $max);
            }
            $sets[] = "$col = ?";
            $types .= 's';
            $vals[] = $val;
            $changes[$col] = $val;
        }
        if (!$sets) {
            flash('কোনো নতুন মান পাওয়া যায়নি।', 'err');
            redirect('student.php?dakhila=' . urlencode($dakhila));
        }
        $oldSt = db()->prepare('SELECT * FROM students WHERE dakhila = ? LIMIT 1');
        $oldSt->bind_param('s', $dakhila);
        $oldSt->execute();
        $oldRow = $oldSt->get_result()->fetch_assoc() ?: [];
        $oldSt->close();

        $up = db()->prepare(
            'UPDATE students SET ' . implode(', ', $sets) . ' WHERE dakhila = ?');
        $types .= 's';
        $vals[]  = $dakhila;
        $up->bind_param($types, ...$vals);
        $up->execute();
        $up->close();

        foreach ($changes as $col => $newVal) {
            $oldVal = (string)($oldRow[$col] ?? '');
            if ($oldVal !== (string)$newVal) {
                audit_add($dakhila, 'edit', (string)$col, $oldVal, (string)$newVal);
            }
        }

        // ফোনে পাঠানোর জন্য: মালিক-সম্পাদিত হিসেবে চিহ্নিত করি, যাতে
        // push_students.php এই সার্ভার-মানকে কখনো ফোনের ডেটা দিয়ে মুছে না দেয়।
        $mk = db()->prepare('UPDATE students SET is_edited = 1 WHERE dakhila = ?');
        $mk->bind_param('s', $dakhila);
        $mk->execute();

        flash(count($sets) . 'টি তথ্য সংরক্ষিত হলো ✓ '
            . '(ফোনে সিঙ্কের সময় নতুন মান নেমে যাবে)');
        redirect('student.php?dakhila=' . urlencode($dakhila));
    }

    // ---- ছাত্রকে মুছে ফেলা / ফিরিয়ে আনা (নরম মুছা) ----
    if ($action === 'delete_student' || $action === 'restore_student') {
        $del = $action === 'delete_student';
        $st = $del
            ? db()->prepare('UPDATE students SET deleted_at = NOW() WHERE dakhila = ?')
            : db()->prepare('UPDATE students SET deleted_at = NULL WHERE dakhila = ?');
        $st->bind_param('s', $dakhila);
        $st->execute();
        $st->close();
        audit_add($dakhila, $del ? 'delete' : 'restore', 'deleted_at',
                  $del ? 'active' : 'deleted', $del ? 'deleted' : 'active');
        flash($del
            ? 'ছাত্র নিষ্ক্রিয় করা হলো (তথ্য ডিস্কে আছে; ফিরিয়ে আনা যাবে)'
            : 'ছাত্র ফিরিয়ে আনা হলো');
        redirect('student.php?dakhila=' . urlencode($dakhila));
    }

    $chk = db()->prepare('SELECT id FROM documents WHERE id = ? AND dakhila = ? LIMIT 1');
    $chk->bind_param('is', $docId, $dakhila);
    if ($action !== 'upload_doc') { $chk->execute(); }   // upload_doc-এ এক্সিকিউট করলে ফলাফল পড়া হয় না → out-of-sync
    if ($action !== 'upload_doc' && !$chk->get_result()->fetch_assoc()) {
        flash('ডকুমেন্টটি পাওয়া যায়নি।', 'err');
        redirect('student.php?dakhila=' . urlencode($dakhila));
    }

    if ($action === 'verify' || $action === 'unverify') {
        $v = $action === 'verify' ? 1 : 0;
        if ($v === 1) {
            $st = db()->prepare('UPDATE documents SET is_verified = 1, verified_by = ? WHERE id = ?');
            $st->bind_param('si', $user['id'], $docId);
        } else {
            $st = db()->prepare('UPDATE documents SET is_verified = 0, verified_by = NULL WHERE id = ?');
            $st->bind_param('i', $docId);
        }
        $st->execute();
        flash($v === 1 ? 'ডকুমেন্ট যাচাই করা হলো ✓' : 'যাচাই বাতিল করা হলো');
    } elseif ($action === 'delete' || $action === 'restore') {
        $del = $action === 'delete';
        $st = $del
            ? db()->prepare('UPDATE documents SET deleted_at = NOW() WHERE id = ?')
            : db()->prepare('UPDATE documents SET deleted_at = NULL WHERE id = ?');
        $st->bind_param('i', $docId);
        $st->execute();
        refresh_student_doc_counts($dakhila);   // students.is_captured/total_docs মিলিয়ে দিই
        flash($del
            ? 'ডকুমেন্ট নিষ্ক্রিয় করা হলো (ফাইল ডিস্কে অক্ষত; আবার ফিরিয়ে আনা যায়)'
            : 'ডকুমেন্ট ফিরিয়ে আনা হলো');
    } else {
        flash('অজানা অ্যাকশন।', 'err');
    }

    // ---- ডকুমেন্ট আপলোড / রিপ্লেস (ADD + UPDATE) ----
    if ($action === 'upload_doc') {
        $docType = strtoupper(trim((string)($_POST['doc_type'] ?? '')));
        if (!in_array($docType, ['PHOTO', 'BIRTH', 'FORM'], true)) {
            flash('অবৈধ ডকুমেন্ট-ধরন।', 'err');
            redirect('student.php?dakhila=' . urlencode($dakhila));
        }
        $file = $_FILES['doc_file'] ?? null;
        if (!is_array($file) || !isset($file['tmp_name']) || $file['tmp_name'] === '') {
            flash('কোনো ফাইল পাঠানো যায়নি।', 'err');
            redirect('student.php?dakhila=' . urlencode($dakhila));
        }
        try {
            $info = save_uploaded_doc($file, $dakhila, $docType);
            $st = db()->prepare(
                'INSERT INTO documents (dakhila, doc_type, storage_path, mime_type, file_size, file_sha256, captured_by, captured_at, is_verified, updated_at)
                 VALUES (?, ?, ?, ?, ?, ?, ?, NOW(), 0, NOW())
                 ON DUPLICATE KEY UPDATE
                   storage_path = VALUES(storage_path),
                   mime_type = VALUES(mime_type),
                   file_size = VALUES(file_size),
                   file_sha256 = VALUES(file_sha256),
                   captured_by = VALUES(captured_by),
                   captured_at = NOW(),
                   is_verified = 0,
                   updated_at = NOW(),
                   deleted_at = NULL');
            $st->bind_param('sssssss',
                $dakhila, $docType,
                $info['storage_path'], $info['mime_type'],
                $info['file_size'], $info['file_sha256'],
                $user['id']);
            $st->execute();
            refresh_student_doc_counts($dakhila);
            flash('ডকুমেন্ট আপলোড করা হলো ✓ (যাচাই বাকি — admin অনুমোদন করবে)');
        } catch (Throwable $e) {
            flash($e->getMessage(), 'err');
        }
        redirect('student.php?dakhila=' . urlencode($dakhila));
    }
    redirect('student.php?dakhila=' . urlencode($dakhila));
}

// ------------------------------------------------------------------ ডেটা ---
$st = db()->prepare('SELECT * FROM students WHERE dakhila = ? LIMIT 1');
$st->bind_param('s', $dakhila);
$st->execute();
$s = $st->get_result()->fetch_assoc();
if (!$s) {
    layout_header('ছাত্র পাওয়া যায়নি', $user);
    echo '<p>দাখিলা <b>' . h($dakhila) . '</b> সার্ভারে নেই। '
       . '<a href="students.php">তালিকায় ফিরে যান</a></p>';
    layout_footer();
    exit;
}

$st = db()->prepare(
    "SELECT d.*, u.full_name AS by_name FROM documents d
       LEFT JOIN users u ON u.id = d.captured_by
      WHERE d.dakhila = ?
      ORDER BY FIELD(d.doc_type, 'PHOTO', 'BIRTH', 'FORM')");
$st->bind_param('s', $dakhila);
$st->execute();
$res = $st->get_result();
$docs = [];
while ($row = $res->fetch_assoc()) {
    $docs[(string)$row['doc_type']] = $row;
}

// ফোনের SQLite-এর `cloud_docs` সার্ভারে নেই — এখানে সার্ভারের আসল টেবিল ব্যবহার করি
$st = db()->prepare(
    'SELECT note_date, category, title, details, created_at FROM case_notes
      WHERE dakhila = ? AND deleted_at IS NULL
      ORDER BY note_date DESC, id DESC LIMIT 20');
$st->bind_param('s', $dakhila);
$st->execute();
$notes = $st->get_result()->fetch_all(MYSQLI_ASSOC);

$st = db()->prepare('SELECT COUNT(*) AS c FROM case_notes WHERE dakhila = ? AND deleted_at IS NULL');
$st->bind_param('s', $dakhila);
$st->execute();
$noteCount = (int)($st->get_result()->fetch_assoc()['c'] ?? 0);

layout_header('ছাত্র: ' . $dakhila, $user);
$isDeletedStudent = $s['deleted_at'] !== null;
$docCount = 0;
foreach (['PHOTO', 'BIRTH', 'FORM'] as $t) {
    if (isset($docs[$t]) && $docs[$t]['deleted_at'] === null) {
        $docCount++;
    }
}
?>
<?php if ($isDeletedStudent): ?>
  <div class="flash err">এই ছাত্র নিষ্ক্রিয় (deleted) — ডকুমেন্ট ও তথ্য অক্ষত আছে।
    <form method="post" style="display:inline"><?= csrf_field() ?>
      <input type="hidden" name="action" value="restore_student">
      <button class="tiny" type="submit">ফিরিয়ে আনুন</button></form></div>
<?php endif; ?>

<div class="cardbar">
  <span class="badge b-<?= $docCount >= 3 ? 'ok' : 'wait' ?>">ডক <?= $docCount ?>/3</span>
  <?= ((int)$s['is_edited'] === 1) ? '<span class="badge b-mut">ফোনে সম্পাদিত</span>' : '' ?>
  <a class="btn ghost" href="report_form.php?dakhila=<?= urlencode($dakhila) ?>"
     target="_blank" rel="noopener">🖨 রিপোর্ট ফরম (প্রিন্ট)</a>
  <a class="btn ghost" href="#edit">✎ তথ্য সম্পাদনা</a>
  <?php if (!$isDeletedStudent): ?>
  <form method="post" style="display:inline"><?= csrf_field() ?>
    <input type="hidden" name="action" value="delete_student">
    <button class="tiny danger" type="submit"
      onclick="return confirm('ছাত্রকে নিষ্ক্রিয় করবেন? তথ্য ডিস্কে থাকবে — পরে ফিরিয়ে আনা যাবে।')">নিষ্ক্রিয় করুন</button>
  </form>
  <?php endif; ?>
</div>

<h2>ছাত্রের তথ্য (মোবাইলের রিপোর্ট ফরমের মতো)</h2>
<div class="cards">
  <div class="card">
    <div class="k">👤 পরিচয়</div>
    <dl class="kv">
      <dt>দাখিলা</dt><dd><b><?= h($dakhila) ?></b></dd>
      <dt>নাম (বাংলা)</dt><dd><?= dv($s['stu_name']) ?></dd>
      <dt>নাম (English)</dt><dd><?= dv($s['stu_name_en']) ?></dd>
      <dt>নাম (عربي)</dt><dd><?= dv($s['stu_name_ar']) ?></dd>
      <dt>ক্লাস</dt><dd><?= dv($s['class_name']) ?></dd>
      <dt>লেভেল</dt><dd><?= dv($s['class_level']) ?></dd>
      <dt>ফরিক</dt><dd><?= dv($s['forik_no']) ?></dd>
    </dl>
  </div>
  <div class="card">
    <div class="k">👨‍👩‍👧 পরিবার</div>
    <dl class="kv">
      <dt>পিতা</dt><dd><?= dv($s['father_name']) ?></dd>
      <dt>পিতা (English)</dt><dd><?= dv($s['father_name_en']) ?></dd>
      <dt>পিতা (عربي)</dt><dd><?= dv($s['father_name_ar']) ?></dd>
      <dt>মাতা</dt><dd><?= dv($s['mother_name']) ?></dd>
      <dt>মাতা (English)</dt><dd><?= dv($s['mother_name_en']) ?></dd>
      <dt>মাতা (عربي)</dt><dd><?= dv($s['mother_name_ar']) ?></dd>
      <dt>অভিভাবক</dt><dd><?= dv($s['guardian_mobile']) ?></dd>
    </dl>
  </div>
  <div class="card">
    <div class="k">🎂 জন্ম ও পরীক্ষা</div>
    <dl class="kv">
      <dt>জন্ম তারিখ</dt><dd><?= dv($s['birth_date']) ?></dd>
      <dt>জন্মসনদ নং</dt><dd><?= dv($s['birth_certificate_no']) ?></dd>
      <dt>দাখিলা বছর</dt><dd><?= dv($s['dakhila_year']) ?></dd>
      <dt>মারহালা</dt><dd><?= dv($s['marhala']) ?></dd>
      <dt>পরীক্ষার বছর</dt><dd><?= dv($s['exam_year']) ?></dd>
    </dl>
  </div>
  <div class="card">
    <div class="k">📊 নম্বর</div>
    <dl class="kv">
      <dt>মাসিক</dt><dd><?= dv($s['avg_num_month']) ?></dd>
      <dt>প্রথম সাময়িক</dt><dd><?= dv($s['avg_num_1st']) ?></dd>
      <dt>দ্বিতীয় সাময়িক</dt><dd><?= dv($s['avg_num_2nd']) ?></dd>
      <dt>বার্ষিক</dt><dd><?= dv($s['avg_num_final']) ?></dd>
    </dl>
  </div>
  <div class="card">
    <div class="k">🏠 ঠিকানা</div>
    <dl class="kv">
      <dt>গ্রাম</dt><dd><?= dv($s['address_vill']) ?></dd>
      <dt>পোস্ট</dt><dd><?= dv($s['address_po']) ?></dd>
      <dt>থানা</dt><dd><?= dv($s['address_ps']) ?></dd>
      <dt>জেলা</dt><dd><?= dv($s['address_dist']) ?></dd>
    </dl>
  </div>
</div>

<h2 id="edit">✎ তথ্য সম্পাদনা (মোবাইলের এডিট স্ক্রিনের মতো)</h2>
<form method="post" class="editgrid">
  <?= csrf_field() ?>
  <input type="hidden" name="action" value="save_student">
  <?php
  $labels = [
      'stu_name' => 'নাম (বাংলা) *', 'stu_name_en' => 'নাম (English)', 'stu_name_ar' => 'নাম (عربي)',
      'class_name' => 'ক্লাস', 'class_level' => 'লেভেল', 'forik_no' => 'ফরিক নং',
      'father_name' => 'পিতার নাম', 'father_name_en' => 'পিতা (English)', 'father_name_ar' => 'পিতা (عربي)',
      'mother_name' => 'মাতার নাম', 'mother_name_en' => 'মাতা (English)', 'mother_name_ar' => 'মাতা (عربي)',
      'guardian_mobile' => 'অভিভাবকের মোবাইল',
      'birth_date' => 'জন্ম তারিখ', 'birth_certificate_no' => 'জন্মসনদ নং',
      'dakhila_year' => 'দাখিলা বছর', 'marhala' => 'মারহালা', 'exam_year' => 'পরীক্ষার বছর',
      'avg_num_month' => 'মাসিক নম্বর', 'avg_num_1st' => 'প্রথম সাময়িক',
      'avg_num_2nd' => 'দ্বিতীয় সাময়িক', 'avg_num_final' => 'বার্ষিক',
      'address_vill' => 'গ্রাম', 'address_po' => 'পোস্ট অফিস',
      'address_ps' => 'থানা', 'address_dist' => 'জেলা',
  ];
  $groups = [
      'পরিচয়'   => ['stu_name', 'stu_name_en', 'stu_name_ar', 'class_name', 'class_level', 'forik_no'],
      'পরিবার'  => ['father_name', 'father_name_en', 'father_name_ar', 'mother_name',
                  'mother_name_en', 'mother_name_ar', 'guardian_mobile'],
      'জন্ম ও পরীক্ষা' => ['birth_date', 'birth_certificate_no', 'dakhila_year', 'marhala', 'exam_year'],
      'নম্বর'   => ['avg_num_month', 'avg_num_1st', 'avg_num_2nd', 'avg_num_final'],
      'ঠিকানা'   => ['address_vill', 'address_po', 'address_ps', 'address_dist'],
  ];
  // ইংরেজি/আরবি নাম-ফিল্ডগুলো আলাদা ব্লকে — প্রতিটির নিচে তার বাংলা-উৎস
  // দেখানো হয় (মোবাইলের helper-টেক্সটের সমান)।
  ?>
  <fieldset>
    <legend>নাম — ইংরেজি ও আরবী (রিপোর্ট ফরমের জন্য, ঐচ্ছিক)</legend>
    <p class="tr-all">
      <button type="button" class="tr-auto" data-src="__ALL__"
              title="তিনটি নামের ইংরেজি ও আরবী একসাথে লিখুন">✨ সব অটো-পূরণ (বাংলা থেকে)</button>
    </p>
    <?php foreach ([
        ['lbl' => 'ছাত্রের নাম — ইংরেজি', 'col' => 'stu_name_en', 'bn' => 'stu_name', 'auto' => 'stu_name'],
        ['lbl' => 'ছাত্রের নাম — আরবী',    'col' => 'stu_name_ar', 'bn' => 'stu_name', 'rtl' => true],
        ['lbl' => 'পিতার নাম — ইংরেজি',   'col' => 'father_name_en', 'bn' => 'father_name', 'auto' => 'father_name'],
        ['lbl' => 'পিতার নাম — আরবী',      'col' => 'father_name_ar', 'bn' => 'father_name', 'rtl' => true],
        ['lbl' => 'মাতার নাম — ইংরেজি',   'col' => 'mother_name_en', 'bn' => 'mother_name', 'auto' => 'mother_name'],
        ['lbl' => 'মাতার নাম — আরবী',      'col' => 'mother_name_ar', 'bn' => 'mother_name', 'rtl' => true],
    ] as $nf): ?>
      <label class="tr<?= !empty($nf['rtl']) ? ' ar' : ' en' ?>">
        <span class="tr-lbl">
          <?= h($nf['lbl']) ?>
          <?php if (!empty($nf['auto'])): ?>
            <button type="button" class="tr-auto" data-src="<?= h($nf['auto']) ?>"
                    title="বাংলা থেকে ইংরেজি ও আরবী লিখুন">✨ অটো</button>
          <?php endif; ?>
        </span>
        <input type="text" name="<?= h($nf['col']) ?>" maxlength="190"
               class="tr-input <?= !empty($nf['rtl']) ? 'ar' : 'en' ?>"
               <?php if (!empty($nf['rtl'])): ?>dir="rtl"<?php endif; ?>
               value="<?= h((string)($s[$nf['col']] ?? '')) ?>"
               placeholder="<?= !empty($nf['rtl']) ? 'اكتب الاسم هنا' : 'Not required' ?>">
        <small class="tr-hint">বাংলা: <?= h((string)($s[$nf['bn']] ?? '—')) ?></small>
        <?php if (!empty($nf['auto'])): ?><small class="tr-status" id="trStatus-<?= h($nf['bn']) ?>" role="status" aria-live="polite"></small><?php endif; ?>
      </label>
    <?php endforeach; ?>
  </fieldset>
  <?php foreach ($groups as $gname => $cols):
      // ছয়টি নাম-ফিল্ড আগের ব্লকে দেখানো হয়েছে
      $cols = array_values(array_diff($cols, [
          'stu_name_en', 'stu_name_ar', 'father_name_en', 'father_name_ar',
          'mother_name_en', 'mother_name_ar',
      ]));
      if (!$cols) { continue; } ?>
    <fieldset>
      <legend><?= h($gname) ?></legend>
      <?php foreach ($cols as $col): ?>
        <label><?= h($labels[$col] ?? $col) ?>
          <input type="text" name="<?= h($col) ?>" maxlength="190"
                 value="<?= h((string)($s[$col] ?? '')) ?>"></label>
      <?php endforeach; ?>
    </fieldset>
  <?php endforeach; ?>
  <p class="hint">* বাংলা নাম খালি রাখলে ছাত্র চেনা যাবে না। সংরক্ষণের পর ফোনে
    সিঙ্ক করলে নতুন মান নেমে যাবে — ফোনের সিঙ্ক-করা ডেটা মুছে যাবে না।</p>
  <p id="trMsg" class="tr-msg" role="status" aria-live="polite"></p>
  <button type="submit">সংরক্ষণ করুন ✓</button>
</form>

<script>
/* বাংলা → ইংরেজি/আরবি: টাইপ থামার পর প্রস্তাব, হাতে সম্পাদনা অক্ষত। */
(function () {
  'use strict';
  var API = '../api/translit.php';
  // বাংলা ফিল্ড → [ইংরেজি ফিল্ড, আরবি ফিল্ড]
  var MAP = {
    stu_name:    ['stu_name_en',    'stu_name_ar'],
    father_name: ['father_name_en', 'father_name_ar'],
    mother_name: ['mother_name_en', 'mother_name_ar']
  };
  var LABEL = { exact: 'নাম-তালিকায় মিল', root: 'শব্দ ধরে মিল', rules: 'নিয়মভিত্তিক প্রস্তাব', mapping: 'শব্দ-ম্যাপ অনুযায়ী সংশোধিত' };
  var timers = Object.create(null), seq = Object.create(null), generated = Object.create(null);
  var delay = 550;

  function say(msg, bad) {
    var el = document.getElementById('trMsg');
    if (!el) { return; }
    el.textContent = msg;
    el.className = 'tr-msg' + (bad ? ' bad' : '');
  }

  function sourceStatus(key, text, bad) {
    var el = document.getElementById('trStatus-' + key);
    if (el) { el.textContent = text; el.className = 'tr-status' + (bad ? ' bad' : ''); }
  }

  function call(name, requestId, key) {
    return fetch(API, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json; charset=utf-8' },
      body: JSON.stringify({ name: name })
    }).then(function (r) {
      if (!r.ok) { throw new Error('HTTP ' + r.status); }
      return r.json();
    }).then(function (d) {
      if (seq[key] !== requestId) return null;
      if (!d || d.ok !== true) throw new Error('invalid response');
      return d;
    });
  }

  function applyValue(field, value, allowOverwrite) {
    if (!value) return false;
    var el = document.querySelector('[name="' + field + '"]');
    if (!el) return false;
    var previous = generated[field];
    var mayReplace = !el.value.trim() || (previous && el.value === previous);
    if (!mayReplace && !allowOverwrite) return false;
    el.value = value;
    generated[field] = value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
    return true;
  }

  function requestOne(key, allowOverwrite) {
    var source = document.querySelector('[name="' + key + '"]');
    var name = source ? source.value.trim() : '';
    var id = (seq[key] || 0) + 1;
    seq[key] = id;
    if (timers[key]) { clearTimeout(timers[key]); timers[key] = null; }
    if (!name) {
      sourceStatus(key, 'বাংলা নাম লিখুন।', false);
      return Promise.resolve({ key: key, skipped: true });
    }
    sourceStatus(key, 'প্রস্তাব তৈরি হচ্ছে…', false);
    return call(name, id, key).then(function (d) {
      if (!d) return { key: key, stale: true };
      if (d.hit === 'none' || (!d.en && !d.ar)) {
        sourceStatus(key, 'প্রস্তাব মেলেনি—হাতে লিখুন।', true);
        return { key: key, ok: false };
      }
      var en = applyValue(MAP[key][0], d.en, allowOverwrite);
      var ar = applyValue(MAP[key][1], d.ar, allowOverwrite);
      var note = LABEL[d.hit] || 'স্বয়ংক্রিয় প্রস্তাব';
      var preserved = (!en && d.en ? ' · ইংরেজি ঘরের লেখা রাখা হয়েছে' : '')
        + (!ar && d.ar ? ' · আরবি ঘরের লেখা রাখা হয়েছে' : '')
        + (!d.ar ? ' · আরবি প্রস্তাব পাওয়া যায়নি' : '');
      sourceStatus(key, note + preserved, false);
      return { key: key, ok: true, hit: d.hit };
    }).catch(function () {
      if (seq[key] === id) sourceStatus(key, 'সার্ভার পাওয়া যাচ্ছে না—হাতে লিখুন বা আবার চেষ্টা করুন।', true);
      return { key: key, ok: false };
    });
  }

  function fill(srcField, explicit) {
    var keys = srcField === '__ALL__' ? Object.keys(MAP) : [srcField];
    if (explicit) {
      var willReplace = keys.some(function (key) {
        return MAP[key].some(function (field) {
          var el = document.querySelector('[name="' + field + '"]');
          return el && el.value.trim() && el.value !== generated[field];
        });
      });
      if (willReplace && !window.confirm('আগে লেখা ইংরেজি/আরবি মান বদলাতে চান? বাতিল করলে সেগুলো রাখা হবে।')) return;
    }
    var jobs = keys.map(function (key) { return requestOne(key, !!explicit); });
    say('প্রস্তাব তৈরি হচ্ছে…');
    Promise.all(jobs).then(function (results) {
      var active = results.filter(function (r) { return !r.skipped && !r.stale; });
      var ok = active.filter(function (r) { return r.ok; }).length;
      say(active.length ? ok + '/' + active.length + ' নামের প্রস্তাব তৈরি হয়েছে; ফল দেখে যাচাই করুন।' : 'আগে অন্তত একটি বাংলা নাম লিখুন।', ok < active.length);
    });
  }

  Object.keys(MAP).forEach(function (key) {
    var source = document.querySelector('[name="' + key + '"]');
    if (!source) return;
    source.addEventListener('input', function () {
      if (timers[key]) clearTimeout(timers[key]);
      var id = (seq[key] || 0) + 1;
      seq[key] = id; // অপেক্ষার সময়েও আগের প্রতিক্রিয়াকে অকার্যকর করি
      sourceStatus(key, source.value.trim() ? 'টাইপ শেষ হলে প্রস্তাব আসবে…' : '', false);
      if (!source.value.trim()) return;
      timers[key] = setTimeout(function () {
        if (seq[key] === id) requestOne(key, false);
      }, delay);
    });
  });

  document.addEventListener('click', function (e) {
    var b = e.target.closest('.tr-auto');
    if (!b) { return; }
    e.preventDefault();
    fill(b.getAttribute('data-src'), true);
  });
})();
</script>

<h2>ছাত্রের তথ্য (মোবাইলের রিপোর্ট ফরমের মতো — সব ফিল্ড)</h2>
<div class="cards">
  <div class="card">
    <div class="k">👤 পরিচয়</div>
    <dl class="kv">
      <dt>দাখিলা</dt><dd><b><?= h($dakhila) ?></b></dd>
      <dt>নাম (বাংলা)</dt><dd><?= h((string)$s['stu_name']) ?></dd>
      <dt>নাম (English)</dt><dd><?= dv($s['stu_name_en']) ?></dd>
      <dt>নাম (عربي)</dt><dd><?= dv($s['stu_name_ar']) ?></dd>
      <dt>ক্লাস</dt><dd><?= h((string)$s['class_name']) ?></dd>
      <dt>লেভেল</dt><dd><?= dv($s['class_level']) ?></dd>
      <dt>ফরিক</dt><dd><?= h((string)$s['forik_no']) ?></dd>
    </dl>
  </div>
  <div class="card">
    <div class="k">👨‍👩‍👧 পরিবার</div>
    <dl class="kv">
      <dt>পিতা</dt><dd><?= h((string)$s['father_name']) ?></dd>
      <dt>পিতা (English)</dt><dd><?= dv($s['father_name_en']) ?></dd>
      <dt>পিতা (عربي)</dt><dd><?= dv($s['father_name_ar']) ?></dd>
      <dt>মাতা</dt><dd><?= dv($s['mother_name']) ?></dd>
      <dt>মাতা (English)</dt><dd><?= dv($s['mother_name_en']) ?></dd>
      <dt>মাতা (عربي)</dt><dd><?= dv($s['mother_name_ar']) ?></dd>
      <dt>অভিভাবক</dt><dd><?= h((string)$s['guardian_mobile']) ?></dd>
    </dl>
  </div>
  <div class="card">
    <div class="k">🎂 জন্ম ও পরীক্ষা</div>
    <dl class="kv">
      <dt>জন্ম তারিখ</dt><dd><?= dv($s['birth_date']) ?></dd>
      <dt>জন্মসনদ নং</dt><dd><?= dv($s['birth_certificate_no']) ?></dd>
      <dt>দাখিলা বছর</dt><dd><?= dv($s['dakhila_year']) ?></dd>
      <dt>মারহালা</dt><dd><?= dv($s['marhala']) ?></dd>
      <dt>পরীক্ষার বছর</dt><dd><?= dv($s['exam_year']) ?></dd>
    </dl>
  </div>
  <div class="card">
    <div class="k">📊 নম্বর</div>
    <dl class="kv">
      <dt>মাসিক</dt><dd><?= dv($s['avg_num_month']) ?></dd>
      <dt>প্রথম সাময়িক</dt><dd><?= dv($s['avg_num_1st']) ?></dd>
      <dt>দ্বিতীয় সাময়িক</dt><dd><?= dv($s['avg_num_2nd']) ?></dd>
      <dt>বার্ষিক</dt><dd><?= dv($s['avg_num_final']) ?></dd>
    </dl>
  </div>
  <div class="card">
    <div class="k">🏠 ঠিকানা</div>
    <dl class="kv">
      <dt>গ্রাম</dt><dd><?= dv($s['address_vill']) ?></dd>
      <dt>পোস্ট</dt><dd><?= dv($s['address_po']) ?></dd>
      <dt>থানা</dt><dd><?= dv($s['address_ps']) ?></dd>
      <dt>জেলা</dt><dd><?= dv($s['address_dist']) ?></dd>
    </dl>
  </div>
</div>

<h2>ডকুমেন্ট স্লট <a class="btn ghost" style="font-size:12px;vertical-align:middle" href="docs_browser.php?p=<?= urlencode('docs/' . $dakhila) ?>">📁 কোন ফোল্ডারে জমা হচ্ছে — দেখুন</a></h2>
<div class="docs">
<?php
$labels = ['PHOTO' => '📷 PHOTO — ছবি', 'BIRTH' => '📜 BIRTH — জন্মসনদ', 'FORM' => '📝 FORM — আবেদন'];
foreach ($labels as $type => $label):
    $d = $docs[$type] ?? null;
    $isDeleted = $d !== null && $d['deleted_at'] !== null;
    $mime = $d === null ? '' : (string)$d['mime_type'];
    $isImg = $mime !== '' && strpos($mime, 'image/') === 0;
    $url = 'file.php?dakhila=' . urlencode($dakhila) . '&amp;type=' . urlencode($type);
    ?>
  <div class="doc">
    <h3><?= h($label) ?></h3>
    <?php if ($d === null): ?>
      <form method="post" enctype="multipart/form-data" style="margin-top:8px;display:flex;gap:6px;flex-wrap:wrap;align-items:center">
        <?= csrf_field() ?>
        <input type="hidden" name="action" value="upload_doc">
        <input type="hidden" name="doc_type" value="<?= h($type) ?>">
        <input type="file" name="doc_file" accept="image/jpeg,image/png,application/pdf" required>
        <button class="tiny" type="submit">আপলোড</button>
      </form>
    <?php else: ?>
      <?php if ($isDeleted): ?>
        <p class="muted">ফাইলটি ডিস্কে আছে, তবে নিষ্ক্রিয় (deleted) হিসেবে চিহ্নিত।</p>
      <?php elseif ($isImg): ?>
        <a href="<?= $url ?>" target="_blank" rel="noopener">
          <img src="<?= $url ?>" alt="<?= h($type) ?>" loading="lazy">
        </a>
      <?php else: ?>
        <p><a class="btn ghost" href="<?= $url ?>&amp;raw=1">PDF খুলুন / নামান</a></p>
      <?php endif; ?>
      <div class="meta">
        অবস্থা:
        <?php if ($isDeleted): ?>
          <span class="badge b-mut">নিষ্ক্রিয়</span>
        <?php elseif ((int)$d['is_verified'] === 1): ?>
          <span class="badge b-ok">যাচাইকৃত</span>
        <?php else: ?>
          <span class="badge b-wait">যাচাই বাকি</span>
        <?php endif; ?><br>
        আকার: <?= h(human_size($d['file_size'])) ?> · mime: <?= h($mime) ?><br>
        পাঠিয়েছেন: <?= h((string)($d['by_name'] ?? '—')) ?><br>
        সময়: <?= dt($d['captured_at']) ?> · আপডেট: <?= dt($d['updated_at']) ?><br>
        sha256: <code><?= h(mb_substr((string)$d['file_sha256'], 0, 16)) ?>…</code><br>
        পাথ: <a href="docs_browser.php?f=<?= urlencode((string)$d['storage_path']) ?>" title="ফাইলটি ব্রাউজারে খুলুন"><code><?= h((string)$d['storage_path']) ?></code></a>
      </div>
      <form method="post" style="margin-top:8px;display:flex;gap:6px;flex-wrap:wrap">
        <?= csrf_field() ?>
        <input type="hidden" name="doc_id" value="<?= (int)$d['id'] ?>">
        <?php if ($isDeleted): ?>
          <button class="tiny" name="action" value="restore" type="submit">ফিরিয়ে আনুন</button>
        <?php else: ?>
          <?php if ((int)$d['is_verified'] === 1): ?>
            <button class="tiny ghost" name="action" value="unverify" type="submit">যাচাই বাতিল</button>
          <?php else: ?>
            <button class="tiny" name="action" value="verify" type="submit">যাচাই করুন ✓</button>
          <?php endif; ?>
          <button class="tiny danger" name="action" value="delete" type="submit"
            onclick="return confirm('ডকুমেন্টটি নিষ্ক্রিয় করবেন? ফাইল ডিস্কে থাকবে — পরে ফিরিয়ে আনা যাবে।')">নিষ্ক্রিয় করুন</button>
        <?php endif; ?>
      </form>
      <?php if (!$isDeleted): ?>
      <form method="post" enctype="multipart/form-data" style="margin-top:8px;display:flex;gap:6px;flex-wrap:wrap;align-items:center">
        <?= csrf_field() ?>
        <input type="hidden" name="action" value="upload_doc">
        <input type="hidden" name="doc_type" value="<?= h($type) ?>">
        <input type="file" name="doc_file" accept="image/jpeg,image/png,application/pdf" required>
        <button class="tiny" type="submit">আপলোড/বদলে দিন</button>
      </form>
      <?php endif; ?>
    <?php endif; ?>
  </div>
<?php endforeach; ?>
</div>

<?php if ($notes): ?>
<h2>কেস নোট (সার্ভারে সংরক্ষিত, সর্বশেষ ২০)</h2>
<table>
  <thead><tr><th>তারিখ</th><th>ধরন</th><th>শিরোনাম</th><th>বিবরণ</th><th>যোগ হয়েছে</th></tr></thead>
  <tbody>
  <?php foreach ($notes as $c): ?>
    <tr>
      <td><?= h((string)$c['note_date']) ?></td>
      <td><?= h((string)$c['category']) ?></td>
      <td><?= h((string)$c['title']) ?></td>
      <td><?= h(mb_substr((string)$c['details'], 0, 300)) ?><?= mb_strlen((string)$c['details']) > 300 ? '…' : '' ?></td>
      <td><?= dt((string)$c['created_at']) ?></td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>
<?php endif; ?>

<p style="margin-top:18px"><a class="btn ghost" href="students.php">← তালিকায় ফিরুন</a></p>
<?php layout_footer(); ?>
