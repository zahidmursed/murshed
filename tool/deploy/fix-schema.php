<?php
/**
 * fix-schema.php — **একবার-চলানো** স্কিমা-ফিক্স (হোস্টিং)।
 * ---------------------------------------------------------------------------
 * সমস্যা: পুরোনো/আংশিক ইমপোর্টে `auth_tokens` টেবিলে device-* কলাম
 * (device_manufacturer, android_version, app_version...) থাকত না। PHP 8.1+-এ
 * অ্যাডমিন পেজের মাঝপথের কোয়েরি ব্যর্থ হয়ে পুরো পেজ কেটে যেত — ফলে
 * "নতুন ইউজার"/"শিক্ষক খুঁজুন" বাটন কাজ করত না (#৯৯)। অ্যাপের লগইনও
 * (INSERT-এ এই কলামগুলো থাকে) ৫০০ দিত।
 *
 * 🔒 নিরাপত্তা:
 *  - কেবল **লগইন-করা অ্যাডমিন** চালাতে পারে।
 *  - শুধু **অনুপস্থিত** কলাম যোগ করে; বিদ্যমান কিছু বদলায় না, ডেটা মুছয় না।
 *  - বারবার চালালেও নিরাপদ (idempotent)। কাজ শেষে **ফাইলটি মুছে ফেলুন**।
 *
 * ব্যবহার: `api/` ফোল্ডারে থাকা এই ফাইল ব্রাউজারে খুলুন (অ্যাডমিনে লগইন করা
 * অবস্থায়) → রিপোর্ট দেখুন → তারপর ফাইলটি ডিলিট করুন।
 */
declare(strict_types=1);

require_once __DIR__ . '/../admin/_guard.php';

header('Content-Type: text/plain; charset=utf-8');

$me = admin_user();
if ($me === null) {
    http_response_code(403);
    echo "আগে অ্যাডমিন প্যানেলে লগইন করুন, তারপর এই পেজ রিফ্রেশ করুন।\n";
    exit;
}

/** টেবিলের কলাম-নাম → টাইপ */
function schema_cols(string $table): array
{
    $out = [];
    $r = db()->query('SHOW COLUMNS FROM `' . $table . '`');
    while ($x = $r->fetch_assoc()) {
        $out[(string)$x['Field']] = (string)$x['Type'];
    }
    return $out;
}

$added = 0;
$failed = 0;

/** @param array<string,string> $need কলাম-নাম → কলাম-সংজ্ঞা */
function schema_ensure(string $table, array $need, int &$added, int &$failed): void
{
    $have = schema_cols($table);
    foreach ($need as $name => $def) {
        if (isset($have[$name])) {
            echo "PASS  {$table}.{$name} আছে ({$have[$name]})\n";
            continue;
        }
        try {
            db()->query('ALTER TABLE `' . $table . '` ADD COLUMN `' . $name . '` ' . $def);
            echo "ADD   {$table}.{$name} → {$def}\n";
            $added++;
        } catch (Throwable $e) {
            echo "FAIL  {$table}.{$name} → " . $e->getMessage() . "\n";
            $failed++;
        }
    }
}

echo "FIX_SCHEMA_START user=" . (string)($me['email'] ?? '') . "\n";

schema_ensure('auth_tokens', [
    'device_id'           => "VARCHAR(190) NOT NULL DEFAULT ''",
    'device_manufacturer' => 'VARCHAR(90) NULL',
    'device_model'        => 'VARCHAR(120) NULL',
    'android_version'     => 'VARCHAR(24) NULL',
    'sdk_int'             => 'INT NULL',
    'app_version'         => 'VARCHAR(40) NULL',
    'abi'                 => 'VARCHAR(40) NULL',
    'last_seen_at'        => 'DATETIME NULL',
], $added, $failed);

schema_ensure('users', [
    'is_suspended' => 'TINYINT(1) NOT NULL DEFAULT 0',
    'username'     => 'VARCHAR(64) NULL',
], $added, $failed);

// ── registration_requests ও registration_attempts টেবিল না থাকলে তৈরি করো ──
// (পুরনো ইনস্টলে schema-hosting.sql থেকে মিস হয়ে থাকলে এখানে auto-create হবে)
$tables_needed = [
    'registration_requests' => "
        CREATE TABLE IF NOT EXISTS `registration_requests` (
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
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    ",
    'registration_attempts' => "
        CREATE TABLE IF NOT EXISTS `registration_attempts` (
          `id`         BIGINT   NOT NULL AUTO_INCREMENT PRIMARY KEY,
          `request_ip` VARCHAR(45) NOT NULL,
          `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
          KEY `idx_reg_attempt_ip` (`request_ip`, `created_at`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    ",
];
foreach ($tables_needed as $tbl => $sql) {
    $exists = db()->query("SHOW TABLES LIKE '$tbl'")->num_rows > 0;
    if ($exists) {
        echo "PASS  $tbl টেবিল আছে\n";
    } else {
        try {
            db()->query($sql);
            echo "CREATE $tbl টেবিল তৈরি হয়েছে ✓\n";
            $added++;
        } catch (Throwable $e) {
            echo "FAIL  $tbl → " . $e->getMessage() . "\n";
            $failed++;
        }
    }
}

echo "ADDED={$added} FAILED={$failed}\n";
if ($failed === 0) {
    echo "FIX_SCHEMA_OK\n";
    echo "এখনই এই ফাইলটি (fix-schema.php) সার্ভার থেকে মুছে ফেলুন।\n";
} else {
    echo "FIX_SCHEMA_FAILURES={$failed}\n";
}
