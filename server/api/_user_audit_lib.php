<?php
/**
 * api/_user_audit_lib.php — ইউজার/প্রোফাইল অ্যাকশনের অডিট-লগ (২০২৬-১১-১৮)।
 *
 * নীতি (`student_audit`-এর মতোই): লগ-ব্যর্থতা মূল কাজ আটকাবে না — `user_audit`
 * টেবিল না থাকলে (পুরোনো ইনস্টল) নীরবে এড়িয়ে যাবে; মাইগ্রেশন চালালে চালু হবে।
 *
 * ব্যবহার:
 *   user_audit_log($actorId, $targetId, 'role', 'teacher → admin', $ip);
 * `$actorId = null` মানে সিস্টেম/অজানা; `$ip` না দিলে REMOTE_ADDR।
 */
declare(strict_types=1);

const USER_AUDIT_ACTIONS = [
    'create', 'approve', 'reject', 'password_set', 'password_self',
    'role', 'suspend', 'unsuspend', 'profile', 'archive', 'restore',
    'session_revoke', 'login', 'login_fail', 'logout', 'reset_issue',
];

function user_audit_log(?string $actorId, ?string $targetId, string $action,
                        string $detail = '', ?string $ip = null): void
{
    if (!in_array($action, USER_AUDIT_ACTIONS, true)) {
        return; // অজানা অ্যাকশন চুপচাপ বাদ — ভুল বানান টেবিল-এরর দেবে না
    }
    $detail = mb_substr(trim($detail), 0, 255, 'UTF-8');
    $ip = $ip !== null && $ip !== ''
        ? substr($ip, 0, 45)
        : substr((string)($_SERVER['REMOTE_ADDR'] ?? ''), 0, 45);
    try {
        $st = db()->prepare(
            'INSERT INTO user_audit (actor_id, target_id, action, detail, ip)
             VALUES (?, ?, ?, ?, ?)');
        $st->bind_param('sssss', $actorId, $targetId, $action, $detail, $ip);
        $st->execute();
        $st->close();
    } catch (Throwable $e) {
        // পুরোনো স্কিমা/লগ-ত্রুটি — কাজ চলবে
    }
}
