<?php
/**
 * admin/account_report.php — হিসাব-রিপোর্ট: সারাংশ · ক্যাটাগরি · রুম/তহবিল · চাঁদা।
 *
 *   * ফিল্টার: তারিখ-রেঞ্জ (ডিফল্ট চলতি মাস, ≤৩৬৬ দিন), ক্লাস→ফরিক (cascading),
 *     খাত, চাঁদা — সব একই বার।
 *   * ট্যাব: সারাংশ (KPI + জমা/খরচ ট্রেন্ড + শীর্ষ ক্যাটাগরি) · ক্যাটাগরি (বাঙা
 *     ভাঙা + বার) · রুম/তহবিল (জমা−খরচ = ব্যালেন্স) · চাঁদা (রেঞ্জে আদায়)।
 *   * `?format=csv` → UTF-8 BOM সহ stream-CSV (csv_safe — হাজিরা-রিপোর্ট ধাঁচে)।
 *   * প্রিন্ট → `@media print`; ট্যাব-বার লুকিয়ে যায়।
 *
 * পরিকল্পনা: PLAN-ACCOUNTS-2026-11-19.md §৬.৭ (ধাপ ১)।
 * সব কোয়েরি `_accounts_query.php`-তে (সিঙ্গেল-সোর্স)।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_accounts_query.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

$f = accounts_filter($_GET);

// রিপোর্টের নিজস্ব ট্যাব (accounts_filter-এর tab নয় — ওটা এন্ট্রি-পর্দার)
$RTABS = ['summary' => 'সারাংশ', 'category' => 'ক্যাটাগরি',
          'room' => 'রুম/তহবিল', 'campaign' => 'চাঁদা'];
$rtab = (string)($_GET['rtab'] ?? 'summary');
if (!isset($RTABS[$rtab])) {
    $rtab = 'summary';
}

// রেঞ্জ ≤ ৩৬৬ দিন (হাজিরা-রিপোর্টের হুবহু নিয়ম)
$clamped = false;
if ((int)floor((strtotime($f['to']) - strtotime($f['from'])) / 86400) > 365) {
    $f['from'] = date('Y-m-d', strtotime($f['to'] . ' -365 days'));
    $clamped = true;
}
$days = (int)floor((strtotime($f['to']) - strtotime($f['from'])) / 86400) + 1;

/** রিপোর্ট-লিংকের কোয়েরি (ফিল্টার ধরে + ট্যাব; এন্ট্রি-পর্দার tab/mode বাদ)। */
$rqs = static function (array $over = []) use ($f, $rtab): string {
    return accounts_keep_qs($f, array_merge(['rtab' => $rtab, 'tab' => '', 'mode' => ''], $over));
};

// --------------------------------------------------------- ডেটা-লোড -----
$ready     = accounts_tables_ready();
$classes   = accounts_class_options();
$foriks    = accounts_forik_options($f['class']);
$campaigns = $ready ? accounts_campaign_options() : [];

$summary = $ready ? accounts_summary($f) : ['income' => 0.0, 'expense' => 0.0,
    'balance' => 0.0, 'by_category' => [], 'by_room' => []];

