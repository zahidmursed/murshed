<?php
/**
 * admin/users.php — ইউজার (শিক্ষক/admin) তালিকা ও ব্যবস্থাপনা।
 *
 * admin-ই পৌঁছাতে পারে। কার্যকালীনতা চালু থাকলে প্রতিটি পাসওয়ার্ডের সাধারণ
 * (মানুষ-পড়ার) কপি দেখা যায় ও বদলানো যায় — সবসময় একসঙ্গে bcrypt হ্যাশও থাকে,
 * তাই `api/config.php`-এ PASSWORD_STORAGE='hash' করলেই আগের মতো সুরক্ষিত অবস্থায় ফিরে যায়।
 * নিজের অ্যাকাউন্ট/সর্বশেষ admin মুছে ফেলা যায় না; ভূমিকা-পরিবর্তন বা পাসওয়ার্ড
 * বদলালে সেই ইউজারের অ্যাপ-টোকন বাতিল হয়।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$me = require_admin_panel();
$myId = (string)$me['id'];
$plainOn = pw_plain_enabled();


/** GET `?u=<id>` থেকে ইউজার-রো (নিজের মতো সব কলাম)। */
function user_by_id(string $id): ?array
{
    $st = db()->prepare('SELECT * FROM users WHERE id = ? LIMIT 1');
    $st->bind_param('s', $id);
    $st->execute();
    $r = $st->get_result()->fetch_assoc();
    return $r ?: null;
}

function user_email_taken(string $email): bool
{
    $st = db()->prepare('SELECT id FROM users WHERE email = ? LIMIT 1');
    $st->bind_param('s', $email);
    $st->execute();
    return $st->get_result()->fetch_assoc() !== null;
}

function admin_count(): int
{
    return (int)db()->query("SELECT COUNT(*) AS c FROM users WHERE role = 'admin'")->fetch_assoc()['c'];
}

function user_token_count(string $id): int
{
    $st = db()->prepare('SELECT COUNT(*) AS c FROM auth_tokens WHERE user_id = ?');
    $st->bind_param('s', $id);
    $st->execute();
    return (int)$st->get_result()->fetch_assoc()['c'];
}

function user_upload_count(string $id): int
{
    $st = db()->prepare('SELECT COUNT(*) AS c FROM documents WHERE captured_by = ?');
    $st->bind_param('s', $id);
    $st->execute();
    return (int)$st->get_result()->fetch_assoc()['c'];
}

/** ইউজারের সব অ্যাপ-টোকেন বাতিল (পাসওয়ার্ড/ভূমিকা বদলে সেশন অবৈধ হয়)। */
function revoke_user_tokens(string $id): void
{
    $st = db()->prepare('DELETE FROM auth_tokens WHERE user_id = ?');
    $st->bind_param('s', $id);
    $st->execute();
}




