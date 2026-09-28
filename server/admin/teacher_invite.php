<?php
/**
 * admin/teacher_invite.php — শিক্ষক-ডকুমেন্ট আমন্ত্রণ তৈরি ও পাঠানো।
 *
 * ফিল্টার teachers.php-এর মতোই (একই `teachers_filter()`), তাই "যে ক্লাসের
 * ছবি নেই" সেই ক্লাস বেছে নিয়ে সরাসরি ঐ ১২–২০ জনের লিংক বানানো যায়।
 *
 * শিক্ষক লিংক খুলে নিজের ফোন থেকেই আপলোড করবেন — অ্যাপ, লগইন বা সিঙ্ক লাগবে না।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_teachers_query.php';
require_once __DIR__ . '/_invite_lib.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

$f   = teachers_filter($_GET);
$only = (string)($_GET['only'] ?? 'missing');   // 'missing' | ''

/** ফিল্টার-যুক্ত লিংক (redirect ও বাটন-ফর্মে ব্যবহার)। */
$qs = http_build_query(array_filter([
    'q' => $f['q'], 'class' => $f['class'], 'forik' => $f['forik'],
    'photos' => $f['photos'], 'sort' => $f['sort'], 'only' => $only,
]));

// POST: "ছাঁটিসহ সবার লিংক বানান"
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $rows = teachers_fetch($f['where'], $f['params'], $f['types'], null, 0);
    $made = 0;
    foreach ($rows as $r) {
        $inv = invite_ensure((string)$r['class_name'], (string)$r['forik'],
                             (string)($user['id'] ?? ''));
        if (!empty($inv['token'])) {
            $made++;
        }
    }
    flash($made > 0
        ? "{$made} জন শিক্ষকের লিংক তৈরি হয়েছে।"
        : 'কোনো লিংক তৈরি হয়নি (হয়তো ফিল্টারে কেউ নেই)।');
    redirect('teacher_invite.php' . ($qs !== '' ? '?' . $qs : ''));
}

$docMap = invite_docs_map();
$rows   = teachers_fetch($f['where'], $f['params'], $f['types'], null, 0, $f['sort'], false);

