<?php
/**
 * admin/login.php — প্যানেলের লগইন (users টেবিলের ইমেইল + bcrypt পাসওয়ার্ড)।
 * কেবল `role = admin` ঢুকতে পারে; ভুল চেষ্টা IP+ইমেইল ভিত্তিক থ্রোটলে যায়।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';

if (admin_user() !== null) {
    $r = admin_user();
    redirect(($r['role'] ?? '') === 'teacher' ? 'tambih.php' : 'index.php');
}

$error = '';
$email = '';

// ৮ ঘণ্টা নিষ্ক্রিয়তায় সেশন শেষ হলে একবার বার্তা
if (!empty($_SESSION['idle_expired'])) {
    unset($_SESSION['idle_expired']);
    $error = '৮ ঘণ্টা নিষ্ক্রিয় থাকায় সেশন শেষ হয়েছে — আবার লগইন করুন।';
}

if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    $email = strtolower(trim((string)($_POST['email'] ?? '')));
    $pass  = (string)($_POST['password'] ?? '');

    $sent = (string)($_POST['csrf'] ?? '');
    $have = (string)($_SESSION['csrf'] ?? '');
    if ($have === '' || $sent === '' || !hash_equals($have, $sent)) {
        // ফ্রেশ CSRF টোকেন দিই যাতে ব্যবহারকারীকে ব্ল্যাঙ্ক এরর পেজে না ফেলে ফর্মেই পুনরায় চেষ্টা করার সুযোগ দেওয়া হয়
        $_SESSION['csrf'] = bin2hex(random_bytes(32));
        $error = 'নিরাপত্তা সেশনের মেয়াদ শেষ হয়েছে (CSRF)। নতুন টোকেন তৈরি হয়েছে, অনুগ্রহ করে আবার পাসওয়ার্ড লিখে লগইন করুন।';
    } else {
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
                $role = (string)($user['role'] ?? '');
                if ($role !== 'admin' && $role !== 'teacher') {
                    $error = 'এই প্যানেল কেবল admin/শিক্ষক ব্যবহারকারীর জন্য।';
                } elseif (!empty($user['archived_at'])) {
                    $error = 'এই অ্যাকাউন্টটি আর্কাইভ করা হয়েছে।';
                } elseif ((int)($user['is_suspended'] ?? 0) === 1) {
                    $reason = trim((string)($user['suspend_reason'] ?? ''));
                    $error = 'অ্যাকাউন্টটি স্থগিত।' . ($reason !== '' ? " কারণ: $reason" : '');
                } else {
                    // প্রয়োজনে হ্যাশ বর্তমান নীতিতে (F2: argon2id) আপগ্রেড —
                    // pw_check() এটি নিজেই করে; এখানে কেবল পুরনো লেগাসি-শাখা
                    if (pw_needs_upgrade((string)$user['password_hash'])) {
                        pw_save((string)$user['id'], $pass);
                    }
                    throttle_clear($bucket);
                    session_regenerate_id(true);   // session fixation প্রতিরোধ
                    $_SESSION['uid'] = $user['id'];
                    $_SESSION['last_activity'] = time();
                    // শেষ-লগইন + অডিট (পুরোনো স্কিমায় ব্যর্থ হলেও লগইন চলবে)
                    $ip = substr((string)($_SERVER['REMOTE_ADDR'] ?? ''), 0, 45);
                    try {
                        $st = db()->prepare('UPDATE users SET last_login_at = NOW(), last_login_ip = ? WHERE id = ?');
                        $st->bind_param('ss', $ip, $user['id']);
                        $st->execute();
                        $st->close();
                    } catch (Throwable $e) {
                        // মাইগ্রেশনের আগে কলাম নেই
                    }
                    user_audit_log((string)$user['id'], (string)$user['id'], 'login', 'admin panel', $ip);
                    flash('স্বাগতম, ' . (string)$user['full_name']);
                    redirect($role === 'teacher' ? 'tambih.php' : 'index.php');
                }
            } else {
                throttle_fail($bucket);
                usleep(400000); // brute-force ধীর (০.৪ সেকেন্ড)
                $error = 'ইমেইল বা পাসওয়ার্ড ভুল।';
            }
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
