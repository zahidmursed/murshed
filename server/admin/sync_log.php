<?php
/**
 * admin/sync_log.php — অ্যাপ ইউজার, তাঁদের ফোন ও সিঙ্ক-সেশনের বিস্তারিত।
 *
 * সিঙ্ক-লগ আগে কখনোই ভরত না (টেবিল ছিল, কেউ লেখত না) — এখন প্রতিটি
 * pull-এ একটি সারি যায়। ডিভাইস-তথ্য লগইনের সময় আসে, শেষ-দেখা প্রতিটি
 * API-কলে হালনাগাদ হয়।
 *
 * গোপনীয়তা: কোনো ব্যক্তিগত শনাক্তকারী আইডি (IMEI/ফোন-নম্বর) সংগ্রহ করা হয়
 * না — শুধু মডেল-নাম ও সিস্টেম-তথ্য, যা সেটিংস-এই দেখা যায়।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

$q = trim((string)($_GET['q'] ?? ''));
$where = ['1=1'];
$params = [];
$types  = '';
if ($q !== '' && mb_strlen($q) <= 64) {
    $like = '%' . str_replace(['%', '_'], ['\%', '\_'], $q) . '%';
    $where[] = '(u.email LIKE ? OR u.full_name LIKE ? OR l.device_model LIKE ?'
             . ' OR l.device_manufacturer LIKE ? OR l.app_version LIKE ?)';
    $types = 'sssss';
    array_push($params, $like, $like, $like, $like, $like);
}
$w = implode(' AND ', $where);

$stmt = db()->prepare(
    "SELECT l.id, l.device_id, l.device_model, l.device_manufacturer,
            l.android_version, l.sdk_int, l.app_version, l.abi, l.ip,
            l.students_rev, l.documents_rev, l.failures, l.synced_at,
            u.full_name, u.email, u.role
       FROM sync_log l LEFT JOIN users u ON u.id = l.user_id
      WHERE $w
      ORDER BY l.synced_at DESC LIMIT 200");
if ($params) { $stmt->bind_param($types, ...$params); }
$stmt->execute();
$logs = $stmt->get_result()->fetch_all(MYSQLI_ASSOC);

// ইউজার-ভিত্তিক ডিভাইস-তালিকা (প্রতি ইউজারের সর্বশেষ-ব্যবহৃত টোকেন থেকে)
$stmt = db()->prepare(
    "SELECT u.id, u.email, u.full_name, u.role,
            t.device_model, t.device_manufacturer, t.android_version,
            t.sdk_int, t.app_version, t.abi, t.last_seen_at,
            (SELECT COUNT(*) FROM auth_tokens t2
              WHERE t2.user_id = u.id AND t2.expires_at > NOW()) AS active_tokens,
            (SELECT MAX(l2.synced_at) FROM sync_log l2
              WHERE l2.user_id = u.id) AS last_sync,
            (SELECT COUNT(*) FROM sync_log l3 WHERE l3.user_id = u.id) AS syncs
       FROM users u
       JOIN auth_tokens t ON t.token = (SELECT t2.token FROM auth_tokens t2
             WHERE t2.user_id = u.id
             ORDER BY t2.last_seen_at DESC, t2.created_at DESC LIMIT 1)
      ORDER BY t.last_seen_at DESC, u.full_name");
$stmt->execute();
$devices = $stmt->get_result()->fetch_all(MYSQLI_ASSOC);

// মডেল-ভিত্তিক সারাংশ
$models = db()->query(
    "SELECT COALESCE(NULLIF(device_manufacturer,''), 'অজানা') AS maker,
            COALESCE(NULLIF(device_model,''), '(তথ্য নেই)') AS model,
            COUNT(DISTINCT device_id) AS devices, COUNT(*) AS sessions
       FROM sync_log
      WHERE device_model IS NOT NULL AND device_model <> ''
      GROUP BY maker, model ORDER BY sessions DESC LIMIT 12"
)->fetch_all(MYSQLI_ASSOC);

$devicesN   = (int)(db()->query('SELECT COUNT(DISTINCT device_id) AS c FROM sync_log')->fetch_assoc()['c'] ?? 0);
$tokensN    = (int)(db()->query('SELECT COUNT(*) AS c FROM auth_tokens WHERE expires_at > NOW()')->fetch_assoc()['c'] ?? 0);
$lastAt     = (string)(db()->query('SELECT MAX(synced_at) AS m FROM sync_log')->fetch_assoc()['m'] ?? '');
$everSynced = (int)(db()->query('SELECT COUNT(DISTINCT user_id) AS c FROM sync_log')->fetch_assoc()['c'] ?? 0);
// টোকেন আছে কিন্তু কোনোটিতেই মডেল নেই → ফোনে পুরোনো অ্যাপ চলছে
$withModel  = (int)(db()->query('SELECT COUNT(*) AS c FROM auth_tokens
                               WHERE device_model IS NOT NULL AND device_model <> \'\'')->fetch_assoc()['c'] ?? 0);
$needUpdate = ($tokensN > 0 && $withModel === 0);


layout_header('সিঙ্ক লগ ও অ্যাপ ইউজার', $user);
?>
<div class="cards">
  <div class="card"><div class="k">সিঙ্ক-সেশন</div><div class="v"><?= count($logs) ?></div>
    <div class="s">সর্বশেষ ২০০টি</div></div>
  <div class="card"><div class="k">ডিভাইস</div><div class="v"><?= $devicesN ?></div>
    <div class="s">আলাদা device_id</div></div>
  <div class="card"><div class="k">সিঙ্ক করা ইউজার</div><div class="v"><?= $everSynced ?></div>
    <div class="s">একবারও সিঙ্ক করেছে</div></div>
  <div class="card"><div class="k">সক্রিয় টোকেন</div><div class="v"><?= $tokensN ?></div>
    <div class="s">মেয়াদ শেষ হয়নি</div></div>
  <div class="card"><div class="k">শেষ সিঙ্ক</div><div class="v" style="font-size:15px"><?= dt($lastAt) ?></div></div>
</div>

<form method="get" class="filters">
  <input type="text" name="q" value="<?= h($q) ?>" style="min-width:280px"
         placeholder="ইমেইল / নাম / ফোনের মডেল / ম্যানুফ্যাকচারার / অ্যাপ-ভার্সন">
  <button type="submit">খুঁজুন</button>
  <?php if ($q !== ''): ?><a class="btn ghost" href="sync_log.php">রিসেট</a><?php endif; ?>
</form>

<?php if ($needUpdate): ?>
  <div class="flash err" style="background:#fff7e6;border:1px solid #ffd08a;color:#8a5a00">
    <b>ফোনের মডেল দেখা যাচ্ছে না</b> — ফোনগুলোতে এখনো <b>পুরোনো অ্যাপ</b> চলছে।
    ফোনের তথ্য আসতে অ্যাপকে হালনাগাদ করতে হবে: অ্যাপে <b>সেটিংস → সার্ভার
    সিঙ্ক → অ্যাপস আপডেট</b>, অথবা নতুন APK সরাসরি ইনস্টল। এরপর একবার
    <b>লগআউট ও আবার লগইন</b> করলে মডেল-তথ্য জমা হবে (তথ্য লগইনের সময় যায়)।
  </div>
<?php endif; ?>

<h2>অ্যাপ ইউজার ও তাঁদের ফোন</h2>
<table>
  <thead><tr>
    <th>ইমেইল</th><th>নাম</th><th>ফোনের মডেল</th><th>Android</th>
    <th>অ্যাপ</th><th>সিঙ্ক</th><th>শেষ দেখা</th><th>টোকেন</th>
  </tr></thead>
  <tbody>
  <?php foreach ($devices as $d): ?>
    <tr>
      <td><code><?= h((string)$d['email']) ?></code></td>
      <td><?= h((string)$d['full_name']) ?>
        <?= ($d['role'] === 'admin') ? '<span class="badge b-ok">admin</span>' : '' ?></td>
      <td>
        <?php if (!empty($d['device_model'])): ?>
          <b><?= h((string)$d['device_model']) ?></b>
          <div class="muted" style="font-size:11px;">
            <?= h((string)($d['device_manufacturer'] ?? '')) ?>
            <?php if (!empty($d['abi'])): ?>· <?= h((string)$d['abi']) ?><?php endif; ?>
          </div>
        <?php else: ?>
          <span class="muted">— (পুরোনো অ্যাপ)</span>
        <?php endif; ?>
      </td>
      <td><?= empty($d['android_version']) ? '<span class="muted">—</span>'
              : h((string)$d['android_version']) . ' (API ' . (int)($d['sdk_int'] ?? 0) . ')' ?></td>
      <td><?= h((string)($d['app_version'] ?? '')) ?: '<span class="muted">—</span>' ?></td>
      <td><?= (int)($d['syncs'] ?? 0) ?> বার
        <?php if (!empty($d['last_sync'])): ?>
          <div class="muted" style="font-size:11px;"><?= dt((string)$d['last_sync']) ?></div>
        <?php endif; ?>
      </td>
      <td><?= dt((string)($d['last_seen_at'] ?? '')) ?></td>
      <td><?= (int)($d['active_tokens'] ?? 0) ?> সক্রিয়</td>
    </tr>
  <?php endforeach; ?>
  <?php if (!$devices): ?>
    <tr><td colspan="8" class="muted">
      এখনো কেউ অ্যাপ থেকে লগইন করেনি। অ্যাপে <b>ক্লাউড সিঙ্ক</b> থেকে
      লগইন করলে এখানে ফোনের মডেলসহ তালিকা আসবে।
    </td></tr>
  <?php endif; ?>
  </tbody>
</table>
<?php if ($models): ?>
<h2>কোন ফোনে কতবার সিঙ্ক হয়েছে</h2>
<table>
  <thead><tr><th>ম্যানুফ্যাকচারার</th><th>মডেল</th><th>ডিভাইস</th><th>সেশন</th></tr></thead>
  <tbody>
  <?php foreach ($models as $m): ?>
    <tr><td><?= h((string)$m['maker']) ?></td><td><b><?= h((string)$m['model']) ?></b></td>
        <td><?= (int)$m['devices'] ?></td><td><?= (int)$m['sessions'] ?></td></tr>
  <?php endforeach; ?>
  </tbody>
</table>
<?php endif; ?>

<h2>সিঙ্ক-সেশন (নতুন আগে)</h2>
<table>
  <thead><tr><th>সময়</th><th>ইউজার</th><th>ফোন</th><th>Android</th>
      <th>অ্যাপ</th><th>IP</th><th>নিয়েছে</th><th>ব্যর্থ</th></tr></thead>
  <tbody>
  <?php foreach ($logs as $l): ?>
    <tr>
      <td><?= dt((string)$l['synced_at']) ?></td>
      <td><?= h((string)($l['full_name'] ?? '—')) ?>
        <div class="muted" style="font-size:11px;"><?= h((string)($l['email'] ?? '')) ?></div></td>
      <td><?= empty($l['device_model']) ? '<span class="muted">—</span>'
              : h((string)$l['device_model']) ?>
        <div class="muted" style="font-size:11px;"><code><?= h((string)$l['device_id']) ?></code></div></td>
      <td><?= empty($l['android_version']) ? '—'
              : h((string)$l['android_version']) ?></td>
      <td><?= h((string)($l['app_version'] ?? '')) ?: '—' ?></td>
      <td><code><?= h((string)($l['ip'] ?? '')) ?></code></td>
      <td><?= (int)$l['students_rev'] ?> ছাত্র · <?= (int)$l['documents_rev'] ?> ডক</td>
      <td><?= (int)$l['failures'] > 0
              ? '<span class="badge b-no">' . (int)$l['failures'] . '</span>' : '0' ?></td>
    </tr>
  <?php endforeach; ?>
  <?php if (!$logs): ?>
    <tr><td colspan="8" class="muted">এখনো কোনো সিঙ্ক-সেশন নেই।</td></tr>
  <?php endif; ?>
  </tbody>
</table>

<p class="muted" style="margin-top:16px">
  নতুন ইউজার বানাতে: <code>php create_user.php email "নাম" পাসওয়ার্ড teacher|admin</code>
  (কমান্ড-লাইন থেকেই — ওয়েব থেকে নয়)।<br>
  ফোনের মডেল-নাম ও সিস্টেম-তথ্য ছাড়া কোনো ব্যক্তিগত শনাক্তকারী আইডি
  (IMEI/ফোন-নম্বর) সংগ্রহ বা সংরক্ষণ করা হয় না।
</p>
<?php layout_footer(); ?>

