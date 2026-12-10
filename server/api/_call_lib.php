<?php
/**
 * api/_call_lib.php — অডিও কলের অবস্থা-যন্ত্র (P৪)।
 *
 * সিগন্যালিং (SDP/ICE) এখানে আসে না — সেটি WebSocket-এর ভেতরেই ক্ষণস্থায়ী;
 * DB-তে থাকে শুধু "কে কাকে ডাকলো, কখন ধরলো, কতক্ষণ চললো, কেন শেষ"।
 *
 * **রূপান্তর-মানচিত্র** এখানেই এক সত্য-উৎস: ফোন/ব্রাউজার যে-ক্রমেই ইভেন্ট
 * পাঠাক, অবস্থা কেবল ঘোষিত পথেই এগোয় (phone → declined after active ইত্যাদি
 * অস্বীকৃত) — ফলে রেকর্ড বিশৃঙ্খল হয় না।
 */
declare(strict_types=1);

require_once __DIR__ . '/_chat_lib.php';
// গ্রুপ-রিং আউটবক্স Pusher-এ নোটিশ দেয় (শেয়ার্ড হোস্টিংয়ে Node নেই)।
// লাইব্রেরিটি শুধু config-এর CONST পড়ে; চালু না-থাকলে সব কল নো-অপ।
require_once __DIR__ . '/_pusher_lib.php';

/** রিং কত সেকেন্ড পরে স্বয়ংক্রিয়ভাবে 'missed'। */
const CALL_RING_TIMEOUT   = 45;
/** একটি কল সর্বোচ্চ কত সেকেন্ড (ক্র্যাশ-করা 'active' আটকে যায় না)। */
const CALL_MAX_SECONDS    = 3600;
/**
 * গ্রুপ কলে সর্বোচ্চ কতজন (P৯ mesh): ডাকিনীসহ **৪**।
 * কেন ৪: mesh-এ প্রত্যেকের ≤৩টি ডাউনলিংক/আপলিংক স্ট্রিম — তার বেশি হলে
 * সাধারণ স্কুল-ফোনে অডিও ল্যাগ/গরম হওয়ার ঝুঁকি (SFU = D-৫ সিদ্ধান্ত, এখন নেই)।
 */
const CALL_MAX_PEERS      = 4;

/** প্রতি-অংশগ্রহণকারীর বৈধ রাজ্য-পথ (`call_participants.state`)। */
const CALL_PEER_TRANSITIONS = [
    'ringing'  => ['active', 'declined', 'missed', 'left'],
    'active'   => ['left'],
    'declined' => [], 'missed' => [], 'left' => [],
];

/** এই সেশন কি গ্রুপ কল? (১-to-১-এ `callee_user_id` সবসময় ভরা থাকে) */
function call_is_group(?array $session): bool
{
    if ($session === null) { return false; }
    $callee = (string)($session['callee_user_id'] ?? '');
    return $callee === '';
}

