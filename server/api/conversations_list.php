<?php
/**
 * GET conversations_list.php
 * হেডার: Authorization: Bearer <token>
 * → {ok, me:{id,name}, conversations:[{id,kind,title,peers,preview,last_seq,
 *      unread,read_seq,peer_read,online:[user_id,…]}]}
 *
 * অ্যাপের "বার্তা" তালিকা এই একটাই কল থেকে ভরে — প্রিভিউ ও unread আলাদা
 * কল নয়, তাই প্রতি পুলে N+1 কুয়েরি হয় না (সদস্য-টেবিল ছোট: direct ২, গ্রুপে
 * কয়েকজন)।
 *
 * `online` P১-এ **আনুমানিক**: `auth_tokens.last_seen_at` শেষ ৫ মিনিটে স্পর্শ
 * হয়েছে কি না। প্রকৃত presence P২-এর WebSocket সকেট-টেবিল থেকে আসবে
 * (PLAN §৪.৩) — UI-তে সেটা "সদ্যসক্রিয়" হিসেবেই দেখানো হয়।
 */
require_once __DIR__ . '/_chat_lib.php';

$user = require_user();
$uid  = $user['id'];

// ১) আমার সক্রিয় কথোপকথন + পড়া অবস্থান
$st = db()->prepare(
    'SELECT c.id, c.kind, c.title, c.user_a, c.user_b, c.last_msg_seq,
            cm.visible_from_seq, COALESCE(cr.read_seq, 0) AS read_seq,
            (SELECT COALESCE(MAX(cr2.read_seq), 0)
               FROM conversation_reads cr2
              WHERE cr2.conversation_id = c.id AND cr2.user_id <> ?) AS peer_read
       FROM conversation_members cm
       JOIN conversations c ON c.id = cm.conversation_id
       LEFT JOIN conversation_reads cr ON cr.conversation_id = c.id AND cr.user_id = ?
      WHERE cm.user_id = ? AND cm.left_at IS NULL
      ORDER BY c.last_msg_seq DESC, c.created_at DESC
      LIMIT 100');
$st->bind_param('sss', $uid, $uid, $uid);
$st->execute();
$convs = [];
foreach ($st->get_result() as $r) {
    $convs[$r['id']] = [
        'id'         => $r['id'],
        'kind'       => $r['kind'],
        'title'      => $r['title'],
        'last_seq'   => (int)$r['last_msg_seq'],
        'read_seq'   => (int)$r['read_seq'],
        'visible'    => (int)$r['visible_from_seq'],
        // ১-to-১-এ "ওপাশ পড়েছে" (✓✓) এর জন্য; গ্রুপে এটি "কেউ একজন পড়েছে"
        // বোঝায়, তাই UI শুধু direct কথোপকথনেই ব্যবহার করে
        'peer_read'  => (int)$r['peer_read'],
        'peers'      => [],
        'unread'     => 0,
        'preview'    => null,
        'preview_at' => null,
        'preview_from' => null,
    ];
}
$st->close();

if ($convs) {
    $ids  = array_keys($convs);
    $in   = implode(',', array_fill(0, count($ids), '?'));
    $tt   = str_repeat('s', count($ids));

    // ২) সদস্য (names) — এক কুয়েরিতে সব conv-এর
    $s2 = db()->prepare(
        "SELECT m.conversation_id, u.id, u.full_name, u.role, m.member_role
           FROM conversation_members m JOIN users u ON u.id = m.user_id
          WHERE m.conversation_id IN ($in) AND m.left_at IS NULL
          ORDER BY m.joined_at");
    $s2->bind_param($tt, ...$ids);
    $s2->execute();
    $allMemberIds = [];
    foreach ($s2->get_result() as $r) {
        $cid = $r['conversation_id'];
        if (!isset($convs[$cid])) continue;
        $convs[$cid]['peers'][] = [
            'id'     => $r['id'],
            'name'   => $r['full_name'],
            'role'   => $r['role'],
            'm_role' => $r['member_role'],
            'is_me'  => $r['id'] === $uid,
        ];
        $allMemberIds[$r['id']] = true;
    }
    $s2->close();

    // ৩) শেষ বার্তার প্রিভিউ (প্রতি conv-এর last_msg_seq-এর সারি)
    //    "শুধু আমার ফোনে লুকানো" (`message_hides`) বার্তার লেখা তালিকার
    //    প্রিভিউতেও যেন না ওঠে — নাহলে থ্রেডে লুকানো বার্তা লিস্টে দেখাত।
    $s3 = db()->prepare(
        "SELECT m.conversation_id, m.body, m.kind, m.author_user_id, m.created_at,
                m.deleted_at
           FROM messages m
           JOIN conversations c ON c.id = m.conversation_id AND m.seq = c.last_msg_seq
          WHERE m.conversation_id IN ($in)
            AND NOT EXISTS (SELECT 1 FROM message_hides h
                             WHERE h.message_id = m.id AND h.user_id = ?)");
    $ids3 = $ids;
    $ids3[] = $uid;
    $tt3 = $tt . str_repeat('s', 1);
    $s3->bind_param($tt3, ...$ids3);
    $s3->execute();
    foreach ($s3->get_result() as $r) {
        $cid = $r['conversation_id'];
        if (!isset($convs[$cid]) || !empty($r['deleted_at'])) continue;
        if ($r['kind'] === 'attachment') {
            $convs[$cid]['preview'] = '📎 ফাইল';
        } elseif ($r['kind'] === 'system') {
            $convs[$cid]['preview'] = $r['body'];
        } else {
            $convs[$cid]['preview'] = mb_substr((string)$r['body'], 0, 120);
        }
        $convs[$cid]['preview_at']   = $r['created_at'];
        $convs[$cid]['preview_from'] = $r['author_user_id'];
    }
    $s3->close();

    // ৪) unread — নিজের বার্তা বাদে, পড়া seq-এর উপরে, দৃশ্যতার ভেতরে
    $s4 = db()->prepare(
        "SELECT m.conversation_id, COUNT(*) AS n
           FROM messages m
           JOIN conversation_members cm
             ON cm.conversation_id = m.conversation_id AND cm.user_id = ?
            AND cm.left_at IS NULL AND m.seq > cm.visible_from_seq
           LEFT JOIN conversation_reads cr
             ON cr.conversation_id = m.conversation_id AND cr.user_id = ?
          WHERE m.conversation_id IN ($in)
            AND m.author_user_id <> ? AND m.deleted_at IS NULL AND m.kind <> 'system'
            AND m.seq > COALESCE(cr.read_seq, 0)
          GROUP BY m.conversation_id");
    $p4 = array_merge([$uid, $uid], $ids, [$uid]);
    $s4->bind_param('ss' . $tt . 's', ...$p4);
    $s4->execute();
    foreach ($s4->get_result() as $r) {
        $cid = $r['conversation_id'];
        if (isset($convs[$cid])) $convs[$cid]['unread'] = (int)$r['n'];
    }
    $s4->close();

    // ৫) presence (আনুমানিক — উপরের ডকব্লক দেখুন)
    $online = chat_online_user_ids(array_keys($allMemberIds));
    foreach ($convs as $cid => $c) {
        $peers = [];
        foreach ($c['peers'] as $p) {
            if (!$p['is_me']) $peers[] = $p['id'];
        }
        $convs[$cid]['online'] = array_values(array_intersect($peers, $online));
        // direct-এ title নেই → প্রতিপক্ষের নামই শিরোনাম
        if ($c['kind'] === 'direct') {
            $names = array_column(array_filter($c['peers'], fn($p) => !$p['is_me']), 'name');
            $convs[$cid]['title'] = $names ? $names[0] : 'কথোপকথন';
        }
    }
}

json_out([
    'ok'            => true,
    'me'            => ['id' => $uid, 'name' => $user['full_name'], 'role' => $user['role']],
    'presence_minutes' => CHAT_PRESENCE_MINUTES,
    'conversations' => array_values($convs),
]);
