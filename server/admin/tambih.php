<?php
/**
 * admin/tambih.php — তাম্বীহ তালিকা: ফিল্টার, সার্চ, পেজিনেশন, মুছে-ফেলা,
 * CSV এক্সপোর্ট
 *
 * ustaz → শুধু অ্যাসাইনড ক্লাস/সেকশনের রেকর্ড; মুছে-ফেলার ২৪-ঘণ্টা নিয়ম
 * সার্ভার-সাইডে যাচাই হয় (tambih_can_delete)
 */
declare(strict_types=1);

require_once __DIR__ . '/_tambih_lib.php';
require_once __DIR__ . '/_layout.php';
$user = require_tambih_user();
$isAdmin = tambih_is_admin($user);
$uid = (string)$user['id'];

// ------------------------------------------------------------- POST ---------
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $action = (string)($_POST['action'] ?? '');

    if ($action === 'delete') {
        $id = (int)($_POST['id'] ?? 0);
        $st = db()->prepare('SELECT * FROM student_warnings WHERE id = ? AND deleted_at IS NULL');
        $st->bind_param('i', $id);
        $st->execute();
        $row = $st->get_result()->fetch_assoc();
        $st->close();
        if (!$row) {
            flash('রেকর্ড পাওয়া যায়নি', 'err');
        } elseif (!tambih_can_delete($user, $row)) {
            flash('এই রেকর্ডটি মুছে ফেলার অনুমতি নেই — ২৪ ঘণ্টা অতিক্রম করেছে '
                . 'বা অন্য উস্তাযের এন্ট্রি অ্যাডমিনের কাছে আবেদন করুন', 'err');
        } else {
            //tambih_can_delete ও স্কোপ যাচাই: ustaz শুধু নিজের স্কোপের রেকর্ড মুছবে
            if (!$isAdmin) {
                $inScope = tambih_student_in_scope(
                    $user,
                    $row['class_id'] !== null ? (int)$row['class_id'] : null,
                    $row['section_id'] !== null ? (int)$row['section_id'] : null);
                if (!$inScope) {
                    flash('এই রেকর্ডটি আপনার স্কোপের বাইরে', 'err');
                    redirect('tambih.php');
                }
            }
            $uidSql = $uid;
            $ust = db()->prepare('UPDATE student_warnings SET deleted_at = NOW() WHERE id = ?');
            $ust->bind_param('i', $id);
            $ust->execute();
            $ust->close();
            tambih_audit($id, 'delete', 'সফট মুছে ফেলা (soft delete)');
            flash('তাম্বীহ রেকর্ডটি মুছে ফেলা হয়েছে (সফট ডিলিট — অডিটে রেকর্ড আছে)');
        }
        redirect('tambih.php');
    }

    if ($action === 'restore') {
        if (!$isAdmin) {
            flash('পুনরুদ্ধার শুধু অ্যাডমিন করতে পারেন', 'err');
            redirect('tambih.php');
        }
        $id = (int)($_POST['id'] ?? 0);
        $ust = db()->prepare('UPDATE student_warnings SET deleted_at = NULL WHERE id = ?');
        $ust->bind_param('i', $id);
        $ust->execute();
        $ust->close();
        tambih_audit($id, 'restore', 'সফট-ডিলিট বাতিল');
        flash('রেকর্ডটি পুনরুদ্ধার হয়েছে');
        redirect('tambih.php?deleted=1');
    }
    redirect('tambih.php');
}

// ------------------------------------------------------------- GET ভিউ ------
$g = static function (string $k, string $d = ''): string {
    $v = $_GET[$k] ?? '';
    return is_string($v) ? trim($v) : $d;
};

$from  = preg_match('/^\d{4}-\d{2}-\d{2}$/', $g('from')) ? $g('from') : date('Y-m-01');
$to    = preg_match('/^\d{4}-\d{2}-\d{2}$/', $g('to')) ? $g('to') : date('Y-m-d');
$q     = mb_substr($g('q'), 0, 80);
$catF  = (int)$g('cat');
$sevF  = in_array($g('sev'), ['light', 'medium', 'serious'], true) ? $g('sev') : '';
$actF  = (int)$g('act');
$clsF  = (int)$g('cls');
$secF  = (int)$g('sec');
$teachF= $isAdmin ? $g('teacher') : '';
$smsF  = in_array($g('sms'), ['none', 'pending', 'sent', 'failed'], true) ? $g('sms') : '';
$fuF   = in_array($g('fu'), ['none', 'pending', 'done', 'cancelled'], true) ? $g('fu') : '';
$showDeleted = $isAdmin && $g('deleted') === '1';
$page  = max(1, (int)$g('page', '1'));
$per   = 50;
$off   = ($page - 1) * $per;

