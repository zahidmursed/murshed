<?php
/**
 * admin/teachers.php — শিক্ষক-তালিকা (নাম, ছবি, ডকুমেন্ট)।
 *
 * * ছবি/ডকুমেন্ট অ্যাপ থেকে সিঙ্ক হয়ে আসে (`push_teacher.php`,
 *   `push_teacher_doc.php`); এখানে দেখা ও হিসাব।
 * * **ক্লাস → ফরিক অনুযায়ী গ্রুপ করা** — শ্রেণির ভেতরে কে কোন ফরিকের
 *   দায়িত্বে এক নজরে বোঝা যায় (`group=0` দিলে সাধারণ তালিকা)।
 * * থাম্বনেইলে ক্লিক করলে **বড় প্রিভিউ** (লাইটবক্স) খোলে।
 * * ফিল্টার মেনে **এক্সেল/CSV এক্সপোর্ট** (`teachers_export.php`)।
 *
 * সব ডাউনলোড লিংক DB-তে নিবন্ধিত পাথ ব্যবহার করে, তাই `uploads/`-এর বাইরে
 * যাওয়া অসম্ভব (path-traversal নিরাপদ)।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_teachers_query.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

$f      = teachers_filter($_GET);
$where  = $f['where'];
$per    = 60;
$page   = max(1, (int)($_GET['page'] ?? 1));
$group  = ((string)($_GET['group'] ?? '1')) !== '0'; // ডিফল্ট: গ্রুপ করা

$total   = teachers_count($where, $f['params'], $f['types']);
$rows    = teachers_fetch($where, $f['params'], $f['types'], $per, ($page - 1) * $per,
                         $f['sort'], $group);
$docRows = teachers_docs_map();
$docLabels = teacher_doc_labels();
$flat = !$group;   // সাধারণ ভিউ-তে ক্লাস/ফরিক কলাম থাকবে

// ক্লাস ও ফরিক-ড্রপডাউন
$classes = db()->query("SELECT DISTINCT class_name FROM teachers
                        WHERE class_name <> '' ORDER BY class_name")
    ->fetch_all(MYSQLI_ASSOC);
$foriks = db()->query("SELECT DISTINCT forik FROM teachers
                       WHERE forik IS NOT NULL AND forik <> ''
                       ORDER BY CAST(forik AS UNSIGNED), forik")
    ->fetch_all(MYSQLI_ASSOC);

// ক্লাসভিত্তিক অগ্রগতি ("কে বাকি" প্যানেলের জন্য)
$progress = teachers_class_progress();

/** বর্তমান ফিল্টার ধরে রেখে নতুন ফিল্টার যোগ করে লিংক বানায় (সংখ্যায় ক্লিক)। */
$sumLink = function (array $over) use ($f, $group): string {
    $q = array_merge([
        'q' => $f['q'], 'class' => $f['class'], 'forik' => $f['forik'],
        'photos' => $f['photos'], 'sort' => $f['sort'],
        'group' => $group ? '' : '0',
    ], $over);
    $q = array_filter($q, fn($v) => $v !== '' && $v !== null);
    return 'teachers.php' . ($q ? '?' . http_build_query($q) : '');
};

