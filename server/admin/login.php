<?php
/**
 * admin/login.php — প্যানেলের লগইন (users টেবিলের ইমেইল + bcrypt পাসওয়ার্ড)।
 * কেবল `role = admin` ঢুকতে পারে; ভুল চেষ্টা IP+ইমেইল ভিত্তিক থ্রোটলে যায়।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';

if (admin_user() !== null) {
    redirect('index.php');
}

$error = '';
$email = '';

if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $email = strtolower(trim((string)($_POST['email'] ?? '')));
    $pass  = (string)($_POST['password'] ?? '');
    $bucket = 'login:' . (string)($_SERVER['REMOTE_ADDR'] ?? '?') . ':' . $email;

    $wait = throttle_blocked($bucket);
    if ($wait > 0) {
        $error = "অনেকবার ভুল হয়েছে — আরও $wait সেকেন্ড পরে চেষ্টা করুন।";
    } elseif ($email === '' || $pass === '') {
        $error = 'ইমেইল ও পাসওয়ার্ড দুটোই দিন।';
    } else {
        $stmt = db()->prepare('SELECT * FROM users WHERE email = ? LIMIT 1');
        $stmt->bind_param('s', $email);
        $stmt->execute();
        $user = $stmt->get_result()->fetch_assoc();

        if ($user && pw_check($user, $pass)) {
            if (($user['role'] ?? '') !== 'admin') {
                $error = 'এই প্যানেল কেবল admin ব্যবহারকারীর জন্য।';
            } else {
                // প্রয়োজনে হ্যাশ বর্তমান নীতিতে (F2: argon2id) আপগ্রেড —
                // pw_check() এটি নিজেই করে; এখানে কেবল পুরনো লেগাসি-শাখা
                if (pw_needs_upgrade((string)$user['password_hash'])) {
                    pw_save((string)$user['id'], $pass);
                }
                throttle_clear($bucket);
                session_regenerate_id(true);   // session fixation প্রতিরোধ
                $_SESSION['uid'] = $user['id'];
                flash('স্বাগতম, ' . (string)$user['full_name']);
                redirect('index.php');
            }
        } else {
            throttle_fail($bucket);
            usleep(400000); // brute-force ধীর (০.৪ সেকেন্ড)
            $error = 'ইমেইল বা পাসওয়ার্ড ভুল।';
        }
    }
}
?>
<!doctype html>
<html lang="bn">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>লগইন · Jamiatussunnah Apps Admin</title>
<link rel="stylesheet" href="style.css">
</head>
<body>
<div class="login-wrap">
  <div class="brand" style="color:#00695c;margin-bottom:6px">📸 Jamiatussunnah Apps <span style="background:#e0efec;color:#00695c">Admin</span></div>
  <p class="muted" style="margin-top:0">সার্ভারের ছাত্র-তালিকা, ডকুমেন্ট ও অগ্রগতি দেখতে অ্যাডমিন হিসেবে লগইন করুন।</p>

  <?php if ($error !== ''): ?>
    <div class="flash err"><?= h($error) ?></div>
  <?php endif; ?>

  <form method="post" autocomplete="on">
    <?= csrf_field() ?>
    <label for="email">ইমেইল</label>
    <input id="email" type="email" name="email" value="<?= h($email) ?>" required autofocus>
    <label for="password">পাসওয়ার্ড</label>
    <span style="display:block;position:relative">
      <input id="password" type="password" name="password" required style="padding-right:58px"
             autocomplete="current-password">
      <button type="button" onclick="var p=this.previousElementSibling;
        p.type=(p.type==='password'?'text':'password');
        this.textContent=(p.type==='password'?'দেখান':'লুকান');"
        style="position:absolute;right:6px;top:50%;transform:translateY(-50%);
               margin:0;padding:3px 8px;font-size:12px;background:#e8efed;border:1px solid #cfdcd8;
               border-radius:6px;width:auto">দেখান</button>
    </span>
    <button type="submit">লগইন</button>
  </form>
  <p class="muted" style="font-size:13px">
    <a href="forgot.php">পাসওয়ার্ড ভুলে গেছেন?</a>
  </p>
</div>
</body>
</html>
