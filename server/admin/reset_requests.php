<?php
/**
 * admin/reset_requests.php — পাসওয়ার্ড-রিসেট আবেদন-কিউ (২০২৬-১১-১৮)।
 *
 * SMTP ছাড়া নিরাপদ প্রবাহ: ব্যবহারকারী অ্যাপ/লগইন-স্ক্রিন থেকে আবেদন করেন →
 * এখানে admin এক-বারের **অস্থায়ী পাসওয়ার্ড** ইস্যু করেন (স্ক্রিনে একবার দেখায়;
 * ফোনে/সরাসরি জানাতে হয়) → `must_change_password = 1` → সব পুরোনো সেশন বাতিল।
 * ইউজার পরের লগইনে নিজের পাসওয়ার্ড বদলাবেন।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/../api/_account_lib.php';
$me = require_admin_panel();
$myId = (string)$me['id'];

$ok = true;
try {
    db()->query('SELECT 1 FROM password_reset_requests LIMIT 0');
} catch (Throwable $e) {
    $ok = false;
}

if ($ok && ($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $action = (string)($_POST['action'] ?? '');
    $rid    = (int)($_POST['request_id'] ?? 0);
    $ip     = substr((string)($_SERVER['REMOTE_ADDR'] ?? ''), 0, 45);

    $st = db()->prepare("SELECT * FROM password_reset_requests
                          WHERE id = ? AND status = 'pending' LIMIT 1");
    $st->bind_param('i', $rid);
    $st->execute();
    $req = $st->get_result()->fetch_assoc();
    $st->close();

    if (!$req) {
        flash('আবেদনটি পাওয়া যায়নি বা আগেই প্রক্রিয়া হয়েছে।', 'err');
    } elseif ($action === 'reject') {
        $up = db()->prepare("UPDATE password_reset_requests
                              SET status = 'rejected', issued_by = ?, issued_at = NOW()
                            WHERE id = ? AND status = 'pending'");
        $up->bind_param('si', $myId, $rid);
        $up->execute();
        if ($req['user_id'] !== null) {
            user_audit_log($myId, (string)$req['user_id'], 'reject', 'reset request', $ip);
        }
        flash('✓ আবেদনটি বাতিল করা হয়েছে।');
    } elseif ($action === 'issue') {
        $email = strtolower(trim((string)$req['email']));
        $st = db()->prepare('SELECT * FROM users WHERE LOWER(email) = ? LIMIT 1');
        $st->bind_param('s', $email);
        $st->execute();
        $u = $st->get_result()->fetch_assoc();
        $st->close();

        if (!$u) {
            flash('এই ইমেইলে কোনো অ্যাকাউন্ট নেই — আবেদনটি বাতিল করুন।', 'err');
        } elseif (!empty($u['archived_at'])) {
            flash('অ্যাকাউন্টটি আর্কাইভড — রিসেট দেওয়া যাবে না।', 'err');
        } else {
            $uid = (string)$u['id'];
            $temp = random_temp_password(10);
            pw_save($uid, $temp);

            try {
                $up = db()->prepare('UPDATE users SET must_change_password = 1 WHERE id = ?');
                $up->bind_param('s', $uid);
                $up->execute();
            } catch (Throwable $e) {
                // পুরোনো স্কিমা — কলাম নেই
            }

            // সব পুরোনো টোকেন বাতিল (হাতিয়ে নেওয়া টোকেনও অকার্যকর)
            $del = db()->prepare('DELETE FROM auth_tokens WHERE user_id = ?');
            $del->bind_param('s', $uid);
            $del->execute();

            $up = db()->prepare("UPDATE password_reset_requests
                                  SET status = 'issued', issued_by = ?, issued_at = NOW()
                                WHERE id = ? AND status = 'pending'");
            $up->bind_param('si', $myId, $rid);
            $up->execute();

            user_audit_log($myId, $uid, 'reset_issue', 'request #' . $rid, $ip);
            flash('✓ অস্থায়ী পাসওয়ার্ড তৈরি — ' . $email . ' →  ' . $temp
                . '   (একবারই দেখা যাচ্ছে; ফোনে জানিয়ে দিন। পরের লগইনে বদলাতে হবে।)');
        }
    }
    redirect('reset_requests.php');
}

$statusF = in_array(($_GET['status'] ?? ''), ['pending', 'issued', 'rejected'], true)
    ? (string)$_GET['status'] : '';
$rows = [];
$counts = ['pending' => 0, 'issued' => 0, 'rejected' => 0];
if ($ok) {
    $res = db()->query("SELECT status, COUNT(*) c FROM password_reset_requests GROUP BY status");
    foreach ($res->fetch_all(MYSQLI_ASSOC) as $c) {
        $counts[(string)$c['status']] = (int)$c['c'];
    }
    $where = $statusF !== '' ? 'WHERE r.status = ?' : '';
    $sql = "SELECT r.*, u.full_name, u.archived_at
              FROM password_reset_requests r
              LEFT JOIN users u ON u.id = r.user_id
              $where
             ORDER BY FIELD(r.status,'pending','issued','rejected'), r.id DESC
             LIMIT 200";
    if ($statusF !== '') {
        $st = db()->prepare($sql);
        $st->bind_param('s', $statusF);
        $st->execute();
        $rows = $st->get_result()->fetch_all(MYSQLI_ASSOC);
        $st->close();
    } else {
        $rows = db()->query($sql)->fetch_all(MYSQLI_ASSOC);
    }
}

layout_header('পাসওয়ার্ড-রিসেট আবেদন', $me);
?>
<style>
.rr-stats { display:flex; gap:10px; flex-wrap:wrap; margin-bottom:16px; }
.rr-stat { background:var(--card); border:1px solid var(--line); border-radius:12px;
  padding:10px 16px; min-width:120px; }
.rr-stat .n { font-size:22px; font-weight:800; color:var(--teal-2); }
.rr-stat .l { font-size:12px; color:var(--mut); }
.rr-table { width:100%; border-collapse:collapse; font-size:13px; background:var(--card);
  border:1px solid var(--line); border-radius:12px; overflow:hidden; }
.rr-table th { background:#eef4f2; text-align:left; padding:8px 10px; font-size:12px; }
.rr-table td { padding:8px 10px; border-top:1px solid var(--line); vertical-align:middle; }
</style>

<?php if (!$ok): ?>
<div class="flash err">`password_reset_requests` টেবিল নেই — `tool/deploy/migration-user-profile-20261118.sql` চালানোর পর এই কিউ চালু হবে।</div>
<?php else: ?>

<div class="rr-stats">
  <a class="rr-stat" href="reset_requests.php?status=pending" style="text-decoration:none;color:inherit">
    <div class="n"><?= (int)$counts['pending'] ?></div><div class="l">অপেক্ষমাণ</div></a>
  <a class="rr-stat" href="reset_requests.php?status=issued" style="text-decoration:none;color:inherit">
    <div class="n"><?= (int)$counts['issued'] ?></div><div class="l">ইস্যু হয়েছে</div></a>
  <a class="rr-stat" href="reset_requests.php?status=rejected" style="text-decoration:none;color:inherit">
    <div class="n"><?= (int)$counts['rejected'] ?></div><div class="l">বাতিল</div></a>
  <a class="rr-stat" href="reset_requests.php" style="text-decoration:none;color:inherit">
    <div class="n">সব</div><div class="l">ফিল্টার তুলুন</div></a>
</div>

<?php if (empty($rows)): ?>
  <p class="muted">কোনো আবেদন নেই।</p>
<?php else: ?>
<table class="rr-table">
  <thead><tr><th>#</th><th>ইমেইল</th><th>অ্যাকাউন্ট</th><th>অবস্থা</th><th>আবেদন</th><th>IP</th><th>প্রক্রিয়া</th></tr></thead>
  <tbody>
  <?php foreach ($rows as $r):
      $status = (string)$r['status'];
      $badge = $status === 'pending' ? 'b-no' : ($status === 'issued' ? 'b-ok' : 'b-mut');
  ?>
    <tr>
      <td class="muted"><?= (int)$r['id'] ?></td>
      <td><b><?= h((string)$r['email']) ?></b></td>
      <td><?= h((string)($r['full_name'] ?? '—'))
        ?><?= !empty($r['archived_at']) ? ' <span class="badge b-mut">আর্কাইভড</span>' : '' ?></td>
      <td><span class="badge <?= $badge ?>"><?= h($status) ?></span></td>
      <td class="muted"><?= dt((string)$r['created_at']) ?></td>
      <td class="muted"><?= h((string)$r['request_ip']) ?></td>
      <td>
        <?php if ($status === 'pending'): ?>
          <?php if ($r['full_name'] !== null && empty($r['archived_at'])): ?>
          <form method="post" style="display:inline"
                onsubmit="return confirm('অস্থায়ী পাসওয়ার্ড ইস্যু করবেন? সব পুরোনো সেশন বাতিল হবে।')">
            <?= csrf_field() ?>
            <input type="hidden" name="action" value="issue">
            <input type="hidden" name="request_id" value="<?= (int)$r['id'] ?>">
            <button class="btn btn-sm b-ok" type="submit">🔑 ইস্যু</button>
          </form>
          <?php endif; ?>
          <form method="post" style="display:inline">
            <?= csrf_field() ?>
            <input type="hidden" name="action" value="reject">
            <input type="hidden" name="request_id" value="<?= (int)$r['id'] ?>">
            <button class="btn btn-sm ghost" type="submit">✕ বাতিল</button>
          </form>
        <?php else: ?>
          <span class="muted" style="font-size:12px"><?= dt((string)$r['issued_at']) ?></span>
        <?php endif; ?>
      </td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>
<?php endif; ?>

<p class="muted" style="font-size:12.5px;margin-top:14px">
  * অস্থায়ী পাসওয়ার্ড শুধু একবার স্ক্রিনে দেখানো হয় — কপি করে ব্যবহারকারীকে জানান।
  ইস্যু করলে `must_change_password` বসে, ফলে পরের অ্যাপ-লগইনে পাসওয়ার্ড বদলানোর আহ্বান দেখাবে।
  সন্দেহজনক আবেদন বাতিল করুন; ২৪ ঘণ্টায় একই ইমেইলে একাধিক আবেদন জমা হয় না।
</p>
<?php endif; ?>
<?php layout_footer(); ?>
