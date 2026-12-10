<?php
/**
 * GET routine_pull.php
 * হেডার: Authorization: Bearer <token> (ঐচ্ছিক/read-only)
 * কুয়েরি: class=..., forik=..., day=..., teacher=...
 *
 * → {
 *     ok: true,
 *     periods: [...],
 *     routines: [...]
 *   }
 */
declare(strict_types=1);

require_once __DIR__ . '/config.php';

$db = db();

function format_12h(?string $timeStr): string {
    if (!$timeStr) return '';
    $t = strtotime($timeStr);
    return $t !== false ? date('h:i A', $t) : $timeStr;
}

// ১. পিরিয়ড তালিকা (class_routine_time থেকে অগ্রাধিকার)
$hasCrt = $db->query("SHOW TABLES LIKE 'class_routine_time'")->num_rows > 0;
$periods = [];
if ($hasCrt) {
    $res = $db->query('SELECT * FROM class_routine_time ORDER BY sl ASC');
    while ($r = $res->fetch_assoc()) {
        $startTime = format_12h((string)$r['routine_time_start']);
        $endTime   = format_12h((string)$r['routine_time_end']);
        $periods[] = [
            'id'                 => (int)$r['id'],
            'routine_bell'       => (string)$r['routine_bell'],
            'routine_time_start' => (string)$r['routine_time_start'],
            'routine_time_end'   => (string)$r['routine_time_end'],
            'sl'                 => (int)$r['sl'],
            'admissionyear'      => (int)($r['admissionyear'] ?? 0),
            'madrasa_code'       => (int)($r['madrasa_code'] ?? 1),
            'gender'             => (int)($r['gender'] ?? 0),
            // backward-compatible alias keys
            'period_no'          => (int)$r['sl'],
            'period_name'        => (string)$r['routine_bell'],
            'start_time'         => $startTime,
            'end_time'           => $endTime,
            'is_break'           => 0,
            'sort_order'         => (int)$r['sl'],
        ];
    }
}
if ($periods === []) {
    $res = $db->query('SELECT * FROM routine_periods ORDER BY sort_order ASC, period_no ASC');
    while ($r = $res->fetch_assoc()) {
        $periods[] = [
            'id'                 => (int)$r['id'],
            'routine_bell'       => (string)$r['period_name'],
            'routine_time_start' => (string)$r['start_time'],
            'routine_time_end'   => (string)$r['end_time'],
            'sl'                 => (int)$r['period_no'],
            'admissionyear'      => 2027,
            'madrasa_code'       => 1,
            'gender'             => 0,
            'period_no'          => (int)$r['period_no'],
            'period_name'        => (string)$r['period_name'],
            'start_time'         => (string)$r['start_time'],
            'end_time'           => (string)$r['end_time'],
            'is_break'           => (int)$r['is_break'],
            'sort_order'         => (int)$r['sort_order'],
        ];
    }
}

// ২. ফিল্টার
$className = trim((string)($_GET['class'] ?? ''));
$forik = trim((string)($_GET['forik'] ?? ''));
$day = trim((string)($_GET['day'] ?? ''));
$teacher = trim((string)($_GET['teacher'] ?? ''));

$where = [];
$types = '';
$vals = [];

if ($className !== '') {
    $where[] = 'r.class_name = ?';
    $types .= 's';
    $vals[] = $className;
}
if ($forik !== '') {
    $where[] = 'r.forik_no = ?';
    $types .= 's';
    $vals[] = $forik;
}
if ($day !== '' && $day !== 'all') {
    $where[] = '(r.day_of_week = ? OR r.day_of_week = "all")';
    $types .= 's';
    $vals[] = $day;
}
if ($teacher !== '') {
    $where[] = 'r.teacher_name LIKE ?';
    $types .= 's';
    $vals[] = '%' . $teacher . '%';
}

$sql = 'SELECT r.*,
               COALESCE(crt.routine_bell, p.period_name) AS period_name,
               COALESCE(crt.routine_bell, p.period_name) AS routine_bell,
               COALESCE(SUBSTRING(crt.routine_time_start, 1, 5), p.start_time) AS start_time,
               COALESCE(SUBSTRING(crt.routine_time_end, 1, 5), p.end_time) AS end_time,
               COALESCE(crt.routine_time_start, p.start_time) AS routine_time_start,
               COALESCE(crt.routine_time_end, p.end_time) AS routine_time_end,
               COALESCE(p.is_break, 0) AS is_break,
               COALESCE(crt.sl, p.sort_order, 0) AS sl
          FROM class_routines r
     LEFT JOIN class_routine_time crt ON crt.id = r.period_id
     LEFT JOIN routine_periods p ON p.id = r.period_id';

if ($where !== []) {
    $sql .= ' WHERE ' . implode(' AND ', $where);
}
$sql .= ' ORDER BY COALESCE(crt.sl, p.sort_order, 0) ASC, r.class_name ASC';

$st = $db->prepare($sql);
if ($types !== '') {
    $st->bind_param($types, ...$vals);
}
$st->execute();
$res = $st->get_result();

$routines = [];
while ($r = $res->fetch_assoc()) {
    $routines[] = [
        'id'                 => (int)$r['id'],
        'day_of_week'        => (string)$r['day_of_week'],
        'class_name'         => (string)$r['class_name'],
        'forik_no'           => (string)$r['forik_no'],
        'period_id'          => (int)$r['period_id'],
        'period_name'        => (string)$r['period_name'],
        'routine_bell'       => (string)$r['routine_bell'],
        'start_time'         => format_12h((string)$r['routine_time_start']),
        'end_time'           => format_12h((string)$r['routine_time_end']),
        'routine_time_start' => (string)$r['routine_time_start'],
        'routine_time_end'   => (string)$r['routine_time_end'],
        'sl'                 => (int)$r['sl'],
        'is_break'           => (int)$r['is_break'],
        'subject_name'       => (string)$r['subject_name'],
        'teacher_name'       => (string)$r['teacher_name'],
        'teacher_phone'      => (string)($r['teacher_phone'] ?? ''),
        'room_no'            => (string)($r['room_no'] ?? ''),
        'note'               => (string)($r['note'] ?? ''),
    ];
}
$st->close();

json_out([
    'ok'       => true,
    'periods'  => $periods,
    'routines' => $routines,
]);
