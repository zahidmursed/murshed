<?php
/** Print-ready teacher labels for attendance books. */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

$class = trim((string)($_GET['class'] ?? ''));
$forik = trim((string)($_GET['forik'] ?? ''));
$classes = db()->query("SELECT DISTINCT class_name FROM teachers WHERE class_name <> '' ORDER BY " . sql_class_order('class_name'))
    ->fetch_all(MYSQLI_ASSOC);
$foriks = [];
if ($class !== '') {
    $st = db()->prepare("SELECT DISTINCT forik FROM teachers WHERE class_name = ? ORDER BY CAST(forik AS UNSIGNED), forik");
    $st->bind_param('s', $class);
    $st->execute();
    $foriks = $st->get_result()->fetch_all(MYSQLI_ASSOC);
}

$sql = "SELECT class_name, forik, name_bn, name_en, mobile FROM teachers WHERE 1=1";
$params = [];
$types = '';
if ($class !== '') { $sql .= ' AND class_name = ?'; $params[] = $class; $types .= 's'; }
if ($forik !== '') { $sql .= ' AND forik = ?'; $params[] = ($forik === 'none' ? '' : $forik); $types .= 's'; }
$sql .= " ORDER BY " . sql_class_forik_order('class_name', 'forik');
$st = db()->prepare($sql);
if ($params) { $st->bind_param($types, ...$params); }
$st->execute();
$teachers = $st->get_result()->fetch_all(MYSQLI_ASSOC);

layout_header('শিক্ষক স্টিকার রিপোর্ট', $user);
?>
<form method="get" class="filters no-print">
  <select name="class" onchange="this.form.submit()">
    <option value="">সব জামাত</option>
    <?php foreach ($classes as $c): $cn = (string)$c['class_name']; ?>
      <option value="<?= h($cn) ?>"<?= $cn === $class ? ' selected' : '' ?>><?= h($cn) ?></option>
    <?php endforeach; ?>
  </select>
  <select name="forik" <?= $class === '' ? 'disabled' : '' ?> onchange="this.form.submit()">
    <option value="">সব ফরীক্ব</option>
    <option value="none"<?= $forik === 'none' ? ' selected' : '' ?>>ফরীক্ব নেই</option>
    <?php foreach ($foriks as $fr): $fn = (string)$fr['forik']; if ($fn === '') continue; ?>
      <option value="<?= h($fn) ?>"<?= $fn === $forik ? ' selected' : '' ?>>ফরীক্ব <?= h($fn) ?></option>
    <?php endforeach; ?>
  </select>
  <button type="submit">দেখুন</button>
  <button type="button" onclick="window.print()">🖨️ স্টিকার প্রিন্ট</button>
  <a class="btn ghost" href="attendance.php<?= h(($class !== '' || $forik !== '') ? '?' . http_build_query(array_filter(['class' => $class, 'forik' => $forik])) : '') ?>">হাজিরায় ফিরুন</a>
</form>
<p class="muted no-print" style="font-size:13px"><?= count($teachers) ?>টি স্টিকার — প্রতিটি স্টিকার কেটে হাজিরা খাতার উপরে লাগান।</p>
<?php if (!$teachers): ?>
  <p class="muted no-print">এই নির্বাচনে কোনো শিক্ষক পাওয়া যায়নি। আগে অ্যাপ থেকে শিক্ষকের তালিকা সিঙ্ক করুন।</p>
<?php else: ?>
  <div class="sticker-sheet">
    <?php foreach ($teachers as $t):
      $teacherName = trim((string)($t['name_bn'] ?: $t['name_en'] ?: 'শিক্ষকের নাম নেই'));
      $labelForik = (string)$t['forik'] !== '' ? 'ফরীক্ব ' . (string)$t['forik'] : 'পুরো জামাত';
    ?>
      <article class="teacher-sticker">
        <div class="sticker-class"><?= h($t['class_name']) ?> <span><?= h($labelForik) ?></span></div>
        <div class="sticker-name"><?= h($teacherName) ?></div>
        <div class="sticker-mobile"><?= h((string)($t['mobile'] ?: 'মোবাইল নম্বর নেই')) ?></div>
      </article>
    <?php endforeach; ?>
  </div>
<?php endif; ?>
<style>
.toolbar { display:flex; flex-wrap:wrap; align-items:center; gap:10px; }
.sticker-sheet { display:grid; grid-template-columns:repeat(3,minmax(0,1fr)); gap:8mm; }
.teacher-sticker { min-height:34mm; padding:5mm; border:1px dashed #73817c; border-radius:3mm; background:#fff; text-align:center; display:flex; flex-direction:column; justify-content:center; break-inside:avoid; }
.sticker-class { font-size:14px; font-weight:700; border-bottom:1px solid #aebbb6; padding-bottom:2mm; }
.sticker-class span { margin-left:5px; }
.sticker-name { font-size:18px; font-weight:700; margin-top:2mm; }
.sticker-mobile { font-size:14px; margin-top:1mm; direction:ltr; }
@media print {
  @page { size:A4; margin:10mm; }
  body { background:#fff; font-family:"Noto Sans Bengali","Nirmala UI",sans-serif; }
  header.top, footer.foot, h1, .no-print { display:none !important; }
  main { max-width:none; margin:0; padding:0; }
  .sticker-sheet { grid-template-columns:repeat(3,1fr); gap:5mm; }
  .teacher-sticker { min-height:32mm; border:1px dashed #777; border-radius:0; padding:3mm; }
}
</style>
<?php layout_footer(); ?>
