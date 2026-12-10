<?php
/**
 * admin/profile.php — নিজের অ্যাকাউন্ট-প্রোফাইল (২০২৬-১১-১৮)।
 *
 * নিজের নাম/ইমেইল/ভূমিকা, শেষ-লগইন এবং সব সক্রিয় সেশন এক জায়গায়। পাসওয়ার্ড
 * বদল `change_password.php`-এ হয় (বর্তমান পাসওয়ার্ড যাচাই সহ)। নিজের
 * সেশন বাতিল করলে অ্যাপ/ব্রাউজার টোকেন মুছে যায় — প্যানেলের PHP-সেশন অটুট।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/../api/_account_lib.php';
$me = require_admin_panel();
$uid = (string)$me['id'];

if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $dev = substr(trim((string)($_POST['device_id'] ?? '')), 0, 190);
    $pfx = substr(trim((string)($_POST['token_prefix'] ?? '')), 0, 12);
    $done = false;
    if ($dev !== '') {
        $st = db()->prepare('DELETE FROM auth_tokens WHERE user_id = ? AND device_id = ?');
        $st->bind_param('ss', $uid, $dev);
        $st->execute();
        $done = $st->affected_rows > 0;
    } elseif (strlen($pfx) >= 6) {
        $st = db()->prepare('DELETE FROM auth_tokens WHERE user_id = ? AND token LIKE ?');
        $like = $pfx . '%';
        $st->bind_param('ss', $uid, $like);
        $st->execute();
        $done = $st->affected_rows > 0;
    }
    if ($done) {
        user_audit_log($uid, $uid, 'session_revoke', 'self', null);
        flash('✓ সেশনটি বাতিল হয়েছে।');
    } else {
        flash('এমন কোনো সেশন পাওয়া যায়নি।', 'err');
    }
    redirect('profile.php');
}

$st = db()->prepare('SELECT * FROM users WHERE id = ? LIMIT 1');
$st->bind_param('s', $uid);
$st->execute();
$u = $st->get_result()->fetch_assoc() ?: [];

$sessions = account_sessions_payload($uid);

layout_header('আমার প্রোফাইল', $me);
?>
<style>
.pf-grid { display:grid; grid-template-columns: repeat(auto-fit, minmax(220px,1fr));
  gap:12px; margin-bottom:18px; }
.pf-card { background:var(--card); border:1px solid var(--line); border-radius:14px;
  padding:14px 16px; }
.pf-card .lab { font-size:12px; color:var(--mut); margin-bottom:3px; }
.pf-card .val { font-size:15px; font-weight:600; word-break:break-word; }
.pf-sess { width:100%; border-collapse:collapse; font-size:13px; background:var(--card);
  border:1px solid var(--line); border-radius:12px; overflow:hidden; }
.pf-sess th { background:#eef4f2; text-align:left; padding:8px 10px; font-size:12px; }
.pf-sess td { padding:8px 10px; border-top:1px solid var(--line); vertical-align:middle; }
</style>

<div class="pf-grid">
  <div class="pf-card"><div class="lab">পূর্ণ নাম</div><div class="val"><?= h((string)($u['full_name'] ?? '')) ?></div></div>
  <div class="pf-card"><div class="lab">ইমেইল</div><div class="val"><?= h((string)($u['email'] ?? '')) ?></div></div>
  <div class="pf-card"><div class="lab">ইউজারনেম</div><div class="val"><?= !empty($u['username']) ? h('@' . (string)$u['username']) : '—' ?></div></div>
  <div class="pf-card"><div class="lab">ভূমিকা</div><div class="val"><?= h((string)($u['role'] ?? '')) ?></div></div>
  <div class="pf-card"><div class="lab">শেষ লগইন</div><div class="val"><?= dt((string)($u['last_login_at'] ?? '')) ?></div></div>
  <div class="pf-card"><div class="lab">শেষ লগইন IP</div><div class="val"><?= dt((string)($u['last_login_ip'] ?? '')) ?></div></div>
  <div class="pf-card"><div class="lab">অ্যাকাউন্ট তৈরি</div><div class="val"><?= dt((string)($u['created_at'] ?? '')) ?></div></div>
  <div class="pf-card"><div class="lab">পাসওয়ার্ড অবস্থা</div><div class="val">
    <?= (int)($u['must_change_password'] ?? 0) === 1
        ? '<span class="badge b-no">বদলানো বাকি</span>'
        : '<span class="badge b-ok">ঠিক আছে</span>' ?>
  </div></div>
</div>

<div style="display:flex;gap:8px;flex-wrap:wrap;margin-bottom:20px">
  <a class="btn" href="change_password.php" style="text-decoration:none">🔑 পাসওয়ার্ড বদলান</a>
  <a class="btn ghost" href="user_profile.php?uid=<?= h(urlencode($uid)) ?>" style="text-decoration:none">📄 নিজের বিস্তারিত ও অডিট</a>
</div>

<h2 style="font-size:16px;margin:8px 0 10px">সক্রিয় সেশন (<?= count($sessions) ?>)</h2>
<?php if (empty($sessions)): ?>
  <p class="muted">কোনো সক্রিয় সেশন নেই।</p>
<?php else: ?>
<table class="pf-sess">
  <thead>
    <tr><th>ডিভাইস</th><th>Android / অ্যাপ</th><th>শেষ সক্রিয়</th><th>মেয়াদ</th><th></th></tr>
  </thead>
  <tbody>
  <?php foreach ($sessions as $s): ?>
    <tr>
      <td><b><?= h((string)$s['label']) ?></b>
        <?php if (!empty($s['online'])): ?><span class="badge b-ok" style="font-size:10px">অনলাইন</span><?php endif; ?>
      </td>
      <td class="muted">Android <?= h($s['android'] !== '' ? $s['android'] : '?') ?> ·
        অ্যাপ <?= h($s['app_version'] !== '' ? $s['app_version'] : '?') ?></td>
      <td class="muted"><?= dt((string)($s['last_seen_at'] ?? '')) ?></td>
      <td class="muted"><?= dt((string)($s['expires_at'] ?? '')) ?></td>
      <td style="text-align:right">
        <form method="post" onsubmit="return confirm('এই সেশনে বাতিল করবেন?')">
          <?= csrf_field() ?>
          <input type="hidden" name="device_id" value="<?= h((string)$s['device_id']) ?>">
          <input type="hidden" name="token_prefix" value="<?= h($s['device_id'] === '' ? (string)$s['key'] : '') ?>">
          <button class="btn btn-sm ghost" type="submit">বাতিল</button>
        </form>
      </td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>
<?php endif; ?>

<p class="muted" style="font-size:12.5px;margin-top:14px">
  * প্যানেলের ওয়েব-সেশন আলাদা (৮ ঘণ্টা নিষ্ক্রিয়তায় নিজেই শেষ হয়)।
  এখানে দেখানো সেশনগুলো অ্যাপ/ব্রাউজার-কলের API টোকেন।
</p>
<?php layout_footer(); ?>