// সামগ্রিক হিসাব (ফিল্টার-নিরপেক্ষ — উপরের সারাংশের জন্য)
$sum = db()->query("SELECT COUNT(*) AS total,
        SUM(photo_path IS NOT NULL AND photo_path <> '') AS with_photo,
        COUNT(DISTINCT class_name) AS classes
    FROM teachers")->fetch_assoc();
$withDocs = (int)(db()->query("SELECT COUNT(*) AS c FROM teachers t
    WHERE EXISTS (SELECT 1 FROM teacher_docs d
                  WHERE d.class_name = t.class_name AND d.forik = t.forik
                    AND d.storage_path IS NOT NULL AND d.storage_path <> '')")
    ->fetch_assoc()['c'] ?? 0);

/** বর্তমান ফিল্টার ধরে রাখা লিংক-কোয়েরি (এক্সপোর্ট/পেজিং-এর জন্য) */
$keepQs = function (array $extra = []) use ($f, $group): string {
    $q = array_merge([
        'q' => $f['q'], 'class' => $f['class'], 'forik' => $f['forik'],
        'photos' => $f['photos'], 'sort' => $f['sort'],
        'group' => $group ? '' : '0',
    ], $extra);
    $q = array_filter($q, fn($v) => $v !== '' && $v !== null);
    return $q ? '?' . http_build_query($q) : '';
};

layout_header('শিক্ষক তালিকা', $user);
?>
<form method="get" class="filters">
  <input type="text" name="q" value="<?= h($f['q']) ?>" placeholder="নাম/ক্লাস/বিভাগ/পদবি/UID/মোবাইল">
  <select name="class" onchange="this.form.submit()">
    <option value="">সব ক্লাস</option>
    <?php foreach ($classes as $c): $cn = (string)$c['class_name']; ?>
      <option value="<?= h($cn) ?>"<?= $cn === $f['class'] ? ' selected' : '' ?>><?= h($cn) ?></option>
    <?php endforeach; ?>
  </select>
  <select name="forik" onchange="this.form.submit()">
    <option value="">সব ফরিক</option>
    <option value="none"<?= $f['forik'] === 'none' ? ' selected' : '' ?>>পুরো ক্লাস</option>
    <?php foreach ($foriks as $fr): $fn = (string)$fr['forik']; ?>
      <option value="<?= h($fn) ?>"<?= $fn === $f['forik'] ? ' selected' : '' ?>>ফরিক <?= h($fn) ?></option>
    <?php endforeach; ?>
  </select>
  <select name="photos" onchange="this.form.submit()">
    <option value=""<?= $f['photos'] === '' ? ' selected' : '' ?>>সব</option>
    <option value="yes"<?= $f['photos'] === 'yes' ? ' selected' : '' ?>>ছবি আছে</option>
    <option value="no"<?= $f['photos'] === 'no' ? ' selected' : '' ?>>ছবি নেই</option>
    <option value="docs"<?= $f['photos'] === 'docs' ? ' selected' : '' ?>>ডকুমেন্ট আছে</option>
    <option value="nodocs"<?= $f['photos'] === 'nodocs' ? ' selected' : '' ?>>ডকুমেন্ট নেই</option>
  </select>
  <select name="sort" onchange="this.form.submit()" title="সাজানোর">
    <?php foreach (teachers_sort_options() as $k => [$lbl, $_o]): ?>
      <option value="<?= h($k) ?>"<?= $f['sort'] === $k ? ' selected' : '' ?>><?= h($lbl) ?></option>
    <?php endforeach; ?>
  </select>
  <select name="group" onchange="this.form.submit()">
    <option value="1"<?= $group ? ' selected' : '' ?>>ক্লাস/ফরিক অনুযায়ী গ্রুপ</option>
    <option value="0"<?= !$group ? ' selected' : '' ?>>সাধারণ তালিকা</option>
  </select>
  <button type="submit">ফিল্টার</button>
  <a class="btn" href="teacher_invite.php<?= h($keepQs()) ?>">🔗 ডকুমেন্ট আমন্ত্রণ</a>
  <a class="btn" href="teachers.php">রিসেট</a>
</form>

<div class="toolbar">
  <a class="btn" href="teachers_export.php<?= h($keepQs(['fmt' => 'xlsx'])) ?>">⬇ এক্সেল (.xlsx)</a>
  <a class="btn" href="teachers_export.php<?= h($keepQs(['fmt' => 'csv'])) ?>">⬇ CSV</a>
  <span class="muted" style="font-size:12px;">
    (বর্তমান ফিল্টার মেনে <b><?= (int)$total ?></b> জন রপ্তানি হবে)
  </span>
</div>

<?php
// ---- "কে বাকি" সারাংশ: প্রতিটি সংখ্যা ক্লিকযোগ্য ফিল্টার ----
$sumTotal = (int)($sum['total'] ?? 0);
$sumPhoto = (int)($sum['with_photo'] ?? 0);
$noPhoto  = max(0, $sumTotal - $sumPhoto);
$noDocs   = max(0, $sumTotal - $withDocs);
$noMobile = (int)(db()->query("SELECT COUNT(*) AS c FROM teachers
    WHERE mobile IS NULL OR mobile = ''")->fetch_assoc()['c'] ?? 0);
?>
<div class="statbar">
  <a class="stat" href="<?= h($sumLink(['photos' => ''])) ?>">
    <span class="stat-n"><?= $sumTotal ?></span><span class="stat-l">মোট শিক্ষক</span>
  </a>
  <a class="stat" href="<?= h($sumLink(['photos' => 'no', 'sort' => 'nophoto'])) ?>">
    <span class="stat-n"><?= $noPhoto ?></span><span class="stat-l">ছবি নেই</span>
  </a>
  <a class="stat" href="<?= h($sumLink(['photos' => 'yes'])) ?>">
    <span class="stat-n"><?= $sumPhoto ?></span><span class="stat-l">ছবি আছে</span>
  </a>
  <a class="stat" href="<?= h($sumLink(['photos' => 'nodocs', 'sort' => 'nodoc'])) ?>">
    <span class="stat-n"><?= $noDocs ?></span><span class="stat-l">ডকুমেন্ট নেই</span>
  </a>
  <a class="stat" href="<?= h($sumLink(['sort' => 'nomobile'])) ?>">
    <span class="stat-n"><?= $noMobile ?></span><span class="stat-l">মোবাইল নেই</span>
  </a>
  <span class="stat-note muted">
    তালিকা অ্যাপের শিক্ষক-তালিকা থেকে সিঙ্কে আসে — সংখ্যায় ক্লিক করলে
    ঐ অবস্থার তালিকা খুলবে।
  </span>
</div>

<?php if ($progress): ?>
<details class="tprog" <?= $f['class'] !== '' ? 'open' : '' ?>>
  <summary>ক্লাসভিত্তিক অগ্রগতি — কোথায় কাজ বাকি (<?= count($progress) ?> ক্লাস)</summary>
  <div class="tprog-grid">
    <?php foreach ($progress as $p):
        $pct  = $p['total'] ? (int)round($p['photo'] * 100 / $p['total']) : 0;
        $pctd = $p['total'] ? (int)round($p['docs']  * 100 / $p['total']) : 0;
    ?>
      <a class="tprog-item<?= $f['class'] === $p['c'] ? ' on' : '' ?>"
         href="<?= h($sumLink(['class' => $p['c'], 'photos' => '', 'forik' => ''])) ?>"
         title="<?= h($p['c']) ?> — ছবি <?= $p['photo'] ?>/<?= $p['total'] ?>, ডকুমেন্ট <?= $p['docs'] ?>/<?= $p['total'] ?>">
        <span class="tprog-n"><?= h($p['c']) ?></span>
        <span class="tprog-bars">
          <span class="tbar" style="width:<?= $pct ?>%"></span>
        </span>
        <span class="tprog-c muted">ছবি <?= $p['photo'] ?>/<?= $p['total'] ?></span>
        <span class="tprog-bars">
          <span class="tbar alt" style="width:<?= $pctd ?>%"></span>
        </span>
        <span class="tprog-c muted">ডক <?= $p['docs'] ?>/<?= $p['total'] ?></span>
      </a>
    <?php endforeach; ?>
  </div>
  <p class="muted" style="font-size:12px;">সবচেয়ে বেশি ছবি-বাকি ক্লাস আগে। ক্লাসে ক্লিক করলে ঐ ক্লাসের তালিকা খুলবে।</p>
</details>
<?php endif; ?>

<?php if (!$rows): ?>
  <p class="muted">
    এই ফিল্টারে কোনো শিক্ষক পাওয়া যায়নি। অ্যাপে <b>ক্লাউড সিঙ্ক</b> →
    "এখন সিঙ্ক করুন" চাপলে শিক্ষক-তালিকা (নাম, ক্লাস, ফরিক, মোবাইল) সার্ভারে
    এসে এখানে দেখা যাবে — ছবি থাকা বাধ্যতামূলক নয়।
  </p>
  <p><a class="btn" href="teachers.php">ফিল্টার রিসেট করুন</a></p>
<?php else: ?>
<?php
// ---- রেন্ডারিং ----
// গ্রুপ ভিউ: ক্লাস → ফরিক → শিক্ষক। ক্রম SQL-এ ঠিক এভাবেই, তাই এক পাসেই
// সব করা যায় (কোনো অতিরিক্ত কোয়েরি লাগে না)।
$i = 0;
$n = count($rows);
$clsNow   = null;
$forikNow = "\x00";   // প্রথম গ্রুপ-হেডার বসাতে অন্য কিছু দিই

while ($i < $n) {
    $t = $rows[$i];

    if ($group) {
        if ((string)$t['class_name'] !== $clsNow) {
            if ($clsNow !== null) echo '</tbody></table></section>';
            $clsNow = (string)$t['class_name'];
            $forikNow = "\x00";
            echo '<section class="gcard">';
            echo '<h2 class="gtitle">' . h($clsNow) . '</h2>';
        }
        if ((string)$t['forik'] !== $forikNow) {
            if ($forikNow !== "\x00") echo '</tbody></table>';
            $forikNow = (string)$t['forik'];
            $flabel = $forikNow === ''
                ? '<span class="pill loose">পুরো ক্লাস</span>'
                : '<span class="pill">ফরিক ' . h($forikNow) . '</span>';
            echo '<div class="gsub"><h3>' . $flabel . '</h3>'
               . '<table class="tdocs"><thead><tr>'
               . '<th>ছবি</th><th>নাম</th><th>মোবাইল</th><th>ডকুমেন্ট</th>'
               . '<th>ছবির সময়</th><th>তুলেছেন</th></tr></thead><tbody>';
        }
    } elseif ($i === 0) {
        echo '<table class="tdocs"><thead><tr><th>ছবি</th><th>নাম</th>'
           . '<th>ক্লাস</th><th>ফরিক</th><th>মোবাইল</th><th>ডকুমেন্ট</th>'
           . '<th>ছবির সময়</th><th>তুলেছেন</th></tr></thead><tbody>';
    }

    include __DIR__ . '/_teacher_row.php';
    $i++;
}
if ($group) {
    echo '</tbody></table></section>';
} else {
    echo '</tbody></table>';
}

// ---- পেজিং ----
$pages = (int)ceil($total / $per);
if ($pages > 1) {
    $prevOk = $page > 1;
    $nextOk = $page < $pages;
    echo '<p class="pager">';
    if ($prevOk) {
        echo '<a href="teachers.php' . h($keepQs(['page' => $page - 1])) . '">‹ আগের</a>';
    }
    $from = max(1, $page - 4);
    $to   = min($pages, $page + 4);
    if ($from > 1) echo '<span class="muted">…</span>';
    for ($p = $from; $p <= $to; $p++) {
        echo '<a' . ($p === $page ? ' class="on"' : '')
           . ' href="teachers.php' . h($keepQs(['page' => $p])) . '">' . $p . '</a>';
    }
    if ($to < $pages) echo '<span class="muted">…</span>';
    if ($nextOk) {
        echo '<a href="teachers.php' . h($keepQs(['page' => $page + 1])) . '">পরের ›</a>';
    }
    echo '<span class="muted" style="font-size:12px;">'
       . 'পাতা ' . $page . '/' . $pages . ' · এই পাতায় ' . count($rows) . ' জন'
       . '</span>';
    echo '</p>';
}
?>

<!-- বড় প্রিভিউ (লাইটবক্স) — কোনো বাইরের লাইব্রেরি ছাড়াই -->
<div id="tlightbox" class="lightbox" hidden>
  <div class="lb-box" role="dialog" aria-modal="true" aria-label="শিক্ষকের ছবি">
    <button type="button" class="lb-close" aria-label="বন্ধ করুন">×</button>
    <img class="lb-img" alt="">
    <div class="lb-info">
      <div class="lb-name"></div>
      <div class="lb-meta muted"></div>
      <div class="lb-docs"></div>
      <div class="lb-acts">
        <a class="btn lb-dl" href="#" target="_blank" rel="noopener">⬇ ছবি ডাউনলোড</a>
        <button type="button" class="btn lb-cls">বন্ধ</button>
      </div>
    </div>
  </div>
</div>

<script>
// থাম্বনেইলে ক্লিক → বড় প্রিভিউ
(function () {
  var box = document.getElementById('tlightbox');
  if (!box) return;
  var img = box.querySelector('.lb-img');
  var nm  = box.querySelector('.lb-name');
  var mt  = box.querySelector('.lb-meta');
  var dc  = box.querySelector('.lb-docs');
  var dl  = box.querySelector('.lb-dl');
  var DOC = { VOTER_ID: 'ভোটার আইডি', FORM: 'ফরম' };

  function open(btn) {
    img.src = btn.dataset.big || btn.dataset.src;
    nm.textContent = btn.dataset.name || '';
    var meta = [btn.dataset.class || '', btn.dataset.forik ? 'ফরিক ' + btn.dataset.forik : '',
                btn.dataset.mobile || ''];
    meta = meta.filter(function (x) { return x !== ''; });
    if (btn.dataset.at) meta.push('ছবি: ' + btn.dataset.at);
    if (btn.dataset.by) meta.push('তুলেছেন: ' + btn.dataset.by);
    mt.textContent = meta.join(' · ');
    var docs = (btn.dataset.docs || '').split(',').filter(function (x) { return x; });
    dc.innerHTML = docs.map(function (d) {
      return '<a class="dl" target="_blank" rel="noopener" href="teacher_doc.php?class_name='
        + encodeURIComponent(btn.dataset.class) + '&forik=' + encodeURIComponent(btn.dataset.forik)
        + '&doc_type=' + d + '&raw=1">' + (DOC[d] || d) + '</a>';
    }).join(' · ');
    dl.href = btn.dataset.big || btn.dataset.src;
    box.hidden = false;
    document.body.style.overflow = 'hidden';
  }
  function close() {
    box.hidden = true;
    document.body.style.overflow = '';
    img.src = '';
  }
  document.querySelectorAll('.js-preview').forEach(function (b) {
    b.addEventListener('click', function () { open(b); });
  });
  box.querySelector('.lb-close').addEventListener('click', close);
  box.querySelector('.lb-cls').addEventListener('click', close);
  box.addEventListener('click', function (e) { if (e.target === box) close(); });
  document.addEventListener('keydown', function (e) {
    if (e.key === 'Escape' && !box.hidden) close();
  });
})();
</script>

<?php
endif;
layout_footer();

