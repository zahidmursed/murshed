<?php
/**
 * admin/user_profile.php?uid= — একজন ইউজারের বিস্তারিত (২০২৬-১১-১৮)।
 *
 * read-only সারসংক্ষেপ: পরিচয়, শেষ-লগইন, স্থগিত/আর্কাইভ অবস্থা, সেশন (বাতিল
 * করা যায়), আপলোড-সংখ্যা এবং `user_audit`-এর সাম্প্রতিক ইতিহাস। কাজের বাটনগুলো
 * (`users.php`) আলাদা রাখা হয়েছে, যাতে ভুল-ক্লিকে বড় পরিবর্তন না হয়।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/../api/_account_lib.php';
$me = require_admin_panel();
$myId = (string)$me['id'];

$uid = trim((string)($_GET['uid'] ?? ''));
if ($uid === '') {
    redirect('users.php');
}

$st = db()->prepare('SELECT * FROM users WHERE id = ? LIMIT 1');
$st->bind_param('s', $uid);
$st->execute();
$u = $st->get_result()->fetch_assoc();
if (!$u) {
    http_response_code(404);
    layout_header('ইউজার পাওয়া যায়নি', $me);
    echo '<p>এই আইডির কোনো ইউজার নেই। <a href="users.php">তালিকায় ফিরুন</a></p>';
    layout_footer();
    exit;
}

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
        user_audit_log($myId, $uid, 'session_revoke',
            $dev !== '' ? "device=$dev" : "prefix=$pfx");
        flash('✓ সেশনটি বাতিল হয়েছে।');
    } else {
        flash('এমন কোনো সেশন পাওয়া যায়নি।', 'err');
    }
    redirect('user_profile.php?uid=' . urlencode($uid));
}

$sessions = account_sessions_payload($uid);

/* আপলোড-সংখ্যা (documents.captured_by) — টেবিল/কলাম না থাকলে ০ */
$uploads = 0;
try {
    $st = db()->prepare('SELECT COUNT(*) c FROM documents WHERE captured_by = ?');
    $st->bind_param('s', $uid);
    $st->execute();
    $uploads = (int)($st->get_result()->fetch_assoc()['c'] ?? 0);
    $st->close();
} catch (Throwable $e) {
    $uploads = 0;
}