// ------------------------------------------------------- CSV এক্সপোর্ট ----
if ($ready && (string)($_GET['format'] ?? '') === 'csv') {
    header('Content-Type: text/csv; charset=utf-8');
    header('Content-Disposition: attachment; filename="accounts_' . $rtab
         . '_' . $f['from'] . '_' . $f['to'] . '.csv"');
    header('Cache-Control: no-cache, no-store, must-revalidate');
    header('X-Content-Type-Options: nosniff');
    if (ob_get_level()) {
        ob_end_clean();
    }
    $out = fopen('php://output', 'wb');
    fwrite($out, "\xEF\xBB\xBF");   // Excel UTF-8 BOM

    if ($rtab === 'category') {
        fputcsv($out, array_map('csv_safe', ['ধরন', 'খাত', 'এন্ট্রি', 'টাকা']));
        foreach ($summary['by_category'] as $r) {
            fputcsv($out, array_map('csv_safe', [
                ((string)$r['kind']) === 'income' ? 'জমা' : 'খরচ',
                (string)$r['name'], (string)$r['n'], (string)$r['total'],
            ]));
        }
    } elseif ($rtab === 'room') {
        fputcsv($out, array_map('csv_safe', ['রুম/তহবিল', 'ক্লাস', 'ফরিক', 'জমা', 'খরচ', 'ব্যালেন্স']));
        foreach ($summary['by_room'] as $r) {
            fputcsv($out, array_map('csv_safe', [
                (string)$r['name'], (string)$r['class_name'], (string)$r['forik_no'],
                (string)$r['income'], (string)$r['expense'],
                (string)((float)$r['income'] - (float)$r['expense']),
            ]));
        }
    } elseif ($rtab === 'campaign') {
        fputcsv($out, array_map('csv_safe', ['চাঁদা', 'খাত', 'স্কোপ', 'এন্ট্রি', 'আদায়', 'অবস্থা']));
        foreach (accounts_campaign_report($f) as $r) {
            fputcsv($out, array_map('csv_safe', [
                (string)$r['title'], (string)($r['category_name'] ?? ''),
                (string)$r['scope'], (string)$r['n'], (string)$r['collected'],
                ((int)$r['is_closed'] === 1) ? 'বন্ধ' : 'চালু',
            ]));
        }
    } else {
        fputcsv($out, array_map('csv_safe', ['সময়', 'জমা', 'খরচ', 'ব্যালেন্স']));
        foreach (accounts_trend($f) as $r) {
            fputcsv($out, array_map('csv_safe', [
                (string)$r['label'], (string)$r['income'], (string)$r['expense'],
                (string)((float)$r['income'] - (float)$r['expense']),
            ]));
        }
    }
    fclose($out);
    exit;
}

$trend = ($ready && $rtab === 'summary') ? accounts_trend($f) : [];
$campRows = ($ready && $rtab === 'campaign') ? accounts_campaign_report($f) : [];

// চার্ট-স্কেল ও ক্যাটাগরি-স্কেল
$trendMax = 0.0;
foreach ($trend as $t) {
    $trendMax = max($trendMax, (float)$t['income'], (float)$t['expense']);
}
$catMax = 0.0;
foreach ($summary['by_category'] as $c) {
    $catMax = max($catMax, (float)$c['total']);
}
$roomTot = ['income' => 0.0, 'expense' => 0.0];
foreach ($summary['by_room'] as $r) {
    $roomTot['income']  += (float)$r['income'];
    $roomTot['expense'] += (float)$r['expense'];
}
$goEntry = 'account_entry.php' . accounts_keep_qs($f, [
    'tab' => 'income', 'rtab' => '', 'mode' => '',
]);

layout_header('হিসাব রিপোর্ট', $user);
?>
<?php if ($clamped): ?>
  <div class="flash err">রিপোর্ট-রেঞ্জ ৩৬৬ দিনের বেশি হতে পারে না — শুরু-তারিখ
    <?= h($f['from']) ?> করে দেওয়া হয়েছে।</div>
<?php endif; ?>

<?php if (!$ready): ?>
  <div class="att-empty">
    <p style="margin:0 0 8px"><b>ডাটাবেজ আপডেট বাকি</b> — হিসাবের টেবিল এখনো তৈরি হয়নি।</p>
    <p style="margin:0 0 6px">phpMyAdmin-এ চালান: <span class="mono">tool/deploy/migration-accounts-20261119.sql</span></p>
    <p style="margin:0;font-size:13px" class="muted">চালানোর পর এই পেজ রিফ্রেশ করুন।</p>
  </div>
<?php layout_footer(); return; endif; ?>

<div class="rp-tabs">
  <?php foreach ($RTABS as $key => $label): ?>
    <a class="btn<?= $rtab === $key ? '' : ' ghost' ?>"
       href="account_report.php<?= h($rqs(['rtab' => $key])) ?>"><?= h($label) ?></a>
  <?php endforeach; ?>
  <span class="muted" style="font-size:12px;margin-left:auto">
    <?= h($f['from']) ?> → <?= h($f['to']) ?> (<?= $days ?> দিন)
    <?php if ($f['class'] !== ''): ?> · <?= h($f['class']) ?><?php endif; ?>
    <?php if ($f['forik'] !== ''): ?>
      · ফরিক <?= h($f['forik'] === 'none' ? 'ছাড়া' : $f['forik']) ?>
    <?php endif; ?>
    <?php if ($f['campaign'] > 0 && ($cp = accounts_campaign((int)$f['campaign']))): ?>
      · <?= h((string)$cp['title']) ?>
    <?php endif; ?>
  </span>
