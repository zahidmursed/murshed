<?php
/**
 * admin/chat_files.php — চ্যাট-ফাইলের ডিস্ক-হিসাব (V3-এর T-১৭: "কোটা/ডিস্ক-ভরাট
 * অ্যাডমিনে দেখায়") + F১১-এর ম্যানুয়াল/অটো-পার্জের দরজা।
 *
 * শুধু **admin**। কোনো বার্তার কনটেন্ট এখানে আসে না (N-১৩) — শুধু মেটাডেটা:
 * কে কত ফাইল/বাইট ধরে আছে, কয়টি আধা-আপলোদ, কয়টির বার্তা আর নেই।
 *
 *   GET  ?format=json&…  → লাইভ-প্যানেলের জন্য একই হিসাব (JSON; শুধু পড়া)
 *   GET  ?q=&state=&kind=&uid=&live=&sort=&per=&page=  → ফিল্টার/পেজ
 *   POST (CSRF): act=purge_files → অর্বান (বার্তা-নেই/ব্যর্থ/মোছা) + ২৪ঘণ্টা
 *                পুরোনো `uploading` কপি ডিস্ক থেকে মুছে যায়।
 *                act=mark_missing  → "রো আছে, ডিস্কে ফাইল নেই" → failed
 *
 * UI: লাইভ-আপডেট (১৫s), কোটা-বার, ফিল্টার-চিপ, প্রতি-সারির বিস্তারিত ও কপি।
 */
declare(strict_types=1);
require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/../api/_file_lib.php';

date_default_timezone_set('Asia/Dhaka');   // প্যানেলের সময় (DB-র সঙ্গে মিল)

$user = require_admin_panel();

/* ---------------------------------------------------------------- ফিল্টার ---- */
$STATES = ['' => 'সব', 'ready' => 'প্রস্তুত', 'uploading' => 'আপলোড হচ্ছে',
           'failed' => 'ব্যর্থ', 'deleted' => 'মোছা'];
$KINDS  = ['' => 'সব ধরন', 'image' => 'ছবি', 'video' => 'ভিডিও',
           'audio' => 'অডিও', 'document' => 'ডকুমেন্ট'];
$LIVES  = ['' => 'সব ফাইল', 'live' => 'বার্তা আছে', 'orphan' => 'বার্তা নেই (অর্বান)'];
$SORTS  = ['newest' => 'নতুন আগে', 'oldest' => 'পুরোনো আগে',
           'largest' => 'বড় আগে', 'smallest' => 'ছোট আগে', 'name' => 'নাম (ক → হ)'];
$PERS   = [20, 50, 100];

$f = ['q' => '', 'state' => '', 'kind' => '', 'uid' => '', 'live' => '',
      'sort' => 'newest', 'per' => 20, 'page' => 1];

$f['q']     = mb_substr(trim((string)($_GET['q'] ?? '')), 0, 80);
$inState    = (string)($_GET['state'] ?? '');
$inKind     = (string)($_GET['kind'] ?? '');
$inUid      = (string)($_GET['uid'] ?? '');
$inLive     = (string)($_GET['live'] ?? '');
$inSort     = (string)($_GET['sort'] ?? '');
$inPer      = (int)($_GET['per'] ?? 20);
$f['state'] = array_key_exists($inState, $STATES) ? $inState : '';
$f['kind']  = array_key_exists($inKind, $KINDS) ? $inKind : '';
$f['uid']   = preg_match('/^[A-Za-z0-9-]{8,64}$/', $inUid) ? $inUid : '';
$f['live']  = array_key_exists($inLive, $LIVES) ? $inLive : '';
$f['sort']  = array_key_exists($inSort, $SORTS) ? $inSort : 'newest';
$f['per']   = in_array($inPer, $PERS, true) ? $inPer : 20;
$f['page']  = max(1, (int)($_GET['page'] ?? 1));

$backQs = http_build_query(array_filter([
    'q' => $f['q'], 'state' => $f['state'], 'kind' => $f['kind'], 'uid' => $f['uid'],
    'live' => $f['live'], 'sort' => $f['sort'] !== 'newest' ? $f['sort'] : '',
    'per' => $f['per'] !== 20 ? $f['per'] : '',
], static function ($v): bool { return $v !== '' && $v !== 0; }));

/* -------------------------------------------------------------- অ্যাকশন ---- */
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $act = (string)($_POST['act'] ?? '');
    if ($act === 'purge_files') {
        $orphans = file_purge_orphans(5);      // ৫ মিনিটের গ্রেস (রিট্রাই-সুযোগ)
        $stale = file_purge_stale();
        flash($orphans + $stale === 0
            ? 'মোছার মতো ফাইল-কপি পাওয়া যায়নি (সাম্প্রতিক সব রাখা হয়েছে)'
            : "✓ $orphans টি অর্বান + $stale টি আধা-আপলোড ফাইল-কপি মোছা হয়েছে");
    } elseif ($act === 'mark_missing') {
        // "রো আছে, ডিস্কে ফাইল নেই" → failed চিহ্ন (বার্তা/অডিট রাখা হয়)
        $n = file_mark_missing_failed();
        flash($n === 0 ? 'ভাঙা ফাইলের সারি পাওয়া যায়নি'
                       : "✓ $n টি সারি 'failed' করা হয়েছে — অ্যাপ আর সেগুলো ডাউনলোড করতে যাবে না");
    } else {
        flash('অজানা অ্যাকশন', 'err');
    }
    redirect('chat_files.php' . ($backQs !== '' ? '?' . $backQs : ''));
}

/* ---------------------------------------------------------------- হিসাব ---- */
$s = file_disk_stats();
$quotaBytes = (int)($s['quota_bytes'] ?? FILE_QUOTA_BYTES);
$missingSet = array_fill_keys(array_map('strval', $s['missing_blob'] ?? []), true);

