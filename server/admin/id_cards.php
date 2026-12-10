<?php
/**
 * admin/id_cards.php — শিক্ষার্থী **আইডি কার্ড** (ব্যাচ) — প্রিন্ট/PDF।
 *
 * * ক্লাস / ফরিক / লেভেল / সার্চ দিয়ে স্কোপ বাছে কার্ড-গ্রিড দেখায়।
 * * কার্ডের মাপ **৮৫.৬ × ৫৪ মিমি (CR80)** — A4-এ ২ কলামে ৮টি করে বসে,
 *   কাঁচি/কাটার দিয়ে কেটে ব্যবহার করা যায়।
 * * «প্রিন্ট / PDF» → ব্রাউজারের প্রিন্ট ডায়ালগ (Destination: Save as PDF)।
 * * প্রতিষ্ঠানের নাম/ঠিকানা `app_settings`-এ সেভ হয় (`institute_name`,
 *   `institute_subtitle`) — অ্যাপ-সেটিংসের নামের সঙ্গে মিল রাখে।
 * * ছবি `file.php?dakhila=…&type=PHOTO` (লগইন-সুরক্ষিত) থেকে আসে; না থাকলে
 *   প্লেসহোল্ডার।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/_settings_lib.php';
$user = require_admin_panel();

$class = trim((string)($_GET['class'] ?? ''));
$level = trim((string)($_GET['level'] ?? ''));
$forik = trim((string)($_GET['forik'] ?? ''));
$q     = trim((string)($_GET['q'] ?? ''));
$onlyPhoto = ((string)($_GET['photo'] ?? '')) === '1';

$instName = settings_get('institute_name', '');
$instSub  = settings_get('institute_subtitle', '');

/* -------------------------------------------------------------- POST ---- */
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $act = (string)($_POST['act'] ?? '');
    if ($act === 'save_inst') {
        $n = trim((string)($_POST['inst_name'] ?? ''));
        $s = trim((string)($_POST['inst_sub'] ?? ''));
        settings_set('institute_name', mb_substr($n, 0, 120));
        settings_set('institute_subtitle', mb_substr($s, 0, 160));
        flash('✓ আইডি কার্ডের প্রতিষ্ঠান-তথ্য সেভ হয়েছে');
    }
    $ret = array_filter([
        'class' => $class, 'level' => $level, 'forik' => $forik,
        'q' => $q, 'photo' => $onlyPhoto ? '1' : '',
    ], static fn($v) => $v !== '');
    redirect('id_cards.php' . ($ret ? '?' . http_build_query($ret) : ''));
}

/* ------------------------------------------------------------ ফিল্টার ---- */
$where  = ['s.deleted_at IS NULL'];
$params = [];
$types  = '';
if ($class !== '') {
    $where[] = 's.class_name = ?';
    $params[] = $class;
    $types .= 's';
}
if ($level !== '') {
    $where[] = 's.class_level = ?';
    $params[] = $level;
    $types .= 's';
}
if ($forik !== '') {
    $where[] = 's.forik_no = ?';
    $params[] = $forik;
    $types .= 's';
}
if ($q !== '' && mb_strlen($q) <= 64) {
    $like = '%' . str_replace(['%', '_'], ['\%', '\_'], $q) . '%';
    $where[] = '(s.dakhila LIKE ? OR s.stu_name LIKE ? OR s.stu_name_en LIKE ?'
             . ' OR s.forik_no LIKE ? OR s.guardian_mobile LIKE ?)';
    $types .= str_repeat('s', 5);
    array_push($params, $like, $like, $like, $like, $like);
}
if ($onlyPhoto) {
    $where[] = "EXISTS (SELECT 1 FROM documents d
                          WHERE d.dakhila = s.dakhila AND d.doc_type = 'PHOTO'
                            AND d.deleted_at IS NULL)";
}
$w = implode(' AND ', $where);

