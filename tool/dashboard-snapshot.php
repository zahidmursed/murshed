<?php
/**
 * tool/dashboard-snapshot.php — আজকের ড্যাশবোর্ড-হিসাব `daily_stats`-এ জমা রাখে
 * (দিন-ভিত্তিক ট্রেন্ড/রেকর্ডের জন্য; additive, idempotent)।
 *
 *   php tool/dashboard-snapshot.php
 *
 * Windows Task Scheduler-এ দিনে একবার (বা প্রতি ঘণ্টায়) চালানো যায় —
 * `dashboard-snapshot.bat` দেখুন।
 */
declare(strict_types=1);

require_once dirname(__DIR__) . '/server/api/config.php';

db()->query("CREATE TABLE IF NOT EXISTS daily_stats (
    stat_date DATE NOT NULL PRIMARY KEY,
    students_total INT NOT NULL DEFAULT 0,
    captured INT NOT NULL DEFAULT 0,
    complete INT NOT NULL DEFAULT 0,
    docs_total INT NOT NULL DEFAULT 0,
    docs_verified INT NOT NULL DEFAULT 0,
    attendance_marked INT NOT NULL DEFAULT 0,
    photos_added INT NOT NULL DEFAULT 0,
    docs_added INT NOT NULL DEFAULT 0,
    updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci");

$s = db()->query("SELECT COUNT(*) total,
        COALESCE(SUM(is_captured=1),0) captured,
        COALESCE(SUM(total_docs>=3),0) complete
    FROM students WHERE deleted_at IS NULL")->fetch_assoc();
$d = db()->query("SELECT COUNT(*) total,
        COALESCE(SUM(is_verified=1),0) verified
    FROM documents WHERE deleted_at IS NULL")->fetch_assoc();
$a = db()->query("SELECT COUNT(*) marked FROM attendance
    WHERE att_date = CURDATE() AND period = ''")->fetch_assoc();
$p = db()->query("SELECT COUNT(DISTINCT dakhila) c FROM documents
    WHERE deleted_at IS NULL AND doc_type = 'PHOTO' AND captured_at >= CURDATE()")->fetch_assoc();
$n = db()->query("SELECT COUNT(*) c FROM documents
    WHERE deleted_at IS NULL AND captured_at >= CURDATE()")->fetch_assoc();

$stmt = db()->prepare("INSERT INTO daily_stats
    (stat_date, students_total, captured, complete, docs_total, docs_verified,
     attendance_marked, photos_added, docs_added)
    VALUES (CURDATE(), ?, ?, ?, ?, ?, ?, ?, ?)
    ON DUPLICATE KEY UPDATE
      students_total = VALUES(students_total), captured = VALUES(captured),
      complete = VALUES(complete), docs_total = VALUES(docs_total),
      docs_verified = VALUES(docs_verified), attendance_marked = VALUES(attendance_marked),
      photos_added = VALUES(photos_added), docs_added = VALUES(docs_added)");
$v = [
    (int)$s['total'], (int)$s['captured'], (int)$s['complete'],
    (int)$d['total'], (int)$d['verified'], (int)$a['marked'],
    (int)$p['c'], (int)$n['c'],
];
$stmt->bind_param('iiiiiiii', ...$v);
$stmt->execute();
$stmt->close();

echo 'SNAPSHOT_OK date=' . date('Y-m-d') . ' students=' . $v[0]
   . ' captured=' . $v[1] . ' docs=' . $v[3] . ' verified=' . $v[4]
   . ' attendance=' . $v[5] . ' photos_today=' . $v[6] . ' docs_today=' . $v[7] . "\n";