// ক্লাস/সেকশন ফিল্টার অপশন — ustaz-এর জন্য শুধু অ্যাসাইনড ক্লাস
$classOpts = [];
$scope = tambih_scope($user);
if ($scope['all']) {
    $r = db()->query('SELECT id, name, display_name FROM classes WHERE is_active = 1 ORDER BY sort, name');
    while ($x = $r->fetch_assoc()) {
        $classOpts[(int)$x['id']] = (string)($x['display_name'] ?: $x['name']);
    }
} else {
    foreach (array_keys($scope['classes']) as $cid) {
        $nm = tambih_class_names()[$cid] ?? ('ক্লাস #' . $cid);
        $classOpts[$cid] = $nm;
    }
}
$secOpts = [];
if ($clsF > 0) {
    // ustaz-এর জন্য: শুধু অ্যাসাইনড সেকশন (বা সব, যদি পুরো ক্লাস অ্যাসাইনড হয়)
    $allowed = null;
    if (!$scope['all'] && isset($scope['classes'][$clsF])) {
        $c = $scope['classes'][$clsF];
        $allowed = $c['all'] ? null : $c['sections'];
    }
    $st = db()->prepare('SELECT id, name FROM sections WHERE class_id = ? AND is_active = 1 ORDER BY sort, name');
    $st->bind_param('i', $clsF);
    $st->execute();
    $rr = $st->get_result();
    while ($x = $rr->fetch_assoc()) {
        if ($allowed === null || in_array((int)$x['id'], $allowed, true)) {
            $secOpts[(int)$x['id']] = (string)$x['name'];
        }
    }
    $st->close();
}

// teachers (ustaz) ফিল্টার অপশন — admin-এর জন্য everyone@keyframes
$teacherOpts = [];
if ($isAdmin) {
    $r = db()->query("SELECT id, full_name FROM users WHERE role='teacher' AND archived_at IS NULL ORDER BY full_name");
    while ($x = $r->fetch_assoc()) {
        $teacherOpts[(string)$x['id']] = (string)$x['full_name'];
    }
}

// ------------------------------------------------------------- কোয়েরি ------
$where = '1=1';
$types = '';
$params = [];
$scopeW = tambih_scope_where($user, 'w');
$where .= $scopeW['sql'];
$types .= $scopeW['types'];
$params = array_merge($params, $scopeW['params']);

if ($showDeleted) {
    $where .= ' AND w.deleted_at IS NOT NULL';
} else {
    $where .= ' AND w.deleted_at IS NULL';
}
$where .= ' AND w.warning_date BETWEEN ? AND ?';
$types .= 'ss';
$params[] = $from; $params[] = $to;

if ($q !== '') {
    $like = '%' . $q . '%';
    $where .= ' AND (s.dakhila LIKE ? OR s.stu_name LIKE ? OR s.father_name LIKE ? OR w.description LIKE ?)';
    $types .= 'ssss';
    array_push($params, $like, $like, $like, $like);
}
if ($catF > 0) { $where .= ' AND w.category_id = ?'; $types .= 'i'; $params[] = $catF; }
if ($sevF !== '') { $where .= ' AND w.severity = ?'; $types .= 's'; $params[] = $sevF; }
if ($actF > 0) { $where .= ' AND w.action_id = ?'; $types .= 'i'; $params[] = $actF; }
if ($clsF > 0) { $where .= ' AND w.class_id = ?'; $types .= 'i'; $params[] = $clsF; }
if ($secF > 0) { $where .= ' AND w.section_id = ?'; $types .= 'i'; $params[] = $secF; }
if ($teachF !== '') { $where .= ' AND w.teacher_id = ?'; $types .= 's'; $params[] = $teachF; }
if ($smsF !== '') { $where .= ' AND w.sms_status = ?'; $types .= 's'; $params[] = $smsF; }
if ($fuF !== '') { $where .= ' AND w.followup_status = ?'; $types .= 's'; $params[] = $fuF; }

