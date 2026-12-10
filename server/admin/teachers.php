<?php
/**
 * admin/teachers.php — শিক্ষক ও স্টাফ-তালিকা (ডেটা-মানসহ)।
 *
 * * অ্যাপ থেকে সিঙ্ক হওয়া নাম/ক্লাস/ফরিক/বিভাগ/পদবি/মোবাইল + ছবি/ডকুমেন্ট।
 * * **লাইভ ফিল্টার** (`fragment=rows`): সার্চ/সিলেক্ট বদলালেই পেজ রিলোড ছাড়া তালিকা।
 * * **ডেটা-মান** (📷 ছবি · 📄 ডক · 📱 মোবাইল) — কোনটা বাকি এক নজরে, চিপে ক্লিক করে ফিল্টার।
 * * **ফোন-তালিকা কপি** (বর্তমান ফিল্টারের সব নম্বর), CSV/Excel, প্রিন্ট, আমন্ত্রণ-লিংক।
 * * ক্লাস → ফরিক গ্রুপিং, ক্লাসভিত্তিক অগ্রগতি, লাইটবক্স প্রিভিউ।
 *
 * সব ডাউনলোড লিংক DB-র নিবন্ধিত পাথ ব্যবহার করে (path-traversal নিরাপদ)।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_teachers_query.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

$f       = teachers_filter($_GET);
$where   = $f['where'];
$perOk   = [20, 60, 120, 200];
$inPer   = (int)($_GET['per'] ?? 60);
$per     = in_array($inPer, $perOk, true) ? $inPer : 60;
$page    = max(1, (int)($_GET['page'] ?? 1));
$group   = ((string)($_GET['group'] ?? '1')) !== '0';

$total   = teachers_count($where, $f['params'], $f['types']);
$gTotals = teachers_group_counts($where, $f['params'], $f['types']);
$pages   = max(1, (int)ceil($total / $per));
$page    = min($page, $pages);
$rows    = teachers_fetch($where, $f['params'], $f['types'], $per, ($page - 1) * $per,
                          $f['sort'], $group);
$docRows   = teachers_docs_map();
$docLabels = teacher_doc_labels();

// ---- ড্রপডাউন-তালিকা ------------------------------------------------------
$classes = db()->query("SELECT DISTINCT class_name FROM teachers
                        WHERE class_name <> '' ORDER BY " . sql_class_order('class_name'))
    ->fetch_all(MYSQLI_ASSOC);
$foriks  = db()->query("SELECT DISTINCT forik FROM teachers
                        WHERE forik IS NOT NULL AND forik <> ''
                        ORDER BY CAST(forik AS UNSIGNED), forik")->fetch_all(MYSQLI_ASSOC);
$depts   = db()->query("SELECT department, COUNT(*) n FROM teachers
                        WHERE department <> '' GROUP BY department ORDER BY n DESC")
    ->fetch_all(MYSQLI_ASSOC);

// ---- সামগ্রিক ডেটা-মান -----------------------------------------------------
$sum = db()->query("SELECT COUNT(*) total,
        SUM(photo_path IS NOT NULL AND photo_path <> '') photo,
        SUM(mobile IS NOT NULL AND mobile <> '') mobile,
        COUNT(DISTINCT NULLIF(class_name, '')) classes
    FROM teachers")->fetch_assoc();
$sumTotal  = (int)($sum['total'] ?? 0);
$sumPhoto  = (int)($sum['photo'] ?? 0);
$sumMobile = (int)($sum['mobile'] ?? 0);
$sumClasses = (int)($sum['classes'] ?? 0);
$withDocs  = (int)(db()->query("SELECT COUNT(*) c FROM teachers t
    WHERE EXISTS (SELECT 1 FROM teacher_docs d
                  WHERE d.class_name = t.class_name AND d.forik = t.forik
                    AND d.storage_path IS NOT NULL AND d.storage_path <> '')")
    ->fetch_assoc()['c'] ?? 0);
$complete = (int)(db()->query("SELECT COUNT(*) c FROM teachers t
    WHERE t.photo_path IS NOT NULL AND t.photo_path <> ''
      AND t.mobile IS NOT NULL AND t.mobile <> ''
      AND EXISTS (SELECT 1 FROM teacher_docs d
                  WHERE d.class_name = t.class_name AND d.forik = t.forik
                    AND d.storage_path IS NOT NULL AND d.storage_path <> '')")
    ->fetch_assoc()['c'] ?? 0);
$noPhoto  = max(0, $sumTotal - $sumPhoto);
$noDocs   = max(0, $sumTotal - $withDocs);
$noMobile = max(0, $sumTotal - $sumMobile);
$pctPhoto = $sumTotal ? (int)round($sumPhoto * 100 / $sumTotal) : 0;
$pctDocs  = $sumTotal ? (int)round($withDocs * 100 / $sumTotal) : 0;
$pctMob   = $sumTotal ? (int)round($sumMobile * 100 / $sumTotal) : 0;

$progress = teachers_class_progress();

// ---- ফিল্টার-প্যারাম ও URL ------------------------------------------------
$params = function (array $over = []) use ($f, $group, $per): array {
    $p = array_merge([
        'q' => $f['q'], 'class' => $f['class'], 'forik' => $f['forik'],
        'dept' => $f['dept'], 'flag' => $f['flag'], 'photos' => $f['photos'],
        'sort' => $f['sort'], 'per' => $per !== 60 ? $per : '',
        'group' => $group ? '' : '0',
    ], $over);
    return array_filter($p, static function ($v) { return $v !== '' && $v !== null; });
};
$qs = function (array $over = []) use ($params): string {
    $p = $params($over);
    return 'teachers.php' . ($p ? '?' . http_build_query($p) : '');
};
$frag = function (array $over = []) use ($params): string {
    $p = $params($over);
    $p['fragment'] = 'rows';
    return 'teachers.php?' . http_build_query($p);
};
$export = function (string $fmt) use ($params): string {
    $p = $params();
    $p['fmt'] = $fmt;
    return 'teachers_export.php?' . http_build_query($p);
};
$invite = function () use ($params): string {
    $p = $params();
    return 'teacher_invite.php' . ($p ? '?' . http_build_query($p) : '');
};

/* ---------------------------------------------------------------- রেন্ডার ---- */
function teachers_render_results(array $rows, bool $group, array $docRows, array $docLabels,
                                 array $gTotals, int $page, int $pages, int $per, int $total,
                                 callable $qs, callable $frag): string
{
    $flat = !$group;
    $start = ($page - 1) * $per + 1;
    $sl = $start;
    ob_start();
    if (!$rows) {
        echo '<div class="t-empty"><span class="big">🔍</span>'
           . '<b>এই ফিল্টারে কোনো শিক্ষক পাওয়া যায়নি</b>'
           . '<p>ফিল্টার বদলান, নয়তো অ্যাপে <b>ক্লাউড সিঙ্ক → এখন সিঙ্ক করুন</b> চাপুন।</p>'
           . '<a class="btn" href="teachers.php">ফিল্টার রিসেট</a></div>';
        return (string)ob_get_clean();
    }

    $deptCount = $gTotals['dept'] ?? [];
    $clsCount = $gTotals['cls'] ?? [];

    $i = 0;
    $n = count($rows);
    $deptNow = null;
    $clsNow = null;
    $forikNow = "\x00";
    $tableOpen = false;

    while ($i < $n) {
        $t = $rows[$i];
        if ($group) {
            $dept = (string)($t['department'] ?? '');
            $cls  = (string)$t['class_name'];
            if ($dept !== $deptNow) {
                if ($tableOpen) { echo '</tbody></table>'; $tableOpen = false; }
                if ($deptNow !== null) { echo '</div></section>'; }
                $deptNow = $dept;
                $clsNow = null;
                $forikNow = "\x00";
                echo '<section class="gcard"><h2 class="gtitle"><span>'
                   . h($dept !== '' ? $dept : 'বিভাগ নেই') . '</span><small>'
                   . (int)($deptCount[$dept] ?? 0) . ' জন</small></h2><div class="gsub">';
            }
            if ($cls !== $clsNow) {
                if ($tableOpen) { echo '</tbody></table>'; $tableOpen = false; }
                $clsNow = $cls;
                $forikNow = "\x00";
                echo '<h3 class="gcls"><span>' . h($cls) . '</span><small>'
                   . (int)($clsCount[$dept . "\x1f" . $cls] ?? 0) . ' জন</small></h3>';
            }
            if ((string)$t['forik'] !== $forikNow) {
                if ($tableOpen) { echo '</tbody></table>'; $tableOpen = false; }
                $forikNow = (string)$t['forik'];
                $flabel = $forikNow === ''
                    ? '<span class="pill loose">পুরো জামাত</span>'
                    : '<span class="pill">ফরিক ' . h($forikNow) . '</span>';
                echo '<h4 class="gforik">' . $flabel . '</h4>'
                   . '<table class="tdocs t-table"><thead><tr>'
                   . '<th class="sl">এসএল</th><th>ছবি</th><th>নাম</th><th>মোবাইল</th>'
                   . '<th>ডকুমেন্ট</th><th>ছবির সময়</th><th>তুলেছেন</th></tr></thead><tbody>';
                $tableOpen = true;
            }
        } elseif ($i === 0) {
            echo '<table class="tdocs t-table"><thead><tr>'
               . '<th class="sl">এসএল</th><th>ছবি</th><th>নাম</th><th>বিভাগ</th>'
               . '<th>জামাত</th><th>ফরিক</th><th>মোবাইল</th><th>ডকুমেন্ট</th>'
               . '<th>ছবির সময়</th><th>তুলেছেন</th></tr></thead><tbody>';
            $tableOpen = true;
        }
        include __DIR__ . '/_teacher_row.php';
        $sl++;
        $i++;
    }
    if ($tableOpen) { echo '</tbody></table>'; }
    if ($group) { echo '</div></section>'; }

    if ($pages > 1) {
        echo '<div class="t-pager pager">';
        if ($page > 1) {
            echo '<a href="' . h($qs(['page' => $page - 1])) . '" data-frag="'
               . h($frag(['page' => $page - 1])) . '">‹ আগের</a>';
        }
        $from = max(1, $page - 4);
        $to = min($pages, $page + 4);
        if ($from > 1) { echo '<span class="muted">…</span>'; }
        for ($p = $from; $p <= $to; $p++) {
            echo '<a' . ($p === $page ? ' class="on" aria-current="page"' : '')
               . ' href="' . h($qs(['page' => $p])) . '" data-frag="' . h($frag(['page' => $p])) . '">'
               . $p . '</a>';
        }
        if ($to < $pages) { echo '<span class="muted">…</span>'; }
        if ($page < $pages) {
            echo '<a href="' . h($qs(['page' => $page + 1])) . '" data-frag="'
               . h($frag(['page' => $page + 1])) . '">পরের ›</a>';
        }
        echo '<span class="muted" style="font-size:12px">পাতা ' . $page . '/' . $pages
           . ' · এই পাতায় ' . count($rows) . ' জন</span></div>';
    }
    return (string)ob_get_clean();
}

