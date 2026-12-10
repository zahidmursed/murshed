<?php
/**
 * POST tambih_update.php
 * অ্যাকশন অনুযায়ী:
 *  {action:'update', id, date?, category_id, severity, description,
 *   action_id?, action_details?, internal_note?, followup_on?, followup_date?}
 *  {action:'followup', id, st:'done'|'cancelled'}
 *  {action:'wa_shared', id}   — wa.me খোলার পরে 'shared' মার্ক
 * হেডার: Authorization: Bearer <token>
 * → {ok}
 *
 * web admin/tambih_view.php-র POST হ্যান্ডলারের API রূপ — একই অনুমতি
 * (ustaz: scope+owner, non-deleted) ও একই ফিল্ড-যাচাই।
 */
require_once __DIR__ . '/_tambih_api.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    fail('METHOD', 'POST প্রয়োজন', 405);
}
$user = tambih_api_user();
$uid  = (string)$user['id'];
$b = body();
$action = (string)($b['action'] ?? '');
$id = (int)($b['id'] ?? 0);
if ($id <= 0) {
    fail('ARGS', 'id প্রয়োজন', 400);
}
$w = tambih_api_warning($user, $id);
if ($w === null) {
    fail('NOT_FOUND', 'রেকর্ড পাওয়া যায়নি বা অনুমতি নেই', 404);
}
if ($w['deleted_at'] !== null && $action !== 'wa_shared') {
    fail('DELETED', 'মুছে-ফেলা রেকর্ড সম্পাদনা করা যাবে না', 409);
}

// ---- ফলো-আপ সম্পন্ন/বাতিল ----
if ($action === 'followup') {
    $st2 = (string)($b['st'] ?? '');
    if (!in_array($st2, ['done', 'cancelled'], true)) {
        fail('ARGS', 'st=done|cancelled', 400);
    }
    $ust = db()->prepare('UPDATE student_warnings SET followup_status = ? WHERE id = ?');
    $ust->bind_param('si', $st2, $id);
    $ust->execute();
    $ust->close();
    $fuSt = db()->prepare('UPDATE warning_followups SET status = ?, done_by = ?, done_at = NOW()
                    WHERE warning_id = ? AND status = "pending"');
    $fuSt->bind_param('ssi', $st2, $uid, $id);
    $fuSt->execute();
    $fuSt->close();
    tambih_audit($id, 'followup', 'ফলো-আপ: ' . $st2, $uid);
    json_out(['ok' => true]);
}

// ---- WhatsApp শেয়ার মার্ক ----
if ($action === 'wa_shared') {
    $ust = db()->prepare("UPDATE student_warnings SET wa_status = 'shared' WHERE id = ?");
    $ust->bind_param('i', $id);
    $ust->execute();
    $ust->close();
    tambih_audit($id, 'wa_click', 'WhatsApp লিংক খোলা — ' . (string)$w['guardian_mobile'], $uid);
    json_out(['ok' => true]);
}

// ---- সম্পাদনা ----
if ($action === 'update') {
    $date   = trim((string)($b['date'] ?? ''));
    if (!preg_match('/^\d{4}-\d{2}-\d{2}$/', $date)) { $date = (string)$w['warning_date']; }
    $catId  = (int)($b['category_id'] ?? 0);
    $sev    = in_array(($b['severity'] ?? ''), ['light','medium','serious'], true)
              ? (string)$b['severity'] : (string)$w['severity'];
    $desc   = trim((string)($b['description'] ?? ''));
    $actId  = !empty($b['action_id']) ? (int)$b['action_id'] : null;
    $actDet = trim((string)($b['action_details'] ?? ''));
    $intNote= trim((string)($b['internal_note'] ?? ''));
    $fuDate = trim((string)($b['followup_date'] ?? ''));
    $fuOn   = !empty($b['followup_on']);

    $catOk = false;
    foreach (tambih_categories() as $c) { if ((int)$c['id'] === $catId) { $catOk = true; break; } }
    $actOk = true;
    if ($actId !== null) {
        $actOk = false;
        foreach (tambih_actions() as $a) { if ((int)$a['id'] === $actId) { $actOk = true; break; } }
    }
    if (!$catOk || !$actOk || $desc === '') {
        fail('ARGS', 'ধরন/ব্যবস্থা/বিবরণ সঠিক করুন', 400);
    }

    $fuStatus = $fuOn && preg_match('/^\d{4}-\d{2}-\d{2}$/', $fuDate) ? 'pending' : 'none';
    $fuDb = ($fuOn && preg_match('/^\d{4}-\d{2}-\d{2}$/', $fuDate)) ? $fuDate : null;
    $stU = db()->prepare(
        'UPDATE student_warnings SET warning_date=?, category_id=?, severity=?,
                description=?, action_id=?, action_details=?, internal_note=?,
                followup_date=?, followup_status=? WHERE id=?');
    $stU->bind_param('sississssi', $date, $catId, $sev, $desc, $actId, $actDet,
                     $intNote, $fuDb, $fuStatus, $id);
    $stU->execute();
    $stU->close();
    $delF = db()->prepare('DELETE FROM warning_followups WHERE warning_id = ? AND status = "pending"');
    $delF->bind_param('i', $id);
    $delF->execute();
    $delF->close();
    if ($fuDb !== null) {
        $fst = db()->prepare(
            'INSERT INTO warning_followups (warning_id, due_date, status) VALUES (?,?,?)');
        $fst->bind_param('iss', $id, $fuDb, $fuStatus);
        $fst->execute();
        $fst->close();
    }
    tambih_audit($id, 'update', 'তাম্বীহ সম্পাদিত (অ্যাপ)', $uid);
    json_out(['ok' => true]);
}

fail('ARGS', 'অজানা action', 400);
