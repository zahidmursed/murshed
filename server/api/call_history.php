<?php
/**
 * api/call_history.php — ব্যবহারকারীর সাম্প্রতিক কলের ইতিহাস ও পরিষ্কার/মোছার API।
 *
 * GET  → {ok: true, calls: [...]} (সাম্প্রতিক ১০০টি কল)
 * POST (JSON or Form):
 *   act=delete    & call_id=<id> → এই ব্যবহারকারীর জন্য নির্দিষ্ট কল রেকর্ড মোছা
 *   act=clear_all                → এই ব্যবহারকারীর সব কল হিস্টোরি ক্লিয়ার করা
 */
declare(strict_types=1);

require_once __DIR__ . '/_call_lib.php';

$user = require_user();
$uid  = (string)$user['id'];
$isAdmin = ($user['role'] ?? '') === 'admin';

if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    $raw = file_get_contents('php://input');
    $b = json_decode($raw ?: '[]', true) ?: $_POST;
    $act = (string)($b['act'] ?? $b['action'] ?? '');

    if ($act === 'delete') {
        $callId = substr(trim((string)($b['call_id'] ?? '')), 0, 36);
        if ($callId === '') {
            fail('ARGS', 'call_id আবশ্যক', 400);
        }
        $purge = !empty($b['purge']) && $isAdmin;
        if ($purge) {
            $del = db()->prepare('DELETE FROM call_sessions WHERE id = ?');
            $del->bind_param('s', $callId);
            $del->execute();
            $del->close();
        } else {
            $st = db()->prepare('INSERT INTO call_hides (call_id, user_id) VALUES (?, ?) ON DUPLICATE KEY UPDATE created_at = NOW()');
            $st->bind_param('ss', $callId, $uid);
            $st->execute();
            $st->close();
        }
        json_out(['ok' => true, 'deleted' => true, 'call_id' => $callId]);
    }

    if ($act === 'clear_all') {
        $purge = !empty($b['purge']) && $isAdmin;
        if ($purge) {
            db()->query("DELETE FROM call_sessions WHERE state IN ('ended','canceled','declined','missed','failed')");
        } else {
            $st = db()->prepare(
                'INSERT IGNORE INTO call_hides (call_id, user_id)
                 SELECT c.id, ?
                   FROM call_sessions c
                  WHERE (c.caller_user_id = ? OR c.callee_user_id = ? OR EXISTS (
                          SELECT 1 FROM call_participants cp WHERE cp.call_id = c.id AND cp.user_id = ?
                        ))'
            );
            $st->bind_param('ssss', $uid, $uid, $uid, $uid);
            $st->execute();
            $st->close();
        }
        json_out(['ok' => true, 'cleared' => true]);
    }

    fail('BAD_ACTION', 'অজানা অ্যাকশন', 400);
}

// GET — কলের তালিকা
$sql = "SELECT c.id, c.mode, c.state, c.duration_s, c.end_reason, c.started_at, c.connected_at, c.ended_at,
               c.caller_user_id, c.callee_user_id, c.conversation_id,
               u1.full_name AS caller_name,
               u2.full_name AS callee_name,
               (c.caller_user_id = ?) AS is_caller,
               (SELECT COUNT(*) FROM call_participants p WHERE p.call_id = c.id) AS peer_count,
               (SELECT GROUP_CONCAT(u3.full_name SEPARATOR ', ')
                  FROM call_participants p2 JOIN users u3 ON u3.id = p2.user_id
                 WHERE p2.call_id = c.id AND p2.user_id != ?) AS group_peer_names
          FROM call_sessions c
          JOIN users u1 ON u1.id = c.caller_user_id
          LEFT JOIN users u2 ON u2.id = c.callee_user_id
         WHERE (c.caller_user_id = ? OR c.callee_user_id = ? OR EXISTS (
                 SELECT 1 FROM call_participants cp WHERE cp.call_id = c.id AND cp.user_id = ?
               ))
           AND NOT EXISTS (
                 SELECT 1 FROM call_hides ch WHERE ch.call_id = c.id AND ch.user_id = ?
               )
         ORDER BY c.started_at DESC
         LIMIT 100";

$st = db()->prepare($sql);
$st->bind_param('ssssss', $uid, $uid, $uid, $uid, $uid, $uid);
$st->execute();
$rows = $st->get_result()->fetch_all(MYSQLI_ASSOC);
$st->close();

$calls = [];
foreach ($rows as $r) {
    $isCaller = (bool)$r['is_caller'];
    $isGroup = empty($r['callee_user_id']);
    
    if ($isGroup) {
        $peerName = 'গ্রুপ কল (' . ((int)$r['peer_count']) . ' জন)';
        $peerId = null;
    } elseif ($isCaller) {
        $peerName = (string)($r['callee_name'] ?? 'সহকর্মী');
        $peerId = (string)$r['callee_user_id'];
    } else {
        $peerName = (string)($r['caller_name'] ?? 'সহকর্মী');
        $peerId = (string)$r['caller_user_id'];
    }

    $calls[] = [
        'id'              => (string)$r['id'],
        'conversation_id' => (string)$r['conversation_id'],
        'mode'            => (string)$r['mode'],
        'state'           => (string)$r['state'],
        'duration_s'      => (int)$r['duration_s'],
        'end_reason'      => $r['end_reason'],
        'started_at'      => (string)$r['started_at'],
        'connected_at'    => $r['connected_at'],
        'ended_at'        => $r['ended_at'],
        'is_caller'       => $isCaller,
        'is_group'        => $isGroup,
        'peer_name'       => $peerName,
        'peer_id'         => $peerId,
        'caller_name'     => (string)$r['caller_name'],
        'callee_name'     => $r['callee_name'],
        'group_peers'     => $r['group_peer_names'],
    ];
}

json_out([
    'ok'    => true,
    'count' => count($calls),
    'calls' => $calls,
]);
