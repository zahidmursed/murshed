<?php
/**
 * POST tambih_save.php
 * {date?, dakhila, category_id, severity, description, action_id?,
 *  action_details?, internal_note?, followup_on?, followup_date?,
 *  send_sms?}
 * হেডার: Authorization: Bearer <token>
 * → {ok, id, wa_link, wa_message, sms_sent}
 *
 * web admin/tambih_new.php-র সেভ-লজিকের API রূপ — একই যাচাই
 * (ছাত্র-স্কোপ, ক্যাটাগরি/মাত্রা/ব্যবস্থা, বর্ণনা, followup, SMS-ডুপ্লিকেট রোধ)।
 * WhatsApp-এ API দিয়ে পাঠানো যায় না (wa.me ম্যানুয়াল) — তাই রেসপন্সে
 * wa_link ফেরত দেয়, অ্যাপ সেটা url_launcher দিয়ে খুলবে।
 */
require_once __DIR__ . '/_tambih_api.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    fail('METHOD', 'POST প্রয়োজন', 405);
}
$user = tambih_api_user();
$uid  = (string)$user['id'];
$b = body();

$date   = trim((string)($b['date'] ?? ''));
if (!preg_match('/^\d{4}-\d{2}-\d{2}$/', $date)) { $date = date('Y-m-d'); }
$dk     = trim((string)($b['dakhila'] ?? ''));
$catId  = (int)($b['category_id'] ?? 0);
$sev    = (string)($b['severity'] ?? 'light');
$desc   = trim((string)($b['description'] ?? ''));
$actId  = !empty($b['action_id']) ? (int)$b['action_id'] : null;
$actDet = trim((string)($b['action_details'] ?? ''));
$intNote= trim((string)($b['internal_note'] ?? ''));
$fuDate = trim((string)($b['followup_date'] ?? ''));
$fuOn   = !empty($b['followup_on']);
$sendSms= !empty($b['send_sms']);

$sevOk = in_array($sev, ['light', 'medium', 'serious'], true);
$catOk = false;
foreach (tambih_categories() as $c) {
    if ((int)$c['id'] === $catId) { $catOk = true; break; }
}
$actOk = true;
if ($actId !== null) {
    $actOk = false;
    foreach (tambih_actions() as $a) {
        if ((int)$a['id'] === $actId) { $actOk = true; break; }
    }
}

$student = $dk !== '' ? tambih_student_get($user, $dk) : null;
if ($student === null) {
    fail('NOT_FOUND', 'ছাত্র পাওয়া যায়নি বা আপনার স্কোপের বাইরে', 404);
}
if (!$catOk || !$sevOk || !$actOk || mb_strlen($desc) < 3) {
    fail('ARGS', 'ধরন, মাত্রা, ব্যবস্থা ও বর্ণনা (কমপক্ষে ৩ অক্ষর) সঠিক করুন', 400);
}

$clsId = $student['class_id'] !== null ? (int)$student['class_id'] : null;
$secId = $student['section_id'] !== null ? (int)$student['section_id'] : null;

$fuStatus = $fuOn && preg_match('/^\d{4}-\d{2}-\d{2}$/', $fuDate) ? 'pending' : 'none';
$fuDateDb = ($fuOn && preg_match('/^\d{4}-\d{2}-\d{2}$/', $fuDate)) ? $fuDate : null;

$st = db()->prepare(
    'INSERT INTO student_warnings
       (dakhila, class_id, section_id, teacher_id, warning_date,
        category_id, severity, description, action_id, action_details,
        internal_note, followup_date, followup_status, sms_status, created_by)
     VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)');
$teacherId = $uid;
$smsStatus = $sendSms ? 'pending' : 'none';
$st->bind_param('siissississssss',
    $dk, $clsId, $secId, $teacherId, $date,
    $catId, $sev, $desc, $actId, $actDet,
    $intNote, $fuDateDb, $fuStatus, $smsStatus, $uid);
$st->execute();
$newId = (int)db()->insert_id;
$st->close();

tambih_audit($newId, 'create',
    'ছাত্র ' . $dk . ' · ' . tambih_category_name($catId), $uid);

if ($fuDateDb !== null) {
    $fst = db()->prepare(
        'INSERT INTO warning_followups (warning_id, due_date, status) VALUES (?,?,?)');
    $fst->bind_param('iss', $newId, $fuDateDb, $fuStatus);
    $fst->execute();
    $fst->close();
}

$smsSent = false;
$smsMsg = '';
if ($sendSms) {
    $mobile = preg_replace('/\D+/', '', (string)($student['guardian_mobile'] ?? ''));
    if ($mobile !== '') {
        $chk = db()->prepare(
            "SELECT COUNT(*) c FROM warning_sms_logs
              WHERE warning_id = ? AND status = 'sent'");
        $chk->bind_param('i', $newId);
        $chk->execute();
        $already = (int)$chk->get_result()->fetch_assoc()['c'];
        $chk->close();
        if ($already === 0) {
            $warnRow = [
                'class_id' => $clsId, 'section_id' => $secId,
                'category_id' => $catId, 'action_id' => $actId,
                'warning_date' => $date,
            ];
            $smsMsg = tambih_sms_render($warnRow, $student);
            $res = tambih_sms_send($mobile, $smsMsg);
            $logSt = db()->prepare(
                'INSERT INTO warning_sms_logs
                   (warning_id, dakhila, mobile, message, provider_response, status, sent_by)
                 VALUES (?,?,?,?,?,?,?)');
            $status = $res['ok'] ? 'sent' : 'failed';
            $resp = mb_substr($res['response'], 0, 2000);
            $logSt->bind_param('issssss', $newId, $dk, $mobile, $smsMsg, $resp, $status, $uid);
            $logSt->execute();
            $logSt->close();
            $ust = db()->prepare('UPDATE student_warnings SET sms_status = ? WHERE id = ?');
            $ust->bind_param('si', $status, $newId);
            $ust->execute();
            $ust->close();
            $smsSent = $res['ok'];
        }
    }
}

// WhatsApp প্রিভিউ/লিংক — অ্যাপ ui_launcher দিয়ে খুলবে
$warnRow = [
    'class_id' => $clsId, 'section_id' => $secId,
    'category_id' => $catId, 'action_id' => $actId,
    'warning_date' => $date,
];
$waMsg = tambih_wa_render($warnRow, $student);
$waMobile = (string)($student['guardian_mobile'] ?? '');

json_out([
    'ok'         => true,
    'id'         => $newId,
    'wa_message' => $waMsg,
    'wa_link'    => tambih_wa_link($waMobile, $waMsg),
    'sms_sent'   => $smsSent,
]);
