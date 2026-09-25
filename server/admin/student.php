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
?>
<dl class="kv">
  <dt>দাখিলা</dt><dd><b><?= h($dakhila) ?></b></dd>
  <dt>নাম</dt><dd><?= h((string)$s['stu_name']) ?> <?= ((int)$s['is_edited'] === 1) ? '<span class="badge b-mut">ফোনে সম্পাদিত</span>' : '' ?></dd>
  <dt>ক্লাস / ফরিক</dt><dd><?= h((string)$s['class_name']) ?> · <?= h((string)$s['forik_no']) ?>
      <?= $s['class_level'] !== null && $s['class_level'] !== '' ? ' (লেভেল ' . h((string)$s['class_level']) . ')' : '' ?></dd>
  <dt>পিতা / মাতা</dt><dd><?= h((string)$s['father_name']) ?> / <?= h((string)$s['mother_name']) ?></dd>
  <dt>অভিভাবকের মোবাইল</dt><dd><?= h((string)$s['guardian_mobile']) ?></dd>
  <dt>জন্ম তারিখ / সনদ</dt><dd><?= h((string)$s['birth_date']) ?> · <?= h((string)$s['birth_certificate_no']) ?></dd>
  <dt>ঠিকানা</dt><dd><?= h(trim((string)$s['address_vill'] . ' ' . (string)$s['address_po'] . ' ' . (string)$s['address_ps'] . ' ' . (string)$s['address_dist'])) ?></dd>
  <dt>ডক-অবস্থা</dt><dd>
    <?= ((int)$s['is_captured'] === 1) ? '<span class="badge b-ok">ছবি আছে</span>' : '<span class="badge b-no">ছবি নেই</span>' ?>
    · মোট <?= (int)$s['total_docs'] ?>/3 স্লট
    <?= $noteCount > 0 ? ' · কেস-নোট: ' . $noteCount : '' ?>
  </dd>
</dl>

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
