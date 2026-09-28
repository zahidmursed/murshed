<?php
/**
 * admin/_teacher_row.php — একজন শিক্ষকের টেবিল-সারি (গ্রুপ/সাধারণ দুই ভিউতেই)।
 *
 * চালার আগে `$t` (শিক্ষক-রো), `$docRows` (ডক-ম্যাপ), `$docLabels`,
 * `$flat` (সাধারণ ভিউ হলে true) — এই ভেরিয়েবলগুলো দরকার।
 */
declare(strict_types=1);
if (!isset($t, $docRows, $docLabels, $flat)) {
    exit('row partial: প্রয়োজনীয় ভেরিয়েবল নেই');
}

$has    = !empty($t['photo_path']);
$key    = $t['class_name'] . "\x1f" . $t['forik'];
$docs   = $docRows[$key] ?? [];
$name   = (string)($t['name_bn'] ?: $t['name_en']);
$cnRaw  = rawurlencode((string)$t['class_name']);
$frRaw  = rawurlencode((string)$t['forik']);

// ডকুমেন্ট-লিংক (থাকলেই)
$docBits = [];
$docCount = 0;
foreach ($docLabels as [$dt, $dl]) {
    if (!empty($docs[$dt]['storage_path'])) {
        $docCount++;
        $docBits[] = '<a class="dl" href="teacher_doc.php?class_name=' . $cnRaw
            . '&amp;forik=' . $frRaw . '&amp;doc_type=' . $dt . '&amp;raw=1"'
            . ' target="_blank" rel="noopener">' . h($dl) . '</a>';
    }
}

$thumb = $has
    ? 'teacher_photo.php?class_name=' . $cnRaw . '&amp;forik=' . $frRaw
    : '';
// বড় প্রিভিউ-এর জন্য ডেটা (লাইটবক্স খোলার সময় জানা লাগে)
$big = $has ? 'teacher_photo.php?class_name=' . $cnRaw . '&amp;forik=' . $frRaw
            . '&amp;raw=1' : '';
?>
<tr class="<?= $has ? 'has-photo' : 'no-photo' ?>">
  <td class="thumbcell">
    <?php if ($has): ?>
      <button type="button" class="thumbbtn js-preview"
              data-src="<?= h($thumb) ?>"
              data-big="<?= h($big) ?>"
              data-name="<?= h($name) ?>"
              data-class="<?= h((string)$t['class_name']) ?>"
              data-forik="<?= h((string)$t['forik']) ?>"
              data-mobile="<?= h((string)($t['mobile'] ?? '')) ?>"
              data-at="<?= h((string)($t['photo_at'] ?? '')) ?>"
              data-by="<?= h((string)($t['photo_by_name'] ?? '')) ?>"
              data-docs="<?= h(implode(',', array_keys(array_filter($docs, fn($x) => !empty($x['storage_path']))))) ?>"
              aria-label="<?= h($name) ?> — ছবি বড় করে দেখুন">
        <img class="thumb" alt="" loading="lazy" src="<?= h($thumb) ?>">
      </button>
    <?php else: ?>
      <span class="thumbempty" aria-hidden="true">—</span>
    <?php endif; ?>
  </td>
  <td class="nm">
    <?= h($name) ?>
    <?php
    // প্রাতিষ্ঠানিক তথ্য (v18) — নামের নিচে ছোট করে; সব না থাকলে সারি বাড়ে না
    $meta = [];
    if (!empty($t['designation'])) $meta[] = (string)$t['designation'];
    if (!empty($t['department'])) $meta[] = (string)$t['department'];
    if (!empty($t['uid']))         $meta[] = 'UID ' . (int)$t['uid'];
    if ($meta):
    ?>
      <div class="muted" style="font-size:11px;"><?= h(implode(' · ', $meta)) ?></div>
    <?php endif; ?>
  </td>
  <?php if ($flat): ?>
    <td><?= h((string)$t['class_name']) ?></td>
    <td><?= $t['forik'] === '' ? '<span class="pill loose">পুরো ক্লাস</span>' : h((string)$t['forik']) ?></td>
  <?php endif; ?>
  <td class="mono"><?= h((string)($t['mobile'] ?? '')) ?></td>
  <td>
    <?php if ($docBits): ?>
      <?= implode(' · ', $docBits) ?>
      <span class="muted" style="font-size:11px;">(<?= $docCount ?>/২)</span>
    <?php else: ?>
      <span class="muted">—</span>
    <?php endif; ?>
  </td>
  <td class="muted" style="font-size:12px;"><?= h((string)($t['photo_at'] ?? '')) ?></td>
  <td class="muted" style="font-size:12px;"><?= h((string)($t['photo_by_name'] ?? '')) ?></td>
</tr>
