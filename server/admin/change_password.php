<?php
/**
 * admin/change_password.php — নিজের পাসওয়ার্ড বদল (বর্তমান পাসওয়ার্ড যাচাই সহ)।
 *
 * * পুরনো পাসওয়ার্ড ভুল হলে IP-ভিত্তিক থ্রোটল (৫ ভুল → ৫ মিনিট) + ছোট দেরি
 * * সফল হলে bcrypt হ্যাশ আপডেট + **পুরনো সব অ্যাপ-টোকেন বাতিল**
 *   (ফোনে আবার লগইন করতে হবে); প্যানেলের সেশন অটুট থাকে
 * * নতুন পাসওয়ার্ড কমপক্ষে ৮ অক্ষর, দুইবার একই হতে হবে
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $bucket  = 'chpass:' . (string)($_SERVER['REMOTE_ADDR'] ?? '?');
    $wait    = throttle_blocked($bucket);
    $current = (string)($_POST['current'] ?? '');
    $new     = (string)($_POST['new'] ?? '');
    $confirm = (string)($_POST['confirm'] ?? '');

    if ($wait > 0) {
        flash("অনেকবার ভুল হয়েছে — আরও $wait সেকেন্ড পরে চেষ্টা করুন।", 'err');
    } elseif ($current === '' || $new === '' || $confirm === '') {
        flash('তিনটি ঘরই পূরণ করুন।', 'err');
    } elseif (strlen($new) < 8) {
        flash('নতুন পাসওয়ার্ড কমপক্ষে ৮ অক্ষরের হতে হবে।', 'err');
    } elseif ($new !== $confirm) {
        flash('নতুন পাসওয়ার্ড দুইবার একই দিতে হবে।', 'err');
    } elseif ($new === $current) {
        flash('নতুন পাসওয়ার্ড পুরনোটির মতোই — অন্য কিছু দিন।', 'err');
    } else {
        $st = db()->prepare('SELECT * FROM users WHERE id = ? LIMIT 1');
        $st->bind_param('s', $user['id']);
        $st->execute();
        $row = $st->get_result()->fetch_assoc();

        if (!$row || !pw_check($row, $current)) {
            throttle_fail($bucket);
            usleep(400000); // brute-force ধীর
            flash('বর্তমান পাসওয়ার্ড ভুল।', 'err');
        } else {
            pw_save((string)$user['id'], $new);

            $del = db()->prepare('DELETE FROM auth_tokens WHERE user_id = ?');
            $del->bind_param('s', $user['id']);
            $del->execute();

            throttle_clear($bucket);
            flash('পাসওয়ার্ড বদলানো হয়েছে ✓ — ফোনে নতুন পাসওয়ার্ড দিয়ে আবার লগইন করুন (পুরনো টোকেন বাতিল হলো)');
        }
    }
    redirect('change_password.php');
}

layout_header('পাসওয়ার্ড বদলান', $user);
?>
<?php if (pw_plain_enabled()): ?>
  <div class="flash err" style="background:#fff4e0;color:#8a4b00;border:1px solid #f0d3a0">
    ⚠️ সাধারণ পাসওয়ার্ড মোড চালু — পাসওয়ার্ড <code>password_plain</code> কলামেও সংরক্ষিত হয়
    (অ্যাডমিন প্যানেলে দেখানোর জন্য)। নিরাপদে ফিরতে
    <code>api/config.php</code>-এ <code>PASSWORD_STORAGE = 'hash'</code> করুন।
  </div>
<?php endif; ?>
<form method="post" style="display:flex;flex-direction:column;gap:6px;max-width:430px;
      background:#fff;border:1px solid #d8e2df;border-radius:12px;padding:16px">
  <?= csrf_field() ?>
  <label for="cur"><b>বর্তমান পাসওয়ার্ড</b></label>
  <input id="cur" type="password" name="current" required autocomplete="current-password">
  <label for="new"><b>নতুন পাসওয়ার্ড</b> <span class="muted">(কমপক্ষে ৮ অক্ষর)</span></label>
  <input id="new" type="password" name="new" required minlength="8" autocomplete="new-password">
  <label for="cfm"><b>নতুন পাসওয়ার্ড আবার</b></label>
  <input id="cfm" type="password" name="confirm" required minlength="8" autocomplete="new-password">
  <button type="submit" style="margin-top:12px">পাসওয়ার্ড বদলান</button>
</form>
<p class="muted" style="margin-top:14px">
  বদলানোর পর অ্যাপের পুরনো সব টোকেন বাতিল হয় — ফোনের সিঙ্ক-সেটিংসে নতুন পাসওয়ার্ড দিয়ে আবার লগইন করুন।
  পাসওয়ার্ড ভুলে গেলে কমান্ড-লাইন থেকে: <code>php set_password.php &lt;email&gt; "নতুন-পাসওয়ার্ড"</code>
  অন্য কারও পাসওয়ার্ড বদলাতে বা নতুন ইউজার বানাতে <b>ইউজার</b> পেজ ব্যবহার করুন —
  সেখানে কারো সাধারণ পাসওয়ার্ড দেখা ও সেট করা যায়।

</p>
<?php layout_footer(); ?>
