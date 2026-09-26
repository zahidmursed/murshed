<?php
/**
 * admin/student.php — একজন ছাত্রের পূর্ণ পাতা: তথ্য + ৩টি ডক-স্লট (থাম্বনেইল,
 * মেটাডেটা, যাচাই/বাতিল, নরম-মুছে ফেলা/ফিরিয়ে আনা) + ফোনে না-থাকা ডক-রেজিস্ট্রি।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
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
        }
        if (!$sets) {
            flash('কোনো নতুন মান পাওয়া যায়নি।', 'err');
            redirect('student.php?dakhila=' . urlencode($dakhila));
        }
        $up = db()->prepare(
            'UPDATE students SET ' . implode(', ', $sets) . ' WHERE dakhila = ?');
        $types .= 's';
        $vals[]  = $dakhila;
        $up->bind_param($types, ...$vals);
        $up->execute();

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
        flash($del
            ? 'ছাত্র নিষ্ক্রিয় করা হলো (তথ্য ডিস্কে আছে; ফিরিয়ে আনা যাবে)'
            : 'ছাত্র ফিরিয়ে আনা হলো');
        redirect('student.php?dakhila=' . urlencode($dakhila));
    }

    $chk = db()->prepare('SELECT id FROM documents WHERE id = ? AND dakhila = ? LIMIT 1');
    $chk->bind_param('is', $docId, $dakhila);
    $chk->execute();
    if (!$chk->get_result()->fetch_assoc()) {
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
/* বাংলা → ইংরেজি/আরবী — মোবাইলের NameTransliterator-এর হুবহু ফল,
   ওয়েবে /api/translit.php থেকে (সার্ভারে নাম-ভান্ডার + ICU নিয়ম)। */
(function () {
  'use strict';
  var API = '../api/translit.php';
  // বাংলা ফিল্ড → [ইংরেজি ফিল্ড, আরবি ফিল্ড]
  var MAP = {
    stu_name:    ['stu_name_en',    'stu_name_ar'],
    father_name: ['father_name_en', 'father_name_ar'],
    mother_name: ['mother_name_en', 'mother_name_ar']
  };
  var NOTE = {
    exact: 'ফোনের হুবহু',
    root:  'শব্দ ধরে',
    rules: 'নিয়ম অনুযায়ী (ফোনে নেই)',
    none:  'পাওয়া যায়নি — হাতে লিখুন',
    skip:  'বাংলা নাম খালি'
  };

  function say(msg, bad) {
    var el = document.getElementById('trMsg');
    if (!el) { return; }
    el.textContent = msg;
    el.className = 'tr-msg' + (bad ? ' bad' : '');
  }

  function put(el, v) {
    if (!el) { return; }
    el.value = v;
    // ক্যাপিটালাইজ শুধু প্রদর্শনের (CSS) — এখানে মানই বদলাচ্ছি না,
    // সেভের সময় সার্ভারই mb_convert_case করে।
    el.dispatchEvent(new Event('input', { bubbles: true }));
  }

  function call(name) {
    return fetch(API, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json; charset=utf-8' },
      body: JSON.stringify({ name: name })
    }).then(function (r) {
      if (!r.ok) { throw new Error('HTTP ' + r.status); }
      return r.json();
    });
  }

  function fill(srcField) {
    var pairs = srcField === '__ALL__'
      ? Object.keys(MAP)
      : [srcField];

    // "সব অটো-পূরণ" বোতামের নিজস্ব ফিল্ড নেই — তাই প্রতিটি বাংলা
    // ফিল্ড আলাদা করে দেখি, আর খালি থাকলে সেটিকে বাদ দিই।
    var jobs = pairs.map(function (k) {
      var b = document.querySelector('[name="' + k + '"]');
      var bn = b ? b.value.trim() : '';
      if (!bn) { return Promise.resolve({ k: k, skip: true, note: NOTE.skip }); }
      return call(bn).then(function (d) {
        if (d.hit === 'none' || !d.en) { return { k: k, ok: false, note: NOTE.none }; }
        put(document.querySelector('[name="' + MAP[k][0] + '"]'), d.en);
        put(document.querySelector('[name="' + MAP[k][1] + '"]'), d.ar);
        return { k: k, ok: true, note: NOTE[d.hit] || d.hit };
      });
    });

    say('যাচাই হচ্ছে…');
    Promise.all(jobs).then(function (rs) {
      var tried = rs.filter(function (r) { return !r.skip; });
      var ok    = rs.filter(function (r) { return r.ok; }).length;
      if (!tried.length) {
        say('আগে অন্তত একটি বাংলা নাম লিখুন।', true);
        return;
      }
      var bad = tried.length - ok;
      // শুধু যেগুলো চেষ্টা করেছি, তার ধরনই দেখাই — খালি ফিল্ডের
      // কারণ দেখিয়ে হিসাব নষ্ট করি না।
      var kinds = {};
      tried.forEach(function (r) { kinds[r.note] = 1; });
      var tag = Object.keys(kinds).join(', ');
      say(ok + '/' + tried.length + ' পূরণ হয়েছে' + (tag ? ' (' + tag + ')' : '')
          + (bad ? ' · ' + bad + 'টি হাতে লিখুন' : ''), bad > 0);
    }).catch(function () {
      say('সার্ভারে সমস্যা — পরে আবার চেষ্টা করুন।', true);
    });
  }

  document.addEventListener('click', function (e) {
    var b = e.target.closest('.tr-auto');
    if (!b) { return; }
    e.preventDefault();
    fill(b.getAttribute('data-src'));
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

<h2>ডকুমেন্ট স্লট</h2>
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
      <p class="muted">সার্ভারে এখনো আসেনি।</p>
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
        পাথ: <code><?= h((string)$d['storage_path']) ?></code>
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
