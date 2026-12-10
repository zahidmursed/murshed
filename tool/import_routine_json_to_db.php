<?php
declare(strict_types=1);

require_once __DIR__ . '/../api/config.php';

$db = db();

$jsonFile = __DIR__ . '/routine_excel_data.json';
if (!file_exists($jsonFile)) {
    die("Error: routine_excel_data.json not found!\n");
}

$data = json_decode(file_get_contents($jsonFile), true);
$extraPeriods = $data['extra_periods'] ?? [];
$slots = $data['slots'] ?? [];

echo "Starting Routine Import from Excel data...\n";

// ১. Extra Periods insertion into class_routine_time
$stPeriod = $db->prepare('INSERT INTO class_routine_time (id, routine_time_start, routine_time_end, routine_bell, sl, admissionyear, madrasa_code, gender)
                          VALUES (?, ?, ?, ?, ?, 2027, 1, 0)
                          ON DUPLICATE KEY UPDATE routine_time_start = VALUES(routine_time_start),
                                                  routine_time_end   = VALUES(routine_time_end),
                                                  routine_bell       = VALUES(routine_bell),
                                                  sl                 = VALUES(sl)');

$periodCount = 0;
foreach ($extraPeriods as $ep) {
    $id = (int)$ep['id'];
    $start = (string)$ep['start'];
    $end = (string)$ep['end'];
    $bell = (string)$ep['bell'];
    $sl = (int)$ep['sl'];

    $stPeriod->bind_param('isssi', $id, $start, $end, $bell, $sl);
    $stPeriod->execute();
    $periodCount++;
}
$stPeriod->close();
echo "✓ Added/updated $periodCount extra periods in class_routine_time.\n";

// ২. Sync with routine_periods
$db->query("TRUNCATE TABLE `routine_periods`");
$resP = $db->query("SELECT * FROM class_routine_time ORDER BY sl ASC");
if ($resP) {
    $stSync = $db->prepare("INSERT INTO routine_periods (id, period_no, period_name, start_time, end_time, is_break, sort_order) VALUES (?, ?, ?, ?, ?, 0, ?)");
    while ($rp = $resP->fetch_assoc()) {
        $stStart = substr((string)$rp['routine_time_start'], 0, 5);
        $stEnd   = substr((string)$rp['routine_time_end'], 0, 5);
        $stSync->bind_param('iisssi', $rp['id'], $rp['sl'], $rp['routine_bell'], $stStart, $stEnd, $rp['sl']);
        $stSync->execute();
    }
    $stSync->close();
    echo "✓ Synced routine_periods table.\n";
}

// ৩. Build teachers phone lookup
$teachersRes = $db->query("SELECT DISTINCT name_bn, mobile FROM teachers WHERE name_bn IS NOT NULL AND mobile IS NOT NULL AND mobile != ''");
$phoneMap = [];
while ($tr = $teachersRes->fetch_assoc()) {
    $cleanName = trim(preg_replace('/\s+/', ' ', (string)$tr['name_bn']));
    $phoneMap[$cleanName] = trim((string)$tr['mobile']);
}

// ৪. Insert all routine slots into class_routines
$stSlot = $db->prepare('INSERT INTO class_routines
                           (day_of_week, class_name, forik_no, period_id, subject_name, teacher_name, teacher_phone, room_no, note)
                         VALUES ("all", ?, ?, ?, ?, ?, ?, "", "")
                         ON DUPLICATE KEY UPDATE
                           subject_name  = VALUES(subject_name),
                           teacher_name  = VALUES(teacher_name),
                           teacher_phone = VALUES(teacher_phone),
                           day_of_week   = "all"');

$inserted = 0;
foreach ($slots as $s) {
    $cName = (string)$s['class_name'];
    $fNo   = (string)$s['forik_no'];
    $pId   = (int)$s['period_id'];
    $subj  = (string)$s['subject_name'];
    $tName = (string)$s['teacher_name'];
    $tPhone = $phoneMap[$tName] ?? '';

    $stSlot->bind_param('ssisss', $cName, $fNo, $pId, $subj, $tName, $tPhone);
    $stSlot->execute();
    $inserted++;
}
$stSlot->close();

echo "✓ Successfully imported/updated $inserted routine slots into class_routines table!\n";

// ৫. Summary of classes in class_routines
$summary = $db->query("SELECT class_name, COUNT(*) as cnt, COUNT(DISTINCT forik_no) as foriks FROM class_routines GROUP BY class_name ORDER BY cnt DESC");
echo "\n--- Summary of Imported Classes ---\n";
while ($row = $summary->fetch_assoc()) {
    echo "  " . str_pad($row['class_name'], 30) . ": " . str_pad($row['cnt'], 3) . " slots (ফরীক: " . $row['foriks'] . ")\n";
}
