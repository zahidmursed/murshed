<?php
/**
 * admin/chat_files.php — চ্যাট-ফাইলের ডিস্ক-হিসাব (V3-এর T-১৭: "কোটা/ডিস্ক-ভরাট
 * অ্যাডমিনে দেখায়") + F১১-এর ম্যানুয়াল/অটো-পার্জের দরজা।
 *
 * শুধু **admin**। কোনো বার্তার কনটেন্ট এখানে আসে না (N-১৩) — শুধু মেটাডেটা:
 * কে কত ফাইল/বাইট ধরে আছে, কয়টি আধা-আপলোদ, কয়টির বার্তা আর নেই।
 *
 *   POST (CSRF): act=purge_files → অর্বান (বার্তা-নেই/ব্যর্থ/মোছা) + ২৪ঘণ্টা
 *   পুরোনো `uploading` কপি ডিস্ক থেকে মুছে যায়।
 */
require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/../api/_file_lib.php';

$user = require_admin_panel();

if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $act = (string)($_POST['act'] ?? '');
    if ($act === 'purge_files') {
        $orphans = file_purge_orphans(5);      // ৫ মিনিটের গ্রেস (রিট্রাই-সুযোগ)
        $stale = file_purge_stale();
        flash($orphans + $stale === 0
            ? 'মোছার মতো ফাইল-কপি পাওয়া যায়নি (সাম্প্রতিক সব রাখা হয়েছে)'
            : "✓ $orphans টি অর্বান + $stale টি আধা-আপলোদ ফাইল-কপি মোছা হয়েছে", 'err');
    } elseif ($act === 'mark_missing') {
        // "রো আছে, ডিস্কে ফাইল নেই" → failed চিহ্ন (বার্তা/অডিট রাখা হয়)
        $n = file_mark_missing_failed();
        flash($n === 0 ? 'ভাঙা ফাইলের সারি পাওয়া যায়নি'
                       : "✓ $n টি সারি 'failed' করা হয়েছে — অ্যাপ আর সেগুলো ডাউনলোড করতে যাবে না", 'err');
    } else {
        flash('অজানা অ্যাকশন', 'err');
    }
    redirect('chat_files.php');
}

$s = file_disk_stats();
$states = ['uploading' => 'আপলোদ হচ্ছে', 'ready' => 'প্রস্তুত',
           'failed' => 'ব্যর্থ', 'deleted' => 'মোছা'];

