<?php
/**
 * POST group_members.php  {conversation_id, action:'add'|'remove'|'leave', user_id?}
 * হেডার: Authorization: Bearer <token>
 * → {ok, conversation_id, members:[…]}
 *
 * অনুমতি: `add`/`remove` শুধু সেই গ্রুপের owner/admin, অথবা গ্লোবাল admin।
 * `leave` নিজের জন্য সবাই। গ্রুপ থেকে বের হওয়া সদস্যের **সারি মোছা হয় না** —
 * শুধু `left_at` বসে, তাই "কে কখন কী দেখতে পাক" প্রশ্নের উত্তর থাকে (N-৯/N-১০)
 * এবং তার পাঠানো বার্তাও অটুট থাকে।
 *
 * ⚠️ owner নিজে বের হলে গ্রুপ এতিম হয় না: সবচেয়ে পুরোনো সক্রিয় সদস্যকে
 * owner বানানো হয় (চেক T-১৮-এর এক অংশ)।
 */
require_once __DIR__ . '/_chat_lib.php';

$user  = require_user();
$b     = body();
$convId = substr(trim((string)($b['conversation_id'] ?? '')), 0, 36);
$action = strtolower(trim((string)($b['action'] ?? '')));
$target = strtolower(trim((string)($b['user_id'] ?? '')));
$me     = $user['id'];

if (!in_array($action, ['add', 'remove', 'leave'], true)) {
    fail('ARGS', 'action হয় add | remove | leave', 400);
}
$ctx = chat_membership($user, $convId);
if ($ctx['conversation']['kind'] !== 'group') {
    fail('NOT_GROUP', 'এটি গ্রুপ নয় — direct চ্যাটে সদস্য যোগ-বাদ নেই', 400);
}

$isManager = in_array($ctx['member']['member_role'], ['owner', 'admin'], true)
          || ($user['role'] ?? '') === 'admin';

if ($action === 'leave') {
    $target = $me;
} elseif ($action === 'add') {
    if (!$isManager && $target !== $me) {
        fail('FORBIDDEN', 'গ্রুপে সদস্য যোগ করার অনুমতি নেই', 403);
    }
} else { // remove
    if (!$isManager) {
        fail('FORBIDDEN', 'সদস্য বাদ দেওয়ার অনুমতি নেই', 403);
    }
}
if ($target === '' || !preg_match('/^[0-9a-f-]{36}$/', $target)) {
    fail('ARGS', 'user_id দিন', 400);
}

// লক্ষ্য ইউজার (নাম সিস্টেম-বার্তায় লাগে)
$st = db()->prepare('SELECT id, full_name FROM users WHERE id = ? LIMIT 1');
$st->bind_param('s', $target);
$st->execute();
$tu = $st->get_result()->fetch_assoc();
$st->close();
if (!$tu) {
    fail('NO_USER', 'ব্যক্তি খুঁজে পাওয়া যায়নি', 404);
}

// বর্তমান সদস্যতা (add-এর আগে বের হয়ে থাকলে left_at=NULL করে ফের আনা হয়)
$st = db()->prepare('SELECT member_role, left_at FROM conversation_members
                      WHERE conversation_id = ? AND user_id = ? LIMIT 1');
$st->bind_param('ss', $convId, $target);
$st->execute();
$cur = $st->get_result()->fetch_assoc();
$st->close();

if ($action === 'add' && $cur && empty($cur['left_at'])) {
    json_out(['ok' => true, 'conversation_id' => $convId,
              'members' => chat_members($convId, $me), 'already' => true]);
}
if ($action === 'remove' && (!$cur || !empty($cur['left_at']))) {
    fail('NOT_MEMBER', 'এই ব্যক্তি ইতিমধ্যেই গ্রুপে নাইন', 400);
}
if ($action === 'remove' && ($cur['member_role'] ?? '') === 'owner' && !$isManager) {
    fail('FORBIDDEN', 'owner-কে শুধু গ্লোবাল admin বাদ দিতে পারে', 403);
}

$name  = $user['full_name'];
$tname = $tu['full_name'];
$sys   = '';
$seq   = 0;

db()->begin_transaction();
try {
    if ($action === 'add') {
        chat_add_member($convId, $target, 'member');   // visible_from_seq = এখনকার last_msg_seq
        $sys = $name . ' — ' . $tname . ' কে গ্রুপে যোগ করেছেন';
    } else {
        $rm = db()->prepare('UPDATE conversation_members SET left_at = NOW()
                              WHERE conversation_id = ? AND user_id = ?');
        $rm->bind_param('ss', $convId, $target);
        $rm->execute();
        $rm->close();
        $sys = $action === 'leave'
            ? $tname . ' গ্রুপ থেকে বের হয়ে গেছেন'
            : $name . ' — ' . $tname . ' কে গ্রুপ থেকে বাদ দিয়েছেন';

        // owner চলে গেলে সবচেয়ে পুরোনো সক্রিয় সদস্যকে উত্তরাধিকার
        if (($cur['member_role'] ?? '') === 'owner') {
            $nx = db()->prepare(
                'SELECT user_id FROM conversation_members
                  WHERE conversation_id = ? AND left_at IS NULL
                  ORDER BY joined_at ASC LIMIT 1');
            $nx->bind_param('s', $convId);
            $nx->execute();
            $next = $nx->get_result()->fetch_assoc();
            $nx->close();
            if ($next) {
                $up = db()->prepare('UPDATE conversation_members SET member_role = \'owner\'
                                      WHERE conversation_id = ? AND user_id = ?');
                $nu = $next['user_id'];
                $up->bind_param('ss', $convId, $nu);
                $up->execute();
                $up->close();
            }
        }
    }
    $seq = chat_add_system_message($convId, $me, $sys);
    db()->commit();
} catch (Throwable $e) {
    db()->rollback();
    fail('MEMBER_FAILED', 'সদস্য-পরিবর্তন ব্যর্থ হয়েছে', 500);
}

json_out([
    'ok'              => true,
    'conversation_id' => $convId,
    'system_seq'      => $seq,
    'members'         => chat_members($convId, $me),
]);
