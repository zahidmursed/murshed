<?php
/**
 * admin/comm_ajax.php — "যোগাযোগ কেন্দ্র"-এর রিড-অনলি JSON API (বার্তা লগ + লাইভ কল)
 *
 * কেন: দুই পাতাই এখন পর্যন্ত পুরোপুরি পেজ-রিফ্রেশের ওপর নির্ভর করত — নতুন
 * বার্তা/কল/প্রেজেন্স দেখতে F5 দিতে হতো, আর অ্যাডমিন ট্যাব খোলা থাকলেও সেটি
 * "লাইভ" ছিল না। এখানে যা আছে কেবল **পড়া** (GET); কোনো লেখা/পার্জ/মোছা নেই —
 * সেগুলো পুরোনো ফর্মেই (CSRF সহ) `messages.php`-তে থাকল।
 *
 * সুরক্ষা (অপরিবর্তনীয় তিনটি নিয়ম):
 *  ১) কেবল `admin` রোলের সেশন — না-থাকলে **৪০১ JSON** (রিডাইরেক্ট নয়, যাতে JS
 *     বোঝে; লগইন-ছাড়া অবস্থায় কোনো ডেটাই ফেরে না)।
 *  ২) **N-১৩**: ১-to-১ কথোপকথনের `body`/ফাইলের নাম **কুয়েরিতেই তোলা হয় না**
 *     (`NULL AS body`) — খোঁজ/তালিকা/থ্রেড সব জায়গাতেই।
 *  ৩) সব আউটপুট JSON (`JSON_UNESCAPED_UNICODE`) — HTML এখানে তৈরি হয় না, তাই
 *     স্ক্রিপ্ট-ইনজেকশনের নতুন পথও খোলে না; পাতা দিকে `textContent` ব্যবহার হয়।
 *
 * অ্যাকশন: `overview` `people` `calls` `conversations` `thread`
 *           (`thread`-এ `conv` বাধ্যতামূলক; `after=<seq>` দিলে শুধু নতুন বার্তা,
 *            `since_evt=<message_events.id>` দিলে **ইন-প্লেস** বদলও — সংশোধন/
 *            রি-কল `seq` বাড়ায় না, তাই আলাদা কার্সর; উত্তরে `max_evt`/`changes[]`)
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/../api/_pusher_lib.php';

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');
header('X-Content-Type-Options: nosniff');

function out(array $a, int $code = 200): void
{
    http_response_code($code);
    echo json_encode($a, JSON_UNESCAPED_UNICODE);
    exit;
}

$u = admin_user();
if ($u === null || (($u['role'] ?? '') !== 'admin')) {
    out(['ok' => false, 'error' => 'FORBIDDEN'], 401);
}

$action = (string)($_GET['action'] ?? '');
$db = db();

/** `auth_tokens.last_seen_at` = একমাত্র প্রেজেন্স-সত্য (Node-ও একই কলাম স্পর্শ করে) */
function presence_map(mysqli $db, int $windowSec = 90): array
{
    // এক কুয়েরিতেই সব: বয়স `TIMESTAMPDIFF`-এ (PHP/DB টাইমজোন আলাদা হলে
    // PHP-side গণনা ভুল হয় — আগে এই ধরনের একটি বগ গেটেই ধরা পড়েছিল)
    $res = $db->query('SELECT user_id, MAX(last_seen_at) AS seen,
                              TIMESTAMPDIFF(SECOND, MAX(last_seen_at), NOW()) AS age_s,
                              SUM(expires_at > NOW()) AS live_tokens
                         FROM auth_tokens
                        GROUP BY user_id');
    $m = [];
    foreach ($res ? $res->fetch_all(MYSQLI_ASSOC) : [] as $r) {
        $age = $r['age_s'] === null ? null : (int)$r['age_s'];
        $m[(string)$r['user_id']] = [
            'last_seen' => (string)($r['seen'] ?? ''),
            'age_s' => $age,
            'online' => $age !== null && $age <= $windowSec && (int)$r['live_tokens'] > 0,
        ];
    }
    return $m;
}

/** রিয়েলটাইম সার্ভারের `/health` (০.৪ সে.) — ব্রাউজারে "চালু/বন্ধ" পিলের জন্য */
function realtime_health(): ?array
{
    $port = (int)(getenv('REALTIME_PORT') ?: 8090);
    $ctx = stream_context_create(['http' => ['timeout' => 0.4, 'ignore_errors' => true]]);
    $raw = @file_get_contents('http://127.0.0.1:' . $port . '/health', false, $ctx);
    if ($raw === false) { return null; }
    $j = json_decode($raw, true);
    return is_array($j) ? $j : null;
}

/**
 * Pusher চালু আছে কি না — config.php-এ PUSHER_ENABLED = true থাকলে true।
 * শেয়ার্ড হোস্টিংয়ে Node ws নেই, Pusher দিয়ে রিয়েলটাইম চলে।
 */
function pusher_active(): bool
{
    return defined('PUSHER_ENABLED') && PUSHER_ENABLED === true
        && defined('PUSHER_KEY') && PUSHER_KEY !== '';
}

/**
 * রিয়েলটাইম মোড বিবরণ — UI-তে সঠিক অবস্থা দেখানোর জন্য।
 * ফেরত: ['ok' => bool, 'mode' => 'pusher'|'ws'|'polling', 'label' => string]
 */
function realtime_status(): array
{
    if (pusher_active()) {
        return [
            'ok'    => true,
            'mode'  => 'pusher',
            'label' => 'Pusher লাইভ ⚡',
            'sub'   => 'Cluster: ' . (defined('PUSHER_CLUSTER') ? PUSHER_CLUSTER : 'ap1'),
        ];
    }
    $rt = realtime_health();
    if (is_array($rt) && ($rt['ok'] ?? false) === true) {
        return [
            'ok'    => true,
            'mode'  => 'ws',
            'label' => 'রিয়েলটাইম (ws) চালু',
            'sub'   => (int)($rt['sockets'] ?? 0) . ' সকেট · ' . (int)($rt['users'] ?? 0) . ' ইউজার',
        ];
    }
    return [
        'ok'    => false,
        'mode'  => 'polling',
        'label' => 'পোলিং মোড (৪ সে.)',
        'sub'   => 'চ্যাট পোলে; ব্রাউজার-কল HTTP সিগন্যালে চলে',
    ];
}

if ($action === 'overview') {
    $totals = $db->query('SELECT (SELECT COUNT(*) FROM conversations) convs,
                                (SELECT COUNT(*) FROM conversations WHERE kind = \'group\') grp,
                                (SELECT COUNT(*) FROM conversations WHERE kind = \'direct\') drc,
                                (SELECT COUNT(*) FROM messages) msgs,
                                (SELECT COUNT(*) FROM messages WHERE deleted_at IS NOT NULL) deleted,
                                (SELECT COUNT(*) FROM conversation_members WHERE left_at IS NULL) memberships,
                                (SELECT COUNT(*) FROM conversations c WHERE NOT EXISTS
                                   (SELECT 1 FROM conversation_members m WHERE m.conversation_id = c.id)) orphans'
                     )->fetch_assoc();
    $q = $db->query("SELECT COUNT(*) calls, SUM(state = 'active') live, SUM(state = 'ringing') ringing,
                            AVG(NULLIF(avg_rtt_ms, 0)) avg_rtt, MAX(max_jitter_ms) max_jitter,
                            SUM(packet_loss) loss
                       FROM call_sessions")->fetch_assoc();
    out(['ok' => true, 'at' => date('c'), 'realtime' => realtime_status(),
         'chat' => $totals, 'calls' => $q]);
}

if ($action === 'people') {
    // আর্কাইভ/স্থগিত ইউজার চ্যাট-তালিকায় নয় (পুরোনো স্কিমায় ফিল্টার ছাড়াই)
    $idSql = "'" . $db->real_escape_string((string)$u['id']) . "'";
    $res = $db->query("SELECT id, full_name, email, role FROM users
                       WHERE id <> $idSql AND archived_at IS NULL AND is_suspended = 0
                       ORDER BY full_name");
    if ($res === false) {
        $res = $db->query("SELECT id, full_name, email, role FROM users
                           WHERE id <> $idSql ORDER BY full_name");
    }
    $pres = presence_map($db);
    $people = [];
    foreach ($res ? $res->fetch_all(MYSQLI_ASSOC) : [] as $r) {
        $p = $pres[(string)$r['id']] ?? ['last_seen' => '', 'age_s' => null, 'online' => false];
        $people[] = ['id' => $r['id'], 'name' => $r['full_name'], 'role' => $r['role'],
                     'online' => $p['online'], 'last_seen' => $p['last_seen'], 'age_s' => $p['age_s']];
    }
    out(['ok' => true, 'at' => date('c'), 'people' => $people]);
}

if ($action === 'calls') {
    // mesh-এর পর `callee_user_id` NULL (গ্রুপ) → LEFT JOIN + call_participants
    $res = $db->query("SELECT c.id, c.mode, c.state, c.duration_s, c.end_reason, c.started_at,
                              c.callee_user_id,
                              u1.full_name AS caller_name, u2.full_name AS callee_name,
                              (SELECT COUNT(*) FROM call_participants p
                                WHERE p.call_id = c.id AND p.state <> 'declined') peer_count,
                              (SELECT GROUP_CONCAT(u3.full_name ORDER BY p2.joined_at SEPARATOR ', ')
                                 FROM call_participants p2 JOIN users u3 ON u3.id = p2.user_id
                                WHERE p2.call_id = c.id AND p2.state <> 'declined') peer_names,
                              -- #৮১: **সবার** অবস্থা + কারণ (declined/missed-ও) —
                              -- «কে যোগ দেয়নি» বনাম «যোগ দিয়েও মিডিয়া খোলেনি» এখানেই
                              -- আলাদা হয়; নাম+অবস্থাই, ইমেইল/ফোন নয় (N-৪-সঙ্গত)
                              (SELECT GROUP_CONCAT(
                                     CONCAT(u4.full_name, ':', p3.state,
                                            IFNULL(CONCAT('/', p3.end_reason), ''))
                                     ORDER BY p3.role DESC, u4.full_name SEPARATOR ' · ')
                                 FROM call_participants p3 JOIN users u4 ON u4.id = p3.user_id
                                WHERE p3.call_id = c.id) peer_states
                         FROM call_sessions c
                         JOIN users u1 ON u1.id = c.caller_user_id
                         LEFT JOIN users u2 ON u2.id = c.callee_user_id
                        ORDER BY c.started_at DESC LIMIT 12");
    out(['ok' => true, 'at' => date('c'), 'calls' => $res ? $res->fetch_all(MYSQLI_ASSOC) : []]);
}

if ($action === 'conversations') {
    $res = $db->query('SELECT c.id, c.kind, c.title, c.last_msg_seq, c.created_at,
                              COUNT(DISTINCT m.user_id) members,
                              GROUP_CONCAT(DISTINCT u.full_name ORDER BY u.full_name SEPARATOR \', \') names,
                              CASE WHEN c.kind = \'group\' THEN
                                COALESCE(lm.body, CASE WHEN lm.kind = \'attachment\' THEN \'📎 ফাইল\' END)
                              ELSE NULL END preview,
                              lm.created_at preview_at,
                              (SELECT COUNT(*) FROM messages x WHERE x.conversation_id = c.id) msg_count
                         FROM conversations c
                         LEFT JOIN conversation_members m ON m.conversation_id = c.id
                         LEFT JOIN users u ON u.id = m.user_id
                         LEFT JOIN messages lm ON lm.conversation_id = c.id AND lm.seq = c.last_msg_seq
                        GROUP BY c.id ORDER BY c.last_msg_seq DESC, c.created_at DESC LIMIT 200');
    out(['ok' => true, 'at' => date('c'), 'conversations' => $res ? $res->fetch_all(MYSQLI_ASSOC) : []]);
}

if ($action === 'thread') {
    $convId = substr(trim((string)($_GET['conv'] ?? '')), 0, 36);
    if ($convId === '') { out(['ok' => false, 'error' => 'NO_CONV'], 400); }
    $after = isset($_GET['after']) ? (int)$_GET['after'] : 0;
    $st = $db->prepare('SELECT kind, title, last_msg_seq FROM conversations WHERE id = ? LIMIT 1');
    $st->bind_param('s', $convId); $st->execute();
    $conv = $st->get_result()->fetch_assoc(); $st->close();
    if (!$conv) { out(['ok' => false, 'error' => 'NO_CONV'], 404); }

    // 🔒 N-১৩: direct হলে body/ফাইলের নাম কুয়েরিতেই আসে না
    $wantBody = ((string)$conv['kind']) === 'group';
    $st = $db->prepare(
        'SELECT m.seq, m.kind, ' . ($wantBody ? 'm.body' : 'NULL AS body') . ' ,' .
        ($wantBody ? 'a.file_name, a.size_bytes, a.mime_type'
                   : 'NULL AS file_name, NULL AS size_bytes, NULL AS mime_type') . ',' .
        ' m.created_at, m.deleted_at, m.edited_at, u.full_name AS author' .
        ' FROM messages m LEFT JOIN attachments a ON a.id = m.attachment_id' .
        ' LEFT JOIN users u ON u.id = m.author_user_id' .
        ' WHERE m.conversation_id = ? AND m.seq > ? ORDER BY m.seq ASC LIMIT 200');
    $st->bind_param('si', $convId, $after);
    $st->execute();
    $rows = $st->get_result()->fetch_all(MYSQLI_ASSOC);
    $st->close();
    // সংশোধন/মোছার চিহ্ন JSON-এ স্পষ্ট নামে (প্যানেলের লাইভ লেয়ার এগুলোই পড়ে)
    foreach ($rows as &$rw) {
        $rw['edited'] = !empty($rw['edited_at']);
        $rw['deleted'] = !empty($rw['deleted_at']);
    }
    unset($rw);

    // ---- ইন-প্লেস বদল (টাস্ক #৭১) -----------------------------------------
    // এডিট/রি-কলে `seq` বাড়ে না, তাই `after=<seq>` কার্সর সেগুলো ফেরায় না —
    // খোলা প্যানেল-থ্রেড রিলোড ছাড়া বদলাত না। `message_events`-এর নিজস্ব
    // AUTO_INCREMENT id-ই এখানে কার্সর (`since_evt`), রিয়েলটাইম-টেইলের মতোই।
    $sinceEvt = isset($_GET['since_evt']) ? max(0, (int)$_GET['since_evt']) : 0;
    $changes = [];
    $maxEvt = $sinceEvt;
    if (!array_key_exists('since_evt', $_GET)) {
        // প্রথম কল: কার্সরই শুধু ঠিক করা হয় (পুরোনো ইভেন্ট পুনরায় পাঠানো হয় না)
        $mx = $db->prepare('SELECT COALESCE(MAX(id), 0) AS m FROM message_events
                              WHERE conversation_id = ?');
        $mx->bind_param('s', $convId);
        $mx->execute();
        $maxEvt = (int)$mx->get_result()->fetch_assoc()['m'];
        $mx->close();
    } else {
        $ev = $db->prepare('SELECT id, message_seq, type FROM message_events
                              WHERE conversation_id = ? AND id > ?
                              ORDER BY id ASC LIMIT 200');
        $ev->bind_param('si', $convId, $sinceEvt);
        $ev->execute();
        foreach ($ev->get_result() as $e) {
            $maxEvt = max($maxEvt, (int)$e['id']);
            $changes[(int)$e['message_seq']] = [
                'id'    => (int)$e['id'],
                'seq'   => (int)$e['message_seq'],
                'type'  => (string)$e['type'],
            ];
        }
        $ev->close();
    }
    if ($changes) {
        // বদলানো সারির সাম্প্রতিক ছবি (group-এই লেখাসহ; direct-এ কেবল চিহ্ন)
        $seqs = array_keys($changes);
        $in = implode(',', array_fill(0, count($seqs), '?'));
        $tt = str_repeat('i', count($seqs));
        $ms = $db->prepare('SELECT m.seq, m.kind, m.body, m.deleted_at, m.edited_at'
            . ' FROM messages m WHERE m.conversation_id = ? AND m.seq IN (' . $in . ')');
        $args = array_merge([$convId], $seqs);
        $ms->bind_param('s' . $tt, ...$args);
        $ms->execute();
        foreach ($ms->get_result() as $r2) {
            $sq = (int)$r2['seq'];
            $changes[$sq]['deleted'] = !empty($r2['deleted_at']);
            $changes[$sq]['edited']  = !empty($r2['edited_at']);
            $changes[$sq]['kind']    = (string)$r2['kind'];
            // 🔒 N-১৩: direct হলে `body` কী-ই থাকবে না (কুয়েরিতেই তোলা হয়নি)
            if ($wantBody) { $changes[$sq]['body'] = (string)$r2['body']; }
        }
        $ms->close();
        $changes = array_values($changes);
    }

    out(['ok' => true, 'at' => date('c'), 'kind' => $conv['kind'], 'title' => $conv['title'],
         'last_seq' => (int)$conv['last_msg_seq'], 'privacy' => $wantBody ? 'group_content' : 'metadata_only',
         'max_evt' => $maxEvt, 'changes' => $changes,
         'messages' => $rows]);
}

out(['ok' => false, 'error' => 'UNKNOWN_ACTION', 'actions' =>
    ['overview', 'people', 'calls', 'conversations', 'thread']], 404);
