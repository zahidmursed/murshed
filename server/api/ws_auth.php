<?php
/**
 * POST ws_auth.php {conversation_id?}   হেডার: Authorization: Bearer <token>
 * → {ok, user_id, role, conversations:[conv_id,…], allowed?:bool, members?:[…], online_hint}
 *
 * WebSocket সার্ভার (Node) **নিজে কোনো অনুমোদন করে না** — কানেক্টে ও
 * সাবস্ক্রাইবে এই এন্ডপয়েন্টেই জিজ্ঞেস করে। কারণ:
 *  * `auth_tokens`-এর ভাষা PHP-side (মেয়াদ, রিভোক) — এক সত্য-উৎস রাখতে
 *  * Node MySQL ছোঁয়া না (PLAN §৪.৪, ফিক্স F7)
 *  * "কে কোন কথোপকথনে আছে" = অনুমোদন-সিদ্ধান্ত, সেটা PHP-তেই থাকে (§৪.১)
 *
 * `members[]` (সদ্য): `conversation_id` দিলে সেই কথোপকথনের বর্তমান সদস্যদের
 * user_id-তালিকা — Node কল-সিগন্যালের গন্তব্য (`to`) এই তালিকায় আছে কি না
 * তাই যাচাই করে, নিজে কোনো সিদ্ধান্ত নেয় না।
 *
 * টোকেন কখনো URL-এ যায় না (Apache access-log-এ লিপিবদ্ধ হতো) — শুধু হেডারে।
 */
require_once __DIR__ . '/_call_lib.php';

$user = require_user();
$b    = body();

// V3 #৫৯: ব্রাউজার-উৎস যাচাই (Node হ্যান্ডশেকের `Origin` এখানে পাঠায়)।
// **`origin` না-আসাই স্বাভাবিক** — নেটিভ (Flutter) ক্লায়েন্ট Origin পাঠায় না,
// তাই সেটি অনুমোদিত; ভুল-ডোমেইনের স্ট্রিং এলেই ৪০৩।
$origin = (isset($b['origin']) && is_string($b['origin'])) ? $b['origin'] : '';
if (!ws_origin_ok($origin)) {
    fail('BAD_ORIGIN', 'এই ডোমেইন থেকে সংযোগ চলবে না', 403);
}

$ids = db()->prepare(
    'SELECT conversation_id FROM conversation_members
      WHERE user_id = ? AND left_at IS NULL');
$uid = $user['id'];
$ids->bind_param('s', $uid);
$ids->execute();
$convs = [];
foreach ($ids->get_result() as $r) {
    $convs[] = $r['conversation_id'];
}
$ids->close();

$out = [
    'ok'           => true,
    'user_id'      => $uid,
    'role'         => $user['role'],
    'conversations' => $convs,
    // Node-এর ping/pong টাইমআউট এই মান থেকেই সাজানো থাকে (সংগ্রাম-মুক্ত)
    'presence_seconds' => CHAT_PRESENCE_MINUTES * 60,
    // পুনঃসংযোগে হারানো রিং ফেরানো (সার্ভার-পাশের সমাধান, APK-নিরপেক্ষ)।
    // সকেট Doze/নেট-হাতবদলে কাটার ফাঁকে আসা `ring` আগে চিরতরে হারাত;
    // Node `ready`-র পরে এগুলোই পাঠায় (server.js)।
    'pending_rings' => call_pending_rings_for($uid),
];

$conv = substr(trim((string)($b['conversation_id'] ?? '')), 0, 36);
if ($conv !== '') {
    // allowed = সদস্যপদ থাকলে (chat_membership 403 দিলে এই রেসপন্সে আসে না —
    // Node সেটিকেই "না" বলে বুঝবে)
    chat_membership($user, $conv);
    $out['allowed'] = true;
    $out['conversation_id'] = $conv;

    // এই কথোপকথনের বর্তমান সদস্যেরা — Node কল-সিগন্যালের `to` এদের মধ্যে
    // থাকলেই কেবল পাঠায় (সদস্যপদের সিদ্ধান্ত PHP-তেই, §৪.১)
    $mem = db()->prepare(
        'SELECT user_id FROM conversation_members
          WHERE conversation_id = ? AND left_at IS NULL');
    $mem->bind_param('s', $conv);
    $mem->execute();
    $members = [];
    foreach ($mem->get_result() as $row) {
        $members[] = $row['user_id'];
    }
    $mem->close();
    $out['members'] = $members;
}

json_out($out);
