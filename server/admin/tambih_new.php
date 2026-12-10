<?php
/**
 * admin/tambih_new.php — নতুন তাম্বীহ এন্ট্রি
 *
 *   * ছাত্র: AJAX লাইভ-সার্চ (নাম/দাখিলা/ফরিক/মোবাইল) — ustaz-এর স্কোপের মধ্যে
 *   * seleccionados: তারিখ, ঘটনার ধরন, মাত্রা, বর্ণনা, গৃহীত ব্যবস্থা,
 *     পরবর্তী করণীয় (follow-up), ঐচ্ছিক SMS (প্রিভিউ + নিশ্চিতকরণ)
 *   * সব যাচাই সার্ভার-সাইডে (_tambih_lib) — student_in_scope সহ
 */
declare(strict_types=1);

require_once __DIR__ . '/_tambih_lib.php';
require_once __DIR__ . '/_layout.php';
$user = require_tambih_user();
$uid  = (string)$user['id'];

// ------------------------------------------------------------- POST ---------
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $action = (string)($_POST['action'] ?? '');

    // ---- AJAX: ছাত্র সার্চ ----
    if ($action === 'student_search') {
        header('Content-Type: application/json; charset=utf-8');
        $q = trim((string)($_POST['q'] ?? ''));
        $rows = tambih_student_search($user, $q, 15);
        $out = [];
        foreach ($rows as $r) {
            $cls = trim((string)($r['cls_name'] ?: $r['class_name'])
                     . ((string)($r['sec_name'] ?? '') !== '' ? ' / ' . $r['sec_name'] : ''));
            $out[] = [
                'dakhila'  => (string)$r['dakhila'],
                'name'     => (string)($r['stu_name'] ?? ''),
                'class'    => $cls,
                'forik'    => (string)($r['forik_no'] ?? ''),
                'mobile'   => (string)($r['guardian_mobile'] ?? ''),
            ];
        }
        echo json_encode(['ok' => 1, 'rows' => $out], JSON_UNESCAPED_UNICODE);
        exit;
    }

    // ---- AJAX: SMS প্রিভিউ (কিছু পাঠায় না — শুধু মেসেজ দেখায়) ----
    if ($action === 'sms_preview') {
        header('Content-Type: application/json; charset=utf-8');
        $dk = trim((string)($_POST['dakhila'] ?? ''));
        $st = tambih_student_get($user, $dk);
        if ($st === null) {
            echo json_encode(['ok' => 0, 'error' => 'ছাত্র পাওয়া যায়নি বা অনুমতি নেই'], JSON_UNESCAPED_UNICODE);
            exit;
        }
        $fake = [
            'class_id' => $st['class_id'], 'section_id' => $st['section_id'],
            'category_id' => (int)($_POST['category_id'] ?? 0),
            'action_id' => ($_POST['action_id'] ?? '') !== '' ? (int)$_POST['action_id'] : null,
            'warning_date' => (string)($_POST['date'] ?? date('Y-m-d')),
        ];
        echo json_encode([
            'ok' => 1,
            'mobile' => (string)($st['guardian_mobile'] ?? ''),
            'message' => tambih_sms_render($fake, $st),
            'wa_message' => tambih_wa_render($fake, $st),
        ], JSON_UNESCAPED_UNICODE);
        exit;
    }

    // ---- সেভ ----
    if ($action === 'save') {
        $date   = trim((string)($_POST['date'] ?? ''));
        if (!preg_match('/^\d{4}-\d{2}-\d{2}$/', $date)) {
            $date = date('Y-m-d');
        }
        $dk     = trim((string)($_POST['dakhila'] ?? ''));
        $catId  = (int)($_POST['category_id'] ?? 0);
        $sev    = (string)($_POST['severity'] ?? 'light');
        $desc   = trim((string)($_POST['description'] ?? ''));
        $actId  = ($_POST['action_id'] ?? '') !== '' ? (int)$_POST['action_id'] : null;
        $actDet = trim((string)($_POST['action_details'] ?? ''));
        $intNote= trim((string)($_POST['internal_note'] ?? ''));
        $fuDate = trim((string)($_POST['followup_date'] ?? ''));
        $fuOn   = isset($_POST['followup_on']);
        $sendSms= isset($_POST['send_sms']);
        $sendWa = isset($_POST['send_wa']);

        $sevOk = in_array($sev, ['light', 'medium', 'serious'], true);
        $catOk = false;
        foreach (tambih_categories() as $c) {
            if ((int)$c['id'] === $catId) { $catOk = true; break; }
        }
        $actOk = true;
        if ($actId !== null) {
            $actOk = false;
            foreach (tambih_actions() as $a) {
                if ((int)$a['id'] === $actId) { $actOk = true; break; }
            }
        }

        $student = $dk !== '' ? tambih_student_get($user, $dk) : null;
        if ($student === null || !$catOk || !$sevOk || !$actOk || $desc === '') {
            flash('তাম্বীহ সংরক্ষণ ব্যর্থ — ছাত্র, ধরন, মাত্রা ও বর্ণনা সঠিকভাবে দিন', 'err');
            redirect('tambih_new.php');
        }
        if (mb_strlen($desc) < 3) {
            flash('বর্ণনা খুব ছোট — ঘটনার বিস্তারিত লিখুন', 'err');
            redirect('tambih_new.php');
        }

        // ustaz-এর জন্য: student_get-ই অ্যাসাইনড-স্কোপ যাচাই করে
        $clsId = $student['class_id'] !== null ? (int)$student['class_id'] : null;
        $secId = $student['section_id'] !== null ? (int)$student['section_id'] : null;

        $fuStatus = $fuOn && $fuDate !== '' ? 'pending' : 'none';
        $fuDateDb = ($fuOn && preg_match('/^\d{4}-\d{2}-\d{2}$/', $fuDate)) ? $fuDate : null;

        $st = db()->prepare(
            'INSERT INTO student_warnings
               (dakhila, class_id, section_id, teacher_id, warning_date,
                category_id, severity, description, action_id, action_details,
                internal_note, followup_date, followup_status, sms_status, created_by)
             VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)');
        $teacherId = $uid;   // এন্ট্রিকারী ustaz-ই দায়িত্বপ্রাপ্ত ustaz হিসেবে রেকর্ড হয়
        $smsStatus = $sendSms ? 'pending' : 'none';
        $st->bind_param('siissississssss',
            $dk, $clsId, $secId, $teacherId, $date,
            $catId, $sev, $desc, $actId, $actDet,
            $intNote, $fuDateDb, $fuStatus, $smsStatus, $uid);
        $st->execute();
        $newId = (int)db()->insert_id;
        $st->close();

        tambih_audit($newId, 'create',
            'ছাত্র ' . $dk . ' · ' . tambih_category_name($catId));

        if ($fuOn && $fuDateDb !== null) {
            $fst = db()->prepare(
                'INSERT INTO warning_followups (warning_id, due_date, status) VALUES (?,?,?)');
            $fst->bind_param('iss', $newId, $fuDateDb, $fuStatus);
            $fst->execute();
            $fst->close();
        }

        // SMS পাঠানো (প্রিভিউ যাচাইয়ের পর)
        if ($sendSms) {
            $mobile = preg_replace('/\D+/', '', (string)($student['guardian_mobile'] ?? ''));
            if ($mobile === '') {
                flash('তাম্বীহ সংরক্ষিত, কিন্তু অভিভাবকের মোবাইল নেই — SMS যায়নি', 'err');
            } else {
                // ডুপ্লিকেট প্রতিরোধ: একই warning-এ ইতিমধ্যে পাঠানো SMS থাকলে আর নয়
                $chk = db()->prepare(
                    "SELECT COUNT(*) c FROM warning_sms_logs
                      WHERE warning_id = ? AND status = 'sent'");
                $chk->bind_param('i', $newId);
                $chk->execute();
                $already = (int)$chk->get_result()->fetch_assoc()['c'];
                $chk->close();
                if ($already > 0) {
                    flash('তাম্বীহ সংরক্ষিত; এই রেকর্ডে SMS ইতিমধ্যে পাঠানো হয়েছে — আর পাঠানো হয়নি');
                } else {
                    $warnRow = [
                        'class_id' => $clsId, 'section_id' => $secId,
                        'category_id' => $catId, 'action_id' => $actId,
                        'warning_date' => $date,
                    ];
                    $msg = tambih_sms_render($warnRow, $student);
                    $res = tambih_sms_send($mobile, $msg);
                    $logSt = db()->prepare(
                        'INSERT INTO warning_sms_logs
                           (warning_id, dakhila, mobile, message, provider_response, status, sent_by)
                         VALUES (?,?,?,?,?,?,?)');
                    $status = $res['ok'] ? 'sent' : 'failed';
                    $resp = mb_substr($res['response'], 0, 2000);
                    $logSt->bind_param('issssss', $newId, $dk, $mobile, $msg, $resp, $status, $uid);
                    $logSt->execute();
                    $logSt->close();
                    // sms_status আপডেট
                    $ust = db()->prepare('UPDATE student_warnings SET sms_status = ? WHERE id = ?');
                    $ust->bind_param('si', $status, $newId);
                    $ust->execute();
                    $ust->close();
                    flash($res['ok']
                        ? 'তাম্বীহ সংরক্ষিত এবং SMS পাঠানো হয়েছে ✓'
                        : 'তাম্বীহ সংরক্ষিত, কিন্তু SMS ব্যর্থ: ' . $res['response'],
                        $res['ok'] ? 'ok' : 'err');
                }
            }
        } else {
            flash('নতুন তাম্বীহ সংরক্ষিত ✓');
        }
        redirect('tambih_view.php?id=' . $newId . ($sendWa ? '&wa=1' : ''));
    }
    redirect('tambih_new.php');
}

// ------------------------------------------------------------- GET ভিউ ------
layout_header('নতুন তাম্বীহ', $user);
$cats   = tambih_categories();
$acts   = tambih_actions();
$scope  = tambih_scope($user);
$noScope = !$scope['all'] && $scope['classes'] === [];
?>
<?php if ($noScope): ?>
  <div class="flash err">আপনার কোনো ক্লাস/সেকশনে অ্যাসাইনমেন্ট নেই — অ্যাডমিনকে জানান
    <a href="tambih_settings.php">সেটিংস</a></div>
<?php endif; ?>

<div class="toolbar" style="margin-bottom:12px">
  <a class="btn ghost" href="tambih.php">← তাম্বীহ তালিকা</a>
</div>

<form method="post" id="tw-form">
  <?= csrf_field() ?>
  <input type="hidden" name="action" value="save">
  <input type="hidden" name="dakhila" id="f_dakhila" value="">

  <div class="cards" style="margin-bottom:14px">
    <div class="card"><div class="k">তারিখ</div>
      <div class="v" style="font-size:17px">
        <input type="date" name="date" value="<?= h(date('Y-m-d')) ?>" style="font-size:15px;padding:4px 6px">
      </div></div>
    <div class="card" style="grid-column: span 2"><div class="k">ছাত্র</div>
      <div class="v" style="font-size:15px">
        <input type="text" id="stu_q" autocomplete="off" style="width:100%"
               placeholder="🔍 নাম / দাখিলা / ফরিক / মোবাইল লিখুন…" <?= $noScope ? 'disabled' : '' ?>>
        <div id="stu_res" class="stu-res"></div>
        <div id="stu_sel" class="stu-sel" hidden></div>
      </div></div>
  </div>

  <div class="editgrid">
    <fieldset><legend>ঘটনা</legend>
      <label>ঘটনার ধরন *
        <select name="category_id" id="f_cat" required>
          <option value="">— নির্বাচন করুন —</option>
          <?php foreach ($cats as $c): ?>
            <option value="<?= (int)$c['id'] ?>"><?= h((string)$c['name_bn']) ?></option>
          <?php endforeach; ?>
        </select></label>
      <label>মাত্রা *
        <select name="severity" required>
          <option value="light">হালকা</option>
          <option value="medium" selected>মাঝারি</option>
          <option value="serious">গুরুতর</option>
        </select></label>
      <label>বিবরণ * <span class="hint">ঘটনার সংক্ষিপ্ত বিবরণ (প্রকাশযোগ্য)</span>
        <textarea name="description" rows="3" required
                  placeholder="যেমন: ৩ দিন ধরে madrasa-তে দেরি করে আসছে…"></textarea></label>
      <label>অভ্যন্তরীণ নোট <span class="hint">শুধু 당신/অ্যাডমিন দেখবে — ছাত্র-অভিভাবক দেখবে না</span>
        <textarea name="internal_note" rows="2"></textarea></label>
    </fieldset>

    <fieldset><legend>গৃহীত ব্যবস্থা ও ফলো-আপ</legend>
      <label>গৃহীত ব্যবস্থা
        <select name="action_id" id="f_act">
          <option value="">— নির্বাচন করুন —</option>
          <?php foreach ($acts as $a): ?>
            <option value="<?= (int)$a['id'] ?>" data-admin="<?= (int)$a['needs_admin'] ?>">
              <?= h((string)$a['name_bn']) ?><?= (int)$a['needs_admin'] === 1 ? ' ⚠' : '' ?></option>
          <?php endforeach; ?>
        </select>
        <span class="hint">⚠ চিহ্নিত ব্যবস্থায় (জরিমানা/বরখাস্ত/বহিষ্কার) অ্যাডমিনের অনুমোদন লাগবে</span></label>
      <label>ব্যবস্থার বিবরণ
        <textarea name="action_details" rows="2" placeholder="যেমন: অভিভাবককে ফোনে জানানো হয়েছে…"></textarea></label>
      <label style="display:flex;gap:8px;align-items:center">
        <input type="checkbox" name="followup_on" id="f_fu" style="width:auto">
        ফলো-আপ নির্ধারণ করুন</label>
      <label>ফলো-আপের তারিখ
        <input type="date" name="followup_date" id="f_fudate"></label>
      <label style="display:flex;gap:8px;align-items:center">
        <input type="checkbox" name="send_sms" id="f_sms" style="width:auto">
        অভিভাবককে SMS পাঠান <span class="hint" id="sms_hint">(প্রিভিউ আগে দেখুন)</span></label>
      <label style="display:flex;gap:8px;align-items:center">
        <input type="checkbox" name="send_wa" id="f_wa" style="width:auto">
        WhatsApp-এ মেসেজ পাঠান <span class="hint">(সেভের পর wa.me লিংক খুলবে)</span></label>
      <div id="sms_box" hidden style="border:1px dashed var(--line);border-radius:8px;padding:10px;font-size:13px">
        <div><b>প্রাপক:</b> <span id="sms_mobile">—</span></div>
        <div style="margin-top:6px;white-space:pre-wrap" id="sms_msg">—</div>
      </div>
      <div id="wa_box" hidden style="border:1px dashed #25d366;border-radius:8px;padding:10px;font-size:13px;background:#f0faf3">
        <div><b>WhatsApp প্রাপক:</b> <span id="wa_mobile">—</span></div>
        <div style="margin-top:6px;white-space:pre-wrap" id="wa_msg">—</div>
      </div>
    </fieldset>
  </div>

  <div style="margin-top:14px;display:flex;gap:10px">
    <button type="submit" <?= $noScope ? 'disabled' : '' ?>>💾 তাম্বীহ সংরক্ষণ</button>
    <a class="btn ghost" href="tambih.php">বাতিল</a>
  </div>
</form>

<style>
.stu-res{position:absolute;z-index:20;background:#fff;border:1px solid var(--line);border-radius:8px;
  box-shadow:0 4px 14px rgba(0,0,0,.12);max-height:260px;overflow:auto;min-width:280px}
.stu-res div{padding:8px 10px;cursor:pointer;border-bottom:1px solid #f0f0f0}
.stu-res div:hover{background:#eef7f5}
.stu-sel{margin-top:8px;padding:8px 10px;background:#eaf4f2;border-radius:8px;font-size:14px}
#stu_q{position:relative}
</style>

<script>
(function(){
  var q=document.getElementById('stu_q'),res=document.getElementById('stu_res'),
      sel=document.getElementById('stu_sel'),dk=document.getElementById('f_dakhila'),
      csrf=document.querySelector('#tw-form [name=csrf]').value;
  var timer=null;
  function post(data){data.csrf=csrf;data.action=data.action||'';
    return fetch('tambih_new.php',{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded;charset=UTF-8'},
      body:new URLSearchParams(data).toString(),credentials:'same-origin'}).then(function(r){return r.json();});}
  q.addEventListener('input',function(){
    clearTimeout(timer);
    var v=q.value.trim();
    if(v.length<2){res.innerHTML='';return;}
    timer=setTimeout(function(){
      post({action:'student_search',q:v}).then(function(j){
        if(!j.ok||!j.rows.length){res.innerHTML='<div class="muted" style="padding:8px 10px">কোনো ছাত্র পাওয়া যায়নি</div>';return;}
        res.innerHTML=j.rows.map(function(s){
          return '<div data-dk="'+s.dakhila+'"><b>'+s.name+'</b> <span class="mono">'+s.dakhila+'</span>'+
            ' <span class="muted">'+s.class+(s.forik?' · ফরিক '+s.forik:'')+(s.mobile?' · '+s.mobile:'')+'</span></div>';
        }).join('');
        res.querySelectorAll('div[data-dk]').forEach(function(el){
          el.addEventListener('click',function(){pick(el.getAttribute('data-dk'),el.textContent.trim());});
        });
      });
    },300);
  });
  function pick(dakhila,label){
    dk.value=dakhila;
    sel.hidden=false;
    sel.innerHTML='✅ নির্বাচিত: '+label;
    res.innerHTML='';
    q.value='';
    q.placeholder='✅ ছাত্র নির্বাচিত — বদলাতে নতুন নাম লিখুন';
    refreshSms();
  }
  // ---- SMS/WhatsApp preview ----
  var smsCb=document.getElementById('f_sms'),box=document.getElementById('sms_box'),
      waCb=document.getElementById('f_wa'),waBox=document.getElementById('wa_box');
  function refreshSms(){
    var needSms=smsCb.checked, needWa=waCb.checked;
    if((!needSms&&!needWa)||!dk.value){box.hidden=true;waBox.hidden=true;return;}
    post({action:'sms_preview',dakhila:dk.value,
      category_id:document.getElementById('f_cat').value,
      action_id:document.getElementById('f_act').value,
      date:document.querySelector('[name=date]').value}).then(function(j){
      if(j.ok){
        if(needSms){document.getElementById('sms_mobile').textContent=j.mobile||'(নম্বর নেই)';
          document.getElementById('sms_msg').textContent=j.message;box.hidden=false;}
        if(needWa){document.getElementById('wa_mobile').textContent=j.mobile||'(নম্বর নেই)';
          document.getElementById('wa_msg').textContent=j.wa_message;waBox.hidden=false;}
      } else {box.hidden=true;waBox.hidden=true;}
    });
  }
  smsCb.addEventListener('change',refreshSms);
  waCb.addEventListener('change',refreshSms);
  document.getElementById('f_cat').addEventListener('change',refreshSms);
  document.getElementById('f_act').addEventListener('change',refreshSms);
})();
</script>
<?php layout_footer(); ?>