// প্রতি-ইউজার কোটা-ব্যবহার (ফোনে ৫০০MB সীমা — FILE_QUOTA_BYTES)
$quota = [];
$r = db()->query(
    'SELECT uploader_user_id AS uid, COUNT(*) n, COALESCE(SUM(size_bytes),0) b
       FROM attachments WHERE state IN (\'ready\',\'uploading\')
      GROUP BY uploader_user_id ORDER BY b DESC LIMIT 20');
foreach ($r as $row) {
    $quota[(string)$row['uid']] = ['n' => (int)$row['n'], 'b' => (int)$row['b']];
}

// সাম্প্রতিক ফাইল — কোনটির বার্তা এখনো আছে কি না সেটিই মূল তথ্য
$recent = db()->query(
    'SELECT a.id, a.file_name, a.kind, a.state, a.size_bytes, a.created_at, a.uploader_user_id,
            u.email, u.full_name,
            (SELECT COUNT(*) FROM messages m
              WHERE m.attachment_id = a.id AND m.deleted_at IS NULL) AS live_msgs
       FROM attachments a JOIN users u ON u.id = a.uploader_user_id
      ORDER BY a.created_at DESC LIMIT 30');

layout_header('চ্যাট ফাইল · Jamiatussunnah Apps', $user);
?>
<h1>চ্যাট ফাইল — ডিস্ক ও কোটা</h1>
<p class="sub">অ্যাপের 📎 ফাইল ট্রান্সফার (P৭) সার্ভারে `uploads/attachments/`-এ থাকে।
এই পাতা শুধু **হিসাব** দেখায় — বার্তার কনটেন্ট নয় (N-১৩), আর ফাইল সরাসরি
URL-দিয়ে খোলা যায় না (`uploads/` ব্লকড; নামানো হয় `api/file_get.php` দিয়ে
সদস্যপদ-যাচাইসহ)।</p>

<div class="cards" style="display:flex;gap:12px;flex-wrap:wrap;margin:14px 0">
  <div class="card" style="min-width:180px">
    <div class="k">মোট ডেটা</div>
    <div class="v"><?= h(human_size($s['total_bytes'])) ?></div>
    <div class="s"><?= count($quota) ?> জনের আপলোদ</div>
  </div>
  <?php foreach ($states as $st => $label): $v = $s['by_state'][$st] ?? ['n' => 0, 'b' => 0]; ?>
    <div class="card" style="min-width:150px">
      <div class="k"><?= h($label) ?> (<?= h($st) ?>)</div>
      <div class="v"><?= h((string)$v['n']) ?></div>
      <div class="s"><?= h(human_size($v['b'])) ?></div>
    </div>
  <?php endforeach; ?>
</div>

<div class="warnbox" style="margin:10px 0;padding:10px 12px;border-left:4px solid #c9770a">
  <b>অর্বান:</b> <?= h((string)$s['orphans']) ?> টি ফাইল — এদের কোনো **জীবিত বার্তা নেই**
  (বার্তা মোছা হয়েছে বা `file_send` হয়নি)।
  <b>আধা-আপলোদ:</b> <?= h((string)$s['stale']) ?> টি <?= (int)FILE_STALE_HOURS ?> ঘণ্টার বেশি
  `uploading` অবস্থায় আটকে আছে।
  নতুন আপলোদের সঙ্গে সঙ্গেই এগুলো স্বয়ংক্রিয়ভাবে মোছে (`file_init.php`);
  এখনই পরিষ্কার করতে নিচের বোতাম।
</div>

<?php $miss = $s['missing_blob']; if ($miss): ?>
<div class="warnbox" style="margin:10px 0;padding:10px 12px;border-left:4px solid #b3261e">
  <b>ভাঙা ফাইল:</b> <?= h((string)count($miss)) ?> টি `ready` সারির **ডিস্ক-কপি খুঁজে পাওয়া যায়নি**
  (`uploads/attachments/…`-এ blob নেই) — ফোনে এদের বাবল ট্যাপ করলে ডাউনলোড ব্যর্থ হবে।
  কারণ সাধারণত ডির হাতে মোছা / `uploads/` সরানো / ডিস্ক বদলানো।
  প্রতিকার: নিচের বোতাম চেপে এগুলো `failed` চিহ্নিত করুন (বার্তা ও অডিট থাকবে,
  অ্যাপ ডাউনলোডের চেষ্টা করবে না) — অথবা ব্যাকআপ থেকে ফাইলগুলো ফিরিয়ে দিন।
</div>
<?php endif; ?>

<form method="post" style="margin:6px 0 18px">
  <?= csrf_field() ?>
  <button class="btn" name="act" value="purge_files"
    onclick="return confirm('বার্তা-নেই/ব্যর্থ/আধা-আপলোদ ফাইলের ডিস্ক-কপি মুছে যাবে। চালিয়ে যাওয়া?')">
    🧹 ডিস্ক পরিস্কার (অর্বান + আধা-আপলোদ)
  </button>
  <?php if (!empty($s['missing_blob'])): ?>
    <button class="btn" name="act" value="mark_missing"
      onclick="return confirm('<?= h((string)count($s['missing_blob'])) ?> টি সারি 'failed' হিসেবে চিহ্নিত হবে (ফাইল মোছা হবে না)?')">
      ⚠️ ভাঙা ফাইল চিহ্নিত করুন (<?= h((string)count($s['missing_blob'])) ?>)
    </button>
  <?php endif; ?>
  <a class="btn ghost" href="messages.php">বার্তা লগে ফিরে যান</a>
</form>

<h2>প্রতি-ইউজার ব্যবহার (সীমা <?= h(human_size($s['quota_bytes'])) ?>)</h2>
<table>
  <thead><tr><th>ইউজার</th><th>ফাইল</th><th>আয়তন</th><th>কোটা</th></tr></thead>
  <tbody>
  <?php if (!$s['top']): ?>
    <tr><td colspan="4">এখনো কোনো চ্যাট-ফাইল আপলোদ হয়নি।</td></tr>
  <?php endif; ?>
  <?php foreach ($s['top'] as $t):
      $q = $quota[$t['uid']] ?? ['n' => 0, 'b' => 0]; ?>
    <tr>
      <td><?= h($t['name'] !== '' ? $t['name'] : $t['email']) ?>
          <div class="sub"><?= h($t['email']) ?></div></td>
      <td><?= h((string)$q['n']) ?> (মোট <?= h((string)$t['n']) ?>)</td>
      <td><?= h(human_size($q['b'])) ?></td>
      <td><?= h(pct($q['b'], $s['quota_bytes'])) ?></td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>

<h2>সাম্প্রতিক ফাইল (৩০টি)</h2>
<table>
  <thead><tr>
    <th>নাম</th><th>কিন্ড</th><th>আয়তন</th><th>অবস্থা</th><th>বার্তা আছে?</th>
    <th>আপলোডার</th><th>সময়</th>
  </tr></thead>
  <tbody>
  <?php
  $any = false;
  while ($row = $recent->fetch_assoc()) { $any = true; ?>
    <tr>
      <td><?= h(mb_strimwidth((string)$row['file_name'], 0, 46, '…')) ?></td>
      <td><?= h((string)$row['kind']) ?></td>
      <td><?= h(human_size((int)$row['size_bytes'])) ?></td>
      <td><?= h((string)$row['state']) ?>
          <?= in_array((string)$row['id'], $s['missing_blob'], true) ? '<b style="color:#b3261e"> (ডিস্কে নেই)</b>' : '' ?></td>
      <td><?= ((int)$row['live_msgs'] > 0 ? '✓ ' . (int)$row['live_msgs'] : '— না (পার্জ-যোগ্য)') ?></td>
      <td><?= h((string)$row['email']) ?></td>
      <td><?= dt($row['created_at']) ?></td>
    </tr>
  <?php } ?>
  <?php if (!$any): ?><tr><td colspan="7">কোনো ফাইল নেই।</td></tr><?php endif; ?>
  </tbody>
</table>
<?php layout_footer(); ?>
