<?php
/**
 * admin/docs_browser.php — uploads/ ফোল্ডার-ব্রাউজার (শুধু admin)।
 *
 * কেন: রুট .htaccess-এ `uploads` ইচ্ছাকৃতভাবে ব্লকড — ছবি/জন্মসনদ কেবল
 * টোকেন-সহ api/download_file.php দিয়ে যায়। কিন্তু অ্যাডমিনকে জানা দরকার
 * ডকুমেন্ট কোন ফোল্ডারে জমা হচ্ছে — তাই এই পাতাটি সার্ভার-সাইডে
 * ডিরেক্টরি পড়ে দেখায় (আলাদা ওয়েব-অনুমতি ছাড়াই)।
 *
 *   docs_browser.php → uploads/
 *   docs_browser.php?p=docs/10624 → uploads/docs/10624/
 *   docs_browser.php?f=docs/10624/PHOTO.jpg → ফাইল দেখায় (স্ট্রিম)
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

/** ইউজার-ইনপুট পাথ → নিরাপদ রিলেটিভ পাথ (../ ও খালি-সেগমেন্ট বাদ)। */
function br_rel(string $raw): string
{
    $s = str_replace('\\', '/', $raw);
    $segs = array_values(array_filter(explode('/', $s), function ($x) {
        return $x !== '' && $x !== '.' && $x !== '..';
    }));
    return implode('/', $segs);
}

/** অ্যাবসোলিউট পাথ uploads/-রুটের ভিতরে আছে কি না — না হলে null। */
function br_inside(?string $rootN, $abs): ?string
{
    if ($abs === false || $abs === null || ($rootN ?? '') === '') {
        return null;
    }
    $n = rtrim(str_replace('\\', '/', (string)$abs), '/');
    if ($n !== $rootN && strpos($n, $rootN . '/') !== 0) {
        return null;
    }
    return (string)$abs;
}

$rootReal = realpath(UPLOAD_DIR);
$rootNorm = $rootReal === false ? '' : rtrim(str_replace('\\', '/', $rootReal), '/');

// ---------- ফাইল-স্ট্রিম (?f=) — ইমেজ/PDF ব্রাউজারেই খোলে ----------
$fileRel = br_rel((string)($_GET['f'] ?? ''));
if ($fileRel !== '' && $rootReal !== false) {
    $abs = br_inside($rootNorm, realpath($rootReal . '/' . $fileRel));
    if ($abs !== null && is_file($abs)) {
        $mime = 'application/octet-stream';
        if (class_exists('finfo')) {
            $m = (new \finfo(FILEINFO_MIME_TYPE))->file($abs);
            if (is_string($m) && $m !== '') { $mime = $m; }
        }
        header('Content-Type: ' . $mime);
        header('Content-Length: ' . (string)filesize($abs));
        header('X-Content-Type-Options: nosniff');
        header('Content-Disposition: inline; filename="' . rawurlencode(basename($abs)) . '"');
        readfile($abs);
        exit;
    }
    http_response_code(404);
    exit('ফাইলটি পাওয়া যায়নি।');
}

// ---------- ডিরেক্টরি-তথ্য ----------
$relDir = br_rel((string)($_GET['p'] ?? ''));
$target = null;
if ($rootReal !== false) {
    $absDir = realpath($rootReal . ($relDir === '' ? '' : '/' . $relDir));
    $inside = br_inside($rootNorm, $absDir);
    if ($inside !== null && is_dir($inside)) {
        $target = $inside;
    }
}

$dirs = [];
$files = [];
if ($target !== null) {
    foreach ((scandir($target) ?: []) as $name) {
        if ($name === '.' || $name === '..') { continue; }
        if (is_dir($target . DIRECTORY_SEPARATOR . $name)) { $dirs[] = $name; }
        else { $files[] = $name; }
    }
    sort($dirs, SORT_NATURAL | SORT_FLAG_CASE);
    sort($files, SORT_NATURAL | SORT_FLAG_CASE);
}