</div>

<form class="filters" method="get">
  <input type="date" name="from" value="<?= h($f['from']) ?>" title="শুরু">
  <span class="muted">→</span>
  <input type="date" name="to" value="<?= h($f['to']) ?>" title="শেষ">
  <a class="btn ghost tiny" title="চলতি মাসের প্রথম দিন থেকে আজ"
     href="account_report.php<?= h($rqs(['from' => date('Y-m-01'), 'to' => date('Y-m-d')])) ?>">চলতি মাস</a>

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

  <select name="category" onchange="this.form.submit()" title="খাত">
    <option value="">সব খাত</option>
    <?php foreach (accounts_categories('income') as $c): $ci = (int)$c['id']; ?>
      <option value="<?= $ci ?>"<?= $ci === (int)$f['category'] ? ' selected' : '' ?>>💵 <?= h((string)$c['name']) ?></option>
    <?php endforeach; ?>
    <?php foreach (accounts_categories('expense') as $c): $ci = (int)$c['id']; ?>
      <option value="<?= $ci ?>"<?= $ci === (int)$f['category'] ? ' selected' : '' ?>>🧾 <?= h((string)$c['name']) ?></option>
    <?php endforeach; ?>
  </select>

  <select name="campaign" onchange="this.form.submit()" title="চাঁদা">
    <option value="">সব চাঁদা</option>
    <?php foreach ($campaigns as $cp): $cid = (int)$cp['id']; ?>
      <option value="<?= $cid ?>"<?= $cid === (int)$f['campaign'] ? ' selected' : '' ?>>
        <?= h((string)$cp['title']) ?><?= (int)$cp['is_closed'] === 1 ? ' · বন্ধ' : '' ?></option>
    <?php endforeach; ?>
  </select>

  <input type="hidden" name="rtab" value="<?= h($rtab) ?>">
  <button type="submit">দেখুন</button>
  <a class="btn ghost" href="account_report.php">রিসেট</a>
</form>

<div class="toolbar">
  <a class="btn" href="account_report.php<?= h($rqs(['format' => 'csv'])) ?>">
    ⬇ CSV (<?= h($RTABS[$rtab]) ?>)</a>
  <button type="button" class="btn ghost" onclick="window.print()">🖨 প্রিন্ট</button>
  <a class="btn ghost" href="<?= h($goEntry) ?>">✏️ হিসাব এন্ট্রি</a>
  <span class="muted" style="font-size:12px">
    CSV-তে বাংলা ও পূর্ণ সংখ্যা অক্ষত থাকে · প্রিন্টে ফিল্টার ও ট্যাব লুকিয়ে যায়
  </span>
</div>

<?php if ($rtab === 'summary'): /* ============================================ সারাংশ == */ ?>

<div class="cards">
  <div class="card">
    <div class="k">মোট জমা</div>
    <div class="v" style="color:var(--ok)">৳ <?= accounts_money($summary['income']) ?></div>
    <div class="s"><?= h($f['from']) ?> → <?= h($f['to']) ?></div></div>
  <div class="card">
    <div class="k">মোট খরচ</div>
    <div class="v" style="color:var(--err)">৳ <?= accounts_money($summary['expense']) ?></div>
    <div class="s">জমার বাইরে, আলাদা খাত</div></div>
  <div class="card">
    <div class="k">ব্যালেন্স</div>
    <div class="v" style="color:<?= $summary['balance'] < 0 ? 'var(--err)' : 'var(--ok)' ?>">
      ৳ <?= accounts_money($summary['balance']) ?></div>
    <div class="s">জমা − খরচ</div></div>
  <div class="card">
    <div class="k">সময়কাল</div>
    <div class="v"><?= $days ?></div>
    <div class="s">দিন · <?= count($trend) ?> নির্ধারিত বিন্দু</div></div>