const IDC_LIMIT = 600;
$sql = "SELECT s.dakhila, s.stu_name, s.stu_name_en, s.stu_name_ar,
               s.class_name, s.class_level, s.forik_no, s.father_name,
               s.father_name_en, s.guardian_mobile, s.birth_date, s.dakhila_year,
               EXISTS (SELECT 1 FROM documents d
                        WHERE d.dakhila = s.dakhila AND d.doc_type = 'PHOTO'
                          AND d.deleted_at IS NULL) AS has_photo
          FROM students s
         WHERE $w
         ORDER BY (s.class_level IS NULL OR s.class_level = ''),
                  CAST(s.class_level AS UNSIGNED), s.class_name,
                  CAST(s.forik_no AS UNSIGNED), s.forik_no,
                  CAST(s.dakhila AS UNSIGNED), s.dakhila
         LIMIT " . IDC_LIMIT;
$st = db()->prepare($sql);
if ($params) { $st->bind_param($types, ...$params); }
$st->execute();
$students = $st->get_result()->fetch_all(MYSQLI_ASSOC);
$st->close();

$classes = db()->query(
    "SELECT class_name, class_level FROM students
      WHERE deleted_at IS NULL AND class_name <> ''
      GROUP BY class_name, class_level
      ORDER BY CAST(class_level AS UNSIGNED), class_name")->fetch_all(MYSQLI_ASSOC);
$levels = db()->query(
    "SELECT DISTINCT class_level FROM students
      WHERE deleted_at IS NULL AND class_level <> ''
      ORDER BY CAST(class_level AS UNSIGNED)")->fetch_all(MYSQLI_ASSOC);
$forikList = db()->query(
    "SELECT DISTINCT forik_no FROM students
      WHERE deleted_at IS NULL AND forik_no <> ''
      ORDER BY CAST(forik_no AS UNSIGNED), forik_no")->fetch_all(MYSQLI_ASSOC);

layout_header('স্টুডেন্ট আইডি কার্ড', $user);
?>
<style>
.idc-toolbar { display: flex; flex-wrap: wrap; gap: 8px; align-items: center;
  margin-bottom: 10px; }
.idc-note { background: #e0f2f1; border: 1px solid #80cbc4; border-radius: 8px;
  padding: 8px 12px; font-size: 13px; margin-bottom: 12px; }
.idc-scroll { overflow-x: auto; padding-bottom: 6px; }
.idc-grid { display: flex; flex-wrap: wrap; gap: 4mm; align-items: flex-start; }
.idcard { width: 85.6mm; height: 54mm; box-sizing: border-box; background: #fff;
  border: 0.35mm solid #00695c; border-radius: 2.6mm; overflow: hidden;
  display: flex; flex-direction: column; page-break-inside: avoid;
  break-inside: avoid; color: #1b2b27; }
.idc-head { background: linear-gradient(135deg, #00695c, #004d40); color: #fff;
  padding: 1.5mm 2.6mm 1.2mm; }
.idc-head b { display: block; font-size: 9.5pt; line-height: 1.15;
  white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.idc-head span { display: block; font-size: 6.2pt; color: #b2dfdb;
  letter-spacing: .02em; }
.idc-body { flex: 1; display: flex; gap: 2.2mm; padding: 1.8mm 2.6mm 1mm; }
.idc-photo { width: 15.5mm; height: 19.5mm; flex: none; border: 0.3mm solid #00695c;
  border-radius: 1.2mm; background: #eceff1; overflow: hidden;
  display: flex; align-items: center; justify-content: center; }
.idc-photo img { width: 100%; height: 100%; object-fit: cover; }
.idc-photo .ph { color: #90a4ae; font-size: 14pt; }
.idc-info { flex: 1; min-width: 0; }
.idc-info .ar { font-size: 7pt; line-height: 1.15; direction: rtl; text-align: right;
  white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.idc-info .bn { font-size: 10pt; font-weight: 700; line-height: 1.2;
  white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.idc-info .en { font-size: 6.2pt; color: #546e7a; line-height: 1.15;
  white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.idc-info dl { margin: .8mm 0 0; display: grid; grid-template-columns: 9mm 1fr;
  gap: .2mm 1mm; font-size: 6.8pt; }
.idc-info dt { color: #00695c; font-weight: 700; }
.idc-info dd { margin: 0; white-space: nowrap; overflow: hidden;
  text-overflow: ellipsis; }
.idc-foot { background: #e0f2f1; border-top: 0.25mm solid #80cbc4;
  padding: .8mm 2.6mm; display: flex; justify-content: space-between;
  align-items: center; font-size: 6pt; color: #37474f; }
.idc-foot .sig { border-top: 0.25mm solid #78909c; padding-top: .2mm; }
.idc-set { display: flex; flex-wrap: wrap; gap: 8px; align-items: flex-end;
  background: #f7fbfa; border: 1px solid #cfe3de; border-radius: 8px;
  padding: 10px; margin-bottom: 12px; }
.idc-set label { display: flex; flex-direction: column; gap: 3px; font-size: 12px;
  color: #557; }
.idc-set input[type=text] { padding: 6px 8px; border: 1px solid #cfe3de;
  border-radius: 6px; font: inherit; font-size: 13px; min-width: 220px; }
@media print {
  header.top, footer.foot, h1, .flash, .noprint { display: none !important; }
  main { padding: 0 !important; max-width: none !important; }
  .idc-scroll { overflow: visible; }
  @page { size: A4 portrait; margin: 8mm; }
}
</style>

<div class="idc-note noprint">
  কার্ডের মাপ <b>৮৫.৬ × ৫৪ মিমি</b> (স্ট্যান্ডার্ড আইডি কার্ড) —
  A4-এ ২ কলামে ৮টি করে বসে। <b>প্রিন্ট / PDF</b> চাপুন, তারপর প্রিন্টার
  হিসাবে <b>“Save as PDF”</b> বাছলে PDF ফাইল পাবেন।
</div>

<form class="idc-set noprint" method="post">
  <?= csrf_field() ?>
  <input type="hidden" name="act" value="save_inst">
  <label>প্রতিষ্ঠানের নাম (কার্ডে দেখাবে)
    <input type="text" name="inst_name" maxlength="120"
           value="<?= h($instName) ?>" placeholder="যেমন: জামিয়াতুস সুন্নাহ মাদ্রাসা">
  </label>
  <label>ঠিকানা / উপ-শিরোনাম
    <input type="text" name="inst_sub" maxlength="160"
           value="<?= h($instSub) ?>" placeholder="মাদারীপুর, বাংলাদেশ">
  </label>
  <button class="tiny" type="submit">সেভ করুন</button>
</form>

<form class="filters noprint" method="get">
  <select name="class">
    <option value="">সব ক্লাস</option>
    <?php foreach ($classes as $c): ?>
      <option value="<?= h((string)$c['class_name']) ?>"
        <?= $class === (string)$c['class_name'] ? 'selected' : '' ?>>
        <?= h((string)$c['class_name']) ?>
        <?= (string)$c['class_level'] !== '' ? ' (লেভেল ' . h((string)$c['class_level']) . ')' : '' ?>
      </option>
    <?php endforeach; ?>
  </select>
  <select name="level">
    <option value="">সব লেভেল</option>
    <?php foreach ($levels as $l): ?>
      <option value="<?= h((string)$l['class_level']) ?>"
        <?= $level === (string)$l['class_level'] ? 'selected' : '' ?>>
        লেভেল <?= h((string)$l['class_level']) ?>
      </option>
    <?php endforeach; ?>
  </select>
  <select name="forik">
    <option value="">সব ফরিক</option>
    <?php foreach ($forikList as $f): ?>
      <option value="<?= h((string)$f['forik_no']) ?>"
        <?= $forik === (string)$f['forik_no'] ? 'selected' : '' ?>>
        ফরিক <?= h((string)$f['forik_no']) ?>
      </option>
    <?php endforeach; ?>
  </select>
  <input type="search" name="q" value="<?= h($q) ?>"
         placeholder="দাখিলা / নাম / মোবাইল">
  <label style="flex-direction:row;align-items:center;gap:5px">
    <input type="checkbox" name="photo" value="1" <?= $onlyPhoto ? 'checked' : '' ?>>
    শুধু যাদের ছবি আছে
  </label>
  <button class="tiny" type="submit">দেখুন</button>
  <a class="tiny" href="id_cards.php">রিসেট</a>
</form>

<div class="idc-toolbar noprint">
  <button class="tiny" type="button" onclick="window.print()">🖨 প্রিন্ট / PDF</button>
  <span class="doc meta">নির্বাচিত <?= count($students) ?> জন
    <?php if (count($students) >= IDC_LIMIT): ?>
      — প্রথম <?= IDC_LIMIT ?> জন দেখানো হচ্ছে; স্কোপ ছোট করুন
    <?php endif; ?>
  </span>
</div>

<?php if (!$students): ?>
  <p class="doc meta">এই ফিল্টারে কোনো ছাত্র নেই।</p>
<?php else: ?>
<div class="idc-scroll">
  <div class="idc-grid">
    <?php foreach ($students as $s): ?>
      <?php
        $hasPhoto = (int)$s['has_photo'] === 1;
        $title = $instName !== '' ? $instName : 'শিক্ষার্থী পরিচয়পত্র';
        $cls = (string)$s['class_name']
             . ((string)$s['class_level'] !== '' ? ' (লেভেল ' . (string)$s['class_level'] . ')' : '')
             . ((string)$s['forik_no'] !== '' ? ' · ফরিক ' . (string)$s['forik_no'] : '');
      ?>
      <div class="idcard">
        <div class="idc-head">
          <b><?= h($title) ?></b>
          <span><?= $instSub !== '' ? h($instSub) . ' · ' : '' ?>শিক্ষার্থী পরিচয়পত্র · STUDENT ID CARD</span>
        </div>
        <div class="idc-body">
          <div class="idc-photo">
            <?php if ($hasPhoto): ?>
              <img src="file.php?dakhila=<?= rawurlencode((string)$s['dakhila']) ?>&amp;type=PHOTO"
                   alt="" onerror="this.style.display='none';this.parentNode.innerHTML='<span class=ph>👤</span>'">
            <?php else: ?>
              <span class="ph">👤</span>
            <?php endif; ?>
          </div>
          <div class="idc-info">
            <?php if (trim((string)$s['stu_name_ar']) !== ''): ?>
              <div class="ar"><?= h((string)$s['stu_name_ar']) ?></div>
            <?php endif; ?>
            <div class="bn"><?= h((string)$s['stu_name']) ?></div>
            <?php if (trim((string)$s['stu_name_en']) !== ''): ?>
              <div class="en"><?= h((string)$s['stu_name_en']) ?></div>
            <?php endif; ?>
            <dl>
              <dt>দাখিলা</dt><dd><?= h((string)$s['dakhila']) ?></dd>
              <dt>শ্রেণি</dt><dd><?= h($cls) ?></dd>
              <dt>পিতা</dt>
              <dd><?= h(trim((string)$s['father_name_en']) !== ''
                    ? (string)$s['father_name_en'] : (string)$s['father_name']) ?></dd>
              <?php if (trim((string)$s['guardian_mobile']) !== ''): ?>
                <dt>মোবাইল</dt><dd><?= h((string)$s['guardian_mobile']) ?></dd>
              <?php endif; ?>
            </dl>
          </div>
        </div>
        <div class="idc-foot">
          <span><?= trim((string)$s['dakhila_year']) !== ''
              ? 'শিক্ষাবর্ষ: ' . h((string)$s['dakhila_year']) : '&nbsp;' ?></span>
          <span class="sig">প্রধান শিক্ষক</span>
        </div>
      </div>
    <?php endforeach; ?>
  </div>
</div>
<?php endif; ?>
<?php
layout_footer();