/** কলের সব অংশগ্রহণকারী (creator প্রথমে)। */
function call_participants(string $callId): array
{
    $st = db()->prepare(
        'SELECT user_id, role, state, joined_at, left_at, end_reason
           FROM call_participants WHERE call_id = ?
          ORDER BY (role = \'creator\') DESC, joined_at IS NULL, user_id');
    $st->bind_param('s', $callId);
    $st->execute();
    $rows = $st->get_result()->fetch_all(MYSQLI_ASSOC);
    $st->close();
    return $rows;
}

/** কলটিতে কারা আছেন (সদস্যপদ-যাচাইয়ে দরকার)। */
function call_participant_ids(string $callId): array
{
    $out = [];
    foreach (call_participants($callId) as $p) { $out[] = (string)$p['user_id']; }
    return $out;
}

/** এই ইউজার এই কলের পক্ষ? (গ্রুপে participant-টেবিলই আসল তালিকা) */
function call_is_member(array $session, string $userId): bool
{
    if ((string)$session['caller_user_id'] === $userId) { return true; }
    if ((string)($session['callee_user_id'] ?? '') === $userId) { return true; }
    $st = db()->prepare('SELECT 1 FROM call_participants WHERE call_id = ? AND user_id = ? LIMIT 1');
    $cid = (string)$session['id'];
    $st->bind_param('ss', $cid, $userId);
    $st->execute();
    $yes = $st->get_result()->fetch_row() !== null;
    $st->close();
    return $yes;
}

/**
 * গ্রুপ কলের অংশগ্রহণকারী সারি বসানো।
 *
 * creator-এর সারি `active` — তিনি ডেকেই কলে আছেন; আমন্ত্রিতরা `ringing`-এ শুরু
 * হয় (ধরা/অস্বীকৃতি/টাইমআউটে বদলায়)। সমগ্র সেশনের অবস্থা কিন্তু **আমন্ত্রিতদের**
 * ওপর নির্ভর করে (§3), তাই `active` গুনতে creator বাদ দেওয়া হয়।
 */
function call_add_participants(string $callId, string $creator, array $invited): int
{
    $seen = [$creator => true];
    $rows = [[$creator, 'creator']];
    foreach ($invited as $uid) {
        $uid = trim((string)$uid);
        if ($uid === '' || isset($seen[$uid])) { continue; }
        $seen[$uid] = true;
        $rows[] = [$uid, 'invited'];
    }
    $st = db()->prepare(
        'INSERT INTO call_participants (call_id, user_id, role, state, joined_at)
         VALUES (?, ?, ?, IF(? = \'creator\', \'active\', \'ringing\'),
                 IF(? = \'creator\', NOW(), NULL))');
    $n = 0;
    foreach ($rows as $r) {
        $uid = $r[0]; $role = $r[1];
        $st->bind_param('sssss', $callId, $uid, $role, $role, $role);
        if ($st->execute()) { $n++; }
    }
    $st->close();
    return $n;
}

/**
 * গ্রুপ কলের সামগ্রিক অবস্থা নির্ণয় (§৩-এর নিয়ম, ইডেম্পোটেন্ট):
 *
 *   creator চলে গেলে         → `ended` (`hangup`)   — বাকি সব `left`
 *   কারো একজন active          → `active` (প্রথমবার `connected_at`)
 *   কেউ active/ringing নেই,
 *     সবাই declined           → `declined`
 *     সবাই missed             → `missed`
 *     বাকি সব left/declined   → `ended` (`all_left`)
 *   নাহলে                    → `ringing`-ই থাকে (অপেক্ষমাণ)
 *
 * চূড়ান্ত অবস্থা কখনো খোলা হয় না (অডিট-অখণ্ডতা)। ১-to-১ কলে এই ফাংশন
 * কিছু করে না — সেগুলোর পুরোনো `call_state.php` পথই চলতে থাকে।
 */
function call_resolve_session(string $callId, string $byUserId): array
{
    $s = call_row($callId);
    if ($s === null || !call_is_group($s)) { return $s ?: []; }
    if (call_is_final((string)$s['state'])) { return $s; }

    $parts = call_participants($callId);
    $creator = null; $active = 0; $ringing = 0; $declined = 0; $missed = 0; $left = 0;
    foreach ($parts as $p) {
        if ((string)$p['role'] === 'creator') {
            // ডাকিনী তো শুরু থেকেই কলে আছেন — সামগ্রিক অবস্থা **আমন্ত্রিতদের**
            // ওপরই নির্ভর করে (নইলে create-এর সাথেই 'active' হয়ে যেত)
            $creator = $p;
            continue;
        }
        switch ((string)$p['state']) {
            case 'active':   $active++;   break;
            case 'ringing':  $ringing++;  break;
            case 'declined': $declined++; break;
            case 'missed':   $missed++;   break;
            case 'left':     $left++;     break;
        }
    }

    $target = null; $reason = null;
    if ($creator !== null && (string)$creator['state'] === 'left') {
        $target = 'ended'; $reason = 'hangup';
    } elseif ($active > 0) {
        $target = 'active';
    } elseif ($ringing > 0) {
        return $s;                                  // কেউ এখনো ডাক পাচ্ছে
    } elseif ($declined > 0 && $missed === 0 && $left === 0) {
        $target = 'declined';
    } elseif ($missed > 0 && $declined === 0) {
        $target = 'missed';  $reason = 'ring_timeout';
    } elseif ($active === 0 && ($left > 0 || $declined > 0 || $missed > 0)) {
        $target = 'ended';   $reason = 'all_left';
    } else {
        return $s;
    }

    $from = (string)$s['state'];
    if ($target === $from) { return $s; }
    if (!call_transition_ok($from, $target)) { return $s; }   // মানচিত্র-বহির্ভূত: ছোঁবে না

    $up = db()->prepare(
        'UPDATE call_sessions SET state = ?,
                connected_at = COALESCE(connected_at, IF(? = \'active\', NOW(), NULL)),
                ended_at = IF(? IN (\'ended\',\'declined\',\'missed\',\'failed\'), NOW(), ended_at),
                duration_s = IF(? = \'ended\',
                              COALESCE(TIMESTAMPDIFF(SECOND, connected_at, NOW()), 0), duration_s),
                end_reason = COALESCE(NULLIF(?, \'\'), end_reason)
          WHERE id = ? AND state = ?');
    $fin = in_array($target, ['ended', 'declined', 'missed', 'failed'], true) ? $target : '';
    $up->bind_param('sssssss', $target, $target, $target, $target, $reason, $callId, $from);
    $up->execute();
    $changed = $up->affected_rows;
    $up->close();
    if ($changed > 0) {
        call_event($callId, $from, $target, $byUserId);
        if ($target === 'ended' || $target === 'canceled' || $target === 'failed') {
            call_peer_forget_all($callId, 'left');    // সবার রেকর্ড বন্ধ
        }
    }
    return call_row($callId) ?: $s;
}

/** সব অসমাপ্ত participant সারিকে এক অবস্থায় নেওয়া (কল শেষ হলে)। */
function call_peer_forget_all(string $callId, string $as): void
{
    $st = db()->prepare(
        'UPDATE call_participants
            SET state = ?, left_at = COALESCE(left_at, NOW())
          WHERE call_id = ? AND state IN (\'ringing\',\'active\')');
    $st->bind_param('ss', $as, $callId);
    $st->execute();
    $st->close();
}

/**
 * প্রতি-অংশগ্রহণকারীর অবস্থা বদল (নিজের জন্যই কেবল — API-তেই তা যাচাই হয়)।
 * ফেরত: [ok(bool), message(string), peer(array|null)]
 */
function call_peer_set(string $callId, string $userId, string $to, ?string $reason = null): array
{
    $st = db()->prepare('SELECT role, state FROM call_participants
                          WHERE call_id = ? AND user_id = ? LIMIT 1');
    $st->bind_param('ss', $callId, $userId);
    $st->execute();
    $peer = $st->get_result()->fetch_assoc();
    $st->close();
    if (!$peer) { return [false, 'NOT_PARTICIPANT', null]; }

    $from = (string)$peer['state'];
    if ($from === $to) { return [true, 'deduped', $peer]; }              // ডুপ-ইভেন্ট নির্বাপিত
    if (!in_array($to, CALL_PEER_TRANSITIONS[$from] ?? [], true)) {
        return [false, "BAD_TRANSITION($from→$to)", $peer];
    }
    $up = db()->prepare(
        'UPDATE call_participants
            SET state = ?,
                joined_at = IF(? = \'active\', COALESCE(joined_at, NOW()), joined_at),
                left_at   = IF(? IN (\'left\',\'declined\',\'missed\'), COALESCE(left_at, NOW()), left_at),
                end_reason = COALESCE(NULLIF(?, \'\'), end_reason)
          WHERE call_id = ? AND user_id = ? AND state = ?');
    $up->bind_param('sssssss', $to, $to, $to, $reason, $callId, $userId, $from);
    $up->execute();
    $hit = $up->affected_rows;
    $up->close();
    if ($hit === 0) { return [true, 'deduped', null]; }   // কেউ আগেই বদলে দিয়েছে
    return [true, 'ok', null];
}


const CALL_TRANSITIONS = [
    'ringing'  => ['active', 'declined', 'missed', 'canceled', 'failed'],
    'active'   => ['ended', 'failed'],
    'declined' => [], 'missed' => [], 'canceled' => [], 'ended' => [], 'failed' => [],
];

/** চূড়ান্ত অবস্থা? (এর পরে আর কোনো রূপান্তর নেই) */
function call_is_final(string $state): bool
{
    return empty(CALL_TRANSITIONS[$state]);
}

/** বৈধ রূপান্তর? */
function call_transition_ok(string $from, string $to): bool
{
    return in_array($to, CALL_TRANSITIONS[$from] ?? [], true);
}

/**
 * পুরোনো রিং/কল স্বয়ংক্রিয়ভাবে শেষ করা (প্যারা-মিরো-রক্ষা)।
 *
 * ফোন ক্র্যাশ/নেট ছিঁড়ে গেলে 'ringing' বা 'active' সারি চিরকাল খোলা থাকত —
 * তাতে সেই ইউজার স্থায়ী 'BUSY' হত। প্রতি create/state-এ আগে এটা চালানো হয়।
 *
 * P৯-এর পর এটি **গ্রুপ কলও সামলায়**: অংশগ্রহণকারী-সারিও একই টাইমআউটে `missed`,
 * তারপর সামগ্রিক অবস্থা `call_resolve_session()` দিয়ে আবার হিসাব হয় (ইডেম্পোটেন্ট)।
 */
function call_expire_stale(string $userId): void
{
    $inScope = '(caller_user_id = ? OR callee_user_id = ?
                 OR id IN (SELECT call_id FROM call_participants WHERE user_id = ?))';

    $st = db()->prepare(
        "UPDATE call_sessions
            SET state = 'missed', ended_at = NOW(), end_reason = 'ring_timeout'
          WHERE state = 'ringing'
            AND started_at < DATE_SUB(NOW(), INTERVAL ? SECOND)
            AND $inScope");
    $ttl = CALL_RING_TIMEOUT;
    $st->bind_param('isss', $ttl, $userId, $userId, $userId);
    $st->execute();
    $st->close();

    $st = db()->prepare(
        "UPDATE call_sessions
            SET state = 'failed', ended_at = NOW(), end_reason = 'max_duration',
                duration_s = TIMESTAMPDIFF(SECOND, connected_at, NOW())
          WHERE state = 'active'
            AND connected_at < DATE_SUB(NOW(), INTERVAL ? SECOND)
            AND $inScope");
    $max = CALL_MAX_SECONDS;
    $st->bind_param('isss', $max, $userId, $userId, $userId);
    $st->execute();
    $st->close();

    // অংশগ্রহণকারী-সারি: রিং-টাইমআউট হওয়া মানুষদের `missed` (সেশন active থাকলেও)
    $st = db()->prepare(
        'UPDATE call_participants p JOIN call_sessions s ON s.id = p.call_id
            SET p.state = \'missed\', p.left_at = COALESCE(p.left_at, NOW()),
                p.end_reason = \'ring_timeout\'
          WHERE p.state = \'ringing\'
            AND s.started_at < DATE_SUB(NOW(), INTERVAL ? SECOND)
            AND p.user_id = ?');
    $st->bind_param('is', $ttl, $userId);
    $st->execute();
    $st->close();

    // শেষ হওয়া সেশনের বাকি সারিগুলোও একই অবস্থায় (গ্রুপে দরকার: একজন সুইপ
    // করলেই বাকি সবার আটকে-থাকা 'ringing'/'active' সারি বন্ধ হয়)
    $st = db()->prepare(
        'UPDATE call_participants p JOIN call_sessions s ON s.id = p.call_id
            SET p.state = CASE
                    WHEN p.state = \'active\' THEN \'left\'
                    WHEN s.state IN (\'missed\',\'declined\') THEN s.state
                    ELSE \'left\' END,
                p.left_at = COALESCE(p.left_at, NOW()),
                p.end_reason = COALESCE(p.end_reason, s.end_reason)
          WHERE s.state IN (\'ended\',\'missed\',\'declined\',\'canceled\',\'failed\')
            AND p.state IN (\'ringing\',\'active\')
            AND (s.caller_user_id = ? OR s.callee_user_id = ?
                 OR EXISTS (SELECT 1 FROM call_participants q
                             WHERE q.call_id = s.id AND q.user_id = ?))');
    $st->bind_param('sss', $userId, $userId, $userId);
    $st->execute();
    $st->close();

    // গ্রুপ সেশনের সামগ্রিক অবস্থা আবার হিসাব (ইডেম্পোটেন্ট; ১-to-৬ স্পর্শ করে না)
    $res = db()->prepare(
        "SELECT id FROM call_sessions
          WHERE state IN ('ringing','active')
            AND (caller_user_id = ? OR callee_user_id = ?
                 OR id IN (SELECT call_id FROM call_participants WHERE user_id = ?))");
    $res->bind_param('sss', $userId, $userId, $userId);
    $res->execute();
    $ids = [];
    foreach ($res->get_result() as $r) { $ids[] = (string)$r['id']; }
    $res->close();
    foreach ($ids as $cid) { call_resolve_session($cid, $userId); }
}

/** এই ইউজারের এখন খোলা (ringing/active) কল — থাকলে সারি, নইলে null।
 *  গ্রুপ কলে `callee_user_id` খালি, তাই participant-সারিও হিসাবে আসে। */
function call_open_session(string $userId): ?array
{
    $st = db()->prepare(
        "SELECT * FROM call_sessions
          WHERE state IN ('ringing','active')
            AND (caller_user_id = ? OR callee_user_id = ?
                 OR id IN (SELECT call_id FROM call_participants WHERE user_id = ?))
          ORDER BY started_at DESC LIMIT 1");
    $st->bind_param('sss', $userId, $userId, $userId);
    $st->execute();
    $row = $st->get_result()->fetch_assoc();
    $st->close();
    return $row ?: null;
}

function call_row(string $callId): ?array
{
    $st = db()->prepare('SELECT * FROM call_sessions WHERE id = ? LIMIT 1');
    $st->bind_param('s', $callId);
    $st->execute();
    $row = $st->get_result()->fetch_assoc();
    $st->close();
    return $row ?: null;
}

/** অবস্থা-পরিবর্তনের ছাপ (`call_events`)। */
function call_event(string $callId, string $from, string $to, string $byUserId): void
{
    $st = db()->prepare('INSERT INTO call_events (call_id, from_state, to_state, by_user_id, at)
                         VALUES (?, ?, ?, ?, NOW())');
    $st->bind_param('ssss', $callId, $from, $to, $byUserId);
    $st->execute();
    $st->close();
}

/**
 * গ্লোবাল সূপ — সব ইউজারের আটকে-থাকা ringing/active সেশন শেষ করে দেয়
 *
 * `call_expire_stale()` **লেজি**: সেটি তখনই চলে যখন সংশ্লিষ্ট ইউজার নিজে কোনো
 * কল-API ডাকে। ফলে ফোন নেট ছেড়ে দিলে (বা রিয়েলটাইম সার্ভার মরে গেলে) একটি
 * `ringing` সারি ঘণ্টার পর ঘণ্টা লগে ঝুলে থাকে — অ্যাডমিন-কার্ডে "কল চলছে"
 * দেখায়, আর ওই ইউজারের পরের কল-অনুরোধ পর্যন্ত সেটি `BUSY` হিসাবেই গণ্য হয়।
 * Node সার্ভার নিয়মিত (ডিফল্ট ২ মিনিট) এই ফাংশনটিকে `realtime_sweep.php`
 * দিয়ে ডাকে, তাই অবস্থা সার্ভার-ঘড়িতেই ঠিক হয়ে যায়।
 *
 * প্রতি-ইউজার সূপেই পুরোনো লজিক পুনর্ব্যবহার হয় (ডুপ্লিকেট SQL নয়) — সেটি
 * গেটে (K13/K14, G15) প্রমাণিত।
 *
 * @return array {users, ringing_before, ringing_after, active_before, active_after}
 */
function call_expire_all_stale(): array
{
    $count = function (string $state): int {
        $r = db()->prepare('SELECT COUNT(*) c FROM call_sessions WHERE state = ?');
        $r->bind_param('s', $state);
        $r->execute();
        $c = (int)$r->get_result()->fetch_assoc()['c'];
        $r->close();
        return $c;
    };
    $ringBefore = $count('ringing');
    $activeBefore = $count('active');

    // যেসব ইউজারের কোনো-না-কোনো খোলা সেশন জড়িত (গ্রুপে participant-সারি থেকেও)
    $rows = db()->query(
        "SELECT DISTINCT u FROM (
            SELECT caller_user_id AS u FROM call_sessions WHERE state IN ('ringing','active')
            UNION SELECT callee_user_id FROM call_sessions
              WHERE state IN ('ringing','active') AND callee_user_id IS NOT NULL
            UNION SELECT p.user_id FROM call_participants p
              JOIN call_sessions s ON s.id = p.call_id
             WHERE s.state IN ('ringing','active')
         ) t WHERE u IS NOT NULL AND u <> ''");
    $users = 0;
    if ($rows) {
        foreach ($rows as $r) {
            $uid = (string)$r['u'];
            if ($uid === '') { continue; }
            call_expire_stale($uid);
            $users++;
        }
        $rows->close();
    }

    return [
        'users'          => $users,
        'ringing_before' => $ringBefore,
        'ringing_after'  => $count('ringing'),
        'active_before'  => $activeBefore,
        'active_after'   => $count('active'),
    ];
}

/**
 * গ্রুপ ডাকের **টেকসই রিং** — আমন্ত্রিত প্রত্যেকের জন্য `call_signals`-এ
 * `ring` সারি, আর Pusher-এ এক নোটিশ (শেয়ার্ড হোস্টিং)।
 *
 * **কেন (মাপা ২০২৬-১১-০৭):** গ্রুপ কলে ৪ জনের সেশন তৈরি হলো, অথচ ৩ জন
 * আমন্ত্রিতই `ring_timeout`/`missed` — `joined_at` NULL। কারণ ডাকের রিং-ফ্রেম
 * **শুধু ডাকিনীর ws সকেট দিয়ে** যেত; যাদের সকেট ওই মুহূর্তে Doze/বিচ্ছিন্ন বা
 * reconnect-এর ফাঁকে, তাদের কাছে রিং পৌঁছানোর কোনো টেকসই পথই ছিল না
 * (ring→ws-এ পাঠানো, ব্যর্থ হলে ডিভাইসের ভেতরেই নষ্ট — আউটবক্সে কিছুই জমত না)।
 *
 * এখন রিং **সার্ভারেই** আউটবক্সে বসে, তাই:
 *  * Node টেইল `realtime_tail.php` থেকে সকেট-থাকা গন্তব্যে পাঠায়,
 *  * পোলিং/Pusher-ক্লায়েন্ট `call_signals_pull.php` থেকে পায়,
 *  * পুনঃসংযোগে `ws_auth.php`-এর `pending_rings` (নিচের ফাংশন) মিস-করা
 *    রিং ফিরিয়ে দেয় — পুরোনো APK-ও কিছু বদলাতে হয় না।
 *
 * `payload` = ws-ফ্রেমের বাকি চাবি (`group`, `creator`, `mode`, `invited`) —
 * `realtime_tail`/`call_signals_pull` MERGE করে **হুবহু** ws-ফ্রেম বানায়, তাই
 * ক্লায়েন্টের একই `handleSignal()` পথ চলে। ডুপ-রিং নিরাপদ: `CallMachine`
 * একই `call_id`+`incomingRinging` পেলে নতুন কিছু করে না।
 *
 * @return int কতটি সারি বসালো (গেট/ডায়াগনস্টিকের জন্য)
 */
function call_ring_outbox(string $callId, string $convId, string $callerId,
                          string $mode, array $invited): int
{
    $invited = array_values(array_unique(array_filter(array_map('strval', $invited))));
    if ($invited === [] || $callId === '' || $convId === '') { return 0; }

    $payload = json_encode([
        'group'   => 1,
        'creator' => $callerId,
        'mode'    => $mode,
        'invited' => $invited,
    ], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    if ($payload === false) { return 0; }

    $event = 'ring';
    $st = db()->prepare('INSERT INTO call_signals
                           (call_id, conversation_id, to_user_id, event, actor_user_id, payload)
                         VALUES (?, ?, ?, ?, ?, ?)');
    $n = 0;
    foreach ($invited as $to) {
        if ($to === '' || $to === $callerId) { continue; }
        $st->bind_param('ssssss', $callId, $convId, $to, $event, $callerId, $payload);
        try { if ($st->execute()) { $n++; } }
        catch (mysqli_sql_exception $e) {
            // কেউ ইতিমধ্যে সদস্যপদ ছেড়ে দিল (FK) — বাকিদের রিং তবু যাবে
        }
    }
    $st->close();

    if ($n > 0 && pusher_enabled()) {
        pusher_trigger("private-conv-$convId", 'signal:new', [
            'call_id' => $callId,
            'event'   => 'ring',
        ]);
    }
    return $n;
}

/**
 * পুনঃসংযোগে **হারানো রিং** ফেরানো (সার্ভার-পাশের সমাধান, APK-নিরপেক্ষ)।
 *
 * ws সকেট Doze/নেট-হাতবদলে কাটার মুহূর্তে আসা `ring` আগে চিরতরে হারাত —
 * ফোন আবার সংযুক্ত হলেও ডাকটি আর কোনোদিন দেখাত না (মাপা গ্রুপ-ব্যর্থতার
 * প্রধান কারণ)। `ws_auth.php` সংযোগ-অনুমোদনের পর এটি ডাকে; Node `ready`-র
 * পরে ফ্রেমগুলো পাঠায়।
 *
 * সীমা কঠোর, নাহলে ভূতুড়ে রিং উঠত:
 *  * শুধু `ring` (পুরোনো SDP/ICE পুনঃপাঠ অর্থহীন — PC তো নতুন),
 *  * সেশন এখনো `ringing`/`active` (কাটা/মিস হওয়া কল বাজবে না),
 *  * সেশন ও সারি **২০ সেকেন্ডের** ভেতরে (৪৫ সে.-র টাইমআউটের আগেই)।
 */
function call_pending_rings_for(string $userId): array
{
    $st = db()->prepare(
        "SELECT s.id, s.call_id, s.conversation_id, s.actor_user_id, s.payload
           FROM call_signals s
           JOIN call_sessions cs ON cs.id = s.call_id
          WHERE s.to_user_id = ?
            AND s.event = 'ring'
            AND cs.state IN ('ringing','active')
            AND cs.started_at > NOW() - INTERVAL 20 SECOND
            AND s.created_at  > NOW() - INTERVAL 20 SECOND
          ORDER BY s.id ASC
          LIMIT 5");
    $st->bind_param('s', $userId);
    $st->execute();
    $rows = $st->get_result()->fetch_all(MYSQLI_ASSOC);
    $st->close();

    $out = [];
    foreach ($rows as $r) {
        $extra = null;
        if ($r['payload'] !== null && $r['payload'] !== '') {
            $d = json_decode($r['payload'], true);
            if (is_array($d)) { $extra = $d; }
        }
        $out[] = array_merge([
            'type'    => 'signal',
            'event'   => 'ring',
            'call_id' => (string)$r['call_id'],
            'conv'    => (string)$r['conversation_id'],
            'from'    => (string)$r['actor_user_id'],
            'to'      => $userId,
        ], $extra ?? []);
    }
    return $out;
}

/**
 * অ্যাডমিন-কন্ট্রোল: একটি কল **জোর করে শেষ** (প্যানেলের «শেষ করুন» বোতাম)।
 *
 * কেন লাইব্রেরিতে: পাতা, গেট ও ভবিষ্যতের API যেন **একই** রূপান্তর কোড চালায়
 * (দুই জায়গায় লজিক ডুপ্লিকেট = একটা ভুলে থাকে)।
 *
 * যা হয়:
 *  ১) রাজ্য `ringing → canceled`, `active → ended` (`end_reason = 'admin_end'`),
 *     `ended_at`/`duration_s` সার্ভার-ঘড়িতে; ইতিমধ্যে চূড়ান্ত হলে শুধু `deduped`।
 *  ২) `call_participants`-এ বাকি সবাই `left`।
 *  ৩) `call_events`-এ অডিট সারি (কে, ক থেকে ক, কখন)।
 *  ৪) `call_signals`-এ প্রতি অংশগ্রহণকারীর জন্য `hangup` → Node টেইল করে ফোনে
 *     পাঠায়, তাই **স্ক্রিন সঙ্গে সঙ্গে ভাঙে**, কেবল রেকর্ড বদলায় না।
 */
function call_force_end(string $callId, string $actorId): array
{
    $row = call_row($callId);
    if (!$row) {
        return ['ok' => false, 'error' => 'NO_CALL'];
    }
    $from = (string)$row['state'];
    if (call_is_final($from)) {
        return ['ok' => true, 'state' => $from, 'deduped' => true, 'signalled' => 0];
    }
    $to = $from === 'ringing' ? 'canceled' : 'ended';

    $targets = call_participant_ids($callId);
    if ((string)($row['callee_user_id'] ?? '') !== '') { $targets[] = (string)$row['callee_user_id']; }
    if ((string)($row['caller_user_id'] ?? '') !== '') { $targets[] = (string)$row['caller_user_id']; }
    $targets = array_values(array_unique(array_filter($targets)));

    db()->begin_transaction();
    try {
        $up = db()->prepare(
            "UPDATE call_sessions
                SET state = ?, ended_at = NOW(),
                    duration_s = COALESCE(TIMESTAMPDIFF(SECOND, connected_at, NOW()), 0),
                    end_reason = 'admin_end'
              WHERE id = ? AND state = ?");
        $up->bind_param('sss', $to, $callId, $from);
        $up->execute();
        $up->close();

        // অংশগ্রহণকারীর সারি (গ্রুপ কল) — বাকি সবাই `left` (`left_at` কলামই আছে, `ended_at` নয়)
        $pt = db()->prepare("UPDATE call_participants
                                SET state = 'left', left_at = NOW()
                              WHERE call_id = ? AND state IN ('ringing','active')");
        $pt->bind_param('s', $callId);
        $pt->execute();
        $pt->close();

        $convId = (string)$row['conversation_id'];
        $sig = db()->prepare('INSERT INTO call_signals
                                (call_id, conversation_id, to_user_id, event, actor_user_id)
                              VALUES (?, ?, ?, ?, ?)');
        $n = 0;
        $evName = 'hangup';                  // bind_param রেফারেন্স চায়, লিটার্যাল চলে না
        foreach ($targets as $uid) {
            if ($uid === '' || $uid === $actorId) { continue; }
            $sig->bind_param('sssss', $callId, $convId, $uid, $evName, $actorId);
            $sig->execute();
            $n++;
        }
        $sig->close();

        call_event($callId, $from, $to, $actorId);
        db()->commit();
    } catch (mysqli_sql_exception $e) {
        db()->rollback();
        return ['ok' => false, 'error' => 'END_FAILED', 'message' => $e->getMessage()];
    }

    return ['ok' => true, 'from' => $from, 'state' => $to, 'signalled' => $n,
            'participants' => count($targets)];
}

/**
 * গুণমান-পরিসংখ্যান লেখা (টাস্ক #৯০) — অবস্থা-পরিবর্তন ছাড়াই, তাই আলাদা ফাংশন।
 *
 * কেন দরকার: `call_state.php`-এর ডিডিউপ শাখা (`$from === $to`) একবারে ফেরত
 * দিত, স্ট্যাটস উপেক্ষা করে। ফলে কল-চলাকালীন প্রতি-৫-সেকেন্ডের মাপ
 * (`state:'active'` আবার পাঠানো) কখনোই বসত না — মাপা ফল:
 * `call_sessions.avg_rtt_ms` ৯৮/৯৮ NULL, প্যানেলের বিলম্ব/জিটার/হারানো মিটার
 * সর্বদা ফাঁকা (একমাত্র লেখা পথ ছিল `hangup()`, আর তা ফোনে ট্যাপ না-করা পর্যন্ত
 * চলেই না)।
 *
 * নিয়ম তিনটি:
 *  ১) অবস্থা **চূড়ান্ত** হলে কিছু লেখা হয় না — শেষ-হওয়া রেকর্ড অখণ্ড থাকে।
 *     (`call_state.php` চূড়ান্ত-অবস্থায় অন্য অবস্থার পোস্ট 409 ENDED দেয়;
 *     একই চূড়ান্ত অবস্থা আবার পাঠালে 200 `deduped`, তবু এটি `false` ফেরত দেয়,
 *     কারণ রেকর্ড আর নড়ানো হয় না)
 *  ২) তিন মানের যেকোনো একটি দিলেই লেখা হয়; `COALESCE` দিয়ে যা-দেওয়া হয়নি
 *     তা আগের মানই রাখে (ফাঁকা পাঠিয়ে পুরোনো মাপ মোছা যায় না)।
 *  ৩) `call_events`-এ সারি যোগ হয় না — এটি অবস্থা-ইভেন্ট নয়, মাপ; নাহলে
 *     প্রতি ৫ সে.-এ অডিট-টেবিল ফুলে যেত।
 *
 * @return bool লেখা স্বীকৃত কি না (চূড়ান্ত নয় + অন্তত একটি মান আছে)
 */
function call_stats_write(string $callId, ?int $avgRtt, ?int $maxJitter, ?int $pktLoss): bool
{
    if ($avgRtt === null && $maxJitter === null && $pktLoss === null) {
        return false;
    }
    $row = call_row($callId);
    if (!$row || call_is_final((string)$row['state'])) {
        return false;
    }
    $st = db()->prepare('UPDATE call_sessions
                            SET avg_rtt_ms    = COALESCE(?, avg_rtt_ms),
                                max_jitter_ms = COALESCE(?, max_jitter_ms),
                                packet_loss   = COALESCE(?, packet_loss)
                          WHERE id = ?');
    $st->bind_param('iiis', $avgRtt, $maxJitter, $pktLoss, $callId);
    $st->execute();
    $st->close();
    return true;
}
