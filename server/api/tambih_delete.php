<?php
/**
 * POST tambih_delete.php {id, action:'delete'|'restore'}
 * হেডার: Authorization: Bearer <token>
 * → {ok}
 *
 * web admin/tambih.php-র delete/restore-এর API রূপ — ২৪-ঘণ্টা নিয়ম
 * ও ustaz-স্কোপ সার্ভার-সাইডে (tambih_can_delete + scope)।
 * restore শুধু admin।
 */
require_once __DIR__ . '/_tambih_api.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    fail('METHOD', 'POST প্রয়োজন', 405);
}
$user = tambih_api_user();
$uid  = (string)$user['id'];
$b = body();
$action = (string)($b['action'] ?? 'delete');
$id = (int)($b['id'] ?? 0);
if ($id <= 0) {
    fail('ARGS', 'id প্রয়োজন', 400);
}

if ($action === 'restore') {
    if (!tambih_is_admin($user)) {
        fail('FORBIDDEN', 'পুনরুদ্ধার শুধু অ্যাডমিন করতে পারেন', 403);
    }
    $ust = db()->prepare('UPDATE student_warnings SET deleted_at = NULL WHERE id = ?');
    $ust->bind_param('i', $id);
    $ust->execute();
    $ust->close();
    tambih_audit($id, 'restore', 'সফট-ডিলিট বাতিল (অ্যাপ)', $uid);
    json_out(['ok' => true]);
}

if ($action !== 'delete') {
    fail('ARGS', 'action=delete|restore', 400);
}

$st = db()->prepare('SELECT * FROM student_warnings WHERE id = ? AND deleted_at IS NULL');
$st->bind_param('i', $id);
$st->execute();
$row = $st->get_result()->fetch_assoc();
$st->close();
if (!$row) {
    fail('NOT_FOUND', 'রেকর্ড পাওয়া যায়নি', 404);
}
if (!tambih_can_delete($user, $row)) {
    fail('FORBIDDEN', 'মুছে ফেলার অনুমতি নেই — ২৪ ঘণ্টা অতিক্রম করেছে বা অন্য উস্তাযের এন্ট্রি', 403);
}
if (!tambih_is_admin($user)) {
    $inScope = tambih_student_in_scope(
        $user,
        $row['class_id'] !== null ? (int)$row['class_id'] : null,
        $row['section_id'] !== null ? (int)$row['section_id'] : null);
    if (!$inScope) {
        fail('FORBIDDEN', 'এই রেকর্ডটি আপনার স্কোপের বাইরে', 403);
    }
}
$ust = db()->prepare('UPDATE student_warnings SET deleted_at = NOW() WHERE id = ?');
$ust->bind_param('i', $id);
$ust->execute();
$ust->close();
tambih_audit($id, 'delete', 'সফট মুছে ফেলা (অ্যাপ)', $uid);
json_out(['ok' => true]);