/* --------------------------------------------------------- ফ্র্যাগমেন্ট ---- */
if ((string)($_GET['fragment'] ?? '') === 'rows') {
    header('Content-Type: text/html; charset=utf-8');
    header('Cache-Control: no-store');
    header('X-Robots-Tag: noindex');
    echo teachers_render_results($rows, $group, $docRows, $docLabels, $gTotals, $page, $pages, $per, $total, $qs, $frag);
    echo '<!--META:' . json_encode(['total' => $total, 'page' => $page, 'pages' => $pages,
        'shown' => count($rows)], JSON_UNESCAPED_UNICODE) . '-->';
    exit;
}

if ((string)($_GET['fragment'] ?? '') === 'phones') {
    $all = teachers_fetch($where, $f['params'], $f['types'], null, 0, $f['sort'], false);
    $phones = [];
    foreach ($all as $r) {
        $d = preg_replace('/\D+/', '', (string)($r['mobile'] ?? '')) ?? '';
        if (strlen($d) >= 6 && !isset($phones[$d])) { $phones[$d] = true; }
    }
    header('Content-Type: text/plain; charset=utf-8');
    header('Cache-Control: no-store');
    header('X-Robots-Tag: noindex');
    echo implode("\n", array_keys($phones));
    exit;
}

layout_header('শিক্ষক তালিকা', $user);
?>
<style>
.t-hero{display:flex;flex-wrap:wrap;gap:12px 18px;align-items:center;justify-content:space-between;
  background:linear-gradient(135deg,#0e3b36 0%,#00695c 65%,#0f5a50 100%);color:#fff;
  border-radius:16px;padding:16px 18px;margin:2px 0 14px;box-shadow:0 12px 26px rgba(0,70,62,.18)}
.t-kicker{display:inline-flex;align-items:center;gap:6px;font-size:12px;background:rgba(255,255,255,.16);
  padding:3px 9px;border-radius:999px;margin:0 0 7px}
.t-hero p{margin:0;font-size:13px;line-height:1.65;color:#dcf1ed;max-width:640px}
.t-actions{display:flex;flex-wrap:wrap;gap:6px;align-items:center}
.t-actions .btn{background:rgba(255,255,255,.14);border-color:rgba(255,255,255,.28);color:#fff}
.t-actions .btn:hover{background:rgba(255,255,255,.24)}
.t-kpis{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:10px;margin:0 0 12px}
.t-kpi{display:block;position:relative;background:var(--card);border:1px solid var(--line);
  border-radius:13px;padding:10px 13px;text-decoration:none;color:inherit;overflow:hidden}
.t-kpi::before{content:"";position:absolute;left:0;top:0;bottom:0;width:3px;background:var(--teal)}
.t-kpi.warn::before{background:#ef9a00}.t-kpi.ok::before{background:#2e7d32}
.t-kpi .k{display:block;font-size:11.5px;color:var(--mut)}
.t-kpi b{display:block;font-size:22px;line-height:1.25}
.t-kpi small{display:block;font-size:11px;color:var(--mut)}
.t-kbar{display:block;height:6px;border-radius:9px;background:#e7efec;overflow:hidden;margin-top:5px}
.t-kbar i{display:block;height:100%;border-radius:9px;background:linear-gradient(90deg,#26a69a,#66bb6a)}
.t-kbar.warn i{background:linear-gradient(90deg,#f9a825,#ef6c00)}
.t-filterbar{position:sticky;top:6px;z-index:15;display:flex;flex-wrap:wrap;gap:7px;align-items:center;
  background:var(--card);border:1px solid var(--line);border-radius:13px;padding:9px 11px;
  margin:0 0 8px;box-shadow:0 4px 14px rgba(16,32,31,.05)}
.t-filterbar input[type=search]{flex:1 1 180px;min-width:130px}
.t-filterbar select{max-width:160px;padding:6px 7px;font-size:12.5px}
.t-filterbar .grow{flex:1}
.t-chips{display:flex;flex-wrap:wrap;gap:6px;align-items:center;margin:0 0 10px}
.t-chip{display:inline-flex;align-items:center;gap:5px;padding:4px 10px;border-radius:999px;
  border:1px solid var(--line);background:#fff;color:#33463f;font-size:12px;text-decoration:none}
.t-chip:hover{border-color:var(--teal)}
.t-chip.on{background:var(--teal);border-color:var(--teal);color:#fff;font-weight:700}
.t-chip b{font-weight:800}
.t-kbd{font-family:ui-monospace,Consolas,monospace;font-size:11px;background:#eef4f2;
  border:1px solid var(--line);border-bottom-width:2px;border-radius:5px;padding:0 4px}
.t-resbar{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;font-size:12.5px;
  color:var(--mut);margin:0 0 8px}
.t-resbar b{color:var(--ink)}
.t-resbar .spacer{flex:1}
.t-table thead th{background:#f2f7f5;font-size:12px}
section.gcard h2.gtitle{display:flex;align-items:center;justify-content:space-between;gap:8px}
section.gcard h2.gtitle small{font-weight:400;color:var(--mut);font-size:11.5px}
.t-table th.sl,.t-table td.sl{width:44px;text-align:right;color:var(--mut);
  font-variant-numeric:tabular-nums;font-size:12px;padding-right:6px}
.t-table td.sl{font-weight:700;color:#5b6b66}
h3.gcls{display:flex;align-items:center;gap:8px;margin:14px 0 4px;font-size:14px;
  border-bottom:1px dashed var(--line);padding:0 0 4px}
h3.gcls small{font-weight:400;color:var(--mut);font-size:11.5px}
h4.gforik{margin:9px 0 5px;font-size:12.5px}
section.gcard .gsub > h4.gforik:first-child{margin-top:2px}
.t-table tbody tr:hover{background:#f7fbfa}
.t-table td.nm{max-width:340px}
.tq{display:inline-flex;gap:4px;margin-top:3px;flex-wrap:wrap}
.tq .q{font-size:10.5px;padding:1px 6px;border-radius:999px;border:1px solid var(--line);color:var(--mut)}
.tq .q.on{background:#e7f5ec;color:#1b7f4b;border-color:#bfe3cd}
.tq .q.off{background:#fdf0ef;color:#b3261e;border-color:#f0c9c5}
.t-empty{background:var(--card);border:1px dashed var(--line);border-radius:14px;
  padding:34px 18px;text-align:center;color:var(--mut)}
.t-empty .big{display:block;font-size:30px;margin-bottom:4px}
.t-empty b{color:var(--ink)}
.t-empty p{font-size:13px;margin:6px 0 12px}
.t-toasts{position:fixed;right:16px;bottom:16px;z-index:80;display:grid;gap:8px;max-width:92vw}
.t-toast{background:#10312c;color:#eafff9;padding:10px 13px;border-radius:10px;font-size:13px;
  box-shadow:0 10px 28px rgba(0,0,0,.24);animation:tIn .2s ease}
.t-toast.err{background:#4a1613}
@keyframes tIn{from{transform:translateY(8px);opacity:0}}
#tResults{transition:opacity .15s}
#tResults.loading{opacity:.45;pointer-events:none}
@media (max-width:720px){
  .t-filterbar{position:static}
  .t-filterbar select{max-width:none;flex:1 1 120px}
  .t-kpi b{font-size:20px}
  .t-table td.nm{max-width:180px}
  .tq .q{font-size:10px}
  .gcard{overflow-x:auto}
  .t-table{min-width:560px}
}
@media print{
  .t-filterbar,.t-chips,.t-actions,.t-resbar,.t-pager,.t-hero,.t-kpis,
  .tprog,.lightbox,.t-toasts{display:none!important}
  .gcard{break-inside:avoid;border:0;overflow:visible}
  table.tdocs{font-size:11px}
  table.tdocs th,table.tdocs td{padding:4px 5px}
}
</style>

<section class="t-hero">
  <div>
    <p class="t-kicker">👨‍🏫 শিক্ষক ও স্টাফ · ডেটা-মান</p>
    <p>অ্যাপের সিঙ্ক থেকে আসা নাম, ক্লাস/ফরিক, বিভাগ-পদবি, মোবাইল আর ছবি/ডকুমেন্ট।
      লাইভ সার্চ, “কে বাকি” ফিল্টার, ফোন-তালিকা কপি — সব এক পাতায়।</p>
  </div>
  <div class="t-actions">
    <a class="btn" href="<?= h($invite()) ?>">🔗 ডকুমেন্ট আমন্ত্রণ</a>
    <a class="btn" href="<?= h($export('xlsx')) ?>">⬇ Excel</a>
    <a class="btn" href="<?= h($export('csv')) ?>">⬇ CSV</a>
    <button type="button" class="btn" id="tCopyPhones">📱 ফোন-তালিকা কপি</button>
    <button type="button" class="btn" id="tCopyLink">🔗 লিংক কপি</button>
    <button type="button" class="btn" id="tPrint">🖨 প্রিন্ট</button>
  </div>
</section>

<div class="t-kpis">
  <a class="t-kpi" href="<?= h($qs(['flag' => '', 'photos' => ''])) ?>">
    <span class="k">মোট শিক্ষক</span><b><?= $sumTotal ?></b>
    <small><?= $sumClasses ?> জামাত · <?= $noMobile ?> জনের মোবাইল নেই</small>
  </a>
  <a class="t-kpi <?= $pctPhoto < 80 ? 'warn' : 'ok' ?>" href="<?= h($qs(['flag' => 'nophoto'])) ?>">
    <span class="k">ছবি আছে</span><b><?= $pctPhoto ?>%</b>
    <small><?= $sumPhoto ?>/<?= $sumTotal ?> · বাকি <?= $noPhoto ?></small>
    <span class="t-kbar <?= $pctPhoto < 80 ? 'warn' : '' ?>"><i style="width:<?= $pctPhoto ?>%"></i></span>
  </a>
  <a class="t-kpi <?= $pctDocs < 80 ? 'warn' : 'ok' ?>" href="<?= h($qs(['flag' => 'nodoc'])) ?>">
    <span class="k">ডকুমেন্ট আছে</span><b><?= $pctDocs ?>%</b>
    <small><?= $withDocs ?>/<?= $sumTotal ?> · বাকি <?= $noDocs ?></small>
    <span class="t-kbar <?= $pctDocs < 80 ? 'warn' : '' ?>"><i style="width:<?= $pctDocs ?>%"></i></span>
  </a>
  <a class="t-kpi <?= $pctMob < 90 ? 'warn' : 'ok' ?>" href="<?= h($qs(['flag' => 'nomobile'])) ?>">
    <span class="k">মোবাইল আছে</span><b><?= $pctMob ?>%</b>
    <small><?= $sumMobile ?>/<?= $sumTotal ?> · বাকি <?= $noMobile ?></small>
    <span class="t-kbar <?= $pctMob < 90 ? 'warn' : '' ?>"><i style="width:<?= $pctMob ?>%"></i></span>
  </a>
  <a class="t-kpi ok" href="<?= h($qs(['flag' => 'complete'])) ?>">
    <span class="k">সম্পূর্ণ প্রোফাইল</span><b><?= $complete ?></b>
    <small>ছবি + ডক + মোবাইল · বাকি <?= max(0, $sumTotal - $complete) ?></small>
  </a>
</div>

<?php if ($progress): ?>
<details class="tprog" <?= $f['class'] !== '' ? 'open' : '' ?>>
  <summary>জামাতভিত্তিক অগ্রগতি — কোথায় কাজ বাকি (<?= count($progress) ?> জামাত)</summary>
  <div class="tprog-grid">
    <?php foreach ($progress as $p):
        $pct  = $p['total'] ? (int)round($p['photo'] * 100 / $p['total']) : 0;
        $pctd = $p['total'] ? (int)round($p['docs']  * 100 / $p['total']) : 0; ?>
      <a class="tprog-item<?= $f['class'] === $p['c'] ? ' on' : '' ?>"
         href="<?= h($qs(['class' => $p['c'], 'forik' => '', 'flag' => '', 'page' => ''])) ?>"
         title="<?= h($p['c']) ?> — ছবি <?= $p['photo'] ?>/<?= $p['total'] ?>, ডকুমেন্ট <?= $p['docs'] ?>/<?= $p['total'] ?>">
        <span class="tprog-n"><?= h($p['c']) ?></span>
        <span class="tprog-bars"><span class="tbar" style="width:<?= $pct ?>%"></span></span>
        <span class="tprog-c muted">ছবি <?= $p['photo'] ?>/<?= $p['total'] ?></span>
        <span class="tprog-bars"><span class="tbar alt" style="width:<?= $pctd ?>%"></span></span>
        <span class="tprog-c muted">ডক <?= $p['docs'] ?>/<?= $p['total'] ?></span>
      </a>
    <?php endforeach; ?>
  </div>
  <p class="muted" style="font-size:12px">সবচেয়ে বেশি ছবি-বাকি জামাত আগে। জামাতে ক্লিক করলে ঐ জামাতের তালিকা।</p>
</details>
<?php endif; ?>

<form method="get" class="t-filterbar" id="tFilter" role="search">
  <input type="hidden" name="flag" id="tFlag" value="<?= h($f['flag']) ?>">
  <input type="search" name="q" value="<?= h($f['q']) ?>" placeholder="🔍 নাম / UID / মোবাইল / পদবি"
         autocomplete="off" aria-label="শিক্ষক খুঁজুন">
  <select name="class" aria-label="জামাত">
    <option value="">সব জামাত</option>
    <option value="none"<?= $f['class'] === 'none' ? ' selected' : '' ?>>কেবল-বিভাগ (জামাত নেই)</option>
    <?php foreach ($classes as $c): $cn = (string)$c['class_name']; ?>
      <option value="<?= h($cn) ?>"<?= $cn === $f['class'] ? ' selected' : '' ?>><?= h($cn) ?></option>
    <?php endforeach; ?>
  </select>
  <select name="forik" aria-label="ফরিক">
    <option value="">সব ফরিক</option>
    <option value="none"<?= $f['forik'] === 'none' ? ' selected' : '' ?>>পুরো ক্লাস</option>
    <?php foreach ($foriks as $fr): $fn = (string)$fr['forik']; ?>
      <option value="<?= h($fn) ?>"<?= $fn === $f['forik'] ? ' selected' : '' ?>>ফরিক <?= h($fn) ?></option>
    <?php endforeach; ?>
  </select>
  <select name="dept" aria-label="বিভাগ">
    <option value="">সব বিভাগ</option>
    <?php foreach ($depts as $d): $dn = (string)$d['department']; ?>
      <option value="<?= h($dn) ?>"<?= $dn === $f['dept'] ? ' selected' : '' ?>>
        <?= h($dn) ?> (<?= (int)$d['n'] ?>)</option>
    <?php endforeach; ?>
  </select>
  <select name="sort" aria-label="সাজান">
    <?php foreach (teachers_sort_options() as $k => [$lbl, $_o]): ?>
      <option value="<?= h($k) ?>"<?= $f['sort'] === $k ? ' selected' : '' ?>><?= h($lbl) ?></option>
    <?php endforeach; ?>
  </select>
  <select name="per" aria-label="প্রতি পৃষ্ঠায়">
    <?php foreach ($perOk as $pn): ?>
      <option value="<?= $pn ?>"<?= $per === $pn ? ' selected' : '' ?>><?= $pn ?> / পৃষ্ঠা</option>
    <?php endforeach; ?>
  </select>
  <select name="group" aria-label="ভিউ">
    <option value="1"<?= $group ? ' selected' : '' ?>>ক্লাস/ফরিক গ্রুপ</option>
    <option value="0"<?= !$group ? ' selected' : '' ?>>সাধারণ তালিকা</option>
  </select>
  <button class="btn" type="submit">ফিল্টার</button>
  <a class="btn ghost" href="teachers.php">রিসেট</a>
</form>

<div class="t-chips" id="tChips">
  <a class="t-chip<?= $f['flag'] === '' ? ' on' : '' ?>" href="<?= h($qs(['flag' => ''])) ?>"
     data-flag="">সব <b><?= $sumTotal ?></b></a>
  <a class="t-chip<?= $f['flag'] === 'nophoto' ? ' on' : '' ?>" href="<?= h($qs(['flag' => 'nophoto'])) ?>"
     data-flag="nophoto">📷 ছবি নেই <b><?= $noPhoto ?></b></a>
  <a class="t-chip<?= $f['flag'] === 'nodoc' ? ' on' : '' ?>" href="<?= h($qs(['flag' => 'nodoc'])) ?>"
     data-flag="nodoc">📄 ডক নেই <b><?= $noDocs ?></b></a>
  <a class="t-chip<?= $f['flag'] === 'nomobile' ? ' on' : '' ?>" href="<?= h($qs(['flag' => 'nomobile'])) ?>"
     data-flag="nomobile">📱 মোবাইল নেই <b><?= $noMobile ?></b></a>
  <a class="t-chip<?= $f['flag'] === 'complete' ? ' on' : '' ?>" href="<?= h($qs(['flag' => 'complete'])) ?>"
     data-flag="complete">✅ সম্পূর্ণ <b><?= $complete ?></b></a>
  <a class="t-chip<?= $f['flag'] === 'incomplete' ? ' on' : '' ?>" href="<?= h($qs(['flag' => 'incomplete'])) ?>"
     data-flag="incomplete">⚠️ অসম্পূর্ণ</a>
</div>

<div class="t-resbar">
  <span>দেখানো <b id="tShown"><?= count($rows) ?></b> / মোট <b id="tTotal"><?= $total ?></b></span>
  <span id="tPage" class="muted">পৃষ্ঠা <?= $page ?>/<?= $pages ?></span>
  <span class="spacer"></span>
  <span class="muted">লাইভ ফিল্টার · <span class="t-kbd">/</span> সার্চ</span>
</div>

<div id="tResults" data-total="<?= $total ?>">
  <?= teachers_render_results($rows, $group, $docRows, $docLabels, $gTotals, $page, $pages, $per, $total, $qs, $frag) ?>
</div>

<!-- লাইটবক্স -->
<div id="tlightbox" class="lightbox" hidden>
  <div class="lb-box" role="dialog" aria-modal="true" aria-label="শিক্ষকের ছবি">
    <button type="button" class="lb-close" aria-label="বন্ধ করুন">×</button>
    <img class="lb-img" alt="">
    <div class="lb-info">
      <div class="lb-name"></div>
      <div class="lb-meta muted"></div>
      <div class="lb-docs"></div>
      <div class="lb-acts">
        <a class="btn lb-dl" href="#" target="_blank" rel="noopener">⬇ ছবি</a>
        <button type="button" class="btn ghost" id="lbCopy">📋 তথ্য কপি</button>
        <button type="button" class="btn lb-cls">বন্ধ</button>
      </div>
    </div>
  </div>
</div>

<div id="tToasts" class="t-toasts"></div>
<script src="assets/teachers_admin.js"></script>
<?php layout_footer(); ?>
