<?php
/**
 * admin/sync_log.php — অ্যাপ থেকে আসা সিঙ্ক-সেশনের হিসাব + ইউজার/টোকেন-তালিকা।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

$logs = db()->query(
    "SELECT l.id, l.device_id, l.students_rev, l.documents_rev, l.failures, l.synced_at,
            u.full_name, u.email
       FROM sync_log l LEFT JOIN users u ON u.id = l.user_id
      ORDER BY l.synced_at DESC LIMIT 100")->fetch_all(MYSQLI_ASSOC);

$users = db()->query(
    "SELECT u.id, u.email, u.full_name, u.role, u.created_at,
            (SELECT COUNT(*) FROM auth_tokens t
              WHERE t.user_id = u.id AND t.expires_at > NOW()) AS active_tokens,
            (SELECT MAX(t.expires_at) FROM auth_tokens t WHERE t.user_id = u.id) AS last_expiry
       FROM users u ORDER BY u.role DESC, u.email")->fetch_all(MYSQLI_ASSOC);

$devices = (int)(db()->query('SELECT COUNT(DISTINCT device_id) AS c FROM sync_log')->fetch_assoc()['c'] ?? 0);
$tokens  = (int)(db()->query('SELECT COUNT(*) AS c FROM auth_tokens WHERE expires_at > NOW()')->fetch_assoc()['c'] ?? 0);
$lastAt  = (string)(db()->query('SELECT MAX(synced_at) AS m FROM sync_log')->fetch_assoc()['m'] ?? '');

layout_header('সিঙ্ক লগ', $user);
?>
<div class="cards">
  <div class="card"><div class="k">সিঙ্ক-সেশন</div><div class="v"><?= count($logs) ?></div>
    <div class="s">সর্বশেষ ১০০টি দেখানো হচ্ছে</div></div>
  <div class="card"><div class="k">ডিভাইস</div><div class="v"><?= $devices ?></div>
    <div class="s">আলাদা device_id</div></div>
  <div class="card"><div class="k">ইউজার</div><div class="v"><?= count($users) ?></div></div>
  <div class="card"><div class="k">সক্রিয় টোকেন</div><div class="v"><?= $tokens ?></div>
    <div class="s">মেয়াদ শেষ হয়নি</div></div>
  <div class="card"><div class="k">শেষ সিঙ্ক</div><div class="v" style="font-size:15px"><?= dt($lastAt) ?></div></div>
</div>

<h2>সিঙ্ক-সেশন (নতুন আগে)</h2>
<table>
  <thead><tr><th>সময়</th><th>ইউজার</th><th>ডিভাইস</th><th>students_rev</th><th>documents_rev</th><th>ব্যর্থ</th></tr></thead>
  <tbody>
  <?php foreach ($logs as $l): ?>
    <tr>
      <td><?= dt((string)$l['synced_at']) ?></td>
      <td><?= h((string)($l['full_name'] ?? '—')) ?><br><span class="muted"><?= h((string)($l['email'] ?? '')) ?></span></td>
      <td><code><?= h((string)$l['device_id']) ?></code></td>
      <td><?= (int)$l['students_rev'] ?></td>
      <td><?= (int)$l['documents_rev'] ?></td>
      <td><?= (int)$l['failures'] > 0 ? '<span class="badge b-no">' . (int)$l['failures'] . '</span>' : '0' ?></td>
    </tr>
  <?php endforeach; ?>
  <?php if (!$logs): ?>
    <tr><td colspan="6" class="muted">এখনো কোনো সিঙ্ক-সেশন নেই।</td></tr>
  <?php endif; ?>
  </tbody>
</table>

<h2>ইউজার ও টোকেন</h2>
<table>
  <thead><tr><th>ইমেইল</th><th>নাম</th><th>ভূমিকা</th><th>সক্রিয় টোকেন</th><th>শেষ টোকেন-মেয়াদ</th><th>তৈরি</th></tr></thead>
  <tbody>
  <?php foreach ($users as $u): ?>
    <tr>
      <td><code><?= h((string)$u['email']) ?></code></td>
      <td><?= h((string)$u['full_name']) ?></td>
      <td><?= ($u['role'] === 'admin') ? '<span class="badge b-ok">admin</span>' : '<span class="badge b-mut">teacher</span>' ?></td>
      <td><?= (int)$u['active_tokens'] ?></td>
      <td><?= dt((string)($u['last_expiry'] ?? '')) ?></td>
      <td><?= dt((string)$u['created_at']) ?></td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>

<p class="muted" style="margin-top:16px">
  নতুন ইউজার/শিক্ষক বানাতে: <code>php create_user.php email "নাম" পাসওয়ার্ড teacher|admin</code>
  (কমান্ড-লাইন থেকেই — ওয়েব থেকে নয়)।
</p>
<?php layout_footer(); ?>
