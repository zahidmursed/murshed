<?php
/**
 * admin/user_audit.php — ইউজার/অ্যাকাউন্ট-অ্যাকশনের অডিট-লগ (২০২৬-১১-১৮)।
 *
 * `user_audit` টেবিলের সর্বশেষ এন্ট্রি (পৃষ্ঠা-বিভাজন ৫০): কে, কার উপর, কী
 * করল, কখন, কোন IP থেকে। ফিল্টার: কাজ / ব্যক্তি / মুক্ত-টেক্সট।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$me = require_admin_panel();

function ua_bind(mysqli_stmt $st, string $types, array $values): void
{
    $refs = [$types];
    foreach ($values as $i => $_) {
        $refs[] = &$values[$i];
    }
    call_user_func_array([$st, 'bind_param'], $refs);
}

$ok = true;
try {
    db()->query('SELECT 1 FROM user_audit LIMIT 0');
} catch (Throwable $e) {
    $ok = false;
}

$actionF = trim((string)($_GET['action'] ?? ''));
if (!in_array($actionF, USER_AUDIT_ACTIONS, true)) {
    $actionF = '';
}
$q    = trim((string)($_GET['q'] ?? ''));
$page = max(1, (int)($_GET['page'] ?? 1));
$per  = 50;

$conds = [];
$params = [];
$types = '';
if ($actionF !== '') {
    $conds[] = 'a.action = ?';
    $params[] = $actionF;
    $types .= 's';
}
if ($q !== '') {
    $conds[] = '(t.full_name LIKE ? OR t.email LIKE ? OR ac.full_name LIKE ? OR a.detail LIKE ?)';
    $like = '%' . $q . '%';
    array_push($params, $like, $like, $like, $like);
    $types .= 'ssss';
}
$where = $conds ? ('WHERE ' . implode(' AND ', $conds)) : '';

$rows = [];
$total = 0;
$pages = 1;
if ($ok) {
    $st = db()->prepare("SELECT COUNT(*) c FROM user_audit a
                         LEFT JOIN users t ON t.id = a.target_id
                         LEFT JOIN users ac ON ac.id = a.actor_id
                         $where");
    if ($types !== '') {
        ua_bind($st, $types, $params);
    }
    $st->execute();
    $total = (int)($st->get_result()->fetch_assoc()['c'] ?? 0);
    $st->close();

    $pages = max(1, (int)ceil($total / $per));
    if ($page > $pages) {
        $page = $pages;
    }
    $offset = ($page - 1) * $per;

    $st = db()->prepare(
        "SELECT a.id, a.action, a.detail, a.ip, a.created_at,
                COALESCE(t.full_name, a.target_id) AS target_name,
                COALESCE(ac.full_name, 'সিস্টেম') AS actor_name
           FROM user_audit a
           LEFT JOIN users t ON t.id = a.target_id
           LEFT JOIN users ac ON ac.id = a.actor_id
          $where
          ORDER BY a.id DESC
          LIMIT ? OFFSET ?");
    ua_bind($st, $types . 'ii', array_merge($params, [$per, $offset]));
    $st->execute();
    $rows = $st->get_result()->fetch_all(MYSQLI_ASSOC);
    $st->close();
}

function ua_url(int $p): string
{
    $qs = array_filter([
        'action' => (string)($_GET['action'] ?? ''),
        'q'      => trim((string)($_GET['q'] ?? '')),
        'page'   => $p > 1 ? (string)$p : '',
    ], static function ($v) {
        return $v !== '';
    });
    return 'user_audit.php' . ($qs ? ('?' . http_build_query($qs)) : '');
}

layout_header('ইউজার অডিট লগ', $me);
?>
<style>
.ua-bar { display:flex; flex-wrap:wrap; gap:8px; align-items:center; margin-bottom:14px; }
.ua-bar input, .ua-bar select {
  padding:7px 10px; border:1.5px solid var(--line); border-radius:8px;
  font:inherit; font-size:13px; }
.ua-table { width:100%; border-collapse:collapse; font-size:12.5px;
  background:var(--card); border:1px solid var(--line); border-radius:12px; overflow:hidden; }
.ua-table th { background:#eef4f2; text-align:left; padding:8px 10px; font-size:12px; }
.ua-table td { padding:7px 10px; border-top:1px solid var(--line); vertical-align:top; }
</style>

<?php if (!$ok): ?>
<div class="flash err">`user_audit` টেবিল নেই — `tool/deploy/migration-user-profile-20261118.sql` চালানোর পর এখানে লগ দেখা যাবে।</div>
<?php else: ?>

<form method="get" class="ua-bar">
  <input type="text" name="q" value="<?= h($q) ?>" placeholder="ব্যক্তি / বিবরণ…" style="min-width:200px">
  <select name="action">
    <option value="">সব কাজ</option>
    <?php foreach (USER_AUDIT_ACTIONS as $a): ?>
      <option value="<?= h($a) ?>"<?= $actionF === $a ? ' selected' : '' ?>><?= h($a) ?></option>
    <?php endforeach; ?>
  </select>
  <button class="btn btn-sm ghost" type="submit">🔍 দেখান</button>
  <?php if ($q !== '' || $actionF !== ''): ?>
    <a class="btn btn-sm ghost" href="user_audit.php" style="text-decoration:none">✕ রিসেট</a>
  <?php endif; ?>
  <span class="muted" style="font-size:12.5px">মোট <?= (int)$total ?>টি</span>
</form>

<?php if (empty($rows)): ?>
  <p class="muted">এই শর্তে কোনো এন্ট্রি নেই।</p>
<?php else: ?>
<table class="ua-table">
  <thead><tr><th>সময়</th><th>কাজ</th><th>লক্ষ্য</th><th>বিবরণ</th><th>কর্তা</th><th>IP</th></tr></thead>
  <tbody>
  <?php foreach ($rows as $r): ?>
    <tr>
      <td class="muted" style="white-space:nowrap"><?= dt((string)$r['created_at']) ?></td>
      <td><b><?= h((string)$r['action']) ?></b></td>
      <td><?= h((string)$r['target_name']) ?></td>
      <td><?= h((string)$r['detail']) ?></td>
      <td><?= h((string)$r['actor_name']) ?></td>
      <td class="muted"><?= h((string)$r['ip']) ?></td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>

<?php if ($pages > 1): ?>
<div style="display:flex;justify-content:center;gap:10px;align-items:center;margin-top:14px">
  <?php if ($page > 1): ?>
    <a class="btn btn-sm ghost" style="text-decoration:none" href="<?= h(ua_url($page - 1)) ?>">← আগের</a>
  <?php endif; ?>
  <span class="muted" style="font-size:13px">পৃষ্ঠা <?= (int)$page ?> / <?= (int)$pages ?></span>
  <?php if ($page < $pages): ?>
    <a class="btn btn-sm ghost" style="text-decoration:none" href="<?= h(ua_url($page + 1)) ?>">পরের →</a>
  <?php endif; ?>
</div>
<?php endif; ?>
<?php endif; ?>
<?php endif; ?>
<?php layout_footer(); ?>
