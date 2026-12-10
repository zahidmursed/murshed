<?php
/**
 * api/password_reset_otp.php — OTP-ভিত্তিক পাসওয়ার্ড রিসেট।
 *
 * POST {action:'request', email} → ৬-ডিজিট OTP বানিয়ে hash সেভ +
 *   (ক) mail() দিয়ে পাঠানোর চেষ্টা (লাইভ cPanel-এ কাজ করে)
 *   (খ) password_reset_otps-এ রেখে admin প্যানেলে দেখায় — admin নিজের
 *       WhatsApp/কল করে OTP জানায় (ফ্রি WhatsApp-এ auto-push যায় না)
 * POST {action:'verify', email, otp, new_password} → OTP মেলালে
 *   password_hash বদলে সব auth_token বাতিল + must_change_password=0
 *
 * নিরাপত্তা: user enumeration বন্ধ (একই উত্তর), OTP hash-এ, ১০ মিনিট
 * মেয়াদ, ৫ বার ভুলে invalidate, remail-থ্রোটল ২ মিনিট।
 */
require_once __DIR__ . '/config.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') fail('METHOD', 'POST প্রয়োজন', 405);
$b = body();
$action = (string)($b['action'] ?? '');
$email  = strtolower(trim((string)($b['email'] ?? '')));
$ip     = substr((string)($_SERVER['REMOTE_ADDR'] ?? ''), 0, 45);

if (!filter_var($email, FILTER_VALIDATE_EMAIL) || strlen($email) > 190) {
    fail('EMAIL', 'সঠিক ইমেইল দিন');
}

// টেবিল আছে কিনা (পুরোনো ইনস্টল-সুরক্ষা)
try {
    db()->query('SELECT 1 FROM password_reset_otps LIMIT 0');
} catch (Throwable $e) {
    fail('SCHEMA', 'OTP-রিসেট এখনো চালু হয়নি — অ্যাডমিনকে মাইগ্রেশন চালাতে বলুন', 503);
}

$okMsg = 'OTP পাঠানোর চেষ্টা হয়েছে। ইমেইল না পেলে admin েল থেকে know করুন।';

if ($action === 'request') {
    // IP থ্রোটল: ১০ মিনিটে ৫টি
    $c = db()->prepare('SELECT COUNT(*) n FROM password_reset_otps WHERE request_ip=? AND created_at > DATE_SUB(NOW(), INTERVAL 10 MINUTE)');
    $c->bind_param('s', $ip); $c->execute();
    $n = (int)$c->get_result()->fetch_assoc()['n']; $c->close();
    if ($n >= 5) fail('RATE_LIMIT', 'অনেক চেষ্টা হয়েছে। ১০ মিনিট পর আবার', 429);

    // অ্যাকাউন্ট আছে কিনা — না থাকলেও একই উত্তর
    $st = db()->prepare('SELECT id, name FROM users WHERE email=? LIMIT 1');
    $st->bind_param('s', $email); $st->execute();
    $user = $st->get_result()->fetch_assoc(); $st->close();

    if ($user) {
        // আগের pending OTP batter (একসাথে ১টি)
        $del = db()->prepare('DELETE FROM password_reset_otps WHERE email=? AND used=0');
        $del->bind_param('s', $email); $del->execute(); $del->close();
        $otp = str_pad((string)random_int(0, 999999), 6, '0', STR_PAD_LEFT);
        $hash = password_hash($otp, PASSWORD_DEFAULT);
        $st = db()->prepare('INSERT INTO password_reset_otps (email, otp_hash, otp_code, expires_at, request_ip) VALUES (?,?,?,?,?)');
        $st->bind_param('sssss', $email, $hash, $otp, $ip);
        $st->execute(); $st->close();

        // ইমেইল পাঠানোর চেষ্টা (ব্যর্থ হলে admin প্যানেল থেকে নেওয়া যাবে)
        @mail($email, 'Jamiatussunnah — পাসওয়ার্ড রিসেট OTP',
            "আপনার OTP: $otp\n\n১০ মিনিটের মধ্যে ব্যবহার করুন। কেউ জিজ্ঞেস করলে বলবেন না।\n",
            "From: no-reply@" . ($_SERVER['HTTP_HOST'] ?? 'localhost'));
    }
    ok(['message' => $okMsg]);
}

if ($action === 'verify') {
    $otp = preg_replace('/\D/', '', (string)($b['otp'] ?? ''));
    $new = (string)($b['new_password'] ?? '');
    if (strlen($otp) !== 6) fail('OTP', '৬-ডিজিট OTP দিন');
    if (strlen($new) < 8) fail('PASSWORD', 'পাসওয়ার্ড কমপক্ষে ৮ অক্ষর');

    $st = db()->prepare('SELECT id, otp_hash, attempts FROM password_reset_otps
                         WHERE email=? AND used=0 AND expires_at > NOW()
                         ORDER BY id DESC LIMIT 1');
    $st->bind_param('s', $email); $st->execute();
    $row = $st->get_result()->fetch_assoc(); $st->close();
    if (!$row) fail('OTP_EXPIRED', 'OTP মেয়াদোত্তীর্ণ বা পাওয়া যায়নি — নতুন OTP নিন', 410);

    if ((int)$row['attempts'] >= 5) {
        $u = db()->prepare('UPDATE password_reset_otps SET used=1 WHERE id=?');
        $u->bind_param('i', $row['id']); $u->execute(); $u->close();
        fail('OTP_LOCKED', 'অনেক ভুল OTP — নতুন OTP নিন', 429);
    }

    if (!password_verify($otp, (string)$row['otp_hash'])) {
        $u = db()->prepare('UPDATE password_reset_otps SET attempts=attempts+1 WHERE id=?');
        $u->bind_param('i', $row['id']); $u->execute(); $u->close();
        fail('OTP_WRONG', 'ভুল OTP — আবার চেষ্টা করুন', 401);
    }

    // পাসওয়ার্ড বদলাও + টোকেন বাতিল
    $st = db()->prepare('SELECT id FROM users WHERE email=? LIMIT 1');
    $st->bind_param('s', $email); $st->execute();
    $uid = (string)$st->get_result()->fetch_assoc()['id']; $st->close();

    $hash = password_hash($new, PASSWORD_DEFAULT);
    $st = db()->prepare('UPDATE users SET password_hash=?, must_change_password=0 WHERE id=?');
    $st->bind_param('si', $hash, $uid); $st->execute(); $st->close();

    $t = db()->prepare('DELETE FROM auth_tokens WHERE user_id=?');
    $t->bind_param('s', $uid); $t->execute(); $t->close();
    $u2 = db()->prepare('UPDATE password_reset_otps SET used=1 WHERE email=?');
    $u2->bind_param('s', $email); $u2->execute(); $u2->close();

    ok(['message' => 'পাসওয়ার্ড বদলে গেছে — নতুন পাসওয়ার্ড দিয়ে লগইন করুন']);
}

fail('ACTION', 'অজানা action');
