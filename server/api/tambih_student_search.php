<?php
/**
 * GET tambih_student_search.php?q=
 * হেডার: Authorization: Bearer <token>
 * → {ok, rows:[{dakhila,name,class,forik,mobile}]}
 *
 * admin/tambih_new.php-র AJAX সার্চের API রূপ — ustaz-এর জন্য
 * অ্যাসাইনড-স্কোপের মধ্যেই।
 */
require_once __DIR__ . '/_tambih_api.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'GET') {
    fail('METHOD', 'GET প্রয়োজন', 405);
}
$user = tambih_api_user();
$q = trim((string)($_GET['q'] ?? ''));

$rows = tambih_student_search($user, $q, 15);
$out = [];
foreach ($rows as $r) {
    $cls = trim((string)($r['cls_name'] ?: $r['class_name'])
             . ((string)($r['sec_name'] ?? '') !== '' ? ' / ' . $r['sec_name'] : ''));
    $out[] = [
        'dakhila' => (string)$r['dakhila'],
        'name'    => (string)($r['stu_name'] ?? ''),
        'class'   => $cls,
        'forik'   => (string)($r['forik_no'] ?? ''),
        'mobile'  => (string)($r['guardian_mobile'] ?? ''),
        'class_id'    => $r['class_id'] !== null ? (int)$r['class_id'] : null,
        'section_id'  => $r['section_id'] !== null ? (int)$r['section_id'] : null,
    ];
}
json_out(['ok' => true, 'rows' => $out]);