$baseSql = "FROM student_warnings w
            JOIN students s ON s.dakhila = w.dakhila
            LEFT JOIN classes c ON c.id = w.class_id
            LEFT JOIN sections sec ON sec.id = w.section_id
            LEFT JOIN users u ON u.id = w.created_by
            LEFT JOIN warning_categories wc ON wc.id = w.category_id
            LEFT JOIN warning_actions wa ON wa.id = w.action_id
            WHERE $where";

// count
$stC = db()->prepare("SELECT COUNT(*) c $baseSql");
if ($types !== '') { $stC->bind_param($types, ...$params); }
$stC->execute();
$total = (int)$stC->get_result()->fetch_assoc()['c'];
$stC->close();
$pages = max(1, (int)ceil($total / $per));
$page = min($page, $pages);
$off = ($page - 1) * $per;

// rows
$sql = "SELECT w.*, s.stu_name, s.father_name, s.forik_no, s.guardian_mobile,
               c.name AS cls_name, sec.name AS sec_name,
               wc.name_bn AS cat_name, wa.name_bn AS act_name,
               u.full_name AS creator_name
        $baseSql
        ORDER BY w.warning_date DESC, w.id DESC
        LIMIT $per OFFSET $off";
$st = db()->prepare($sql);
if ($types !== '') { $st->bind_param($types, ...$params); }
$st->execute();
$rows = [];
$rr = $st->get_result();
while ($x = $rr->fetch_assoc()) { $rows[] = $x; }
$st->close();

// CSV export
if (($_GET['export'] ?? '') === 'csv') {
    $exSql = "SELECT w.warning_date, s.dakhila, s.stu_name, s.father_name,
                     c.name AS cls, sec.name AS sec, wc.name_bn AS category,
                     w.severity, wa.name_bn AS action, w.description,
                     w.followup_date, w.followup_status, w.sms_status,
                     u.full_name AS creator, w.created_at
              $baseSql ORDER BY w.warning_date DESC, w.id DESC";
    $stE = db()->prepare($exSql);
    if ($types !== '') { $stE->bind_param($types, ...$params); }
    $stE->execute();
    $er = $stE->get_result();
    $data = [];
    $sevMap = ['light' => 'হালকা', 'medium' => 'মাঝারি', 'serious' => 'গুরুতর'];
    $fuMap = ['none' => '', 'pending' => 'বাকি', 'done' => 'সম্পন্ন', 'cancelled' => 'বাতিল'];
    $smsMap = ['none' => '', 'pending' => 'অপেক্ষমাণ', 'sent' => 'পাঠানো', 'failed' => 'ব্যর্থ'];
    while ($x = $er->fetch_assoc()) {
        $data[] = [
            $x['warning_date'], $x['dakhila'], $x['stu_name'], $x['father_name'],
            trim(($x['cls'] ?? '') . ' ' . ($x['sec'] ?? '')), $x['category'],
            $sevMap[$x['severity']] ?? $x['severity'], $x['action'],
            $x['description'], $x['followup_date'] ?? '',
            $fuMap[$x['followup_status']] ?? '', $smsMap[$x['sms_status']] ?? '',
            $x['creator'], $x['created_at'],
        ];
    }
    $stE->close();
    tambih_csv_download('tambih_' . $from . '_' . $to . '.csv',
        ['তারিখ', 'দাখিলা', 'নাম', 'পিতা', 'ক্লাস/সেকশন', 'ধরন', 'মাত্রা', 'ব্যবস্থা',
         'বিবরণ', 'ফলো-আপ', 'ফলো-আপ অবস্থা', 'SMS', 'এন্ট্রিকারী', 'এন্ট্রি সময়'],
        $data);
}

