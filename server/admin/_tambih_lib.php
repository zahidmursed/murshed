<?php
/**
 * admin/_tambih_lib.php — তাম্বীহ মডিউলের শেয়ার্ড Seam: স্কোপ, অনুমতি,
 * শিক্ষার্থী অনুসন্ধান, অডিট ও SMS
 *
 * পরিকল্পনা: tambih_module_final_plan_report.docx
 *  * ustaz (role='teacher') শুধু teacher_class_assignments-এ অ্যাসাইন করা
 *    ক্লাসের/সেকশনের ছাত্রদের তাম্বীহ দেখতে/দিতে পারবে — সব যাচাই সার্ভার-সাইড
 *  * admin সবকিছু দেখে; ২৪-ঘণ্টার মুছে-ফেলার নীতি
 *    (created_by + created_at — বাটন লুকানো যথেষ্ট নয়)
 *  * Soft Delete + warning_audit_logs
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_settings_lib.php';

/** লগইন বাধ্যতামূলক; admin/teacher দুজনেই পাবে (অন্য role → 403) */
function require_tambih_user(): array
{
    $u = admin_user();
    if ($u === null) {
        header('Location: login.php');
        exit;
    }
    $role = (string)($u['role'] ?? '');
    if ($role !== 'admin' && $role !== 'teacher') {
        http_response_code(403);
        exit('এই পেজটি শুধু শিক্ষক/অ্যাডমিনের জন্য');
    }
    return $u;
}

/** শুধু admin */
function require_tambih_admin(array $user): void
{
    if (($user['role'] ?? '') !== 'admin') {
        http_response_code(403);
        exit('এই অংশটি কেবল অ্যাডমিনের জন্য');
    }
}

function tambih_is_admin(array $user): bool
{
    return ($user['role'] ?? '') === 'admin';
}

// ---------------------------------------------------------- অ্যাসাইনমেন্ট ----
/**
 * ustaz-এর অ্যাসাইনড (class_id, section_id) সারিগুলো
 * section_id = null মানে পুরো ক্লাস
 */
function tambih_assignments(string $uid): array
{
    static $cache = [];
    if (isset($cache[$uid])) {
        return $cache[$uid];
    }
    $st = db()->prepare(
        'SELECT class_id, section_id FROM teacher_class_assignments WHERE user_id = ?');
    $st->bind_param('s', $uid);
    $st->execute();
    $rows = [];
    $r = $st->get_result();
    while ($x = $r->fetch_assoc()) {
        $rows[] = ['class_id' => (int)$x['class_id'],
                   'section_id' => $x['section_id'] === null ? null : (int)$x['section_id']];
    }
    $st->close();
    return $cache[$uid] = $rows;
}

/** ustaz-এর অ্যাসাইনড ক্লাস-আইডিগুলোর সেট (section ম্যাপ সহ) */
function tambih_scope(array $user): array
{
    if (tambih_is_admin($user)) {
        return ['all' => true, 'classes' => []];
    }
    $uid = (string)$user['id'];
    $rows = tambih_assignments($uid);
    // কোনো শিক্ষককে নির্দিষ্ট কোনো ক্লাসে অ্যাসাইন না করা থাকলে
    // তিনি সব ক্লাস দেখতে ও এন্ট্রি দিতে পারবেন (খোলা স্কোপ)।
    // নির্দিষ্ট ক্লাস অ্যাসাইন করা হলে কেবল সেই ক্লাসেই সীমাবদ্ধ থাকবেন।
    if (empty($rows)) {
        return ['all' => true, 'classes' => []];
    }
    $classes = [];
    foreach ($rows as $r) {
        $cid = $r['class_id'];
        if (!isset($classes[$cid])) {
            $classes[$cid] = ['all' => false, 'sections' => []];
        }
        if ($r['section_id'] === null) {
            $classes[$cid]['all'] = true;   // পুরো ক্লাসের অ্যাসাইনমেন্ট
        } else {
            $classes[$cid]['sections'][] = $r['section_id'];
        }
    }
    return ['all' => false, 'classes' => $classes];
}

