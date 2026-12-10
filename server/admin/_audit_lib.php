<?php
/**
 * admin/_audit_lib.php — ছাত্র-তথ্যের অডিট লগ (কে, কখন, কোন ফিল্ড, আগে→পরে)।
 *
 * টেবিল additive (CREATE IF NOT EXISTS), তাই পুরোনো ডেটা/স্কিমা ভাঙে না।
 * কেবল admin-প্যানেলের লেখা এখানে লগ হয়; অ্যাপের সিঙ্ক-আপডেট স্বয়ংক্রিয়
 * (actor ছাড়া) বাদ যায় — অর্থাৎ "কে হাতে বদলাল" সেটাই মূল প্রশ্নের উত্তর।
 */
declare(strict_types=1);

function audit_ensure(): void
{
    static $done = false;
    if ($done) { return; }
    db()->query("CREATE TABLE IF NOT EXISTS student_audit (
        id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
        dakhila VARCHAR(64) NOT NULL,
        action VARCHAR(32) NOT NULL,
        field VARCHAR(64) NULL,
        old_value TEXT NULL,
        new_value TEXT NULL,
        actor_id CHAR(36) NULL,
        actor_name VARCHAR(190) NULL,
        ip VARCHAR(45) NULL,
        created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        KEY idx_sa_dakhila (dakhila, created_at),
        KEY idx_sa_created (created_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci");
    $done = true;
}

/** একটি পরিবর্তন লিখে রাখে। */
function audit_add(string $dakhila, string $action, ?string $field = null,
                   $old = null, $new = null): void
{
    audit_ensure();
    $actor = function_exists('admin_user') ? admin_user() : null;
    $actorId = $actor['id'] ?? null;
    $actorName = $actor['full_name'] ?? null;
    $ip = (string)($_SERVER['REMOTE_ADDR'] ?? '');
    $oldS = $old === null ? null : (string)$old;
    $newS = $new === null ? null : (string)$new;
    $st = db()->prepare('INSERT INTO student_audit
        (dakhila, action, field, old_value, new_value, actor_id, actor_name, ip)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)');
    $st->bind_param('ssssssss', $dakhila, $action, $field, $oldS, $newS, $actorId, $actorName, $ip);
    $st->execute();
    $st->close();
}

/**
 * বাল্ক শ্রেণি-পরিবর্তন: প্রতিটি নির্বাচিত ছাত্রের জন্য একটি লগ-সারি
 * (পুরোনো শ্রেণি/লেভেল → নতুন) — UPDATE-এর **আগে** ডাকতে হবে।
 */
function audit_bulk_class(string $where, array $params, string $types,
                          string $newClass, string $newLevel): void
{
    audit_ensure();
    $actor = admin_user();
    $newVal = $newClass . ($newLevel !== '' ? ' (লেভেল ' . $newLevel . ')' : '');
    $ip = (string)($_SERVER['REMOTE_ADDR'] ?? '');
    $sql = "INSERT INTO student_audit
              (dakhila, action, field, old_value, new_value, actor_id, actor_name, ip)
            SELECT dakhila, 'bulk_class', 'class_name',
                   CONCAT(COALESCE(class_name, ''), ' (', COALESCE(class_level, ''), ')'),
                   ?, ?, ?, ?
              FROM students WHERE $where";
    $all = array_merge([$newVal, (string)($actor['id'] ?? ''), (string)($actor['full_name'] ?? ''), $ip], $params);
    $st = db()->prepare($sql);
    $st->bind_param('ssss' . $types, ...$all);
    $st->execute();
    $st->close();
}