// print view
if (($_GET['print'] ?? '') === '1') {
    layout_header('তাম্বীহ তালিকা (প্রিন্ট)', $user);
    echo '<div class="toolbar no-print" style="margin-bottom:10px"><button onclick="window.print()">🖨 প্রিন্ট</button> <a class="btn ghost" href="tambih.php">← ফিরে যান</a></div>';
    echo '<p class="muted">ফিল্টার: ' . h($from) . ' → ' . h($to)
        . ($q !== '' ? ' · খোঁজা: ' . h($q) : '')
        . ' · মোট ' . $total . 'টি</p>';
    echo '<table><thead><tr><th>#</th><th>তারিখ</th><th>ছাত্র</th><th>ধরন</th><th>মাত্রা</th><th>ব্যবস্থা</th><th>এন্ট্রিকারী</th></tr></thead><tbody>';
    $i = 0;
    foreach ($rows as $r) {
        $i++;
        echo '<tr><td>' . $i . '</td><td>' . h($r['warning_date']) . '</td>'
            . '<td><b>' . h((string)$r['stu_name']) . '</b><br><span class="mono">' . h($r['dakhila']) . '</span></td>'
            . '<td>' . h((string)$r['cat_name']) . '</td>'
            . '<td>' . tambih_severity_label((string)$r['severity']) . '</td>'
            . '<td>' . h((string)$r['act_name']) . '</td>'
            . '<td>' . h((string)$r['creator_name']) . '</td></tr>';
    }
    echo '</tbody></table>';
    layout_footer();
    exit;
}

// ফিল্টার অনুযায়ী practicing sums
$sumSql = "SELECT w.severity, COUNT(*) c $baseSql GROUP BY w.severity";
$stS = db()->prepare($sumSql);
if ($types !== '') { $stS->bind_param($types, ...$params); }
$stS->execute();
$sevCounts = ['light' => 0, 'medium' => 0, 'serious' => 0];
$rs = $stS->get_result();
while ($x = $rs->fetch_assoc()) { $sevCounts[$x['severity']] = (int)$x['c']; }
$stS->close();

layout_header('তাম্বীহ তালিকা', $user);
?>

<div class="cards" style="margin-bottom:14px">
  <div class="card"><div class="k">মোট (ফিল্টারে)</div><div class="v"><?= $total ?></div>
    <div class="s"><?= h($from) ?> → <?= h($to) ?></div></div>
  <div class="card"><div class="k">হালকা</div><div class="v"><?= $sevCounts['light'] ?></div></div>
  <div class="card"><div class="k">মাঝারি</div><div class="v"><?= $sevCounts['medium'] ?></div></div>
  <div class="card"><div class="k">গুরুতর</div><div class="v"><?= $sevCounts['serious'] ?></div></div>
</div>

