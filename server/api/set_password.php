<?php
/**
 * set_password.php — CLI-only: বিদ্যমান ইউজারের পাসওয়ার্ড বদল/রিসেট (bcrypt)।
 *
 * চালান (XAMPP shell / টার্মিনাল):
 *   php set_password.php zahidbd25@gmail.com "নতুন-পাসওয়ার্ড"
 *
 * কেন দরকার: অ্যাডমিন-প্যানেল ও অ্যাপের সিঙ্ক—দুই জায়গাতেই একই `users` টেবিলের
 * ইমেইল+পাসওয়ার্ড লাগে; পাসওয়ার্ড ভুলে গেলে এটি দিয়েই নতুন সেট করা যায়।
 * ওয়েব থেকে চালানো যায় না (create_user.php-এর মতো CLI-গার্ড)।
 */
if (PHP_SAPI !== 'cli') {
    http_response_code(403);
    exit('শুধু কমান্ড-লাইনে চালান');
}

require_once __DIR__ . '/config.php';

$email = strtolower(trim((string)($argv[1] ?? '')));
$pass  = (string)($argv[2] ?? '');

if ($email === '' || strlen($pass) < 6) {
    fwrite(STDERR, "ব্যবহার: php set_password.php <email> <new-password-6+>\n");
    exit(1);
}

$stmt = db()->prepare('SELECT id, role FROM users WHERE email = ? LIMIT 1');
$stmt->bind_param('s', $email);
$stmt->execute();
$u = $stmt->get_result()->fetch_assoc();
if (!$u) {
    fwrite(STDERR, "ইউজার পাওয়া যায়নি: $email\n");
    exit(1);
}

$hash = password_hash($pass, PASSWORD_DEFAULT);
$up = db()->prepare('UPDATE users SET password_hash = ? WHERE id = ?');
$up->bind_param('ss', $hash, $u['id']);
$up->execute();

// পাসওয়ার্ড বদলালে পুরনো অ্যাপ-টোকেনগুলো আর বৈধ থাকা উচিত নয়
$del = db()->prepare('DELETE FROM auth_tokens WHERE user_id = ?');
$del->bind_param('s', $u['id']);
$del->execute();

echo "✓ পাসওয়ার্ড বদলানো হয়েছে: $email ({$u['role']}) — পুরনো সব অ্যাপ-টোকেন বাতিল হলো\n";