if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $action = (string)($_POST['action'] ?? '');
    $uid    = trim((string)($_POST['uid'] ?? ''));
    $target = $uid !== '' ? user_by_id($uid) : null;

    if ($action === 'create') {
        $email = strtolower(trim((string)($_POST['email'] ?? '')));
        $name  = trim((string)($_POST['full_name'] ?? ''));
        $pass  = (string)($_POST['password'] ?? '');
        $role  = (string)($_POST['role'] ?? 'teacher') === 'admin' ? 'admin' : 'teacher';
        if (!filter_var($email, FILTER_VALIDATE_EMAIL)) {
            flash('সঠিক ইমেইল দিন।', 'err');
        } elseif ($name === '') {
            flash('নাম দিন।', 'err');
        } elseif (strlen($pass) < 6) {
            flash('পাসওয়ার্ড কমপক্ষে ৬ অক্ষরের হতে হবে।', 'err');
        } elseif (user_email_taken($email)) {
            flash('এই ইমেইলে ইউজার আগেই আছে।', 'err');
        } else {
            $newId = uuid4();
            $p = pw_store($pass);
            if (($p['plain'] ?? null) !== null) {
                $ins = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash, password_plain) VALUES (?, ?, ?, ?, ?, ?)');
                $ins->bind_param('ssssss', $newId, $email, $name, $role, $p['hash'], $p['plain']);
            } else {
                $ins = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash) VALUES (?, ?, ?, ?, ?)');
                $ins->bind_param('sssss', $newId, $email, $name, $role, $p['hash']);
            }
            $ins->execute();
            flash("✓ ইউজার তৈরি: $email ($role) — এই পাসওয়ার্ডটি তাকে জানিয়ে দিন।");
        }
    } elseif ($action === 'password' && $target) {
        $new = (string)($_POST['password'] ?? '');
        if (strlen($new) < 6) {
            flash('নতুন পাসওয়ার্ড কমপক্ষে ৬ অক্ষরের হতে হবে।', 'err');
        } elseif ($new === (string)($target['password_plain'] ?? '')) {
            flash('পাসওয়ার্ডটি একই আছে।', 'err');
        } else {
            pw_save($uid, $new);
            revoke_user_tokens($uid);
            flash('✓ পাসওয়ার্ড বদলানো হয়েছে: ' . (string)$target['email'] . ' — তার অ্যাপ-সেশন বাতিল, নতুন পাসওয়ার্ড দিয়ে লগইন করতে হবে।');
        }
    } elseif ($action === 'role' && $target) {
        $newRole = (string)($_POST['role'] ?? '') === 'admin' ? 'admin' : 'teacher';
        if ($uid === $myId) {
            flash('নিজের ভূমিকা এখান থেকে বদলানো যায় না।', 'err');
        } elseif ($newRole === 'teacher' && (string)$target['role'] === 'admin' && admin_count() <= 1) {
            flash('সর্বশেষ admin-কে teacher করা যাবে না — নতুন admin আগে তৈরি করুন।', 'err');
        } else {
            $up = db()->prepare('UPDATE users SET role = ? WHERE id = ?');
            $up->bind_param('ss', $newRole, $uid);
            $up->execute();
            revoke_user_tokens($uid);
            flash('✓ ভূমিকা বদলানো হয়েছে: ' . (string)$target['email'] . ' → ' . $newRole);
        }
    } elseif ($action === 'delete' && $target) {
        if ($uid === $myId) {
            flash('নিজের অ্যাকাউন্ট মুছে ফেলা যায় না।', 'err');
        } elseif ((string)$target['role'] === 'admin' && admin_count() <= 1) {
            flash('সর্বশেষ admin মুছে ফেলা যাবে না।', 'err');
        } else {
            $docs = user_upload_count($uid);
            $del = db()->prepare('DELETE FROM users WHERE id = ?');
            $del->bind_param('s', $uid);
            $del->execute();
            $note = $docs > 0 ? " — তার আপলোড করা $docs টি ডক ফাইল ডাটাবেসে থাকবে, কিন্তু কে আপলোড করেছে তা আর দেখা যাবে না" : '';
            flash('✓ মুছে ফেলা হয়েছে: ' . (string)$target['email'] . $note, 'err');
        }
    }
    redirect('users.php');
}


$rows = db()->query(
    "SELECT u.id, u.email, u.full_name, u.role, u.password_plain, u.created_at,
            (SELECT COUNT(*) FROM auth_tokens t WHERE t.user_id = u.id) AS active_tokens,
            (SELECT COUNT(*) FROM documents d WHERE d.captured_by = u.id) AS uploads
       FROM users u ORDER BY FIELD(u.role, 'admin', 'teacher'), u.full_name"
)->fetch_all(MYSQLI_ASSOC);

layout_header('ইউজার ব্যবস্থাপনা', $me);
?>
<?php if ($plainOn): ?>
  <div class="flash err" style="background:#fff4e0;color:#8a4b00;border:1px solid #f0d3a0">
    ⚠️ <b>সাধারণ পাসওয়ার্ড মোড চালু</b> — এখানে ও ডাটাবেসে পাসওয়ার্ড সরাসরি পড়া যায়
    (<code>password_plain</code>)। একই সঙ্গে bcrypt হ্যাশও সংরক্ষিত আছে; নিরাপদ অবস্থায় ফিরতে
    <code>api/config.php</code>-এ <code>PASSWORD_STORAGE = 'hash'</code> করুন।
  </div>
<?php endif; ?>

