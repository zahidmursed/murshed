<?php
/**
 * api/_tambih_api.php — তাম্বীহ API-র শেয়ার্ড বুটস্ট্র্যাপ।
 *
 * api/config.php-র টোকেন-অথেনটিকেশন (require_user) ব্যবহার করে, তারপর
 * admin/_tambih_lib.php-র সব স্কোপ/অনুমতি লজিক (teacher=assigned class,
 * ২৪-ঘণ্টা delete, soft-delete, audit) হুবহু প্রযোজ্য করে — অর্থাৎ অ্যাপ ও
 * ওয়েব-প্যানেলে একই নিয়ম, দুই জায়গায় আলাদা হবে না।
 */
declare(strict_types=1);

require_once __DIR__ . '/config.php';
require_once dirname(__DIR__) . '/admin/_tambih_lib.php';

/** লগইন obligatory + role teacher/admin — নইলে 401/403 JSON fail */
function tambih_api_user(): array
{
    $u = require_user();
    $role = (string)($u['role'] ?? '');
    if ($role !== 'admin' && $role !== 'teacher') {
        fail('FORBIDDEN', 'শুধু শিক্ষক/অ্যাডমিনের জন্য', 403);
    }
    return $u;
}

/**
 * একটি warning রো + স্টুডেন্ট/ক্যাটাগরি/অ্যাকশন/ক্রিয়েটর নামসহ।
 * যা পাবে না (নেই/স্কোপ-বাইরে/ustaz-এর own নয়) → null।
 * mirror: admin/tambih_view.php-র অনুমতি-নিয়ম।
 */
function tambih_api_warning(array $user, int $id): ?array
{
    $st = db()->prepare(
        'SELECT w.*, s.stu_name, s.stu_name_en, s.father_name, s.guardian_mobile,
                s.class_name AS stu_class_name, s.forik_no,
                c.name AS cls_name, sec.name AS sec_name,
                wc.name_bn AS cat_name, wa.name_bn AS act_name, wa.needs_admin AS act_needs_admin,
                u.full_name AS creator_name
           FROM student_warnings w
           JOIN students s ON s.dakhila = w.dakhila
           LEFT JOIN classes c ON c.id = w.class_id
           LEFT JOIN sections sec ON sec.id = w.section_id
           LEFT JOIN warning_categories wc ON wc.id = w.category_id
           LEFT JOIN warning_actions wa ON wa.id = w.action_id
           LEFT JOIN users u ON u.id = w.created_by
          WHERE w.id = ? LIMIT 1');
    $st->bind_param('i', $id);
    $st->execute();
    $row = $st->get_result()->fetch_assoc();
    $st->close();
    if (!$row) {
        return null;
    }
    $inScope = tambih_student_in_scope(
        $user,
        $row['class_id'] !== null ? (int)$row['class_id'] : null,
        $row['section_id'] !== null ? (int)$row['section_id'] : null);
    $isOwner = (string)($row['created_by'] ?? '') === (string)$user['id'];
    if (!$inScope || (!tambih_is_admin($user) && !$isOwner)) {
        return null;
    }
    return $row;
}

/** রো-কে অ্যাপে যাওয়ার নিরাপদ অ্যারে — internal_note সহ (ustaz/admin দেখে)। */
function tambih_api_row(array $w, array $user): array
{
    return [
        'id'               => (int)$w['id'],
        'dakhila'          => (string)$w['dakhila'],
        'student_name'     => (string)($w['stu_name'] ?? ''),
        'father_name'      => (string)($w['father_name'] ?? ''),
        'guardian_mobile'  => (string)($w['guardian_mobile'] ?? ''),
        'class_id'         => $w['class_id'] !== null ? (int)$w['class_id'] : null,
        'section_id'       => $w['section_id'] !== null ? (int)$w['section_id'] : null,
        'class_name'       => trim((string)($w['cls_name'] ?? '') . ' ' . (string)($w['sec_name'] ?? '')),
        'warning_date'     => (string)$w['warning_date'],
        'category_id'      => (int)$w['category_id'],
        'category_name'    => (string)($w['cat_name'] ?? ''),
        'severity'         => (string)$w['severity'],
        'description'      => (string)$w['description'],
        'action_id'        => $w['action_id'] !== null ? (int)$w['action_id'] : null,
        'action_name'      => (string)($w['act_name'] ?? ''),
        'action_needs_admin' => (int)($w['act_needs_admin'] ?? 0),
        'action_details'   => (string)($w['action_details'] ?? ''),
        'internal_note'    => (string)($w['internal_note'] ?? ''),
        'followup_date'    => $w['followup_date'] !== null ? (string)$w['followup_date'] : null,
        'followup_status'  => (string)$w['followup_status'],
        'sms_status'       => (string)$w['sms_status'],
        'wa_status'        => (string)($w['wa_status'] ?? 'none'),
        'teacher_id'       => (string)$w['teacher_id'],
        'created_by'       => (string)$w['created_by'],
        'creator_name'     => (string)($w['creator_name'] ?? ''),
        'created_at'       => (string)$w['created_at'],
        'deleted_at'       => $w['deleted_at'] !== null ? (string)$w['deleted_at'] : null,
        'can_delete'       => tambih_can_delete($user, $w),
    ];
}
