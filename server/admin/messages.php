<?php
/**
 * admin/messages.php — যোগাযোগ কেন্দ্র: বার্তা-অডিট + কথোপকথন/থ্রেড (P৩)।
 *
 * ⚠️ **গোপনীয়তার নীতি (N-৪/N-৯/N-১৩):** কেবল admin role; ১-to-১ বার্তার
 * `body` **কুয়েরিতেই তোলা হয় না** — কেবল মেটাডেটা (কে, কত, কখন)। গ্রুপের
 * লেখা/ফাইলের নাম দেখা যায়। সব আউটপুট `h()`-এস্কেপড (body DB-তে raw থাকে)।
 *
 *   GET  ?q=&kind=&activity=&sort=      → তালিকা-ফিল্টার (বুকমার্কযোগ্য)
 *   GET  ?conv=<id>                     → থ্রেড (মাস্টার-ডিটেইল)
 *   GET  ?fragment=list                 → শুধু তালিকা-সারি (লাইভ রিফ্রেশের জন্য)
 *   GET  ?export=list|thread            → CSV (N-১৩ মেনে; গ্রুপ-বডি+মেটাডেটা)
 *   POST (CSRF): purge_orphans | purge_old[days] | purge_files
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/../api/_file_lib.php';
require_once __DIR__ . '/../api/_pusher_lib.php';

date_default_timezone_set('Asia/Dhaka');
$user = require_admin_panel();

/* ------------------------------------------------------------- helpers ---- */
function msg_ago(?int $s): string
{
    if ($s === null) { return 'কখনো নয়'; }
    if ($s < 0) { $s = 0; }
    if ($s < 60) { return 'এইমাত্র'; }    if ($s < 3600) { return intdiv($s, 60) . ' মিনিট আগে'; }
    if ($s < 86400) { return intdiv($s, 3600) . ' ঘণ্টা আগে'; }
    return intdiv($s, 86400) . ' দিন আগে';
}

function msg_init(string $name): string
{
    $name = trim($name);
    if ($name === '') { return '?'; }
    return function_exists('mb_substr') ? mb_substr($name, 0, 1) : substr($name, 0, 1);
}

/** CSV-তে Excel formula injection ঠেকায় (`=`/`+`/`-`/`@` দিয়ে শুরু হলে ')। */
function msg_csv_safe($v): string
{
    $s = (string)$v;
    return preg_match('/^[=+\-@\t\r]/', $s) ? "'" . $s : $s;
}

/* ------------------------------------------------------------- ফিল্টার ---- */
$q        = mb_substr(trim((string)($_GET['q'] ?? '')), 0, 80);
$inKind   = (string)($_GET['kind'] ?? '');
$inAct    = (string)($_GET['activity'] ?? '');
$inSort   = (string)($_GET['sort'] ?? '');
$kind     = in_array($inKind, ['', 'group', 'direct'], true) ? $inKind : '';
$activity = in_array($inAct, ['', 'has', 'empty', 'deleted', 'files'], true) ? $inAct : '';
$sort     = array_key_exists($inSort, ['active' => 1, 'newest' => 1, 'name' => 1, 'members' => 1])
            ? $inSort : 'active';
$convId   = substr(trim((string)($_GET['conv'] ?? '')), 0, 36);

$url = function (array $overrides = []) use ($q, $kind, $activity, $sort, $convId): string {
    $p = array_merge(['q' => $q, 'kind' => $kind, 'activity' => $activity,
                      'sort' => $sort !== 'active' ? $sort : '', 'conv' => $convId], $overrides);
    $p = array_filter($p, static function ($v) { return $v !== '' && $v !== null; });
    return 'messages.php' . ($p ? '?' . http_build_query($p) : '');
};

