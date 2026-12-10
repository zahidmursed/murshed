<?php
/**
 * admin/_teacher_row.php — একজন শিক্ষকের টেবিল-সারি (গ্রুপ/সাধারণ দুই ভিউতেই)।
 *
 * চালার আগে `$t` (শিক্ষক-রো), `$docRows` (ডক-ম্যাপ), `$docLabels`,
 * `$flat` (সাধারণ ভিউ হলে true), `$sl` (ক্রম) — এই ভেরিয়েবলগুলো দরকার।
 */
declare(strict_types=1);
if (!isset($t, $docRows, $docLabels, $flat, $sl)) {
    exit('row partial: প্রয়োজনীয় ভেরিয়েবল নেই');
}

$has    = !empty($t['photo_path']);
$key    = $t['class_name'] . "\x1f" . $t['forik'];
$docs   = $docRows[$key] ?? [];
$name   = (string)($t['name_bn'] ?: $t['name_en']);
$cnRaw  = rawurlencode((string)$t['class_name']);
$frRaw  = rawurlencode((string)$t['forik']);
$mobile = trim((string)($t['mobile'] ?? ''));
$phoneDigits = preg_replace('/\D+/', '', $mobile) ?? '';
$waDigits = $phoneDigits;
if ($waDigits !== '' && strncmp($waDigits, '0', 1) === 0) {
    $waDigits = '880' . substr($waDigits, 1);
} elseif ($waDigits !== '' && strncmp($waDigits, '880', 3) !== 0) {
    $waDigits = '880' . $waDigits;
}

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
    ? 'teacher_photo.php?class_name=' . $cnRaw . '&forik=' . $frRaw
    : '';
// বড় প্রিভিউ-এর জন্য ডেটা (লাইটবক্স খোলার সময় জানা লাগে)
$big = $has ? 'teacher_photo.php?class_name=' . $cnRaw . '&forik=' . $frRaw
            . '&raw=1' : '';
?>
<tr class="<?= $has ? 'has-photo' : 'no-photo' ?>">
  <td class="sl" title="ক্রম"><?= (int)$sl ?></td>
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
              data-dept="<?= h((string)($t['department'] ?? '')) ?>"
              data-desig="<?= h((string)($t['designation'] ?? '')) ?>"
              data-uid="<?= h((string)($t['uid'] ?? '')) ?>"
              data-docn="<?= (int)$docCount ?>"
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
    <div class="tq" aria-label="ডেটা-মান">
      <span class="q<?= $has ? ' on' : ' off' ?>" title="ছবি <?= $has ? 'আছে' : 'নেই' ?>">📷</span>
      <span class="q<?= $docCount > 0 ? ' on' : ' off' ?>" title="ডকুমেন্ট <?= $docCount ?>/২">📄<?= $docCount ?>/২</span>
      <span class="q<?= $mobile !== '' ? ' on' : ' off' ?>" title="মোবাইল <?= $mobile !== '' ? 'আছে' : 'নেই' ?>">📱</span>
    </div>
  </td>
  <?php if ($flat): ?>
    <td><?= h((string)$t['department']) ?></td>
    <td><?= h((string)$t['class_name']) ?></td>
    <td><?= $t['forik'] === '' ? '<span class="pill loose">পুরো জামাত</span>' : h((string)$t['forik']) ?></td>
  <?php endif; ?>
  <td class="mono">
    <?php if ($mobile !== ''): ?>
      <a href="tel:<?= h($phoneDigits) ?>" aria-label="<?= h($name) ?>-কে কল করুন"><?= h($mobile) ?></a>
      <span class="phone-actions">
        <a href="tel:<?= h($phoneDigits) ?>" title="সাধারণ কল" aria-label="সাধারণ কল">📞</a>
        <?php if (strlen($waDigits) >= 10): ?>
          <a href="https://wa.me/<?= h($waDigits) ?>" target="_blank" rel="noopener" title="WhatsApp কল/চ্যাট" aria-label="WhatsApp খুলুন">WhatsApp</a>
        <?php endif; ?>
      </span>
    <?php else: ?>—<?php endif; ?>
  </td>
  <td>
    <a class="dl" href="teacher_docs.php?class_name=<?= $cnRaw ?>&amp;forik=<?= $frRaw ?>">ডকুমেন্ট পরিচালনা</a><br>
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
