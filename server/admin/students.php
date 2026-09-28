<?php
/**
 * admin/students.php — ছাত্র-তালিকা: সার্চ (দাখিলা/নাম/পিতা), ক্লাস-ফিল্টার,
 * "শুধু বাকিরা" ফিল্টার, ডক-ব্যাজ ও পেজিনেশন।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

$q       = trim((string)($_GET['q'] ?? ''));
$class   = trim((string)($_GET['class'] ?? ''));
$father  = trim((string)($_GET['father'] ?? ''));
$dist    = trim((string)($_GET['dist'] ?? ''));
$thana   = trim((string)($_GET['ps'] ?? ''));
$per     = 50;
$page    = max(1, (int)($_GET['page'] ?? 1));

$where  = ['deleted_at IS NULL'];
$params = [];
$types  = '';
if ($class !== '') {
    $where[] = 'class_name = ?';
    $params[] = $class;
    $types .= 's';
}
// সার্চ — মোবাইলের ছাত্র-তালিকার মতো বহু-ফিল্ডে খোঁজে
// (দাখিলা/নাম/ইংরেজি/আরবি/ফরিক/মোবাইল/পিতা/মাতা/ঠিকানা)
if ($q !== '' && mb_strlen($q) <= 64) {
    $where[] = '(dakhila LIKE ? OR stu_name LIKE ? OR stu_name_en LIKE ?'
             . ' OR stu_name_ar LIKE ? OR forik_no LIKE ? OR guardian_mobile LIKE ?'
             . ' OR father_name LIKE ? OR mother_name LIKE ?'
             . ' OR address_vill LIKE ? OR address_dist LIKE ?)';
    // LIKE-এর % ও _ ইউজারই ইনপুট — ইজিন্সেপ হিসেবে ধরা যাবে না
    $like = '%' . str_replace(['%', '_'], ['\%', '\_'], $q) . '%';
    $types .= str_repeat('s', 10);
    array_push($params, $like, $like, $like, $like, $like, $like, $like, $like, $like, $like);
}
// --- পিতা/মাতার নাম — সাধারণ সার্চের আলাদা ঘর ---
// সাধারণ `q`-তে দুজনের নামই খোঁজা যায়, কিন্তু এখানে ঘরটি শুধু পরিবারের
// নামের জন্য — পিতা ও মাতা, দুজনের বাংলা + ইংরেজি + আরবি মিলিয়ে (৬টি কলাম)।
// প্যারামিটারের নাম `father` রাখা হয়েছে পুরোনো লিংক/বুকমার্ক নষ্ট না হওয়ার জন্য।
// এটি `missing=father`-এর ফিল্টার-box থেকে আলাদা প্যারামিটার, তাই দুটির
// নাম সংঘর্ষ করে না।
if ($father !== '' && mb_strlen($father) <= 64) {
    $where[] = '(father_name LIKE ? OR father_name_en LIKE ? OR father_name_ar LIKE ?'
             . ' OR mother_name LIKE ? OR mother_name_en LIKE ? OR mother_name_ar LIKE ?)';
    $like = '%' . str_replace(['%', '_'], ['\%', '\_'], $father) . '%';
    $types .= 'ssssss';
    array_push($params, $like, $like, $like, $like, $like, $like);
}
// --- জেলা + থানা ---
// মানগুলো নিচে তৈরি করা ড্রপডাউন থেকেই আসে, তাই হুবহু সমানতায় মিলিয়ে
// ধরা হচ্ছে (prepared statement — ইউজার ইনপুট কখনো কলাম-নামে যায় না)।
if ($dist !== '') {
    $where[] = 'address_dist = ?';
    $params[] = $dist;
    $types .= 's';
}
if ($thana !== '') {
    $where[] = 'address_ps = ?';
    $params[] = $thana;
    $types .= 's';
}
// --- ডক-স্ট্যাটাস ফিল্টার (মোবাইলের ৩/৩ ধারণা) ---
$docStat = (string)($_GET['docs'] ?? '');
if ($docStat === 'done') {
    $where[] = 'total_docs >= 3';
} elseif ($docStat === 'partial') {
    $where[] = '(total_docs > 0 AND total_docs < 3)';
} elseif ($docStat === 'none') {
    $where[] = 'total_docs = 0';
} elseif ($docStat === 'edited') {
    $where[] = 'is_edited = 1';
}

// --- কোন তথ্য খালি (ড্যাশবোর্ডের "তথ্য-স্বাস্থ্য" লিংক) ---
// ফিল্টার-বক্সের নাম → SQL শর্ত। কী-গুলো কঠোরভাবে এখানেই
// সংজ্ঞায়িত, তাই ইউজার-ইনপুট কখনো কলাম-নামে প্রবেশ করতে পারে না।
$MISSING = [
    'class'   => ['ক্লাস',       "class_name = '' OR class_name IS NULL"],
    'father'  => ['পিতার নাম',  "father_name = '' OR father_name IS NULL"],
    'mother'  => ['মাতার নাম',  "mother_name = '' OR mother_name IS NULL"],
    'mobile'  => ['মোবাইল',     "guardian_mobile = '' OR guardian_mobile IS NULL"],
    'birth'   => ['জন্ম তারিখ',  "birth_date = '' OR birth_date IS NULL"],
    'addr'    => ['ঠিকানা',      "address_vill = '' OR address_vill IS NULL"],
    'en'      => ['ইংরেজি নাম', "stu_name_en = '' OR stu_name_en IS NULL"],
    'ar'      => ['আরবি নাম',   "stu_name_ar = '' OR stu_name_ar IS NULL"],
    'result'  => ['ফলাফল',      "avg_num_final = '' OR avg_num_final IS NULL"],
    // ছবি/ডক-ঘাটতির লিংক
    'photo'   => ['ছবি তোলা বাকি', 'is_captured = 0'],
    'doc'     => ['ডক আংশিক/নেই', 'total_docs < 3'],
];
$missingKey = (string)($_GET['missing'] ?? '');
$missingLbl = '';
if ($missingKey !== '1' && isset($MISSING[$missingKey])) {
    $where[]    = '(' . $MISSING[$missingKey][1] . ')';
    $missingLbl = $MISSING[$missingKey][0];
} elseif ($missingKey === '1') {
    $where[]    = 'total_docs < 3';
    $missingLbl = '৩ ডকের কম';
}
$missing = $missingLbl !== '';
$w = implode(' AND ', $where);

// --- জেলা/থানার অপশন তালিকা ---
// একবারই সব আসন ঠিকানা গুঁজে ফিল্টার-বক্সের অপশন বানানো হয় (~২৭৩ সারি, নিজিগত
// খরচ নগণ্য)। থানার তালিকা নির্বাচিত জেলার উপর নির্ভরশীল, তাই জেলা বদলালে
// থানার অপশনও স্বয়ংক্রিয়ভাবে বদলায় (সার্ভার-সাইড, কোনো JS লাগে না)।
$geoRows = db()->query(
    "SELECT address_dist AS d, address_ps AS p, COUNT(*) AS c
       FROM students
      WHERE deleted_at IS NULL AND address_dist <> '' AND address_ps <> ''
      GROUP BY address_dist, address_ps
      ORDER BY address_dist, c DESC, address_ps"
)->fetch_all(MYSQLI_ASSOC);
$distCounts = [];   // জেলা => ছাত্র-সংখ্যা
$thanaByDist = [];  // জেলা => [থানা => ছাত্র-সংখ্যা]
foreach ($geoRows as $g) {
    $d = trim((string)$g['d']);
    $p = trim((string)$g['p']);
    if ($d === '' || $p === '') {
        continue;
    }
    $c = (int)$g['c'];
    $distCounts[$d] = ($distCounts[$d] ?? 0) + $c;
    $thanaByDist[$d][$p] = ($thanaByDist[$d][$p] ?? 0) + $c;
}
arsort($distCounts);   // সবচেয়ে ছাত্র-বেশি জেলা আগে
// নির্বাচিত জেলা থাকলে শুধু তার থানাগুলো, না থাকলে সব থানা জেলা-ভিত্তিক গ্রুপে
$shownThanas = ($dist !== '' && isset($thanaByDist[$dist])) ? [$dist => $thanaByDist[$dist]] : $thanaByDist;

$stmt = db()->prepare("SELECT COUNT(*) AS c FROM students WHERE $w");
if ($params) {
    $stmt->bind_param($types, ...$params);
}
$stmt->execute();
$total = (int)$stmt->get_result()->fetch_assoc()['c'];
$pages = max(1, (int)ceil($total / $per));
$page  = min($page, $pages);
$offset = ($page - 1) * $per;

$stmt = db()->prepare(
    "SELECT dakhila, stu_name, father_name, class_name, forik_no, guardian_mobile,
            is_captured, total_docs, is_edited, updated_at
       FROM students WHERE $w
      ORDER BY CAST(dakhila AS UNSIGNED), dakhila
      LIMIT $per OFFSET $offset");
if ($params) {
    $stmt->bind_param($types, ...$params);
}
$stmt->execute();
$rows = $stmt->get_result()->fetch_all(MYSQLI_ASSOC);

/** এই পেজের ছাত্রদের ডক-অবস্থা (৩ স্লটের ব্যাজের জন্য)। */
$docMap = [];
if ($rows) {
    $keys = [];
    foreach ($rows as $r) {
        $keys[] = "'" . db()->real_escape_string((string)$r['dakhila']) . "'";
    }
    $rs = db()->query(
        'SELECT dakhila, doc_type, is_verified, deleted_at FROM documents
          WHERE dakhila IN (' . implode(',', $keys) . ')');
    while ($d = $rs->fetch_assoc()) {
        $docMap[(string)$d['dakhila']][(string)$d['doc_type']] = $d;
    }
}

$classes = db()->query(
    "SELECT DISTINCT class_name FROM students
      WHERE deleted_at IS NULL AND class_name IS NOT NULL AND class_name <> ''
      ORDER BY class_name")->fetch_all(MYSQLI_ASSOC);

/** ফিল্টার-প্রিজার্ভ করে লিংক বানানো। */
function page_link(array $over): string
{
    $base = [
        'q' => (string)($_GET['q'] ?? ''),
        'class' => (string)($_GET['class'] ?? ''),
        'father' => (string)($_GET['father'] ?? ''),
        'dist' => (string)($_GET['dist'] ?? ''),
        'ps' => (string)($_GET['ps'] ?? ''),
        'docs' => (string)($_GET['docs'] ?? ''),
        'missing' => (string)($_GET['missing'] ?? ''),
        'page' => (string)($_GET['page'] ?? '1'),
    ];
    $q = array_merge($base, $over);
    $q = array_filter($q, fn($v) => $v !== '' && $v !== null);
    return 'students.php?' . http_build_query($q);
}

/** ডক-ব্যাজ: আছে/যাচাই/deleted। */
function doc_badge(array $docMap, string $dakhila, string $type): string
{
    $d = $docMap[$dakhila][$type] ?? null;
    if ($d === null) {
        return '<span class="badge b-no" title="নেই">—</span>';
    }
    if ($d['deleted_at'] !== null) {
        return '<span class="badge b-mut" title="মুছে ফেলা হয়েছে">✕</span>';
    }
    return ((int)$d['is_verified'] === 1)
        ? '<span class="badge b-ok" title="আছে ও যাচাইকৃত">✓</span>'
        : '<span class="badge b-wait" title="আছে, যাচাই বাকি">●</span>';
}

layout_header('ছাত্র-তালিকা', $user);
?>
<form class="filters" method="get">
  <input type="text" name="q" value="<?= h($q) ?>"
         placeholder="🔍 দাখিলা/নাম/ফরিক/মোবাইল/ঠিকানা…" style="min-width:250px">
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
    <option value="edited"<?= $docStat === 'edited' ? ' selected' : '' ?>>সম্পাদিত</option>
  </select>
  <input type="text" name="father" value="<?= h($father) ?>"
         placeholder="👨 পিতা/মাতার নাম" style="min-width:170px"
         title="শুধু পিতা বা মাতার নামে খুঁজুন (বাংলা / English / Arabic)">
  <select name="dist" onchange="this.form.submit()" title="জেলা">
    <option value="">সব জেলা</option>
    <?php foreach ($distCounts as $dn => $dc): ?>
      <option value="<?= h($dn) ?>"<?= $dn === $dist ? ' selected' : '' ?>><?= h($dn) ?> (<?= $dc ?>)</option>
    <?php endforeach; ?>
  </select>
  <select name="ps" onchange="this.form.submit()" title="থানা / উপজেলা">
    <option value="">সব থানা</option>
    <?php foreach ($shownThanas as $gd => $ts): ?>
      <?php if (count($shownThanas) > 1): ?><optgroup label="<?= h($gd) ?>"><?php endif; ?>
      <?php foreach ($ts as $tn => $tc): ?>
        <option value="<?= h($tn) ?>"<?= $tn === $thana ? ' selected' : '' ?>><?= h($tn) ?> (<?= $tc ?>)</option>
      <?php endforeach; ?>
      <?php if (count($shownThanas) > 1): ?></optgroup><?php endif; ?>
    <?php endforeach; ?>
  </select>
  <select name="missing" onchange="this.form.submit()">
    <option value="">সবাই</option>
    <option value="1"<?= $missingKey === '1' ? ' selected' : '' ?>>৩ ডকের কম</option>
    <?php foreach ($MISSING as $k => [$lbl, $cond]): ?>
      <option value="<?= h($k) ?>"<?= $missingKey === $k ? ' selected' : '' ?>><?= h($lbl) ?> নেই</option>
    <?php endforeach; ?>
  </select>
  <button type="submit">খুঁজুন</button>
  <?php if ($q !== '' || $class !== '' || $father !== '' || $dist !== ''
            || $thana !== '' || $docStat !== '' || $missing): ?>
    <a class="btn ghost" href="students.php">রিসেট</a>
  <?php endif; ?>
  <?php
    $exportQuery = http_build_query(array_filter([
        'class'   => $class,
        'missing' => $missingKey !== '' ? $missingKey : '',
        'docs'    => $docStat,
        'q'       => $q,
        'father'  => $father,
        'dist'    => $dist,
        'ps'      => $thana,
        'format'  => 'csv',
    ]));
  ?>
  <a class="btn ghost" href="report.php?<?= $exportQuery ?>" title="বর্তমান তালিকার ফিল্টার অনুযায়ী Excel/CSV এক্সপোর্ট">📥 Excel/CSV এক্সপোর্ট</a>
  <span class="muted" style="margin-left:auto">
    <?php if ($father !== ''): ?>
      পিতা/মাতা <b><?= h($father) ?></b> ·
    <?php endif; ?>
    <?php if ($dist !== '' || $thana !== ''): ?>
      ঠিকানা <b><?= h(trim($dist . ' / ' . $thana, ' /')) ?></b> ·
    <?php endif; ?>

    <?php if ($missingLbl !== ''): ?>
      <b><?= h($missingLbl) ?></b> নেই এমন <?= $total ?> জন ·
    <?php endif; ?>
    মোট <?= $total ?> · পেজ <?= $page ?>/<?= $pages ?>
  </span>
</form>

<table>
  <thead>
    <tr><th>দাখিলা</th><th>নাম</th><th>পিতার নাম</th><th>ক্লাস</th><th>ফরিক</th><th>ডক (PHOTO/BIRTH/FORM)</th><th>মোবাইল</th><th>আপডেট</th><th></th></tr>
  </thead>
  <tbody>
  <?php foreach ($rows as $r): $d = (string)$r['dakhila']; ?>
    <tr>
      <td><b><?= h($d) ?></b><?= ((int)$r['is_edited'] === 1) ? ' <span class="badge b-mut">সম্পাদিত</span>' : '' ?></td>
      <td><a href="student.php?dakhila=<?= urlencode($d) ?>"><?= h((string)$r['stu_name']) ?></a></td>
      <td><?= h((string)$r['father_name']) ?: '<span class="muted">—</span>' ?></td>
      <td><?= h((string)$r['class_name']) ?></td>
      <td><?= h((string)$r['forik_no']) ?></td>
      <td><?= doc_badge($docMap, $d, 'PHOTO') ?> <?= doc_badge($docMap, $d, 'BIRTH') ?> <?= doc_badge($docMap, $d, 'FORM') ?>
          <span class="muted"><?= (int)$r['total_docs'] ?>/3</span></td>
      <td><?= h((string)$r['guardian_mobile']) ?></td>
      <td><?= dt((string)$r['updated_at']) ?></td>
      <td><a class="btn ghost tiny" href="student.php?dakhila=<?= urlencode($d) ?>">বিস্তারিত</a></td>
    </tr>
  <?php endforeach; ?>
  <?php if (!$rows): ?>
    <tr><td colspan="9" class="muted">কোনো ছাত্র পাওয়া যায়নি (ফিল্টার বদলে দেখুন)।</td></tr>
  <?php endif; ?>
  </tbody>
</table>

<div class="pager">
  <?php if ($page > 1): ?>
    <a href="<?= h(page_link(['page' => (string)($page - 1)])) ?>">← আগের</a>
  <?php endif; ?>
  <span><?= $page ?> / <?= $pages ?></span>
  <?php if ($page < $pages): ?>
    <a href="<?= h(page_link(['page' => (string)($page + 1)])) ?>">পরের →</a>
  <?php endif; ?>
  <a class="btn ghost" href="report.php?<?= http_build_query(array_filter([
      'class' => $class, 'docs' => $docStat, 'missing' => $missingKey,
      'father' => $father, 'dist' => $dist, 'ps' => $thana,
  ])) ?>">CSV রিপোর্ট →</a>
</div>
<?php layout_footer(); ?>
