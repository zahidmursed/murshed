<?php
/**
 * admin/audit.php — ছাত্র-তথ্যের অডিট লগ (কে, কখন, কোন ফিল্ড, আগে → পরে)।
 * কেবল admin; পড়া-মাত্র (কোনো সম্পাদনা নেই)।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/_audit_lib.php';
$user = require_admin_panel();
audit_ensure();

$q = trim((string)($_GET['q'] ?? ''));
$act = (string)($_GET['action'] ?? '');
$actions = ['edit' => 'তথ্য সম্পাদনা', 'bulk_class' => 'বাল্ক শ্রেণি', 'delete' => 'নিষ্ক্রিয়', 'restore' => 'ফিরিয়ে আনা'];
if (!array_key_exists($act, $actions)) { $act = ''; }
$per = 100;
$page = max(1, (int)($_GET['page'] ?? 1));

$where = ['1=1'];
$params = [];
$types = '';
if ($q !== '' && mb_strlen($q) <= 64) {
    $where[] = '(a.dakhila LIKE ? OR a.actor_name LIKE ? OR a.old_value LIKE ? OR a.new_value LIKE ?)';
    $like = '%' . str_replace(['%', '_'], ['\%', '\_'], $q) . '%';
    $types .= 'ssss';
    array_push($params, $like, $like, $like, $like);
}
if ($act !== '') {
    $where[] = 'a.action = ?';
    $params[] = $act;
    $types .= 's';
}
$w = implode(' AND ', $where);

$st = db()->prepare("SELECT COUNT(*) c FROM student_audit a WHERE $w");
if ($params) { $st->bind_param($types, ...$params); }
$st->execute();
$total = (int)($st->get_result()->fetch_assoc()['c'] ?? 0);
$st->close();
$pages = max(1, (int)ceil($total / $per));
$page = min($page, $pages);
$offset = ($page - 1) * $per;

$st = db()->prepare("SELECT a.*, s.stu_name
                       FROM student_audit a
                       LEFT JOIN students s ON s.dakhila = a.dakhila
                      WHERE $w
                      ORDER BY a.id DESC LIMIT $per OFFSET $offset");
if ($params) { $st->bind_param($types, ...$params); }
$st->execute();
$rows = $st->get_result()->fetch_all(MYSQLI_ASSOC);
$st->close();

$val = static function ($v): string {
    $v = trim((string)$v);
    if ($v === '') { return '—'; }
    return mb_strlen($v) > 70 ? mb_substr($v, 0, 70) . '…' : $v;
};
$pageUrl = static function (array $over) use ($q, $act): string {
    $p = array_merge(['q' => $q, 'action' => $act, 'page' => ''], $over);
    $p = array_filter($p, static function ($v) { return $v !== '' && $v !== null; });
    return 'audit.php' . ($p ? '?' . http_build_query($p) : '');
};

layout_header('অডিট লগ', $user);
?>
<style>
.a-bar{display:flex;flex-wrap:wrap;gap:8px;align-items:center;background:var(--card);
  border:1px solid var(--line);border-radius:12px;padding:9px 11px;margin:0 0 12px}
.a-bar input[type=search]{flex:1 1 220px;min-width:150px}
.a-bar select{max-width:190px}
.a-table td{font-size:12.5px;vertical-align:top}
.a-old{color:#8a3a33;background:#fdf0ef;padding:1px 4px;border-radius:4px;word-break:break-word}
.a-new{color:#1b6b45;background:#e9f7ef;padding:1px 4px;border-radius:4px;word-break:break-word}
.a-act{display:inline-block;padding:1px 7px;border-radius:999px;font-size:11.5px;background:#eef4f2;color:#33463f}
.a-empty{padding:26px;text-align:center;color:var(--mut);background:var(--card);
  border:1px dashed var(--line);border-radius:12px}
</style>

<form method="get" class="a-bar" role="search">
  <input type="search" name="q" value="<?= h($q) ?>" placeholder="🔍 দাখিলা / কে / পুরোনো-নতুন মান" aria-label="অডিট খুঁজুন">
  <select name="action" aria-label="কাজ">
    <option value="">সব কাজ</option>
    <?php foreach ($actions as $k => $lbl): ?>
      <option value="<?= h($k) ?>"<?= $act === $k ? ' selected' : '' ?>><?= h($lbl) ?></option>
    <?php endforeach; ?>
  </select>
  <button class="btn" type="submit">ফিল্টার</button>
  <a class="btn ghost" href="audit.php">রিসেট</a>
  <span class="muted" style="margin-left:auto;font-size:12.5px">
    মোট <?= $total ?> · পৃষ্ঠা <?= $page ?>/<?= $pages ?> · <span class="a-act">কেবল অ্যাডমিন-প্যানেলের পরিবর্তন</span>
  </span>
</form>

<?php if (!$rows): ?>
  <div class="a-empty">এই ফিল্টারে কোনো অডিট-রেকর্ড নেই।</div>
<?php else: ?>
<div style="overflow-x:auto">
<table class="a-table">
  <thead><tr>
    <th>সময়</th><th>দাখিলা</th><th>ছাত্র</th><th>কে</th><th>কাজ</th><th>ফিল্ড</th><th>আগে → পরে</th>
  </tr></thead>
  <tbody>
  <?php foreach ($rows as $r): ?>
    <tr>
      <td class="mono" style="white-space:nowrap"><?= h(dt((string)$r['created_at'])) ?></td>
      <td><a href="student.php?dakhila=<?= urlencode((string)$r['dakhila']) ?>"><?= h((string)$r['dakhila']) ?></a></td>
      <td><?= h((string)($r['stu_name'] ?? '')) ?: '<span class="muted">—</span>' ?></td>
      <td><?= h((string)($r['actor_name'] ?? '—')) ?>
        <?php if ((string)($r['ip'] ?? '') !== ''): ?>
          <div class="muted" style="font-size:10.5px"><?= h((string)$r['ip']) ?></div>
        <?php endif; ?></td>
      <td><span class="a-act"><?= h($actions[(string)$r['action']] ?? (string)$r['action']) ?></span></td>
      <td class="mono"><?= h((string)($r['field'] ?? '—')) ?></td>
      <td>
        <?php if ((string)($r['old_value'] ?? '') !== ''): ?><span class="a-old"><?= h($val($r['old_value'])) ?></span><?php endif; ?>
        <?php if ((string)($r['new_value'] ?? '') !== ''): ?>
          <span class="muted">→</span> <span class="a-new"><?= h($val($r['new_value'])) ?></span>
        <?php endif; ?>
      </td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>
</div>

<?php if ($pages > 1): ?>
<div class="pager">
  <?php if ($page > 1): ?><a href="<?= h($pageUrl(['page' => $page - 1])) ?>">← আগের</a><?php endif; ?>
  <span><?= $page ?> / <?= $pages ?></span>
  <?php if ($page < $pages): ?><a href="<?= h($pageUrl(['page' => $page + 1])) ?>">পরের →</a><?php endif; ?>
</div>
<?php endif; ?>
<?php endif; ?>
<?php layout_footer(); ?>
