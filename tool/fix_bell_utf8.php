<?php
require_once __DIR__ . '/../api/config.php';
$db = db();
$db->set_charset('utf8mb4');
$bell = '৬ষ্ঠ ঘণ্টা ও ৭ম ঘণ্টা';
$id = 21;
$stmt = $db->prepare('UPDATE class_routine_time SET routine_bell=? WHERE id=?');
$stmt->bind_param('si', $bell, $id);
$stmt->execute();
echo $stmt->affected_rows . " row(s) updated\n";
$r = $db->query('SELECT id, routine_bell FROM class_routine_time WHERE id=21');
print_r($r->fetch_assoc());
