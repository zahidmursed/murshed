<?php
/**
 * admin/_layout.php — প্যানেলের সাধারণ HTML খোলস (হেডার/নেভ/ফুটার)।
 * প্রতিটি পেজ: `layout_header('শিরোনাম', $user)` … `layout_footer()`।
 */
declare(strict_types=1);

function layout_header(string $title, ?array $user = null): void
{
    $nav = [
        'index.php'     => 'ড্যাশবোর্ড',
        'students.php'  => 'ছাত্র-তালিকা',
        'teachers.php'  => 'শিক্ষক তালিকা',
        'teacher_invite.php' => 'শিক্ষক আমন্ত্রণ',
        'import_results.php' => 'নম্বর এন্ট্রি',
        'attendance.php'     => 'হাজিরা',
        'attendance_report.php' => 'হাজিরা রিপোর্ট',
        'report.php'    => 'রিপোর্ট',
        'sync_log.php'  => 'সিঙ্ক লগ',
        'messages.php' => 'বার্তা লগ',
        'chat_files.php' => 'চ্যাট ফাইল',
        'call.php'      => 'লাইভ কল',
        'chat.php'      => 'লাইভ চ্যাট',
        'docs_browser.php' => 'ডক ফোল্ডার',
        'backup.php'    => 'ব্যাকআপ',
        'users.php'     => 'ইউজার',
        'registrations.php' => 'অ্যাপ আবেদন',
        'change_password.php' => 'পাসওয়ার্ড',
    ];
    $cur = basename((string)($_SERVER['SCRIPT_NAME'] ?? ''));
    ?><!doctype html>
<html lang="bn">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title><?= h($title) ?> · Jamiatussunnah Apps Admin</title>
<link rel="stylesheet" href="style.css">
</head>
<body>
<header class="top">
  <div class="brand">📸 Jamiatussunnah Apps <span>Admin</span></div>
  <nav>
    <?php foreach ($nav as $file => $label): ?>
      <a href="<?= h($file) ?>"<?= $cur === $file ? ' class="on"' : '' ?>><?= h($label) ?></a>
    <?php endforeach; ?>
  </nav>
  <div class="me">
    <?php if ($user): ?>
      <span class="who"><?= h((string)($user['full_name'] ?? '')) ?></span>
      <span class="role"><?= h((string)($user['role'] ?? '')) ?></span>
      <a class="logout" href="logout.php">লগআউট</a>
    <?php endif; ?>
  </div>
</header>
<main>
<?php
    $f = take_flash();
    if ($f !== null && ($f['m'] ?? '') !== '') {
        $cls = ($f['t'] ?? 'ok') === 'err' ? 'flash err' : 'flash ok';
        echo '<div class="' . $cls . '">' . h((string)$f['m']) . '</div>';
    }
    echo '<h1>' . h($title) . '</h1>';
}

function layout_footer(): void
{
    ?>
</main>
<footer class="foot">
  Jamiatussunnah Apps — অফলাইন অ্যাপের সার্ভার-সাইড (XAMPP/MySQL) · এই প্যানেল কেবল <b>admin</b>-এর জন্য
</footer>
</body>
</html>
<?php
}