/* অডিট (সর্বশেষ ৩০) — টেবিল না থাকলে খালি তালিকা */
$audit = [];
try {
    $st = db()->prepare(
        'SELECT a.action, a.detail, a.ip, a.created_at, a.actor_id,
                COALESCE(au.full_name, ?) AS actor_name
           FROM user_audit a
           LEFT JOIN users au ON au.id = a.actor_id
          WHERE a.target_id = ?
          ORDER BY a.id DESC LIMIT 30');
    $sysLabel = 'সিস্টেম';
    $st->bind_param('ss', $sysLabel, $uid);
    $st->execute();
    $audit = $st->get_result()->fetch_all(MYSQLI_ASSOC);
    $st->close();
} catch (Throwable $e) {
    $audit = [];
}

$isSusp = (int)($u['is_suspended'] ?? 0) === 1;
$isArch = !empty($u['archived_at']);
$initials = mb_substr((string)$u['full_name'], 0, 1, 'UTF-8');

layout_header('ইউজার প্রোফাইল — ' . (string)$u['full_name'], $me);
?>
<style>
.up-head { display:flex; gap:14px; align-items:center; margin-bottom:18px; flex-wrap:wrap; }
.up-av { width:56px; height:56px; border-radius:50%; color:#fff; font-size:24px; font-weight:700;
  display:flex; align-items:center; justify-content:center;
  background:linear-gradient(135deg,<?= $u['role'] === 'admin' ? '#00897b,#00695c' : '#5c6bc0,#3949ab' ?>); }
.up-name { font-size:19px; font-weight:700; }
.up-sub { font-size:13px; color:var(--mut); }
.up-grid { display:grid; grid-template-columns:repeat(auto-fit,minmax(210px,1fr)); gap:12px; margin-bottom:20px; }
.up-card { background:var(--card); border:1px solid var(--line); border-radius:12px; padding:12px 14px; }
.up-card .lab { font-size:12px; color:var(--mut); margin-bottom:2px; }
.up-card .val { font-size:14.5px; font-weight:600; word-break:break-word; }
.up-sess { width:100%; border-collapse:collapse; font-size:13px; background:var(--card);
  border:1px solid var(--line); border-radius:12px; overflow:hidden; margin-bottom:22px; }
.up-sess th { background:#eef4f2; text-align:left; padding:8px 10px; font-size:12px; }
.up-sess td { padding:8px 10px; border-top:1px solid var(--line); vertical-align:middle; }
.up-aud { width:100%; border-collapse:collapse; font-size:12.5px; background:var(--card);
  border:1px solid var(--line); border-radius:12px; overflow:hidden; }
.up-aud th { background:#eef4f2; text-align:left; padding:7px 10px; font-size:12px; }
.up-aud td { padding:7px 10px; border-top:1px solid var(--line); vertical-align:top; }
</style>

<div class="up-head">
  <div class="up-av"><?= h($initials !== '' ? $initials : '?') ?></div>
  <div>
    <div class="up-name"><?= h((string)$u['full_name']) ?>
      <?php if ($isArch): ?><span class="badge b-mut">আর্কাইভড</span>
      <?php elseif ($isSusp): ?><span class="badge b-no">স্থগিত</span>
      <?php else: ?><span class="badge b-ok">সক্রিয়</span><?php endif; ?>
      <?php if ($uid === $myId): ?><span class="badge b-ok">আপনি</span><?php endif; ?>
    </div>
    <div class="up-sub"><?= h((string)$u['email']) ?>
      <?= !empty($u['username']) ? ' · @' . h((string)$u['username']) : '' ?>
      · <?= h((string)$u['role']) ?></div>
  </div>
  <span style="flex:1"></span>
  <a class="btn ghost" href="users.php" style="text-decoration:none">← তালিকায়</a>
</div>

<div class="up-grid">
  <div class="up-card"><div class="lab">অ্যাকাউন্ট তৈরি</div><div class="val"><?= dt((string)($u['created_at'] ?? '')) ?></div></div>
  <div class="up-card"><div class="lab">শেষ লগইন</div><div class="val"><?= dt((string)($u['last_login_at'] ?? '')) ?></div></div>
  <div class="up-card"><div class="lab">শেষ লগইন IP</div><div class="val"><?= dt((string)($u['last_login_ip'] ?? '')) ?></div></div>
  <div class="up-card"><div class="lab">পাসওয়ার্ড</div><div class="val">
    <?= (int)($u['must_change_password'] ?? 0) === 1 ? 'অস্থায়ী — বদলানো বাকি' : 'সেট আছে' ?></div></div>
  <div class="up-card"><div class="lab">আপলোড</div><div class="val"><?= (int)$uploads ?>টি ডকুমেন্ট</div></div>
  <div class="up-card"><div class="lab">সেশন</div><div class="val"><?= count($sessions) ?>টি সক্রিয়</div></div>
  <?php if ($isSusp): ?>
  <div class="up-card" style="grid-column:1/-1;border-color:#f5d589;background:#fffaf0">
    <div class="lab">স্থগিতের কারণ</div>
    <div class="val"><?= h((string)($u['suspend_reason'] ?? 'উল্লেখ নেই')) ?></div>
    <div class="muted" style="font-size:12px;margin-top:4px">
      <?= dt((string)($u['suspended_at'] ?? '')) ?>
      <?php if (!empty($u['suspended_by'])): ?>
        · কর্তা: <?php
          $by = (string)$u['suspended_by'];
          $nm = '';
          try {
              $sb = db()->prepare('SELECT full_name FROM users WHERE id = ? LIMIT 1');
              $sb->bind_param('s', $by);
              $sb->execute();
              $nm = (string)($sb->get_result()->fetch_assoc()['full_name'] ?? '');
              $sb->close();
          } catch (Throwable $e) { /* ignore */ }
          echo h($nm !== '' ? $nm : $by);
        ?>
      <?php endif; ?>
    </div>
  </div>
  <?php endif; ?>
  <?php if ($isArch): ?>
  <div class="up-card" style="grid-column:1/-1;border-color:#d8e2df;background:#f7faf9">
    <div class="lab">আর্কাইভ</div>
    <div class="val"><?= dt((string)($u['archived_at'] ?? '')) ?></div>
    <div class="muted" style="font-size:12px;margin-top:4px">
      অ্যাকাউন্ট নিষ্ক্রিয়; ডেটা ও ইতিহাস অক্ষত। `ইউজার` পেজের "আর্কাইভড" তালিকা থেকে ফিরিয়ে আনা যায়।
    </div>
  </div>
  <?php endif; ?>
</div>

<h2 style="font-size:16px;margin:0 0 10px">সক্রিয় সেশন</h2>
<?php if (empty($sessions)): ?>
  <p class="muted" style="margin-bottom:22px">কোনো সক্রিয় সেশন নেই।</p>
<?php else: ?>
<table class="up-sess">
  <thead><tr><th>ডিভাইস</th><th>Android / অ্যাপ</th><th>শেষ সক্রিয়</th><th>মেয়াদ</th><th></th></tr></thead>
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
        <form method="post" onsubmit="return confirm('এই সেশনটি বাতিল করবেন?')">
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

<h2 style="font-size:16px;margin:0 0 10px">সাম্প্রতিক অডিট (৩০)</h2>
<?php if (empty($audit)): ?>
  <p class="muted">কোনো অডিট-এন্ট্রি নেই (টেবিল না থাকলে মাইগ্রেশন চালান)।</p>
<?php else: ?>
<table class="up-aud">
  <thead><tr><th>সময়</th><th>কাজ</th><th>বিবরণ</th><th>কর্তা</th><th>IP</th></tr></thead>
  <tbody>
  <?php foreach ($audit as $a): ?>
    <tr>
      <td class="muted" style="white-space:nowrap"><?= dt((string)$a['created_at']) ?></td>
      <td><b><?= h((string)$a['action']) ?></b></td>
      <td><?= h((string)$a['detail']) ?></td>
      <td><?= h((string)($a['actor_name'] ?? '')) ?></td>
      <td class="muted"><?= h((string)$a['ip']) ?></td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>
<?php endif; ?>
<?php layout_footer(); ?>
