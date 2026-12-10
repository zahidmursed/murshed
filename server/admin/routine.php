<?php
/**
 * admin/routine.php — ক্লাসের সময়-সূচী ব্যবস্থাপনা ও প্রিন্ট (Admin-only)।
 * বারভিত্তিক রুটিন বাদ দিয়ে শ্রেণির অধীনে ব্যাচ/বাল্কভিত্তিক অটো সময়সূচী ও এডিট/ডিলিট/সিলেক্ট সাবমিট।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';

$user = require_admin_panel();
$db = db();

/**
 * সময়কে ১২ ঘণ্টা AM/PM ফরম্যাটে রূপান্তর করে।
 */
function format_12h(?string $timeStr): string {
    if (!$timeStr) return '';
    $t = strtotime($timeStr);
    return $t !== false ? date('h:i A', $t) : $timeStr;
}

// POST Handlers
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $act = (string)($_POST['act'] ?? '');

    if ($act === 'save_bulk_slots') {
        $className       = trim((string)($_POST['class_name'] ?? ''));
        $forik           = trim((string)($_POST['forik_no'] ?? ''));
        $selectedPeriods = $_POST['selected_periods'] ?? [];
        $subjects        = $_POST['subject_name'] ?? [];
        $teachers        = $_POST['teacher_name'] ?? [];
        $phones          = $_POST['teacher_phone'] ?? [];
        $rooms           = $_POST['room_no'] ?? [];
        $notes           = $_POST['note'] ?? [];

        if ($className === '') {
            flash('শ্রেণি নির্বাচন করা আবশ্যক।', 'err');
        } elseif (empty($selectedPeriods) || !is_array($selectedPeriods)) {
            flash('অন্তত একটি পিরিয়ড সিলেক্ট করুন।', 'err');
        } else {
            $savedCount = 0;
            $st = $db->prepare('INSERT INTO class_routines
                                   (day_of_week, class_name, forik_no, period_id, subject_name, teacher_name, teacher_phone, room_no, note)
                                 VALUES ("all", ?, ?, ?, ?, ?, ?, ?, ?)
                                 ON DUPLICATE KEY UPDATE
                                   subject_name  = VALUES(subject_name),
                                   teacher_name  = VALUES(teacher_name),
                                   teacher_phone = VALUES(teacher_phone),
                                   room_no       = VALUES(room_no),
                                   note          = VALUES(note),
                                   day_of_week   = "all"');

            foreach ($selectedPeriods as $pIdRaw) {
                $pId = (int)$pIdRaw;
                if ($pId <= 0) continue;

                $subj  = trim((string)($subjects[$pId] ?? ''));
                $tName = trim((string)($teachers[$pId] ?? ''));
                $tPhone= trim((string)($phones[$pId] ?? ''));
                $rNo   = trim((string)($rooms[$pId] ?? ''));
                $nt    = trim((string)($notes[$pId] ?? ''));

                if ($subj !== '') {
                    $st->bind_param('ssisssss', $className, $forik, $pId, $subj, $tName, $tPhone, $rNo, $nt);
                    $st->execute();
                    $savedCount++;
                }
            }
            $st->close();
            flash("✓ শ্রেণি: $className — মোট $savedCount টি ঘণ্টার রুটিন সফলভাবে সেভ/আপডেট হয়েছে।");
        }
    } elseif ($act === 'delete_selected_slots') {
        $className       = trim((string)($_POST['class_name'] ?? ''));
        $forik           = trim((string)($_POST['forik_no'] ?? ''));
        $selectedPeriods = $_POST['selected_periods'] ?? [];

        if ($className === '') {
            flash('শ্রেণি নির্বাচন করা আবশ্যক।', 'err');
        } elseif (empty($selectedPeriods) || !is_array($selectedPeriods)) {
            flash('মুছে ফেলার জন্য অন্তত একটি ঘণ্টার চেকবক্স সিলেক্ট করুন।', 'err');
        } else {
            $pIds = array_filter(array_map('intval', $selectedPeriods));
            if (!empty($pIds)) {
                $inList = implode(',', $pIds);
                $sql = "DELETE FROM class_routines WHERE class_name = ? AND forik_no = ? AND period_id IN ($inList)";
                $st = $db->prepare($sql);
                $st->bind_param('ss', $className, $forik);
                $st->execute();
                $delCount = $st->affected_rows;
                $st->close();
                flash("✓ সিলেক্টকৃত $delCount টি ঘণ্টার রুটিন স্লট মুছে ফেলা হয়েছে।");
            }
        }
    } elseif ($act === 'delete_slot') {
        $id = (int)($_POST['id'] ?? 0);
        if ($id > 0) {
            $st = $db->prepare('DELETE FROM class_routines WHERE id = ?');
            $st->bind_param('i', $id);
            $st->execute();
            $st->close();
            flash('✓ স্লটটি মুছে ফেলা হয়েছে।');
        }
    } elseif ($act === 'save_period') {
        $periodId = (int)($_POST['period_id'] ?? 0);
        $bell     = trim((string)($_POST['routine_bell'] ?? ''));
        $start    = trim((string)($_POST['routine_time_start'] ?? ''));
        $end      = trim((string)($_POST['routine_time_end'] ?? ''));
        $sl       = (int)($_POST['sl'] ?? 1);
        $year     = (int)($_POST['admissionyear'] ?? 2027);
        $gender   = (int)($_POST['gender'] ?? 0);

        if ($bell === '' || $start === '' || $end === '') {
            flash('ঘণ্টার নাম, শুরুর সময় ও শেষের সময় আবশ্যক।', 'err');
        } else {
            if (strlen($start) === 5) $start .= ':00';
            if (strlen($end) === 5) $end .= ':00';

            if ($periodId > 0) {
                $st = $db->prepare('UPDATE class_routine_time
                                       SET routine_bell = ?, routine_time_start = ?, routine_time_end = ?, sl = ?, admissionyear = ?, gender = ?
                                     WHERE id = ?');
                $st->bind_param('sssiiii', $bell, $start, $end, $sl, $year, $gender, $periodId);
                $st->execute();
                $st->close();
                flash("✓ ঘণ্টা সময়সূচী ($bell) আপডেট করা হয়েছে।");
            } else {
                $st = $db->prepare('INSERT INTO class_routine_time
                                       (routine_bell, routine_time_start, routine_time_end, sl, admissionyear, madrasa_code, gender)
                                     VALUES (?, ?, ?, ?, ?, 1, ?)');
                $st->bind_param('sssiii', $bell, $start, $end, $sl, $year, $gender);
                $st->execute();
                $st->close();
                flash("✓ নতুন ঘণ্টা ($bell) যোগ করা হয়েছে।");
            }

            // Sync with routine_periods
            $db->query("TRUNCATE TABLE `routine_periods`");
            $resP = $db->query("SELECT * FROM class_routine_time ORDER BY sl ASC");
            if ($resP) {
                $stSync = $db->prepare("INSERT INTO routine_periods (id, period_no, period_name, start_time, end_time, is_break, sort_order) VALUES (?, ?, ?, ?, ?, 0, ?)");
                while ($rp = $resP->fetch_assoc()) {
                    $stStart = substr((string)$rp['routine_time_start'], 0, 5);
                    $stEnd   = substr((string)$rp['routine_time_end'], 0, 5);
                    $stSync->bind_param('iisssi', $rp['id'], $rp['sl'], $rp['routine_bell'], $stStart, $stEnd, $rp['sl']);
                    $stSync->execute();
                }
                $stSync->close();
            }
        }
    } elseif ($act === 'delete_period') {
        $periodId = (int)($_POST['period_id'] ?? 0);
        $st = $db->prepare('DELETE FROM class_routine_time WHERE id = ?');
        $st->bind_param('i', $periodId);
        $st->execute();
        $st->close();
        flash('✓ ঘণ্টাটি মুছে ফেলা হয়েছে।');
    }

    $redirClass = urlencode((string)($_POST['class_name'] ?? ''));
    $redirForik = urlencode((string)($_POST['forik_no'] ?? ''));
    redirect("routine.php?class=$redirClass&forik=$redirForik");
}

// -------------------------------------------------------------
// Data Fetching
// -------------------------------------------------------------

// Classes list
$classesRes = $db->query("SELECT DISTINCT class_name FROM students WHERE deleted_at IS NULL AND class_name != '' ORDER BY " . sql_class_order('class_name'));
$classes = [];
while ($r = $classesRes->fetch_assoc()) {
    $classes[] = (string)$r['class_name'];
}

$selectedClass = trim((string)($_GET['class'] ?? ($classes[0] ?? '')));
$selectedForik = trim((string)($_GET['forik'] ?? ''));

// Foriks for selected class (students ও class_routines উভয় থেকে)
$foriks = [];
if ($selectedClass !== '') {
    $foriksRes = $db->prepare("SELECT DISTINCT forik_no FROM (
        SELECT forik_no FROM students WHERE deleted_at IS NULL AND class_name = ? AND forik_no != ''
        UNION
        SELECT forik_no FROM class_routines WHERE class_name = ? AND forik_no != ''
    ) t ORDER BY CAST(forik_no AS UNSIGNED), forik_no");
    $foriksRes->bind_param('ss', $selectedClass, $selectedClass);
    $foriksRes->execute();
    $foriksResult = $foriksRes->get_result();
    while ($r = $foriksResult->fetch_assoc()) {
        $foriks[] = (string)$r['forik_no'];
    }
    $foriksRes->close();
}

// Periods from class_routine_time
$hasCrt = $db->query("SHOW TABLES LIKE 'class_routine_time'")->num_rows > 0;
$periods = [];
if ($hasCrt) {
    $periodsRes = $db->query("SELECT id, routine_time_start AS start_time, routine_time_end AS end_time, routine_bell AS period_name, sl AS period_no, admissionyear, madrasa_code, gender, 0 AS is_break FROM class_routine_time ORDER BY sl ASC");
    while ($r = $periodsRes->fetch_assoc()) {
        $periods[] = $r;
    }
}
if ($periods === []) {
    $periodsRes = $db->query('SELECT * FROM routine_periods ORDER BY sort_order ASC, period_no ASC');
    while ($r = $periodsRes->fetch_assoc()) {
        $periods[] = $r;
    }
}

// Fetch existing routines for selected class & forik
$slotsByPeriod = [];
if ($selectedClass !== '') {
    $routinesSql = 'SELECT * FROM class_routines WHERE class_name = ?';
    $params = [$selectedClass];
    $types = 's';
    if ($selectedForik !== '') {
        $routinesSql .= ' AND forik_no = ?';
        $params[] = $selectedForik;
        $types .= 's';
    }
    $st = $db->prepare($routinesSql);
    $st->bind_param($types, ...$params);
    $st->execute();
    $routinesRes = $st->get_result();
    while ($r = $routinesRes->fetch_assoc()) {
        $slotsByPeriod[(int)$r['period_id']] = $r;
    }
    $st->close();
}

// Teachers for autocomplete
$teachersRes = $db->query("SELECT DISTINCT name_bn, mobile FROM teachers WHERE name_bn IS NOT NULL AND name_bn != '' ORDER BY name_bn");
$teachersList = [];
while ($r = $teachersRes->fetch_assoc()) {
    $teachersList[] = $r;
}

layout_header('ক্লাসের সময়-সূচী ব্যবস্থাপনা', $user);
?>

<style>
@media print {
  body { background:#fff !important; color:#000 !important; font-size:12pt; }
  .no-print, header, nav, .sidebar, footer, .btn, .flash-msg { display:none !important; }
  .card { box-shadow:none !important; border:none !important; padding:0 !important; margin:0 !important; }
  .print-only { display:block !important; }
  table { width:100% !important; border-collapse:collapse !important; }
  th, td { border:1px solid #333 !important; padding:6px 8px !important; text-align:center !important; }
  th { background:#f0f0f0 !important; }
  input { border:none !important; background:transparent !important; font-weight:bold; }
}
.print-only { display:none; }
.routine-table th, .routine-table td { vertical-align: middle; padding: 8px 10px; }
.period-badge { display:inline-block; padding:4px 8px; border-radius:6px; background:#e0f2fe; color:#0369a1; font-weight:bold; font-size:12px; }
.row-saved { background:#f0fdf4 !important; }
</style>

<div class="card">
  <!-- Top Bar -->
  <div class="no-print" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; margin-bottom:14px; gap:8px;">
    <div>
      <h2 style="margin:0 0 4px 0;">📅 ক্লাসের সময়-সূচী (Class Routine)</h2>
      <p class="muted" style="margin:0;">শ্রেণি নির্বাচন করলেই স্বয়ংক্রিয়ভাবে সব ঘণ্টার ব্যাচ-রুটিন ফর্ম চলে আসবে। এডিট/ডিলেট/সিলেক্ট করে এক ক্লিকে সাবমিট করুন।</p>
    </div>
    <div style="display:flex; gap:8px;">
      <button onclick="document.getElementById('periodManageModal').showModal()" class="btn btn-secondary">⏰ ঘণ্টার সময়সূচী (<?= count($periods) ?>টি পিরিয়ড)</button>
      <button onclick="window.print()" class="btn btn-secondary">🖨️ প্রিন্ট করুন</button>
    </div>
  </div>

  <!-- Class & Farik Filter Form -->
  <form method="get" action="routine.php" class="no-print" style="background:#f8fafc; border:1px solid #e2e8f0; border-radius:8px; padding:12px 16px; display:flex; gap:16px; align-items:center; flex-wrap:wrap; margin-bottom:16px;">
    <div style="display:flex; align-items:center; gap:8px;">
      <label style="font-weight:bold;">শ্রেণি (Class):</label>
      <select name="class" onchange="this.form.submit()" style="padding:6px 12px; border-radius:6px; font-weight:600;">
        <?php foreach ($classes as $c): ?>
          <option value="<?= h($c) ?>" <?= $selectedClass === $c ? 'selected' : '' ?>><?= h($c) ?></option>
        <?php endforeach; ?>
      </select>
    </div>
    <div style="display:flex; align-items:center; gap:8px;">
      <label style="font-weight:bold;">ফরিক (Farik):</label>
      <select name="forik" onchange="this.form.submit()" style="padding:6px 12px; border-radius:6px;">
        <option value="">সব ফরিক</option>
        <?php foreach ($foriks as $f): ?>
          <option value="<?= h($f) ?>" <?= $selectedForik === $f ? 'selected' : '' ?>>ফরিক <?= h($f) ?></option>
        <?php endforeach; ?>
      </select>
    </div>
    <div class="muted" style="font-size:12.5px; margin-left:auto;">
      বর্তমান শ্রেণি: <strong style="color:#0284c7;"><?= h($selectedClass) ?></strong><?= $selectedForik !== '' ? " (ফরিক $selectedForik)" : '' ?>
    </div>
  </form>

  <!-- Print Sheet Header -->
  <div class="print-only" style="text-align:center; margin-bottom:16px;">
    <h2 style="margin:0 0 4px 0;">জামিয়াতুস সুন্নাহ</h2>
    <h3 style="margin:0 0 4px 0;">ক্লাসের আদর্শ সময়-সূচী</h3>
    <p style="margin:0;">শ্রেণি: <strong><?= h($selectedClass) ?></strong><?= $selectedForik !== '' ? " · ফরিক $selectedForik" : '' ?> | শিক্ষাবর্ষ: ২০২৭</p>
  </div>

  <!-- Bulk Batch Timetable Form -->
  <form method="post" action="routine.php" id="bulkRoutineForm">
    <?= csrf_field() ?>
    <input type="hidden" name="class_name" value="<?= h($selectedClass) ?>">
    <input type="hidden" name="forik_no" value="<?= h($selectedForik) ?>">

    <div style="overflow-x:auto; margin-bottom:14px;">
      <table class="table routine-table" style="width:100%; border:1px solid #e2e8f0; border-collapse:collapse;">
        <thead>
          <tr style="background:#f1f5f9;">
            <th class="no-print" style="width:40px; text-align:center;">
              <input type="checkbox" id="masterCheckbox" title="সবগুলো নির্বাচন / বাতিল" onchange="toggleSelectAll(this.checked)" checked>
            </th>
            <th style="width:150px; text-align:left;">ঘণ্টা ও সময়</th>
            <th style="min-width:170px;">কিতাব / বিষয় <span style="color:red;">*</span></th>
            <th style="min-width:180px;">দায়িত্বপ্রাপ্ত উস্তাদ</th>
            <th style="width:120px;">মোবাইল</th>
            <th style="width:80px;">রুম নং</th>
            <th style="min-width:110px;">নোট / মন্তব্য</th>
            <th class="no-print" style="width:100px; text-align:center;">স্ট্যাটাস ও অ্যাকশন</th>
          </tr>
        </thead>
        <tbody>
          <?php if (empty($periods)): ?>
            <tr>
              <td colspan="8" style="text-align:center; color:#999; padding:20px;">কোনো ঘণ্টার তালিকা পাওয়া যায়নি। উপরের বাটনে ক্লিক করে ঘণ্টার সময়সূচী যোগ করুন।</td>
            </tr>
          <?php else: ?>
            <?php foreach ($periods as $p):
                $pId      = (int)$p['id'];
                $slot     = $slotsByPeriod[$pId] ?? null;
                $hasData  = !empty($slot);
                $subj     = $slot['subject_name'] ?? '';
                $tName    = $slot['teacher_name'] ?? '';
                $tPhone   = $slot['teacher_phone'] ?? '';
                $rNo      = $slot['room_no'] ?? '';
                $nt       = $slot['note'] ?? '';
                $timeDisp = format_12h((string)$p['start_time']) . ' - ' . format_12h((string)$p['end_time']);
            ?>
              <tr id="row_<?= $pId ?>" class="<?= $hasData ? 'row-saved' : '' ?>">
                <!-- Checkbox -->
                <td class="no-print" style="text-align:center;">
                  <input type="checkbox" name="selected_periods[]" value="<?= $pId ?>" class="period-check" id="chk_<?= $pId ?>" checked>
                </td>

                <!-- Period bell & timing -->
                <td>
                  <span class="period-badge"><?= h($p['period_name']) ?></span>
                  <div style="font-size:11.5px; color:#64748b; margin-top:2px;">
                    🕒 <?= h($timeDisp) ?>
                  </div>
                </td>

                <!-- Subject -->
                <td>
                  <input type="text" name="subject_name[<?= $pId ?>]" id="subj_<?= $pId ?>" value="<?= h($subj) ?>" placeholder="যেমন: নূরুল ঈযাহ, শরহে বেকায়া" style="width:100%; padding:6px 8px; border:1px solid #cbd5e1; border-radius:4px;" oninput="onInputChanged(<?= $pId ?>)">
                </td>

                <!-- Teacher -->
                <td>
                  <input type="text" name="teacher_name[<?= $pId ?>]" id="teach_<?= $pId ?>" list="teachersData" value="<?= h($tName) ?>" placeholder="উস্তাদের নাম" style="width:100%; padding:6px 8px; border:1px solid #cbd5e1; border-radius:4px;" oninput="onTeacherSelected(<?= $pId ?>, this.value)">
                </td>

                <!-- Teacher Phone -->
                <td>
                  <input type="text" name="teacher_phone[<?= $pId ?>]" id="phone_<?= $pId ?>" value="<?= h($tPhone) ?>" placeholder="০১৭xxxxxxxx" style="width:100%; padding:6px 8px; border:1px solid #cbd5e1; border-radius:4px;" oninput="onInputChanged(<?= $pId ?>)">
                </td>

                <!-- Room -->
                <td>
                  <input type="text" name="room_no[<?= $pId ?>]" value="<?= h($rNo) ?>" placeholder="১০১" style="width:100%; padding:6px 8px; border:1px solid #cbd5e1; border-radius:4px;" oninput="onInputChanged(<?= $pId ?>)">
                </td>

                <!-- Note -->
                <td>
                  <input type="text" name="note[<?= $pId ?>]" value="<?= h($nt) ?>" placeholder="ঐচ্ছিক" style="width:100%; padding:6px 8px; border:1px solid #cbd5e1; border-radius:4px;" oninput="onInputChanged(<?= $pId ?>)">
                </td>

                <!-- Status & Action -->
                <td class="no-print" style="text-align:center;">
                  <?php if ($hasData): ?>
                    <span style="display:inline-block; font-size:11px; color:#15803d; font-weight:600; margin-bottom:4px;">✓ সংরক্ষিত</span><br>
                    <button type="button" class="btn btn-sm" style="background:#fee2e2; color:#b91c1c; border:none; padding:3px 8px; border-radius:4px; font-size:11px; cursor:pointer;" onclick="deleteSingleSlot(<?= (int)$slot['id'] ?>)">🗑️ মুছুন</button>
                  <?php else: ?>
                    <span style="font-size:11px; color:#94a3b8;">— ফাঁকা —</span>
                  <?php endif; ?>
                </td>
              </tr>
            <?php endforeach; ?>
          <?php endif; ?>
        </tbody>
      </table>
    </div>

    <!-- Bulk Submit Toolbar -->
    <div class="no-print" style="display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:10px; background:#f8fafc; border:1px solid #e2e8f0; border-radius:8px; padding:12px 16px;">
      <div style="display:flex; gap:8px; align-items:center;">
        <button type="button" onclick="toggleSelectAll(true)" class="btn btn-secondary btn-sm">☑️ সব নির্বাচন</button>
        <button type="button" onclick="toggleSelectAll(false)" class="btn btn-secondary btn-sm">◻️ সব বাতিল</button>
        <span class="muted" style="font-size:12px;" id="selectedCountText">সব পিরিয়ড নির্বাচিত</span>
      </div>

      <div style="display:flex; gap:10px;">
        <button type="submit" name="act" value="delete_selected_slots" class="btn btn-danger" onclick="return confirm('সিলেক্টকৃত পিরিয়ডগুলোর রুটিন তথ্য মুছে ফেলতে চান?');" style="padding:8px 16px;">🗑️ সিলেক্টকৃতগুলো মুছুন</button>
        <button type="submit" name="act" value="save_bulk_slots" class="btn btn-primary" style="padding:8px 22px; font-size:14px; font-weight:bold;">💾 সিলেক্টকৃত স্লটসমূহ একসাথে সেভ করুন (Bulk Save)</button>
      </div>
    </div>
  </form>
</div>

<!-- Teachers datalist for auto-complete -->
<datalist id="teachersData">
  <?php foreach ($teachersList as $t): ?>
    <option value="<?= h($t['name_bn']) ?>" data-phone="<?= h($t['mobile']) ?>"><?= h($t['name_bn']) ?> (<?= h($t['mobile']) ?>)</option>
  <?php endforeach; ?>
</datalist>

<!-- Single Slot Delete Form (Hidden) -->
<form id="singleDeleteForm" method="post" action="routine.php" style="display:none;">
  <?= csrf_field() ?>
  <input type="hidden" name="act" value="delete_slot">
  <input type="hidden" name="id" id="delete_slot_id" value="0">
  <input type="hidden" name="class_name" value="<?= h($selectedClass) ?>">
  <input type="hidden" name="forik_no" value="<?= h($selectedForik) ?>">
</form>

<!-- Period Management Modal (class_routine_time) -->
<dialog id="periodManageModal" style="border:1px solid #ccc; border-radius:8px; padding:20px; max-width:650px; width:95%;">
  <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:12px;">
    <h3 style="margin:0;">⏰ ঘণ্টার সময়সূচী তালিকা (class_routine_time)</h3>
    <button type="button" onclick="document.getElementById('periodManageModal').close()" style="border:none; background:none; font-size:18px; cursor:pointer;">✕</button>
  </div>
  <p class="muted" style="margin-top:0;">মাদ্রাসার আদর্শ পিরিয়ড এবং শুরু-শেষের সময়সমূহ।</p>

  <div style="max-height:280px; overflow-y:auto; margin-bottom:16px;">
    <table class="table" style="font-size:13px;">
      <thead>
        <tr style="background:#f4f6f8;">
          <th>ক্রম (sl)</th>
          <th>ঘণ্টার নাম (routine_bell)</th>
          <th>শুরু (start)</th>
          <th>শেষ (end)</th>
          <th>অ্যাকশন</th>
        </tr>
      </thead>
      <tbody>
        <?php foreach ($periods as $p): ?>
          <tr>
            <td><strong><?= (int)$p['period_no'] ?></strong></td>
            <td><strong><?= h($p['period_name']) ?></strong></td>
            <td><?= h(format_12h((string)$p['start_time'])) ?></td>
            <td><?= h(format_12h((string)$p['end_time'])) ?></td>
            <td>
              <button type="button" class="btn btn-sm btn-secondary" onclick="editPeriod(<?= (int)$p['id'] ?>, '<?= h($p['period_name']) ?>', '<?= h(substr((string)$p['start_time'], 0, 5)) ?>', '<?= h(substr((string)$p['end_time'], 0, 5)) ?>', <?= (int)$p['period_no'] ?>)">এডিট</button>
              <form method="post" action="routine.php" style="display:inline;" onsubmit="return confirm('এই ঘণ্টাটি মুছে ফেলতে চান?');">
                <?= csrf_field() ?>
                <input type="hidden" name="act" value="delete_period">
                <input type="hidden" name="period_id" value="<?= (int)$p['id'] ?>">
                <input type="hidden" name="class_name" value="<?= h($selectedClass) ?>">
                <input type="hidden" name="forik_no" value="<?= h($selectedForik) ?>">
                <button type="submit" class="btn btn-sm btn-danger" style="padding:2px 6px;">✕</button>
              </form>
            </td>
          </tr>
        <?php endforeach; ?>
      </tbody>
    </table>
  </div>

  <form method="post" action="routine.php" style="background:#f9fafb; padding:12px; border-radius:6px; border:1px solid #e5e7eb;">
    <?= csrf_field() ?>
    <input type="hidden" name="act" value="save_period">
    <input type="hidden" name="period_id" id="edit_period_id" value="0">
    <input type="hidden" name="class_name" value="<?= h($selectedClass) ?>">
    <input type="hidden" name="forik_no" value="<?= h($selectedForik) ?>">

    <h4 id="period_form_title" style="margin:0 0 10px 0; font-size:14px;">+ নতুন ঘণ্টা যোগ / এডিট</h4>
    <div style="display:flex; gap:10px; flex-wrap:wrap; margin-bottom:10px;">
      <div style="flex:1; min-width:80px;">
        <label>ক্রম (sl):</label>
        <input type="number" name="sl" id="edit_period_sl" value="<?= count($periods) + 1 ?>" style="width:100%;" required>
      </div>
      <div style="flex:2; min-width:140px;">
        <label>ঘণ্টার নাম (routine_bell):</label>
        <input type="text" name="routine_bell" id="edit_period_bell" placeholder="যেমন: ১১তম ঘণ্টা" style="width:100%;" required>
      </div>
      <div style="flex:1; min-width:100px;">
        <label>শুরু (start):</label>
        <input type="time" name="routine_time_start" id="edit_period_start" style="width:100%;" required>
      </div>
      <div style="flex:1; min-width:100px;">
        <label>শেষ (end):</label>
        <input type="time" name="routine_time_end" id="edit_period_end" style="width:100%;" required>
      </div>
    </div>
    <div style="display:flex; justify-content:flex-end; gap:8px;">
      <button type="button" onclick="resetPeriodForm()" class="btn btn-secondary btn-sm">নতুন ফর্ম</button>
      <button type="submit" class="btn btn-primary btn-sm">সংরক্ষণ করুন</button>
    </div>
  </form>
</dialog>

<script>
// Teachers Phone Lookup Map
const teachersPhoneMap = {
  <?php foreach ($teachersList as $t): ?>
    "<?= addslashes((string)$t['name_bn']) ?>": "<?= addslashes((string)$t['mobile']) ?>",
  <?php endforeach; ?>
};

function onTeacherSelected(periodId, name) {
  onInputChanged(periodId);
  const phoneInput = document.getElementById('phone_' + periodId);
  if (phoneInput && teachersPhoneMap[name]) {
    phoneInput.value = teachersPhoneMap[name];
  }
}

function onInputChanged(periodId) {
  const chk = document.getElementById('chk_' + periodId);
  if (chk && !chk.checked) {
    chk.checked = true;
    updateSelectedCount();
  }
}

function toggleSelectAll(checked) {
  const master = document.getElementById('masterCheckbox');
  if (master) master.checked = checked;
  const boxes = document.querySelectorAll('.period-check');
  boxes.forEach(b => b.checked = checked);
  updateSelectedCount();
}

function updateSelectedCount() {
  const boxes = document.querySelectorAll('.period-check:checked');
  const total = document.querySelectorAll('.period-check').length;
  const text = document.getElementById('selectedCountText');
  if (text) {
    text.innerText = boxes.length + ' / ' + total + ' টি পিরিয়ড নির্বাচিত';
  }
}

function deleteSingleSlot(slotId) {
  if (!confirm('এই ঘণ্টার রুটিন তথ্য নিশ্চিতভাবে মুছে ফেলতে চান?')) return;
  document.getElementById('delete_slot_id').value = slotId;
  document.getElementById('singleDeleteForm').submit();
}

function editPeriod(id, bell, start, end, sl) {
  document.getElementById('edit_period_id').value = id;
  document.getElementById('edit_period_bell').value = bell;
  document.getElementById('edit_period_start').value = start;
  document.getElementById('edit_period_end').value = end;
  document.getElementById('edit_period_sl').value = sl;
  document.getElementById('period_form_title').innerText = 'ঘণ্টা সম্পাদনা: ' + bell;
}

function resetPeriodForm() {
  document.getElementById('edit_period_id').value = '0';
  document.getElementById('edit_period_bell').value = '';
  document.getElementById('edit_period_start').value = '';
  document.getElementById('edit_period_end').value = '';
  document.getElementById('period_form_title').innerText = '+ নতুন ঘণ্টা যোগ';
}

updateSelectedCount();
</script>

<?php layout_footer(); ?>