/** ক্লাস-নাম ম্যাপ (id → name) — বাছাই/প্রদর্শনের জন্য */
function tambih_class_names(): array
{
    static $m = null;
    if ($m === null) {
        $m = [];
        $r = db()->query('SELECT id, name, display_name FROM classes WHERE is_active = 1 ORDER BY sort, name');
        while ($x = $r->fetch_assoc()) {
            $m[(int)$x['id']] = (string)($x['display_name'] ?: $x['name']);
        }
    }
    return $m;
}

function tambih_section_names(): array
{
    static $m = null;
    if ($m === null) {
        $m = [];
        $r = db()->query('SELECT id, name FROM sections');
        while ($x = $r->fetch_assoc()) {
            $m[(int)$x['id']] = (string)$x['name'];
        }
    }
    return $m;
}

/**
 * student_warnings (alias w)-এর জন্য স্কোপ-ফিল্টার SQL টুকরা + পারামিটার
 * admin হলে খালি স্ট্রিং; ustaz হলে OR-গ্রুপ
 * রিটার্ন: ['sql'=>..., 'types'=>..., 'params'=>[...]]
 */
function tambih_scope_where(array $user, string $alias = 'w'): array
{
    $scope = tambih_scope($user);
    if ($scope['all']) {
        return ['sql' => '', 'types' => '', 'params' => []];
    }
    $parts = [];
    $types = '';
    $params = [];
    foreach ($scope['classes'] as $cid => $c) {
        $cid = (int)$cid;
        if ($c['all']) {
            $parts[] = "($alias.class_id = ?)";
            $types .= 'i';
            $params[] = $cid;
        } else {
            foreach ($c['sections'] as $sid) {
                $parts[] = "($alias.class_id = ? AND $alias.section_id = ?)";
                $types .= 'ii';
                $params[] = $cid;
                $params[] = (int)$sid;
            }
        }
    }
    if ($parts === []) {
        // কোনো অ্যাসাইনমেন্ট নেই → কিছুই দেখা যাবে না
        return ['sql' => ' AND 1 = 0', 'types' => '', 'params' => []];
    }
    return ['sql' => ' AND (' . implode(' OR ', $parts) . ')',
            'types' => $types, 'params' => $params];
}

/** ustaz-এর স্কোপে? (admin → true) */
function tambih_student_in_scope(array $user, ?int $classId, ?int $sectionId): bool
{
    $scope = tambih_scope($user);
    if ($scope['all']) {
        return true;
    }
    if ($classId === null || !isset($scope['classes'][$classId])) {
        return false;
    }
    $c = $scope['classes'][$classId];
    if ($c['all']) {
        return true;
    }
    return $sectionId !== null && in_array($sectionId, $c['sections'], true);
}

// ------------------------------------------------------------- ক্যাটাগরি ----
function tambih_categories(bool $activeOnly = true): array
{
    static $all = null;
    if ($all === null) {
        $all = [];
        $r = db()->query('SELECT * FROM warning_categories ORDER BY sort, id');
        while ($x = $r->fetch_assoc()) {
            $all[] = $x;
        }
    }
    if (!$activeOnly) {
        return $all;
    }
    return array_values(array_filter($all, static function ($c) {
        return (int)$c['is_active'] === 1;
    }));
}

function tambih_actions(bool $activeOnly = true): array
{
    static $all = null;
    if ($all === null) {
        $all = [];
        $r = db()->query('SELECT * FROM warning_actions ORDER BY sort, id');
        while ($x = $r->fetch_assoc()) {
            $all[] = $x;
        }
    }
    if (!$activeOnly) {
        return $all;
    }
    return array_values(array_filter($all, static function ($a) {
        return (int)$a['is_active'] === 1;
    }));
}

function tambih_category_name(int $id): string
{
    foreach (tambih_categories(false) as $c) {
        if ((int)$c['id'] === $id) {
            return (string)$c['name_bn'];
        }
    }
    return '—';
}

function tambih_action_name(?int $id): string
{
    if ($id === null) {
        return '—';
    }
    foreach (tambih_actions(false) as $a) {
        if ((int)$a['id'] === $id) {
            return (string)$a['name_bn'];
        }
    }
    return '—';
}

