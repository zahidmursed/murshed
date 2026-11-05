<?php
/**
 * admin/users.php — ইউজার (শিক্ষক/admin) তালিকা ও ব্যবস্থাপনা।
 * উন্নত ডিজাইন: modal form, teacher-search থেকে add, card layout।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/../api/_file_lib.php';
$me   = require_admin_panel();
$myId = (string)$me['id'];
$plainOn = pw_plain_enabled();

/* ─── helper functions ─── */
function user_by_id(string $id): ?array
{
    $st = db()->prepare('SELECT * FROM users WHERE id = ? LIMIT 1');
    $st->bind_param('s', $id);
    $st->execute();
    $r = $st->get_result()->fetch_assoc();
    return $r ?: null;
}
function user_email_taken(string $email, string $skipId = ''): bool
{
    if ($skipId !== '') {
        $st = db()->prepare('SELECT id FROM users WHERE email = ? AND id <> ? LIMIT 1');
        $st->bind_param('ss', $email, $skipId);
    } else {
        $st = db()->prepare('SELECT id FROM users WHERE email = ? LIMIT 1');
        $st->bind_param('s', $email);
    }
    $st->execute();
    return $st->get_result()->fetch_assoc() !== null;
}
function admin_count(): int
{
    return (int)db()->query("SELECT COUNT(*) AS c FROM users WHERE role='admin'")->fetch_assoc()['c'];
}
function user_upload_count(string $id): int
{
    $st = db()->prepare('SELECT COUNT(*) AS c FROM documents WHERE captured_by = ?');
    $st->bind_param('s', $id);
    $st->execute();
    return (int)$st->get_result()->fetch_assoc()['c'];
}
function revoke_user_tokens(string $id): void
{
    $st = db()->prepare('DELETE FROM auth_tokens WHERE user_id = ?');
    $st->bind_param('s', $id);
    $st->execute();
}
function revoke_one_token(string $uid, string $deviceId, string $prefix): bool
{
    if ($deviceId !== '') {
        $st = db()->prepare('DELETE FROM auth_tokens WHERE user_id = ? AND device_id = ?');
        $st->bind_param('ss', $uid, $deviceId);
        $st->execute();
        return $st->affected_rows > 0;
    }
    if (strlen($prefix) >= 6) {
        $like = $prefix . '%';
        $st = db()->prepare('DELETE FROM auth_tokens WHERE user_id = ? AND token LIKE ?');
        $st->bind_param('ss', $uid, $like);
        $st->execute();
        return $st->affected_rows > 0;
    }
    return false;
}
function user_sessions(string $uid): array
{
    $st = db()->prepare(
        'SELECT token, device_id, device_model, device_manufacturer,
                android_version, app_version, last_seen_at, expires_at
           FROM auth_tokens
          WHERE user_id = ? AND expires_at > NOW()
          ORDER BY last_seen_at DESC');
    $st->bind_param('s', $uid);
    $st->execute();
    return $st->get_result()->fetch_all(MYSQLI_ASSOC);
}

/**
 * admin ব্রাউজার সেশনের জন্য auth_token নিশ্চিত করে (call.php-র মতো)।
 * device_id='browser-admin' — call.php-র মতোই একই row, তাই call.php খোলা থাকলেও
 * users.php থেকে কল করা যাবে একই টোকেনে।
 */
function get_browser_admin_token(string $userId): string
{
    $st = db()->prepare(
        "SELECT token FROM auth_tokens
          WHERE user_id = ? AND device_id = 'browser-admin' AND expires_at > NOW()
          LIMIT 1");
    $st->bind_param('s', $userId);
    $st->execute();
    $row = $st->get_result()->fetch_assoc();
    $st->close();
    if ($row && !empty($row['token'])) {
        return (string)$row['token'];
    }
    $token = 'WEB' . bin2hex(random_bytes(24));
    $st = db()->prepare(
        "INSERT INTO auth_tokens (token, user_id, device_id, device_model, created_at, expires_at)
         VALUES (?, ?, 'browser-admin', 'Chrome/Browser (Admin Web)', NOW(), DATE_ADD(NOW(), INTERVAL 7 DAY))");
    $st->bind_param('ss', $token, $userId);
    $st->execute();
    $st->close();
    return $token;
}

/**
 * দুই ইউজারের মধ্যে direct conversation আছে কি না — থাকলে id ফেরত দেয়, নইলে null।
 * user_a < user_b (lexical) শর্ত মেনে চলে।
 */
function find_direct_conv(string $uid1, string $uid2): ?string
{
    $a = min($uid1, $uid2);
    $b = max($uid1, $uid2);
    $st = db()->prepare(
        "SELECT id FROM conversations WHERE kind='direct' AND user_a=? AND user_b=? LIMIT 1");
    $st->bind_param('ss', $a, $b);
    $st->execute();
    $r = $st->get_result()->fetch_assoc();
    $st->close();
    return $r ? (string)$r['id'] : null;
}

/** teachers টেবিল থেকে নাম/মোবাইল/UID অনুযায়ী অনুসন্ধান */
function teacher_search(string $q): array
{
    $q = trim($q);
    if ($q === '') return [];
    $like = '%' . $q . '%';
    $st = db()->prepare(
        'SELECT t.class_name, t.forik, t.name_bn, t.name_en, t.mobile, t.uid, t.designation,
                (SELECT u.id FROM users u WHERE u.email = CONCAT(LOWER(REPLACE(COALESCE(t.name_en,t.name_bn)," ",".")),
                    "@jamiatussunnah.edu") LIMIT 1) AS already_user
           FROM teachers t
          WHERE (t.name_bn LIKE ? OR t.name_en LIKE ? OR t.mobile LIKE ?
                 OR CAST(t.uid AS CHAR) LIKE ?)
          ORDER BY t.name_bn LIMIT 20');
    $st->bind_param('ssss', $like, $like, $like, $like);
    $st->execute();
    return $st->get_result()->fetch_all(MYSQLI_ASSOC);
}

/* ─── POST handler ─── */
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $action = (string)($_POST['action'] ?? '');
    $uid    = trim((string)($_POST['uid'] ?? ''));
    $target = $uid !== '' ? user_by_id($uid) : null;

    if ($action === 'create') {
        $email = strtolower(trim((string)($_POST['email'] ?? '')));
        $name  = trim((string)($_POST['full_name'] ?? ''));
        $pass  = (string)($_POST['password'] ?? '');
        $role  = (string)($_POST['role'] ?? 'teacher') === 'admin' ? 'admin' : 'teacher';
        if (!filter_var($email, FILTER_VALIDATE_EMAIL)) {
            flash('সঠিক ইমেইল দিন।', 'err');
        } elseif ($name === '') {
            flash('নাম দিন।', 'err');
        } elseif (strlen($pass) < 6) {
            flash('পাসওয়ার্ড কমপক্ষে ৬ অক্ষরের হতে হবে।', 'err');
        } elseif (user_email_taken($email)) {
            flash('এই ইমেইলে ইউজার আগেই আছে।', 'err');
        } else {
            $newId = uuid4();
            $p = pw_store($pass);
            if (($p['plain'] ?? null) !== null) {
                $ins = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash, password_plain) VALUES (?,?,?,?,?,?)');
                $ins->bind_param('ssssss', $newId, $email, $name, $role, $p['hash'], $p['plain']);
            } else {
                $ins = db()->prepare('INSERT INTO users (id, email, full_name, role, password_hash) VALUES (?,?,?,?,?)');
                $ins->bind_param('sssss', $newId, $email, $name, $role, $p['hash']);
            }
            $ins->execute();
            flash("✓ ইউজার তৈরি হয়েছে: $name ($email) — পাসওয়ার্ডটি তাকে জানিয়ে দিন।");
        }
    } elseif ($action === 'password' && $target) {
        $new = (string)($_POST['password'] ?? '');
        if (strlen($new) < 6) {
            flash('নতুন পাসওয়ার্ড কমপক্ষে ৬ অক্ষরের হতে হবে।', 'err');
        } elseif (pw_check($target, $new)) {
            flash('পাসওয়ার্ডটি একই আছে — বদলানোর দরকার নেই।', 'err');
        } else {
            pw_save($uid, $new);
            revoke_user_tokens($uid);
            flash('✓ পাসওয়ার্ড বদলানো হয়েছে: ' . (string)$target['email'] . ' — সেশন বাতিল হয়েছে।');
        }
    } elseif ($action === 'revoke_token' && $target) {
        $dev  = substr(trim((string)($_POST['device_id'] ?? '')), 0, 190);
        $pfx  = substr(trim((string)($_POST['token_prefix'] ?? '')), 0, 12);
        $done = revoke_one_token($uid, $dev, $pfx);
        flash($done
            ? '✓ ওই ফোনের সেশন বাতিল হয়েছে।'
            : 'এমন কোনো সেশন পাওয়া যায়নি।', $done ? '' : 'err');
    } elseif ($action === 'revoke_all' && $target) {
        revoke_user_tokens($uid);
        flash('✓ ' . (string)$target['email'] . ' —র সব সেশন বাতিল।');
    } elseif ($action === 'role' && $target) {
        $newRole = (string)($_POST['role'] ?? '') === 'admin' ? 'admin' : 'teacher';
        if ($uid === $myId) {
            flash('নিজের ভূমিকা এখান থেকে বদলানো যায় না।', 'err');
        } elseif ($newRole === 'teacher' && (string)$target['role'] === 'admin' && admin_count() <= 1) {
            flash('সর্বশেষ admin-কে teacher করা যাবে না।', 'err');
        } else {
            $up = db()->prepare('UPDATE users SET role = ? WHERE id = ?');
            $up->bind_param('ss', $newRole, $uid);
            $up->execute();
            revoke_user_tokens($uid);
            flash('✓ ভূমিকা বদলানো হয়েছে → ' . $newRole);
        }
    } elseif ($action === 'delete' && $target) {
        if ($uid === $myId) {
            flash('নিজের অ্যাকাউন্ট মুছে ফেলা যায় না।', 'err');
        } elseif ((string)$target['role'] === 'admin' && admin_count() <= 1) {
            flash('সর্বশেষ admin মুছে ফেলা যাবে না।', 'err');
        } else {
            $att = file_purge_user_files($uid);
            $del = db()->prepare('DELETE FROM users WHERE id = ?');
            $del->bind_param('s', $uid);
            $del->execute();
            $note = $att['rows'] > 0 ? " — চ্যাট-ফাইল {$att['rows']}টি মোছা হয়েছে" : '';
            flash('✓ মুছে ফেলা হয়েছে: ' . (string)$target['email'] . $note);
        }
    }
    redirect('users.php');
}

/* ─── AJAX: teacher search ─── */
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'GET' && isset($_GET['ajax_teacher_search'])) {
    header('Content-Type: application/json; charset=utf-8');
    $q = trim((string)($_GET['q'] ?? ''));
    echo json_encode(teacher_search($q));
    exit;
}

/* ─── main data ─── */
$rows = db()->query(
    "SELECT u.id, u.email, u.full_name, u.role, u.password_plain, u.created_at,
            (SELECT COUNT(*) FROM auth_tokens t WHERE t.user_id = u.id AND t.expires_at > NOW()) AS active_tokens,
            (SELECT COUNT(*) FROM documents d WHERE d.captured_by = u.id) AS uploads,
            (SELECT MAX(t2.last_seen_at) FROM auth_tokens t2 WHERE t2.user_id = u.id) AS last_seen,
            (SELECT TIMESTAMPDIFF(SECOND, MAX(t3.last_seen_at), NOW())
               FROM auth_tokens t3 WHERE t3.user_id = u.id AND t3.expires_at > NOW()) AS online_age_s
       FROM users u ORDER BY FIELD(u.role,'admin','teacher'), u.full_name"
)->fetch_all(MYSQLI_ASSOC);

$adminCount   = admin_count();
$teacherCount = (int)db()->query("SELECT COUNT(*) c FROM users WHERE role='teacher'")->fetch_assoc()['c'];

/* ── admin browser token (কল ও বার্তার জন্য) ── */
$adminToken = get_browser_admin_token($myId);

/* ── প্রতিটি ইউজারের সাথে direct conversation id pre-load ── */
$convMap = [];
foreach ($rows as $r) {
    $uid = (string)$r['id'];
    if ($uid === $myId) continue;
    $cid = find_direct_conv($myId, $uid);
    if ($cid) $convMap[$uid] = $cid;
}

layout_header('ইউজার ব্যবস্থাপনা', $me);
?>

<!-- ════════ Extra styles for this page ════════ -->
<style>
/* ─ summary stats ─ */
.usr-stats { display: flex; flex-wrap: wrap; gap: 10px; margin-bottom: 20px; }
.usr-stat  {
  flex: 1 1 140px;
  display: flex; align-items: center; gap: 12px;
  background: var(--card); border: 1px solid var(--line); border-radius: 14px;
  padding: 12px 16px;
}
.usr-stat .usi { font-size: 28px; line-height: 1; }
.usr-stat .usv { font-size: 26px; font-weight: 800; color: var(--teal-2); line-height: 1.1; }
.usr-stat .usl { font-size: 12px; color: var(--mut); margin-top: 1px; }

/* ─ toolbar ─ */
.usr-toolbar {
  display: flex; flex-wrap: wrap; gap: 8px; align-items: center;
  margin-bottom: 14px;
}
.usr-toolbar .title { font-size: 16px; font-weight: 700; flex: 1 1 auto; }
.btn-add  { background: var(--teal); color: #fff; border: none; }
.btn-find { background: #5c6bc0; color: #fff; border: none; }
.btn-add:hover  { background: var(--teal-2); }
.btn-find:hover { background: #3949ab; }

/* ─ Avatar ─ */
.usr-avatar {
  width: 36px; height: 36px; border-radius: 50%; display: inline-flex;
  align-items: center; justify-content: center;
  font-size: 15px; font-weight: 700; color: #fff; flex-shrink: 0;
  vertical-align: middle;
}
.av-admin   { background: linear-gradient(135deg,#00897b,#00695c); }
.av-teacher { background: linear-gradient(135deg,#5c6bc0,#3949ab); }

/* ─ User table ─ */
.usr-table-wrap {
  background: var(--card); border: 1px solid var(--line);
  border-radius: 14px; overflow: hidden; margin-top: 4px;
}
.usr-table { width: 100%; border-collapse: collapse; }
.usr-table thead tr { background: #eef4f2; }
.usr-table th {
  padding: 9px 12px; text-align: left; font-size: 12.5px;
  color: #33463f; font-weight: 700; border-bottom: 1px solid var(--line);
  white-space: nowrap;
}
.usr-table td {
  padding: 9px 12px; border-bottom: 1px solid var(--line);
  vertical-align: middle; font-size: 13.5px;
}
.usr-table tbody tr:last-child td { border-bottom: none; }
.usr-table tbody tr:hover { background: #f5fbfa; }

/* name cell */
.usr-namecell { display: flex; align-items: center; gap: 9px; }
.usr-namecell .un { font-weight: 600; font-size: 14px; line-height: 1.2; }
.usr-namecell .ue { font-size: 12px; color: var(--mut); }

/* password cell */
.pw-plain-badge {
  background: #fff4e0; color: #7a4000; border: 1px solid #f5d589;
  border-radius: 6px; padding: 2px 7px; font-size: 12px; font-family: monospace;
}

/* inline pw form */
.ua-pw {
  display: inline-flex; gap: 3px; align-items: center;
  background: #f3f8f7; border: 1px solid var(--line); border-radius: 7px;
  padding: 2px 3px 2px 7px; min-width: 170px;
}
.ua-pw input {
  border: none; background: transparent; font: 13px/1 inherit;
  width: 0; flex: 1; outline: none; min-width: 80px;
}
.ua-pw button { flex-shrink: 0; }

/* role form */
.role-form { display: inline-flex; gap: 3px; align-items: center; }
.role-form select { font-size: 12px; padding: 3px 5px; }
.role-form button { padding: 2px 8px; font-size: 12px; }

/* action buttons */
.btn-sm        { padding: 4px 10px; font-size: 12.5px; }
.btn-danger-sm { padding: 4px 9px; font-size: 12.5px; background:#fff;
  color: var(--err); border-color: #e6b4b0; }
.btn-danger-sm:hover { background: #fdeceb; }

/* session expand row */
.sess-details summary { cursor: pointer; font-size: 12.5px; color: var(--teal-2); }
.sess-inner { padding: 6px 0 2px; }
.sess-table { width: 100%; border-collapse: collapse; font-size: 12px;
  background: #f8fdfb; border: 1px solid var(--line); border-radius: 8px; overflow: hidden; }
.sess-table td { padding: 5px 8px; border-bottom: 1px solid var(--line); vertical-align: middle; }
.sess-table tr:last-child td { border-bottom: none; }

/* expand-row (full-width session detail row) */
.usr-expand-row td {
  background: #f2faf8; padding: 10px 16px 12px !important;
  border-bottom: 1px solid var(--line);
}

/* ─ online presence dot ─ */
.presence-dot {
  display: inline-block; width: 9px; height: 9px; border-radius: 50%;
  vertical-align: middle; margin-right: 3px; flex-shrink: 0;
}
.dot-online  { background: #22c55e; box-shadow: 0 0 0 2px #bbf7d0; animation: dotPulse 2s infinite; }
.dot-recent  { background: #f59e0b; }
.dot-offline { background: #d1d5db; }
@keyframes dotPulse {
  0%,100% { box-shadow: 0 0 0 2px #bbf7d0; }
  50%      { box-shadow: 0 0 0 4px #86efac; }
}

/* ─ comm action buttons ─ */
.comm-btns { display: inline-flex; gap: 4px; align-items: center; }
.btn-call  { padding: 4px 10px; font-size: 12px; background: #e8f5e9; color: #1b7f4b;
  border: 1px solid #a7f3d0; border-radius: 7px; cursor: pointer; white-space: nowrap; }
.btn-call:hover  { background: #bbf7d0; border-color: #4ade80; }
.btn-video { padding: 4px 10px; font-size: 12px; background: #ede9fe; color: #5b21b6;
  border: 1px solid #c4b5fd; border-radius: 7px; cursor: pointer; white-space: nowrap; }
.btn-video:hover { background: #ddd6fe; border-color: #a78bfa; }
.btn-msg   { padding: 4px 10px; font-size: 12px; background: #eff6ff; color: #1d4ed8;
  border: 1px solid #bfdbfe; border-radius: 7px; cursor: pointer; white-space: nowrap; }
.btn-msg:hover   { background: #dbeafe; border-color: #93c5fd; }
.btn-no-conv { padding: 4px 10px; font-size: 12px; background: #f9fafb; color: var(--mut);
  border: 1px dashed var(--line); border-radius: 7px; cursor: default; }

/* ─ Message quick modal ─ */
.msg-modal-body { padding: 14px 18px 18px; }
.msg-modal-body textarea {
  width: 100%; min-height: 100px; padding: 10px 12px;
  border: 1.5px solid var(--line); border-radius: 9px; font: inherit;
  font-size: 14px; resize: vertical;
}
.msg-modal-body textarea:focus { border-color: var(--teal); outline: none; }

/* ─ call/msg status toast ─ */
#commToast {
  position: fixed; bottom: 24px; left: 50%; transform: translateX(-50%);
  background: #1e293b; color: #fff; padding: 10px 20px; border-radius: 10px;
  font-size: 14px; z-index: 9000; opacity: 0;
  transition: opacity .25s; pointer-events: none; white-space: nowrap;
}
#commToast.show { opacity: 1; }

/* ─ call panel mini (fixed bottom-right) ─ */
#callMini {
  display: none; position: fixed; bottom: 24px; right: 24px; z-index: 800;
  background: #fff; border: 2px solid var(--teal); border-radius: 16px;
  padding: 14px 18px; min-width: 230px;
  box-shadow: 0 8px 32px rgba(0,0,0,.18);
  animation: slideUp .2s ease;
}
@keyframes slideUp { from { transform:translateY(20px); opacity:0; } to { transform:translateY(0); opacity:1; } }
#callMini .cm-name  { font-weight:700; font-size:15px; }
#callMini .cm-phase { font-size:12px; color:var(--mut); margin-top:2px; }
#callMini .cm-timer { font-size:22px; font-weight:700; font-family:monospace; margin:6px 0; }
#callMini .cm-acts  { display:flex; gap:8px; margin-top:8px; }
.btn-hangup { background:#ef4444; color:#fff; border:none;
  padding:6px 14px; border-radius:8px; cursor:pointer; font-size:13px; }
.btn-hangup:hover { background:#dc2626; }
.btn-mute   { background:#f0f4f3; color:var(--ink); border:1px solid var(--line);
  padding:6px 12px; border-radius:8px; cursor:pointer; font-size:13px; }
.btn-mute.muted { background:#fee2e2; color:#b91c1c; border-color:#fca5a5; }

/* ─ Incoming call overlay ─ */
#incomingOverlay {
  display: none; position: fixed; inset: 0; z-index: 1000;
  background: rgba(0,0,0,.6); align-items: center; justify-content: center;
}
#incomingOverlay.show { display: flex; }
.incoming-card {
  background: #fff; border-radius: 18px; padding: 28px 32px; text-align: center;
  box-shadow: 0 20px 60px rgba(0,0,0,.3); min-width: 280px;
}
.incoming-avatar {
  width: 70px; height: 70px; border-radius: 50%; margin: 0 auto 12px;
  background: linear-gradient(135deg,#00897b,#00695c); color:#fff;
  font-size:28px; font-weight:700; display:flex; align-items:center; justify-content:center;
  animation: ringPulse 1.2s infinite;
}
@keyframes ringPulse { 0%,100%{box-shadow:0 0 0 0 rgba(0,137,123,.4)} 50%{box-shadow:0 0 0 14px rgba(0,137,123,0)} }
.incoming-name { font-size:18px; font-weight:700; }
.incoming-sub  { font-size:13px; color:var(--mut); margin:4px 0 16px; }
.incoming-btns { display:flex; gap:12px; justify-content:center; }
.btn-accept  { background:#22c55e; color:#fff; border:none; padding:10px 22px;
  border-radius:10px; font-size:14px; cursor:pointer; font-weight:600; }
.btn-decline { background:#ef4444; color:#fff; border:none; padding:10px 22px;
  border-radius:10px; font-size:14px; cursor:pointer; font-weight:600; }

/* ═══ Modal ═══ */
.modal-backdrop {
  display: none; position: fixed; inset: 0; z-index: 500;
  background: rgba(0,0,0,.5); align-items: center; justify-content: center;
  padding: 16px;
}
.modal-backdrop.open { display: flex; }
.modal {
  background: #fff; border-radius: 16px; width: 100%;
  max-width: 520px; max-height: 90vh; overflow-y: auto;
  box-shadow: 0 20px 60px rgba(0,0,0,.25);
  animation: mup .18s ease;
}
@keyframes mup { from { transform: translateY(24px); opacity: 0; } to { transform: translateY(0); opacity: 1; } }
.modal-header {
  display: flex; align-items: center; justify-content: space-between;
  padding: 16px 18px 12px; border-bottom: 1px solid var(--line);
}
.modal-header h2 { margin: 0; font-size: 17px; }
.modal-close {
  width: 32px; height: 32px; border: none; border-radius: 50%; background: #f0f4f3;
  font-size: 18px; cursor: pointer; display: flex; align-items: center; justify-content: center;
  color: var(--mut);
}
.modal-close:hover { background: #dde8e5; color: var(--ink); }
.modal-body { padding: 16px 18px 20px; }
.form-row { margin-bottom: 14px; }
.form-row label { display: block; font-size: 13px; font-weight: 600;
  color: #33463f; margin-bottom: 5px; }
.form-row input, .form-row select {
  width: 100%; padding: 9px 11px; border: 1.5px solid var(--line);
  border-radius: 9px; font: inherit; font-size: 14px; background: #fff;
  transition: border-color .15s;
}
.form-row input:focus, .form-row select:focus { border-color: var(--teal); outline: none; }
.form-row .hint { font-size: 12px; color: var(--mut); margin-top: 4px; }
.form-row-2 { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }
.modal-footer {
  display: flex; gap: 8px; justify-content: flex-end;
  padding: 12px 18px; border-top: 1px solid var(--line);
}
.modal-footer button { min-width: 90px; }
.btn-cancel { background: #f0f4f3; color: var(--ink); border: 1px solid var(--line); }
.btn-cancel:hover { background: #e0ebe8; }

/* ─ Teacher Finder ─ */
.finder-search-row { display: flex; gap: 8px; }
.finder-search-row input { flex: 1; }
.finder-results { margin-top: 10px; max-height: 320px; overflow-y: auto; }
.finder-item {
  display: flex; align-items: center; gap: 10px; padding: 9px 10px;
  border: 1px solid var(--line); border-radius: 10px; margin-bottom: 6px;
  background: #fbfdfc; cursor: pointer; transition: background .12s, border-color .12s;
}
.finder-item:hover { background: #f0faf8; border-color: var(--teal); }
.finder-item .fi-avatar {
  width: 38px; height: 38px; border-radius: 50%;
  background: linear-gradient(135deg,#5c6bc0,#3949ab); color: #fff;
  display: flex; align-items: center; justify-content: center;
  font-size: 15px; font-weight: 700; flex-shrink: 0;
}
.finder-item .fi-info { flex: 1; min-width: 0; }
.finder-item .fi-name { font-size: 14px; font-weight: 600; }
.finder-item .fi-sub  { font-size: 12px; color: var(--mut); }
.finder-item .fi-btn  { flex-shrink: 0; }
.finder-empty { text-align: center; color: var(--mut); padding: 20px; font-size: 14px; }
.finder-loading { text-align: center; color: var(--mut); padding: 14px; font-size: 13px; }
</style>

<?php if ($plainOn): ?>
<div class="flash err" style="background:#fff4e0;color:#7a4000;border-color:#f5d589">
  ⚠️ <b>সাধারণ পাসওয়ার্ড মোড চালু</b> — ডাটাবেসে পাসওয়ার্ড সরাসরি পড়া যাচ্ছে।
  নিরাপদ করতে <code>api/config.php</code>-এ <code>PASSWORD_STORAGE = 'hash'</code> করুন।
</div>
<?php endif; ?>

<!-- ── Summary stats ── -->
<div class="usr-stats">
  <div class="usr-stat">
    <div class="usi">👥</div>
    <div>
      <div class="usv"><?= count($rows) ?></div>
      <div class="usl">মোট ইউজার</div>
    </div>
  </div>
  <div class="usr-stat">
    <div class="usi">🛡️</div>
    <div>
      <div class="usv"><?= $adminCount ?></div>
      <div class="usl">অ্যাডমিন</div>
    </div>
  </div>
  <div class="usr-stat">
    <div class="usi">👨‍🏫</div>
    <div>
      <div class="usv"><?= $teacherCount ?></div>
      <div class="usl">শিক্ষক ইউজার</div>
    </div>
  </div>
  <?php
  $totalTeachers = (int)db()->query("SELECT COUNT(*) c FROM teachers")->fetch_assoc()['c'];
  ?>
  <div class="usr-stat">
    <div class="usi">📋</div>
    <div>
      <div class="usv"><?= $totalTeachers ?></div>
      <div class="usl">শিক্ষক তালিকায়</div>
    </div>
  </div>
</div>

<!-- ── Toolbar ── -->
<div class="usr-toolbar">
  <div class="title">সকল ইউজার</div>
  <button class="btn btn-find" onclick="openFinder()">🔍 শিক্ষক খুঁজে যোগ করুন</button>
  <button class="btn btn-add"  onclick="openCreateModal()">+ নতুন ইউজার</button>
</div>

<!-- ── User Table ── -->
<?php if (empty($rows)): ?>
<div style="text-align:center;padding:48px;color:var(--mut);background:var(--card);
  border:1px solid var(--line);border-radius:14px">
  <div style="font-size:42px;margin-bottom:10px">👥</div>
  <div style="font-size:15px">কোনো ইউজার নেই।</div>
  <div style="font-size:13px;margin-top:4px">উপরের বাটন দিয়ে নতুন ইউজার যোগ করুন।</div>
</div>
<?php else: ?>

<div class="usr-table-wrap">
  <table class="usr-table">
    <thead>
      <tr>
        <th style="width:36px">#</th>
        <th>নাম ও ইমেইল</th>
        <th>ভূমিকা</th>
        <th>পাসওয়ার্ড</th>
        <th>যোগাযোগ</th>
        <th>সেশন</th>
        <th>আপলোড</th>
        <th>তৈরি</th>
        <th>অ্যাকশন</th>
      </tr>
    </thead>
    <tbody>
    <?php
    $serial = 0;
    foreach ($rows as $r):
      $serial++;
      $isMe     = (string)$r['id'] === $myId;
      $isAdm    = $r['role'] === 'admin';
      $pl       = (string)($r['password_plain'] ?? '');
      $initials = mb_substr((string)$r['full_name'], 0, 1, 'UTF-8');
      if ($initials === '') $initials = '?';
      $sessions  = user_sessions((string)$r['id']);
      $sessCount = count($sessions);
      $rowId     = 'sess_' . preg_replace('/[^a-z0-9]/i', '', (string)$r['id']);

      /* ─ presence ─ */
      $ageS   = $r['online_age_s'] !== null ? (int)$r['online_age_s'] : null;
      $tokens = (int)$r['active_tokens'];
      $isOnline = $ageS !== null && $ageS <= 90 && $tokens > 0;
      $isRecent = !$isOnline && $ageS !== null && $ageS <= 600;
      $dotClass = $isOnline ? 'dot-online' : ($isRecent ? 'dot-recent' : 'dot-offline');
      $dotTitle = $isOnline ? 'অনলাইন (লাইভ)' : ($isRecent ? 'সম্প্রতি সক্রিয়' : 'অফলাইন');

      /* ─ conversation ─ */
      $convId = $convMap[$r['id']] ?? null;
    ?>
    <!-- ── main row ── -->
    <tr id="row_<?= h((string)$r['id']) ?>">

      <!-- # -->
      <td class="muted" style="font-size:12px;text-align:center"><?= $serial ?></td>

      <!-- Name + Email -->
      <td>
        <div class="usr-namecell">
          <div class="usr-avatar <?= $isAdm ? 'av-admin' : 'av-teacher' ?>">
            <?= h($initials) ?>
          </div>
          <div>
            <div class="un">
              <span class="presence-dot <?= $dotClass ?>"
                    title="<?= $dotTitle ?>"
                    data-uid="<?= h((string)$r['id']) ?>"></span>
              <?= h((string)$r['full_name']) ?>
              <?php if ($isMe): ?>
                <span class="badge b-ok" style="font-size:10px;vertical-align:middle;margin-left:4px">আপনি</span>
              <?php endif; ?>
            </div>
            <div class="ue"><?= h((string)$r['email']) ?></div>
          </div>
        </div>
      </td>

      <!-- Role -->
      <td>
        <form method="post" class="role-form">
          <?= csrf_field() ?>
          <input type="hidden" name="action" value="role">
          <input type="hidden" name="uid" value="<?= h((string)$r['id']) ?>">
          <select name="role"<?= $isMe ? ' disabled title="নিজের ভূমিকা বদলানো যায় না"' : '' ?>>
            <option value="teacher"<?= $r['role'] === 'teacher' ? ' selected' : '' ?>>👨‍🏫 শিক্ষক</option>
            <option value="admin"<?= $r['role'] === 'admin'   ? ' selected' : '' ?>>🛡 Admin</option>
          </select>
          <?php if (!$isMe): ?>
            <button class="btn btn-sm ghost" type="submit" title="ভূমিকা বদলান">↺</button>
          <?php endif; ?>
        </form>
      </td>

      <!-- Password -->
      <td>
        <form method="post" class="ua-pw"
              onsubmit="return confirmPwChange('<?= h(addslashes((string)$r['full_name'])) ?>')">
          <?= csrf_field() ?>
          <input type="hidden" name="action" value="password">
          <input type="hidden" name="uid" value="<?= h((string)$r['id']) ?>">
          <input type="text" name="password" value="<?= h($pl) ?>"
                 placeholder="নতুন পাসওয়ার্ড…" minlength="6" autocomplete="off" required>
          <button class="btn btn-sm ghost" type="submit" title="পাসওয়ার্ড সেট করুন">সেট</button>
        </form>
      </td>

      <!-- Communication -->
      <td style="white-space:nowrap" data-comm-uid="<?= h((string)$r['id']) ?>">
        <?php if ($isMe): ?>
          <span class="muted" style="font-size:12px">—</span>
        <?php elseif ($convId): ?>
          <div class="comm-btns">
            <button class="btn-call"
                    onclick="doCall('<?= h((string)$r['id']) ?>','<?= h(addslashes((string)$r['full_name'])) ?>','<?= h($convId) ?>','audio')"
                    title="ভয়েস কল">📞 কল</button>
            <button class="btn-video"
                    onclick="doCall('<?= h((string)$r['id']) ?>','<?= h(addslashes((string)$r['full_name'])) ?>','<?= h($convId) ?>','video')"
                    title="ভিডিও কল">🎥 ভিডিও</button>
            <button class="btn-msg"
                    onclick="openMsgModal('<?= h((string)$r['id']) ?>','<?= h(addslashes((string)$r['full_name'])) ?>','<?= h($convId) ?>')"
                    title="বার্তা পাঠান">💬 বার্তা</button>
          </div>
        <?php else: ?>
          <div class="comm-btns">
            <button class="btn-call"
                    onclick="createConvThen('<?= h((string)$r['id']) ?>','<?= h(addslashes((string)$r['full_name'])) ?>','call','audio')"
                    title="কথোপকথন তৈরি করে কল">📞 কল</button>
            <button class="btn-video"
                    onclick="createConvThen('<?= h((string)$r['id']) ?>','<?= h(addslashes((string)$r['full_name'])) ?>','call','video')"
                    title="কথোপকথন তৈরি করে ভিডিও কল">🎥 ভিডিও</button>
            <button class="btn-msg"
                    onclick="createConvThen('<?= h((string)$r['id']) ?>','<?= h(addslashes((string)$r['full_name'])) ?>','msg','')"
                    title="কথোপকথন তৈরি করে বার্তা">💬 বার্তা</button>
          </div>
        <?php endif; ?>
      </td>

      <!-- Sessions -->
      <td style="white-space:nowrap">
        <?php if ($sessCount > 0): ?>
          <button class="btn btn-sm ghost" style="font-size:12px"
                  onclick="toggleSess('<?= $rowId ?>')"
                  id="btn_<?= $rowId ?>">
            📱 <?= $sessCount ?>টি
          </button>
        <?php else: ?>
          <span class="badge b-mut" style="font-size:11px">সেশন নেই</span>
        <?php endif; ?>
      </td>

      <!-- Uploads -->
      <td style="text-align:center;font-weight:600;color:var(--teal-2)">
        <?= (int)$r['uploads'] ?>
      </td>

      <!-- Created -->
      <td class="muted" style="font-size:12px;white-space:nowrap">
        <?= dt((string)$r['created_at']) ?>
      </td>

      <!-- Actions -->
      <td style="white-space:nowrap">
        <?php if (!$isMe): ?>
          <form method="post" style="display:inline"
                onsubmit="return confirm('<?= h(addslashes((string)$r['full_name'])) ?> — মুছে ফেলবেন?\nতার সব ডেটা থাকবে কিন্তু অ্যাকাউন্ট যাবে।')">
            <?= csrf_field() ?>
            <input type="hidden" name="action" value="delete">
            <input type="hidden" name="uid" value="<?= h((string)$r['id']) ?>">
            <button class="btn btn-danger-sm" type="submit">🗑 মুছুন</button>
          </form>
        <?php else: ?>
          <span class="muted" style="font-size:12px">—</span>
        <?php endif; ?>
      </td>
    </tr>

    <!-- ── expandable session row (hidden by default) ── -->
    <?php if ($sessCount > 0): ?>
    <tr class="usr-expand-row" id="<?= $rowId ?>" style="display:none">
      <td colspan="9">
        <div style="font-size:13px;font-weight:700;margin-bottom:8px;color:var(--teal-2)">
          📱 <?= h((string)$r['full_name']) ?> — <?= $sessCount ?>টি সক্রিয় সেশন
        </div>
        <table class="sess-table">
          <thead>
            <tr style="background:#eef4f2">
              <td style="font-weight:700;font-size:11.5px">ফোন</td>
              <td style="font-weight:700;font-size:11.5px">Android / অ্যাপ</td>
              <td style="font-weight:700;font-size:11.5px">শেষ সক্রিয়</td>
              <td style="font-weight:700;font-size:11.5px">মেয়াদ শেষ</td>
              <td></td>
            </tr>
          </thead>
          <tbody>
          <?php foreach ($sessions as $s):
            $dev   = (string)($s['device_id'] ?? '');
            $pfx   = substr((string)$s['token'], 0, 6);
            $label = trim(($s['device_manufacturer'] ?? '') . ' ' . ($s['device_model'] ?? ''));
            if ($label === '') $label = 'অজ্ঞাত ফোন';
          ?>
          <tr>
            <td><b><?= h($label) ?></b></td>
            <td class="muted">
              Android <?= h((string)($s['android_version'] ?? '?')) ?> ·
              অ্যাপ <?= h((string)($s['app_version'] ?? '?')) ?>
            </td>
            <td class="muted"><?= dt((string)($s['last_seen_at'] ?? '')) ?></td>
            <td class="muted"><?= dt((string)($s['expires_at'] ?? '')) ?></td>
            <td style="text-align:right">
              <form method="post">
                <?= csrf_field() ?>
                <input type="hidden" name="action" value="revoke_token">
                <input type="hidden" name="uid" value="<?= h((string)$r['id']) ?>">
                <input type="hidden" name="device_id" value="<?= h($dev) ?>">
                <input type="hidden" name="token_prefix" value="<?= h($dev==='' ? $pfx : '') ?>">
                <button class="btn btn-sm ghost" type="submit"
                        onclick="return confirm('এই ফোনের সেশন বাতিল করবেন?')">বাতিল</button>
              </form>
            </td>
          </tr>
          <?php endforeach; ?>
          </tbody>
        </table>
        <div style="margin-top:8px;display:flex;gap:8px;align-items:center">
          <form method="post">
            <?= csrf_field() ?>
            <input type="hidden" name="action" value="revoke_all">
            <input type="hidden" name="uid" value="<?= h((string)$r['id']) ?>">
            <button class="btn btn-sm ghost" type="submit"
                    onclick="return confirm('<?= h(addslashes((string)$r['full_name'])) ?> — সব সেশন বাতিল করবেন?')">
              সব সেশন বাতিল
            </button>
          </form>
          <button class="btn btn-sm ghost" onclick="toggleSess('<?= $rowId ?>')">▲ লুকান</button>
        </div>
      </td>
    </tr>
    <?php endif; ?>

    <?php endforeach; ?>
    </tbody>
  </table>
</div><!-- /.usr-table-wrap -->

<?php endif; ?>

<p class="muted" style="font-size:12.5px;margin-top:12px">
  * পাসওয়ার্ড ঘর ফাঁকা দেখালে argon2id হ্যাশ মোড — মানুষ-পাঠ্য কপি নেই।
  ইউজার লগইন করলে বা নতুন পাসওয়ার্ড সেট করলে দেখা যাবে।
</p>


<!-- ════════════════════════════════════════════════
     Modal 1: নতুন ইউজার তৈরি
════════════════════════════════════════════════ -->
<div class="modal-backdrop" id="createModal" role="dialog" aria-modal="true" aria-label="নতুন ইউজার তৈরি">
  <div class="modal">
    <div class="modal-header">
      <h2>➕ নতুন ইউজার তৈরি</h2>
      <button class="modal-close" onclick="closeModal('createModal')" aria-label="বন্ধ">×</button>
    </div>
    <form method="post">
      <?= csrf_field() ?>
      <input type="hidden" name="action" value="create">
      <div class="modal-body">
        <div class="form-row">
          <label>পূর্ণ নাম <span style="color:var(--err)">*</span></label>
          <input type="text" name="full_name" id="cf_name" required placeholder="যেমন: মাওলানা আবদুল করিম">
        </div>
        <div class="form-row">
          <label>ইমেইল <span style="color:var(--err)">*</span></label>
          <input type="email" name="email" id="cf_email" required placeholder="example@domain.com">
        </div>
        <div class="form-row-2">
          <div class="form-row" style="margin-bottom:0">
            <label>পাসওয়ার্ড (৬+) <span style="color:var(--err)">*</span></label>
            <input type="text" name="password" id="cf_pass" required minlength="6"
                   placeholder="কমপক্ষে ৬ অক্ষর" autocomplete="off">
            <div class="hint">শিক্ষককে জানিয়ে দিন</div>
          </div>
          <div class="form-row" style="margin-bottom:0">
            <label>ভূমিকা</label>
            <select name="role" id="cf_role">
              <option value="teacher">👨‍🏫 শিক্ষক</option>
              <option value="admin">🛡 Admin</option>
            </select>
          </div>
        </div>
      </div>
      <div class="modal-footer">
        <button type="button" class="btn btn-cancel" onclick="closeModal('createModal')">বাতিল</button>
        <button type="submit" class="btn btn-add">✓ তৈরি করুন</button>
      </div>
    </form>
  </div>
</div>


<!-- ════════════════════════════════════════════════
     Modal 2: Teacher Finder
════════════════════════════════════════════════ -->
<div class="modal-backdrop" id="finderModal" role="dialog" aria-modal="true" aria-label="শিক্ষক খুঁজুন">
  <div class="modal" style="max-width:580px">
    <div class="modal-header">
      <h2>🔍 শিক্ষক তালিকা থেকে ইউজার যোগ করুন</h2>
      <button class="modal-close" onclick="closeModal('finderModal')" aria-label="বন্ধ">×</button>
    </div>
    <div class="modal-body">
      <div class="finder-search-row">
        <input type="text" id="finderQ" placeholder="নাম / মোবাইল / UID দিয়ে খুঁজুন…"
               oninput="finderSearch(this.value)" autocomplete="off">
        <button class="btn" onclick="finderSearch(document.getElementById('finderQ').value)">খুঁজুন</button>
      </div>
      <div class="finder-results" id="finderResults">
        <div class="finder-empty" style="margin-top:14px">🔍 উপরে টাইপ করুন…</div>
      </div>
    </div>
    <div class="modal-footer">
      <button type="button" class="btn btn-cancel" onclick="closeModal('finderModal')">বন্ধ করুন</button>
    </div>
  </div>
</div>


<!-- ════════════════════════════════════════════════
     Modal 3: Teacher → Create User form (pre-filled)
════════════════════════════════════════════════ -->
<div class="modal-backdrop" id="fromTeacherModal" role="dialog" aria-modal="true" aria-label="শিক্ষক থেকে ইউজার">
  <div class="modal">
    <div class="modal-header">
      <h2>👨‍🏫 শিক্ষক থেকে ইউজার তৈরি</h2>
      <button class="modal-close" onclick="closeModal('fromTeacherModal')" aria-label="বন্ধ">×</button>
    </div>
    <form method="post" id="fromTeacherForm">
      <?= csrf_field() ?>
      <input type="hidden" name="action" value="create">
      <div class="modal-body">
        <div style="background:#f0faf8;border:1px solid #b0dfd7;border-radius:10px;padding:10px 12px;margin-bottom:14px;font-size:13px">
          <b id="ftTeacher">—</b><br>
          <span id="ftMeta" class="muted"></span>
        </div>
        <div class="form-row">
          <label>পূর্ণ নাম <span style="color:var(--err)">*</span></label>
          <input type="text" name="full_name" id="ft_name" required placeholder="নাম">
        </div>
        <div class="form-row">
          <label>ইমেইল <span style="color:var(--err)">*</span></label>
          <input type="email" name="email" id="ft_email" required placeholder="example@domain.com">
          <div class="hint">শিক্ষকের ইমেইল না থাকলে একটি তৈরি করুন</div>
        </div>
        <div class="form-row-2">
          <div class="form-row" style="margin-bottom:0">
            <label>পাসওয়ার্ড (৬+) <span style="color:var(--err)">*</span></label>
            <input type="text" name="password" id="ft_pass" required minlength="6"
                   placeholder="কমপক্ষে ৬ অক্ষর" autocomplete="off">
          </div>
          <div class="form-row" style="margin-bottom:0">
            <label>ভূমিকা</label>
            <select name="role" id="ft_role">
              <option value="teacher" selected>👨‍🏫 শিক্ষক</option>
              <option value="admin">🛡 Admin</option>
            </select>
          </div>
        </div>
      </div>
      <div class="modal-footer">
        <button type="button" class="btn btn-cancel" onclick="backToFinder()">← ফিরে যান</button>
        <button type="submit" class="btn btn-add">✓ ইউজার তৈরি করুন</button>
      </div>
    </form>
  </div>
</div>


<!-- ════════ JavaScript ════════ -->
<script>
/* ─── Modal helpers ─── */
function openModal(id) {
  document.getElementById(id).classList.add('open');
  document.body.style.overflow = 'hidden';
}
function closeModal(id) {
  document.getElementById(id).classList.remove('open');
  document.body.style.overflow = '';
}
function openCreateModal() { openModal('createModal'); }
function openFinder()       { openModal('finderModal'); document.getElementById('finderQ').focus(); }
function backToFinder()     { closeModal('fromTeacherModal'); openFinder(); }

/* close on backdrop click */
['createModal','finderModal','fromTeacherModal'].forEach(function(id) {
  document.getElementById(id).addEventListener('click', function(e) {
    if (e.target === this) closeModal(id);
  });
});
/* close on Escape */
document.addEventListener('keydown', function(e) {
  if (e.key === 'Escape') {
    ['createModal','finderModal','fromTeacherModal'].forEach(closeModal);
  }
});

/* ─── Password change confirm ─── */
function confirmPwChange(name) {
  return confirm(name + ' — পাসওয়ার্ড সেট করবেন? সেশন বাতিল হবে।');
}

/* ─── Toggle session expand row ─── */
function toggleSess(rowId) {
  var row = document.getElementById(rowId);
  var btn = document.getElementById('btn_' + rowId);
  if (!row) return;
  var visible = row.style.display !== 'none';
  row.style.display = visible ? 'none' : 'table-row';
  if (btn) btn.style.background = visible ? '' : '#e0f5f2';
}

/* ─── Teacher Finder search ─── */
var finderTimer = null;
function finderSearch(q) {
  clearTimeout(finderTimer);
  q = q.trim();
  if (q.length < 1) {
    document.getElementById('finderResults').innerHTML =
      '<div class="finder-empty">🔍 উপরে টাইপ করুন…</div>';
    return;
  }
  document.getElementById('finderResults').innerHTML =
    '<div class="finder-loading">🔄 খোঁজা হচ্ছে…</div>';
  finderTimer = setTimeout(function() {
    fetch('users.php?ajax_teacher_search=1&q=' + encodeURIComponent(q))
      .then(function(r) { return r.json(); })
      .then(function(data) { renderFinderResults(data); })
      .catch(function() {
        document.getElementById('finderResults').innerHTML =
          '<div class="finder-empty" style="color:var(--err)">⚠️ লোড করতে সমস্যা হয়েছে।</div>';
      });
  }, 350);
}

function renderFinderResults(data) {
  var el = document.getElementById('finderResults');
  if (!data || data.length === 0) {
    el.innerHTML = '<div class="finder-empty">😕 কোনো শিক্ষক পাওয়া যায়নি।</div>';
    return;
  }
  var html = '';
  data.forEach(function(t) {
    var name  = t.name_bn || t.name_en || '—';
    var sub   = [];
    if (t.class_name) sub.push('ক্লাস: ' + t.class_name);
    if (t.forik)      sub.push('ফরিক: ' + t.forik);
    if (t.mobile)     sub.push('📱 ' + t.mobile);
    if (t.uid)        sub.push('UID: ' + t.uid);
    if (t.designation) sub.push(t.designation);
    var initial = name.substring(0,1) || '?';
    var alreadyUser = t.already_user ? true : false;
    html += '<div class="finder-item" onclick="' + (alreadyUser ? '' : 'selectTeacher(this)') + '"'
          + ' data-name="' + escHtml(name) + '"'
          + ' data-mobile="' + escHtml(t.mobile || '') + '"'
          + ' data-class="'  + escHtml(t.class_name || '') + '"'
          + ' data-forik="'  + escHtml(t.forik || '') + '"'
          + ' data-uid="'    + escHtml(t.uid || '') + '"'
          + ' data-name_en="' + escHtml(t.name_en || '') + '"'
          + (alreadyUser ? ' style="opacity:.55;cursor:default"' : '') + '>';
    html += '<div class="fi-avatar">' + escHtml(initial) + '</div>';
    html += '<div class="fi-info">'
          + '<div class="fi-name">' + escHtml(name) + '</div>'
          + '<div class="fi-sub">' + escHtml(sub.join(' · ')) + '</div></div>';
    if (alreadyUser) {
      html += '<span class="badge b-ok fi-btn">✓ যোগ আছে</span>';
    } else {
      html += '<button class="btn btn-sm btn-add fi-btn" onclick="event.stopPropagation();selectTeacher(this.closest(\'.finder-item\'))">+ যোগ করুন</button>';
    }
    html += '</div>';
  });
  el.innerHTML = html;
}

function selectTeacher(el) {
  var name   = el.dataset.name || '';
  var nameEn = el.dataset.name_en || '';
  var mobile = el.dataset.mobile || '';
  var cls    = el.dataset.class || '';
  var forik  = el.dataset.forik || '';
  var uid    = el.dataset.uid || '';

  /* pre-fill teacher info panel */
  document.getElementById('ftTeacher').textContent = name;
  var meta = [];
  if (cls)    meta.push('ক্লাস: ' + cls);
  if (forik)  meta.push('ফরিক: ' + forik);
  if (mobile) meta.push('মোবাইল: ' + mobile);
  if (uid)    meta.push('UID: ' + uid);
  document.getElementById('ftMeta').textContent = meta.join(' · ');

  /* pre-fill form fields */
  document.getElementById('ft_name').value = name;
  /* generate a suggested email from English name or Bengali initial */
  var slug = '';
  if (nameEn) {
    slug = nameEn.toLowerCase().replace(/\s+/g, '.').replace(/[^a-z0-9.]/g, '');
  } else {
    slug = 'teacher' + (uid || Date.now());
  }
  document.getElementById('ft_email').value = slug + '@jamiatussunnah.edu';
  /* generate a simple password */
  var pw = 'js' + (uid || Math.floor(Math.random()*9000+1000));
  document.getElementById('ft_pass').value = pw;
  document.getElementById('ft_role').value = 'teacher';

  closeModal('finderModal');
  openModal('fromTeacherModal');
  document.getElementById('ft_name').focus();
}

/* simple HTML escape */
function escHtml(s) {
  return String(s)
    .replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;')
    .replace(/"/g,'&quot;').replace(/'/g,'&#39;');
}
</script>

<!-- ════ Message Quick Modal ════ -->
<div class="modal-backdrop" id="msgModal" role="dialog" aria-modal="true" aria-label="বার্তা পাঠান">
  <div class="modal" style="max-width:440px">
    <div class="modal-header">
      <h2>💬 <span id="msgModalTitle">বার্তা পাঠান</span></h2>
      <button class="modal-close" onclick="closeModal('msgModal')" aria-label="বন্ধ">×</button>
    </div>
    <div class="msg-modal-body">
      <div id="msgTarget" style="display:flex;align-items:center;gap:10px;
           background:#f0faf8;border:1px solid #b0dfd7;border-radius:10px;
           padding:10px 12px;margin-bottom:14px;font-size:13px">
        <div id="msgTargetAvatar" style="width:36px;height:36px;border-radius:50%;
             background:linear-gradient(135deg,#5c6bc0,#3949ab);color:#fff;
             display:flex;align-items:center;justify-content:center;font-weight:700;flex-shrink:0">?</div>
        <div>
          <b id="msgTargetName">—</b>
          <div id="msgOnlineStatus" class="muted" style="font-size:12px"></div>
        </div>
      </div>
      <textarea id="msgBody" placeholder="এখানে বার্তা লিখুন…" rows="4"></textarea>
      <div id="msgStatus" style="font-size:13px;margin-top:8px;min-height:18px"></div>
    </div>
    <div class="modal-footer">
      <button type="button" class="btn btn-cancel" onclick="closeModal('msgModal')">বাতিল</button>
      <button type="button" class="btn btn-add" id="msgSendBtn"
              onclick="sendMessage()">✉ পাঠান</button>
    </div>
  </div>
</div>

<!-- ════ Call Mini Panel (fixed bottom-right) ════ -->
<div id="callMini">
  <div style="display:flex;align-items:center;gap:10px;margin-bottom:4px">
    <div id="cmAvatar" style="width:38px;height:38px;border-radius:50%;
         background:linear-gradient(135deg,#00897b,#00695c);color:#fff;
         display:flex;align-items:center;justify-content:center;font-size:16px;font-weight:700">?</div>
    <div>
      <div class="cm-name" id="cmName">—</div>
      <div class="cm-phase" id="cmPhase">সংযোগ হচ্ছে…</div>
    </div>
  </div>
  <div class="cm-timer" id="cmTimer">০০:০০</div>
  <div class="cm-acts">
    <button class="btn-hangup" onclick="cmHangup()">📵 রাখুন</button>
    <button class="btn-mute"   id="cmMuteBtn" onclick="cmToggleMute()">🎤 মিউট</button>
  </div>
</div>

<!-- ════ Incoming Call Overlay ════ -->
<div id="incomingOverlay">
  <div class="incoming-card">
    <div class="incoming-avatar" id="inAvatar">?</div>
    <div class="incoming-name" id="inName">ইনকামিং কল</div>
    <div class="incoming-sub" id="inSub">কল আসছে…</div>
    <div class="incoming-btns">
      <button class="btn-accept"  onclick="cmAccept()">✅ ধরুন</button>
      <button class="btn-decline" onclick="cmDecline()">❌ প্রত্যাখ্যান</button>
    </div>
  </div>
</div>

<!-- ════ Toast ════ -->
<div id="commToast"></div>

<!-- ════ rtc.js (BrowserCallManager) ════ -->
<script src="assets/rtc.js"></script>
<script>
/* ═══════════════════════════════════════════════════════════════
   users.php — কমিউনিকেশন সিস্টেম
   call.php-র BrowserCallManager ব্যবহার করে, তাই একই token।
═══════════════════════════════════════════════════════════════ */
const ADMIN_ID    = <?= json_encode($myId) ?>;
const ADMIN_NAME  = <?= json_encode((string)$me['full_name']) ?>;
const ADMIN_TOKEN = <?= json_encode($adminToken) ?>;
const API_BASE    = '../api';

/* ─ conversation map (pre-loaded) ─ */
const CONV_MAP = <?= json_encode($convMap) ?>;

/* ─── state ─── */
var callMgr      = null;
var callTimerInt = null;
var callSecs     = 0;
var isMuted      = false;
var msgConvId    = '';
var msgTargetId  = '';

/* ─── toast helper ─── */
function toast(msg, ms) {
  ms = ms || 2800;
  var el = document.getElementById('commToast');
  el.textContent = msg;
  el.classList.add('show');
  setTimeout(function() { el.classList.remove('show'); }, ms);
}

/* ─── presence polling ─── */
function refreshPresence() {
  fetch('comm_ajax.php?action=people')
    .then(function(r) { return r.json(); })
    .then(function(d) {
      if (!d.ok || !d.people) return;
      d.people.forEach(function(p) {
        var dots = document.querySelectorAll('.presence-dot[data-uid="' + p.id + '"]');
        var cls  = p.online ? 'dot-online' : (p.age_s !== null && p.age_s <= 600 ? 'dot-recent' : 'dot-offline');
        var ttl  = p.online ? 'অনলাইন (লাইভ)' : (p.last_seen ? 'শেষ সক্রিয়: ' + p.last_seen : 'অফলাইন');
        dots.forEach(function(dot) {
          dot.className = 'presence-dot ' + cls;
          dot.title = ttl;
        });
      });
    })
    .catch(function() {});
}
setInterval(refreshPresence, 30000); // ৩০ সে. পর পর

/* ─── conversation তৈরি করে কল/বার্তা ─── */
function createConvThen(uid, name, action, mode) {
  toast('🔄 কথোপকথন তৈরি হচ্ছে…');
  fetch(API_BASE + '/conversations_open.php', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer ' + ADMIN_TOKEN
    },
    body: JSON.stringify({ user_id: uid })
  })
  .then(function(r) { return r.json(); })
  .then(function(d) {
    if (!d.ok || !d.conversation_id) {
      toast('⚠️ কথোপকথন তৈরি করা যায়নি: ' + (d.error || '?'), 4000);
      return;
    }
    CONV_MAP[uid] = d.conversation_id;
    /* বাটন আপডেট */
    updateCommBtns(uid, d.conversation_id, name);
    if (action === 'call') {
      doCall(uid, name, d.conversation_id, mode);
    } else {
      openMsgModal(uid, name, d.conversation_id);
    }
  })
  .catch(function(e) { toast('⚠️ নেটওয়ার্ক সমস্যা: ' + e.message, 4000); });
}

/* কথোপকথন তৈরির পর বাটনগুলো live আপডেট */
function updateCommBtns(uid, convId, name) {
  var cells = document.querySelectorAll('[data-comm-uid="' + uid + '"]');
  cells.forEach(function(cell) {
    cell.innerHTML =
      '<div class="comm-btns">'
      + '<button class="btn-call" onclick="doCall(\''+escJ(uid)+'\',\''+escJ(name)+'\',\''+escJ(convId)+'\',\'audio\')">📞 কল</button>'
      + '<button class="btn-video" onclick="doCall(\''+escJ(uid)+'\',\''+escJ(name)+'\',\''+escJ(convId)+'\',\'video\')">🎥 ভিডিও</button>'
      + '<button class="btn-msg" onclick="openMsgModal(\''+escJ(uid)+'\',\''+escJ(name)+'\',\''+escJ(convId)+'\')">💬 বার্তা</button>'
      + '</div>';
  });
}
function escJ(s) { return String(s).replace(/\\/g,'\\\\').replace(/'/g,"\\'"); }

/* ─── CallManager init ─── */
function ensureCallMgr() {
  if (callMgr) return;
  if (typeof BrowserCallManager === 'undefined') {
    toast('⚠️ rtc.js লোড হয়নি — call.php পেজে একবার যান।', 5000);
    return;
  }
  callMgr = new BrowserCallManager({
    apiBase: API_BASE,
    authToken: ADMIN_TOKEN,
    currentUserId: ADMIN_ID,
    currentUserName: ADMIN_NAME,

    onStateChange: function(phase, info) {
      var mini = document.getElementById('callMini');
      var ph   = document.getElementById('cmPhase');
      var name = (info && info.peerName) ? info.peerName : '';
      switch (phase) {
        case 'idle':
          mini.style.display = 'none';
          stopCallTimer();
          break;
        case 'outgoing_ringing':
          document.getElementById('cmName').textContent = name;
          document.getElementById('cmAvatar').textContent = (name||'U').charAt(0).toUpperCase();
          ph.textContent = '🔔 রিং হচ্ছে…';
          mini.style.display = 'block';
          toast('📞 ' + name + ' — রিং হচ্ছে…');
          break;
        case 'incoming_ringing':
          showIncoming(info);
          break;
        case 'connecting':
          ph.textContent = '🔗 সংযোগ স্থাপন হচ্ছে…';
          mini.style.display = 'block';
          break;
        case 'active':
          ph.textContent = info && info.mode === 'video' ? '🎥 ভিডিও কল চলছে' : '📞 অডিও কল চলছে';
          mini.style.display = 'block';
          startCallTimer();
          toast('✅ ' + name + ' — কল সংযুক্ত');
          break;
        case 'ended':
          ph.textContent = '🔚 কল শেষ';
          setTimeout(function() { mini.style.display = 'none'; }, 2500);
          stopCallTimer();
          toast('📵 কল শেষ হয়েছে');
          break;
      }
    },

    onIncomingCall: function(info) {
      showIncoming(info);
    },

    onError: function(msg) {
      toast('⚠️ ' + msg, 5000);
      document.getElementById('callMini').style.display = 'none';
      document.getElementById('incomingOverlay').classList.remove('show');
      stopCallTimer();
    },

    onPresenceUpdate: function(map) {
      Object.keys(map).forEach(function(uid) {
        var p = map[uid];
        var dots = document.querySelectorAll('.presence-dot[data-uid="' + uid + '"]');
        var cls  = p.online ? 'dot-online' : (p.age_s !== null && p.age_s <= 600 ? 'dot-recent' : 'dot-offline');
        dots.forEach(function(dot) { dot.className = 'presence-dot ' + cls; });
      });
    }
  });
}

/* ─── Voice/Video call ─── */
function doCall(uid, name, convId, mode) {
  ensureCallMgr();
  if (!callMgr) return;
  document.getElementById('cmName').textContent = name;
  document.getElementById('cmAvatar').textContent = (name||'U').charAt(0).toUpperCase();
  if (mode === 'video') {
    callMgr.placeVideoCall ? callMgr.placeVideoCall(uid, name, convId)
                           : callMgr.placeCall(uid, name, convId);
  } else {
    callMgr.placeCall(uid, name, convId);
  }
}

/* ─── Incoming call UI ─── */
function showIncoming(info) {
  var name = (info && info.peerName) ? info.peerName : 'অজানা';
  document.getElementById('inAvatar').textContent = (name||'U').charAt(0).toUpperCase();
  document.getElementById('inName').textContent   = name;
  document.getElementById('inSub').textContent    = (info && info.mode === 'video') ? '🎥 ভিডিও কল আসছে' : '📞 অডিও কল আসছে';
  document.getElementById('incomingOverlay').classList.add('show');
  document.getElementById('callMini').style.display = 'block';
  document.getElementById('cmName').textContent   = name;
  document.getElementById('cmAvatar').textContent = (name||'U').charAt(0).toUpperCase();
  document.getElementById('cmPhase').textContent  = '🔔 ইনকামিং কল…';
}
function cmAccept() {
  document.getElementById('incomingOverlay').classList.remove('show');
  if (callMgr && callMgr.acceptCall) callMgr.acceptCall();
}
function cmDecline() {
  document.getElementById('incomingOverlay').classList.remove('show');
  if (callMgr && callMgr.declineCall) callMgr.declineCall();
}
function cmHangup() {
  if (callMgr && callMgr.hangup) callMgr.hangup('hangup');
  document.getElementById('callMini').style.display = 'none';
  stopCallTimer();
}
function cmToggleMute() {
  isMuted = !isMuted;
  if (callMgr && callMgr.mute) callMgr.mute(isMuted);
  var btn = document.getElementById('cmMuteBtn');
  btn.classList.toggle('muted', isMuted);
  btn.textContent = isMuted ? '🔇 আনমিউট' : '🎤 মিউট';
}

/* ─── Call timer ─── */
function startCallTimer() {
  stopCallTimer();
  callSecs = 0;
  document.getElementById('cmTimer').textContent = '০০:০০';
  callTimerInt = setInterval(function() {
    callSecs++;
    var m = String(Math.floor(callSecs/60)).padStart(2,'0');
    var s = String(callSecs%60).padStart(2,'0');
    document.getElementById('cmTimer').textContent = m + ':' + s;
  }, 1000);
}
function stopCallTimer() {
  if (callTimerInt) { clearInterval(callTimerInt); callTimerInt = null; }
}

/* ─── Message modal ─── */
function openMsgModal(uid, name, convId) {
  msgTargetId = uid;
  msgConvId   = convId;
  var initial = (name||'?').charAt(0).toUpperCase();
  document.getElementById('msgTargetName').textContent   = name;
  document.getElementById('msgModalTitle').textContent   = name + ' — বার্তা';
  document.getElementById('msgTargetAvatar').textContent = initial;
  document.getElementById('msgBody').value = '';
  document.getElementById('msgStatus').textContent = '';
  document.getElementById('msgSendBtn').disabled = false;

  /* online status */
  var dot = document.querySelector('.presence-dot[data-uid="' + uid + '"]');
  var online = dot && dot.classList.contains('dot-online');
  document.getElementById('msgOnlineStatus').textContent = online
    ? '🟢 এখন অনলাইন — সাথে সাথে পাবেন'
    : '⚫ অফলাইন — পরবর্তী সংযোগে পাবেন';

  openModal('msgModal');
  setTimeout(function() { document.getElementById('msgBody').focus(); }, 120);
}

function sendMessage() {
  var body = document.getElementById('msgBody').value.trim();
  if (!body) { document.getElementById('msgStatus').textContent = '⚠️ বার্তা লিখুন'; return; }
  var btn = document.getElementById('msgSendBtn');
  btn.disabled = true;
  document.getElementById('msgStatus').textContent = '⏳ পাঠানো হচ্ছে…';

  /* UUID v4 client_msg_id */
  var clientMsgId = ([1e7]+-1e3+-4e3+-8e3+-1e11).replace(/[018]/g, function(c) {
    return (c ^ (crypto.getRandomValues(new Uint8Array(1))[0] & (15 >> (c/4)))).toString(16);
  });

  fetch(API_BASE + '/messages_send.php', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer ' + ADMIN_TOKEN
    },
    body: JSON.stringify({
      conversation_id: msgConvId,
      client_msg_id:   clientMsgId,
      body:            body
    })
  })
  .then(function(r) { return r.json(); })
  .then(function(d) {
    if (d.ok) {
      document.getElementById('msgStatus').innerHTML =
        '<span style="color:var(--ok)">✓ বার্তা পাঠানো হয়েছে (seq: ' + d.seq + ')</span>';
      document.getElementById('msgBody').value = '';
      toast('✉ বার্তা পাঠানো হয়েছে → ' + document.getElementById('msgTargetName').textContent);
      setTimeout(function() { closeModal('msgModal'); }, 1200);
    } else {
      document.getElementById('msgStatus').innerHTML =
        '<span style="color:var(--err)">⚠️ ' + (d.error || 'ব্যর্থ') + '</span>';
      btn.disabled = false;
    }
  })
  .catch(function(e) {
    document.getElementById('msgStatus').innerHTML =
      '<span style="color:var(--err)">⚠️ নেটওয়ার্ক সমস্যা: ' + e.message + '</span>';
    btn.disabled = false;
  });
}

/* ─── Keyboard shortcut: Escape closes incoming overlay ─── */
document.addEventListener('keydown', function(e) {
  if (e.key === 'Escape') {
    document.getElementById('incomingOverlay').classList.remove('show');
  }
});

/* ─── BrowserCallManager auto-init on page load (to receive incoming calls) ─── */
document.addEventListener('DOMContentLoaded', function() {
  if (typeof BrowserCallManager !== 'undefined') {
    ensureCallMgr();
  }
});
</script>

<?php layout_footer(); ?>