$invByTeacher = [];
$st = db()->query('SELECT token, class_name, forik, expires_at, used_count
                   FROM teacher_invites WHERE revoked = 0 AND expires_at > NOW()');
while ($r = $st->fetch_assoc()) {
    $invByTeacher[$r['class_name'] . "\x1f" . $r['forik']] = $r;
}

// শুধু-বাকি: যাদের ছবি বা কোনো ডকুমেন্ট এখনো নেই
if ($only === 'missing') {
    $rows = array_values(array_filter($rows, function (array $r) use ($docMap): bool {
        if (empty($r['photo_path'])) {
            return true;
        }
        $key = $r['class_name'] . "\x1f" . $r['forik'];
        foreach (invite_slots() as $slot => $m) {
            if ($slot !== 'PHOTO' && empty($docMap[$key][$slot]['storage_path'])) {
                return true;
            }
        }
        return false;
    }));
}

$invited = count(array_filter($rows,
    fn($r) => isset($invByTeacher[$r['class_name'] . "\x1f" . $r['forik']])));


layout_header('শিক্ষক ডকুমেন্ট আমন্ত্রণ', $user);
?>
<form method="get" class="filters">
  <input type="text" name="q" value="<?= h($f['q']) ?>" placeholder="নাম/ক্লাস/বিভাগ/পদবি/UID/মোবাইল">
  <input type="text" name="class" value="<?= h($f['class']) ?>" placeholder="ক্লাস">
  <input type="text" name="forik" value="<?= h($f['forik']) ?>" placeholder="ফরিক">
  <select name="photos" onchange="this.form.submit()">
    <option value=""<?= $f['photos'] === '' ? ' selected' : '' ?>>সব</option>
    <option value="no"<?= $f['photos'] === 'no' ? ' selected' : '' ?>>ছবি নেই</option>
    <option value="yes"<?= $f['photos'] === 'yes' ? ' selected' : '' ?>>ছবি আছে</option>
    <option value="nodocs"<?= $f['photos'] === 'nodocs' ? ' selected' : '' ?>>ডকুমেন্ট নেই</option>
  </select>
  <select name="only" onchange="this.form.submit()">
    <option value="missing"<?= $only === 'missing' ? ' selected' : '' ?>>শুধু যাদের কিছু বাকি</option>
    <option value=""<?= $only === '' ? ' selected' : '' ?>>সবাই</option>
  </select>
  <button type="submit">ফিল্টার</button>
  <a class="btn ghost" href="teachers.php">← শিক্ষক তালিকা</a>
</form>

<div class="toolbar">
  <form method="post" onsubmit="return confirm('এই তালিকার সবার লিংক তৈরি হবে — চালিয়ে যাবেন?')">
    <?= csrf_field() ?>
    <input type="hidden" name="q" value="<?= h($f['q']) ?>">
    <input type="hidden" name="class" value="<?= h($f['class']) ?>">
    <input type="hidden" name="forik" value="<?= h($f['forik']) ?>">
    <input type="hidden" name="photos" value="<?= h($f['photos']) ?>">
    <button type="submit">🔗 এই তালিকার সবার লিংক বানান (<?= count($rows) ?>)</button>
  </form>
  <button type="button" onclick="window.print()">🖨 প্রিন্ট</button>
  <span class="muted" style="font-size:12px;">
    লিংক পাঠানোর পর শিক্ষক নিজের ফোন থেকেই ছবি পাঠাবেন — অ্যাপ বা লগইন লাগবে না।
  </span>
</div>

<p class="muted">
  এই ফিল্টারে <b><?= count($rows) ?></b> জন শিক্ষক · লিংক তৈরি আছে <b><?= $invited ?></b> জনের
</p>

<table class="tdocs">
  <thead>
    <tr><th>নাম</th><th>ক্লাস</th><th>ফরিক</th><th>মোবাইল</th>
        <th>অবস্থা</th><th>লিংক</th><th>পাঠান</th></tr>
  </thead>
  <tbody>
  <?php foreach ($rows as $r):
      $key = $r['class_name'] . "\x1f" . $r['forik'];
      $have = [];
      if (!empty($r['photo_path'])) {
          $have[] = 'ছবি';
      }
      foreach (invite_slots() as $slot => $meta) {
          if ($slot !== 'PHOTO' && !empty($docMap[$key][$slot]['storage_path'])) {
              $have[] = $meta[0];
          }
      }
      $inv = $invByTeacher[$key] ?? null;
      $wa  = invite_wa_number($r['mobile'] ?? '');
      $url = $inv ? invite_url((string)$inv['token']) : '';
      $waText = 'আসসালামু আলাইকুম। মাদ্রাসার অফিস থেকে আপনার তথ্য সংরক্ষণের জন্য '
              . 'অনুরোধ করা হচ্ছে। নিচের লিংকে চাপ দিয়ে আপনার ছবি, ভোটার আইডি '
              . 'ও ফরম পাঠান।' . "\n" . $url;
  ?>
    <tr>
      <td class="nm"><?= h((string)($r['name_bn'] ?: $r['name_en'])) ?>
        <?php if (!empty($r['designation'])): ?>
          <div class="muted" style="font-size:11px;"><?= h((string)$r['designation']) ?></div>
        <?php endif; ?>
      </td>
      <td><?= h((string)$r['class_name']) ?></td>
      <td><?= h((string)$r['forik']) ?></td>
      <td class="mono"><?= h((string)($r['mobile'] ?? '')) ?></td>
      <td>
        <?php if (count($have) >= 3): ?>
          <span class="badge b-ok">সম্পূর্ণ</span>
        <?php else: ?>
          <span class="badge b-wait"><?= 3 - count($have) ?>/৩ বাকি</span>
          <span class="muted" style="font-size:11px;"><?= h(implode(' · ', $have) ?: '—') ?></span>
        <?php endif; ?>
      </td>
      <td>
        <?php if ($url !== ''): ?>
          <input type="text" class="invlink" readonly value="<?= h($url) ?>"
                 onclick="this.select()" title="চাপ দিলে পুরো লিংক সিলেক্ট হবে">
          <?php if ((int)$inv['used_count'] > 0): ?>
            <div class="muted" style="font-size:11px;">ব্যবহৃত <?= (int)$inv['used_count'] ?>
                 বার · মেয়াদ <?= h(dt((string)$inv['expires_at'])) ?></div>
          <?php endif; ?>
        <?php else: ?>
          <form method="post" style="display:inline">
            <?= csrf_field() ?>
            <input type="hidden" name="q" value="<?= h($f['q']) ?>">
            <input type="hidden" name="class" value="<?= h($f['class']) ?>">
            <input type="hidden" name="forik" value="<?= h($f['forik']) ?>">
            <input type="hidden" name="photos" value="<?= h($f['photos']) ?>">
            <button type="submit" class="tiny">লিংক বানান</button>
          </form>
        <?php endif; ?>
      </td>
      <td>
        <?php if ($url !== '' && $wa !== ''): ?>
          <a class="btn tiny" target="_blank" rel="noopener"
             href="https://wa.me/<?= h($wa) ?>?text=<?= rawurlencode($waText) ?>">💬 WhatsApp</a>
        <?php elseif ($url !== ''): ?>
          <span class="muted" style="font-size:11px;">মোবাইল নেই</span>
        <?php endif; ?>
      </td>
    </tr>
  <?php endforeach; ?>
  <?php if (!$rows): ?>
    <tr><td colspan="7" class="muted">এই ফিল্টারে কোনো শিক্ষক নেই।</td></tr>
  <?php endif; ?>
  </tbody>
</table>

<?php layout_footer(); ?>
