<?php
/** POST {email, username, full_name, password} → pending admin review. */
require_once __DIR__ . '/config.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') fail('METHOD', 'POST প্রয়োজন', 405);

// লাইভ সার্ভারে টেবিল না থাকলে তৈরি করো (পুরনো schema import-এ মিস হতে পারে)
db()->query("CREATE TABLE IF NOT EXISTS `registration_requests` (
  `id`            CHAR(36)      NOT NULL PRIMARY KEY,
  `email`         VARCHAR(190)  NOT NULL,
  `username`      VARCHAR(64)   NOT NULL,
  `full_name`     VARCHAR(190)  NOT NULL,
  `password_hash` VARCHAR(255)  NOT NULL,
  `request_ip`    VARCHAR(45)   NOT NULL DEFAULT '',
  `created_at`    DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY `uq_registration_email`    (`email`),
  UNIQUE KEY `uq_registration_username` (`username`),
  KEY `idx_registration_created`        (`created_at`),
  KEY `idx_registration_ip_created`     (`request_ip`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci");

db()->query("CREATE TABLE IF NOT EXISTS `registration_attempts` (
  `id`         BIGINT      NOT NULL AUTO_INCREMENT PRIMARY KEY,
  `request_ip` VARCHAR(45) NOT NULL,
  `created_at` DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY `idx_reg_attempt_ip` (`request_ip`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci");

$b        = body();
$email    = strtolower(trim((string)($b['email']     ?? '')));
$username = strtolower(trim((string)($b['username']  ?? '')));
$name     = trim((string)($b['full_name'] ?? ''));
$pass     = (string)($b['password'] ?? '');
$ip       = substr((string)($_SERVER['REMOTE_ADDR'] ?? ''), 0, 45);

// প্রতি IP-তে ঘণ্টায় সর্বোচ্চ ১০টি আবেদন-চেষ্টা
$limit = db()->prepare('SELECT COUNT(*) AS n FROM registration_attempts WHERE request_ip = ? AND created_at > DATE_SUB(NOW(), INTERVAL 1 HOUR)');
$limit->bind_param('s', $ip);
$limit->execute();
if ((int)$limit->get_result()->fetch_assoc()['n'] >= 10) fail('RATE_LIMIT', 'অনেক আবেদন হয়েছে। কিছুক্ষণ পরে আবার চেষ্টা করুন', 429);

$attempt = db()->prepare('INSERT INTO registration_attempts (request_ip) VALUES (?)');
$attempt->bind_param('s', $ip);
$attempt->execute();
db()->query('DELETE FROM registration_attempts WHERE created_at < DATE_SUB(NOW(), INTERVAL 1 DAY)');

if (!filter_var($email, FILTER_VALIDATE_EMAIL) || strlen($email) > 190) fail('EMAIL', 'সঠিক ইমেইল দিন');
if (!preg_match('/^[a-zA-Z0-9_.-]{3,64}$/', $username)) fail('USERNAME', 'ইউজারনেম ৩–৬৪ অক্ষরের ইংরেজি অক্ষর, সংখ্যা, _ . - দিয়ে দিন');
if ($name === '' || mb_strlen($name) > 190) fail('NAME', 'আপনার নাম লিখুন');
if (strlen($pass) < 8 || strlen($pass) > 190) fail('PASSWORD', 'পাসওয়ার্ড ৮–১৯০ অক্ষরের হতে হবে');

$st = db()->prepare('SELECT id FROM users WHERE email = ? OR username = ? LIMIT 1');
$st->bind_param('ss', $email, $username);
$st->execute();
if ($st->get_result()->fetch_assoc()) fail('TAKEN', 'এই ইমেইল বা ইউজারনেমে অ্যাকাউন্ট আছে');

$st = db()->prepare('SELECT id FROM registration_requests WHERE email = ? OR username = ? LIMIT 1');
$st->bind_param('ss', $email, $username);
$st->execute();
if ($st->get_result()->fetch_assoc()) fail('PENDING', 'এই ইমেইল বা ইউজারনেমের আবেদন যাচাইাধীন আছে');

$hash = password_hash($pass, pw_algo(), pw_algo_options());
if ($hash === false || $hash === null || $hash === '') {
    $hash = password_hash($pass, PASSWORD_BCRYPT);
}
$id = uuid4();
$st = db()->prepare('INSERT INTO registration_requests (id,email,username,full_name,password_hash,request_ip) VALUES (?,?,?,?,?,?)');
$st->bind_param('ssssss', $id, $email, $username, $name, $hash, $ip);
$st->execute();
json_out(['ok' => true, 'status' => 'pending', 'message' => 'আবেদন জমা হয়েছে। অ্যাডমিন যাচাই করে অনুমোদন দিলে লগইন করতে পারবেন।']);