</div>

<div class="grid2" style="margin-top:14px">
  <section class="panel">
    <h2>জমা ও খরচের ধারা
      <span class="muted"><?= $days > 62 ? 'মাসিক' : 'দৈনিক' ?> · শেষ <?= h($f['to']) ?></span></h2>
    <?php if (!$trend): ?>
      <p class="allgood">এই রেঞ্জে কোনো এন্ট্রি নেই।</p>
    <?php else: ?>
    <div class="chart">
      <div class="trend">
        <?php foreach ($trend as $t):
            $inc = (float)$t['income'];
            $exp = (float)$t['expense'];
            $hi = $trendMax > 0 ? max(2, (int)round($inc * 100 / $trendMax)) : 2;
            $he = $trendMax > 0 ? max(2, (int)round($exp * 100 / $trendMax)) : 2;
            $lab = (string)$t['label'];
            $lab = $days > 62 ? $lab : substr($lab, 8);
        ?>
          <div class="tcol" title="<?= h((string)$t['label']) ?> — জমা ৳<?= accounts_money($inc) ?> · খরচ ৳<?= accounts_money($exp) ?>">
            <span style="display:flex;gap:2px;align-items:flex-end;justify-content:center;width:100%;height:100%">
              <i class="tbar" style="display:block;width:46%;height:<?= $hi ?>%;background:linear-gradient(180deg,#26a69a,#4db6ac)"></i>
              <i class="tbar" style="display:block;width:46%;height:<?= $he ?>%;background:linear-gradient(180deg,#e53935,#ef5350)"></i>
            </span>
            <span class="tl"><?= h($lab) ?></span>
          </div>
        <?php endforeach; ?>
      </div>
    </div>
    <p class="legend"><i style="background:#26a69a"></i> জমা · <i style="background:#e53935"></i> খরচ</p>
    <?php endif; ?>
  </section>

  <section class="panel">
    <h2>শীর্ষ খাত <span class="muted">টাকার ক্রমে</span></h2>
    <?php
      $cats = $summary['by_category'];
      usort($cats, static fn($a, $b) => (float)$b['total'] <=> (float)$a['total']);
      $shownTop = 0;
      foreach ($cats as $c):
          if ($shownTop >= 8) { break; }
          $shownTop++;
          $isInc = ((string)$c['kind']) === 'income';
          $w = $catMax > 0 ? (int)round((float)$c['total'] * 100 / $catMax) : 0;
    ?>
      <div class="todo">
        <span class="td"><?= $isInc ? '<span class="badge b-ok">জমা</span> ' : '<span class="badge b-no">খরচ</span> ' ?><?= h((string)$c['name']) ?></span>
        <span class="tb"><i style="width:<?= $w ?>%;background:<?= $isInc ? 'var(--ok)' : 'var(--err)' ?>"></i></span>
        <span class="tn">৳ <?= accounts_money($c['total']) ?> · <?= (int)$c['n'] ?> এন্ট্রি</span>
        <a href="account_report.php<?= h($rqs(['rtab' => 'category', 'category' => (string)(int)$c['id']])) ?>">→</a>
      </div>
    <?php endforeach; ?>
    <?php if ($shownTop === 0): ?>
      <p class="allgood">এই রেঞ্জে কোনো খাতভিত্তিক এন্ট্রি নেই।</p>
    <?php endif; ?>
  </section>
</div>

<?php elseif ($rtab === 'category'): /* ==================================== ক্যাটাগরি == */ ?>

<?php if (!$summary['by_category']): ?>
  <div class="att-empty">
    <p style="margin:0 0 8px"><b>এই রেঞ্জে কোনো জমা বা খরচ নেই।</b></p>
    <p style="margin:0"><a class="btn" href="<?= h($goEntry) ?>">✏️ হিসাব এন্ট্রি করুন</a>
      <a class="btn ghost" href="account_report.php">রিসেট</a></p>
  </div>