// প্রতি-ইউজার কোটা-ব্যবহার (ফোনে ৫০০MB সীমা — FILE_QUOTA_BYTES)
$quota = [];
$rq = db()->query(
    'SELECT uploader_user_id AS uid, COUNT(*) n, COALESCE(SUM(size_bytes),0) b
       FROM attachments WHERE state IN (\'ready\',\'uploading\')
      GROUP BY uploader_user_id ORDER BY b DESC LIMIT 20');
foreach ($rq as $row) {
    $quota[(string)$row['uid']] = ['n' => (int)$row['n'], 'b' => (int)$row['b']];
}

// আপলোডার-তালিকা (ফিল্টার-সিলেক্টের জন্য; শুধু যাদের ফাইল আছে)
$uploaders = [];
$ru = db()->query(
    'SELECT u.id, u.email, u.full_name, COUNT(*) n
       FROM attachments a JOIN users u ON u.id = a.uploader_user_id
      GROUP BY u.id, u.email, u.full_name ORDER BY n DESC, u.email ASC LIMIT 100');
foreach ($ru as $row) {
    $uploaders[] = ['id' => (string)$row['id'], 'email' => (string)$row['email'],
                    'name' => (string)$row['full_name'], 'n' => (int)$row['n']];
}

// অর্বান/আধা-আপলোদের মোট আয়তন — "মুছলে কত খালি হবে" দেখানোর জন্য
$orphanBytes = (int)(db()->query(
    'SELECT COALESCE(SUM(a.size_bytes),0) b FROM attachments a
       LEFT JOIN messages m ON m.attachment_id = a.id AND m.deleted_at IS NULL
      WHERE a.state <> \'uploading\' AND m.id IS NULL')->fetch_assoc()['b'] ?? 0);
$staleBytes = (int)(db()->query(
    'SELECT COALESCE(SUM(size_bytes),0) b FROM attachments
      WHERE state = \'uploading\'
        AND created_at < DATE_SUB(NOW(), INTERVAL ' . (int)FILE_STALE_HOURS . ' HOUR)'
)->fetch_assoc()['b'] ?? 0);
$reclaim = $orphanBytes + $staleBytes;

/* ------------------------------------------------------- WHERE + READ ---- */
function cf_where(array $f): array
{
    $w = [];
    $p = [];
    $t = '';
    if ($f['q'] !== '') {
        $like = '%' . addcslashes($f['q'], "%_\\") . '%';
        $w[] = '(a.file_name LIKE ? OR u.email LIKE ? OR u.full_name LIKE ?)';
        array_push($p, $like, $like, $like);
        $t .= 'sss';
    }
    if ($f['state'] !== '') { $w[] = 'a.state = ?'; $p[] = $f['state']; $t .= 's'; }
    if ($f['kind'] !== '')  { $w[] = 'a.kind = ?';  $p[] = $f['kind'];  $t .= 's'; }
    if ($f['uid'] !== '')   { $w[] = 'a.uploader_user_id = ?'; $p[] = $f['uid']; $t .= 's'; }
    if ($f['live'] === 'live') {
        $w[] = 'EXISTS (SELECT 1 FROM messages m WHERE m.attachment_id = a.id AND m.deleted_at IS NULL)';
    } elseif ($f['live'] === 'orphan') {
        $w[] = '(a.state <> \'uploading\' AND NOT EXISTS
                 (SELECT 1 FROM messages m WHERE m.attachment_id = a.id AND m.deleted_at IS NULL))';
    }
    return [$w ? ' WHERE ' . implode(' AND ', $w) : '', $p, $t];
}

[$where, $params, $types] = cf_where($f);

$st = db()->prepare('SELECT COUNT(*) n FROM attachments a JOIN users u ON u.id = a.uploader_user_id' . $where);
if ($params) {
    $st->bind_param($types, ...$params);
}
$st->execute();
$total = (int)($st->get_result()->fetch_assoc()['n'] ?? 0);
$st->close();

$pages = max(1, (int)ceil($total / $f['per']));
$f['page'] = min($f['page'], $pages);
$offset = ($f['page'] - 1) * $f['per'];

$orders = [
    'newest' => 'a.created_at DESC, a.id DESC',
    'oldest' => 'a.created_at ASC, a.id ASC',
    'largest' => 'a.size_bytes DESC, a.created_at DESC',
    'smallest' => 'a.size_bytes ASC, a.created_at DESC',
    'name' => 'a.file_name ASC, a.created_at DESC',
];
$order = $orders[$f['sort']] ?? $orders['newest'];

$rows = [];
$sql = 'SELECT a.id, a.file_name, a.kind, a.mime_type, a.state, a.size_bytes,
               a.created_at, a.committed_at, a.sha256, a.chunk_count, a.conversation_id,
               u.email, u.full_name,
               (SELECT COUNT(*) FROM messages m
                 WHERE m.attachment_id = a.id AND m.deleted_at IS NULL) AS live_msgs
          FROM attachments a JOIN users u ON u.id = a.uploader_user_id'
     . $where . ' ORDER BY ' . $order . ' LIMIT ? OFFSET ?';
$st = db()->prepare($sql);
$allParams = array_merge($params, [$f['per'], $offset]);
$st->bind_param($types . 'ii', ...$allParams);
$st->execute();
$res = $st->get_result();
while ($row = $res->fetch_assoc()) {
    $rows[] = $row;
}
$st->close();

$stamp = md5(json_encode(array_map(static function (array $r): array {
    return [$r['id'], $r['state'], $r['size_bytes'], $r['live_msgs']];
}, $rows)) . '|' . $total);

/* ------------------------------------------------------------ JSON মোড ---- */
if ((string)($_GET['format'] ?? '') === 'json') {
    header('Content-Type: application/json; charset=utf-8');
    header('Cache-Control: no-store, max-age=0');
    $outRows = [];
    foreach ($rows as $row) {
        $id = (string)$row['id'];
        $outRows[] = [
            'id' => $id,
            'name' => (string)$row['file_name'],
            'kind' => (string)$row['kind'],
            'state' => (string)$row['state'],
            'size' => (int)$row['size_bytes'],
            'size_h' => human_size((int)$row['size_bytes']),
            'created' => (string)$row['created_at'],
            'committed' => (string)($row['committed_at'] ?? ''),
            'mime' => (string)$row['mime_type'],
            'sha' => (string)($row['sha256'] ?? ''),
            'chunks' => (int)$row['chunk_count'],
            'conv' => (string)$row['conversation_id'],
            'uploader' => (string)($row['full_name'] !== '' ? $row['full_name'] : $row['email']),
            'email' => (string)$row['email'],
            'live' => (int)$row['live_msgs'],
            'missing' => isset($missingSet[$id]),
        ];
    }

    $usersOut = [];
    foreach (array_slice($s['top'], 0, 8) as $t) {
        $q = $quota[(string)$t['uid']] ?? ['n' => 0, 'b' => 0];
        $usersOut[] = [
            'name' => (string)($t['name'] !== '' ? $t['name'] : $t['email']),
            'email' => (string)$t['email'],
            'n' => (int)$q['n'],
            'b' => (int)$q['b'],
            'b_h' => human_size((int)$q['b']),
            'pct' => $quotaBytes > 0 ? round($q['b'] * 100 / $quotaBytes, 1) : 0,
        ];
    }

    $statesOut = [];
    foreach ($STATES as $k => $label) {
        if ($k === '') { continue; }
        $v = $s['by_state'][$k] ?? ['n' => 0, 'b' => 0];
        $statesOut[$k] = ['label' => $label, 'n' => (int)$v['n'],
                          'b' => (int)$v['b'], 'b_h' => human_size((int)$v['b'])];
    }

    echo json_encode([
        'ok' => true,
        'at' => date('H:i:s'),
        'stamp' => $stamp,
        'total' => $total,
        'page' => $f['page'],
        'pages' => $pages,
        'per' => $f['per'],
        'disk' => [
            'bytes' => (int)$s['total_bytes'],
            'h' => human_size((int)$s['total_bytes']),
            'files' => array_sum(array_map(static function ($x) { return (int)$x['n']; }, $s['by_state'])),
        ],
        'states' => $statesOut,
        'orphans' => (int)$s['orphans'],
        'stale' => (int)$s['stale'],
        'missing' => count($missingSet),
        'reclaim' => (int)$reclaim,
        'reclaim_h' => human_size((int)$reclaim),
        'quota' => (int)$quotaBytes,
        'quota_h' => human_size($quotaBytes),
        'uploaders' => count($uploaders),
        'users' => $usersOut,
        'rows' => $outRows,
    ], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}

/* ---------------------------------------------------------------- UI ---- */
$stateBadge = static function (string $state): string {
    $map = ['ready' => ['b-ok', 'প্রস্তুত'], 'uploading' => ['b-wait', 'আপলোড হচ্ছে'],
            'failed' => ['b-no', 'ব্যর্থ'], 'deleted' => ['b-mut', 'মোছা']];
    [$cls, $label] = $map[$state] ?? ['b-mut', $state];
    return '<span class="badge ' . $cls . '">' . h($label) . '</span>';
};
$kindIcon = static function (string $kind): string {
    $map = ['image' => '🖼️', 'video' => '🎬', 'audio' => '🎵', 'document' => '📄'];
    return $map[$kind] ?? '📁';
};
$kindLabel = ['image' => 'ছবি', 'video' => 'ভিডিও', 'audio' => 'অডিও', 'document' => 'ডকুমেন্ট'];

$activeState = $s['by_state'] ?? [];
$nReady = (int)($activeState['ready']['n'] ?? 0);
$nUpload = (int)($activeState['uploading']['n'] ?? 0);
$nFailed = (int)($activeState['failed']['n'] ?? 0);
$nDeleted = (int)($activeState['deleted']['n'] ?? 0);
$nAll = $nReady + $nUpload + $nFailed + $nDeleted;
$nMissing = count($missingSet);
$topUsers = array_slice($s['top'], 0, 8);

layout_header('চ্যাট ফাইল · ডিস্ক ও কোটা', $user);
?>

<style>
/* ---- চ্যাট-ফাইল প্যানেল (পেজ-স্কোপড) ---- */
.cf-hero{position:relative;overflow:hidden;display:flex;flex-wrap:wrap;gap:14px 22px;
  align-items:center;justify-content:space-between;margin:2px 0 16px;padding:18px 20px;
  border-radius:16px;color:#fff;background:linear-gradient(135deg,#00695c 0%,#0b4a43 55%,#123f3a 100%);
  box-shadow:0 12px 26px rgba(0,70,62,.18);}
.cf-hero::after{content:"";position:absolute;inset:auto -60px -90px auto;width:260px;height:260px;
  border-radius:50%;background:radial-gradient(circle,rgba(255,255,255,.14),transparent 65%);}
.cf-hero-main{position:relative;z-index:1;max-width:640px}
.cf-kicker{display:inline-flex;align-items:center;gap:6px;font-size:12px;letter-spacing:.02em;
  background:rgba(255,255,255,.16);padding:3px 9px;border-radius:999px;margin:0 0 8px}
.cf-lede{margin:0;font-size:13.5px;line-height:1.7;color:#dff2ee}
.cf-lede code{background:rgba(0,0,0,.22);padding:1px 5px;border-radius:5px;font-size:12px}
.cf-livebar{position:relative;z-index:1;display:flex;flex-wrap:wrap;gap:10px 14px;align-items:center;
  background:rgba(255,255,255,.10);border:1px solid rgba(255,255,255,.18);border-radius:12px;
  padding:8px 12px;font-size:13px}
.cf-live{display:inline-flex;align-items:center;gap:7px;font-weight:700}
.cf-live i{width:9px;height:9px;border-radius:50%;background:#69f0ae;display:inline-block;
  box-shadow:0 0 0 0 rgba(105,240,174,.55);animation:cfPulse 2.1s infinite}
.cf-live.off i{background:#ffab91;animation:none;box-shadow:none}
.cf-live.err i{background:#ff8a80;animation:none}
@keyframes cfPulse{0%{box-shadow:0 0 0 0 rgba(105,240,174,.5)}70%{box-shadow:0 0 0 9px rgba(105,240,174,0)}100%{box-shadow:0 0 0 0 rgba(105,240,174,0)}}
.cf-updated{color:#c9e9e3;font-size:12px}
.cf-switch{display:inline-flex;align-items:center;gap:7px;cursor:pointer;user-select:none;color:#e6f5f1}
.cf-switch input{position:absolute;opacity:0;width:1px;height:1px}
.cf-switch span{width:34px;height:19px;border-radius:999px;background:rgba(255,255,255,.28);
  position:relative;transition:background .16s;display:inline-block}
.cf-switch span::after{content:"";position:absolute;top:2px;left:2px;width:15px;height:15px;
  border-radius:50%;background:#fff;transition:transform .16s}
.cf-switch input:checked + span{background:#26a69a}
.cf-switch input:checked + span::after{transform:translateX(15px)}
.cf-switch input:focus-visible + span{outline:2px solid #fff;outline-offset:2px}

.cf-kpis{display:grid;grid-template-columns:repeat(auto-fit,minmax(158px,1fr));gap:12px;margin:0 0 14px}
.cf-kpi{position:relative;background:var(--card);border:1px solid var(--line);border-radius:14px;
  padding:12px 14px 11px;overflow:hidden;transition:transform .14s,box-shadow .14s}
.cf-kpi:hover{transform:translateY(-2px);box-shadow:0 8px 18px rgba(16,32,31,.08)}
.cf-kpi::before{content:"";position:absolute;left:0;top:0;bottom:0;width:4px;background:var(--teal)}
.cf-kpi.warn::before{background:#ef9a00}.cf-kpi.bad::before{background:#c62828}
.cf-kpi .k{display:flex;align-items:center;gap:6px;color:var(--mut);font-size:12.5px;margin-bottom:2px}
.cf-kpi .v{font-size:25px;font-weight:800;line-height:1.2;letter-spacing:-.01em}
.cf-kpi .s{color:var(--mut);font-size:11.5px;margin-top:1px}

.cf-grid{display:grid;grid-template-columns:minmax(0,1.45fr) minmax(280px,1fr);gap:14px;margin:0 0 16px;align-items:start}
@media (max-width:900px){.cf-grid{grid-template-columns:1fr}}
.cf-panel{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:14px 15px}
.cf-panel h2{margin:2px 0 10px;font-size:15px;display:flex;align-items:center;gap:7px;justify-content:space-between}
.cf-panel h2 small{font-weight:400;color:var(--mut);font-size:11.5px}
.cf-users{display:grid;grid-template-columns:repeat(auto-fill,minmax(230px,1fr));gap:10px}
.cf-user{display:grid;grid-template-columns:34px 1fr;gap:9px;align-items:center;
  border:1px solid var(--line);border-radius:11px;padding:8px 10px;background:#fbfdfc}
.cf-av{width:34px;height:34px;border-radius:50%;display:grid;place-items:center;font-weight:800;
  color:#fff;background:linear-gradient(135deg,#26a69a,#00695c);font-size:13px}
.cf-u-name{font-size:12.5px;font-weight:700;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.cf-u-meta{font-size:11px;color:var(--mut);display:flex;justify-content:space-between;gap:8px;margin:1px 0 4px}
.cf-bar{height:7px;border-radius:9px;background:#e7efec;overflow:hidden}
.cf-bar i{display:block;height:100%;width:var(--p,0%);border-radius:9px;
  background:linear-gradient(90deg,#26a69a,#66bb6a);transition:width .4s ease}
.cf-bar.warn i{background:linear-gradient(90deg,#f9a825,#ef6c00)}
.cf-bar.bad i{background:linear-gradient(90deg,#e53935,#b71c1c)}

.cf-note{display:flex;gap:10px;align-items:flex-start;font-size:12.5px;color:#5b4a2f;
  background:#fff8ec;border:1px solid #f2ddb8;border-radius:11px;padding:9px 11px;margin:0 0 10px}
.cf-note.bad{background:#fdf0ef;border-color:#f0c9c5;color:#7a2620}
.cf-note b{font-weight:800}
.cf-actions{display:flex;flex-wrap:wrap;gap:8px;align-items:center;background:var(--card);
  border:1px solid var(--line);border-radius:14px;padding:11px 13px;margin:0 0 16px}
.cf-actions .cf-grow{flex:1 1 220px;color:var(--mut);font-size:12px;line-height:1.5}
.cf-actions .btn{white-space:nowrap}
.cf-danger{background:#fff;color:var(--err);border-color:#e6b4b0}
.cf-danger:hover{background:#fdf0ef}

.cf-filters{display:flex;flex-wrap:wrap;gap:8px;align-items:center;background:var(--card);
  border:1px solid var(--line);border-radius:14px;padding:10px 12px;margin:0 0 12px}
.cf-search{display:flex;align-items:center;gap:6px;flex:1 1 240px;min-width:190px;
  border:1px solid var(--line);border-radius:9px;background:#fff;padding:0 9px}
.cf-search input{flex:1;border:0;outline:0;padding:8px 0;font:inherit;background:transparent;min-width:60px}
.cf-search:focus-within{border-color:var(--teal);box-shadow:0 0 0 3px rgba(0,137,123,.12)}
.cf-chips{display:flex;flex-wrap:wrap;gap:5px}
.cf-chip{position:relative;cursor:pointer}
.cf-chip input{position:absolute;opacity:0;width:1px;height:1px}
.cf-chip span{display:inline-block;padding:5px 10px;border:1px solid var(--line);border-radius:999px;
  font-size:12px;background:#fff;color:#33463f;transition:all .13s;white-space:nowrap}
.cf-chip input:checked + span{background:var(--teal);border-color:var(--teal);color:#fff;font-weight:700}
.cf-chip input:focus-visible + span{outline:2px solid var(--teal-2);outline-offset:2px}
.cf-filters select{max-width:190px}
.cf-count{font-size:12.5px;color:var(--mut);font-weight:400}

.cf-tablewrap{background:var(--card);border:1px solid var(--line);border-radius:14px;overflow-x:auto}
.cf-tablewrap[hidden],.cf-pager[hidden]{display:none}
table.cf-table{border:0;border-radius:0;background:transparent;min-width:760px}
.cf-table th{font-size:12px;letter-spacing:.01em;background:#f2f7f5;white-space:nowrap}
.cf-table td{font-size:13px}
.cf-table tbody tr.cf-row{cursor:default}
.cf-name{display:flex;align-items:flex-start;gap:8px;min-width:0}
.cf-ic{font-size:16px;line-height:1.3}
.cf-name b{display:block;max-width:300px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-weight:700}
.cf-name small{display:block;color:var(--mut);font-size:11px;max-width:300px;overflow:hidden;
  text-overflow:ellipsis;white-space:nowrap}
.cf-mono{font-family:ui-monospace,Consolas,monospace;font-size:11.5px}
.cf-more{border:1px solid var(--line);background:#fff;color:var(--teal-2);border-radius:7px;
  padding:3px 8px;font:inherit;font-size:11.5px;cursor:pointer;white-space:nowrap}
.cf-more:hover{border-color:var(--teal);background:#f2f8f6}
.cf-detail td{background:#f8fbfa;border-top:1px dashed var(--line);padding:10px 14px 12px}
.cf-dgrid{display:grid;grid-template-columns:repeat(auto-fit,minmax(250px,1fr));gap:9px 20px;font-size:12px}
.cf-dgrid .k{color:var(--mut);font-size:11px;display:block;margin-bottom:1px}
.cf-dgrid .v{word-break:break-all}
.cf-dact{display:flex;flex-wrap:wrap;gap:6px;margin-top:8px}
.cf-dact a,.cf-dact button{font-size:11.5px;padding:3px 9px;border:1px solid var(--line);
  border-radius:7px;background:#fff;color:var(--teal-2);text-decoration:none;cursor:pointer}
.cf-empty{padding:34px 16px;text-align:center;color:var(--mut);background:var(--card);
  border:1px dashed var(--line);border-radius:14px;margin-top:12px}
.cf-empty .big{font-size:30px;display:block;margin-bottom:6px}
.cf-pager{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin:12px 0 4px;font-size:12.5px}
.cf-pager a,.cf-pager span{padding:5px 10px;border:1px solid var(--line);border-radius:8px;background:#fff;text-decoration:none}
.cf-pager span.on{background:var(--teal);border-color:var(--teal);color:#fff;font-weight:700}
.cf-pager .muted{color:var(--mut)}
.cf-toast{position:fixed;right:18px;bottom:18px;z-index:60;max-width:340px;padding:11px 14px;
  border-radius:11px;background:#10312c;color:#eafff9;box-shadow:0 12px 30px rgba(0,0,0,.25);
  font-size:13px;transform:translateY(12px);opacity:0;transition:.2s;pointer-events:none}
.cf-toast.on{transform:none;opacity:1}
.cf-toast.err{background:#4a1613}
@media (max-width:720px){
  .cf-kpi .v{font-size:22px}
  .cf-name b,.cf-name small{max-width:180px}
  .cf-hide-sm{display:none}
  .cf-filters{padding:9px}
}
@media (prefers-reduced-motion:reduce){
  .cf-live i{animation:none}.cf-kpi,.cf-bar i{transition:none}
}
</style>

<section class="cf-hero" aria-label="চ্যাট-ফাইল সারাংশ">
  <div class="cf-hero-main">
    <p class="cf-kicker">📎 বার্তা-সংযুক্তি · P৭ · শুধু মেটাডেটা</p>
    <p class="cf-lede">অ্যাপের 📎 ফাইল <code>uploads/attachments/</code>-এ থাকে; সরাসরি URL-এ খোলা যায় না
      (<code>api/file_get.php</code> সদস্যপদ-যাচাই করে)। এখানে বার্তার কনটেন্ট নয় — কে কতটা জমিয়েছে,
      কোনটা আটকে আছে, আর কোনটা নিরাপদে মোছা যায়, সেই হিসাব।</p>
  </div>
  <div class="cf-livebar">
    <span class="cf-live" id="cf-live"><i></i><b id="cf-live-label">লাইভ</b></span>
    <label class="cf-switch" title="প্রতি ১৫ সেকেন্ডে হিসাব নিজে থেকে হালনাগাদ হবে">
      <input type="checkbox" id="cf-auto" checked><span></span>স্বয়ংক্রিয়
    </label>
    <span class="cf-updated" id="cf-updated">এখনই</span>
    <button type="button" class="btn ghost tiny" id="cf-refresh">↻ রিফ্রেশ</button>
  </div>
</section>

<div id="cf-toast" class="cf-toast" role="status" aria-live="polite"></div>

<section class="cf-kpis" aria-label="মূল সংখ্যা">
  <div class="cf-kpi">
    <div class="k">💾 মোট ডেটা</div>
    <div class="v" id="cf-total-h"><?= h(human_size((int)$s['total_bytes'])) ?></div>
    <div class="s" id="cf-total-s"><?= h((string)$nAll) ?> ফাইল · <?= h((string)count($uploaders)) ?> জনের</div>
  </div>
  <div class="cf-kpi">
    <div class="k">✅ প্রস্তুত</div>
    <div class="v" id="cf-ready-n"><?= h((string)$nReady) ?></div>
    <div class="s" id="cf-ready-s"><?= h(human_size((int)($activeState['ready']['b'] ?? 0))) ?></div>
  </div>
  <div class="cf-kpi warn">
    <div class="k">⏳ আপলোড হচ্ছে</div>
    <div class="v" id="cf-up-n"><?= h((string)$nUpload) ?></div>
    <div class="s" id="cf-up-s"><?= h(human_size((int)($activeState['uploading']['b'] ?? 0))) ?></div>
  </div>
  <div class="cf-kpi bad">
    <div class="k">⛔ ব্যর্থ / মোছা</div>
    <div class="v" id="cf-fail-n"><?= h((string)($nFailed + $nDeleted)) ?></div>
    <div class="s" id="cf-fail-s"><?= h(human_size((int)(($activeState['failed']['b'] ?? 0) + ($activeState['deleted']['b'] ?? 0)))) ?></div>
  </div>
  <div class="cf-kpi <?= $s['orphans'] > 0 ? 'warn' : '' ?>">
    <div class="k">🧹 অর্বান</div>
    <div class="v" id="cf-orphan-n"><?= h((string)$s['orphans']) ?></div>
    <div class="s">বার্তা নেই — পার্জ-যোগ্য</div>
  </div>
  <div class="cf-kpi <?= $nMissing > 0 ? 'bad' : '' ?>">
    <div class="k">⚠️ ডিস্কে নেই</div>
    <div class="v" id="cf-missing-n"><?= h((string)$nMissing) ?></div>
    <div class="s">ready, কিন্তু blob হারানো</div>
  </div>
</section>

<div class="cf-grid">
  <div class="cf-panel">
    <h2>👥 কোটা-ব্যবহার <small>সীমা <?= h(human_size($quotaBytes)) ?> / জন</small></h2>
    <div class="cf-users" id="cf-users">
      <?php if (!$topUsers): ?>
        <div class="cf-empty" style="grid-column:1/-1;border:0;padding:16px">
          <span class="big">📭</span>এখনো কোনো চ্যাট-ফাইল আপলোড হয়নি।
        </div>
      <?php endif; ?>
      <?php foreach ($topUsers as $t):
          $q = $quota[(string)$t['uid']] ?? ['n' => 0, 'b' => 0];
          $pc = $quotaBytes > 0 ? min(100, round($q['b'] * 100 / $quotaBytes, 1)) : 0;
          $cls = $pc >= 90 ? 'bad' : ($pc >= 70 ? 'warn' : '');
          $nm = (string)($t['name'] !== '' ? $t['name'] : $t['email']);
          $init = function_exists('mb_substr') ? mb_substr($nm, 0, 1) : substr($nm, 0, 1); ?>
        <div class="cf-user">
          <div class="cf-av"><?= h($init) ?></div>
          <div style="min-width:0">
            <div class="cf-u-name" title="<?= h($nm) ?>"><?= h($nm) ?></div>
            <div class="cf-u-meta"><span><?= h(human_size((int)$q['b'])) ?> · <?= h((string)$q['n']) ?> ফাইল</span>
              <span><?= h((string)$pc) ?>%</span></div>
            <div class="cf-bar <?= h($cls) ?>"><i style="--p:<?= h((string)$pc) ?>%"></i></div>
          </div>
        </div>
      <?php endforeach; ?>
    </div>
  </div>

  <div class="cf-panel">
    <h2>🩺 ডিস্ক-স্বাস্থ্য</h2>
    <?php if ($s['orphans'] > 0 || $s['stale'] > 0): ?>
      <div class="cf-note">
        <span>🧹</span>
        <div><b><?= h((string)($s['orphans'] + $s['stale'])) ?> টি কপি</b> নিরাপদে মোছা যায় —
          অর্বান <?= h((string)$s['orphans']) ?> (বার্তা নেই) + পুরোনো আধা-আপলোড <?= h((string)$s['stale']) ?>।
          মুছলে প্রায় <b><?= h(human_size($reclaim)) ?></b> খালি হবে।</div>
      </div>
    <?php else: ?>
      <div class="cf-note" style="background:#eef8f2;border-color:#c6e6d5;color:#1d5c3c">
        <span>✅</span><div>অর্বান বা আটকে-থাকা আপলোড নেই — ডিস্ক পরিষ্কার।</div>
      </div>
    <?php endif; ?>
    <?php if ($nMissing > 0): ?>
      <div class="cf-note bad">
        <span>⚠️</span>
        <div><b><?= h((string)$nMissing) ?> টি ready সারির ডিস্ক-কপি নেই</b> — ফোনে ট্যাপ করলে ডাউনলোড ব্যর্থ হবে।
          কারণ: ডির হাতে মোছা / <code>uploads/</code> সরানো / ডিস্ক বদল।</div>
      </div>
    <?php endif; ?>
    <dl class="kv" style="grid-template-columns:120px 1fr;margin:6px 0 0">
      <dt>মোট ফাইল</dt><dd><?= h((string)$nAll) ?> টি</dd>
      <dt>সক্রিয় কোটা</dt><dd><?= h(human_size((int)$s['total_bytes'])) ?> ব্যবহার · মোট সীমা
        <?= h(human_size($quotaBytes * max(1, count($uploaders)))) ?> (<?= h((string)count($uploaders)) ?> জন)</dd>
      <dt>আধা-আপলোড</dt><dd><?= h((string)$s['stale']) ?> টি · <?= (int)FILE_STALE_HOURS ?> ঘণ্টা+</dd>
    </dl>
  </div>
</div>

<form method="post" class="cf-actions" action="chat_files.php<?= $backQs !== '' ? '?' . h($backQs) : '' ?>">
  <?= csrf_field() ?>
  <div class="cf-grow">ডিস্ক-কপি মোছা <b>বার্তা বা অডিট মুছবে না</b> — শুধু ফাইল। অ্যাপের ডাউনলোড-লিংক
    (<?= h((string)$s['orphans']) ?> অর্বান + <?= h((string)$s['stale']) ?> আধা-আপলোড)
    <?= $reclaim > 0 ? '≈ ' . h(human_size($reclaim)) . ' খালি হবে' : 'এখন শূন্য' ?>।</div>
  <button class="btn" name="act" value="purge_files"
    onclick="return confirm('অর্বান <?= h((string)$s['orphans']) ?> + আধা-আপলোড <?= h((string)$s['stale']) ?> টি ফাইল-কপি ডিস্ক থেকে মুছে যাবে (≈ <?= h(human_size($reclaim)) ?>)। বার্তা/অডিট অক্ষত থাকবে। চালিয়ে যাওয়া?')">
    🧹 ডিস্ক পরিষ্কার (<?= h((string)($s['orphans'] + $s['stale'])) ?>)
  </button>
  <?php if ($nMissing > 0): ?>
    <button class="btn cf-danger" name="act" value="mark_missing"
      onclick="return confirm('<?= h((string)$nMissing) ?> টি সারি \'failed\' হিসেবে চিহ্নিত হবে (ফাইল মোছা হবে না)। চালিয়ে যাওয়া?')">
      ⚠️ ভাঙা ফাইল চিহ্নিত করুন (<?= h((string)$nMissing) ?>)
    </button>
  <?php endif; ?>
  <a class="btn ghost" href="messages.php">📨 বার্তা লগ</a>
</form>

<h2 style="display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap">
  <span>🗂️ ফাইল-তালিকা</span>
  <span class="cf-count" id="cf-count">মোট <?= h((string)$total) ?> · পৃষ্ঠা <?= h((string)$f['page']) ?>/<?= h((string)$pages) ?></span>
</h2>

<form method="get" class="cf-filters" id="cf-filters" role="search">
  <label class="cf-search">
    <span aria-hidden="true">🔎</span>
    <input type="search" name="q" value="<?= h($f['q']) ?>" placeholder="ফাইলের নাম, ইউজার, ইমেইল…" autocomplete="off" aria-label="ফাইল খুঁজুন">
  </label>

  <div class="cf-chips" role="group" aria-label="অবস্থা">
    <?php foreach ($STATES as $val => $label): ?>
      <label class="cf-chip">
        <input type="radio" name="state" value="<?= h($val) ?>"<?= $f['state'] === $val ? ' checked' : '' ?>>
        <span><?= h($label) ?></span>
      </label>
    <?php endforeach; ?>
  </div>

  <select name="kind" aria-label="ধরন">
    <?php foreach ($KINDS as $val => $label): ?>
      <option value="<?= h($val) ?>"<?= $f['kind'] === $val ? ' selected' : '' ?>><?= h($label) ?></option>
    <?php endforeach; ?>
  </select>

  <select name="uid" aria-label="আপলোডার">
    <option value="">সব আপলোডার</option>
    <?php foreach ($uploaders as $u): $nm = (string)($u['name'] !== '' ? $u['name'] : $u['email']); ?>
      <option value="<?= h($u['id']) ?>"<?= $f['uid'] === $u['id'] ? ' selected' : '' ?>>
        <?= h($nm) ?> (<?= h((string)$u['n']) ?>)
      </option>
    <?php endforeach; ?>
  </select>

  <select name="live" aria-label="বার্তা-সংযোগ">
    <?php foreach ($LIVES as $val => $label): ?>
      <option value="<?= h($val) ?>"<?= $f['live'] === $val ? ' selected' : '' ?>><?= h($label) ?></option>
    <?php endforeach; ?>
  </select>

  <select name="sort" aria-label="সাজানোর ক্রম">
    <?php foreach ($SORTS as $val => $label): ?>
      <option value="<?= h($val) ?>"<?= $f['sort'] === $val ? ' selected' : '' ?>><?= h($label) ?></option>
    <?php endforeach; ?>
  </select>

  <select name="per" aria-label="প্রতি পৃষ্ঠায়">
    <?php foreach ($PERS as $n): ?>
      <option value="<?= h((string)$n) ?>"<?= $f['per'] === $n ? ' selected' : '' ?>><?= h((string)$n) ?> / পৃষ্ঠা</option>
    <?php endforeach; ?>
  </select>

  <button class="btn" type="submit">দেখুন</button>
  <a class="btn ghost" href="chat_files.php">রিসেট</a>
</form>

<div class="cf-tablewrap" id="cf-tablewrap"<?= $rows ? '' : ' hidden' ?>>
<table class="cf-table">
  <thead><tr>
    <th scope="col">ফাইল</th><th scope="col">ধরন</th><th scope="col">আয়তন</th><th scope="col">অবস্থা</th>
    <th scope="col">বার্তা</th><th scope="col">আপলোডার</th><th scope="col" class="cf-hide-sm">সময়</th><th scope="col">অ্যাকশন</th>
  </tr></thead>
  <tbody id="cf-rows">
  <?php foreach ($rows as $row):
      $id = (string)$row['id'];
      $kind = (string)$row['kind'];
      $isMissing = isset($missingSet[$id]);
      $live = (int)$row['live_msgs'];
      $sha = (string)($row['sha256'] ?? '');
      $shaShort = $sha !== '' ? substr($sha, 0, 16) . '…' . substr($sha, -8) : '—'; ?>
    <tr class="cf-row" data-id="<?= h($id) ?>">
      <td>
        <div class="cf-name">
          <span class="cf-ic" aria-hidden="true"><?= $kindIcon($kind) ?></span>
          <div style="min-width:0">
            <b title="<?= h((string)$row['file_name']) ?>"><?= h((string)$row['file_name']) ?></b>
            <small><?= h((string)$row['mime_type']) ?></small>
          </div>
        </div>
      </td>
      <td><?= h($kindLabel[$kind] ?? $kind) ?></td>
      <td><?= h(human_size((int)$row['size_bytes'])) ?></td>
      <td><?= $stateBadge((string)$row['state']) ?><?= $isMissing ? ' <span class="badge b-no">ডিস্কে নেই</span>' : '' ?></td>
      <td><?= $live > 0 ? '✓ ' . h((string)$live) : '<span class="muted">— পার্জ-যোগ্য</span>' ?></td>
      <td><?= h((string)($row['full_name'] !== '' ? $row['full_name'] : $row['email'])) ?>
        <div class="sub" style="font-size:11px"><?= h((string)$row['email']) ?></div></td>
      <td class="cf-hide-sm"><span class="cf-mono"><?= h((string)$row['created_at']) ?></span></td>
      <td><button type="button" class="cf-more" aria-expanded="false">বিস্তারিত ▾</button></td>
    </tr>
    <tr class="cf-detail" hidden>
      <td colspan="8">
        <div class="cf-dgrid">
          <div><span class="k">আইডি</span><span class="v cf-mono"><?= h($id) ?></span></div>
          <div><span class="k">MIME</span><span class="v"><?= h((string)$row['mime_type']) ?></span></div>
          <div><span class="k">SHA-256</span><span class="v cf-mono" title="<?= h($sha) ?>"><?= h($shaShort) ?></span></div>
          <div><span class="k">টুকরো</span><span class="v"><?= h((string)$row['chunk_count']) ?></span></div>
          <div><span class="k">সম্পন্ন</span><span class="v"><?= h((string)($row['committed_at'] ?? '—')) ?></span></div>
          <div><span class="k">তৈরি</span><span class="v"><?= h((string)$row['created_at']) ?></span></div>
        </div>
        <div class="cf-dact">
          <button type="button" data-copy="<?= h($id) ?>">📋 আইডি কপি</button>
          <?php if ($sha !== ''): ?>
            <button type="button" data-copy="<?= h($sha) ?>">🔑 SHA কপি</button>
          <?php endif; ?>
          <?php if ((string)$row['conversation_id'] !== ''): ?>
            <a href="messages.php?conv=<?= h(urlencode((string)$row['conversation_id'])) ?>">📨 কথোপকথন দেখুন</a>
          <?php endif; ?>
        </div>
      </td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>
</div>

<?php if (!$rows): ?>
  <div class="cf-empty" id="cf-empty">
<?php else: ?>
  <div class="cf-empty" id="cf-empty" hidden>
<?php endif; ?>
    <span class="big">🔍</span>
    <span id="cf-empty-text"><?= $total === 0 ? 'কোনো ফাইল নেই।' : 'এই ফিল্টারে কিছু মেলেনি।' ?></span>
  </div>

<div class="cf-pager" id="cf-pager"<?= $total ? '' : ' hidden' ?>>
  <span class="muted">মোট <?= h((string)$total) ?> · পৃষ্ঠা <?= h((string)$f['page']) ?>/<?= h((string)$pages) ?></span>
  <?php if ($f['page'] > 1): ?>
    <a href="chat_files.php?<?= h(($backQs !== '' ? $backQs . '&' : '') . 'page=' . ($f['page'] - 1)) ?>">← আগের</a>
  <?php endif; ?>
  <?php for ($p = max(1, $f['page'] - 2); $p <= min($pages, $f['page'] + 2); $p++): ?>
    <?php if ($p === $f['page']): ?><span class="on"><?= h((string)$p) ?></span>
    <?php else: ?><a href="chat_files.php?<?= h(($backQs !== '' ? $backQs . '&' : '') . 'page=' . $p) ?>"><?= h((string)$p) ?></a><?php endif; ?>
  <?php endfor; ?>
  <?php if ($f['page'] < $pages): ?>
    <a href="chat_files.php?<?= h(($backQs !== '' ? $backQs . '&' : '') . 'page=' . ($f['page'] + 1)) ?>">পরের →</a>
  <?php endif; ?>
</div>

<script>
(function () {
  'use strict';
  var CF = <?= json_encode([
      'qs' => $backQs,
      'page' => $f['page'],
      'per' => $f['per'],
      'stamp' => $stamp,
      'total' => $total,
      'quota' => $quotaBytes,
      'labels' => ['ready' => 'প্রস্তুত', 'uploading' => 'আপলোড হচ্ছে',
                   'failed' => 'ব্যর্থ', 'deleted' => 'মোছা'],
      'icons' => ['image' => '🖼️', 'video' => '🎬', 'audio' => '🎵', 'document' => '📄'],
      'kinds' => ['image' => 'ছবি', 'video' => 'ভিডিও', 'audio' => 'অডিও', 'document' => 'ডকুমেন্ট'],
  ], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_HEX_TAG | JSON_HEX_AMP | JSON_HEX_APOS | JSON_HEX_QUOT) ?>;

  var $ = function (id) { return document.getElementById(id); };
  var tbody = $('cf-rows');
  var toastEl = $('cf-toast');
  var liveEl = $('cf-live');
  var autoEl = $('cf-auto');
  var updatedEl = $('cf-updated');
  var countEl = $('cf-count');
  var pagerEl = $('cf-pager');
  var prevTotal = CF.total;
  var prevStamp = CF.stamp;
  var timer = null;
  var busy = false;
  var toastTimer = null;

  function toast(msg, isErr) {
    if (!toastEl) return;
    toastEl.textContent = msg;
    toastEl.className = 'cf-toast on' + (isErr ? ' err' : '');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { toastEl.className = 'cf-toast'; }, 3800);
  }

  function make(tag, cls, text) {
    var el = document.createElement(tag);
    if (cls) el.className = cls;
    if (text !== undefined && text !== null) el.textContent = String(text);
    return el;
  }

  function badge(state) {
    var cls = { ready: 'b-ok', uploading: 'b-wait', failed: 'b-no', deleted: 'b-mut' }[state] || 'b-mut';
    var b = make('span', 'badge ' + cls, CF.labels[state] || state);
    return b;
  }

  function detailRow(r) {
    var tr = make('tr', 'cf-detail'); tr.hidden = true;
    var td = make('td'); td.colSpan = 8;
    var grid = make('div', 'cf-dgrid');
    var sha = r.sha || '';
    var shaShort = sha ? sha.slice(0, 16) + '…' + sha.slice(-8) : '—';
    var pairs = [['আইডি', r.id, 'cf-mono'], ['MIME', r.mime || '—', ''],
                 ['SHA-256', shaShort, 'cf-mono'], ['টুকরো', r.chunks, ''],
                 ['সম্পন্ন', r.committed || '—', ''], ['তৈরি', r.created, '']];
    pairs.forEach(function (p) {
      var d = make('div');
      d.appendChild(make('span', 'k', p[0]));
      var v = make('span', 'v ' + p[2], p[1]);
      if (p[0] === 'SHA-256' && sha) v.title = sha;
      d.appendChild(v);
      grid.appendChild(d);
    });
    td.appendChild(grid);
    var act = make('div', 'cf-dact');
    var cp = make('button', '', '📋 আইডি কপি');
    cp.type = 'button'; cp.setAttribute('data-copy', r.id); cp.style.fontSize = '11.5px';
    act.appendChild(cp);
    if (sha) {
      var cs = make('button', '', '🔑 SHA কপি');
      cs.type = 'button'; cs.setAttribute('data-copy', sha); cs.style.fontSize = '11.5px';
      act.appendChild(cs);
    }
    if (r.conv) {
      var a = make('a', '', '📨 কথোপকথন দেখুন');
      a.href = 'messages.php?conv=' + encodeURIComponent(r.conv);
      act.appendChild(a);
    }
    td.appendChild(act);
    tr.appendChild(td);
    return tr;
  }

  function renderRows(rows, total) {
    if (!tbody) return;
    tbody.textContent = '';
    rows.forEach(function (r) {
      var tr = make('tr', 'cf-row');
      tr.setAttribute('data-id', r.id);

      var tdN = make('td');
      var wrap = make('div', 'cf-name');
      wrap.appendChild(make('span', 'cf-ic', CF.icons[r.kind] || '📁'));
      var box = make('div'); box.style.minWidth = '0';
      var b = make('b', '', r.name); b.title = r.name;
      var sm = make('small', '', r.mime);
      box.appendChild(b); box.appendChild(sm); wrap.appendChild(box);
      tdN.appendChild(wrap);

      var tdK = make('td', '', CF.kinds[r.kind] || r.kind);
      var tdS = make('td', '', r.size_h);
      var tdSt = make('td');
      tdSt.appendChild(badge(r.state));
      if (r.missing) {
        tdSt.appendChild(document.createTextNode(' '));
        tdSt.appendChild(make('span', 'badge b-no', 'ডিস্কে নেই'));
      }
      var tdM = make('td');
      if (r.live > 0) { tdM.textContent = '✓ ' + r.live; }
      else { tdM.appendChild(make('span', 'muted', '— পার্জ-যোগ্য')); }

      var tdU = make('td');
      tdU.appendChild(document.createTextNode(r.uploader));
      var em = make('div', 'sub', r.email); em.style.fontSize = '11px';
      tdU.appendChild(em);

      var tdT = make('td', 'cf-hide-sm');
      tdT.appendChild(make('span', 'cf-mono', r.created));

      var tdA = make('td');
      var more = make('button', 'cf-more', 'বিস্তারিত ▾');
      more.type = 'button'; more.setAttribute('aria-expanded', 'false');
      tdA.appendChild(more);

      [tdN, tdK, tdS, tdSt, tdM, tdU, tdT, tdA].forEach(function (x) { tr.appendChild(x); });
      tbody.appendChild(tr);
      tbody.appendChild(detailRow(r));
    });
    var empty = $('cf-empty'), wrapEl = $('cf-tablewrap'), txt = $('cf-empty-text');
    if (empty) empty.hidden = rows.length > 0;
    if (wrapEl) wrapEl.hidden = rows.length === 0;
    if (txt) txt.textContent = total === 0 ? 'কোনো ফাইল নেই।' : 'এই ফিল্টারে কিছু মেলেনি।';
  }

  function renderUsers(users) {
    var box = $('cf-users');
    if (!box) return;
    box.textContent = '';
    if (!users.length) {
      var e = make('div', 'cf-empty', 'এখনো কোনো ফাইল আপলোড হয়নি।');
      e.style.gridColumn = '1/-1'; e.style.border = '0';
      box.appendChild(e);
      return;
    }
    users.forEach(function (u) {
      var card = make('div', 'cf-user');
      var av = make('div', 'cf-av', (u.name || u.email || '?').slice(0, 1));
      var body = make('div'); body.style.minWidth = '0';
      var nm = make('div', 'cf-u-name', u.name); nm.title = u.name;
      var meta = make('div', 'cf-u-meta');
      meta.appendChild(make('span', '', u.b_h + ' · ' + u.n + ' ফাইল'));
      meta.appendChild(make('span', '', u.pct + '%'));
      var bar = make('div', 'cf-bar' + (u.pct >= 90 ? ' bad' : (u.pct >= 70 ? ' warn' : '')));
      var fill = make('i'); fill.style.setProperty('--p', Math.min(100, u.pct) + '%');
      bar.appendChild(fill);
      body.appendChild(nm); body.appendChild(meta); body.appendChild(bar);
      card.appendChild(av); card.appendChild(body);
      box.appendChild(card);
    });
  }

  function setKpi(id, value, subId, sub) {
    var el = $(id); if (el) el.textContent = value;
    if (subId) { var s = $(subId); if (s) s.textContent = sub; }
  }

  function apply(data) {
    setKpi('cf-total-h', data.disk.h);
    setKpi('cf-total-s', data.disk.files + ' ফাইল · ' + (data.uploaders || 0) + ' জনের');
    var st = data.states;
    setKpi('cf-ready-n', st.ready.n, 'cf-ready-s', st.ready.b_h);
    setKpi('cf-up-n', st.uploading.n, 'cf-up-s', st.uploading.b_h);
    setKpi('cf-fail-n', st.failed.n + st.deleted.n, 'cf-fail-s',
      humanish(st.failed.b + st.deleted.b));
    setKpi('cf-orphan-n', data.orphans);
    setKpi('cf-missing-n', data.missing);
    renderUsers(data.users);

    if (data.stamp !== prevStamp) {
      renderRows(data.rows, data.total);
      prevStamp = data.stamp;
      if (data.total > prevTotal) {
        toast('📥 ' + (data.total - prevTotal) + ' টি নতুন ফাইল এসেছে');
      }
      prevTotal = data.total;
      if (countEl) countEl.textContent = 'মোট ' + data.total + ' · পৃষ্ঠা ' + data.page + '/' + data.pages;
      renderPager(data);
    }
    if (updatedEl) updatedEl.textContent = 'হালনাগাদ ' + data.at;
    liveEl.className = 'cf-live' + (autoEl && !autoEl.checked ? ' off' : '');
  }

  function humanish(bytes) {
    var b = Number(bytes) || 0;
    if (b <= 0) return '—';
    if (b < 1024) return b + ' B';
    if (b < 1048576) return (b / 1024).toFixed(1) + ' KB';
    if (b < 1073741824) return (b / 1048576).toFixed(1) + ' MB';
    return (b / 1073741824).toFixed(2) + ' GB';
  }

  function renderPager(data) {
    if (!pagerEl) return;
    pagerEl.hidden = data.total === 0;
    pagerEl.textContent = '';
    var info = make('span', 'muted', 'মোট ' + data.total + ' · পৃষ্ঠা ' + data.page + '/' + data.pages);
    pagerEl.appendChild(info);
    var mkLink = function (label, page) {
      var a = make('a', '', label);
      var qs = new URLSearchParams(CF.qs);
      qs.set('page', page);
      a.href = 'chat_files.php?' + qs.toString();
      return a;
    };
    if (data.page > 1) pagerEl.appendChild(mkLink('← আগের', data.page - 1));
    var from = Math.max(1, data.page - 2), to = Math.min(data.pages, data.page + 2);
    for (var p = from; p <= to; p++) {
      if (p === data.page) { pagerEl.appendChild(make('span', 'on', p)); }
      else { pagerEl.appendChild(mkLink(p, p)); }
    }
    if (data.page < data.pages) pagerEl.appendChild(mkLink('পরের →', data.page + 1));
  }

  function refresh() {
    if (busy || document.hidden) return;
    busy = true;
    var qs = new URLSearchParams(CF.qs);
    qs.set('format', 'json');
    qs.set('page', CF.page);
    qs.set('per', CF.per);
    fetch('chat_files.php?' + qs.toString(), { credentials: 'same-origin', cache: 'no-store' })
      .then(function (r) { if (!r.ok) throw new Error('HTTP ' + r.status); return r.json(); })
      .then(function (data) {
        if (!data || !data.ok) throw new Error('bad payload');
        apply(data);
      })
      .catch(function () {
        liveEl.className = 'cf-live err';
        if (updatedEl) updatedEl.textContent = 'সংযোগ ব্যর্থ';
      })
      .then(function () { busy = false; });
  }

  function schedule() {
    clearInterval(timer);
    if (autoEl && autoEl.checked) timer = setInterval(refresh, 15000);
  }

  // বিস্তারিত খোলা/বন্ধ
  document.addEventListener('click', function (e) {
    var more = e.target.closest ? e.target.closest('.cf-more') : null;
    if (more) {
      var tr = more.closest('tr');
      var det = tr ? tr.nextElementSibling : null;
      if (det && det.classList.contains('cf-detail')) {
        det.hidden = !det.hidden;
        more.setAttribute('aria-expanded', det.hidden ? 'false' : 'true');
        more.textContent = det.hidden ? 'বিস্তারিত ▾' : 'লুকান ▴';
      }
      return;
    }
    var cp = e.target.closest ? e.target.closest('[data-copy]') : null;
    if (cp) {
      var txt = cp.getAttribute('data-copy') || '';
      var done = function () { toast('📋 আইডি কপি হয়েছে'); };
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(txt).then(done, function () { fallbackCopy(txt, done); });
      } else { fallbackCopy(txt, done); }
    }
  });

  function fallbackCopy(txt, done) {
    var ta = document.createElement('textarea');
    ta.value = txt; ta.style.position = 'fixed'; ta.style.opacity = '0';
    document.body.appendChild(ta); ta.select();
    try { document.execCommand('copy'); done(); } catch (err) { toast('কপি করা যায়নি', true); }
    document.body.removeChild(ta);
  }

  // ফিল্টার-ফর্ম: বদলালেই জমা, লেখার সময় ৪৫০ms থামলে
  var form = $('cf-filters');
  if (form) {
    form.addEventListener('change', function (e) {
      if (e.target && e.target.type !== 'search') form.submit();
    });
    var q = form.querySelector('input[name=q]');
    var t = null;
    if (q) {
      q.addEventListener('input', function () {
        clearTimeout(t);
        t = setTimeout(function () { form.submit(); }, 450);
      });
      q.addEventListener('keydown', function (e) {
        if (e.key === 'Enter') { e.preventDefault(); clearTimeout(t); form.submit(); }
      });
    }
  }

  if (autoEl) {
    try {
      var saved = localStorage.getItem('cf_auto');
      if (saved === '0') { autoEl.checked = false; liveEl.className = 'cf-live off'; }
    } catch (err) {}
    autoEl.addEventListener('change', function () {
      try { localStorage.setItem('cf_auto', autoEl.checked ? '1' : '0'); } catch (err) {}
      liveEl.className = 'cf-live' + (autoEl.checked ? '' : ' off');
      schedule();
      if (autoEl.checked) refresh();
    });
    schedule();
  }
  var rf = $('cf-refresh');
  if (rf) rf.addEventListener('click', refresh);
  document.addEventListener('visibilitychange', function () {
    if (!document.hidden && autoEl && autoEl.checked) refresh();
  });
})();
</script>
<?php layout_footer(); ?>