// ব্রেডক্রাম্ব
$crumbs = '<a href="docs_browser.php">📁 uploads</a>';
$acc = '';
foreach ($relDir === '' ? [] : explode('/', $relDir) as $seg) {
    $acc = $acc === '' ? $seg : $acc . '/' . $seg;
    $crumbs .= ' / <a href="docs_browser.php?p=' . urlencode($acc) . '">' . h($seg) . '</a>';
}
$parent = dirname($relDir);
$parent = ($parent === '.' || $parent === '') ? '' : $parent;

layout_header('ডক ফোল্ডার', $user);
$showCounts = count($dirs) <= 100;
?>
<p class="muted">সার্ভারের <code>uploads/</code> ফোল্ডার ঘুরে দেখছেন — ডকুমেন্ট
  <code>uploads/docs/&lt;দাখিলা&gt;/</code>-তে জমা হয়। নিরাপত্তার জন্য কোথাও সরাসরি
  URL দিয়ে খোলা যায় না; এই পাতাটি শুধু <b>admin</b>-এর জন্য।</p>
<p><b><?= $crumbs ?></b><?php if ($relDir !== ''): ?> &nbsp;·&nbsp;
  <a href="docs_browser.php<?= $parent !== '' ? '?p=' . urlencode($parent) : '' ?>">⬆ উপরের ফোল্ডার</a>
<?php endif; ?></p>

<?php if ($rootReal === false): ?>
  <p>uploads/ ফোল্ডার এখনো তৈরি হয়নি — প্রথম আপলোডে তৈরি হবে।</p>
<?php elseif ($target === null): ?>
  <p class="muted">এই পাথে কোনো ফোল্ডার নেই: <code><?= h($relDir) ?></code></p>
<?php else: ?>
  <?php if (!$dirs && !$files): ?>
    <p class="muted">ফোল্ডারটি খালি।</p>
  <?php endif; ?>
  <?php if ($dirs): ?>
    <h2>ফোল্ডার (<?= count($dirs) ?>)</h2>
    <table>
      <thead><tr><th>নাম</th><?php if ($showCounts): ?><th>জিনিস</th><?php endif; ?><th>পাথ</th></tr></thead>
      <tbody>
      <?php foreach ($dirs as $dname): ?>
        <?php
          $child = $relDir === '' ? $dname : $relDir . '/' . $dname;
          $cnt = null;
          if ($showCounts) {
              $c = @scandir($target . DIRECTORY_SEPARATOR . $dname);
              $cnt = is_array($c) ? max(0, count($c) - 2) : 0;
          }
        ?>
        <tr>
          <td>📁 <a href="docs_browser.php?p=<?= urlencode($child) ?>"><?= h($dname) ?></a></td>
          <?php if ($showCounts): ?><td><?= $cnt ?>টি</td><?php endif; ?>
          <td class="muted"><code><?= h($child) ?>/</code></td>
        </tr>
      <?php endforeach; ?>
      </tbody>
    </table>
  <?php endif; ?>

  <?php if ($files): ?>
    <h2>ফাইল (<?= count($files) ?>)</h2>
    <table>
      <thead><tr><th>নাম</th><th>আকার</th><th>বদলেছে</th><th></th></tr></thead>
      <tbody>
      <?php foreach ($files as $fname):
          $frel = $relDir === '' ? $fname : $relDir . '/' . $fname;
          $absF = $target . DIRECTORY_SEPARATOR . $fname;
          $sz = @filesize($absF);
          $mt = @filemtime($absF); ?>
        <tr>
          <td><?= h($fname) ?></td>
          <td><?= $sz === false ? '—' : h(human_size($sz)) ?></td>
          <td class="muted"><?= $mt === false ? '—' : h(date('Y-m-d H:i', $mt)) ?></td>
          <td><a class="btn ghost" href="docs_browser.php?f=<?= urlencode($frel) ?>"
                 target="_blank" rel="noopener">দেখুন</a></td>
        </tr>
      <?php endforeach; ?>
      </tbody>
    </table>
  <?php endif; ?>
<?php endif; ?>
<?php layout_footer(); ?>

