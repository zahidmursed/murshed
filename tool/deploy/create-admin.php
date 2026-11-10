<?php
/**
 * create-admin.php — **একবার-ব্যবহারযোগ্য** প্রথম-অ্যাডমিন সেটআপ (হোস্টিং)।
 * ---------------------------------------------------------------------------
 * নতুন ডাটাবেজে কোনো অ্যাডমিন নেই, অথচ রেজিস্ট্রেশন অনুমোদন করতে অ্যাডমিন
 * লাগে — এই চক্র ভাঙতেই এই স্ক্রিপ্ট। BDIX Business-এ SSH নেই, তাই ব্রাউজারে
 * একবার চালিয়ে প্রথম অ্যাডমিন বানানো হয়।
 *
 * 🔒 নিরাপত্তা:
 *  - ডাটাবেজে **আগে থেকে কোনো অ্যাডমিন থাকলে এটি কাজ করে না** (শুধু প্রথমবার)।
 *  - কাজ শেষে ফাইলটি **সার্ভার থেকে মুছে ফেলুন** — এটি আর রাখা নিরাপদ নয়।
 *
 * ব্যবহার: `api/` ফোল্ডারে আপলোড করুন → ব্রাউজারে
 * `https://jamiatussunnah.charkamlapurmadrasa.com/Jamiatussunnah_apps/api/create-admin.php`
 * খুলুন → ফর্ম পূরণ করুন → সফল হলে ফাইলটি ডিলিট করুন।
 */
require_once __DIR__ . '/config.php';

$err = '';
$done = false;

// আগে থেকে অ্যাডমিন আছে কি না — থাকলে আর কাজ করে না
$hasAdmin = (int)db()->query("SELECT COUNT(*) c FROM users WHERE role = 'admin'")->fetch_assoc()['c'];

if ($hasAdmin > 0) {
    http_response_code(403);
    echo '<!doctype html><meta charset="utf-8"><body style="font-family:sans-serif;max-width:640px;margin:40px auto">'
        . '<h2>ইতিমধ্যে অ্যাডমিন আছে</h2>'
        . '<p>ডাটাবেজে আগে থেকেই অ্যাডমিন অ্যাকাউন্ট আছে — এই স্ক্রিপ্ট আর কাজ করবে না। '
        . 'এটি এখনই সার্ভার থেকে <strong>মুছে ফেলুন</strong>।</p></body>';
    exit;
}

if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    $email = strtolower(trim((string)($_POST['email'] ?? '')));
    $name  = trim((string)($_POST['full_name'] ?? ''));
    $pass  = (string)($_POST['password'] ?? '');
    if (!filter_var($email, FILTER_VALIDATE_EMAIL) || strlen($email) > 190) {
        $err = 'সঠিক ইমেইল দিন।';
    } elseif ($name === '' || mb_strlen($name) > 190) {
        $err = 'আপনার নাম লিখুন।';
    } elseif (strlen($pass) < 8 || strlen($pass) > 190) {
        $err = 'পাসওয়ার্ড ৮–১৯০ অক্ষরের হতে হবে।';
    } else {
        $hash = password_hash($pass, pw_algo(), pw_algo_options());
        $id = uuid4();
        $st = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                             VALUES (?, ?, ?, \'admin\', ?, NOW())');
        $st->bind_param('ssss', $id, $email, $name, $hash);
        $st->execute();
        $done = true;
    }
}
?>
<!doctype html>
<html lang="bn"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>প্রথম অ্যাডমিন সেটআপ</title>
<style>
 body{font-family:sans-serif;max-width:560px;margin:40px auto;padding:0 16px;line-height:1.6}
 input{width:100%;padding:10px;margin:6px 0 14px;box-sizing:border-box}
 button{padding:10px 22px;font-size:16px;cursor:pointer}
 .warn{background:#fff3cd;border:1px solid #ffe69c;padding:12px;border-radius:6px}
 .ok{background:#d1e7dd;border:1px solid #a3cfbb;padding:12px;border-radius:6px}
 .err{background:#f8d7da;border:1px solid #f1aeb5;padding:12px;border-radius:6px}
</style></head><body>
<h2>প্রথম অ্যাডমিন অ্যাকাউন্ট</h2>
<?php if ($done): ?>
  <div class="ok"><strong>সফল!</strong> অ্যাডমিন অ্যাকাউন্ট তৈরি হয়েছে। এখন অ্যাডমিন প্যানেলে
  লগইন করুন।</div>
  <p class="warn">⚠️ <strong>এখনই এই ফাইলটি (create-admin.php) সার্ভার থেকে মুছে ফেলুন।</strong>
  এটি আর রাখা নিরাপদ নয়।</p>
<?php else: ?>
  <p class="warn">এই স্ক্রিপ্ট শুধু <strong>প্রথম</strong> অ্যাডমিন বানায়। তৈরি হলে ফাইলটি মুছে ফেলুন।</p>
  <?php if ($err !== ''): ?><div class="err"><?= htmlspecialchars($err, ENT_QUOTES, 'UTF-8') ?></div><?php endif; ?>
  <form method="post">
    <label>ইমেইল (লগইন আইডি)</label>
    <input type="email" name="email" required maxlength="190">
    <label>পূর্ণ নাম</label>
    <input type="text" name="full_name" required maxlength="190">
    <label>পাসওয়ার্ড (কমপক্ষে ৮ অক্ষর)</label>
    <input type="password" name="password" required minlength="8" maxlength="190">
    <button type="submit">অ্যাডমিন তৈরি করুন</button>
  </form>
<?php endif; ?>
</body></html>