<?php
/**
 * admin/call_clean.php — আটকে-থাকা (stuck) কল সেশন পরিষ্কার করা।
 *
 * POST — admin session থাকলে চলে।
 * সব ringing কল (যেকোনো বয়স) cancel করে এবং active কল failed করে।
 * ব্রাউজার ট্যাব reload/crash-এর পর "ALREADY_CALLING" সমস্যার সমাধান।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
$me = require_admin_panel();
$myId = (string)$me['id'];

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');

/* নিজের সব ringing → canceled */
$st1 = db()->prepare(
    "UPDATE call_sessions
        SET state = 'canceled', ended_at = NOW(), end_reason = 'admin_force_clean'
      WHERE state = 'ringing' AND caller_user_id = ?");
$st1->bind_param('s', $myId);
$st1->execute();
$ring = $st1->affected_rows;
$st1->close();

/* নিজের সব active → failed */
$st2 = db()->prepare(
    "UPDATE call_sessions
        SET state = 'failed', ended_at = NOW(), end_reason = 'admin_force_clean',
            duration_s = COALESCE(TIMESTAMPDIFF(SECOND, connected_at, NOW()), 0)
      WHERE state = 'active' AND caller_user_id = ?");
$st2->bind_param('s', $myId);
$st2->execute();
$active = $st2->affected_rows;
$st2->close();

/* যে কলগুলোতে আমি callee ছিলাম সেগুলোও */
$st3 = db()->prepare(
    "UPDATE call_sessions
        SET state = 'canceled', ended_at = NOW(), end_reason = 'admin_force_clean'
      WHERE state = 'ringing' AND callee_user_id = ?");
$st3->bind_param('s', $myId);
$st3->execute();
$ring += $st3->affected_rows;
$st3->close();

/* call_participants এও */
$st4 = db()->prepare(
    "UPDATE call_participants cp
       JOIN call_sessions cs ON cs.id = cp.call_id
        SET cp.state = 'left', cp.left_at = NOW(), cp.end_reason = 'admin_force_clean'
      WHERE cp.user_id = ? AND cp.state IN ('ringing','active')
        AND cs.state IN ('canceled','failed','ended','missed')");
$st4->bind_param('s', $myId);
$st4->execute();
$st4->close();

$cleaned = $ring + $active;
echo json_encode([
    'ok'      => true,
    'cleaned' => $cleaned,
    'ringing' => $ring,
    'active'  => $active,
    'msg'     => $cleaned > 0
        ? "✓ {$cleaned}টি আটকা কল সাফ হয়েছে — এখন নতুন কল করুন।"
        : '✓ কোনো আটকা কল ছিল না — এখন নতুন কল করুন।',
], JSON_UNESCAPED_UNICODE);
