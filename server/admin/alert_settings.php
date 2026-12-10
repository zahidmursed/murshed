<?php
/**
 * admin/alert_settings.php — ড্যাশবোর্ড-অ্যালার্টের থ্রেশহোল্ড (admin-only)।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/_settings_lib.php';
$user = require_admin_panel();
settings_ensure();

$DEF = [
    'alert_sync_hours'     => ['সিঙ্ক না-হওয়ার সীমা', 'ঘণ্টা', 24, 1, 720,
        'এর বেশি সময় সিঙ্ক না হলে সতর্কতা'],
    'alert_backup_hours'   => ['ব্যাকআপ পুরোনো হওয়ার সীমা', 'ঘণ্টা', 168, 1, 8760,
        'এর বেশি পুরোনো ব্যাকআপ হলে সতর্কতা (৭ দিন = ১৬৮)'],
    'alert_unverified'     => ['অযাচাই ডকের সীমা', 'টি', 100, 0, 100000,
        'এর বেশি ডক যাচাই বাকি থাকলে সতর্কতা'],
    'alert_disk_pct'       => ['ডিস্ক খালি থাকার ন্যূনতম', '%', 10, 1, 90,
        'এর কম খালি থাকলে সতর্কতা'],
];

if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    if ((string)($_POST['act'] ?? '') === 'reset') {
        foreach (array_keys($DEF) as $k) { settings_delete($k); }
        flash('থ্রেশহোল্ড ডিফল্টে ফেরানো হয়েছে');
        redirect('alert_settings.php');
    }
    $changed = 0;
    foreach ($DEF as $key => [$label, $unit, $def, $min, $max]) {
        $v = (int)($_POST[$key] ?? $def);
        if ($v < $min) { $v = $min; }
        if ($v > $max) { $v = $max; }
        settings_set($key, (string)$v);
        $changed++;
    }
    flash('✓ ' . $changed . 'টি থ্রেশহোল্ড সংরক্ষিত হয়েছে');
    redirect('alert_settings.php');
}

function th_val(string $key, array $def): int
{
    return (int)settings_get($key, (string)$def[2]);
}

layout_header('অ্যালার্ট থ্রেশহোল্ড', $user);
?>
<style>
.as-wrap{display:grid;gap:10px;max-width:760px}
.as-row{display:grid;grid-template-columns:1fr 150px;gap:10px 16px;align-items:center;
  background:var(--card);border:1px solid var(--line);border-radius:12px;padding:11px 13px}
.as-row label{font-weight:700;font-size:13.5px}
.as-row .hint{grid-column:1/-1;color:var(--mut);font-size:12px;margin-top:-4px}
.as-row .in{display:flex;align-items:center;gap:6px}
.as-row input{width:92px;padding:7px 9px;border:1px solid var(--line);border-radius:8px;font:inherit}
.as-actions{display:flex;gap:8px;flex-wrap:wrap;margin-top:6px}
.as-note{background:#eef7f4;border:1px solid #cfe6df;border-radius:10px;padding:9px 11px;
  font-size:12.5px;color:#245c50;max-width:760px}
</style>

<p class="as-note">ড্যাশবোর্ডের অ্যালার্ট এই সীমাগুলো মানে। পরিবর্তন সঙ্গে সঙ্গে কার্যকর হবে
  (পরের রিফ্রেশ/পোলে)।</p>

<form method="post" class="as-wrap" style="margin-top:12px">
  <?= csrf_field() ?>
  <?php foreach ($DEF as $key => [$label, $unit, $def, $min, $max, $hint]):
      $v = th_val($key, [$label, $unit, $def, $min, $max, $hint]); ?>
    <div class="as-row">
      <label for="f-<?= h($key) ?>"><?= h($label) ?></label>
      <span class="in">
        <input id="f-<?= h($key) ?>" type="number" name="<?= h($key) ?>"
               value="<?= $v ?>" min="<?= $min ?>" max="<?= $max ?>" required>
        <span class="muted"><?= h($unit) ?></span>
      </span>
      <span class="hint"><?= h($hint) ?> · ডিফল্ট <?= $def ?></span>
    </div>
  <?php endforeach; ?>
  <div class="as-actions">
    <button class="btn" type="submit" name="act" value="save">💾 সংরক্ষণ</button>
    <button class="btn ghost" type="submit" name="act" value="reset"
      onclick="return confirm('সব থ্রেশহোল্ড ডিফল্টে ফিরবে। নিশ্চিত?')">↺ ডিফল্ট</button>
    <a class="btn ghost" href="index.php">← ড্যাশবোর্ড</a>
  </div>
</form>
<?php layout_footer(); ?>