<?php else: ?>
<div class="cards">
  <div class="card"><div class="k">জমা</div>
    <div class="v" style="color:var(--ok)">৳ <?= accounts_money($summary['income']) ?></div>
    <div class="s"><?= count(array_filter($summary['by_category'], fn($r) => $r['kind'] === 'income')) ?> খাত</div></div>
  <div class="card"><div class="k">খরচ</div>
    <div class="v" style="color:var(--err)">৳ <?= accounts_money($summary['expense']) ?></div>
    <div class="s"><?= count(array_filter($summary['by_category'], fn($r) => $r['kind'] === 'expense')) ?> খাত</div></div>
  <div class="card"><div class="k">ব্যালেন্স</div>
    <div class="v" style="color:<?= $summary['balance'] < 0 ? 'var(--err)' : 'var(--ok)' ?>">৳ <?= accounts_money($summary['balance']) ?></div>
    <div class="s">জমা − খরচ</div></div>
</div>

<h2>খাতভিত্তিক ভাঙা <span class="muted"><?= count($summary['by_category']) ?> খাত</span></h2>
<div class="mxwrap">
<table>
  <thead><tr><th>ধরন</th><th>খাত</th><th>এন্ট্রি</th><th>টাকা</th><th style="width:32%">অনুপাত</th></tr></thead>
  <tbody>
  <?php foreach ($summary['by_category'] as $c):
      $isInc = ((string)$c['kind']) === 'income';
      $w = $catMax > 0 ? (int)round((float)$c['total'] * 100 / $catMax) : 0; ?>
    <tr>
      <td><?= $isInc ? '<span class="badge b-ok">জমা</span>' : '<span class="badge b-no">খরচ</span>' ?></td>
      <td><b><?= h((string)$c['name']) ?></b></td>
      <td class="mono"><?= (int)$c['n'] ?></td>
      <td class="mono" style="color:<?= $isInc ? 'var(--ok)' : 'var(--err)' ?>;font-weight:700">৳ <?= accounts_money($c['total']) ?></td>
      <td class="rp-bar"><span class="bar"><i style="width:<?= $w ?>%;background:<?= $isInc ? 'var(--ok)' : 'var(--err)' ?>"></i></span></td>
    </tr>
  <?php endforeach; ?>
  </tbody>
  <tfoot><tr>
    <th colspan="3">সর্বমোট (জমা − খরচ)</th>
    <th class="mono">৳ <?= accounts_money($summary['balance']) ?></th><th></th>
  </tr></tfoot>
</table>
</div>
<?php endif; ?>

<?php elseif ($rtab === 'room'): /* ======================================== রুম/তহবিল == */ ?>

<?php if (!$summary['by_room']): ?>
  <div class="att-empty">
    <p style="margin:0 0 8px"><b>এই রেঞ্জে কোনো রুম বা তহবিলে লেনদেন নেই।</b></p>
    <p style="margin:0"><a class="btn" href="<?= h($goEntry) ?>">✏️ হিসাব এন্ট্রি করুন</a>
      <a class="btn ghost" href="account_report.php">রিসেট</a></p>
  </div>
<?php else: ?>
<h2>রুম ও তহবিলের ব্যালেন্স
  <span class="muted">জমা − খরচ (এই রেঞ্জে) · <?= count($summary['by_room']) ?> টি</span></h2>