/* -------------------------------------------------------------- অ্যাকশন ---- */
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $act = (string)($_POST['act'] ?? '');
    if ($act === 'purge_orphans') {
        $before = (int)(db()->query(
            'SELECT COUNT(*) c FROM conversations c
              WHERE NOT EXISTS (SELECT 1 FROM conversation_members m
                                WHERE m.conversation_id = c.id)')->fetch_assoc()['c'] ?? 0);
        db()->query('DELETE c FROM conversations c
                      LEFT JOIN conversation_members m ON m.conversation_id = c.id
                     WHERE m.conversation_id IS NULL');
        $files = file_purge_orphans(5);
        flash($before === 0 ? 'এতিম কথোপকথন ছিল না'
            : "$before টি এতিম কথোপকথন (ও তাদের বার্তা) মুছে ফেলা হয়েছে"
              . ($files > 0 ? " — সঙ্গে $files টি ফাইল-কপিও" : ''));
    } elseif ($act === 'purge_old') {
        $days = max(30, min(3650, (int)($_POST['days'] ?? 180)));
        db()->begin_transaction();
        try {
            $st = db()->prepare('DELETE m FROM messages m WHERE m.created_at < DATE_SUB(NOW(), INTERVAL ? DAY)');
            $st->bind_param('i', $days);
            $st->execute();
            $n = $st->affected_rows;
            $st->close();
            db()->commit();
            $files = file_purge_orphans(5);
            flash($n === 0 ? "$days দিনের আগে কোনো বার্তা নেই"
                : "$n টি পুরোনো বার্তা মুছে ফেলা হয়েছে ($days দিন+)"
                  . ($files > 0 ? " — সঙ্গে $files টি ফাইল-কপি" : ''));
        } catch (Throwable $e) {
            db()->rollback();
            flash('পার্জ ব্যর্থ হয়েছে', 'err');
        }
    } elseif ($act === 'toggle_announcement_only') {
        $tConv = substr(trim((string)($_POST['conv_id'] ?? '')), 0, 36);
        if ($tConv !== '') {
            $st = db()->prepare('UPDATE conversations SET is_announcement_only = IF(is_announcement_only = 1, 0, 1) WHERE id = ?');
            $st->bind_param('s', $tConv);
            $st->execute();
            $st->close();
            flash('✓ গ্রুপের নোটিশ-মোড (Announcement Only) পরিবর্তন করা হয়েছে।');
        }
    } elseif ($act === 'delete_msg') {
        $delConv = substr(trim((string)($_POST['conv_id'] ?? '')), 0, 36);
        $delSeq  = (int)($_POST['seq'] ?? 0);
        if ($delConv === '' || $delSeq < 1) {
            flash('কথোপকথন ও সিকোয়েন্স আইডি আবশ্যক', 'err');
        } else {
            db()->begin_transaction();
            try {
                $up = db()->prepare('UPDATE messages SET deleted_at = NOW() WHERE conversation_id = ? AND seq = ? AND deleted_at IS NULL');
                $up->bind_param('si', $delConv, $delSeq);
                $up->execute();
                $done = $up->affected_rows > 0;
                $up->close();
                if ($done) {
                    $st = db()->prepare('SELECT id, attachment_id FROM messages WHERE conversation_id = ? AND seq = ? LIMIT 1');
                    $st->bind_param('si', $delConv, $delSeq);
                    $st->execute();
                    $mRow = $st->get_result()->fetch_assoc();
                    $st->close();
                    if (!empty($mRow['attachment_id'])) {
                        $aid = (string)$mRow['attachment_id'];
                        $ad = db()->prepare("UPDATE attachments SET state = 'deleted' WHERE id = ? AND state = 'ready'");
                        $ad->bind_param('s', $aid);
                        $ad->execute();
                        $ad->close();
                    }
                    if ($mRow && function_exists('chat_log_message_event')) {
                        chat_log_message_event($delConv, $delSeq, (int)$mRow['id'], 'deleted', $user['id']);
                    }
                    db()->commit();
                    flash("✓ বার্তা #$delSeq সবার জন্য মুছে ফেলা হয়েছে (Recall)");
                } else {
                    db()->rollback();
                    flash('বার্তাটি আগে থেকেই মোছা ছিল বা পাওয়া যায়নি', 'err');
                }
            } catch (Throwable $e) {
                db()->rollback();
                flash('মুছে ফেলা ব্যর্থ হয়েছে: ' . $e->getMessage(), 'err');
            }
        }
    } elseif ($act === 'clear_thread') {
        $delConv = substr(trim((string)($_POST['conv_id'] ?? '')), 0, 36);
        if ($delConv === '') {
            flash('কথোপকথন আইডি আবশ্যক', 'err');
        } else {
            db()->begin_transaction();
            try {
                $st = db()->prepare('UPDATE messages SET deleted_at = NOW() WHERE conversation_id = ? AND deleted_at IS NULL');
                $st->bind_param('s', $delConv);
                $st->execute();
                $count = $st->affected_rows;
                $st->close();

                $attSt = db()->prepare("UPDATE attachments a
                                           JOIN messages m ON m.attachment_id = a.id
                                            SET a.state = 'deleted'
                                          WHERE m.conversation_id = ? AND a.state = 'ready'");
                $attSt->bind_param('s', $delConv);
                $attSt->execute();
                $attSt->close();

                // সব ডিভাইসে হিস্টোরি প্রুন হওয়ার জন্য সদস্যদের ক্লিয়ার-সীমা এগিয়ে দেওয়া
                $seqSt = db()->prepare('SELECT last_msg_seq FROM conversations WHERE id = ? LIMIT 1');
                $seqSt->bind_param('s', $delConv);
                $seqSt->execute();
                $seqRow = $seqSt->get_result()->fetch_assoc();
                $seqSt->close();
                $lastSeq = (int)($seqRow['last_msg_seq'] ?? 0);
                if ($lastSeq > 0) {
                    $visSt = db()->prepare('UPDATE conversation_members
                                               SET visible_from_seq = GREATEST(visible_from_seq, ?)
                                             WHERE conversation_id = ?');
                    $visSt->bind_param('is', $lastSeq, $delConv);
                    $visSt->execute();
                    $visSt->close();
                }
                db()->commit();
                flash("✓ কথোপকথনের $count টি বার্তা সফলভাবে মুছে ফেলা হয়েছে (Cleared)।");
            } catch (Throwable $e) {
                db()->rollback();
                flash('বার্তা মুছতে সমস্যা: ' . $e->getMessage(), 'err');
            }
        }
    } elseif ($act === 'delete_conversation') {
        $delConv = substr(trim((string)($_POST['conv_id'] ?? '')), 0, 36);
        if ($delConv === '') {
            flash('কথোপকথন আইডি আবশ্যক', 'err');
        } else {
            db()->begin_transaction();
            try {
                $st = db()->prepare('DELETE FROM conversations WHERE id = ?');
                $st->bind_param('s', $delConv);
                $st->execute();
                $st->close();
                db()->commit();
                file_purge_orphans(5);
                flash('✓ সম্পূর্ণ কথোপকথন এবং এর যাবতীয় বার্তা সফলভাবে মুছে ফেলা হয়েছে।');
                redirect($url(['conv' => '']));
            } catch (Throwable $e) {
                db()->rollback();
                flash('কথোপকথন মুছতে সমস্যা: ' . $e->getMessage(), 'err');
            }
        }
    } elseif ($act === 'purge_files') {
        $files = file_purge_orphans(5);
        $stale = file_purge_stale();
        flash($files + $stale === 0
            ? 'মোছার মতো ফাইল-কপি পাওয়া যায়নি (৫ মিনিটের ভেতরের রাখা হয়)'
            : "$files টি অর্বান + $stale টি আধা-আপলোড ফাইল-কপি মোছা হয়েছে");
    } else {
        flash('অজানা অ্যাকশন', 'err');
    }
    redirect($url());
}

/* ------------------------------------------------------------ রিয়েলটাইম ---- */
$rt = null;
$ctx = stream_context_create(['http' => ['timeout' => 0.5, 'ignore_errors' => true]]);
$raw = @file_get_contents('http://127.0.0.1:8090/health', false, $ctx);
if ($raw !== false) { $rt = json_decode($raw, true); }
$rtOk = is_array($rt) && ($rt['ok'] ?? false) === true;

// Pusher চালু থাকলে ws না থাকলেও রিয়েলটাইম OK
$isPusher = (function_exists('pusher_enabled') && pusher_enabled())
         || (function_exists('pusher_active')  && pusher_active());
if (!$rtOk && $isPusher) {
    $rtOk   = true;
    $rtMode = 'pusher';
} else {
    $rtMode = $rtOk ? 'ws' : 'polling';
}

/* ---------------------------------------------------------------- হিসাব ---- */
$totals = db()->query(
    'SELECT (SELECT COUNT(*) FROM conversations) AS convs,
            (SELECT COUNT(*) FROM conversations WHERE kind = \'group\') AS grp,
            (SELECT COUNT(*) FROM conversations WHERE kind = \'direct\') AS drc,
            (SELECT COUNT(*) FROM messages) AS msgs,
            (SELECT COUNT(*) FROM messages WHERE deleted_at IS NOT NULL) AS deleted,
            (SELECT COUNT(*) FROM conversation_members WHERE left_at IS NULL) AS memberships,
            (SELECT COUNT(*) FROM conversations c WHERE NOT EXISTS
               (SELECT 1 FROM conversation_members m WHERE m.conversation_id = c.id)) AS orphans'
)->fetch_assoc();

$callNow = db()->query(
    'SELECT SUM(state = \'active\') AS live, SUM(state = \'ringing\') AS ring, COUNT(*) AS total
       FROM call_sessions')->fetch_assoc();

$callStats = db()->query(
    'SELECT COUNT(*) AS total_calls, AVG(NULLIF(avg_rtt_ms, 0)) AS avg_rtt,
            MAX(max_jitter_ms) AS max_jitter, SUM(packet_loss) AS total_loss
       FROM call_sessions WHERE state IN (\'ended\', \'active\')')->fetch_assoc();

$fileStats = ['n' => 0, 'b' => 0, 'st' => []];
$fr = db()->query('SELECT state, COUNT(*) AS n, COALESCE(SUM(size_bytes),0) AS b
                     FROM attachments GROUP BY state');
foreach ($fr ? $fr->fetch_all(MYSQLI_ASSOC) : [] as $f) {
    $fileStats['st'][(string)$f['state']] = ['n' => (int)$f['n'], 'b' => (int)$f['b']];
    $fileStats['n'] += (int)$f['n'];
    $fileStats['b'] += (int)$f['b'];
}

/* ১৪ দিনের বার্তা-গ্রাফ (ডেটা না থাকলে ০) */
$dayMap = [];
$dr = db()->query('SELECT DATE(created_at) AS d, COUNT(*) AS n FROM messages
                    WHERE created_at >= DATE_SUB(CURDATE(), INTERVAL 13 DAY)
                    GROUP BY DATE(created_at)');
foreach ($dr ? $dr->fetch_all(MYSQLI_ASSOC) : [] as $r) { $dayMap[(string)$r['d']] = (int)$r['n']; }
$days = [];
for ($i = 13; $i >= 0; $i--) {
    $d = date('Y-m-d', strtotime("-$i day"));
    $days[] = ['d' => $d, 'label' => date('j/n', strtotime($d)), 'n' => $dayMap[$d] ?? 0];
}
$maxDay = 1;
foreach ($days as $d) { if ($d['n'] > $maxDay) { $maxDay = $d['n']; } }
$sum14 = array_sum(array_column($days, 'n'));

/* ------------------------------------------------------ তালিকা-কুয়েরি ---- */
$where = [];
$params = [];
$types = '';
if ($q !== '') {
    $esc = str_replace(['\\', '%', '_'], ['\\\\', '\\%', '\\_'], $q);
    $like = '%' . $esc . '%';
    $where[] = "(c.title LIKE ? ESCAPE '\\\\'
                 OR EXISTS (SELECT 1 FROM conversation_members sx
                              JOIN users xu ON xu.id = sx.user_id
                             WHERE sx.conversation_id = c.id
                               AND xu.full_name LIKE ? ESCAPE '\\\\')
                 OR (c.kind = 'group' AND EXISTS (
                       SELECT 1 FROM messages gx
                       LEFT JOIN attachments ga ON ga.id = gx.attachment_id
                        WHERE gx.conversation_id = c.id AND gx.deleted_at IS NULL
                          AND (gx.body LIKE ? ESCAPE '\\\\'
                               OR ga.file_name LIKE ? ESCAPE '\\\\'))))";
    array_push($params, $like, $like, $like, $like);
    $types .= 'ssss';
}
if ($kind !== '') { $where[] = 'c.kind = ?'; $params[] = $kind; $types .= 's'; }
if ($activity === 'has')      { $where[] = 'c.last_msg_seq > 0'; }
if ($activity === 'empty')    { $where[] = 'c.last_msg_seq = 0'; }
if ($activity === 'deleted')  { $where[] = 'EXISTS (SELECT 1 FROM messages dm WHERE dm.conversation_id = c.id AND dm.deleted_at IS NOT NULL)'; }
if ($activity === 'files')    { $where[] = 'EXISTS (SELECT 1 FROM messages fm WHERE fm.conversation_id = c.id AND fm.kind = \'attachment\')'; }
$whereSql = $where ? ' WHERE ' . implode(' AND ', $where) : '';

$orders = [
    'active'  => 'c.last_msg_seq DESC, c.created_at DESC',
    'newest'  => 'c.created_at DESC',
    'name'    => 'COALESCE(NULLIF(c.title, \'\'),
                     GROUP_CONCAT(DISTINCT u.full_name ORDER BY u.full_name SEPARATOR \', \')) ASC',
    'members' => 'active_members DESC, c.last_msg_seq DESC',
];
$orderSql = $orders[$sort] ?? $orders['active'];

$st = db()->prepare('SELECT COUNT(*) n FROM conversations c' . $whereSql);
if ($params) { $st->bind_param($types, ...$params); }
$st->execute();
$totalRows = (int)($st->get_result()->fetch_assoc()['n'] ?? 0);
$st->close();

$listSql = 'SELECT c.id, c.kind, c.title, c.last_msg_seq, c.created_at,
                   COUNT(DISTINCT m.user_id) AS members,
                   COUNT(DISTINCT CASE WHEN m.left_at IS NULL THEN m.user_id END) AS active_members,
                   GROUP_CONCAT(DISTINCT u.full_name ORDER BY u.full_name SEPARATOR \', \') AS names,
                   CASE WHEN c.kind = \'group\' THEN
                          COALESCE(lm.body, CASE WHEN lm.kind = \'attachment\' THEN \'📎 ফাইল\' END)
                        ELSE NULL END AS preview,
                   lm.created_at AS preview_at,
                   TIMESTAMPDIFF(SECOND, COALESCE(lm.created_at, c.created_at), NOW()) AS age_s,
                   (SELECT COUNT(*) FROM messages x WHERE x.conversation_id = c.id) AS msg_count,
                   (SELECT COUNT(*) FROM messages x WHERE x.conversation_id = c.id
                      AND x.deleted_at IS NOT NULL) AS del_count
              FROM conversations c
              LEFT JOIN conversation_members m ON m.conversation_id = c.id
              LEFT JOIN users u ON u.id = m.user_id
              LEFT JOIN messages lm ON lm.conversation_id = c.id AND lm.seq = c.last_msg_seq'
         . $whereSql . ' GROUP BY c.id ORDER BY ' . $orderSql . ' LIMIT 200';
$st = db()->prepare($listSql);
if ($params) { $st->bind_param($types, ...$params); }
$st->execute();
$rows = $st->get_result()->fetch_all(MYSQLI_ASSOC);
$st->close();

/* ------------------------------------------------------ থ্রেড (একটি conv) ---- */
$conv = null;
$msgs = [];
$members = [];
$pres = [];
$maxSeq = 0;
if ($convId !== '') {
    $st = db()->prepare('SELECT * FROM conversations WHERE id = ? LIMIT 1');
    $st->bind_param('s', $convId);
    $st->execute();
    $conv = $st->get_result()->fetch_assoc();
    $st->close();

    if ($conv) {
        $st = db()->prepare(
            'SELECT u.id, u.full_name, u.email, u.role, m.member_role, m.joined_at, m.left_at
               FROM conversation_members m JOIN users u ON u.id = m.user_id
              WHERE m.conversation_id = ? ORDER BY m.joined_at');
        $st->bind_param('s', $convId);
        $st->execute();
        $members = $st->get_result()->fetch_all(MYSQLI_ASSOC);
        $st->close();

        if ($members) {
            $ids = array_column($members, 'id');
            $ph = implode(',', array_fill(0, count($ids), '?'));
            $st = db()->prepare(
                "SELECT user_id, TIMESTAMPDIFF(SECOND, MAX(last_seen_at), NOW()) AS age_s
                   FROM auth_tokens WHERE user_id IN ($ph) GROUP BY user_id");
            $st->bind_param(str_repeat('s', count($ids)), ...$ids);
            $st->execute();
            foreach ($st->get_result()->fetch_all(MYSQLI_ASSOC) as $p) {
                $pres[(string)$p['user_id']] = $p['age_s'] === null ? null : (int)$p['age_s'];
            }
            $st->close();
        }

        // 🔒 N-১৩: direct-এ body/ফাইল-নাম কুয়েরিতেই NULL
        $wantBody = ((string)($conv['kind'] ?? '')) === 'group';
        $st = db()->prepare(
            'SELECT m.seq, m.kind, ' . ($wantBody ? 'm.body' : 'NULL AS body') . ',
                    ' . ($wantBody ? 'a.file_name, a.size_bytes, a.mime_type'
                                   : 'NULL AS file_name, NULL AS size_bytes, NULL AS mime_type') . ',
                    m.created_at, m.deleted_at, m.edited_at, u.full_name AS author
               FROM messages m
               LEFT JOIN attachments a ON a.id = m.attachment_id
               LEFT JOIN users u ON u.id = m.author_user_id
              WHERE m.conversation_id = ? ORDER BY m.seq DESC LIMIT 300');
        $st->bind_param('s', $convId);
        $st->execute();
        $msgs = array_reverse($st->get_result()->fetch_all(MYSQLI_ASSOC));
        $st->close();
        if ($msgs) { $maxSeq = (int)$msgs[count($msgs) - 1]['seq']; }
    }
}

/* ------------------------------------------------------------- CSV এক্সপোর্ট ---- */
$export = (string)($_GET['export'] ?? '');
if ($export === 'list' || $export === 'thread') {
    if ($export === 'thread' && !$conv) {
        http_response_code(400);
        header('Content-Type: text/plain; charset=utf-8');
        echo 'NO_CONV';
        exit;
    }
    header('Content-Type: text/csv; charset=utf-8');
    header('Content-Disposition: attachment; filename="messages-' . $export . '-' . date('Ymd-Hi') . '.csv"');
    header('Cache-Control: no-store');
    echo "\xEF\xBB\xBF";
    $fh = fopen('php://output', 'w');
    if ($export === 'list') {
        fputcsv($fh, ['kind', 'title', 'members', 'active_members', 'messages', 'deleted', 'last_seq', 'last_at', 'id']);
        $expSql = 'SELECT c.id, c.kind, c.title, c.last_msg_seq,
                          COUNT(DISTINCT m.user_id) AS members,
                          COUNT(DISTINCT CASE WHEN m.left_at IS NULL THEN m.user_id END) AS active_members,
                          GROUP_CONCAT(DISTINCT u.full_name ORDER BY u.full_name SEPARATOR \', \') AS names,
                          lm.created_at AS last_at,
                          (SELECT COUNT(*) FROM messages x WHERE x.conversation_id = c.id) AS msg_count,
                          (SELECT COUNT(*) FROM messages x WHERE x.conversation_id = c.id
                             AND x.deleted_at IS NOT NULL) AS del_count
                     FROM conversations c
                     LEFT JOIN conversation_members m ON m.conversation_id = c.id
                     LEFT JOIN users u ON u.id = m.user_id
                     LEFT JOIN messages lm ON lm.conversation_id = c.id AND lm.seq = c.last_msg_seq'
                . $whereSql . ' GROUP BY c.id ORDER BY ' . $orderSql . ' LIMIT 5000';
        $st = db()->prepare($expSql);
        if ($params) { $st->bind_param($types, ...$params); }
        $st->execute();
        foreach ($st->get_result()->fetch_all(MYSQLI_ASSOC) as $r) {
            $title = $r['kind'] === 'group' ? (string)($r['title'] ?? '') : (string)($r['names'] ?? '');
            if (trim($title) === '') { $title = $r['kind'] === 'group' ? 'গ্রুপ' : '১-to-১'; }
            fputcsv($fh, [
                msg_csv_safe($r['kind']), msg_csv_safe($title),
                (int)$r['members'], (int)$r['active_members'], (int)$r['msg_count'],
                (int)$r['del_count'], (int)$r['last_msg_seq'], msg_csv_safe($r['last_at']), (string)$r['id'],
            ]);
        }
        $st->close();
    } else {
        fputcsv($fh, ['seq', 'at', 'author', 'kind', 'body', 'file', 'bytes', 'mime', 'deleted', 'edited']);
        $wantBody = ((string)$conv['kind']) === 'group';
        $st = db()->prepare(
            'SELECT m.seq, m.created_at, m.kind, m.deleted_at, m.edited_at, u.full_name AS author,
                    ' . ($wantBody ? 'm.body' : 'NULL AS body') . ',
                    ' . ($wantBody ? 'a.file_name, a.size_bytes, a.mime_type'
                                   : 'NULL AS file_name, NULL AS size_bytes, NULL AS mime_type') . '
               FROM messages m
               LEFT JOIN attachments a ON a.id = m.attachment_id
               LEFT JOIN users u ON u.id = m.author_user_id
              WHERE m.conversation_id = ? ORDER BY m.seq ASC LIMIT 5000');
        $st->bind_param('s', $convId);
        $st->execute();
        foreach ($st->get_result()->fetch_all(MYSQLI_ASSOC) as $m) {
            fputcsv($fh, [
                (int)$m['seq'], msg_csv_safe($m['created_at']), msg_csv_safe($m['author']),
                msg_csv_safe($m['kind']), msg_csv_safe((string)($m['body'] ?? '')),
                msg_csv_safe((string)($m['file_name'] ?? '')), (int)($m['size_bytes'] ?? 0),
                msg_csv_safe((string)($m['mime_type'] ?? '')), $m['deleted_at'] ? 1 : 0,
                $m['edited_at'] ? msg_csv_safe((string)$m['edited_at']) : '',
            ]);
        }
        $st->close();
    }
    fclose($fh);
    exit;
}

/* --------------------------------------------------------- ফ্র্যাগমেন্ট (JSON-HTML) ---- */
$convRow = function (array $r) use ($convId, $url): string {
    $isGroup = ((string)$r['kind']) === 'group';
    $tTitle = trim((string)($r['title'] ?? ''));
    $tNames = trim((string)($r['names'] ?? ''));
    $title = $isGroup ? ($tTitle !== '' ? $tTitle : 'গ্রুপ')
                      : ($tNames !== '' ? $tNames : '১-to-১');
    $preview = $r['preview'];
    $sub = $isGroup
        ? ($preview !== null ? mb_substr((string)$preview, 0, 70) : '— কোনো বার্তা নেই')
        : '১-to-১ — কনটেন্ট গোপন (N-১৩)';
    $meta = (int)$r['active_members'] . ' সদস্য · ' . (int)$r['msg_count'] . ' বার্তা';
    if ((int)$r['del_count'] > 0) { $meta .= ' · ' . (int)$r['del_count'] . ' মোছা'; }
    $active = ((string)$r['id']) === $convId;
    ob_start(); ?>
<a class="row-i msg-conv<?= $active ? ' is-on' : '' ?>" href="<?= h($url(['conv' => (string)$r['id']])) ?>"
   data-conv="<?= h((string)$r['id']) ?>" data-seq="<?= (int)$r['last_msg_seq'] ?>">
  <span class="av<?= $isGroup ? ' grp' : '' ?>" aria-hidden="true"><?= $isGroup ? '👥' : h(msg_init($title)) ?></span>
  <span class="msg-conv-body">
    <span class="nm"><?= h($title) ?>
      <?php if (!$isGroup): ?><span class="tag">১:১</span><?php endif; ?>
      <?php if ((int)$r['msg_count'] === 0): ?><span class="tag warn">খালি</span><?php endif; ?>
      <?php if ((int)$r['del_count'] > 0): ?><span class="tag warn"><?= (int)$r['del_count'] ?> মোছা</span><?php endif; ?>
    </span>
    <span class="sub"><?= h($sub) ?></span>
    <span class="msg-conv-meta"><?= h($meta) ?></span>
  </span>
  <span class="meta"><?= h(msg_ago($r['age_s'] === null ? null : (int)$r['age_s'])) ?><br>
    <span class="msg-mono">#<?= (int)$r['last_msg_seq'] ?></span></span>
</a>
<?php return (string)ob_get_clean();
};

if ((string)($_GET['fragment'] ?? '') === 'list') {
    header('Content-Type: text/html; charset=utf-8');
    header('Cache-Control: no-store');
    header('X-Robots-Tag: noindex');
    if (!$rows) {
        echo '<div class="msg-empty">এই ফিল্টারে কোনো কথোপকথন নেই।</div>';
    }
    foreach ($rows as $r) { echo $convRow($r); }
    echo '<!--MSG_TOTAL:' . $totalRows . '-->';
    exit;
}

/* ---------------------------------------------------------------- UI ---- */
$mainTitle = $conv
    ? (($conv['kind'] === 'group') ? (string)($conv['title'] ?: 'গ্রুপ') : '১-to-১ কথোপকথন')
    : 'যোগাযোগ কেন্দ্র';

layout_header('বার্তা ও কল · যোগাযোগ কেন্দ্র', $user);
?>
<link rel="stylesheet" href="assets/comm.css">
<style>
.msg-hero{display:flex;flex-wrap:wrap;gap:12px 20px;align-items:center;justify-content:space-between;
  background:linear-gradient(135deg,#0b3d38 0%,#00695c 60%,#0f5a50 100%);color:#fff;
  border-radius:16px;padding:16px 18px;margin:2px 0 14px;box-shadow:0 12px 26px rgba(0,70,62,.18)}
.msg-kicker{display:inline-flex;align-items:center;gap:6px;font-size:12px;background:rgba(255,255,255,.16);
  padding:3px 9px;border-radius:999px;margin:0 0 7px}
.msg-hero p{margin:0;font-size:13px;line-height:1.65;color:#dcf1ed;max-width:660px}
.msg-hero code{background:rgba(0,0,0,.22);padding:1px 5px;border-radius:5px;font-size:11.5px}
.msg-live{display:flex;flex-wrap:wrap;gap:9px 12px;align-items:center;background:rgba(255,255,255,.1);
  border:1px solid rgba(255,255,255,.18);border-radius:12px;padding:8px 11px;font-size:12.5px}
.msg-dot{width:9px;height:9px;border-radius:50%;background:#ffb74d;display:inline-block}
.msg-dot.on{background:#69f0ae;box-shadow:0 0 0 0 rgba(105,240,174,.5);animation:msgPulse 2.1s infinite}
.msg-dot.err{background:#ff8a80;animation:none}
@keyframes msgPulse{0%{box-shadow:0 0 0 0 rgba(105,240,174,.45)}70%{box-shadow:0 0 0 8px rgba(105,240,174,0)}100%{box-shadow:0 0 0 0 rgba(105,240,174,0)}}
.msg-switch{display:inline-flex;align-items:center;gap:6px;cursor:pointer;user-select:none}
.msg-switch input{position:absolute;opacity:0;width:1px;height:1px}
.msg-switch span{width:32px;height:18px;border-radius:999px;background:rgba(255,255,255,.28);position:relative;display:inline-block;transition:background .15s}
.msg-switch span::after{content:"";position:absolute;top:2px;left:2px;width:14px;height:14px;border-radius:50%;background:#fff;transition:transform .15s}
.msg-switch input:checked + span{background:#26a69a}
.msg-switch input:checked + span::after{transform:translateX(14px)}
.msg-upd{color:#c9e9e3;font-size:11.5px}
.msg-kpis{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:10px;margin:0 0 14px}
.msg-kpi{position:relative;background:var(--card);border:1px solid var(--line);border-radius:13px;padding:10px 13px;overflow:hidden}
.msg-kpi::before{content:"";position:absolute;left:0;top:0;bottom:0;width:3px;background:var(--teal)}
.msg-kpi.warn::before{background:#ef9a00}.msg-kpi.bad::before{background:#c62828}
.msg-kpi .k{display:block;font-size:11.5px;color:var(--mut)}
.msg-kpi b{display:block;font-size:22px;line-height:1.25}
.msg-kpi small{display:block;font-size:11px;color:var(--mut)}
.msg-filters{display:flex;flex-wrap:wrap;gap:6px;align-items:center;margin:0 0 8px}
.msg-filters input[type=search]{flex:1 1 150px;min-width:110px}
.msg-filters select{max-width:150px;font-size:12.5px;padding:5px 7px}
.msg-convlist{max-height:52vh}
@media (max-width:979px){.msg-convlist{max-height:300px}}
.msg-conv .nm{font-weight:700;font-size:13.5px;display:flex;gap:5px;align-items:center;flex-wrap:wrap}
.msg-conv-body{min-width:0;display:block}
.msg-conv .sub{display:block;color:var(--mut);font-size:12px;line-height:1.35;
  white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:36ch}
.msg-conv-meta{display:block;font-size:11px;color:var(--mut);margin-top:2px}
.msg-conv.is-on{background:#e9f3f1;border-color:#bcdcd6}
.msg-conv .meta{font-size:11px;color:var(--mut);text-align:right;line-height:1.35}
.msg-mono{font-family:ui-monospace,Consolas,monospace;font-size:11px}
.msg-listfoot{display:flex;justify-content:space-between;align-items:center;gap:8px;
  font-size:11.5px;color:var(--mut);padding:1px 4px}
.msg-resultnote{display:flex;justify-content:space-between;gap:8px;align-items:center;
  background:#eef7f4;border:1px solid #cfe6df;border-radius:9px;padding:5px 9px;font-size:12px;color:#245c50}
.msg-thread-head{display:flex;gap:12px;align-items:center;flex-wrap:wrap;
  background:var(--card);border:1px solid var(--line);border-radius:14px;padding:12px 14px;margin:0 0 10px}
.msg-thread-head .av{width:44px;height:44px;border-radius:13px;display:grid;place-items:center;
  font-size:20px;font-weight:800;color:#fff;background:linear-gradient(135deg,var(--teal),var(--teal-2))}
.msg-thread-head h2{margin:0;font-size:17px;line-height:1.3}
.msg-thread-head .sub{color:var(--mut);font-size:12px}
.msg-thread-acts{margin-left:auto;display:flex;flex-wrap:wrap;gap:6px}
.msg-members{display:flex;flex-wrap:wrap;gap:6px;margin:0 0 10px}
.msg-member{display:inline-flex;align-items:center;gap:6px;background:#fff;border:1px solid var(--line);
  border-radius:999px;padding:3px 9px;font-size:12px}
.msg-member .dot{width:8px;height:8px}
.msg-member small{color:var(--mut);font-size:10.5px}
.msg-member.off{opacity:.72}
.msg-privacy{display:flex;gap:8px;align-items:flex-start;background:#fff8e6;border:1px solid #f0dfae;
  border-left:3px solid var(--warn);border-radius:9px;padding:8px 10px;font-size:12.5px;margin:0 0 10px}
.msg-tools{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin:0 0 8px}
.msg-tools input[type=search]{flex:1 1 170px;min-width:120px}
.msg-timeline{max-height:58vh;overflow:auto;background:#f7faf9;border:1px solid var(--line);
  border-radius:12px;padding:10px;position:relative}
.msg-bubble{max-width:86ch;margin:0 0 8px}
.msg-bubble .msg-body{word-break:break-word;margin-top:3px;text-align:left}
.msg-bubble .msg-body .txt{white-space:pre-wrap}
.msg-bubble .att{display:inline-flex;gap:5px;align-items:center;margin-top:5px;padding:3px 8px;
  border-radius:8px;background:var(--card);border:1px solid var(--line);font-size:12px}
.msg-bubble .meta-line{font-size:11px;color:var(--mut);margin-top:4px;display:flex;gap:6px;flex-wrap:wrap}
.msg-empty{padding:26px 14px;text-align:center;color:var(--mut);font-size:13px}
.msg-chart{display:flex;gap:4px;align-items:flex-end;height:118px;margin-top:8px}
.msg-chart .col{flex:1;height:100%;display:flex;flex-direction:column;justify-content:flex-end;
  align-items:center;gap:2px;min-width:0}
.msg-chart .bar{width:100%;max-width:20px;min-width:0;min-height:2px;border-radius:4px 4px 0 0;
  background:linear-gradient(180deg,#4db6ac,#00695c)}
.msg-chart .col.zero .bar{background:#dfe9e6;min-height:3px}
.msg-chart .lbl{font-size:9px;color:var(--mut);white-space:nowrap;transform:rotate(-0deg)}
.msg-cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(280px,1fr));gap:12px;align-items:start}
.msg-card{background:var(--card);border:1px solid var(--line);border-radius:13px;padding:12px 14px}
.msg-card h3{margin:0 0 6px;font-size:14.5px}
.msg-card .sub{color:var(--mut);font-size:12px}
.msg-recent{display:grid;gap:6px;margin-top:4px}
.msg-new{position:absolute;left:50%;bottom:10px;transform:translateX(-50%);z-index:5;
  box-shadow:0 6px 18px rgba(0,0,0,.18)}
.msg-new[hidden]{display:none}
.comm-main{min-width:0}
.msg-callbar{display:flex;gap:10px;flex-wrap:wrap;font-size:12.5px;color:var(--mut)}
@media (max-width:720px){
  .msg-thread-acts{margin-left:0}
  .msg-kpi b{font-size:20px}
  .msg-chart{height:92px}
  .msg-chart .lbl{font-size:8px}
}
@media (prefers-reduced-motion:reduce){.msg-dot.on{animation:none}}
</style>

<section class="msg-hero" aria-label="যোগাযোগ কেন্দ্রের সারাংশ">
  <div>
    <p class="msg-kicker">📡 বার্তা + কল · লাইভ অডিট</p>
    <p>কথোপকথন, সদস্য, মোছা-বার্তা, ফাইল আর কলের স্বাস্থ্য এক জায়গায়। ১-to-১ বার্তার
      <b>লেখা কখনো পড়া হয় না</b> (<code>N-১৩</code>) — কেবল কে, কখন, কত। গ্রুপের লেখা/ফাইল দেখা যায়।</p>
  </div>
  <div class="msg-live">
    <span class="msg-dot <?= $rtOk ? 'on' : '' ?>" id="msgDot"></span>
    <b id="msgStatus"><?php
        if ($rtOk) {
            echo $rtMode === 'pusher' ? 'Pusher লাইভ ⚡' : 'রিয়েলটাইম চালু';
        } else {
            echo 'রিয়েলটাইম বন্ধ';
        }
    ?></b>
    <label class="msg-switch" title="প্রতি ৮ সেকেন্ডে নিজে থেকে হালনাগাদ">
      <input type="checkbox" id="msgAuto" checked><span></span>স্বয়ংক্রিয়
    </label>
    <span class="msg-upd" id="msgUpdated" aria-live="polite">এখনই</span>
    <button type="button" class="btn ghost tiny" id="msgRefresh">↻ রিফ্রেশ</button>
  </div>
</section>

<div class="msg-kpis">
  <div class="msg-kpi"><span class="k">💬 কথোপকথন</span>
    <b id="kConvs"><?= (int)$totals['convs'] ?></b>
    <small id="kConvsSub">গ্রুপ <?= (int)$totals['grp'] ?> · ১:১ <?= (int)$totals['drc'] ?></small></div>
  <div class="msg-kpi"><span class="k">✉️ বার্তা</span>
    <b id="kMsgs"><?= (int)$totals['msgs'] ?></b>
    <small id="kMsgsSub">মোছা <?= (int)$totals['deleted'] ?></small></div>
  <div class="msg-kpi"><span class="k">👥 সক্রিয় সদস্য</span>
    <b id="kMembers"><?= (int)$totals['memberships'] ?></b>
    <small>সদস্যপদ সক্রিয়</small></div>
  <div class="msg-kpi"><span class="k">📞 কল</span>
    <b id="kCalls"><?= (int)($callNow['total'] ?? 0) ?></b>
    <small id="kCallsSub">চলমান <?= (int)($callNow['live'] ?? 0) ?> · রিং <?= (int)($callNow['ring'] ?? 0) ?></small></div>
  <div class="msg-kpi"><span class="k">📡 রিয়েলটাইম</span>
    <b id="kRt"><?php echo $rtOk ? ($rtMode === 'pusher' ? '⚡' : (int)($rt['sockets'] ?? 0)) : '—'; ?></b>
    <small id="kRtSub"><?php
        if ($rtOk) {
            echo $rtMode === 'pusher'
                ? 'Pusher · Cluster ' . (defined('PUSHER_CLUSTER') ? PUSHER_CLUSTER : 'ap1')
                : (int)($rt['users'] ?? 0) . ' ইউজার সংযুক্ত';
        } else {
            echo 'পোলিং মোডে চলছে';
        }
    ?></small></div>
  <div class="msg-kpi <?= (int)$totals['orphans'] > 0 ? 'warn' : '' ?>"><span class="k">🧹 এতিম</span>
    <b id="kOrphans"><?= (int)$totals['orphans'] ?></b>
    <small>সদস্য-নেই কথোপকথন</small></div>
</div>

<div class="comm-wrap comm-chat">
  <aside class="comm-side">
    <form method="get" class="msg-filters" id="convFilter" role="search">
      <?php if ($convId !== ''): ?><input type="hidden" name="conv" value="<?= h($convId) ?>"><?php endif; ?>
      <input type="search" name="q" value="<?= h($q) ?>" placeholder="🔍 নাম / শিরোনাম / গ্রুপ-লেখা" aria-label="কথোপকথন খুঁজুন">
      <select name="kind" aria-label="ধরন">
        <option value="">সব ধরন</option>
        <option value="group"<?= $kind === 'group' ? ' selected' : '' ?>>গ্রুপ</option>
        <option value="direct"<?= $kind === 'direct' ? ' selected' : '' ?>>১-to-১</option>
      </select>
      <select name="activity" aria-label="অবস্থা">
        <option value="">সব অবস্থা</option>
        <option value="has"<?= $activity === 'has' ? ' selected' : '' ?>>বার্তা আছে</option>
        <option value="empty"<?= $activity === 'empty' ? ' selected' : '' ?>>খালি</option>
        <option value="deleted"<?= $activity === 'deleted' ? ' selected' : '' ?>>মোছা আছে</option>
        <option value="files"<?= $activity === 'files' ? ' selected' : '' ?>>ফাইল আছে</option>
      </select>
      <select name="sort" aria-label="সাজান">
        <option value="active"<?= $sort === 'active' ? ' selected' : '' ?>>সক্রিয়তা</option>
        <option value="newest"<?= $sort === 'newest' ? ' selected' : '' ?>>নতুন</option>
        <option value="name"<?= $sort === 'name' ? ' selected' : '' ?>>নাম</option>
        <option value="members"<?= $sort === 'members' ? ' selected' : '' ?>>সদস্য</option>
      </select>
      <button class="btn" type="submit">ফিল্টার</button>
      <?php if ($q !== '' || $kind !== '' || $activity !== '' || $sort !== 'active'): ?>
        <a class="btn ghost" href="messages.php<?= $convId !== '' ? '?conv=' . h(rawurlencode($convId)) : '' ?>">রিসেট</a>
      <?php endif; ?>
    </form>

    <?php if ($q !== ''): ?>
      <div class="msg-resultnote">🔍 <?= (int)$totalRows ?> টি কথোপকথনে মিল
        <a href="<?= h($url(['q' => ''])) ?>">মুছুন</a></div>
    <?php endif; ?>

    <div class="comm-list msg-convlist" id="convList" aria-live="polite">
      <?php if (!$rows): ?>
        <div class="msg-empty">এই ফিল্টারে কোনো কথোপকথন নেই।</div>
      <?php endif; ?>
      <?php foreach ($rows as $r) { echo $convRow($r); } ?>
    </div>
    <div class="msg-listfoot">
      <span id="convShown">দেখানো <?= count($rows) ?> / মোট <?= (int)$totalRows ?></span>
      <a href="<?= h($url(['export' => 'list', 'conv' => ''])) ?>">⬇ CSV</a>
    </div>

    <details class="tools">
      <summary>🛠 রক্ষণাবেক্ষণ</summary>
      <form method="post" class="row" style="gap:6px;margin:6px 0;flex-wrap:wrap">
        <?= csrf_field() ?>
        <button class="btn tiny" name="act" value="purge_orphans"
          onclick="return confirm('সদস্য-নেই কথোপকথন ও তাদের বার্তা মুছে যাবে। নিশ্চিত?')">
          🧹 এতিম পরিষ্কার<?= (int)$totals['orphans'] > 0 ? ' (' . (int)$totals['orphans'] . ')' : '' ?></button>
        <button class="btn tiny ghost" name="act" value="purge_files">📎 ফাইল-কপি</button>
      </form>
      <form method="post" class="row" style="gap:6px;margin:6px 0;flex-wrap:wrap">
        <?= csrf_field() ?>
        <label style="font-size:12px">রিটেনশন
          <input type="number" name="days" value="180" min="30" max="3650" style="width:4.6em"> দিন+</label>
        <button class="btn tiny ghost" name="act" value="purge_old"
          onclick="return confirm('এই দিনের বেশি পুরোনো সব বার্তা মুছে যাবে (N-৫)। নিশ্চিত?')">চালান</button>
      </form>
      <p class="comm-hint" style="margin:4px 0 0">পার্জ বার্তা/ফাইল স্থায়ীভাবে মুছে দেয় — আগে CSV এক্সপোর্ট নিন।</p>
    </details>
  </aside>

  <main class="comm-main">
    <?php if ($conv): ?>
      <div class="msg-thread-head">
        <span class="av" aria-hidden="true"><?= $conv['kind'] === 'group' ? '👥' : '💬' ?></span>
        <div style="min-width:0">
          <h2><?= h($mainTitle) ?></h2>
          <div class="sub">
            <span class="tag"><?= $conv['kind'] === 'group' ? 'গ্রুপ' : '১-to-১' ?></span>
            <?= count($members) ?> সদস্য · seq <?= (int)$conv['last_msg_seq'] ?>
            · শুরু <?= h(dt((string)$conv['created_at'])) ?>
          </div>
        </div>
        <div class="msg-thread-acts">
          <?php if ($conv['kind'] === 'group'): ?>
            <form method="post" style="display:inline">
              <?= csrf_field() ?>
              <input type="hidden" name="act" value="toggle_announcement_only">
              <input type="hidden" name="conv_id" value="<?= h($convId) ?>">
              <button type="submit" class="btn tiny <?= ((int)($conv['is_announcement_only'] ?? 0) === 1) ? 'b-ok' : 'ghost' ?>"
                      title="<?= ((int)($conv['is_announcement_only'] ?? 0) === 1) ? 'সাধারণ সদস্যদের লেখার অনুমতি দিন' : 'শুধু অ্যাডমিন নোটিশ মোড চালু করুন' ?>">
                <?= ((int)($conv['is_announcement_only'] ?? 0) === 1) ? '📢 শুধু অ্যাডমিন মোড (চালু)' : '📢 সাধারণ মোড' ?>
              </button>
            </form>
          <?php endif; ?>
          <?php if ($conv['kind'] === 'direct' && ($conv['user_a'] ?? '') !== ''): ?>
            <?php $peer = ($conv['user_a'] === $user['id']) ? $conv['user_b'] : $conv['user_a']; ?>
            <?php if ($peer): ?>
              <a class="btn tiny" href="call.php?user_id=<?= h(rawurlencode((string)$peer)) ?>">📞 কল</a>
            <?php endif; ?>
          <?php endif; ?>
          <button type="button" class="btn tiny ghost" data-copy="<?= h($convId) ?>">📋 আইডি</button>
          <a class="btn tiny ghost" href="messages.php?export=thread&conv=<?= h(rawurlencode($convId)) ?>">⬇ CSV</a>
          <form method="post" style="display:inline"
                onsubmit="return confirm('এই কথোপকথনের সকল বার্তা মুছে ফেলবেন? সবার জন্য মুছে যাবে।');">
            <?= csrf_field() ?>
            <input type="hidden" name="act" value="clear_thread">
            <input type="hidden" name="conv_id" value="<?= h($convId) ?>">
            <button type="submit" class="btn tiny ghost" style="color:#b3261e; border-color:#b3261e;" title="সকল বার্তা মুছুন">
              🧹 সব বার্তা মুছুন
            </button>
          </form>
          <form method="post" style="display:inline"
                onsubmit="return confirm('সম্পূর্ণ কথোপকথনটি মুছে ফেলবেন? এর সমস্ত বার্তা চিরতরে মুছে যাবে।');">
            <?= csrf_field() ?>
            <input type="hidden" name="act" value="delete_conversation">
            <input type="hidden" name="conv_id" value="<?= h($convId) ?>">
            <button type="submit" class="btn tiny ghost" style="color:#b3261e; border-color:#b3261e;" title="কথোপকথন মুছে ফেলুন">
              🗑️ কথোপকথন মুছুন
            </button>
          </form>
          <a class="btn tiny ghost" href="<?= h($url(['conv' => ''])) ?>">✕ বন্ধ</a>
        </div>
      </div>

      <div class="msg-members">
        <?php foreach ($members as $m):
            $age = array_key_exists((string)$m['id'], $pres) ? $pres[(string)$m['id']] : null;
            $online = $age !== null && $age <= 90;
            $left = !empty($m['left_at']); ?>
          <span class="msg-member<?= $left ? ' off' : '' ?>" title="<?= h((string)$m['email']) ?>">
            <i class="dot<?= $online ? ' on' : '' ?>" aria-hidden="true"></i>
            <?= h((string)$m['full_name']) ?>
            <span class="tag"><?= h((string)$m['member_role']) ?></span>
            <small><?= $left ? 'বের হয়েছেন' : ($online ? 'অনলাইন' : msg_ago($age)) ?></small>
          </span>
        <?php endforeach; ?>
        <?php if (!$members): ?><span class="comm-hint">কোনো সদস্য নেই (এতিম কথোপকথন)</span><?php endif; ?>
      </div>

      <?php if ($conv['kind'] !== 'group'): ?>
        <div class="msg-privacy">🔒 <div><b>১-to-১:</b> বার্তার লেখা কুয়েরিতেই আনা হয় না (N-১৩) — এখানে কেবল
          ক্রম, সময় ও প্রেরক-মেটাডেটা। গ্রুপে লেখা/ফাইল দেখা যায়।</div></div>
      <?php endif; ?>

      <div class="msg-tools">
        <span class="chips" role="group" aria-label="বার্তা-ফিল্টার">
          <button type="button" class="chip" data-mfilter="" aria-pressed="true">সব</button>
          <button type="button" class="chip" data-mfilter="text" aria-pressed="false">লেখা</button>
          <button type="button" class="chip" data-mfilter="attachment" aria-pressed="false">ফাইল</button>
          <button type="button" class="chip" data-mfilter="deleted" aria-pressed="false">মোছা</button>
        </span>
        <input type="search" id="threadSearch" placeholder="এই থ্রেডে খুঁজুন…" aria-label="থ্রেডে খুঁজুন">
        <span class="comm-hint" id="threadShown"></span>
        <span style="flex:1"></span>
        <button type="button" class="btn tiny ghost" id="toBottom">↓ শেষে</button>
      </div>

      <div class="msg-timeline" id="threadBox">
        <div class="bubbles" id="threadBubbles" data-max="<?= (int)$maxSeq ?>"
             data-privacy="<?= $conv['kind'] === 'group' ? 'group_content' : 'metadata_only' ?>">
          <?php foreach ($msgs as $m):
              $isGroup = $conv['kind'] === 'group';
              $body = $isGroup ? (string)($m['body'] ?? '') : '';
              $file = $isGroup ? (string)($m['file_name'] ?? '') : '';
              $search = mb_strtolower($body . ' ' . $file);
              $deleted = !empty($m['deleted_at']);
              $edited = !empty($m['edited_at']); ?>
            <div class="bubble msg-bubble" data-seq="<?= (int)$m['seq'] ?>" data-kind="<?= h((string)$m['kind']) ?>"
                 data-deleted="<?= $deleted ? '1' : '0' ?>" data-edited="<?= $edited ? '1' : '0' ?>"
                 data-search="<?= h($search) ?>">
              <span class="who"><?= h((string)($m['author'] ?? '—')) ?></span>
              <span class="at"><?= h(dt((string)$m['created_at'])) ?></span>
              <div class="msg-body">
                <?php if (!$isGroup): ?>
                  <span class="muted">••• ব্যক্তিগত বার্তা (N-১৩)</span>
                <?php else: ?>
                  <span class="txt <?= $deleted ? 'muted' : '' ?>"><?= h($body) ?></span>
                  <?php if ($file !== ''): ?>
                    <span class="att">📎 <?= h($file) ?>
                      <span class="muted">(<?= h(human_size((int)$m['size_bytes'])) ?>,
                        <?= h((string)($m['mime_type'] ?? '')) ?>)</span></span>
                  <?php endif; ?>
                <?php endif; ?>
              </div>
              <div class="meta-line">
                <span>#<?= (int)$m['seq'] ?></span>
                <?php if ((string)$m['kind'] !== 'text'): ?><span class="tag"><?= h((string)$m['kind']) ?></span><?php endif; ?>
                <?php if ($deleted): ?><span class="tag warn">মোছা</span>
                <?php else: ?>
                  <form method="post" style="display:inline;margin-left:auto" onsubmit="return confirm('বার্তাটি (#<?= (int)$m['seq'] ?>) সবার জন্য মুছে ফেলবেন?')">
                    <?= csrf_field() ?>
                    <input type="hidden" name="act" value="delete_msg">
                    <input type="hidden" name="conv_id" value="<?= h($convId) ?>">
                    <input type="hidden" name="seq" value="<?= (int)$m['seq'] ?>">
                    <button type="submit" class="btn tiny ghost" style="padding:1px 6px;font-size:10px;color:var(--err);border-color:var(--err)" title="অ্যাডমিন হিসেবে বার্তাটি প্রত্যাহার/মুছুন">🗑️ সবার জন্য মুছুন</button>
                  </form>
                <?php endif; ?>
                <?php if ($edited): ?><span class="tag" title="<?= h((string)$m['edited_at']) ?>">সংশোধিত</span><?php endif; ?>
              </div>
            </div>
          <?php endforeach; ?>
          <?php if (!$msgs): ?>
            <div class="msg-empty" id="threadEmpty">এই কথোপকথনে এখনো কোনো বার্তা নেই।</div>
          <?php endif; ?>
        </div>
        <button type="button" class="btn msg-new" id="msgNew" hidden>↓ নতুন বার্তা</button>
      </div>
    <?php elseif ($convId !== ''): ?>
      <div class="msg-card" style="border-left:4px solid var(--warn)">
        <h3>⚠️ কথোপকথনটি পাওয়া যায়নি</h3>
        <p class="sub">আইডি <span class="msg-mono"><?= h($convId) ?></span> — হয় মুছে ফেলা হয়েছে, নয়তো ভুল লিংক।
          <a href="messages.php">তালিকায় ফিরে যান</a>।</p>
      </div>
    <?php else: ?>
      <div class="msg-cards">
        <div class="msg-card">
          <h3>📊 গত ১৪ দিনে বার্তা</h3>
          <div class="sub">মোট <?= (int)$sum14 ?> টি · সর্বোচ্চ <?= (int)$maxDay ?>/দিন</div>
          <div class="msg-chart" role="img" aria-label="গত ১৪ দিনের বার্তা-চার্ট">
            <?php foreach ($days as $di => $d):
                $h = $d['n'] > 0 ? max(4, (int)round($d['n'] * 100 / $maxDay)) : 2; ?>
              <div class="col<?= $d['n'] === 0 ? ' zero' : '' ?>" title="<?= h($d['d']) ?>: <?= (int)$d['n'] ?> বার্তা">
                <span class="v" style="font-size:9px;color:var(--mut)"><?= $d['n'] > 0 ? (int)$d['n'] : '' ?></span>
                <span class="bar" style="height:<?= $h ?>%"></span>
                <span class="lbl"><?= ($di % 2 === 0 || $di === 13) ? h($d['label']) : '&nbsp;' ?></span>
              </div>
            <?php endforeach; ?>
          </div>
        </div>

        <div class="msg-card">
          <h3>📎 ফাইল-সংযুক্তি</h3>
          <div class="sub">মোট <?= (int)$fileStats['n'] ?> · <?= h(human_size((int)$fileStats['b'])) ?></div>
          <div class="msg-callbar" style="margin-top:6px">
            <span>প্রস্তুত <b><?= (int)($fileStats['st']['ready']['n'] ?? 0) ?></b></span>
            <span>আপলোড <b><?= (int)($fileStats['st']['uploading']['n'] ?? 0) ?></b></span>
            <span>ব্যর্থ <b><?= (int)($fileStats['st']['failed']['n'] ?? 0) ?></b></span>
            <span>মোছা <b><?= (int)($fileStats['st']['deleted']['n'] ?? 0) ?></b></span>
          </div>
          <a class="btn tiny ghost" href="chat_files.php" style="margin-top:9px">ডিস্ক-হিসাব →</a>
        </div>

        <div class="msg-card">
          <h3>📞 কল-স্বাস্থ্য</h3>
          <?php if ($callStats && (int)$callStats['total_calls'] > 0): ?>
            <div class="msg-callbar">
              <span>সম্পন্ন/সক্রিয়: <b><?= (int)$callStats['total_calls'] ?></b></span>
              <span>গড় RTT: <b><?= $callStats['avg_rtt'] !== null ? (int)round((float)$callStats['avg_rtt']) . 'ms' : '—' ?></b></span>
              <span>জিটার: <b><?= $callStats['max_jitter'] !== null ? (int)$callStats['max_jitter'] . 'ms' : '—' ?></b></span>
              <span>লস: <b><?= (int)($callStats['total_loss'] ?? 0) ?></b> pkt</span>
            </div>
          <?php else: ?>
            <div class="sub">এখনো কল-কোয়ালিটির ডেটা নেই।</div>
          <?php endif; ?>
        </div>

        <div class="msg-card">
          <h3>⌨️ সহজ ব্যবহার</h3>
          <div class="sub" style="line-height:1.8">
            <span class="kbd">/</span> সার্চে ফোকাস · <span class="kbd">Esc</span> সার্চ/থ্রেড বন্ধ ·
            বাঁ দিকের তালিকা থেকে কথোপকথন বাছুন · <span class="kbd">↓ শেষে</span> সর্বশেষে যান।
            লাইভ পোলিং বন্ধ করতে উপরের <b>স্বয়ংক্রিয়</b> টগল ব্যবহার করুন।
          </div>
        </div>
      </div>
    <?php endif; ?>
  </main>
</div>

<div id="commToasts"></div>
<script src="assets/messages_admin.js" id="msgScript"
        data-api="comm_ajax.php"
        data-conv="<?= $conv ? h($convId) : '' ?>"
        data-max="<?= (int)$maxSeq ?>"
        data-list="<?= h($url(['fragment' => 'list'])) ?>"></script>

<?php
layout_footer();

/** সেকেন্ডকে "৩ ঘ ১২ মি"-তে (পুরোনো পেজের রিয়েলটাইম কার্ডের জন্য) */
function human_uptime(int $s): string
{
    if ($s < 60) { return $s . ' সেকেন্ড'; }
    if ($s < 3600) { return intdiv($s, 60) . ' মিনিট'; }
    return intdiv($s, 3600) . ' ঘণ্টা ' . intdiv($s % 3600, 60) . ' মিনিট';
}
