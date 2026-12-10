<?php
/**
 * admin/tambih_followups.php — ফলো-আপ তালিকা (বাকি/সম্পন্ন/বাতিল)
 * ustaz → নিজের স্কোপের রেকর্ড; admin → সব
 */
declare(strict_types=1);

require_once __DIR__ . '/_tambih_lib.php';
require_once __DIR__ . '/_layout.php';
$user = require_tambih_user();
$isAdmin = tambih_is_admin($user);
$uid = (string)$user['id'];

// POST: followup সম্পন্ন/বাতিল
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $action = (string)($_POST['action'] ?? '');
    $wid = (int)($_POST['warning_id'] ?? 0);
    $st2 = (string)($_POST['st'] ?? '');
    if ($action === 'followup' && $wid > 0 && in_array($st2, ['done', 'cancelled'], true)) {
        // রেকর্ড স্কোপে আছে কিনা যাচাই
        $chk = db()->prepare('SELECT class_id, section_id, created_by FROM student_warnings
                               WHERE id = ? AND deleted_at IS NULL');
        $chk->bind_param('i', $wid);
        $chk->execute();
        $w = $chk->get_result()->fetch_assoc();
        $chk->close();
        $ok = $w !== null
            && tambih_student_in_scope($user,
                $w['class_id'] !== null ? (int)$w['class_id'] : null,
                $w['section_id'] !== null ? (int)$w['section_id'] : null)
            && ($isAdmin || (string)$w['created_by'] === $uid);
        if ($ok) {
            $ust = db()->prepare('UPDATE student_warnings SET followup_status = ? WHERE id = ?');
            $ust->bind_param('si', $st2, $wid);
            $ust->execute();
            $ust->close();
            $fuSt = db()->prepare('UPDATE warning_followups SET status = ?, done_by = ?, done_at = NOW()
                                    WHERE warning_id = ? AND status = "pending"');
            $fuSt->bind_param('ssi', $st2, $uid, $wid);
            $fuSt->execute();
            $fuSt->close();
            tambih_audit($wid, 'followup', 'ফলো-আপ: ' . $st2);
            flash('ফলো-আপ আপডেট হয়েছে');
        } else {
            flash('অনুমতি নেই বা রেকর্ড পাওয়া যায়নি', 'err');
        }
    }
    redirect('tambih_followups.php?st=' . urlencode((string)($_POST['back'] ?? 'pending')));
}

$stF = in_array(($_GET['st'] ?? 'pending'), ['pending', 'done', 'cancelled', 'all'], true)
       ? (string)($_GET['st'] ?? 'pending') : 'pending';

$where = 'w.deleted_at IS NULL';
$scopeW = tambih_scope_where($user, 'w');
$where .= $scopeW['sql'];
$types = $scopeW['types'];
$params = $scopeW['params'];
if ($stF !== 'all') {
    $where .= ' AND w.followup_status = ?';
    $types .= 's';
    $params[] = $stF;
} else {
    $where .= " AND w.followup_status != 'none'";
}

$sql = "SELECT w.id, w.warning_date, w.followup_date, w.followup_status,
               s.dakhila, s.stu_name, c.name AS cls_name, sec.name AS sec_name,
               wc.name_bn AS cat_name, u.full_name AS creator_name
          FROM student_warnings w
          JOIN students s ON s.dakhila = w.dakhila
          LEFT JOIN classes c ON c.id = w.class_id
          LEFT JOIN sections sec ON sec.id = w.section_id
          LEFT JOIN warning_categories wc ON wc.id = w.category_id
          LEFT JOIN users u ON u.id = w.created_by
         WHERE $where
         ORDER BY w.followup_date IS NULL, w.followup_date ASC, w.id DESC
         LIMIT 500";
$st = db()->prepare($sql);
if ($types !== '') { $st->bind_param($types, ...$params); }
$st->execute();
$rows = [];
$rr = $st->get_result();
while ($x = $rr->fetch_assoc()) { $rows[] = $x; }
$st->close();

layout_header('তাম্বীহ ফলো-আপ', $user);
?>

<form class="filters" method="get">
  <select name="st" onchange="this.form.submit()">
    <?php foreach (['pending' => 'বাকি', 'done' => 'সম্পন্ন', 'cancelled' => 'বাতিল', 'all' => 'সব'] as $k => $v): ?>
      <option value="<?= $k ?>"<?= $stF === $k ? ' selected' : '' ?>><?= $v ?></option>
    <?php endforeach; ?>
  </select>
  <a class="btn ghost" href="tambih.php">← তাম্বীহ তালিকা</a>
</form>

<?php if (!$rows): ?>
  <p class="muted" style="padding:20px">এই অবস্থায় কোনো ফলো-আপ নেই</p>
<?php else: ?>
<table>
  <thead><tr><th>#</th><th>তারিখ</th><th>ফলো-আপ তারিখ</th><th>ছাত্র</th><th>ক্লাস</th><th>ধরন</th><th>অবস্থা</th><th>এন্ট্রিকারী</th><th></th></tr></thead>
  <tbody>
  <?php foreach ($rows as $i => $r):
      $wid = (int)$r['id'];
  ?>
    <tr>
      <td class="mono"><?= $i + 1 ?></td>
      <td><?= h((string)$r['warning_date']) ?></td>
      <td><b><?= h((string)($r['followup_date'] ?? '—')) ?></b></td>
      <td><a href="tambih_view.php?id=<?= $wid ?>"><?= h((string)$r['stu_name']) ?></a><br>
          <span class="mono muted"><?= h((string)$r['dakhila']) ?></span></td>
      <td><?= h(trim((string)($r['cls_name'] ?? '') . ' ' . (string)($r['sec_name'] ?? ''))) ?></td>
      <td><?= h((string)$r['cat_name']) ?></td>
      <td><?= tambih_followup_status_label((string)$r['followup_status']) ?></td>
      <td><?= h((string)$r['creator_name']) ?></td>
      <td>
        <?php if ($r['followup_status'] === 'pending'): ?>
        <form method="post" style="display:inline">
          <?= csrf_field() ?>
          <input type="hidden" name="action" value="followup">
          <input type="hidden" name="warning_id" value="<?= $wid ?>">
          <input type="hidden" name="back" value="<?= h($stF) ?>">
          <button class="tiny" name="st" value="done" type="submit">✔ সম্পন্ন</button>
          <button class="ghost tiny" name="st" value="cancelled" type="submit">বাতিল</button>
        </form>
        <?php endif; ?>
        <a class="btn ghost tiny" href="tambih_view.php?id=<?= $wid ?>">বিস্তারিত</a>
      </td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>
<?php endif; ?>
<?php layout_footer(); ?>