<form class="filters" method="get">
  <input type="date" name="from" value="<?= h($from) ?>">
  <input type="date" name="to" value="<?= h($to) ?>">
  <select name="cls" onchange="this.form.submit()">
    <option value="">সব ক্লাস</option>
    <?php foreach ($classOpts as $cid => $nm): ?>
      <option value="<?= (int)$cid ?>"<?= $clsF === (int)$cid ? ' selected' : '' ?>><?= h($nm) ?></option>
    <?php endforeach; ?>
  </select>
  <select name="sec" <?= $clsF === 0 ? 'disabled' : '' ?>>
    <option value="">সব সেকশন</option>
    <?php foreach ($secOpts as $sid => $nm): ?>
      <option value="<?= (int)$sid ?>"<?= $secF === (int)$sid ? ' selected' : '' ?>><?= h($nm) ?></option>
    <?php endforeach; ?>
  </select>
  <select name="cat" onchange="this.form.submit()">
    <option value="">সব ধরন</option>
    <?php foreach (tambih_categories() as $c): ?>
      <option value="<?= (int)$c['id'] ?>"<?= $catF === (int)$c['id'] ? ' selected' : '' ?>><?= h((string)$c['name_bn']) ?></option>
    <?php endforeach; ?>
  </select>
  <select name="sev" onchange="this.form.submit()">
    <option value="">সব মাত্রা</option>
    <?php foreach (['light' => 'হালকা', 'medium' => 'মাঝারি', 'serious' => 'গুরুতর'] as $k => $v): ?>
      <option value="<?= $k ?>"<?= $sevF === $k ? ' selected' : '' ?>><?= $v ?></option>
    <?php endforeach; ?>
  </select>
  <select name="act" onchange="this.form.submit()">
    <option value="">সব ব্যবস্থা</option>
    <?php foreach (tambih_actions() as $a): ?>
      <option value="<?= (int)$a['id'] ?>"<?= $actF === (int)$a['id'] ? ' selected' : '' ?>><?= h((string)$a['name_bn']) ?></option>
    <?php endforeach; ?>
  </select>
  <?php if ($isAdmin): ?>
  <select name="teacher" onchange="this.form.submit()">
    <option value="">সব উস্তায</option>
    <?php foreach ($teacherOpts as $tid => $nm): ?>
      <option value="<?= h($tid) ?>"<?= $teachF === $tid ? ' selected' : '' ?>><?= h($nm) ?></option>
    <?php endforeach; ?>
  </select>
  <?php endif; ?>
  <select name="sms" onchange="this.form.submit()">
    <option value="">সব SMS</option>
    <?php foreach (['none' => 'পাঠানো হয়নি', 'pending' => 'অপেক্ষমাণ', 'sent' => 'পাঠানো', 'failed' => 'ব্যর্থ'] as $k => $v): ?>
      <option value="<?= $k ?>"<?= $smsF === $k ? ' selected' : '' ?>><?= $v ?></option>
    <?php endforeach; ?>
  </select>
  <select name="fu" onchange="this.form.submit()">
    <option value="">সব ফলো-আপ</option>
    <?php foreach (['none' => 'নেই', 'pending' => 'বাকি', 'done' => 'সম্পন্ন', 'cancelled' => 'বাতিল'] as $k => $v): ?>
      <option value="<?= $k ?>"<?= $fuF === $k ? ' selected' : '' ?>><?= $v ?></option>
    <?php endforeach; ?>
  </select>
  <input type="text" name="q" value="<?= h($q) ?>" style="min-width:180px"
         placeholder="🔍 নাম/দাখিলা/বিবরণ…">
  <input type="hidden" name="page" value="1">
  <button type="submit">খুঁজুন</button>
  <?php
    $qs = array_filter(['from'=>$from,'to'=>$to,'cls'=>$clsF ?: '','sec'=>$secF ?: '',
      'cat'=>$catF ?: '','sev'=>$sevF,'act'=>$actF ?: '','teacher'=>$teachF,'sms'=>$smsF,'fu'=>$fuF,'q'=>$q],
      static function($v){ return $v !== '' && $v !== null; });
  ?>
  <a class="btn ghost" href="tambih.php?<?= h(http_build_query($qs)) ?>&export=csv">⬇ CSV</a>
  <a class="btn ghost" href="tambih.php?<?= h(http_build_query($qs)) ?>&print=1" target="_blank">🖨 প্রিন্ট</a>
  <a class="btn" href="tambih_new.php">+ নতুন তাম্বীহ</a>
  <?php if ($isAdmin): ?>
    <a class="btn ghost" href="tambih.php?<?= h(http_build_query($qs)) ?>&deleted=1"
       <?= $showDeleted ? 'style="background:#fdeceb;color:#b3261e"' : '' ?>>🗑 মুছে-ফেলা</a>
  <?php endif; ?>
  <a class="btn ghost" href="tambih_report.php">📊 রিপোর্ট</a>
  <a class="btn ghost" href="tambih_followups.php">📋 ফলো-আপ</a>
  <a class="btn ghost" href="tambih_sms.php">💬 SMS ইতিহাস</a>
  <?php if ($isAdmin): ?><a class="btn ghost" href="tambih_settings.php">⚙ সেটিংস</a><?php endif; ?>
</form>

<?php if ($showDeleted): ?>
  <div class="flash" style="background:#fff4e0;color:#8a6d00;border:1px solid #ffe1a8">
    মুছে-ফেলা (সফট-ডিলিট) রেকর্ড দেখানো হচ্ছে — পুনরুদ্ধার করতে Actions-এ 👁 চাপুন</div>
<?php endif; ?>

<?php if (!$rows): ?>
  <div class="att-empty" style="padding:30px;text-align:center;color:var(--mut)">
    এই ফিল্টারে কোনো তাম্বীহ পাওয়া যায়নি
    <a class="btn" href="tambih_new.php" style="margin-left:8px">+ নতুন এন্ট্রি</a>
  </div>
