<?php
/**
 * api/password_reset_request.php — POST {email} → পাসওয়ার্ড-রিসেট আবেদন।
 *
 * SMTP নেই ⇒ ইমেইল-লিংক নয়; অ্যাডমিন প্যানেল থেকে এক-বারের অস্থায়ী
 * পাসওয়ার্ড ইস্যু হয় (`admin/reset_requests.php`)।
 *
 * * অ্যাকাউন্ট আছে/নেই — **একই উত্তর** (user enumeration বন্ধ)।
 * * IP-থ্রোটল: ঘণ্টায় ৫টি (ইমেইল সংরক্ষণ না করে হালকা কাউন্টার-টেবিলে)।
 * * একই ইমেইলে ২৪ ঘণ্টায় একাধিক pending আবেদন জমে না।
 */
require_once __DIR__ . '/config.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') fail('METHOD', 'POST প্রয়োজন', 405);

$b = body();
$email = strtolower(trim((string)($b['email'] ?? '')));
$ip = substr((string)($_SERVER['REMOTE_ADDR'] ?? ''), 0, 45);

if (!filter_var($email, FILTER_VALIDATE_EMAIL) || strlen($email) > 190) {
    fail('EMAIL', 'সঠিক ইমেইল দিন');
}

$sameMsg = 'আবেদন জমা হয়েছে। অনুমোদনের পর অ্যাডমিন আপনাকে অস্থায়ী পাসওয়ার্ড জানাবেন।';

// থ্রোটল-টেবিল না থাকলে (পুরোনো ইনস্টল) — স্পষ্ট 503, চুপচাপ হারানো নয়
try {
    $c = db()->prepare('SELECT COUNT(*) AS n FROM password_reset_attempts
                         WHERE request_ip = ? AND created_at > DATE_SUB(NOW(), INTERVAL 1 HOUR)');
    $c->bind_param('s', $ip);
    $c->execute();
    $n = (int)($c->get_result()->fetch_assoc()['n'] ?? 0);
    $c->close();
} catch (Throwable $e) {
    fail('SCHEMA', 'রিসেট-সেবা এখনো চালু হয়নি — অ্যাডমিনকে মাইগ্রেশন চালাতে বলুন', 503);
}

if ($n >= 5) {
    fail('RATE_LIMIT', 'অনেক আবেদন হয়েছে। কিছুক্ষণ পরে আবার চেষ্টা করুন', 429);
}

$st = db()->prepare('INSERT INTO password_reset_attempts (request_ip) VALUES (?)');
$st->bind_param('s', $ip);
$st->execute();
$st->close();
db()->query('DELETE FROM password_reset_attempts WHERE created_at < DATE_SUB(NOW(), INTERVAL 1 DAY)');

// অ্যাকাউন্ট খোঁজা (নীরবে — উত্তর অভিন্ন)
$st = db()->prepare('SELECT id FROM users WHERE email = ? LIMIT 1');
$st->bind_param('s', $email);
$st->execute();
$u = $st->get_result()->fetch_assoc();
$st->close();

if ($u) {
    $uid = (string)$u['id'];
    $dup = db()->prepare("SELECT id FROM password_reset_requests
                           WHERE email = ? AND status = 'pending'
                             AND created_at > DATE_SUB(NOW(), INTERVAL 1 DAY)
                           LIMIT 1");
    $dup->bind_param('s', $email);
    $dup->execute();
    $exists = $dup->get_result()->fetch_assoc();
    $dup->close();
    if (!$exists) {
        $id = uuid4();
        $ins = db()->prepare('INSERT INTO password_reset_requests
                                (id, user_id, email, request_ip, status)
                              VALUES (?, ?, ?, ?, \'pending\')');
        $ins->bind_param('ssss', $id, $uid, $email, $ip);
        $ins->execute();
        $ins->close();
    }
}

json_out(['ok' => true, 'status' => 'pending', 'message' => $sameMsg]);
