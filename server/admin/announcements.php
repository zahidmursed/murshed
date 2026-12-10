<?php
/**
 * admin/announcements.php — জরুরি প্রাতিষ্ঠানিক নোটিশ বোর্ড ব্যবস্থাপনা (Admin-only)।
 *
 * অ্যাডমিন এখান থেকে সরাসরি জরুরি বা সাধারণ নোটিশ পোস্ট করতে পারবে।
 * সক্রিয় নোটিশগুলো শিক্ষকের মোবাইল অ্যাপের হোম স্ক্রিনে (ListScreen) সার্বক্ষণিক
 * দৃশ্যমান ব্যানার আকারে শো করবে।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';

$user = require_admin_panel();

// POST Handlers
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $act = (string)($_POST['act'] ?? '');

    if ($act === 'create') {
        $title    = trim((string)($_POST['title'] ?? ''));
        $body     = trim((string)($_POST['body'] ?? ''));
        $priority = (string)($_POST['priority'] ?? 'normal') === 'urgent' ? 'urgent' : 'normal';

        if ($title === '' || $body === '') {
            flash('শিরোনাম ও নোটিশের বিস্তারিত বিবরণ উভয়ই আবশ্যক।', 'err');
        } else {
            $st = db()->prepare('INSERT INTO announcements (title, body, priority, is_active, created_by, created_at)
                                 VALUES (?, ?, ?, 1, ?, NOW())');
            $st->bind_param('ssss', $title, $body, $priority, $user['id']);
            $st->execute();
            $st->close();
            flash("✓ নতুন প্রাতিষ্ঠানিক নোটিশ প্রকাশিত হয়েছে: $title");
        }
    } elseif ($act === 'toggle_active') {
        $id = (int)($_POST['id'] ?? 0);
        $st = db()->prepare('UPDATE announcements SET is_active = IF(is_active = 1, 0, 1) WHERE id = ?');
        $st->bind_param('i', $id);
        $st->execute();
        $st->close();
        flash('✓ নোটিশের অবস্থা পরিবর্তন করা হয়েছে।');
    } elseif ($act === 'delete') {
        $id = (int)($_POST['id'] ?? 0);
        $st = db()->prepare('DELETE FROM announcements WHERE id = ?');
        $st->bind_param('i', $id);
        $st->execute();
        $st->close();
        flash('✓ নোটিশটি মুছে ফেলা হয়েছে।');
    }
    redirect('announcements.php');
}

$rows = db()->query('SELECT a.*, u.full_name as author_name
                       FROM announcements a
                       LEFT JOIN users u ON u.id = a.created_by
                      ORDER BY a.is_active DESC, a.created_at DESC')->fetch_all(MYSQLI_ASSOC);

layout_header('প্রাতিষ্ঠানিক নোটিশ বোর্ড', $user);
?>
<style>
.anc-container { display:grid; grid-template-columns: 1fr; gap: 20px; }
@media (min-width: 860px) {
  .anc-container { grid-template-columns: 340px 1fr; }
}
.anc-card {
  background: var(--card); border: 1px solid var(--line);
  border-radius: 14px; padding: 18px;
}
.anc-item {
  background: #fff; border: 1px solid var(--line); border-radius: 12px;
  padding: 14px; margin-bottom: 12px; transition: box-shadow .15s;
}
.anc-item.urgent { border-left: 4px solid #ef4444; background: #fffbfb; }
.anc-item.inactive { opacity: 0.6; background: #f9f9f9; }
.anc-meta { font-size: 12px; color: var(--mut); display: flex; gap: 10px; align-items: center; margin-top: 6px; }
</style>

<div class="anc-container">
  <!-- ফর্ম -->
  <div class="anc-card">
    <h3 style="margin-top:0">📢 নতুন নোটিশ প্রকাশ</h3>
    <form method="post">
      <?= csrf_field() ?>
      <input type="hidden" name="act" value="create">

      <div style="margin-bottom:12px">
        <label style="display:block;font-size:13px;font-weight:600;margin-bottom:4px">শিরোনাম:</label>
        <input type="text" name="title" placeholder="যেমন: আগামীকালের মাদরাসা বন্ধের নোটিশ"
               style="width:100%;padding:8px 10px;border:1px solid var(--line);border-radius:8px" required>
      </div>

      <div style="margin-bottom:12px">
        <label style="display:block;font-size:13px;font-weight:600;margin-bottom:4px">গুরুত্ব (Priority):</label>
        <select name="priority" style="width:100%;padding:8px 10px;border:1px solid var(--line);border-radius:8px">
          <option value="normal">সাধারণ নোটিশ (Normal)</option>
          <option value="urgent">🚨 অতীব জরুরি / লাল অ্যালার্ট (Urgent)</option>
        </select>
      </div>

      <div style="margin-bottom:14px">
        <label style="display:block;font-size:13px;font-weight:600;margin-bottom:4px">বিস্তারিত বার্তা:</label>
        <textarea name="body" rows="5" placeholder="নোটিশের সম্পূর্ণ বিবরণ লিখুন..."
                  style="width:100%;padding:8px 10px;border:1px solid var(--line);border-radius:8px;resize:vertical" required></textarea>
      </div>

      <button type="submit" class="btn" style="width:100%">📌 প্রকাশ করুন</button>
    </form>
  </div>

  <!-- তালিকা -->
  <div class="anc-card">
    <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:14px">
      <h3 style="margin:0">সকল নোটিশ তালিকা</h3>
      <span class="muted" style="font-size:12px">মোট: <?= count($rows) ?>টি</span>
    </div>

    <?php if (empty($rows)): ?>
      <div style="text-align:center;padding:36px;color:var(--mut)">
        এখনও কোনো নোটিশ প্রকাশ করা হয়নি।
      </div>
    <?php else: ?>
      <?php foreach ($rows as $r):
        $isUrgent = $r['priority'] === 'urgent';
        $isActive = (int)$r['is_active'] === 1;
      ?>
        <div class="anc-item <?= $isUrgent ? 'urgent' : '' ?> <?= !$isActive ? 'inactive' : '' ?>">
          <div style="display:flex;justify-content:space-between;align-items:flex-start">
            <h4 style="margin:0 0 4px;font-size:16px">
              <?= $isUrgent ? '🚨 ' : '📢 ' ?><?= h($r['title']) ?>
              <?php if (!$isActive): ?>
                <span class="tag warn" style="font-size:10.5px">নিষ্ক্রিয়</span>
              <?php else: ?>
                <span class="tag ok" style="font-size:10.5px">সক্রিয় ব্যানার</span>
              <?php endif; ?>
            </h4>
            <div style="display:flex;gap:6px">
              <form method="post" style="display:inline">
                <?= csrf_field() ?>
                <input type="hidden" name="act" value="toggle_active">
                <input type="hidden" name="id" value="<?= (int)$r['id'] ?>">
                <button type="submit" class="btn tiny ghost" title="<?= $isActive ? 'ব্যানার বন্ধ করুন' : 'হোম স্ক্রিনে চালু করুন' ?>">
                  <?= $isActive ? '⏸ বন্ধ' : '▶ চালু' ?>
                </button>
              </form>
              <form method="post" style="display:inline" onsubmit="return confirm('নোটিশটি মুছে ফেলবেন?')">
                <?= csrf_field() ?>
                <input type="hidden" name="act" value="delete">
                <input type="hidden" name="id" value="<?= (int)$r['id'] ?>">
                <button type="submit" class="btn tiny ghost" style="color:var(--err);border-color:var(--err)">🗑️</button>
              </form>
            </div>
          </div>
          <div style="font-size:13.5px;margin:8px 0;line-height:1.5;white-space:pre-wrap"><?= h($r['body']) ?></div>
          <div class="anc-meta">
            <span>প্রেরক: <b><?= h($r['author_name'] ?? 'অ্যাডমিন') ?></b></span>
            <span>•</span>
            <span>সময়: <?= h(dt($r['created_at'])) ?></span>
          </div>
        </div>
      <?php endforeach; ?>
    <?php endif; ?>
  </div>
</div>

<?php layout_footer(); ?>