<div class="mxwrap">
<table>
  <thead><tr><th>রুম / তহবিল</th><th>ক্লাস</th><th>ফরিক</th>
    <th>জমা</th><th>খরচ</th><th>ব্যালেন্স</th></tr></thead>
  <tbody>
  <?php foreach ($summary['by_room'] as $r):
      $bal = (float)$r['income'] - (float)$r['expense'];
      $isFund = ((string)($r['acc_kind'] ?? '')) === 'fund'; ?>
    <tr>
      <td><b><?= h((string)$r['name']) ?></b><?= $isFund ? ' <span class="badge b-mut">তহবিল</span>' : '' ?></td>
      <td><?= (string)$r['class_name'] !== '' ? h((string)$r['class_name']) : '<span class="muted">—</span>' ?></td>
      <td><?= (string)$r['forik_no'] !== '' ? '<span class="pill">' . h((string)$r['forik_no']) . '</span>' : '<span class="muted">—</span>' ?></td>
      <td class="mono" style="color:var(--ok)">৳ <?= accounts_money($r['income']) ?></td>
      <td class="mono" style="color:var(--err)">৳ <?= accounts_money($r['expense']) ?></td>
      <td class="mono" style="font-weight:700;color:<?= $bal < 0 ? 'var(--err)' : 'var(--ok)' ?>">৳ <?= accounts_money($bal) ?></td>
    </tr>
  <?php endforeach; ?>
  </tbody>
  <tfoot><tr>
    <th colspan="3">সর্বমোট</th>
    <th class="mono">৳ <?= accounts_money($roomTot['income']) ?></th>
    <th class="mono">৳ <?= accounts_money($roomTot['expense']) ?></th>
    <th class="mono">৳ <?= accounts_money($roomTot['income'] - $roomTot['expense']) ?></th>
  </tr></tfoot>
</table>
</div>
<p class="muted" style="font-size:12px">
  রুম = ক্লাস•ফরিক (সেভের সময় স্ন্যাপশট) · «কেন্দ্রীয় তহবিল»-এর খরচ কোনো রুমের নয়।</p>
<?php endif; ?>

<?php else: /* ============================================================== চাঁদা == */ ?>

<?php if (!$campRows): ?>
  <div class="att-empty">
    <p style="margin:0 0 8px"><b>এখনো কোনো চাঁদা তৈরি হয়নি।</b></p>
    <p style="margin:0;font-size:13px">চাঁদা (ঈদ/ভর্তি/খাবার…) চলতি-পর্দার চাঁদা-ড্রপডাউন থেকে বাছা হয়; প্রতি চাঁদার বাকি ওই পর্দায় দেখা যায়।</p>
    <p style="margin:10px 0 0"><a class="btn" href="<?= h($goEntry) ?>">✏️ হিসাব এন্ট্রি</a></p>
  </div>
<?php else:
    $scopeBn = ['all' => 'সবাই', 'class' => 'ক্লাস', 'room' => 'রুম'];
?>
<h2>চাঁদাভিত্তিক আদায় <span class="muted"><?= h($f['from']) ?> → <?= h($f['to']) ?></span></h2>
<div class="mxwrap">
<table>
  <thead><tr><th>চাঁদা</th><th>খাত</th><th>স্কোপ</th><th>এন্ট্রি</th><th>আদায়</th><th>অবস্থা</th><th></th></tr></thead>
  <tbody>
  <?php foreach ($campRows as $r):
      $closed = (int)$r['is_closed'] === 1;
      $sc = (string)$r['scope']; ?>
    <tr<?= $closed ? ' style="opacity:.7"' : '' ?>>
      <td><b><?= h((string)$r['title']) ?></b>
        <?php if ((float)$r['default_amount'] > 0): ?>
          <span class="muted" style="font-size:12px">· ডিফল্ট ৳<?= accounts_money($r['default_amount']) ?></span>
        <?php endif; ?></td>
      <td><?= dv($r['category_name']) ?></td>
      <td><span class="pill loose"><?= h($scopeBn[$sc] ?? $sc) ?><?= $sc !== 'all' && (string)$r['class_name'] !== '' ? ' · ' . h((string)$r['class_name']) : '' ?></span></td>
      <td class="mono"><?= (int)$r['n'] ?></td>
      <td class="mono" style="color:var(--ok);font-weight:700">৳ <?= accounts_money($r['collected']) ?></td>
      <td><?= $closed ? '<span class="badge b-mut">বন্ধ</span>' : '<span class="badge b-ok">চালু</span>' ?></td>
      <td class="rp-norow">
        <a class="btn ghost tiny" title="এই চাঁদার বাকি ও আদায়"
           href="account_entry.php<?= h('?' . http_build_query(array_filter([
               'tab' => 'income', 'class' => $f['class'], 'forik' => $f['forik'],
               'campaign' => (string)(int)$r['id']]))) ?>">⏳ বাকি</a>
      </td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>
</div>
<?php endif; ?>

<?php endif; ?>

<?php layout_footer(); ?>
