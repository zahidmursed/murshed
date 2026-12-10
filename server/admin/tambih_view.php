<?php
/**
 * admin/tambih_view.php — একটি তাম্বীহ রেকর্ডের বিস্তারিত: দেখা, সম্পাদনা,
 * ফলো-আপ হালনাগাদ, SMS পাঠানো (প্রিভিউ + নিশ্চিতকরণ + ডুপ্লিকেট রোধ)
 *
 * অনুমতি:
 *   admin  → সব রেকর্ড দেখা/সম্পাদনা/SMS/ফলো-আপ
 *   ustaz  → শুধু নিজের তৈরি + নিজের স্কোপের রেকর্ড
 */
declare(strict_types=1);

require_once __DIR__ . '/_tambih_lib.php';
require_once __DIR__ . '/_layout.php';
$user = require_tambih_user();
$isAdmin = tambih_is_admin($user);
$uid = (string)$user['id'];

$id = (int)($_REQUEST['id'] ?? 0);
if ($id <= 0) {
    redirect('tambih.php');
}

$st = db()->prepare(
    'SELECT w.*, s.stu_name, s.stu_name_en, s.father_name, s.guardian_mobile,
            s.class_name AS stu_class_name, s.forik_no,
            c.name AS cls_name, sec.name AS sec_name,
            wc.name_bn AS cat_name, wa.name_bn AS act_name, wa.needs_admin AS act_needs_admin,
            u.full_name AS creator_name
       FROM student_warnings w
       JOIN students s ON s.dakhila = w.dakhila
       LEFT JOIN classes c ON c.id = w.class_id
       LEFT JOIN sections sec ON sec.id = w.section_id
       LEFT JOIN warning_categories wc ON wc.id = w.category_id
       LEFT JOIN warning_actions wa ON wa.id = w.action_id
       LEFT JOIN users u ON u.id = w.created_by
      WHERE w.id = ? LIMIT 1');
$st->bind_param('i', $id);
$st->execute();
$row = $st->get_result()->fetch_assoc();
$st->close();

if (!$row) {
    flash('তাম্বীহ রেকর্ড পাওয়া যায়নি', 'err');
    redirect('tambih.php');
}

// স্কোপ/মালিকানা যাচাই
$inScope = tambih_student_in_scope(
    $user,
    $row['class_id'] !== null ? (int)$row['class_id'] : null,
    $row['section_id'] !== null ? (int)$row['section_id'] : null);
$isOwner = (string)($row['created_by'] ?? '') === $uid;
$deleted = $row['deleted_at'] !== null;

if (!$inScope || (!$isAdmin && !$isOwner)) {
    http_response_code(403);
    layout_header('অনুমতি নেই', $user);
    echo '<div class="flash err">এই রেকর্ডটি দেখার অনুমতি নেই — এটি আপনার দায়িত্বের বাইরে</div>';
    echo '<a class="btn ghost" href="tambih.php">← ফিরে যান</a>';
    layout_footer();
    exit;
}

// ------------------------------------------------------------- POST ---------
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST' && !$deleted) {
    csrf_verify();
    $action = (string)($_POST['action'] ?? '');

    // ---- সম্পাদনা ----
    if ($action === 'update') {
        $date   = trim((string)($_POST['date'] ?? ''));
        if (!preg_match('/^\d{4}-\d{2}-\d{2}$/', $date)) { $date = (string)$row['warning_date']; }
        $catId  = (int)($_POST['category_id'] ?? 0);
        $sev    = in_array(($_POST['severity'] ?? ''), ['light','medium','serious'], true)
                  ? (string)$_POST['severity'] : (string)$row['severity'];
        $desc   = trim((string)($_POST['description'] ?? ''));
        $actId  = ($_POST['action_id'] ?? '') !== '' ? (int)$_POST['action_id'] : null;
        $actDet = trim((string)($_POST['action_details'] ?? ''));
        $intNote= trim((string)($_POST['internal_note'] ?? ''));
        $fuDate = trim((string)($_POST['followup_date'] ?? ''));
        $fuOn   = isset($_POST['followup_on']);

        $catOk = false;
        foreach (tambih_categories() as $c) { if ((int)$c['id'] === $catId) { $catOk = true; break; } }
        $actOk = true;
        if ($actId !== null) {
            $actOk = false;
            foreach (tambih_actions() as $a) { if ((int)$a['id'] === $actId) { $actOk = true; break; } }
        }
        if ($catOk && $actOk && $desc !== '') {
            $fuStatus = $fuOn && preg_match('/^\d{4}-\d{2}-\d{2}$/', $fuDate) ? 'pending' : 'none';
            $fuDb = ($fuOn && preg_match('/^\d{4}-\d{2}-\d{2}$/', $fuDate)) ? $fuDate : null;
            $stU = db()->prepare(
                'UPDATE student_warnings SET warning_date=?, category_id=?, severity=?,
                        description=?, action_id=?, action_details=?, internal_note=?,
                        followup_date=?, followup_status=? WHERE id=?');
            $stU->bind_param('sississssi', $date, $catId, $sev, $desc, $actId, $actDet,
                             $intNote, $fuDb, $fuStatus, $id);
            $stU->execute();
            $stU->close();
            // followups টেবিলও হালনাগাদ
            $delF = db()->prepare('DELETE FROM warning_followups WHERE warning_id = ? AND status = "pending"');
            $delF->bind_param('i', $id);
            $delF->execute();
            $delF->close();
            if ($fuDb !== null) {
                $fst = db()->prepare(
                    'INSERT INTO warning_followups (warning_id, due_date, status) VALUES (?,?,?)');
                $fst->bind_param('iss', $id, $fuDb, $fuStatus);
                $fst->execute();
                $fst->close();
            }
            tambih_audit($id, 'update', 'তাম্বীহ সম্পাদিত');
            flash('তাম্বীহ আপডেট হয়েছে ✓');
        } else {
            flash('আপডেট ব্যর্থ — ধরন/ব্যবস্থা/বিবরণ সঠিক করুন', 'err');
        }
        redirect('tambih_view.php?id=' . $id);
    }

    // ---- ফলো-আপ সম্পন্ন/বাতিল ----
    if ($action === 'followup') {
        $st2 = (string)($_POST['st'] ?? '');
        if (in_array($st2, ['done', 'cancelled'], true)) {
            $ust = db()->prepare('UPDATE student_warnings SET followup_status = ? WHERE id = ?');
            $ust->bind_param('si', $st2, $id);
            $ust->execute();
            $ust->close();
            $fuSt = db()->prepare('UPDATE warning_followups SET status = ?, done_by = ?, done_at = NOW()
                            WHERE warning_id = ? AND status = "pending"');
            $fuSt->bind_param('ssi', $st2, $uid, $id);
            $fuSt->execute();
            $fuSt->close();
            tambih_audit($id, 'followup', 'ফলো-আপ: ' . $st2);
            flash('ফলো-আপ আপডেট হয়েছে');
        }
        redirect('tambih_view.php?id=' . $id);
    }

    // ---- WhatsApp ক্লিক লগ (wa.me খোলার আগে fetch) ----
    if ($action === 'wa_click') {
        header('Content-Type: application/json; charset=utf-8');
        $ust = db()->prepare("UPDATE student_warnings SET wa_status = 'shared' WHERE id = ?");
        $ust->bind_param('i', $id);
        $ust->execute();
        $ust->close();
        tambih_audit($id, 'wa_click', 'WhatsApp লিংক খোলা — ' . (string)$row['guardian_mobile']);
        echo json_encode(['ok' => 1], JSON_UNESCAPED_UNICODE);
        exit;
    }

    // ---- SMS পাঠানো (প্রিভিউ + নিশ্চিতকরণ সার্ভার-সাইডেও) ----
    if ($action === 'sms_send') {
        $confirm = (string)($_POST['confirm'] ?? '');
        if ($confirm !== 'হ্যাঁ') {
            flash('SMS পাঠাতে "হ্যাঁ" নিশ্চিতকরণ দিন', 'err');
            redirect('tambih_view.php?id=' . $id . '#sms');
        }
        // ডুপ্লিকেট প্রতিরোধ — একই warning-এ আগের পাঠানো SMS থাকলে আর নয়
        $chk = db()->prepare("SELECT COUNT(*) c FROM warning_sms_logs WHERE warning_id = ? AND status = 'sent'");
        $chk->bind_param('i', $id);
        $chk->execute();
        $already = (int)$chk->get_result()->fetch_assoc()['c'];
        $chk->close();
        if ($already > 0) {
            flash('এই তাম্বীহে SMS ইতিমধ্যে পাঠানো হয়েছে — ডুপ্লিকেট রোধে আর পাঠানো হয়নি', 'err');
            redirect('tambih_view.php?id=' . $id . '#sms');
        }
        $student = [
            'stu_name' => $row['stu_name'], 'class_name' => $row['stu_class_name'],
            'class_id' => $row['class_id'], 'section_id' => $row['section_id'],
        ];
        $msg = tambih_sms_render($row, $student);
        $mobile = (string)$row['guardian_mobile'];
        $res = tambih_sms_send($mobile, $msg);
        $status = $res['ok'] ? 'sent' : 'failed';
        $resp = mb_substr($res['response'], 0, 2000);
        $logSt = db()->prepare(
            'INSERT INTO warning_sms_logs (warning_id, dakhila, mobile, message, provider_response, status, sent_by)
             VALUES (?,?,?,?,?,?,?)');
        $dk = (string)$row['dakhila'];
        $logSt->bind_param('issssss', $id, $dk, $mobile, $msg, $resp, $status, $uid);
        $logSt->execute();
        $logSt->close();
        $ust = db()->prepare('UPDATE student_warnings SET sms_status = ? WHERE id = ?');
        $ust->bind_param('si', $status, $id);
        $ust->execute();
        $ust->close();
        tambih_audit($id, 'sms', 'SMS ' . $status);
        flash($res['ok'] ? 'SMS পাঠানো হয়েছে ✓' : 'SMS ব্যর্থ: ' . $res['response'], $res['ok'] ? 'ok' : 'err');
        redirect('tambih_view.php?id=' . $id . '#sms');
    }
    redirect('tambih_view.php?id=' . $id);
}

// SMS log history for this warning
$smsLogs = [];
$lst = db()->prepare('SELECT * FROM warning_sms_logs WHERE warning_id = ? ORDER BY id DESC');
$lst->bind_param('i', $id);
$lst->execute();
$lr = $lst->get_result();
while ($x = $lr->fetch_assoc()) { $smsLogs[] = $x; }
$lst->close();

// audit trail (admin only)
$auditRows = [];
if ($isAdmin) {
    $au = db()->prepare('SELECT a.*, u.full_name AS actor_name FROM warning_audit_logs a
                          LEFT JOIN users u ON u.id = a.actor_id
                          WHERE a.warning_id = ? ORDER BY a.id DESC LIMIT 50');
    $au->bind_param('i', $id);
    $au->execute();
    $ar = $au->get_result();
    while ($x = $ar->fetch_assoc()) { $auditRows[] = $x; }
    $au->close();
}

// student summary
$stuWarnings = 0;
$sevSum = db()->prepare("SELECT severity, COUNT(*) c FROM student_warnings
                          WHERE dakhila = ? AND deleted_at IS NULL GROUP BY severity");
$dkS = (string)$row['dakhila'];
$sevSum->bind_param('s', $dkS);
$sevSum->execute();
$sevMap = [];
$svr = $sevSum->get_result();
while ($x = $svr->fetch_assoc()) { $sevMap[$x['severity']] = (int)$x['c']; }
$sevSum->close();
$stuWarnings = array_sum($sevMap);

// SMS preview data
$smsPreviewMsg = tambih_sms_render($row, [
    'stu_name' => $row['stu_name'], 'class_name' => $row['stu_class_name'],
]);
$smsMobile = (string)$row['guardian_mobile'];
$smsAlreadySent = false;
foreach ($smsLogs as $sl) { if ($sl['status'] === 'sent') { $smsAlreadySent = true; break; } }

// WhatsApp (wa.me লিংক — কোনো API লাগে না)
$waMsg   = tambih_wa_render($row, [
    'stu_name' => $row['stu_name'], 'class_name' => $row['stu_class_name'],
]);
$waLink  = tambih_wa_link((string)$row['guardian_mobile'], $waMsg);
$waShared = ($row['wa_status'] ?? 'none') === 'shared';

layout_header('তাম্বীহ #' . $id, $user);
?>

<div class="toolbar" style="margin-bottom:12px">
  <a class="btn ghost" href="tambih.php">← তালিকায় ফিরে যান</a>
  <a class="btn ghost" href="student.php?dakhila=<?= urlencode((string)$row['dakhila']) ?>">ছাত্র প্রোফাইল →</a>
</div>

<?php if ($deleted): ?>
  <div class="flash err">এই রেকর্ডটি মুছে ফেলা (সফট ডিলিট) — <?= h((string)$row['deleted_at']) ?></div>
<?php endif; ?>

<div class="cards" style="margin-bottom:14px">
  <div class="card"><div class="k">তারিখ</div><div class="v" style="font-size:17px"><?= h((string)$row['warning_date']) ?></div></div>
  <div class="card"><div class="k">ছাত্র</div><div class="v" style="font-size:15px">
    <a href="student.php?dakhila=<?= urlencode((string)$row['dakhila']) ?>"><?= h((string)$row['stu_name']) ?></a><br>
    <span class="mono muted"><?= h((string)$row['dakhila']) ?></span></div></div>
  <div class="card"><div class="k">ক্লাস</div><div class="v" style="font-size:15px">
    <?= h(trim((string)($row['cls_name'] ?: $row['stu_class_name']) . ' ' . (string)($row['sec_name'] ?? ''))) ?></div></div>
  <div class="card"><div class="k">ধরন</div><div class="v" style="font-size:15px"><?= h((string)$row['cat_name']) ?></div></div>
  <div class="card"><div class="k">মাত্রা</div><div class="v"><?= tambih_severity_badge((string)$row['severity']) ?></div></div>
  <div class="card"><div class="k">ব্যবস্থা</div><div class="v" style="font-size:15px">
    <?= h((string)$row['act_name']) ?><?= (int)($row['act_needs_admin'] ?? 0) === 1 ? ' ⚠' : '' ?></div></div>
  <div class="card"><div class="k">ফলো-আপ</div><div class="v" style="font-size:14px">
    <?= tambih_followup_status_label((string)$row['followup_status']) ?>
    <?php if ($row['followup_date']): ?><br><span class="muted" style="font-size:11px"><?= h((string)$row['followup_date']) ?></span><?php endif; ?></div></div>
  <div class="card"><div class="k">SMS</div><div class="v" style="font-size:14px"><?= tambih_sms_status_label((string)$row['sms_status']) ?></div></div>
</div>

<?php if ((int)($row['act_needs_admin'] ?? 0) === 1): ?>
  <div class="flash" style="background:#fff4e0;color:#8a6d00;border:1px solid #ffe1a8">
    ⚠ এই ব্যবস্থায় (জরিমানা/বরখাস্ত/বহিষ্কার) অ্যাডমিনের অনুমোদন প্রয়োজন — এন্ট্রির অবস্থা "প্রস্তাবিত" হিসেবে গণ্য</div>
<?php endif; ?>

<div class="editgrid">
  <fieldset><legend>ঘটনার বিবরণ</legend>
    <p style="margin:0 0 8px;white-space:pre-wrap"><?= h((string)$row['description']) ?></p>
    <?php if (trim((string)$row['action_details']) !== ''): ?>
      <p class="muted" style="margin:0 0 8px"><b>ব্যবস্থার বিবরণ:</b><br><?= nl2br(h((string)$row['action_details'])) ?></p>
    <?php endif; ?>
    <?php if (trim((string)$row['internal_note']) !== ''): ?>
      <p class="muted" style="margin:0;background:#fff8e1;padding:8px;border-radius:6px">
        🔒 <b>অভ্যন্তরীণ নোট (শিক্ষার্থী/অভিভাবক দেখবে না):</b><br><?= nl2br(h((string)$row['internal_note'])) ?></p>
    <?php endif; ?>
    <p class="muted" style="margin:8px 0 0;font-size:12px">
      এন্ট্রিকারী: <?= h((string)$row['creator_name']) ?> · সময়: <?= h((string)$row['created_at']) ?>
      · এই ছাত্রের মোট তাম্বীহ: <?= $stuWarnings ?>টি
      (হালকা <?= $sevMap['light'] ?? 0 ?> · মাঝারি <?= $sevMap['medium'] ?? 0 ?> · গুরুতর <?= $sevMap['serious'] ?? 0 ?>)</p>
  </fieldset>

  <fieldset><legend>ফলো-আপ</legend>
    <?php if ($row['followup_status'] === 'pending'): ?>
      <p>পরবর্তী করণীয় তারিখ: <b><?= h((string)$row['followup_date']) ?></b></p>
      <form method="post" style="display:flex;gap:8px">
        <?= csrf_field() ?>
        <input type="hidden" name="action" value="followup">
        <input type="hidden" name="st" value="done">
        <button type="submit">✔ সম্পন্ন চিহ্নিত</button>
        <button type="submit" class="ghost" name="st" value="cancelled"
                onclick="this.form.st.value='cancelled'">বাতিল</button>
      </form>
    <?php else: ?>
      <p class="muted">ফলো-আপ: <?= tambih_followup_status_label((string)$row['followup_status']) ?></p>
    <?php endif; ?>
  </fieldset>
</div>

<?php if (!$deleted): ?>
<details style="margin-top:14px"><summary style="cursor:pointer;font-weight:600">✏ সম্পাদনা</summary>
<form method="post" style="margin-top:10px">
  <?= csrf_field() ?>
  <input type="hidden" name="action" value="update">
  <div class="editgrid">
    <label>তারিখ <input type="date" name="date" value="<?= h((string)$row['warning_date']) ?>"></label>
    <label>ধরন
      <select name="category_id">
        <?php foreach (tambih_categories() as $c): ?>
          <option value="<?= (int)$c['id'] ?>"<?= (int)$row['category_id'] === (int)$c['id'] ? ' selected' : '' ?>><?= h((string)$c['name_bn']) ?></option>
        <?php endforeach; ?>
      </select></label>
    <label>মাত্রা
      <select name="severity">
        <?php foreach (['light' => 'হালকা', 'medium' => 'মাঝারি', 'serious' => 'গুরুতর'] as $k => $v): ?>
          <option value="<?= $k ?>"<?= $row['severity'] === $k ? ' selected' : '' ?>><?= $v ?></option>
        <?php endforeach; ?>
      </select></label>
    <label>গৃহীত ব্যবস্থা
      <select name="action_id">
        <option value="">—</option>
        <?php foreach (tambih_actions() as $a): ?>
          <option value="<?= (int)$a['id'] ?>"<?= (int)$row['action_id'] === (int)$a['id'] ? ' selected' : '' ?>><?= h((string)$a['name_bn']) ?></option>
        <?php endforeach; ?>
      </select></label>
    <label style="grid-column:1/-1">বিবরণ *
      <textarea name="description" rows="3" required><?= h((string)$row['description']) ?></textarea></label>
    <label>ব্যবস্থার বিবরণ <textarea name="action_details" rows="2"><?= h((string)$row['action_details']) ?></textarea></label>
    <label>অভ্যন্তরীণ নোট <textarea name="internal_note" rows="2"><?= h((string)$row['internal_note']) ?></textarea></label>
    <label style="display:flex;gap:8px;align-items:center">
      <input type="checkbox" name="followup_on" <?= $row['followup_date'] ? 'checked' : '' ?> style="width:auto"> ফলো-আপ
    </label>
    <label>ফলো-আপ তারিখ
      <input type="date" name="followup_date" value="<?= h((string)($row['followup_date'] ?? '')) ?>"></label>
    <div style="grid-column:1/-1"><button type="submit">💾 আপডেট</button></div>
  </div>
</form>
</details>
<?php endif; ?>

<?php if (!$deleted): ?>
<div class="doc" id="sms" style="margin-top:14px">
  <h3>💬 SMS</h3>
  <?php if ($smsAlreadySent): ?>
    <p class="flash err" style="margin:0 0 10px">এই তাম্বীহে SMS ইতিমধ্যে পাঠানো হয়েছে — ডুপ্লিকেট রোধে নতুন পাঠানো যাবে না</p>
  <?php endif; ?>
  <p class="muted" style="font-size:13px">প্রাপক: <b><?= h($smsMobile ?: '(মোবাইল নেই)') ?></b></p>
  <div style="background:#f6f8f7;border:1px solid var(--line);border-radius:8px;padding:10px;white-space:pre-wrap;font-size:14px;margin:8px 0"><?= h($smsPreviewMsg) ?></div>
  <?php if (!$smsAlreadySent && $smsMobile !== ''): ?>
    <form method="post" onsubmit="return confirm('SMS পাঠাবেন?\n\nপ্রাপক: <?= h($smsMobile) ?>\n\nমেসেজ:\n<?= h($smsPreviewMsg) ?>')">
      <?= csrf_field() ?>
      <input type="hidden" name="action" value="sms_send">
      <input type="hidden" name="confirm" value="হ্যাঁ">
      <button type="submit">📤 SMS পাঠান</button>
      <span class="muted" style="font-size:12px">পাঠানোর আগে উপরের মেসেজ যাচাই করুন</span>
    </form>
  <?php elseif ($smsMobile === ''): ?>
    <p class="muted">অভিভাবকের মোবাইল নম্বর নেই — SMS পাঠানো যাবে না</p>
  <?php endif; ?>

  <?php if ($smsLogs): ?>
    <h4 style="margin:14px 0 6px">ইতিহাস</h4>
    <table>
      <thead><tr><th>সময়</th><th>নম্বর</th><th>স্ট্যাটাস</th><th>বার্তা</th><th>প্রদত্তি-উত্তর</th></tr></thead>
      <tbody>
      <?php foreach ($smsLogs as $sl): ?>
        <tr>
          <td><?= h((string)$sl['sent_at']) ?></td>
          <td class="mono"><?= h((string)$sl['mobile']) ?></td>
          <td><?= $sl['status'] === 'sent' ? '<span class="badge b-ok">পাঠানো</span>'
               : ($sl['status'] === 'failed' ? '<span class="badge b-no">ব্যর্থ</span>'
               : '<span class="badge b-mut">প্রিভিউ</span>') ?></td>
          <td style="font-size:12px;max-width:280px"><?= h(mb_substr((string)$sl['message'], 0, 120)) ?>…</td>
          <td class="muted" style="font-size:11px;max-width:200px"><?= h(mb_substr((string)$sl['provider_response'], 0, 80)) ?></td>
        </tr>
      <?php endforeach; ?>
      </tbody>
    </table>
  <?php endif; ?>
</div>
<?php endif; ?>

<?php if (!$deleted): ?>
<div class="doc" style="margin-top:14px;border-color:#25d366">
  <h3>💚 WhatsApp <span class="muted" style="font-weight:400;font-size:12px">(wa.me লিংক — কোনো API লাগে না)</span></h3>
  <p class="muted" style="font-size:13px">প্রাপক: <b><?= h($smsMobile ?: '(মোবাইল নেই)') ?></b>
    · অবস্থা: <?= $waShared ? '<span class="badge b-ok">শেয়ার হয়েছে</span>' : '<span class="badge b-mut">—</span>' ?></p>
  <div style="background:#f0faf3;border:1px solid #bfe8cd;border-radius:8px;padding:10px;white-space:pre-wrap;font-size:14px;margin:8px 0"><?= h($waMsg) ?></div>
  <?php if ($waLink !== ''): ?>
    <a class="btn" id="wa_open" href="<?= h($waLink) ?>" target="_blank"
       style="background:#25d366;border-color:#25d366" <?= $waShared ? '' : '' ?>>📲 WhatsApp-এ মেসেজ খুলুন</a>
    <span class="muted" style="font-size:12px">ক্লিক করলে WhatsApp খুলবে — সেখান থেকে পাঠান</span>
    <script>
    (function(){
      var a=document.getElementById('wa_open'); if(!a) return;
      var done=<?= $waShared ? 'true' : 'false' ?>;
      a.addEventListener('click',function(){
        if(done) return; done=true;
        var csrf=document.querySelector('input[name=csrf]');
        if(csrf){fetch('tambih_view.php?id=<?= $id ?>',{method:'POST',
          headers:{'Content-Type':'application/x-www-form-urlencoded;charset=UTF-8'},
          body:new URLSearchParams({csrf:csrf.value,action:'wa_click'}).toString(),
          credentials:'same-origin'}).catch(function(){});}
      });
    })();
    </script>
  <?php else: ?>
    <p class="muted">অভিভাবকের মোবাইল নম্বর নেই বা সঠিক নয় — WhatsApp লিংক তৈরি যাবে না।</p>
  <?php endif; ?>
</div>
<?php endif; ?>

<?php if ($isAdmin && $auditRows): ?>
<details style="margin-top:14px"><summary style="cursor:pointer;font-weight:600">🛡 অডিট লগ (<?= count($auditRows) ?>)</summary>
<table style="margin-top:8px">
  <thead><tr><th>সময়</th><th>কর্তা</th><th>কাজ</th><th>বিবরণ</th><th>IP</th></tr></thead>
  <tbody>
  <?php foreach ($auditRows as $a): ?>
    <tr><td><?= h((string)$a['created_at']) ?></td><td><?= h((string)($a['actor_name'] ?? '—')) ?></td>
        <td><?= h((string)$a['action']) ?></td><td><?= h((string)$a['detail']) ?></td>
        <td class="mono"><?= h((string)$a['ip']) ?></td></tr>
  <?php endforeach; ?>
  </tbody>
</table>
</details>
<?php endif; ?>

<?php layout_footer(); ?>
