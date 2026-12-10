<?php
/**
 * POST conversations_open.php  {peer_user_id | peer_email | conversation_id}
 * হেডার: Authorization: Bearer <token>
 * → {ok, conversation:{id,kind,title,members,…}}
 *
 * একই জোড়ার কথোপকথন আগে থেকে থাকলে সেটিই ফেরত দেয় — নতুন কখনো দ্বিতীয়
 * thread খোলে না (`uq_conv_pair`)। নিজের সাথে খোলা যায় না।
 */
require_once __DIR__ . '/_chat_lib.php';

$user = require_user();
$b    = body();

// আগে-তৈরি conv আইডি দিলে শুধু দেখে নেয় (সদস্য না থাকলে 403)
$convId = substr(trim((string)($b['conversation_id'] ?? '')), 0, 36);
if ($convId !== '') {
    $m = chat_membership($user, $convId);
    json_out([
        'ok'          => true,
        'conversation' => [
            'id'    => $m['conversation']['id'],
            'kind'  => $m['conversation']['kind'],
            'title' => $m['conversation']['title'],
            'peers' => chat_members($convId, $user['id']),
        ],
    ]);
}

$peerId = substr(trim((string)($b['peer_user_id'] ?? '')), 0, 36);
if ($peerId === '') {
    $email = strtolower(trim((string)($b['peer_email'] ?? '')));
    if ($email === '' || strlen($email) > 190) {
        fail('ARGS', 'peer_user_id বা peer_email দিন', 400);
    }
    $row = null;
    try {
        $st = db()->prepare('SELECT id FROM users
                              WHERE email = ? AND archived_at IS NULL AND is_suspended = 0
                              LIMIT 1');
        $st->bind_param('s', $email);
        $st->execute();
        $row = $st->get_result()->fetch_assoc();
        $st->close();
    } catch (Throwable $e) {
        $st = db()->prepare('SELECT id FROM users WHERE email = ? LIMIT 1');
        $st->bind_param('s', $email);
        $st->execute();
        $row = $st->get_result()->fetch_assoc();
        $st->close();
    }
    if (!$row) {
        fail('NO_USER', 'এই ইমেইলের ইউজার নেই', 404);
    }
    $peerId = $row['id'];
}

$conv = chat_open_direct($user['id'], $peerId);
json_out([
    'ok' => true,
    'conversation' => [
        'id'    => $conv['id'],
        'kind'  => $conv['kind'],
        'title' => $conv['title'] ?? null,
        'peers' => chat_members($conv['id'], $user['id']),
    ],
]);