<form method="post" style="display:flex;flex-wrap:wrap;gap:8px;align-items:end;background:#fff;
      border:1px solid #d8e2df;border-radius:12px;padding:14px;margin-bottom:18px">
  <?= csrf_field() ?>
  <input type="hidden" name="action" value="create">
  <div><span class="muted">নাম</span><br>
    <input type="text" name="full_name" required style="min-width:150px"></div>
  <div><span class="muted">ইমেইল</span><br>
    <input type="email" name="email" required style="min-width:190px"></div>
  <div><span class="muted">পাসওয়ার্ড (৬+)</span><br>
    <input type="text" name="password" required minlength="6" style="min-width:130px"></div>
  <div><span class="muted">ভূমিকা</span><br>
    <select name="role"><option value="teacher">শিক্ষক</option><option value="admin">admin</option></select></div>
  <button type="submit">+ নতুন ইউজার</button>
</form>

<table>
  <thead><tr>
    <th>নাম</th><th>ইমেইল</th><th>ভূমিকা</th><th>পাসওয়ার্ড</th>
    <th>অ্যাপ-টোকেন</th><th>আপলোড</th><th>তৈরি</th><th>অ্যাকশন</th>
  </tr></thead>
  <tbody>
  <?php foreach ($rows as $r): $isMe = (string)$r['id'] === $myId; ?>
    <tr>
      <td><?= h((string)$r['full_name']) ?><?= $isMe ? ' <span class="badge b-mut">আপনি</span>' : '' ?></td>
      <td><?= h((string)$r['email']) ?></td>
      <td>
        <form method="post" style="display:inline-flex;gap:4px;align-items:center">
          <?= csrf_field() ?>
          <input type="hidden" name="action" value="role">
          <input type="hidden" name="uid" value="<?= h((string)$r['id']) ?>">
          <select name="role"<?= $isMe ? ' disabled' : '' ?>>
            <option value="teacher"<?= $r['role'] === 'teacher' ? ' selected' : '' ?>>শিক্ষক</option>
            <option value="admin"<?= $r['role'] === 'admin' ? ' selected' : '' ?>>admin</option>
          </select>
          <?php if (!$isMe): ?><button class="tiny ghost" type="submit">বদলান</button><?php endif; ?>
        </form>
      </td>
      <td>
        <?php $pl = (string)($r['password_plain'] ?? ''); ?>
        <?php if ($pl !== ''): ?>
          <code style="background:#fff4e0;padding:2px 6px;border-radius:5px"><?= h($pl) ?></code>
        <?php else: ?>
          <span class="muted" title="এই ইউজার এখনো সাধারণ কপি ছাড়া লগইন করেনি">লুকানো*</span>
        <?php endif; ?>
      </td>
      <td><?= (int)$r['active_tokens'] > 0 ? '<span class="badge b-ok">সক্রিয়</span>' : '<span class="badge b-mut">নেই</span>' ?></td>
      <td><?= (int)$r['uploads'] ?></td>
      <td class="muted" style="font-size:12px"><?= dt((string)$r['created_at']) ?></td>
      <td style="white-space:nowrap">
        <form method="post" style="display:inline-flex;gap:4px;align-items:center;flex-wrap:wrap">
          <?= csrf_field() ?>
          <input type="hidden" name="action" value="password">
          <input type="hidden" name="uid" value="<?= h((string)$r['id']) ?>">
          <input type="text" name="password" value="<?= h($pl) ?>" minlength="6" required
                 style="width:120px;font-size:13px" placeholder="নতুন পাসওয়ার্ড">
          <button class="tiny ghost" type="submit">সেট</button>
        </form>
        <?php if (!$isMe): ?>
          <form method="post" style="display:inline" onsubmit="return confirm('মুছে ফেলবেন?')">
            <?= csrf_field() ?>
            <input type="hidden" name="action" value="delete">
            <input type="hidden" name="uid" value="<?= h((string)$r['id']) ?>">
            <button class="tiny danger" type="submit">মুছুন</button>
          </form>
        <?php endif; ?>
      </td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>
<p class="muted" style="font-size:13px">* লুকানো মানে: পাসওয়ার্ড হ্যাশ-কেবল রাখা হয়েছিল (সাধারণ মোড চালুর আগে)।
এই ইউজার নিজে একবার লগইন করলেই সাধারণ কপি স্বয়ংক্রিয়ভাবে তৈরি হবে, অথবা উপরের ঘরে নতুন
পাসওয়ার্ড দিয়ে "সেট" চাপুন।</p>
<?php layout_footer(); ?>
