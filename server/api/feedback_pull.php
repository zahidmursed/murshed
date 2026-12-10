<?php
/**
 * GET feedback_pull.php
 * হেডার: Authorization: Bearer <token>
 * কুয়েরি: tracking_code=... (ঐচ্ছিক)
 *
 * → {ok: true, feedbacks: [...]}
 */
declare(strict_types=1);

require_once __DIR__ . '/config.php';

$user = require_user();
$userId = (string)($user['id'] ?? '');
$isAdmin = in_array((string)($user['role'] ?? ''), ['admin', 'superadmin'], true);

$tracking = trim((string)($_GET['tracking_code'] ?? ''));

$db = db();
$feedbacks = [];

try {
    if (function_exists('ensure_feedback_table')) {
        ensure_feedback_table();
    }
    if ($tracking !== '') {
        $st = $db->prepare('SELECT * FROM feedbacks WHERE tracking_code = ? LIMIT 1');
        $st->bind_param('s', $tracking);
        $st->execute();
        $res = $st->get_result();
        if ($r = $res->fetch_assoc()) {
            $feedbacks[] = $r;
        }
        $st->close();
    } elseif ($isAdmin) {
        $res = $db->query('SELECT * FROM feedbacks ORDER BY created_at DESC LIMIT 200');
        while ($r = $res->fetch_assoc()) {
            $feedbacks[] = $r;
        }
    } else {
        $st = $db->prepare('SELECT * FROM feedbacks WHERE user_id = ? ORDER BY created_at DESC LIMIT 100');
        $st->bind_param('s', $userId);
        $st->execute();
        $res = $st->get_result();
        while ($r = $res->fetch_assoc()) {
            $feedbacks[] = $r;
        }
        $st->close();
    }
} catch (Throwable $e) {
    error_log('feedback_pull: ' . $e->getMessage());
    fail('FEEDBACK_PULL_ERROR', 'অভিযোগের তালিকা আনা যায়নি। সার্ভার লগ পরীক্ষা করুন', 500);
}

$out = [];
foreach ($feedbacks as $f) {
    $out[] = [
        'id'            => (int)$f['id'],
        'tracking_code' => (string)$f['tracking_code'],
        'type'          => (string)$f['type'],
        'category'      => (string)$f['category'],
        'is_anonymous'  => (int)$f['is_anonymous'],
        'title'         => (string)$f['title'],
        'description'   => (string)$f['description'],
        'user_name'     => (int)$f['is_anonymous'] === 1 ? 'গোপনীয়' : (string)($f['user_name'] ?? ''),
        'status'        => (string)$f['status'],
        'admin_note'    => (string)($f['admin_note'] ?? ''),
        'created_at'    => (string)$f['created_at'],
        'updated_at'    => (string)$f['updated_at'],
    ];
}

json_out([
    'ok'        => true,
    'feedbacks' => $out,
]);
