<?php
/**
 * admin/tambih_settings.php — তাম্বীহ সেটিংস (শুধু admin):
 *  * ঘটনার ধরন ও গৃহীত ব্যবস্থা যোগ/নিষ্ক্রিয়
 *  * ustaz → ক্লাস/সেকশন অ্যাসাইনমেন্ট
 *  * SMS গেটওয়ে কনফিগারেশন (app_settings)
 * প্রতিটি পরিবর্তন warning_audit_logs-এ লেখা হয় (warning_id=NULL)
 */
declare(strict_types=1);

require_once __DIR__ . '/_tambih_lib.php';
require_once __DIR__ . '/_layout.php';
$user = require_tambih_user();
require_tambih_admin($user);
$uid = (string)$user['id'];

if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $action = (string)($_POST['action'] ?? '');

    // ---- ধরন যোগ ----
    if ($action === 'cat_add') {
        $name = trim((string)($_POST['name_bn'] ?? ''));
        if ($name !== '' && mb_strlen($name) <= 150) {
            $st = db()->prepare('INSERT INTO warning_categories (name_bn, name_en, sort) VALUES (?,?,?)
                                  ON DUPLICATE KEY UPDATE is_active = 1');
            $en = trim((string)($_POST['name_en'] ?? ''));
            $sort = (int)($_POST['sort'] ?? 0);
            $st->bind_param('ssi', $name, $en, $sort);
            $st->execute();
            $st->close();
            tambih_audit(null, 'settings', 'ধরন যোগ: ' . $name);
            flash('ধরন যোগ হয়েছে ✓');
        } else {
            flash('ধরনের নাম দিন', 'err');
        }
        redirect('tambih_settings.php#cats');
    }
    if ($action === 'cat_toggle') {
        $id = (int)($_POST['id'] ?? 0);
        $st = db()->prepare('UPDATE warning_categories SET is_active = 1 - is_active WHERE id = ?');
        $st->bind_param('i', $id);
        $st->execute();
        $st->close();
        tambih_audit(null, 'settings', 'ধরন is_active টগল #' . $id);
        redirect('tambih_settings.php#cats');
    }

    // ---- ব্যবস্থা যোগ ----
    if ($action === 'act_add') {
        $name = trim((string)($_POST['name_bn'] ?? ''));
        if ($name !== '' && mb_strlen($name) <= 150) {
            $na = isset($_POST['needs_admin']) ? 1 : 0;
            $sort = (int)($_POST['sort'] ?? 0);
            $st = db()->prepare('INSERT INTO warning_actions (name_bn, needs_admin, sort) VALUES (?,?,?)
                                  ON DUPLICATE KEY UPDATE is_active = 1, needs_admin = VALUES(needs_admin)');
            $st->bind_param('sii', $name, $na, $sort);
            $st->execute();
            $st->close();
            tambih_audit(null, 'settings', 'ব্যবস্থা যোগ: ' . $name . ($na ? ' (admin অনুমোদন)' : ''));
            flash('ব্যবস্থা যোগ হয়েছে ✓');
        } else {
            flash('ব্যবস্থার নাম দিন', 'err');
        }
        redirect('tambih_settings.php#acts');
    }
    if ($action === 'act_toggle') {
        $id = (int)($_POST['id'] ?? 0);
        $st = db()->prepare('UPDATE warning_actions SET is_active = 1 - is_active WHERE id = ?');
        $st->bind_param('i', $id);
        $st->execute();
        $st->close();
        tambih_audit(null, 'settings', 'ব্যবস্থা is_active টগল #' . $id);
        redirect('tambih_settings.php#acts');
    }

    // ---- ustaz অ্যাসাইনমেন্ট ----
    if ($action === 'assign_add') {
        $tu = trim((string)($_POST['user_id'] ?? ''));
        $cid = (int)($_POST['class_id'] ?? 0);
        $sid = (int)($_POST['section_id'] ?? 0);
        $sidDb = $sid > 0 ? $sid : null;
        if ($tu !== '' && $cid > 0) {
            // user settlements নিন
            $chk = db()->prepare("SELECT id FROM users WHERE id = ? AND role = 'teacher' AND archived_at IS NULL");
            $chk->bind_param('s', $tu);
            $chk->execute();
            $okUser = $chk->get_result()->fetch_assoc() !== null;
            $chk->close();
            $clsOk = false;
            $cs = db()->prepare('SELECT id FROM classes WHERE id = ?');
            $cs->bind_param('i', $cid);
            $cs->execute();
            $clsOk = $cs->get_result()->fetch_assoc() !== null;
            $cs->close();
            if ($okUser && $clsOk) {
                $st = db()->prepare('INSERT INTO teacher_class_assignments (user_id, class_id, section_id, note)
                                      VALUES (?,?,?,?)
                                      ON DUPLICATE KEY UPDATE note = VALUES(note)');
                $note = trim((string)($_POST['note'] ?? ''));
                $st->bind_param('siis', $tu, $cid, $sidDb, $note);
                $st->execute();
                $st->close();
                tambih_audit(null, 'settings', 'অ্যাসাইনমেন্ট যোগ: user ' . $tu . ' → class ' . $cid . ($sidDb ? ' / sec ' . $sidDb : ''));
                flash('অ্যাসাইনমেন্ট যোগ/আপডেট হয়েছে ✓');
            } else {
                flash('ব্যবহারকারী বা ক্লাস পাওয়া যায়নি', 'err');
            }
        } else {
            flash('ustaz ও ক্লাস নির্বাচন করুন', 'err');
        }
        redirect('tambih_settings.php#assign');
    }
    if ($action === 'assign_del') {
        $aid = (int)($_POST['id'] ?? 0);
        $st = db()->prepare('DELETE FROM teacher_class_assignments WHERE id = ?');
        $st->bind_param('i', $aid);
        $st->execute();
        $st->close();
        tambih_audit(null, 'settings', 'অ্যাসাইনমেন্ট মুছে ফেলা #' . $aid);
        redirect('tambih_settings.php#assign');
    }

    // ---- SMS সেটিংস ----
    if ($action === 'sms_save') {
        settings_set('tambih_sms_enabled', isset($_POST['enabled']) ? '1' : '0');
        settings_set('tambih_sms_url', trim((string)($_POST['url'] ?? '')));
        settings_set('tambih_sms_key', trim((string)($_POST['key'] ?? '')));
        settings_set('tambih_sms_sender', trim((string)($_POST['sender'] ?? '')));
        settings_set('tambih_sms_template', trim((string)($_POST['template'] ?? '')));
        settings_set('tambih_wa_template', trim((string)($_POST['wa_template'] ?? '')));
        tambih_audit(null, 'settings', 'SMS সেটিংস আপডেট');
        flash('SMS সেটিংস সংরক্ষিত ✓');
        redirect('tambih_settings.php#sms');
    }
    redirect('tambih_settings.php');
}

// GET data
$cats = tambih_categories(false);
$acts = tambih_actions(false);
$teachers = [];
$r = db()->query("SELECT id, full_name, email FROM users WHERE role='teacher' AND archived_at IS NULL ORDER BY full_name");
while ($x = $r->fetch_assoc()) { $teachers[] = $x; }
$assignRows = [];
$ar = db()->query('SELECT a.*, u.full_name AS teacher_name, c.name AS class_name, sec.name AS sec_name
                    FROM teacher_class_assignments a
                    JOIN users u ON u.id = a.user_id
                    JOIN classes c ON c.id = a.class_id
                    LEFT JOIN sections sec ON sec.id = a.section_id
                    ORDER BY u.full_name, c.name');
while ($x = $ar->fetch_assoc()) { $assignRows[] = $x; }
$classes = [];
$cr = db()->query('SELECT id, name, display_name FROM classes WHERE is_active=1 ORDER BY sort, name');
while ($x = $cr->fetch_assoc()) { $classes[] = $x; }
$sectionsByClass = [];
$sr = db()->query('SELECT id, class_id, name FROM sections WHERE is_active=1 ORDER BY class_id, sort, name');
while ($x = $sr->fetch_assoc()) { $sectionsByClass[(int)$x['class_id']][] = $x; }

$smsCfg = [
    'enabled'  => settings_get('tambih_sms_enabled', '0'),
    'url'      => settings_get('tambih_sms_url', ''),
    'key'      => settings_get('tambih_sms_key', ''),
    'sender'   => settings_get('tambih_sms_sender', ''),
    'template' => settings_get('tambih_sms_template', ''),
];

layout_header('তাম্বীহ সেটিংস', $user);
?>

<div class="toolbar" style="margin-bottom:12px">
  <a class="btn ghost" href="tambih.php">← তাম্বীহ তালিকা</a>
</div>

<div class="editgrid">
  <fieldset id="cats"><legend>ঘটনার ধরন (<?= count($cats) ?>)</legend>
    <table>
      <thead><tr><th>নাম</th><th>EN</th><th>ক্রম</th><th>অবস্থা</th><th></th></tr></thead>
      <tbody>
      <?php foreach ($cats as $c): ?>
        <tr>
          <td><?= h((string)$c['name_bn']) ?></td>
          <td class="muted"><?= h((string)($c['name_en'] ?? '')) ?></td>
          <td><?= (int)$c['sort'] ?></td>
          <td><?= (int)$c['is_active'] === 1 ? '<span class="badge b-ok">সক্রিয়</span>' : '<span class="badge b-mut">নিষ্ক্রিয়</span>' ?></td>
          <td><form method="post" style="display:inline">
            <?= csrf_field() ?><input type="hidden" name="action" value="cat_toggle">
            <input type="hidden" name="id" value="<?= (int)$c['id'] ?>">
            <button class="ghost tiny" type="submit"><?= (int)$c['is_active'] === 1 ? 'নিষ্ক্রিয়' : 'সক্রিয়' ?></button>
          </form></td>
        </tr>
      <?php endforeach; ?>
      </tbody>
    </table>
    <form method="post" style="display:flex;gap:8px;margin-top:10px;flex-wrap:wrap">
      <?= csrf_field() ?><input type="hidden" name="action" value="cat_add">
      <input type="text" name="name_bn" placeholder="নতুন ঘটনার ধরন (বাংলা)" required style="flex:2;min-width:180px">
      <input type="text" name="name_en" placeholder="English (ঐচ্ছিক)" style="flex:1;min-width:140px">
      <input type="number" name="sort" placeholder="ক্রম" style="width:80px">
      <button type="submit">+ যোগ</button>
    </form>
  </fieldset>

  <fieldset id="acts"><legend>গৃহীত ব্যবস্থা (<?= count($acts) ?>)</legend>
    <table>
      <thead><tr><th>নাম</th><th>অ্যাডমিন অনুমোদন</th><th>ক্রম</th><th>অবস্থা</th><th></th></tr></thead>
      <tbody>
      <?php foreach ($acts as $a): ?>
        <tr>
          <td><?= h((string)$a['name_bn']) ?></td>
          <td><?= (int)$a['needs_admin'] === 1 ? '<span class="badge b-wait">লাগবে</span>' : '<span class="muted">না</span>' ?></td>
          <td><?= (int)$a['sort'] ?></td>
          <td><?= (int)$a['is_active'] === 1 ? '<span class="badge b-ok">সক্রিয়</span>' : '<span class="badge b-mut">নিষ্ক্রিয়</span>' ?></td>
          <td><form method="post" style="display:inline">
            <?= csrf_field() ?><input type="hidden" name="action" value="act_toggle">
            <input type="hidden" name="id" value="<?= (int)$a['id'] ?>">
            <button class="ghost tiny" type="submit"><?= (int)$a['is_active'] === 1 ? 'নিষ্ক্রিয়' : 'সক্রিয়' ?></button>
          </form></td>
        </tr>
      <?php endforeach; ?>
      </tbody>
    </table>
    <form method="post" style="display:flex;gap:8px;margin-top:10px;flex-wrap:wrap;align-items:center">
      <?= csrf_field() ?><input type="hidden" name="action" value="act_add">
      <input type="text" name="name_bn" placeholder="নতুন ব্যবস্থা (বাংলা)" required style="flex:2;min-width:180px">
      <input type="number" name="sort" placeholder="ক্রম" style="width:80px">
      <label style="display:flex;gap:4px;align-items:center;font-size:13px">
        <input type="checkbox" name="needs_admin" value="1" style="width:auto"> অ্যাডমিন অনুমোদন লাগবে</label>
      <button type="submit">+ যোগ</button>
    </form>
  </fieldset>

  <fieldset id="assign"><legend>ustaz অ্যাসাইনমেন্ট (<?= count($assignRows) ?>)</legend>
    <table>
      <thead><tr><th>ustaz</th><th>ক্লাস</th><th>সেকশন</th><th>নোট</th><th></th></tr></thead>
      <tbody>
      <?php foreach ($assignRows as $a): ?>
        <tr>
          <td><?= h((string)$a['teacher_name']) ?></td>
          <td><?= h((string)$a['class_name']) ?></td>
          <td><?= $a['section_id'] ? h((string)$a['sec_name']) : '<span class="muted">পুরো ক্লাস</span>' ?></td>
          <td class="muted"><?= h((string)($a['note'] ?? '')) ?></td>
          <td><form method="post" style="display:inline" onsubmit="return confirm('অ্যাসাইনমেন্ট মুছবেন?')">
            <?= csrf_field() ?><input type="hidden" name="action" value="assign_del">
            <input type="hidden" name="id" value="<?= (int)$a['id'] ?>">
            <button class="danger tiny" type="submit">মুছুন</button>
          </form></td>
        </tr>
      <?php endforeach; ?>
      <?php if (!$assignRows): ?><tr><td colspan="5" class="muted">কোনো অ্যাসাইনমেন্ট নেই — ustazরা কোনো তাম্বীহ দিতে পারবে না</td></tr><?php endif; ?>
      </tbody>
    </table>
    <form method="post" style="display:flex;gap:8px;margin-top:10px;flex-wrap:wrap;align-items:end">
      <?= csrf_field() ?><input type="hidden" name="action" value="assign_add">
      <label style="flex:2;min-width:180px">ustaz
        <select name="user_id" required>
          <option value="">— নির্বাচন —</option>
          <?php foreach ($teachers as $t): ?>
            <option value="<?= h((string)$t['id']) ?>"><?= h((string)$t['full_name']) ?> (<?= h((string)$t['email']) ?>)</option>
          <?php endforeach; ?>
        </select></label>
      <label style="flex:1;min-width:140px">ক্লাস
        <select name="class_id" id="asg_cls" required>
          <option value="">—</option>
          <?php foreach ($classes as $c): ?>
            <option value="<?= (int)$c['id'] ?>"><?= h((string)($c['display_name'] ?: $c['name'])) ?></option>
          <?php endforeach; ?>
        </select></label>
      <label style="flex:1;min-width:120px">সেকশন (ঐচ্ছিক)
        <select name="section_id" id="asg_sec">
          <option value="">পুরো ক্লাস</option>
        </select></label>
      <label style="flex:2;min-width:160px">নোট
        <input type="text" name="note" placeholder="যেমন: হেফজ জামাত ১"></label>
      <button type="submit">+ অ্যাসাইন</button>
    </form>
  </fieldset>

  <fieldset id="sms"><legend>SMS গেটওয়ে</legend>
    <form method="post">
      <?= csrf_field() ?><input type="hidden" name="action" value="sms_save">
      <label style="display:flex;gap:8px;align-items:center">
        <input type="checkbox" name="enabled" value="1" style="width:auto"
               <?= $smsCfg['enabled'] === '1' ? 'checked' : '' ?>> SMS চালু</label>
      <label>Gateway URL <input type="url" name="url" value="<?= h($smsCfg['url']) ?>"
             placeholder="https://api.example.com/sms"></label>
      <label>API Key / Token <input type="text" name="key" value="<?= h($smsCfg['key']) ?>"
             placeholder="secret — publicly visible to admins only"></label>
      <label>Sender ID <input type="text" name="sender" value="<?= h($smsCfg['sender']) ?>"
             placeholder="SCHOOL"></label>
      <label>মেসেজ টেমপ্লেট (ভেরিয়েবল: {student_name} {class_name} {category} {action} {date})
        <textarea name="template" rows="4"><?= h($smsCfg['template']) ?></textarea></label>
      <label>WhatsApp টেমপ্লেট (খালি রাখলে SMS টেমপ্লেট-ই ব্যবহার হবে)
        <textarea name="wa_template" rows="4"><?= h(settings_get('tambih_wa_template', '')) ?></textarea></label>
      <p class="hint">SMS পে-লোড JSON: {api_key, senderid, message, number} — গেটওয়ে-ভেদে venue সামঞ্জস্য করতে হতে পারে; WhatsApp-এর জন্য কোনো API লাগে না (wa.me লিংক)।</p>
      <button type="submit">💾 সংরক্ষণ</button>
    </form>
  </fieldset>
</div>

<script>
(function(){
  var cls=document.getElementById('asg_cls'),sec=document.getElementById('asg_sec');
  var data=<?= json_encode($sectionsByClass, JSON_UNESCAPED_UNICODE) ?>;
  function fill(){
    var cid=cls.value;
    sec.innerHTML='<option value="">পুরো ক্লাস</option>';
    (data[cid]||[]).forEach(function(s){
      var o=document.createElement('option');o.value=s.id;o.textContent=s.name;sec.appendChild(o);
    });
  }
  cls.addEventListener('change',fill);fill();
})();
</script>
<?php layout_footer(); ?>
