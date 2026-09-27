<?php
/**
 * admin/teachers.php — শিক্ষক-তালিকা ও তাঁদের ছবি (v16)।
 *
 * ছবিগুলো অ্যাপের ক্যামেরা থেকে push_teacher.php দিয়ে আসে; এখানে শুধু
 * দেখা/ছবি-হিসাব। ডাউনলোড লিংকটি নিবন্ধিত-ফাইল পাথ ব্যবহার করে
 * (`admin/file.php`), তাই `uploads/`-এর বাইরে যাওয়া অসম্ভব।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

$q      = trim((string)($_GET['q'] ?? ''));
$class  = trim((string)($_GET['class'] ?? ''));
$photos = (string)($_GET['photos'] ?? ''); // all | yes | no
$per    = 60;
$page   = max(1, (int)($_GET['page'] ?? 1));

$where  = ['1=1'];
$params = [];
$types  = '';
if ($class !== '') {
    $where[] = 'class_name = ?';
    $params[] = $class;
    $types .= 's';
}
if ($q !== '' && mb_strlen($q) <= 64) {
    $where[] = '(name_bn LIKE ? OR name_en LIKE ? OR class_name LIKE ?'
             . ' OR forik LIKE ? OR mobile LIKE ?)';
    $like = '%' . str_replace(['%', '_'], ['\%', '\_'], $q) . '%';
    $types .= str_repeat('s', 5);
    array_push($params, $like, $like, $like, $like, $like);
}
if ($photos === 'yes') {
    $where[] = "photo_path IS NOT NULL AND photo_path != ''";
} elseif ($photos === 'no') {
    $where[] = "(photo_path IS NULL OR photo_path = '')";
}

$whereSql = implode(' AND ', $where);
$countSql = "SELECT COUNT(*) AS c FROM teachers WHERE $whereSql";
$st = db()->prepare($countSql);
if ($params) $st->bind_param($types, ...$params);
$st->execute();
$total = (int)($st->get_result()->fetch_assoc()['c'] ?? 0);

$st = db()->prepare("SELECT t.*, u.full_name AS photo_by_name
                     FROM teachers t
                     LEFT JOIN users u ON u.id = t.photo_by
                     WHERE $whereSql
                     ORDER BY t.class_name, CAST(NULLIF(t.forik,'') AS INTEGER), t.forik
                     LIMIT ? OFFSET ?");
$types2 = $types . 'ii';
$params2 = array_merge($params, [$per, ($page - 1) * $per]);
$st->bind_param($types2, ...$params2);
$st->execute();
$rows = $st->get_result()->fetch_all(MYSQLI_ASSOC);

// ক্লাস-ড্রপডাউন
$classes = db()->query('SELECT DISTINCT class_name FROM teachers
                        ORDER BY class_name')->fetch_all(MYSQLI_ASSOC);

$withPhoto = (int)(db()->query("SELECT COUNT(*) AS c FROM teachers
    WHERE photo_path IS NOT NULL AND photo_path != ''")
    ->fetch_assoc()['c'] ?? 0);

// প্রতি শিক্ষকের ডকুমেন্ট (ভোটার আইডি/ফরম) — এক কোয়েরিতে সবাই
$docRows = [];
$res = db()->query('SELECT class_name, forik, doc_type, storage_path
                    FROM teacher_docs');
if ($res) {
    while ($r = $res->fetch_assoc()) {
        $docRows[$r['class_name'] . "\x1f" . $r['forik']][$r['doc_type']] = $r;
    }
}

$qEsc   = rawurlencode($q);
$clsEsc = rawurlencode($class);

layout_header('শিক্ষক তালিকা', $user);
?>
<form method="get" class="filters">
  <input type="text" name="q" value="<?= h($q) ?>" placeholder="নাম/ক্লাস/মোবাইল">
  <select name="class">
    <option value="">সব ক্লাস</option>
    <?php foreach ($classes as $c): $cn = (string)$c['class_name']; ?>
      <option value="<?= h($cn) ?>"<?= $cn === $class ? ' selected' : '' ?>><?= h($cn) ?></option>
    <?php endforeach; ?>
  </select>
  <select name="photos">
    <option value=""<?= $photos === '' ? ' selected' : '' ?>>সব</option>
    <option value="yes"<?= $photos === 'yes' ? ' selected' : '' ?>>ছবি আছে</option>
    <option value="no"<?= $photos === 'no' ? ' selected' : '' ?>>ছবি নেই</option>
  </select>
  <button type="submit">ফিল্টার</button>
  <a class="btn" href="teachers.php">রিসেট</a>
</form>

<p class="muted">
  মোট <?= (int)$total ?> জন ·
  ছবি আছে <b><?= $withPhoto ?></b> জন ·
  ছবি নেই <b><?= max(0, (int)$total - $withPhoto) ?></b> জন
  (তালিকা অ্যাপের শিক্ষক-তালিকা থেকে সিঙ্কে আসে; ছবি আলাদা করে ক্যামেরা থেকে তোলা হয়)
</p>

<?php if (!$rows): ?>
  <p class="muted">
    এখনো কোনো শিক্ষক এসেনি। অ্যাপে <b>ক্লাউড সিঙ্ক</b> → "এখন সিঙ্ক করুন" চাপলে
    শিক্ষক-তালিকা (নাম, ক্লাস, ফরিক, মোবাইল) সার্ভারে এসে এই তালিকায় দেখা যাবে —
    ছবি থাকা বাধ্যতামূলক নয়।
  </p>
<?php else: ?>
<table>
  <tr>
    <th>ছবি</th><th>নাম</th><th>ক্লাস</th><th>ফরিক</th>
    <th>মোবাইল</th><th>ডকুমেন্ট</th><th>ছবির সময়</th><th>তুলেছেন</th>
  </tr>
  <?php
  foreach ($rows as $t):
      $has = !empty($t['photo_path']);
      $key = $t['class_name'] . "\x1f" . $t['forik'];
      $docs = $docRows[$key] ?? [];
      $docBits = [];
      foreach ([['VOTER_ID', 'ভোটার আইডি'], ['FORM', 'ফরম']] as [$dt, $dl]) {
          if (!empty($docs[$dt]['storage_path'])) {
              $q2 = 'teacher_doc.php?class_name=' . rawurlencode((string)$t['class_name'])
                  . '&forik=' . rawurlencode((string)$t['forik'])
                  . '&doc_type=' . $dt . '&raw=1';
              $docBits[] = '<a href="' . $q2 . '" target="_blank">' . h($dl) . '</a>';
          }
      }
  ?>
  <tr>
    <td>
      <?php if ($has): ?>
        <a href="teacher_photo.php?class_name=<?= rawurlencode((string)$t['class_name']) ?>&amp;forik=<?= rawurlencode((string)$t['forik']) ?>&amp;raw=1" target="_blank">
          <img class="thumb" alt=""
               src="teacher_photo.php?class_name=<?= rawurlencode((string)$t['class_name']) ?>&amp;forik=<?= rawurlencode((string)$t['forik']) ?>">
        </a>
      <?php else: ?>
        <span class="muted">—</span>
      <?php endif; ?>
    </td>
    <td><?= h((string)($t['name_bn'] ?: $t['name_en'])) ?></td>
    <td><?= h((string)$t['class_name']) ?></td>
    <td><?= $t['forik'] === '' ? '<span class="muted">পুরো ক্লাস</span>' : h((string)$t['forik']) ?></td>
    <td><?= h((string)($t['mobile'] ?? '')) ?></td>
    <td><?= $docBits ? implode(' · ', $docBits) : '<span class="muted">—</span>' ?></td>
    <td><?= h((string)($t['photo_at'] ?? '')) ?></td>
    <td><?= h((string)($t['photo_by_name'] ?? '')) ?></td>
  </tr>
  <?php endforeach; ?>
</table>

<?php
$pages = (int)ceil($total / $per);
if ($pages > 1):
    echo '<p class="pager">';
    for ($i = 1; $i <= $pages; $i++) {
        $on = $i === $page ? ' class="on"' : '';
        echo '<a' . $on . ' href="teachers.php?q=' . $qEsc . '&class=' . $clsEsc
            . '&photos=' . rawurlencode($photos) . '&page=' . $i . '">' . $i . '</a>';
    }
    echo '</p>';
endif;
endif;
layout_footer();
