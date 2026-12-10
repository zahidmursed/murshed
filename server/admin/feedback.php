<?php
/**
 * admin/feedback.php — অভিযোগ ও পরামর্শ ইনবক্স (Admin-only)।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';

$user = require_admin_panel();

if (function_exists('ensure_feedback_table')) {
    ensure_feedback_table();
}

// POST Handlers (Status update / note / delete)
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $act = (string)($_POST['act'] ?? '');

    if ($act === 'update_status') {
        $id = (int)($_POST['id'] ?? 0);
        $status = trim((string)($_POST['status'] ?? 'pending'));
        $note = trim((string)($_POST['admin_note'] ?? ''));

        $allowedStatus = ['pending', 'in_review', 'resolved', 'closed'];
        if (in_array($status, $allowedStatus, true)) {
            $st = db()->prepare('UPDATE feedbacks SET status = ?, admin_note = ?, updated_at = NOW() WHERE id = ?');
            $st->bind_param('ssi', $status, $note, $id);
            $st->execute();
            $st->close();
            flash('✓ স্ট্যাটাস ও অ্যাডমিন নোট সংরক্ষিত হয়েছে।');
        }
    } elseif ($act === 'delete') {
        $id = (int)($_POST['id'] ?? 0);
        $st = db()->prepare('DELETE FROM feedbacks WHERE id = ?');
        $st->bind_param('i', $id);
        $st->execute();
        $st->close();
        flash('✓ অভিযোগ/পরামর্শটি মুছে ফেলা হয়েছে।');
    }
    redirect('feedback.php');
}

// Filter parameters
$statusFilter = trim((string)($_GET['status'] ?? ''));
$typeFilter = trim((string)($_GET['type'] ?? ''));

$where = [];
$types = '';
$vals = [];

if ($statusFilter !== '') {
    $where[] = 'status = ?';
    $types .= 's';
    $vals[] = $statusFilter;
}
if ($typeFilter !== '') {
    $where[] = 'type = ?';
    $types .= 's';
    $vals[] = $typeFilter;
}

$sql = 'SELECT * FROM feedbacks';
if ($where !== []) {
    $sql .= ' WHERE ' . implode(' AND ', $where);
}
$sql .= ' ORDER BY created_at DESC LIMIT 300';

$st = db()->prepare($sql);
if ($types !== '') {
    $st->bind_param($types, ...$vals);
}
$st->execute();
$res = $st->get_result();
$feedbacks = [];
while ($r = $res->fetch_assoc()) {
    $feedbacks[] = $r;
}
$st->close();

layout_header('অভিযোগ ও পরামর্শ ইনবক্স', $user);
?>

<div class="card">
  <h2>📥 অভিযোগ ও পরামর্শ ইনবক্স</h2>
  <p class="muted">শিক্ষক ও সংশ্লিষ্টদের পক্ষ থেকে জমা হওয়া অভিযোগ ও গঠনমূলক পরামর্শসমূহ।</p>

  <form method="get" action="feedback.php" style="display:flex; gap:10px; flex-wrap:wrap; margin-bottom:18px;">
    <div>
      <label>ধরন:</label>
      <select name="type" onchange="this.form.submit()">
        <option value="">সব ধরন</option>
        <option value="complaint" <?= $typeFilter === 'complaint' ? 'selected' : '' ?>>অভিযোগ (Complaint)</option>
        <option value="suggestion" <?= $typeFilter === 'suggestion' ? 'selected' : '' ?>>পরামর্শ (Suggestion)</option>
      </select>
    </div>
    <div>
      <label>অবস্থা (Status):</label>
      <select name="status" onchange="this.form.submit()">
        <option value="">সব অবস্থা</option>
        <option value="pending" <?= $statusFilter === 'pending' ? 'selected' : '' ?>>বিবেচনাধীন (Pending)</option>
        <option value="in_review" <?= $statusFilter === 'in_review' ? 'selected' : '' ?>>পর্যালোচনাধীন (In Review)</option>
        <option value="resolved" <?= $statusFilter === 'resolved' ? 'selected' : '' ?>>সমাধানকৃত (Resolved)</option>
        <option value="closed" <?= $statusFilter === 'closed' ? 'selected' : '' ?>>বন্ধ (Closed)</option>
      </select>
    </div>
    <?php if ($typeFilter !== '' || $statusFilter !== ''): ?>
      <div style="align-self: flex-end;">
        <a href="feedback.php" class="btn btn-secondary">ফিল্টার মুছুন</a>
      </div>
    <?php endif; ?>
  </form>

  <table class="table">
    <thead>
      <tr>
        <th>তারিখ ও কোড</th>
        <th>ধরন ও খাত</th>
        <th>প্রেরক</th>
        <th>বিষয় ও বিবরণ</th>
        <th>অবস্থা ও অ্যাকশন</th>
      </tr>
    </thead>
    <tbody>
      <?php if ($feedbacks === []): ?>
        <tr><td colspan="5" style="text-align:center; padding:24px;" class="muted">কোনো অভিযোগ বা পরামর্শ পাওয়া যায়নি।</td></tr>
      <?php else: ?>
        <?php foreach ($feedbacks as $fb): ?>
          <tr>
            <td style="white-space:nowrap;">
              <strong><?= h($fb['tracking_code']) ?></strong><br>
              <small class="muted"><?= h(substr((string)$fb['created_at'], 0, 16)) ?></small>
            </td>
            <td>
              <span class="badge <?= $fb['type'] === 'complaint' ? 'badge-danger' : 'badge-info' ?>">
                <?= $fb['type'] === 'complaint' ? '⚠️ অভিযোগ' : '💡 পরামর্শ' ?>
              </span><br>
              <small><?= h($fb['category']) ?></small>
            </td>
            <td>
              <?php if ((int)$fb['is_anonymous'] === 1): ?>
                <span class="badge" style="background:#555; color:#fff;">🔒 গোপনীয় / বেনামী</span>
              <?php else: ?>
                <strong><?= h($fb['user_name'] ?? 'ব্যবহারকারী') ?></strong><br>
                <small class="muted"><?= h($fb['user_phone'] ?? '') ?></small>
              <?php endif; ?>
            </td>
            <td style="max-width:350px;">
              <strong style="font-size:14px;"><?= h($fb['title']) ?></strong>
              <p style="margin:4px 0 0; white-space:pre-wrap; font-size:13px; color:#333;"><?= h($fb['description']) ?></p>
              <?php if (!empty($fb['admin_note'])): ?>
                <div style="margin-top:6px; background:#eef7f2; border-left:3px solid #2e7d32; padding:4px 8px; font-size:12px;">
                  <strong>অ্যাডমিন নোট:</strong> <?= h($fb['admin_note']) ?>
                </div>
              <?php endif; ?>
            </td>
            <td style="white-space:nowrap;">
              <form method="post" action="feedback.php" style="display:inline-block; margin-bottom:6px;">
                <?= csrf_field() ?>
                <input type="hidden" name="act" value="update_status">
                <input type="hidden" name="id" value="<?= (int)$fb['id'] ?>">
                <select name="status" style="font-size:12px; padding:3px;">
                  <option value="pending" <?= $fb['status'] === 'pending' ? 'selected' : '' ?>>বিবেচনাধীন</option>
                  <option value="in_review" <?= $fb['status'] === 'in_review' ? 'selected' : '' ?>>পর্যালোচনাধীন</option>
                  <option value="resolved" <?= $fb['status'] === 'resolved' ? 'selected' : '' ?>>সমাধানকৃত</option>
                  <option value="closed" <?= $fb['status'] === 'closed' ? 'selected' : '' ?>>বন্ধ</option>
                </select><br>
                <input type="text" name="admin_note" value="<?= h($fb['admin_note'] ?? '') ?>" placeholder="মন্তব্য / রিপ্লাই" style="width:120px; font-size:11px; margin-top:2px;">
                <button type="submit" class="btn btn-sm btn-primary" style="padding:2px 6px;">সেভ</button>
              </form>
              <form method="post" action="feedback.php" style="display:inline-block;" onsubmit="return confirm('মুছে ফেলতে চান?');">
                <?= csrf_field() ?>
                <input type="hidden" name="act" value="delete">
                <input type="hidden" name="id" value="<?= (int)$fb['id'] ?>">
                <button type="submit" class="btn btn-sm btn-danger" style="padding:2px 6px;">✕</button>
              </form>
            </td>
          </tr>
        <?php endforeach; ?>
      <?php endif; ?>
    </tbody>
  </table>
</div>

<?php layout_footer(); ?>
