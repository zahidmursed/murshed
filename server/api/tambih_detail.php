<?php
/**
 * GET tambih_detail.php?id=
 * হেডার: Authorization: Bearer <token>
 * → {ok, warning:{...}, followups[], sms_logs[], audit[]}
 *
 * web admin/tambih_view.php-র বিস্তারিত+অডিটের API রূপ। ustaz শুধু
 * নিজের তৈরি রেকর্ড (স্কোপের মধ্যে) দেখতে পারবে।
 */
require_once __DIR__ . '/_tambih_api.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'GET') {
    fail('METHOD', 'GET প্রয়োজন', 405);
}
$user = tambih_api_user();
$id = (int)($_GET['id'] ?? 0);
if ($id <= 0) {
    fail('ARGS', 'id প্রয়োজন', 400);
}
$w = tambih_api_warning($user, $id);
if ($w === null) {
    fail('NOT_FOUND', 'রেকর্ড পাওয়া যায়নি বা দেখার অনুমতি নেই', 404);
}
$deleted = $w['deleted_at'] !== null;

$followups = [];
$fu = db()->prepare(
    'SELECT id, due_date, status, done_by, done_at, note, created_at
       FROM warning_followups WHERE warning_id = ? ORDER BY id DESC');
$fu->bind_param('i', $id);
$fu->execute();
$fr = $fu->get_result();
while ($x = $fr->fetch_assoc()) { $followups[] = $x; }
$fu->close();

$smsLogs = [];
$sl = db()->prepare(
    'SELECT id, mobile, message, status, provider_response, sent_by, sent_at
       FROM warning_sms_logs WHERE warning_id = ? ORDER BY id DESC');
$sl->bind_param('i', $id);
$sl->execute();
$lr = $sl->get_result();
while ($x = $lr->fetch_assoc()) { $smsLogs[] = $x; }
$sl->close();

$audit = [];
$au = db()->prepare(
    'SELECT a.id, a.action, a.detail, a.ip, a.created_at, u.full_name AS actor_name
       FROM warning_audit_logs a
       LEFT JOIN users u ON u.id = a.actor_id
      WHERE a.warning_id = ? ORDER BY a.id DESC LIMIT 50');
$au->bind_param('i', $id);
$au->execute();
$ar = $au->get_result();
while ($x = $ar->fetch_assoc()) { $audit[] = $x; }
$au->close();

// WhatsApp লিংক/মেসেজ — অ্যাপ same as web view-তে যা দেখায়
$student = [
    'stu_name' => $w['stu_name'], 'class_name' => $w['stu_class_name'],
];
$waMsg = tambih_wa_render($w, $student);
$waLink = $deleted ? '' : tambih_wa_link((string)$w['guardian_mobile'], $waMsg);
$warning = tambih_api_row($w, $user);
$warning['wa_message'] = $waMsg;
$warning['wa_link'] = $waLink;
$warning['can_edit'] = !$deleted
    && tambih_student_in_scope($user,
        $w['class_id'] !== null ? (int)$w['class_id'] : null,
        $w['section_id'] !== null ? (int)$w['section_id'] : null)
    && (tambih_is_admin($user) || (string)$w['created_by'] === (string)$user['id']);

json_out([
    'ok' => true, 'warning' => $warning,
    'followups' => $followups, 'sms_logs' => $smsLogs, 'audit' => $audit,
]);