function tambih_action_needs_admin(int $id): bool
{
    foreach (tambih_actions(false) as $a) {
        if ((int)$a['id'] === $id) {
            return (int)$a['needs_admin'] === 1;
        }
    }
    return false;
}

// --------------------------------------------------------------- ----
/**
 * ustaz-স্কোপের মধ্যে ছাত্র অনুসন্ধান (নাম/দাখিলা/ফরিক/মোবাইল)
 * $limit-এর মধ্যে সারি ফেরত দেয়; admin → সব শিক্ষার্থী
 */
function tambih_student_search(array $user, string $q, int $limit = 15): array
{
    $q = trim($q);
    if (mb_strlen($q) < 1) {
        return [];
    }
    $like = '%' . $q . '%';
    $scope = tambih_scope($user);
    $where = "s.deleted_at IS NULL AND s.status = 'active' AND (
        s.dakhila LIKE ? OR s.stu_name LIKE ? OR s.father_name LIKE ?
        OR s.forik_no LIKE ? OR s.guardian_mobile LIKE ?)";
    $types = 'sssss';
    $params = [$like, $like, $like, $like, $like];
    if (!$scope['all']) {
        $parts = [];
        foreach ($scope['classes'] as $cid => $c) {
            $cid = (int)$cid;
            if ($c['all']) {
                $parts[] = "s.class_id = $cid";
            } else {
                $slist = implode(',', array_map('intval', $c['sections']));
                if ($slist !== '') {
                    $parts[] = "(s.class_id = $cid AND s.section_id IN ($slist))";
                }
            }
        }
        if ($parts === []) {
            return [];
        }
        $where .= ' AND (' . implode(' OR ', $parts) . ')';
    }
    $sql = "SELECT s.dakhila, s.stu_name, s.class_name, s.class_id, s.section_id,
                   s.forik_no, s.guardian_mobile, c.name AS cls_name, sec.name AS sec_name
              FROM students s
              LEFT JOIN classes c ON c.id = s.class_id
              LEFT JOIN sections sec ON sec.id = s.section_id
             WHERE $where
             ORDER BY s.stu_name
             LIMIT " . (int)$limit;
    $st = db()->prepare($sql);
    $st->bind_param($types, ...$params);
    $st->execute();
    $rows = [];
    $r = $st->get_result();
    while ($x = $r->fetch_assoc()) {
        $rows[] = $x;
    }
    $st->close();
    return $rows;
}