<?php else: ?>
<table>
  <thead>
    <tr>
      <th>#</th><th>তারিখ</th><th>ছাত্র</th><th>ধরন</th><th>মাত্রা</th>
      <th>ব্যবস্থা</th><th>এন্ট্রিকারী</th><th>ফলো-আপ</th><th>SMS</th><th>WhatsApp</th><th></th>
    </tr>
  </thead>
  <tbody>
  <?php foreach ($rows as $i => $r):
      $wid = (int)$r['id'];
      $canDel = tambih_can_delete($user, $r) && ($isAdmin || $r['deleted_at'] === null);
      $fuSt = (string)$r['followup_status'];
      $fuBadge = $fuSt === 'pending' ? '<span class="badge b-wait">বাকি</span>'
               : ($fuSt === 'done' ? '<span class="badge b-ok">সম্পন্ন</span>'
               : ($fuSt === 'cancelled' ? '<span class="badge b-mut">বাতিল</span>' : '<span class="muted">—</span>'));
      $smsBadge = $r['sms_status'] === 'sent' ? '<span class="badge b-ok">পাঠানো</span>'
                : ($r['sms_status'] === 'failed' ? '<span class="badge b-no">ব্যর্থ</span>'
                : ($r['sms_status'] === 'pending' ? '<span class="badge b-wait">অপেক্ষমাণ</span>'
                : '<span class="muted">—</span>'));
  ?>
    <tr<?= $r['deleted_at'] !== null ? ' style="opacity:.55"' : '' ?>>
      <td class="mono"><?= $off + $i + 1 ?></td>
      <td><?= h((string)$r['warning_date']) ?></td>
      <td><a href="tambih_view.php?id=<?= $wid ?>"><b><?= h((string)$r['stu_name']) ?></b></a><br>
          <span class="mono muted"><?= h((string)$r['dakhila']) ?></span><br>
          <span class="muted" style="font-size:12px"><?= h(trim((string)($r['cls_name'] ?: '') . ' ' . (string)($r['sec_name'] ?? ''))) ?></span></td>
      <td><?= h((string)$r['cat_name']) ?></td>
      <td><?= tambih_severity_badge((string)$r['severity']) ?></td>
      <td><?= h((string)$r['act_name']) ?></td>
      <td><?= h((string)$r['creator_name']) ?></td>
      <td><?= $fuBadge ?><?php if ($r['followup_date']): ?><br><span class="muted" style="font-size:11px"><?= h((string)$r['followup_date']) ?></span><?php endif; ?></td>
      <td><?= $smsBadge ?></td>
      <td><?= ($r['wa_status'] ?? 'none') === 'shared'
            ? '<span class="badge" style="background:#e7f8ee;color:#128c4b">WhatsApp</span>'
            : '<span class="muted">—</span>' ?></td>
      <td style="white-space:nowrap">
        <a class="btn ghost tiny" href="tambih_view.php?id=<?= $wid ?>">বিস্তারিত</a>
        <?php if ($r['deleted_at'] === null && $canDel): ?>
        <form method="post" style="display:inline" onsubmit="return confirm('এই তাম্বীহটি মুছে ফেলবেন? (সফট ডিলিট — অডিটে থাকবে)')">
          <?= csrf_field() ?>
          <input type="hidden" name="action" value="delete">
          <input type="hidden" name="id" value="<?= $wid ?>">
          <button class="danger tiny" type="submit">মুছুন</button>
        </form>
        <?php endif; ?>
        <?php if ($isAdmin && $r['deleted_at'] !== null): ?>
        <form method="post" style="display:inline" onsubmit="return confirm('রেকর্ডটি পুনরুদ্ধার করবেন?')">
          <?= csrf_field() ?>
          <input type="hidden" name="action" value="restore">
          <input type="hidden" name="id" value="<?= $wid ?>">
          <button class="tiny" type="submit">পুনরুদ্ধার</button>
        </form>
        <?php endif; ?>
      </td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>

<div class="pager">
  <?php
    $mkQs = static function (int $p) use ($qs): string {
        $a = $qs; $a['page'] = $p;
        return 'tambih.php?' . http_build_query($a);
    };
  ?>
  <?php if ($page > 1): ?><a href="<?= h($mkQs($page - 1)) ?>">← আগের</a><?php endif; ?>
  <span>পৃষ্ঠা <?= $page ?> / <?= $pages ?> (মোট <?= $total ?>)</span>
  <?php if ($page < $pages): ?><a href="<?= h($mkQs($page + 1)) ?>">পরের →</a><?php endif; ?>
</div>
<?php endif; ?>

<?php layout_footer(); ?>
