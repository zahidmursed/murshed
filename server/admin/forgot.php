<?php
/**
 * admin/forgot.php — পাসওয়ার্ড রিসেট: OTP (ইমেইল/অ্যাডমিন-সাহায্যে)
 * + পুরনো：admin-ইস্যুড অস্থায়ী পাসওয়ার্ড ফ্লো লিংক।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
$msg = '';
$err = '';
$step = 'request'; // request | verify
$email = '';

// api/ sibling of admin/ — পাথ হার্ডকোড নয়
$scheme = (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off') ? 'https' : 'http';
$base = $scheme . '://' . ($_SERVER['HTTP_HOST'] ?? 'localhost');
$apiUrl = $base . rtrim(str_replace('\\', '/', dirname($_SERVER['SCRIPT_NAME'])), '/') . '/../api/password_reset_otp.php';

function otp_call(string $url, array $payload): ?array {
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => json_encode($payload),
        CURLOPT_HTTPHEADER => ['Content-Type: application/json'],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT => 15,
    ]);
    $res = curl_exec($ch);
    curl_close($ch);
    $j = $res ? json_decode((string)$res, true) : null;
    return is_array($j) ? $j : null;
}

if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    $act = (string)($_POST['act'] ?? 'request');
    $email = strtolower(trim((string)($_POST['email'] ?? '')));
    if ($act === 'request') {
        $j = otp_call($apiUrl, ['action' => 'request', 'email' => $email]);
        if (is_array($j) && !empty($j['ok'])) {
            $msg = (string)($j['message'] ?? 'OTP পাঠানোর চেষ্টা হয়েছে।');
            $step = 'verify';
        } else {
            $err = (string)($j['message'] ?? $j['error'] ?? 'OTP পাঠানো যায়নি — আবার চেষ্টা করুন');
        }
    } else { // verify
        $j = otp_call($apiUrl, [
            'action' => 'verify',
            'email' => $email,
            'otp' => (string)($_POST['otp'] ?? ''),
            'new_password' => (string)($_POST['new_password'] ?? ''),
        ]);
        if (is_array($j) && !empty($j['ok'])) {
            $msg = (string)($j['message'] ?? 'পাসওয়ার্ড বদলে গেছে');
            $step = 'done';
        } else {
            $err = (string)($j['message'] ?? $j['error'] ?? 'রিসেট ব্যর্থ');
            $step = 'verify';
        }
    }
}
?>
<!doctype html>
<html lang="bn">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>পাসওয়ার্ড রিসেট · Jamiatussunnah Apps Admin</title>
<link rel="stylesheet" href="style.css">
</head>
<body>
<div class="login-wrap" style="max-width:520px">
  <div class="brand" style="color:#00695c;margin-bottom:6px">📸 Jamiatussunnah Apps
    <span style="background:#e0efec;color:#00695c">Admin</span></div>
  <h1 style="font-size:19px">পাসওয়ার্ড রিসেট (OTP)</h1>

  <?php if ($msg): ?><p style="color:#2e7d32;background:#e8f5e9;padding:10px;border-radius:8px"><?= h($msg) ?></p><?php endif; ?>
  <?php if ($err): ?><p style="color:#c62828;background:#ffebee;padding:10px;border-radius:8px"><?= h($err) ?></p><?php endif; ?>

  <?php if ($step === 'done'): ?>
    <p><a class="btn" href="login.php">← লগইনে যান</a></p>
  <?php elseif ($step === 'verify'): ?>
    <p class="muted">ইমেইলটি চেক করুন — ৬-ডিজিট OTP পাঠানো হয়েছে (১০ মিনিট মেয়াদ)।
      ইমেইল না পেলে admin প্যানেল থেকে ওটা নিতে পারেন।</p>
    <form method="post">
      <input type="hidden" name="act" value="verify">
      <input type="hidden" name="email" value="<?= h($email) ?>">
      <label>OTP (৬ সংখ্যা)</label>
      <input name="otp" required inputmode="numeric" maxlength="6" pattern="[0-9]{6}" placeholder="••••••" style="letter-spacing:4px;text-align:center;font-size:20px">
      <label>নতুন পাসওয়ার্ড (কমপক্ষে ৮ অক্ষর)</label>
      <input type="password" name="new_password" required minlength="8">
      <button class="btn" type="submit" style="width:100%;margin-top:10px">পাসওয়ার্ড বদলান</button>
    </form>
    <p style="margin-top:14px"><a href="forgot.php">← নতুন OTP নিন</a></p>
  <?php else: ?>
    <p class="muted">আপনার অ্যাকাউন্টের ইমেইল দিন — OTP পাঠানো হবে।</p>
    <form method="post">
      <input type="hidden" name="act" value="request">
      <label>ইমেইল</label>
      <input type="email" name="email" required value="<?= h($email) ?>" placeholder="you@example.com">
      <button class="btn" type="submit" style="width:100%;margin-top:10px">OTP পাঠান</button>
    </form>
  <?php endif; ?>

  <hr style="margin:18px 0;border:none;border-top:1px solid #e0e0e0">
  <p class="muted" style="font-size:13px">ইমেইল না পেলে: অ্যাপ থেকে রিসেট-আবেদন করুন —
    admin প্যানেলের <b>রিসেট আবেদন</b> পেজ থেকে অস্থায়ী পাসওয়ার্ড ইস্যু করা হয়।</p>
  <p><a href="login.php">← লগইনে ফিরে যান</a></p>
</div>
</body>
</html>
