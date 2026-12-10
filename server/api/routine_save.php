<?php
/**
 * POST routine_save.php
 * হেডার: Authorization: Bearer <token>
 *
 * একক স্লট বডি:
 *   {
 *     "id": 12, // ঐচ্ছিক
 *     "class_name": "মিযান",
 *     "forik_no": "১",
 *     "period_id": 10,
 *     "subject_name": "মীযানুস সরফ",
 *     "teacher_name": "মাওলানা আহমাদ",
 *     "teacher_phone": "017...",
 *     "room_no": "১০১",
 *     "note": ""
 *   }
 *
 * বাল্ক / ব্যাচ স্লট বডি:
 *   {
 *     "class_name": "মিযান",
 *     "forik_no": "১",
 *     "slots": [
 *       { "period_id": 10, "subject_name": "মীযানুস সরফ", "teacher_name": "মাওলানা আহমাদ", ... },
 *       { "period_id": 11, "subject_name": "মুনশাইব", "teacher_name": "মাওলানা মাহমুদ", ... }
 *     ]
 *   }
 */
declare(strict_types=1);

require_once __DIR__ . '/config.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    fail('METHOD', 'POST প্রয়োজন', 405);
}

$user = require_user();
$b = body();
$db = db();

$className = trim((string)($b['class_name'] ?? ''));
if ($className === '') {
    fail('ARGS', 'ক্লাসের নাম দিন', 400);
}
$forik = trim((string)($b['forik_no'] ?? ''));
$day = trim((string)($b['day_of_week'] ?? 'all'));
if ($day === '') $day = 'all';

// বাল্ক মোড (যদি slots অ্যারে আসে)
if (isset($b['slots']) && is_array($b['slots'])) {
    $st = $db->prepare('INSERT INTO class_routines
                           (day_of_week, class_name, forik_no, period_id, subject_name, teacher_name, teacher_phone, room_no, note)
                         VALUES ("all", ?, ?, ?, ?, ?, ?, ?, ?)
                         ON DUPLICATE KEY UPDATE
                           subject_name  = VALUES(subject_name),
                           teacher_name  = VALUES(teacher_name),
                           teacher_phone = VALUES(teacher_phone),
                           room_no       = VALUES(room_no),
                           note          = VALUES(note),
                           day_of_week   = "all"');

    $saved = 0;
    foreach ($b['slots'] as $slot) {
        if (!is_array($slot)) continue;
        $periodId = (int)($slot['period_id'] ?? 0);
        $subject  = trim((string)($slot['subject_name'] ?? ''));
        $tName    = trim((string)($slot['teacher_name'] ?? ''));
        $tPhone   = trim((string)($slot['teacher_phone'] ?? ''));
        $roomNo   = trim((string)($slot['room_no'] ?? ''));
        $note     = trim((string)($slot['note'] ?? ''));

        if ($periodId > 0 && $subject !== '') {
            $st->bind_param('ssisssss', $className, $forik, $periodId, $subject, $tName, $tPhone, $roomNo, $note);
            $st->execute();
            $saved++;
        }
    }
    $st->close();

    json_out([
        'ok'      => true,
        'count'   => $saved,
        'message' => "মোট $saved টি ঘণ্টার রুটিন স্লট সফলভাবে সংরক্ষণ করা হয়েছে",
    ]);
}

// একক স্লট মোড
$id = (int)($b['id'] ?? 0);
$periodId = (int)($b['period_id'] ?? 0);
if ($periodId <= 0) {
    fail('ARGS', 'পিরিয়ড / ঘণ্টা নির্বাচন করুন', 400);
}

$subject = trim((string)($b['subject_name'] ?? ''));
if ($subject === '') {
    fail('ARGS', 'কিতাব বা বিষয়ের নাম দিন', 400);
}

$teacherName  = trim((string)($b['teacher_name'] ?? ''));
$teacherPhone = trim((string)($b['teacher_phone'] ?? ''));
$roomNo       = trim((string)($b['room_no'] ?? ''));
$note         = trim((string)($b['note'] ?? ''));

if ($id > 0) {
    $st = $db->prepare('UPDATE class_routines
                           SET day_of_week = ?, class_name = ?, forik_no = ?, period_id = ?,
                               subject_name = ?, teacher_name = ?, teacher_phone = ?, room_no = ?, note = ?
                         WHERE id = ?');
    $st->bind_param('sssisssssi', $day, $className, $forik, $periodId, $subject, $teacherName, $teacherPhone, $roomNo, $note, $id);
    $st->execute();
    $st->close();
} else {
    $st = $db->prepare('INSERT INTO class_routines
                           (day_of_week, class_name, forik_no, period_id, subject_name, teacher_name, teacher_phone, room_no, note)
                         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                         ON DUPLICATE KEY UPDATE
                           subject_name  = VALUES(subject_name),
                           teacher_name  = VALUES(teacher_name),
                           teacher_phone = VALUES(teacher_phone),
                           room_no       = VALUES(room_no),
                           note          = VALUES(note),
                           day_of_week   = VALUES(day_of_week)');
    $st->bind_param('sssisssss', $day, $className, $forik, $periodId, $subject, $teacherName, $teacherPhone, $roomNo, $note);
    $st->execute();
    $id = (int)($db->insert_id > 0 ? $db->insert_id : $id);
    $st->close();
}

json_out([
    'ok'      => true,
    'id'      => $id,
    'message' => 'রুটিন সফলভাবে সংরক্ষিত হয়েছে',
]);
