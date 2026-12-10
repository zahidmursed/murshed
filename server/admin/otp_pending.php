<?php
/**
 * admin/otp_pending.php — পেন্ডিং OTP রিসেট তালিকা (admin-only)।
 * ইমেইল auto-send ব্যর্থ/না গেলে admin এখানে OTP দেখে ব্যবহারকারীকে
 * নিজের WhatsApp/কল করে জানায়। OTP ১০ মিনিটে মেয়াদোত্তীর্ণ।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$me = require_admin_panel();

$rows = [];
try {
    $r = db()->query('SELECT id, email, otp_code, expires_at, attempts, request_ip, created_at
                      FROM password_reset_otps
                      WHERE used = 0 AND expires_at > NOW()
                      ORDER BY id DESC LIMIT 50');
    $rows = $r ? $r->fetch_all(MYSQLI_ASSOC) : [];
} catch (Throwable $e) {
    $rows = [];
}
layout_header('OTP রিসেট');
?>
<h1>🔑 পেন্ডিং OTP রিসেট</h1>
<p class="muted">ব্যবহারকারী forgot.php/অ্যাপ থেকে OTP চেয়েছে। ইমেইল না গেলে
  নিচের OTP ব্যবহারকারীকে সরাসরি (WhatsApp/কল) জানিয়ে দিন — ১০ মিনিট মেয়াদ।</p>

<?php if (!$rows): ?>
  <p class="muted">কোনো পেন্ডিং OTP নেই।</p>
<?php else: ?>
<table class="tbl">
  <thead><tr><th>#</th><th>ইমেইল</th><th>OTP</th><th>মেয়াদ শেষ</th><th>চেষ্টা</th><th>IP</th><th>সময়</th></tr></thead>
  <tbody>
  <?php foreach ($rows as $r): ?>
    <tr>
      <td><?= (int)$r['id'] ?></td>
      <td><?= h((string)$r['email']) ?></td>
      <td><b style="font-size:18px;letter-spacing:3px"><?= h((string)$r['otp_code']) ?></b></td>
      <td><?= h(dt((string)$r['expires_at'])) ?></td>
      <td><?= (int)$r['attempts'] ?>/৫</td>
      <td class="muted"><?= h((string)$r['request_ip']) ?></td>
      <td class="muted"><?= h(dt((string)$r['created_at'])) ?></td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>
<?php endif; ?>
<?php layout_footer(); ?>
