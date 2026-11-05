<?php
/**
 * admin/attendance.php — ছাত্রদের ম্যনুয়াল হাজিরা: ক্লাস→ফরিক ফিল্টারিং + বাল্ক এন্ট্রি।
 *
 * পরিকল্পনা: PLAN-ATTENDANCE.md (পর্যায় ০–১)।
 *
 *   * তারিখ → ক্লাস → ফরিক ক্যাসকেডিং ফিল্টারে রোস্টার; প্রতি সারিতে
 *     উপস্থিত / অনুপস্থিত / ছুটি (+ আগে মার্ক থাকলে "মুছুন")।
 *   * একটিই POST — পুরো পেজের বদল একসাথে সেভ (ট্রানজেকশনে)।
 *   * অনির্বাচিত সারি = অপরিবর্তিত; শুধু পরিবর্তিত সারিই ডিবিতে যায়।
 *   * পুরো স্কুল ভুলে মার্ক না হওয়ার জন্য ক্লাস/সার্চ ছাড়া তালিকা দেখানো হয় না।
 *
 * পরবর্তী ধাপ (PLAN-ATTENDANCE.md পর্যায় ২): সিঙ্গেল/AJAX মোড,
 * "আগের দিন থেকে কপি", কীবোর্ড শর্টকাট।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_attendance_query.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

// ---------------------------------------------------------- POST: সেভ -----
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $action = (string)($_POST['action'] ?? '');

    // ---- AJAX: একজনের হাজিরা সঙ্গে সঙ্গে সেভ (সিঙ্গেল মোড) ----
    // সার্ভার-সাইড একই attendance_save() লজিক; সফল হলে ডিবির নতুন অবস্থা
    // (`prev`) ও সময় (`at`) ফেরত, যাতে ক্লায়েন্ট pv/ব্যাজ হালনাগাদ করতে পারে।
    if ($action === 'mark_one') {
        header('Content-Type: application/json; charset=utf-8');
        $json = static function (array $a): void {
            echo json_encode($a, JSON_UNESCAPED_UNICODE);
            exit;
        };
        $dk  = trim((string)($_POST['dakhila'] ?? ''));
        $st  = (string)($_POST['status'] ?? '');
        $dte = attendance_valid_date((string)($_POST['date'] ?? ''));
        $allowed = array_merge(array_keys(attendance_statuses()), [attendance_delete_token()]);
        if ($dte === null || $dk === '' || mb_strlen($dk) > 64
            || !in_array($st, $allowed, true)) {
            $json(['ok' => 0, 'error' => 'অনুরোধ সঠিক নয় — পেজ রিফ্রেশ করে আবার চেষ্টা করুন।']);
        }
        $uid = $_SESSION['uid'] ?? null;
        $res = attendance_save($dte, [['dakhila' => $dk, 'status' => $st]],
                               (is_string($uid) && $uid !== '') ? $uid : null);
        if (isset($res['error'])) {
            $json(['ok' => 0, 'error' => 'সংরক্ষণ ব্যর্থ: ' . $res['error']]);
        }
        if ($st !== attendance_delete_token() && $res['saved'] === 0) {
            // সক্রিয় ছাত্র নয় — কিছুই লেখা হয়নি
            $json(['ok' => 0, 'error' => 'এই দাখিলার ছাত্র ডাটাবেজে সক্রিয় নেই।']);
        }
        $json([
            'ok'    => 1,
            'prev'  => ($st === attendance_delete_token()) ? '' : $st,
            'at'    => ($st === attendance_delete_token()) ? '' : date('H:i'),
            'saved' => (int)$res['saved'], 'deleted' => (int)$res['deleted'],
        ]);
    }

    // ---- AJAX: গত কার্যকর তারিখের A/L মান ফেরত (কপি বোতামের জন্য) ----
    // কিছুই লেখা হয় না — শুধু তথ্য। ক্লায়েন্ট শুধু UI-তে প্রি-সিলেক্ট করবে।
    if ($action === 'prev_marks') {
        header('Content-Type: application/json; charset=utf-8');
        $json = static function (array $a): void {
            echo json_encode($a, JSON_UNESCAPED_UNICODE);
            exit;
        };
        $pf = attendance_filter($_POST);
        $prev = attendance_prev_date($pf['date'], $pf['class'], $pf['forik']);
        if ($prev === null) {
            $json(['ok' => 0, 'error' => 'এই স্কোপে আগের কোনো হাজিরা পাওয়া যায়নি।']);
        }
        $pf['date'] = $prev;   // সেই তারিখের মান চাই
        $marks = [];
        foreach (attendance_roster($pf) as $r) {
            $p = (string)($r['prev_status'] ?? '');
            if ($p === 'A' || $p === 'L') {
                $marks[(string)$r['dakhila']] = $p;
            }
        }
        $json(['ok' => 1, 'date' => $prev, 'marks' => $marks]);
    }

    if ($action === 'save') {
        $date  = attendance_valid_date((string)($_POST['date'] ?? '')) ?? date('Y-m-d');
        $stArr = is_array($_POST['st'] ?? null) ? $_POST['st'] : [];
        $dkArr = is_array($_POST['dk'] ?? null) ? $_POST['dk'] : [];
        $pvArr = is_array($_POST['pv'] ?? null) ? $_POST['pv'] : [];

        $submitted = 0;
        $rows = [];
        foreach ($dkArr as $i => $dk) {
            if (!is_string($dk)) {
                continue;
            }
            $v  = (isset($stArr[$i]) && is_string($stArr[$i])) ? $stArr[$i] : '';
            $pv = (isset($pvArr[$i]) && is_string($pvArr[$i])) ? $pvArr[$i] : '';
            if ($v !== '') {
                $submitted++;
            }
            if ($v === $pv) {
                continue;   // অপরিবর্তিত — লেখা নয়
            }
            if ($v === '') {
                $v = attendance_delete_token();   // আগে মার্ক ছিল, এখন আনসিলেক্ট → মুছুন
            }
            $rows[] = ['dakhila' => $dk, 'status' => $v];
        }

        if ($rows === []) {
            if ($submitted > 0) {
                flash('কোনো পরিবর্তন নেই — সব আগের মতোই আছে।');
            } else {
                flash('কোনো হাজিরা নির্বাচন করা হয়নি — অন্তত একজনের অবস্থা দিন।', 'err');
            }
        } else {
            $uid = $_SESSION['uid'] ?? null;
            $res = attendance_save($date, $rows, (is_string($uid) && $uid !== '') ? $uid : null);
            if (isset($res['error'])) {
                flash('হাজিরা সংরক্ষণ ব্যর্থ: ' . $res['error'], 'err');
            } else {
                $msg = 'হাজিরা সংরক্ষিত ✓ — ' . $res['saved'] . 'টি সেভ';
                if ($res['deleted'] > 0) {
                    $msg .= ', ' . $res['deleted'] . 'টি মুছে ফেলা';
                }
                if ($res['skipped'] > 0) {
                    $msg .= ', ' . $res['skipped'] . 'টি বাদ (সক্রিয় ছাত্র নয়)';
                }
                flash($msg);
            }
        }
        // PRG — ফর্ম-রিসাবমিশন এড়াতে, ফিল্টার অক্ষত রেখে ফিরে যাওয়া
        redirect('attendance.php' . attendance_keep_qs([
            'date'  => $date,
            'class' => (string)($_POST['class'] ?? ''),
            'forik' => (string)($_POST['forik'] ?? ''),
            'q'     => (string)($_POST['q'] ?? ''),
            'mode'  => (string)($_POST['mode'] ?? ''),
        ]));
    }
    redirect('attendance.php');
}

// ------------------------------------------------------------- GET ভিউ ----
$f = attendance_filter($_GET);
$mode = $f['mode'];   // 'bulk' (ডিফল্ট) | 'single'

// ক্লাস কিংবা সার্চ ছাড়া পুরো স্কুলের তালিকা দেখানো হয় না — ভুলে পুরো
// স্কুল এক ক্লিকে মার্ক হওয়ার ঝুঁকি এড়াতে (পরিকল্পনার §৫.১ ও §১১-এ নোট)।
$needFilter = ($f['class'] === '' && $f['q'] === '');
$rows = $needFilter ? [] : attendance_roster($f);

$classes = attendance_class_options();
$foriks  = attendance_forik_options($f['class']);

$nTotal  = count($rows);
$nMarked = 0;
$nP = 0; $nA = 0; $nL = 0;
foreach ($rows as $r) {
    $p = (string)($r['prev_status'] ?? '');
    if ($p === '') {
        continue;
    }
    $nMarked++;
    if ($p === 'P')      { $nP++; }
    elseif ($p === 'A')  { $nA++; }
    elseif ($p === 'L')  { $nL++; }
}

$dayNames = [
    'Sunday' => 'রবিবার', 'Monday' => 'সোমবার', 'Tuesday' => 'মঙ্গলবার',
    'Wednesday' => 'বুধবার', 'Thursday' => 'বৃহস্পতিবার',
    'Friday' => 'শুক্রবার', 'Saturday' => 'শনিবার',
];
$dayName = $dayNames[date('l', strtotime($f['date']))] ?? '';

layout_header('হাজিরা', $user);
?>
<div class="toolbar" style="margin-bottom:12px">
  <a class="btn" href="teacher_sticker_report.php<?= h('?' . http_build_query(array_filter([
      'class' => $f['class'], 'forik' => $f['forik']])) ) ?>">🏷️ শিক্ষক স্টিকার রিপোর্ট</a>
  <span class="muted" style="font-size:13px">জামাত/ফরীক্ব, শিক্ষকের নাম ও মোবাইল নম্বর প্রিন্ট করুন</span>
</div>
<div class="cards">
  <div class="card"><div class="k">তারিখ</div>
    <div class="v" style="font-size:18px"><?= h($f['date']) ?></div>
    <div class="s"><?= h($dayName) ?></div></div>
  <div class="card"><div class="k">রোস্টার</div><div class="v"><?= $nTotal ?></div>
    <div class="s"><?= $needFilter ? 'ক্লাস/সার্চ নির্বাচন করুন' : 'বর্তমান ফিল্টারে ছাত্র' ?></div></div>
  <div class="card"><div class="k">মার্ক করা</div><div class="v"><?= $nMarked ?></div>
    <div class="s">✓ <?= $nP ?> · ✕ <?= $nA ?> · ছুটি <?= $nL ?></div></div>
  <div class="card"><div class="k">বাকি</div><div class="v"><?= max(0, $nTotal - $nMarked) ?></div>
    <div class="s">মার্ক করা হয়নি</div></div>
</div>

<form class="filters" method="get">
  <input type="date" name="date" value="<?= h($f['date']) ?>" onchange="this.form.submit()"
         title="হাজিরার তারিখ">
  <a class="btn ghost tiny" title="একদিন আগে"
     href="attendance.php<?= h(attendance_keep_qs($f, ['date' => date('Y-m-d', strtotime($f['date'] . ' -1 day'))])) ?>">← আগের</a>
  <a class="btn ghost tiny" title="একদিন পরে"
     href="attendance.php<?= h(attendance_keep_qs($f, ['date' => date('Y-m-d', strtotime($f['date'] . ' +1 day'))])) ?>">পরের →</a>
  <a class="btn tiny" href="attendance.php<?= h(attendance_keep_qs($f, ['date' => date('Y-m-d')])) ?>">আজ</a>

  <select name="class" onchange="this.form.submit()" title="ক্লাস">
    <option value="">সব ক্লাস</option>
    <?php foreach ($classes as $c): $cn = (string)$c['class_name']; ?>
      <option value="<?= h($cn) ?>"<?= $cn === $f['class'] ? ' selected' : '' ?>>
        <?= h($cn) ?> (<?= (int)$c['total'] ?>)</option>
    <?php endforeach; ?>
  </select>

  <select name="forik" onchange="this.form.submit()" title="ফরিক"
          <?= $f['class'] === '' ? 'disabled' : '' ?>>
    <option value="">সব ফরিক</option>
    <?php if ($f['class'] !== ''): ?>
      <option value="none"<?= $f['forik'] === 'none' ? ' selected' : '' ?>>ফরিক ছাড়া (পুরো ক্লাস)</option>
      <?php foreach ($foriks as $fr): $fn = (string)$fr['forik_no']; ?>
        <option value="<?= h($fn) ?>"<?= $fn === $f['forik'] ? ' selected' : '' ?>>
          ফরিক <?= h($fn) ?> (<?= (int)$fr['total'] ?>)</option>
      <?php endforeach; ?>
    <?php endif; ?>
  </select>

  <select name="mode" onchange="this.form.submit()" title="এন্ট্রি-মোড">
    <option value="bulk"<?= $mode === 'bulk' ? ' selected' : '' ?>>বাল্ক মোড</option>
    <option value="single"<?= $mode === 'single' ? ' selected' : '' ?>>সিঙ্গেল (সঙ্গে সঙ্গে সেভ)</option>
  </select>

  <input type="text" name="q" value="<?= h($f['q']) ?>" style="min-width:200px"
         placeholder="🔍 দাখিলা/নাম/পিতা/মোবাইল…">
  <button type="submit">খুঁজুন</button>
  <?php if ($f['class'] !== '' || $f['forik'] !== '' || $f['q'] !== ''
            || $f['date'] !== date('Y-m-d')): ?>
    <a class="btn ghost" href="attendance.php">রিসেট</a>
  <?php endif; ?>
  <a class="btn ghost" href="attendance_report.php<?= h('?' . http_build_query(array_filter([
      'from' => $f['date'], 'to' => $f['date'],
      'class' => $f['class'], 'forik' => $f['forik']]))) ?>"
     title="এই দিনের হাজিরা-রিপোর্ট">📊 রিপোর্ট</a>
  <a class="btn ghost" href="students.php<?= h($f['class'] !== '' ? '?' . http_build_query(['class' => $f['class']]) : '') ?>"
     title="ছাত্র-তালিকায় যান">ছাত্র-তালিকা →</a>
</form>

<?php if ($needFilter): ?>
  <div class="att-empty">
    <p style="margin:0 0 6px"><b>ক্লাস নির্বাচন করুন</b> (অথবা উপরে খুঁজুন) — তখনই ছাত্র-তালিকা দেখাবে।</p>
    <p style="margin:0;font-size:13px">
      ভুলে পুরো স্কুল একসাথে মার্ক হয়ে যাওয়ার ঝুঁকি এড়াতে ক্লাস/সার্চ ছাড়া তালিকা দেখানো হয় না।
    </p>
  </div>
<?php elseif (!$rows): ?>
  <div class="att-empty">
    <p style="margin:0 0 8px">এই ফিল্টারে কোনো ছাত্র পাওয়া যায়নি।</p>
    <p style="margin:0"><a class="btn ghost" href="attendance.php">ফিল্টার রিসেট</a></p>
  </div>
<?php else: ?>
<form method="post" id="att-form" data-mode="<?= h($mode) ?>">
  <?= csrf_field() ?>
  <input type="hidden" name="action" value="save">
  <input type="hidden" name="date" value="<?= h($f['date']) ?>">
  <input type="hidden" name="class" value="<?= h($f['class']) ?>">
  <input type="hidden" name="forik" value="<?= h($f['forik']) ?>">
  <input type="hidden" name="q" value="<?= h($f['q']) ?>">
  <input type="hidden" name="mode" value="<?= h($mode) ?>">
  <div id="att-msg" hidden></div>

  <div class="attbar">
    <span class="muted attbulk"<?= $mode === 'single' ? ' hidden' : '' ?>>সবাই:</span>
    <button type="button" class="btn ghost tiny attbulk" data-all="P"
            <?= $mode === 'single' ? 'hidden' : '' ?>>✓ উপস্থিত</button>
    <button type="button" class="btn ghost tiny attbulk" data-all="A"
            <?= $mode === 'single' ? 'hidden' : '' ?>>✕ অনুপস্থিত</button>
    <button type="button" class="btn ghost tiny attbulk" data-all="L"
            <?= $mode === 'single' ? 'hidden' : '' ?>>ছুটি</button>
    <button type="button" class="btn ghost tiny attbulk" data-all=""
            <?= $mode === 'single' ? 'hidden' : '' ?>
            title="সব রেডিও বাদ দিন — আগে মার্ক করা সারিগুলো মুছে যাবে, বাকিগুলো অপরিবর্তিত থাকবে">↺ সব দাগ মুছুন</button>
    <button type="button" class="btn ghost tiny" id="att-copy"
            title="গত কার্যকর তারিখের অনুপস্থিত/ছুটি এই ফর্মে প্রি-সিলেক্ট করে (সেভ হয় না — পর্যালোচনা করে সংরক্ষণ করুন)। পুরো দিন কপি চাইলে আগে “✓ সবাই উপস্থিত” চাপুন, তারপর এটি।">⏮ গত দিনের A/L</button>
    <span class="muted" style="font-size:12px;margin-left:auto">
      <?php if ($mode === 'single'): ?>
        প্রতিটি ক্লিক/কী-চাপই <b>সঙ্গে সঙ্গে সেভ</b> হয় · অনির্বাচিত = অপরিবর্তিত
      <?php else: ?>
        নির্বাচিত সারিই সেভ হবে · অনির্বাচিত = অপরিবর্তিত
      <?php endif; ?>
    </span>
  </div>
  <div class="attkb muted">কীবোর্ড: <b>↑ ↓</b> সারি বদল · <b>১</b> উপস্থিত · <b>২</b> অনুপস্থিত ·
    <b>৩</b> ছুটি · <b>০ / ⌫</b> মুছুন · <b>Space</b> উপস্থিত</div>

  <table>
    <thead>
      <tr>
        <th>#</th><th>দাখিলা</th><th>নাম</th><th>ক্লাস / ফরিক</th><th>মোবাইল</th>
        <th>হাজিরা</th><th>আগের মার্ক</th>
      </tr>
    </thead>
    <tbody>
    <?php foreach ($rows as $i => $r):
        $dk   = (string)$r['dakhila'];
        $prev = ($r['prev_status'] === null) ? '' : (string)$r['prev_status'];
        $iv   = (string)$i;
    ?>
      <tr>
        <td class="mono"><?= $i + 1 ?></td>
        <td class="mono"><b><?= h($dk) ?></b></td>
        <td><a href="student.php?dakhila=<?= urlencode($dk) ?>"><?= h((string)$r['stu_name']) ?></a></td>
        <td><?= h((string)$r['class_name']) ?>
          <?php if ((string)$r['forik_no'] !== ''): ?>
            <span class="pill"><?= h((string)$r['forik_no']) ?></span>
          <?php endif; ?></td>
        <td class="mono"><?= dv($r['guardian_mobile']) ?></td>
        <td>
          <input type="hidden" name="dk[<?= $iv ?>]" value="<?= h($dk) ?>">
          <input type="hidden" name="pv[<?= $iv ?>]" value="<?= h($prev) ?>">
          <span class="seg" tabindex="0" data-row="<?= $iv ?>"
                role="group" aria-label="<?= h($dk) ?> — হাজিরা">
            <label class="p"><input type="radio" name="st[<?= $iv ?>]" value="P"
              <?= $prev === 'P' ? 'checked' : '' ?>>উপস্থিত</label>
            <label class="a"><input type="radio" name="st[<?= $iv ?>]" value="A"
              <?= $prev === 'A' ? 'checked' : '' ?>>অনুপস্থিত</label>
            <label class="l"><input type="radio" name="st[<?= $iv ?>]" value="L"
              <?= $prev === 'L' ? 'checked' : '' ?>>ছুটি</label>
            <label class="d" title="আগের মার্ক মুছে ফেলুন"<?= $prev === '' ? ' hidden' : '' ?>>
              <input type="radio" name="st[<?= $iv ?>]" value="D">মুছুন</label>
          </span>
        </td>
        <td class="att-state"><?= $prev !== ''
              ? '<span class="badge b-ok">✓ ' . h(mb_substr((string)$r['prev_at'], 11, 5)) . '</span>'
              : '<span class="badge b-wait">বাকি</span>' ?></td>
      </tr>
    <?php endforeach; ?>
    </tbody>
  </table>

  <div class="attfoot">
    <span>নির্বাচিত <b id="att-n">0</b></span>
    <span class="np">✓ <b id="att-p">0</b></span>
    <span class="na">✕ <b id="att-a">0</b></span>
    <span class="nl">ছুটি <b id="att-l">0</b></span>
    <span class="nd">মুছবে <b id="att-d">0</b></span>
    <span class="dw">পরিবর্তন <b id="att-dirty">0</b></span>
    <span class="muted" style="font-size:13px">রোস্টার <?= $nTotal ?> · আগে মার্ক <?= $nMarked ?></span>
    <span style="flex:1"></span>
    <button type="submit" id="att-save" disabled>💾 সংরক্ষণ করুন</button>
  </div>
</form>

<script>
(function () {
  var form = document.getElementById('att-form');
  if (!form) return;
  var MODE = form.getAttribute('data-mode') || 'bulk';
  var el = function (id) { return document.getElementById(id); };
  var csrfEl = form.querySelector('[name=csrf]');
  var dateEl = form.querySelector('[name=date]');
  var csrf = csrfEl ? csrfEl.value : '';
  var busy = {};        // রো-ইনডেক্স => ফ্লাইট-মান (একই সারিতে দ্বিতীয় রিকোয়েস্ট আটকায়)
  var dkIndex = null;   // দাখিলা → রো-ইনডেক্স (কপির জন্য, একবারই তৈরি)
  var msgTimer = null;

  function rowPv(i) {
    var e = form.querySelector('input[name="pv[' + i + ']"]');
    return e ? e.value : '';
  }
  // সফল সেভের পর: pv হালনাগাদ, "মুছুন" লেবেলের দৃশ্যমানতা ও D-রেডিও অবস্থা
  function setPv(i, v) {
    var e = form.querySelector('input[name="pv[' + i + ']"]');
    if (e) e.value = v;
    var dl = form.querySelector('input[name="st[' + i + ']"][value="D"]');
    if (dl && dl.parentNode) dl.parentNode.hidden = (v === '');
    if (v === '' && dl && dl.checked) dl.checked = false;
  }
  function setStateCell(i, v, at) {
    var dk = form.querySelector('input[name="dk[' + i + ']"]');
    var tr = dk && dk.closest ? dk.closest('tr') : null;
    var td = tr ? tr.querySelector('.att-state') : null;
    if (!td) return;
    td.innerHTML = v
      ? '<span class="badge b-ok">✓ ' + String(v).replace(/[<>]/g, '')
        + ' ' + String(at || '').replace(/[<>]/g, '') + '</span>'
      : '<span class="badge b-wait">বাকি</span>';
  }
  function forceRadio(i, v) {
    var r = v === '' ? null : form.querySelector('input[name="st[' + i + ']"][value="' + v + '"]');
    if (r) { r.checked = true; return; }
    var cur = form.querySelector('input[name="st[' + i + ']"]:checked');
    if (cur) cur.checked = false;
  }
  function msg(kind, text) {
    var d = el('att-msg');
    if (!d) return;
    if (msgTimer) { clearTimeout(msgTimer); msgTimer = null; }
    if (!kind) { d.hidden = true; d.className = ''; d.textContent = ''; return; }
    d.className = 'flash ' + (kind === 'err' ? 'err' : 'ok');
    d.textContent = text;
    d.hidden = false;
    if (kind !== 'err') msgTimer = setTimeout(function () { msg('', ''); }, 6000);
  }
  function post(data) {
    data.csrf = csrf;
    return fetch('attendance.php', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded;charset=UTF-8' },
      body: new URLSearchParams(data).toString(),
      credentials: 'same-origin'
    }).then(function (r) { return r.json(); });
  }

  // ---- হিসাব: নির্বাচিত, পরিবর্তন (dirty) ও সেভ-বোতামের অবস্থা ----
  function recount() {
    var n = 0, p = 0, a = 0, l = 0, d = 0, dirty = 0;
    form.querySelectorAll('input[type=radio]:checked').forEach(function (r) {
      n++;
      if (r.value === 'P') p++; else if (r.value === 'A') a++;
      else if (r.value === 'L') l++; else if (r.value === 'D') d++;
    });
    form.querySelectorAll('input[name^="dk["]').forEach(function (dk) {
      var i = dk.name.slice(3, -1);
      var r = form.querySelector('input[name="st[' + i + ']"]:checked');
      if ((r ? r.value : '') !== rowPv(i)) dirty++;
    });
    el('att-n').textContent = n;
    el('att-p').textContent = p;
    el('att-a').textContent = a;
    el('att-l').textContent = l;
    el('att-d').textContent = d;
    el('att-dirty').textContent = dirty;
    el('att-save').disabled = (dirty === 0);
    form.querySelectorAll('.seg').forEach(function (s) {
      s.querySelectorAll('label').forEach(function (lb) {
        var r = lb.querySelector('input');
        lb.classList.toggle('on', !!(r && r.checked));
      });
    });
  }

  // ---- সিঙ্গেল মোড: এক ক্লিক/কী-চাপই সঙ্গে সঙ্গে সেভ (AJAX) ----
  function markOne(radio) {
    var m = /^st\[(\d+)\]$/.exec(radio.name);
    if (!m) return;
    var i = m[1];
    var pv = rowPv(i);
    var v = radio.value;
    if (v === pv) return;
    if (busy[i]) { forceRadio(i, busy[i]); return; }   // ফ্লাইট-চলাকালীন ফিরিয়ে বসানো
    var dkEl = form.querySelector('input[name="dk[' + i + ']"]');
    if (!dkEl) return;
    busy[i] = v;
    var seg = radio.closest('.seg');
    if (seg) seg.classList.add('pending');
    post({ action: 'mark_one', dakhila: dkEl.value, status: v, date: dateEl.value })
      .then(function (j) {
        busy[i] = null;
        if (seg) seg.remove('pending');
        if (j && j.ok === 1) {
          setPv(i, j.prev || '');
          setStateCell(i, j.prev || '', j.at || '');
        } else {
          forceRadio(i, pv);   // ব্যর্থ → পুরনো অবস্থা ফিরিয়ে আনা
          msg('err', (j && j.error) || 'সংরক্ষণ ব্যর্থ — আবার চেষ্টা করুন।');
        }
        recount();
      })
      .catch(function () {
        busy[i] = null;
        if (seg) seg.remove('pending');
        forceRadio(i, pv);
        msg('err', 'সার্ভার/নেটওয়ার্ক সমস্যা — পুরনো অবস্থা ফিরিয়ে এনেছি।');
        recount();
      });
  }

  form.addEventListener('change', function (ev) {
    var t = ev.target;
    if (MODE === 'single' && t && t.type === 'radio') markOne(t);
    recount();
  });
  // ---- বাল্ক মাস্টার-টগল (সিঙ্গেলে লুকানো, তবু ক্ষতিহীন) ----
  form.querySelectorAll('[data-all]').forEach(function (b) {
    b.addEventListener('click', function () {
      var v = b.getAttribute('data-all');
      form.querySelectorAll('input[type=radio]').forEach(function (r) {
        if (v === '') r.checked = false; else if (r.value === v) r.checked = true;
      });
      recount();
    });
  });

  // ---- গত দিন থেকে কপি: শুধু UI-তে প্রি-সিলেক্ট, কিছুই লেখা হয় না ----
  var copyBtn = el('att-copy');
  if (copyBtn) copyBtn.addEventListener('click', function () {
    copyBtn.disabled = true;
    post({
      action: 'prev_marks', date: dateEl.value, mode: MODE,
      class: form.querySelector('[name=class]').value,
      forik: form.querySelector('[name=forik]').value,
      q: form.querySelector('[name=q]').value
    }).then(function (j) {
      copyBtn.disabled = false;
      if (!j || j.ok !== 1) {
        msg('err', (j && j.error) || 'গত দিনের হাজিরা পাওয়া যায়নি।');
        return;
      }
      if (!dkIndex) {
        dkIndex = {};
        form.querySelectorAll('input[name^="dk["]').forEach(function (e) {
          dkIndex[e.value] = e.name.slice(3, -1);
        });
      }
      var n = 0;
      Object.keys(j.marks || {}).forEach(function (dk) {
        var i = dkIndex[dk];
        if (i === undefined || rowPv(i) !== '') return;   // আজ ইতিমধ্যে মার্ক থাকলে ছোঁয় না
        var r = form.querySelector('input[name="st[' + i + ']"][value="' + j.marks[dk] + '"]');
        if (r && !r.checked) { r.checked = true; n++; }   // হাতে বাছাই করা থাকলে তা জয়ী
      });
      recount();
      msg('ok', n > 0
        ? 'গত দিন (' + j.date + ') থেকে ' + n + ' জনের অনুপস্থিত/ছুটি বসানো হয়েছে — পর্যালোচনা করে সংরক্ষণ করুন।'
        : 'গত দিন (' + j.date + ') এ কাউকে অনুপস্থিত/ছুটিতে দেখা যায়নি।');
    }).catch(function () {
      copyBtn.disabled = false;
      msg('err', 'কপি করা যায়নি — সার্ভার/নেটওয়ার্ক সমস্যা।');
    });
  });

  // ---- কীবোর্ড: ↑↓ সারি বদল · ১/২/৩/০ · Space (সিঙ্গেলে সেভ, বাল্কে বাছাই) ----
  var segs = null;
  form.addEventListener('keydown', function (ev) {
    var seg = ev.target && ev.target.closest ? ev.target.closest('.seg') : null;
    if (!seg) return;
    if (ev.key === 'ArrowDown' || ev.key === 'ArrowUp') {
      ev.preventDefault();
      if (!segs) segs = Array.prototype.slice.call(form.querySelectorAll('.seg'));
      var nxt = segs[segs.indexOf(seg) + (ev.key === 'ArrowDown' ? 1 : -1)];
      if (nxt) nxt.focus();
      return;
    }
    if (ev.ctrlKey || ev.metaKey || ev.altKey) return;
    var pick = null;
    if (ev.key === '1' || ev.key === 'p' || ev.key === 'P' || ev.key === ' ') pick = 'P';
    else if (ev.key === '2' || ev.key === 'a' || ev.key === 'A') pick = 'A';
    else if (ev.key === '3' || ev.key === 'l' || ev.key === 'L') pick = 'L';
    else if (ev.key === '0' || ev.key === 'd' || ev.key === 'D'
             || ev.key === 'Backspace' || ev.key === 'Delete') pick = 'D';
    if (!pick) return;
    ev.preventDefault();
    if (seg.classList.contains('pending')) return;
    var i = seg.getAttribute('data-row');
    var radio = form.querySelector('input[name="st[' + i + ']"][value="' + pick + '"]');
    if (!radio) return;
    if (radio.parentNode && radio.parentNode.hidden) return;   // মার্ক নেই → মুছুন নিষিদ্ধ
    if (radio.checked) return;
    radio.checked = true;
    radio.dispatchEvent(new Event('change', { bubbles: true }));
  });

  recount();
})();
</script>
<?php endif; ?>
<?php layout_footer(); ?>


