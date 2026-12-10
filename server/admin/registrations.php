<?php
/** Pending mobile-app registrations: approve creates a teacher login; reject deletes the request. */
declare(strict_types=1);
require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$admin = require_admin_panel();

if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $id = trim((string)($_POST['id'] ?? ''));
    $action = (string)($_POST['action'] ?? '');
    $st = db()->prepare('SELECT * FROM registration_requests WHERE id = ? LIMIT 1');
    $st->bind_param('s', $id); $st->execute();
    $req = $st->get_result()->fetch_assoc();
    if (!$req) {
        flash('আবেদনটি আর পাওয়া যাচ্ছে না।', 'err');
    } elseif ($action === 'approve') {
        $check = db()->prepare('SELECT id FROM users WHERE email IN (?, ?) OR username IN (?, ?) LIMIT 1');
        $check->bind_param('ssss', $req['email'], $req['username'], $req['email'], $req['username']);
        $check->execute();
        if ($check->get_result()->fetch_assoc()) {
            flash('ইমেইল বা ইউজারনেমটি এর মধ্যে অন্য অ্যাকাউন্টে ব্যবহৃত হয়েছে। আবেদনটি বাতিল করুন।', 'err');
            redirect('registrations.php');
        }
        $newId = uuid4();
        // ভূমিকা ঐচ্ছিক — ডিফল্ট শিক্ষক; admin দিতে চাইলে সচেতনভাবে বেছে নিন
        $role = (string)($_POST['role'] ?? 'teacher') === 'admin' ? 'admin' : 'teacher';
        $ins = db()->prepare('INSERT INTO users (id,email,username,full_name,role,password_hash) VALUES (?,?,?,?,?,?)');
        $ins->bind_param('ssssss', $newId, $req['email'], $req['username'], $req['full_name'], $role, $req['password_hash']);
        $ins->execute();
        $del = db()->prepare('DELETE FROM registration_requests WHERE id = ?');
        $del->bind_param('s', $id); $del->execute();
        user_audit_log((string)$admin['id'], $newId, 'create',
            'registration approve · email=' . (string)$req['email'] . " role=$role");
        user_audit_log((string)$admin['id'], $newId, 'approve', 'request=' . $id);
        flash('আবেদন অনুমোদিত; অ্যাকাউন্ট তৈরি হয়েছে (' . $role . ')।');
    } elseif ($action === 'reject') {
        $del = db()->prepare('DELETE FROM registration_requests WHERE id = ?');
        $del->bind_param('s', $id); $del->execute();
        user_audit_log((string)$admin['id'], null, 'reject',
            'registration reject · email=' . (string)$req['email']);
        flash('আবেদন বাতিল করা হয়েছে।');
    } else {
        flash('অজানা অনুরোধ।', 'err');
    }
    redirect('registrations.php');
}

$rows = db()->query('SELECT id,email,username,full_name,created_at FROM registration_requests ORDER BY created_at ASC')->fetch_all(MYSQLI_ASSOC);
layout_header('নতুন অ্যাপ আবেদন', $admin);
?>
<p class="muted">আবেদনকারীর পরিচয় যাচাই করে অনুমোদন দিন। অনুমোদনের পরেই তার লগইন অ্যাকাউন্ট তৈরি হবে।</p>
<table><thead><tr><th>নাম</th><th>ইমেইল</th><th>ইউজারনেম</th><th>আবেদনের সময়</th><th>সিদ্ধান্ত</th></tr></thead><tbody>
<?php foreach ($rows as $r): ?>
<tr><td><?= h($r['full_name']) ?></td><td><?= h($r['email']) ?></td><td><?= h($r['username']) ?></td><td><?= h($r['created_at']) ?></td><td style="white-space:nowrap">
<form method="post" style="display:inline"><?= csrf_field() ?><input type="hidden" name="id" value="<?= h($r['id']) ?>"><input type="hidden" name="action" value="approve">
<select name="role" style="font-size:12px;padding:3px 4px"><option value="teacher">শিক্ষক</option><option value="admin">Admin</option></select>
<button class="tiny" type="submit">অনুমোদন</button></form>
<form method="post" style="display:inline" onsubmit="return confirm('এই আবেদন বাতিল করবেন?')"><?= csrf_field() ?><input type="hidden" name="id" value="<?= h($r['id']) ?>"><input type="hidden" name="action" value="reject"><button class="tiny danger" type="submit">বাতিল</button></form>
</td></tr>
<?php endforeach; ?>
<?php if (!$rows): ?><tr><td colspan="5" class="muted">এখন কোনো আবেদন নেই।</td></tr><?php endif; ?>
</tbody></table>
<?php layout_footer(); ?>
