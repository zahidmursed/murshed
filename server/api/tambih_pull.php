<?php
/**
 * GET tambih_pull.php?from=&to=&q=&cat=&sev=&act=&cls=&sec=&fu=&sms=&teacher=&deleted=&page=
 * হেডার: Authorization: Bearer <token>
 * → {ok, page, pages, total, rows:[tambih_api_row…]}
 *
 * web admin/tambih.php-র তালিকা-কোয়েরির API সংস্করণ — একই স্কোপ
 * (ustaz=অ্যাসাইনড ক্লাস/সেকশন), একই ফিল্টার। `deleted=1` শুধু admin
 * (সফট-ডিলিট রেকর্ড দেখতে)।
 */
require_once __DIR__ . '/_tambih_api.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'GET') {
    fail('METHOD', 'GET প্রয়োজন', 405);
}
$user = tambih_api_user();
$isAdmin = tambih_is_admin($user);

$g = static function (string $k, string $d = ''): string {
    $v = $_GET[$k] ?? '';
    return is_string($v) ? trim($v) : $d;
};

$from = preg_match('/^\d{4}-\d{2}-\d{2}$/', $g('from')) ? $g('from') : date('Y-m-01');
$to   = preg_match('/^\d{4}-\d{2}-\d{2}$/', $g('to')) ? $g('to') : date('Y-m-d');
$q    = mb_substr($g('q'), 0, 80);
$catF = (int)$g('cat');
$sevF = in_array($g('sev'), ['light', 'medium', 'serious'], true) ? $g('sev') : '';
$actF = (int)$g('act');
$clsF = (int)$g('cls');
$secF = (int)$g('sec');
$teachF = $isAdmin ? $g('teacher') : '';
$smsF = in_array($g('sms'), ['none', 'pending', 'sent', 'failed'], true) ? $g('sms') : '';
$fuF  = in_array($g('fu'), ['none', 'pending', 'done', 'cancelled'], true) ? $g('fu') : '';
$showDeleted = $isAdmin && $g('deleted') === '1';
$page = max(1, (int)$g('page', '1'));
$per  = 50;

$where  = '1=1';
$types  = '';
$params = [];
$scopeW = tambih_scope_where($user, 'w');
$where .= $scopeW['sql'];
$types .= $scopeW['types'];
$params = array_merge($params, $scopeW['params']);

$where .= $showDeleted ? ' AND w.deleted_at IS NOT NULL' : ' AND w.deleted_at IS NULL';
$where .= ' AND w.warning_date BETWEEN ? AND ?';
$types .= 'ss';
$params[] = $from; $params[] = $to;

if ($q !== '') {
    $like = '%' . $q . '%';
    $where .= ' AND (s.dakhila LIKE ? OR s.stu_name LIKE ? OR s.father_name LIKE ? OR w.description LIKE ?)';
    $types .= 'ssss';
    array_push($params, $like, $like, $like, $like);
}
if ($catF > 0)   { $where .= ' AND w.category_id = ?';  $types .= 'i'; $params[] = $catF; }
if ($sevF !== '') { $where .= ' AND w.severity = ?';     $types .= 's'; $params[] = $sevF; }
if ($actF > 0)   { $where .= ' AND w.action_id = ?';    $types .= 'i'; $params[] = $actF; }
if ($clsF > 0)   { $where .= ' AND w.class_id = ?';     $types .= 'i'; $params[] = $clsF; }
if ($secF > 0)   { $where .= ' AND w.section_id = ?';   $types .= 'i'; $params[] = $secF; }
if ($teachF !== '') { $where .= ' AND w.teacher_id = ?'; $types .= 's'; $params[] = $teachF; }
if ($smsF !== '')   { $where .= ' AND w.sms_status = ?'; $types .= 's'; $params[] = $smsF; }
if ($fuF !== '')    { $where .= ' AND w.followup_status = ?'; $types .= 's'; $params[] = $fuF; }

$baseSql = "FROM student_warnings w
            JOIN students s ON s.dakhila = w.dakhila
            LEFT JOIN classes c ON c.id = w.class_id
            LEFT JOIN sections sec ON sec.id = w.section_id
            LEFT JOIN users u ON u.id = w.created_by
            LEFT JOIN warning_categories wc ON wc.id = w.category_id
            LEFT JOIN warning_actions wa ON wa.id = w.action_id
            WHERE $where";

$stC = db()->prepare("SELECT COUNT(*) c $baseSql");
if ($types !== '') { $stC->bind_param($types, ...$params); }
$stC->execute();
$total = (int)$stC->get_result()->fetch_assoc()['c'];
$stC->close();
$pages = max(1, (int)ceil($total / $per));
$page = min($page, $pages);
$off = ($page - 1) * $per;

$sql = "SELECT w.*, s.stu_name, s.father_name, s.forik_no, s.guardian_mobile,
               c.name AS cls_name, sec.name AS sec_name,
               wc.name_bn AS cat_name, wa.name_bn AS act_name, wa.needs_admin AS act_needs_admin,
               u.full_name AS creator_name
        $baseSql
        ORDER BY w.warning_date DESC, w.id DESC
        LIMIT $per OFFSET $off";
$st = db()->prepare($sql);
if ($types !== '') { $st->bind_param($types, ...$params); }
$st->execute();
$rows = [];
$rr = $st->get_result();
while ($x = $rr->fetch_assoc()) { $rows[] = tambih_api_row($x, $user); }
$st->close();

json_out([
    'ok' => true, 'page' => $page, 'pages' => $pages, 'total' => $total,
    'from' => $from, 'to' => $to, 'rows' => $rows,
]);
