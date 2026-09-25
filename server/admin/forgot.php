<?php
/**
 * admin/forgot.php — লগইন-ফর্ম থেকে "পাসওয়ার্ড ভুলে গেছেন?" সাহায্য-পাতা।
 *
 * নীতি: এখানে কোনো অ্যাকাউন্ট-তথ্য যাচাই/প্রকাশ করা হয় না (user enumeration বন্ধ) —
 * শুধু পুনরুদ্ধারের পথগুলো দেখানো হয়। এই সার্ভারে SMTP/ইমেইল নেই, তাই
 * ইমেইল-লিংক-ভিত্তিক রিসেট এখন সাপোর্টেড নয়।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
?>
<!doctype html>
<html lang="bn">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>পাসওয়ার্ড ভুলে গেছেন? · Dakhila Camera Admin</title>
<link rel="stylesheet" href="style.css">
</head>
<body>
<div class="login-wrap" style="max-width:520px">
  <div class="brand" style="color:#00695c;margin-bottom:6px">📸 Dakhila Camera
    <span style="background:#e0efec;color:#00695c">Admin</span></div>
  <h1 style="font-size:19px">পাসওয়ার্ড ভুলে গেছেন?</h1>
  <p class="muted">এই সার্ভারে ইমেইল পাঠানোর ব্যবস্থা (SMTP) নেই, তাই স্বয়ংক্রিয়
    ইমেইল-রিসেট নেই। নিচের যেকোনো একটি পথ ব্যবহার করুন:</p>

  <h2 style="font-size:16px">১) অন্য অ্যাডমিন/অফিস থেকে রিসেট</h2>
  <p class="muted">অন্য কোনো <b>admin</b> অ্যাকাউন্ট দিয়ে প্যানেলে ঢুকে
    <b>ইউজার</b> পেজ থেকে আপনার পাসওয়ার্ড নতুন করে সেট করে দিতে পারেন।</p>

  <h2 style="font-size:16px">২) সার্ভার-কম্পিউটার থেকে (কমান্ড-লাইন)</h2>
  <p class="muted">যে পিসিতে সার্ভার চলে, সেখানে টার্মিনাল খুলে:</p>
  <pre style="background:#f2f6f5;border:1px solid #d8e2df;border-radius:8px;padding:10px;overflow:auto">cd D:\xampp\htdocs\dakhila_camera\api
D:\xampp\php\php.exe set_password.php zahidbd25@gmail.com "নতুন-পাসওয়ার্ড"</pre>
  <p class="muted">এতে পুরনো সব অ্যাপ-টোকেন বাতিল হয় — ফোনে নতুন পাসওয়ার্ড দিয়ে আবার লগইন করতে হবে।</p>

  <h2 style="font-size:16px">৩) নতুন অ্যাডমিন অ্যাকাউন্ট</h2>
  <p class="muted">একেবারে ঢুকতে না পারলে কমান্ড-লাইন থেকে নতুন অ্যাডমিন বানান:</p>
  <pre style="background:#f2f6f5;border:1px solid #d8e2df;border-radius:8px;padding:10px;overflow:auto">D:\xampp\php\php.exe create_user.php you@example.com "আপনার নাম" "পাসওয়ার্ড" admin</pre>

  <p style="margin-top:18px"><a class="btn" href="login.php">← লগইনে ফিরে যান</a></p>
</div>
</body>
</html>