/** Um estudante por dakhila (verifica escopo). */
function tambih_student_get(array $user, string $dakhila): ?array
{
    $st = db()->prepare(
        "SELECT s.*, c.name AS cls_name, sec.name AS sec_name
           FROM students s
           LEFT JOIN classes c ON c.id = s.class_id
           LEFT JOIN sections sec ON sec.id = s.section_id
          WHERE s.dakhila = ? AND s.deleted_at IS NULL LIMIT 1");
    $st->bind_param('s', $dakhila);
    $st->execute();
    $row = $st->get_result()->fetch_assoc();
    $st->close();
    if (!$row) {
        return null;
    }
    if (!tambih_student_in_scope($user, $row['class_id'] !== null ? (int)$row['class_id'] : null,
                                 $row['section_id'] !== null ? (int)$row['section_id'] : null)) {
        return null;
    }
    return $row;
}

// -------------------------------------------------------------- 24h delete ----
/** ক্রিয়েটর <24h-এ মুছতে পারবে? (সার্ভার ঠিক করে — লুকানো বাটন যথেষ্ট নয়) */
function tambih_can_delete(array $user, array $row): bool
{
    if (tambih_is_admin($user)) {
        return true;   // admin: soft delete sempre permitido
    }
    $uid = (string)$user['id'];
    if ((string)($row['created_by'] ?? '') !== $uid) {
        return false;
    }
    $created = strtotime((string)($row['created_at'] ?? ''));
    return $created !== false && (time() - $created) < 86400;
}

/** Segundos restantes da janela de 24h (para exibir na UI). */
function tambih_delete_window_left(array $row): int
{
    $created = strtotime((string)($row['created_at'] ?? ''));
    if ($created === false) {
        return 0;
    }
    return max(0, 86400 - (time() - $created));
}

// ----------------------------------------------------------------- audit ----
function tambih_audit(?int $warningId, string $action, string $detail = '', ?string $actorId = null): void
{
    $uid = $actorId ?? ($_SESSION['uid'] ?? null);
    $uid = is_string($uid) ? $uid : null;
    $ip = (string)($_SERVER['REMOTE_ADDR'] ?? '');
    $st = db()->prepare(
        'INSERT INTO warning_audit_logs (warning_id, actor_id, action, detail, ip)
         VALUES (?, ?, ?, ?, ?)');
    $st->bind_param('issss', $warningId, $uid, $action, $detail, $ip);
    $st->execute();
    $st->close();
}

// ----------------------------------------------------------------- severidade --
function tambih_severity_label(string $sev): string
{
    return ['light' => 'হালকা', 'medium' => 'মাঝারি', 'serious' => 'গুরুতর'][$sev] ?? $sev;
}

function tambih_severity_badge(string $sev): string
{
    $cls = ['light' => 'b-ok', 'medium' => 'b-wait', 'serious' => 'b-no'][$sev] ?? 'b-mut';
    return '<span class="badge ' . $cls . '">' . h(tambih_severity_label($sev)) . '</span>';
}

// ------------------------------------------------------------- followups ------
function tambih_followup_status_label(string $st): string
{
    return ['none' => '—', 'pending' => 'বাকি', 'done' => 'সম্পন্ন', 'cancelled' => 'বাতিল'][$st] ?? $st;
}

function tambih_sms_status_label(string $st): string
{
    return ['none' => '—', 'pending' => 'অপেক্ষমাণ', 'sent' => 'পাঠানো হয়েছে', 'failed' => 'ব্যর্থ'][$st] ?? $st;
}

// ----------------------------------------------------------------- SMS --------
/**
 * SMS পাঠায় — কনফিগারেবল HTTP JSON গেটওয়ে (app_settings)
 *   tambih_sms_enabled  '1'/'0'
 *   tambih_sms_url      endpoint URL
 *   tambih_sms_key      API key / token
 *   tambih_sms_sender   sender id
 *   ${student_name} ${class_name} ${category} ${action}
 * রিটার্ন ['ok'=>bool,'response'=>string]
 */
function tambih_sms_send(string $mobile, string $message): array
{
    if (settings_get('tambih_sms_enabled', '0') !== '1') {
        return ['ok' => false, 'response' => 'SMS গেটওয়ে বন্ধ আছে (সেটিংস)'];
    }
    $url    = trim(settings_get('tambih_sms_url', ''));
    $key    = trim(settings_get('tambih_sms_key', ''));
    $sender = trim(settings_get('tambih_sms_sender', ''));
    if ($url === '' || $key === '') {
        return ['ok' => false, 'response' => 'SMS URL/API key সেট করা নেই'];
    }
    // 01xxxxxxxxx → 8801xxxxxxxxx স্বাভাবিককরণ (বাংলাদেশি)
    $mobile = tambih_normalize_bd_mobile($mobile);
    if ($mobile === '') {
        return ['ok' => false, 'response' => 'অকার্যকর নম্বর'];
    }
    $payload = [
        'api_key' => $key,
        'senderid' => $sender,
        'message' => $message,
        'number' => $mobile,
    ];
    $ctx = stream_context_create(['http' => [
        'method' => 'POST',
        'header' => "Content-Type: application/json\r\n",
        'content' => json_encode($payload, JSON_UNESCAPED_UNICODE),
        'timeout' => 15,
        'ignore_errors' => true,
    ]]);
    $resp = @file_get_contents($url, false, $ctx);
    if ($resp === false) {
        return ['ok' => false, 'response' => 'নেটওয়ার্ক ত্রুটি — গেটওয়ে পৌঁছানো যায়নি'];
    }
    return ['ok' => true, 'response' => mb_substr((string)$resp, 0, 2000)];
}

/** মেসেজ টেমপ্লেট (সেটিংস থেকে; ভেরিয়েবল জায়গা থাকে) */
function tambih_sms_template(): string
{
    $t = trim(settings_get('tambih_sms_template', ''));
    if ($t === '') {
        $t = 'প্রিয় অভিভাবক, আপনার সন্তান {student_name} ({class_name})-এর বিষয়ে মাদ্রাসা কর্তৃপক্ষ একটি শৃঙ্খলাজনিত বিষয় আপনাকে অবহিত করছে বিস্তারিত জানতে প্রতিষ্ঠানের সঙ্গে যোগাযোগ করুন — মাদ্রাসা কর্তৃপক্ষ';
    }
    return $t;
}

/** টেমপ্লেট ভেরিয়েবল প্রতিস্থাপন */
function tambih_sms_render(array $warning, array $student): string
{
    $tpl = tambih_sms_template();
    $clsName = tambih_class_names()[(int)($warning['class_id'] ?? 0)] ?? (string)($student['class_name'] ?? '');
    $secName = tambih_section_names()[(int)($warning['section_id'] ?? 0)] ?? '';
    $cat = tambih_category_name((int)$warning['category_id']);
    $act = tambih_action_name($warning['action_id'] !== null ? (int)$warning['action_id'] : null);
    $repl = [
        '{student_name}' => (string)($student['stu_name'] ?? ''),
        '{class_name}'  => trim($clsName . ($secName !== '' ? ' / ' . $secName : '')),
        '{category}'    => $cat,
        '{action}'      => $act,
        '{date}'        => (string)($warning['warning_date'] ?? ''),
    ];
    return strtr($tpl, $repl);
}

// --------------------------------------------------------------- CSV export ---
function tambih_csv_download(string $filename, array $header, array $rows): void
{
    header('Content-Type: text/csv; charset=utf-8');
    header('Content-Disposition: attachment; filename="' . $filename . '"');
    $out = fopen('php://output', 'w');
    // BOM for Excel Bengali
    fwrite($out, "\xEF\xBB\xBF");
    fputcsv($out, $header);
    foreach ($rows as $r) {
        fputcsv($out, array_map('csv_safe', $r));
    }
    fclose($out);
    exit;
}

// ----------------------------------------------------------------- WhatsApp ---
/**
 * বাংলাদেশি মোবাইল নম্বর স্বাভাবিককরণ → wa.me-ফরম্যাট (88XXXXXXXXXX)।
 * যায়নি/অকার্যকর হলে '' ফেরত।
 */
function tambih_normalize_bd_mobile(string $mobile): string
{
    $m = preg_replace('/\D+/', '', $mobile);
    if (strlen($m) === 11 && $m[0] === '0') {
        $m = '880' . substr($m, 1);      // 01XXXXXXXXX → 8801XXXXXXXXX
    } elseif (strlen($m) === 10) {
        $m = '880' . $m;
    }
    return (strlen($m) === 13 && strpos($m, '880') === 0) ? $m : '';
}

/** WhatsApp মেসেজ টেমপ্লেট (সেটিংস tambih_wa_template; খালি হলে SMS-এর মতো)। */
function tambih_wa_template(): string
{
    $t = trim(settings_get('tambih_wa_template', ''));
    return $t !== '' ? $t : tambih_sms_template();
}

function tambih_wa_render(array $warning, array $student): string
{
    $tpl = tambih_wa_template();
    $clsName = tambih_class_names()[(int)($warning['class_id'] ?? 0)] ?? (string)($student['class_name'] ?? '');
    $secName = tambih_section_names()[(int)($warning['section_id'] ?? 0)] ?? '';
    $repl = [
        '{student_name}' => (string)($student['stu_name'] ?? ''),
        '{class_name}'  => trim($clsName . ($secName !== '' ? ' / ' . $secName : '')),
        '{category}'    => tambih_category_name((int)$warning['category_id']),
        '{action}'      => tambih_action_name($warning['action_id'] !== null ? (int)$warning['action_id'] : null),
        '{date}'        => (string)($warning['warning_date'] ?? ''),
    ];
    return strtr($tpl, $repl);
}

/** wa.me লিংক — ক্লিকে WhatsApp খুলবে প্রি-ফিল্ড মেসেজসহ। */
function tambih_wa_link(string $mobile, string $message): string
{
    $num = tambih_normalize_bd_mobile($mobile);
    if ($num === '') {
        return '';
    }
    return 'https://wa.me/' . $num . '?text=' . rawurlencode($message);
}
