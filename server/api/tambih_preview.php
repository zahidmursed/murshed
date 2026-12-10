<?php
/**
 * POST tambih_preview.php {dakhila, category_id?, action_id?, date?}
 * হেডার: Authorization: Bearer <token>
 * → {ok, mobile, message, wa_message, wa_link}
 *
 * SMS/WhatsApp মেসেজের প্রিভিউ (কিছু পাঠায় না) — web-এর
 * action=sms_preview-এর সমান।
 */
require_once __DIR__ . '/_tambih_api.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    fail('METHOD', 'POST প্রয়োজন', 405);
}
$user = tambih_api_user();
$b = body();

$dk = trim((string)($b['dakhila'] ?? ''));
$st = tambih_student_get($user, $dk);
if ($st === null) {
    fail('NOT_FOUND', 'ছাত্র পাওয়া যায়নি বা অনুমতি নেই', 404);
}
$fake = [
    'class_id'    => $st['class_id'],
    'section_id'  => $st['section_id'],
    'category_id' => (int)($b['category_id'] ?? 0),
    'action_id'   => !empty($b['action_id']) ? (int)$b['action_id'] : null,
    'warning_date'=> (string)($b['date'] ?? date('Y-m-d')),
];
$msg = tambih_sms_render($fake, $st);
$waMsg = tambih_wa_render($fake, $st);
$mobile = (string)($st['guardian_mobile'] ?? '');
json_out([
    'ok'         => true,
    'mobile'     => $mobile,
    'message'    => $msg,
    'wa_message' => $waMsg,
    'wa_link'    => tambih_wa_link($mobile, $waMsg),
]);
