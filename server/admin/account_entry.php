<?php
/**
 * admin/account_entry.php — হিসাবের একমাত্র দৈনন্দিন পর্দা (আদায় · খরচ · রেকর্ড)।
 *
 *   * একই বিভাগ/ক্লাস/ফরিক ফিল্টার — ট্যাব বদলালে লেআউট বদলায়, পেজ রিলোড নয়।
 *   * ক্লাস/ফরিক/খাত/চাঁদা বদলালেই রোস্টার ও প্রত্যাশিত/জমা/বাকি লাইভ।
 *   * বাল্ক মোড: টিক-করা সারি একবারে সেভ; সিঙ্গেল মোড: বদলালেই AJAX সেভ।
 *   * void: সারি মোছে না — কারণসহ বাতিল, ব্যালেন্স/বাকি থেকে বাদ।
 *   * টেবিল না থাকলে পেজ ভাঙে না — «ডাটাবেজ আপডেট বাকি» দেখায়।
 *
 * পরিকল্পনা: PLAN-ACCOUNTS-2026-11-19.md §৬ (ধাপ ১)।
 * সব লজিক `_accounts_query.php`-এ; এখানে কেবল ভিউ ও কীবোর্ড-সহায়ক।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_accounts_query.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

/** টাকা-ফরম্যাট: পূর্ণ সংখ্যায় দশমিক নেই; হাজারে কমা। (লাইব্রেরির সমান) */
function acc_money($v): string
{
    return accounts_money($v);
}

// ============================================================= POST ==========
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $action = (string)($_POST['action'] ?? '');
    $uid = $_SESSION['uid'] ?? null;
    $uid = (is_string($uid) && $uid !== '') ? $uid : null;

    // ফিরতি URL-এর জন্য পোস্ট থেকে ফিল্টার পুনর্গঠন (PRG)
    $back = static function (array $over = []): string {
        $pf = [
            'tab'      => (string)($_POST['tab'] ?? 'income'),
            'class'    => (string)($_POST['class'] ?? ''),
            'forik'    => (string)($_POST['forik'] ?? ''),
            'q'        => (string)($_POST['q'] ?? ''),
            'mode'     => (string)($_POST['mode'] ?? ''),
            'category' => (int)($_POST['category'] ?? 0),
            'campaign' => (int)($_POST['campaign'] ?? 0),
            'from'     => (string)($_POST['from'] ?? ''),
            'to'       => (string)($_POST['to'] ?? ''),
        ];
        return 'account_entry.php' . accounts_keep_qs($pf, $over);
    };

    // ---- AJAX: একটি সারি সঙ্গে-সঙ্গে সেভ (সিঙ্গেল মোড) ----
    if ($action === 'mark_one') {
        header('Content-Type: application/json; charset=utf-8');
        $json = static function (array $a): void {
            echo json_encode($a, JSON_UNESCAPED_UNICODE);
            exit;
        };
        $kind   = ((string)($_POST['kind'] ?? '')) === 'expense' ? 'expense' : 'income';
        $amount = (float)($_POST['amount'] ?? 0);
        $cat    = (int)($_POST['category_id'] ?? 0);
        $camp   = (int)($_POST['campaign_id'] ?? 0);
        $note   = (string)($_POST['note'] ?? '');
        // চাঁদা থাকলে তার খাতই কার্যকর (ক্লায়েন্ট ড্রপডাউন নিষ্ক্রিয় থাকে)
        if ($kind === 'income' && $camp > 0) {
            $c = accounts_campaign($camp);
            if ($c !== null) {
                $cat = (int)$c['category_id'];
            }
        }
        $dk     = trim((string)($_POST['dakhila'] ?? ''));
        $class  = trim((string)($_POST['class'] ?? ''));
        $forik  = trim((string)($_POST['forik'] ?? ''));
        if ($kind === 'expense' && (string)($_POST['room'] ?? 'fund') !== 'room') {
            $class = ''; $forik = '';
        }
        if ($amount <= 0 || $cat <= 0 || ($kind === 'income' && $dk === '')) {
            $json(['ok' => 0, 'error' => 'টাকা ও খাত ঠিকভাবে দিন।']);
        }
        $res = accounts_save([[
            'kind' => $kind, 'dakhila' => $dk, 'category_id' => $cat,
            'campaign_id' => $camp, 'amount' => $amount, 'note' => $note,
            'class' => $class, 'forik' => $forik,
        ]], $uid);
        if (!empty($res['errors'])) {
            $json(['ok' => 0, 'error' => (string)reset($res['errors'])]);
        }
        if ((int)$res['saved'] < 1) {
            $json(['ok' => 0, 'error' => 'সংরক্ষণ হয়নি।']);
        }
        $out = ['ok' => 1, 'id' => (int)($res['ids'][0] ?? 0), 'paid' => null];
        if ($kind === 'income') {
            $st = db()->prepare(
                "SELECT COALESCE(SUM(amount),0) AS paid FROM acc_entries
                  WHERE voided_at IS NULL AND kind = 'income'
                    AND campaign_id = ? AND dakhila = ?");
            $st->bind_param('is', $camp, $dk);
            $st->execute();
            $out['paid'] = (float)($st->get_result()->fetch_assoc()['paid'] ?? 0);
        }
        $json($out);
    }

    // ---- নতুন খাত যোগ ----
    if ($action === 'category_add') {
        $r = accounts_category_add((string)($_POST['kind'] ?? 'income'),
                                   (string)($_POST['name'] ?? ''));
        flash($r['ok'] ? 'নতুন খাত যোগ হয়েছে ✓' : (string)($r['error'] ?? 'খাত যোগ হয়নি।'),
              $r['ok'] ? 'ok' : 'err');
        redirect($back());
    }

    // ---- void (সারি মোছে না) ----
    if ($action === 'void') {
        $r = accounts_void((int)($_POST['id'] ?? 0), $uid, (string)($_POST['reason'] ?? ''));
        flash($r['ok'] ? 'এন্ট্রি বাতিল হয়েছে ✓ — ব্যালেন্স/বাকি থেকে বাদ' : (string)($r['error'] ?? 'বাতিল হয়নি।'),
              $r['ok'] ? 'ok' : 'err');
        redirect($back(['tab' => 'records']));
    }

    // ---- বাল্ক সেভ ----
    if ($action === 'save') {
        $class  = trim((string)($_POST['class'] ?? ''));
        $forik  = trim((string)($_POST['forik'] ?? ''));
        $campId = (int)($_POST['campaign'] ?? 0);
        $catId  = (int)($_POST['category'] ?? 0);
        $camp   = $campId > 0 ? accounts_campaign($campId) : null;
        $effCat = $camp ? (int)$camp['category_id'] : $catId;

        $rows = [];
        foreach ((array)($_POST['inc'] ?? []) as $r) {
            if (!is_array($r) || empty($r['sel'])) {
                continue;
            }
            $amt = (float)($r['amount'] ?? 0);
            if ($amt <= 0) {
                continue;
            }
            $rows[] = ['kind' => 'income', 'dakhila' => trim((string)($r['dakhila'] ?? '')),
                       'category_id' => $effCat, 'campaign_id' => $campId, 'amount' => $amt,
                       'note' => '', 'class' => $class, 'forik' => $forik];
        }
        foreach ((array)($_POST['exp'] ?? []) as $r) {
            if (!is_array($r) || empty($r['sel'])) {
                continue;
            }
            $amt = (float)($r['amount'] ?? 0);
            if ($amt <= 0) {
                continue;
            }
            $room = (string)($r['room'] ?? 'fund');
            $rows[] = ['kind' => 'expense', 'dakhila' => '',
                       'category_id' => (int)($r['category'] ?? 0), 'campaign_id' => 0,
                       'amount' => $amt, 'note' => trim((string)($r['note'] ?? '')),
                       'class' => ($room === 'room' ? $class : ''),
                       'forik' => ($room === 'room' ? $forik : '')];
        }

        if (!$rows) {
            flash('কোনো সারি নির্বাচন বা পূরণ করা হয়নি।', 'err');
        } else {
            $res = accounts_save($rows, $uid);
            if (!empty($res['errors']['_'])) {
                flash('সংরক্ষণ ব্যর্থ: ' . $res['errors']['_'], 'err');
            } else {
                $msg = 'সংরক্ষিত ✓ — ' . (int)$res['saved'] . 'টি সারি';
                if ((int)$res['skipped'] > 0) {
                    $msg .= ', ' . (int)$res['skipped'] . 'টি বাদ';
                }
                foreach ($res['errors'] as $k => $e) {
                    if ($k !== '_' && $e !== '') {
                        $msg .= ' · ' . (string)$e;
                        break;
                    }
                }
                flash($msg, (int)$res['saved'] > 0 ? 'ok' : 'err');
            }
        }
        redirect($back());
    }
    redirect('account_entry.php');
}

// ============================================================= GET ===========
$f = accounts_filter($_GET);
$mode = $f['mode'];                       // 'bulk' | 'single'

// টেবিল না থাকলে পেজ ভাঙে না — কেবল আপডেট-বার্তা
if (!accounts_tables_ready()) {
    layout_header('হিসাব', $user);
    ?>
    <div class="att-empty">
      <p style="margin:0 0 8px"><b>ডাটাবেজ আপডেট বাকি</b> — হিসাবের টেবিল এখনো তৈরি হয়নি।</p>
      <p style="margin:0 0 6px">phpMyAdmin-এ চালান: <span class="mono">tool/deploy/migration-accounts-20261119.sql</span></p>
      <p style="margin:0;font-size:13px" class="muted">চালানোর পর এই পেজ রিফ্রেশ করুন।</p>
    </div>
    <?php
    layout_footer();
    return;
}

$catIncome  = accounts_categories('income');
$catExpense = accounts_categories('expense');
$classes = accounts_class_options();
$foriks  = accounts_forik_options($f['class']);
$campaigns = accounts_campaign_options();

$campId = (int)$f['campaign'];
$camp   = $campId > 0 ? accounts_campaign($campId) : null;
$catId  = $camp ? (int)$camp['category_id'] : (int)$f['category'];   // চাঁদা বাছলে তার খাতই কার্যকর

$custodian = ($f['class'] !== '' && $f['forik'] !== '' && $f['forik'] !== 'none')
    ? accounts_custodian($f['class'], $f['forik']) : null;

$summary = accounts_summary($f);

// আয় ট্যাবে ক্লাস/সার্চ ছাড়া পুরো স্কুলের তালিকা দেখানো হয় না
$needFilter = ($f['tab'] === 'income' && $f['class'] === '' && $f['q'] === '');
$rows   = ($f['tab'] === 'income' && !$needFilter) ? accounts_roster($f) : [];
$recent = ($f['tab'] === 'records') ? accounts_recent($f) : [];

$dueTotal = 0.0;
foreach ($rows as $r) {
    if ($r['due'] !== null) {
        $dueTotal += (float)$r['due'];
    }
}

$qHidden = [
    'tab' => $f['tab'], 'class' => $f['class'], 'forik' => $f['forik'],
    'q' => $f['q'], 'mode' => $mode, 'category' => (string)$f['category'],
    'campaign' => (string)$f['campaign'], 'from' => $f['from'], 'to' => $f['to'],
];

layout_header('হিসাব', $user);
?>
<div class="kpis" style="margin-bottom:14px">
  <a class="kpi" href="account_report.php<?= h('?' . http_build_query(array_filter(['from' => $f['from'], 'to' => $f['to']]))) ?>">
    <span class="ki">💵</span>
    <span class="kv">৳ <?= acc_money($summary['income']) ?></span>
    <span class="kk">মোট জমা</span>
    <span class="ks"><?= h($f['from']) ?> → <?= h($f['to']) ?></span>
  </a>
  <a class="kpi" href="account_report.php<?= h('?' . http_build_query(array_filter(['from' => $f['from'], 'to' => $f['to'], 'tab' => 'expense']))) ?>">
    <span class="ki">🧾</span>
    <span class="kv">৳ <?= acc_money($summary['expense']) ?></span>
    <span class="kk">মোট খরচ</span>
    <span class="ks">একই সময়ে</span>
  </a>
  <a class="kpi" href="account_report.php<?= h('?' . http_build_query(array_filter(['from' => $f['from'], 'to' => $f['to'], 'tab' => 'balance']))) ?>">
    <span class="ki">⚖️</span>
    <span class="kv" style="color:<?= $summary['balance'] < 0 ? 'var(--err)' : 'var(--ok)' ?>">৳ <?= acc_money($summary['balance']) ?></span>
    <span class="kk">ব্যালেন্স</span>
    <span class="ks">জমা − খরচ</span>
  </a>
  <a class="kpi" href="account_entry.php<?= h(accounts_keep_qs($f, ['tab' => 'income'])) ?>">
    <span class="ki">⏳</span>
    <span class="kv" style="color:var(--warn)"><?= $camp ? '৳ ' . acc_money($dueTotal) : '—' ?></span>
    <span class="kk">বাকি</span>
    <span class="ks"><?= $camp ? h((string)$camp['title']) : 'চাঁদা নির্বাচনে দেখা যাবে' ?></span>
  </a>
</div>

<div class="rp-tabs">
  <a class="btn<?= $f['tab'] !== 'income'  ? ' ghost' : '' ?>" href="account_entry.php<?= h(accounts_keep_qs($f, ['tab' => 'income'])) ?>">💵 আদায়</a>
  <a class="btn<?= $f['tab'] !== 'expense' ? ' ghost' : '' ?>" href="account_entry.php<?= h(accounts_keep_qs($f, ['tab' => 'expense'])) ?>">🧾 খরচ</a>
  <a class="btn<?= $f['tab'] !== 'records' ? ' ghost' : '' ?>" href="account_entry.php<?= h(accounts_keep_qs($f, ['tab' => 'records'])) ?>">📜 রেকর্ড</a>
  <span style="flex:1"></span>
  <a class="btn ghost" href="account_report.php<?= h('?' . http_build_query(array_filter([
      'from' => $f['from'], 'to' => $f['to'], 'class' => $f['class'], 'forik' => $f['forik']]))) ?>">📊 রিপোর্ট</a>
</div>

<form class="filters" method="get">
  <input type="hidden" name="tab" value="<?= h($f['tab']) ?>">
  <input type="hidden" name="mode" value="<?= h($mode) ?>">
  <select name="class" onchange="this.form.submit()" title="ক্লাস">
    <option value="">সব ক্লাস</option>
    <?php foreach ($classes as $c): $cn = (string)$c['class_name']; ?>
      <option value="<?= h($cn) ?>"<?= $cn === $f['class'] ? ' selected' : '' ?>>
        <?= h($cn) ?> (<?= (int)$c['total'] ?>)</option>
    <?php endforeach; ?>
  </select>

  <select name="forik" onchange="this.form.submit()" title="ফরিক" <?= $f['class'] === '' ? 'disabled' : '' ?>>
    <option value="">সব ফরিক</option>
    <?php if ($f['class'] !== ''): ?>
      <option value="none"<?= $f['forik'] === 'none' ? ' selected' : '' ?>>ফরিক ছাড়া</option>
      <?php foreach ($foriks as $fr): $fn = (string)$fr['forik_no']; ?>
        <option value="<?= h($fn) ?>"<?= $fn === $f['forik'] ? ' selected' : '' ?>>
          ফরিক <?= h($fn) ?> (<?= (int)$fr['total'] ?>)</option>
      <?php endforeach; ?>
    <?php endif; ?>
  </select>

  <?php if ($f['tab'] === 'income'): ?>
  <select name="campaign" onchange="this.form.submit()" title="চলতি চাঁদা">
    <option value="">— চাঁদা নেই —</option>
    <?php foreach ($campaigns as $cp): $cid = (int)$cp['id']; ?>
      <option value="<?= $cid ?>"<?= $cid === $campId ? ' selected' : '' ?>>
        <?= h((string)$cp['title']) ?><?= (int)$cp['is_closed'] === 1 ? ' · বন্ধ' : '' ?></option>
    <?php endforeach; ?>
  </select>

  <select name="category" onchange="this.form.submit()" title="খাত" <?= $camp ? 'disabled' : '' ?>>
    <option value="">—— খাত ——</option>
    <?php foreach ($catIncome as $c): $ci = (int)$c['id']; ?>
      <option value="<?= $ci ?>"<?= $ci === $catId && !$camp ? ' selected' : '' ?>><?= h((string)$c['name']) ?></option>
    <?php endforeach; ?>
  </select>
  <?php endif; ?>

  <select name="mode" onchange="this.form.submit()" title="এন্ট্রি-মোড">
    <option value="bulk"<?= $mode === 'bulk' ? ' selected' : '' ?>>বাল্ক মোড</option>
    <option value="single"<?= $mode === 'single' ? ' selected' : '' ?>>সিঙ্গেল (সঙ্গে সঙ্গে সেভ)</option>
  </select>

  <input type="text" name="q" value="<?= h($f['q']) ?>" style="min-width:200px"
         placeholder="🔍 দাখিলা/নাম/পিতা/মোবাইল…">
  <button type="submit">খুঁজুন</button>
  <?php if ($f['class'] !== '' || $f['forik'] !== '' || $f['q'] !== ''
            || $f['category'] > 0 || $f['campaign'] > 0): ?>
    <a class="btn ghost" href="account_entry.php?tab=<?= h($f['tab']) ?>">রিসেট</a>
  <?php endif; ?>
  <?php if ($custodian): ?>
    <span class="badge b-mut" title="জিম্মাদার শিক্ষক">👤 <?= h((string)$custodian['name']) ?></span>
  <?php endif; ?>
</form>

<form class="filters" method="post" style="margin-top:-4px">
  <?= csrf_field() ?>
  <input type="hidden" name="action" value="category_add">
  <?php foreach ($qHidden as $hk => $hv): ?>
    <input type="hidden" name="<?= h($hk) ?>" value="<?= h((string)$hv) ?>">
  <?php endforeach; ?>
  <span class="muted" style="font-size:13px">নতুন খাত:</span>
  <select name="kind">
    <option value="income"<?= $f['tab'] === 'income' ? ' selected' : '' ?>>আদায়ের খাত</option>
    <option value="expense"<?= $f['tab'] === 'expense' ? ' selected' : '' ?>>খরচের খাত</option>
  </select>
  <input type="text" name="name" maxlength="150" required placeholder="খাতের নাম" style="min-width:180px">
  <button type="submit" class="btn ghost">+ খাত যোগ</button>
</form>

<?php if ($f['tab'] === 'income'): ?>
  <?php if ($needFilter): ?>
    <div class="att-empty">
      <p style="margin:0 0 6px"><b>ক্লাস নির্বাচন করুন</b> (অথবা উপরে খুঁজুন) — তখনই ছাত্র-তালিকা দেখাবে।</p>
      <p style="margin:0;font-size:13px">ভুলে পুরো স্কুল একসাথে জমা হয়ে যাওয়ার ঝুঁকি এড়াতে ক্লাস/সার্চ ছাড়া তালিকা দেখানো হয় না।</p>
    </div>
  <?php elseif (!$rows): ?>
    <div class="att-empty">
      <p style="margin:0 0 8px">এই ফিল্টারে কোনো ছাত্র পাওয়া যায়নি।</p>
      <p style="margin:0"><a class="btn ghost" href="account_entry.php?tab=income">ফিল্টার রিসেট</a></p>
    </div>
  <?php else: ?>
  <form method="post" id="acc-form" data-mode="<?= h($mode) ?>" data-kind="income">
    <?= csrf_field() ?>
    <input type="hidden" name="action" value="save">
    <?php foreach ($qHidden as $hk => $hv): ?>
      <input type="hidden" name="<?= h($hk) ?>" value="<?= h((string)$hv) ?>">
    <?php endforeach; ?>
    <div id="acc-msg" hidden></div>

    <div class="attbar">
      <span class="muted attbulk"<?= $mode === 'single' ? ' hidden' : '' ?>>সবাই:</span>
      <button type="button" class="btn ghost tiny attbulk" data-all="tick"<?= $mode === 'single' ? ' hidden' : '' ?>>✓ সব টিক</button>
      <button type="button" class="btn ghost tiny attbulk" data-all="untick"<?= $mode === 'single' ? ' hidden' : '' ?>>↺ টিক মুছুন</button>
      <?php if ($camp): ?>
      <button type="button" class="btn ghost tiny attbulk" data-baqi="1"<?= $mode === 'single' ? ' hidden' : '' ?>
              title="যাদের বাকি আছে তাদের টিক দিয়ে বাকির পুরো টাকা বসায়">⏳ শুধু বাকিরা</button>
      <?php endif; ?>
      <span class="attbulk"<?= $mode === 'single' ? ' hidden' : '' ?>>
        <input type="number" id="acc-global" min="0" step="0.01" inputmode="decimal"
               placeholder="টাকা" style="width:110px;margin-left:6px">
        <button type="button" class="btn ghost tiny" id="acc-global-apply">সবাইকে</button>
      </span>
      <span class="muted" style="font-size:12px;margin-left:auto">
        <?= $mode === 'single' ? 'টাকা লিখলেই সঙ্গে-সঙ্গে সেভ' : 'টিক-করা সারিই সেভ হবে' ?>
      </span>
    </div>
    <div class="attkb muted">কীবোর্ড: <b>↑ ↓</b> সারি · <b>Space</b> টিক · <b>Esc</b> মুছুন · <b>Enter</b> সেভ</div>

    <table>
      <thead>
        <tr>
          <th>#</th><th>দাখিলা</th><th>নাম</th><th>ফরিক</th>
          <th>প্রত্যাশিত</th><th>জমা</th><th>বাকি</th><th>টাকা</th><th>টিক</th>
        </tr>
      </thead>
      <tbody>
      <?php foreach ($rows as $i => $r):
          $dk  = (string)$r['dakhila'];
          $exp = (float)$r['expected'];
          $paid = (float)$r['paid'];
          $due = $r['due'];
          $iv = (string)$i;
      ?>
        <tr class="acc-row" data-exp="<?= (float)$exp ?>" data-paid="<?= (float)$paid ?>">
          <td class="mono"><?= $i + 1 ?>
            <input type="hidden" name="inc[<?= $iv ?>][dakhila]" value="<?= h($dk) ?>"></td>
          <td class="mono"><b><?= h($dk) ?></b></td>
          <td><a href="student.php?dakhila=<?= urlencode($dk) ?>"><?= h((string)$r['stu_name']) ?></a></td>
          <td><?= (string)$r['forik_no'] !== ''
                ? '<span class="pill">' . h((string)$r['forik_no']) . '</span>'
                : '<span class="muted">—</span>' ?></td>
          <td class="mono"><?= $camp ? acc_money($exp) : '—' ?></td>
          <td class="mono" style="color:var(--ok)"><?= acc_money($paid) ?></td>
          <td class="mono acc-due"><?php
            if ($due === null) {
                echo '—';
            } elseif ($due <= 0) {
                echo '<span style="color:var(--ok)">✓</span>';
            } else {
                echo '<span style="color:var(--warn)">' . acc_money($due) . '</span>';
            } ?></td>
          <td><input type="number" class="acc-amt" name="inc[<?= $iv ?>][amount]"
                     min="0" step="0.01" inputmode="decimal" style="width:104px"></td>
          <td><input type="checkbox" class="acc-sel" name="inc[<?= $iv ?>][sel]" value="1"></td>
        </tr>
      <?php endforeach; ?>
      </tbody>
    </table>

    <div class="attfoot">
      <span>নির্বাচিত <b id="acc-n">0</b></span>
      <span class="np">জমা <b id="acc-sum">৳ 0</b></span>
      <span class="muted" style="font-size:13px">রোস্টার <?= count($rows) ?></span>
      <span style="flex:1"></span>
      <button type="submit" id="acc-save" disabled>💾 সংরক্ষণ করুন</button>
    </div>
  </form>
  <?php endif; ?>

<?php elseif ($f['tab'] === 'expense'): ?>
  <div class="att-empty" style="margin-bottom:12px">
    <p style="margin:0;font-size:13px">
      রুম ডিফল্ট = <b><?= $f['class'] !== '' ? h($f['class']) . ($f['forik'] !== '' && $f['forik'] !== 'none' ? ' • ফরিক ' . h($f['forik']) : '') : 'কেন্দ্রীয় তহবিল' ?></b> ·
      টাকা দেওয়া সারিগুলো টিক দিয়ে একবারে সেভ করুন; প্রয়োজনে «কেন্দ্রীয় তহবিল» বাছুন।
    </p>
  </div>
  <form method="post" id="acc-form" data-mode="<?= h($mode) ?>" data-kind="expense">
    <?= csrf_field() ?>
    <input type="hidden" name="action" value="save">
    <?php foreach ($qHidden as $hk => $hv): ?>
      <input type="hidden" name="<?= h($hk) ?>" value="<?= h((string)$hv) ?>">
    <?php endforeach; ?>
    <div id="acc-msg" hidden></div>

    <table>
      <thead>
        <tr><th>তারিখ</th><th>খাত</th><th>রুম/তহবিল</th><th>নোট</th><th>টাকা</th><th>টিক</th></tr>
      </thead>
      <tbody>
      <?php for ($i = 0; $i < 6; $i++):
          $iv = (string)$i;
      ?>
        <tr class="acc-row">
          <td class="mono"><?= h(date('Y-m-d')) ?></td>
          <td>
            <select name="exp[<?= $iv ?>][category]" style="min-width:150px">
              <option value="">— খাত —</option>
              <?php foreach ($catExpense as $c): ?>
                <option value="<?= (int)$c['id'] ?>"><?= h((string)$c['name']) ?></option>
              <?php endforeach; ?>
            </select>
          </td>
          <td>
            <select name="exp[<?= $iv ?>][room]">
              <?php if ($f['class'] !== ''): ?>
                <option value="room"><?= h($f['class']) ?><?= $f['forik'] !== '' && $f['forik'] !== 'none' ? ' • ' . h($f['forik']) : '' ?></option>
              <?php endif; ?>
              <option value="fund">কেন্দ্রীয় তহবিল</option>
            </select>
          </td>
          <td><input type="text" name="exp[<?= $iv ?>][note]" maxlength="190"
                     placeholder="নোট (ঐচ্ছিক)" style="min-width:170px"></td>
          <td><input type="number" class="acc-amt" name="exp[<?= $iv ?>][amount]"
                     min="0" step="0.01" inputmode="decimal" style="width:104px"></td>
          <td><input type="checkbox" class="acc-sel" name="exp[<?= $iv ?>][sel]" value="1"></td>
        </tr>
      <?php endfor; ?>
      </tbody>
    </table>

    <div class="attfoot">
      <span>নির্বাচিত <b id="acc-n">0</b></span>
      <span class="na">খরচ <b id="acc-sum">৳ 0</b></span>
      <span style="flex:1"></span>
      <button type="submit" id="acc-save" disabled>💾 সংরক্ষণ করুন</button>
    </div>
  </form>

<?php else: /* records */ ?>
  <?php if (!$recent): ?>
    <div class="att-empty">
      <p style="margin:0">এই ফিল্টারে কোনো এন্ট্রি নেই।</p>
    </div>
  <?php else: ?>
  <form method="post" id="void-form">
    <?= csrf_field() ?>
    <input type="hidden" name="action" value="void">
    <input type="hidden" name="tab" value="records">
    <input type="hidden" name="class" value="<?= h($f['class']) ?>">
    <input type="hidden" name="forik" value="<?= h($f['forik']) ?>">
    <input type="hidden" name="q" value="<?= h($f['q']) ?>">
    <input type="hidden" name="mode" value="<?= h($mode) ?>">
    <table>
      <thead>
        <tr><th></th><th>তারিখ</th><th>ধরন</th><th>খাত</th><th>রুম/তহবিল</th>
          <th>ছাত্র/দাখিলা</th><th>নোট</th><th>টাকা</th><th>অবস্থা</th></tr>
      </thead>
      <tbody>
      <?php foreach ($recent as $r):
          $isVoid = !empty($r['voided_at']);
          $isInc  = ((string)$r['kind']) === 'income';
      ?>
        <tr<?= $isVoid ? ' style="opacity:.55"' : '' ?>>
          <td><?php if (!$isVoid): ?>
            <input type="radio" name="id" value="<?= (int)$r['id'] ?>" title="বাতিলের জন্য বাছুন">
          <?php endif; ?></td>
          <td class="mono"><?= h((string)$r['entry_date']) ?></td>
          <td><?= $isInc ? '<span class="badge b-ok">জমা</span>' : '<span class="badge b-no">খরচ</span>' ?></td>
          <td><?= dv($r['category_name']) ?></td>
          <td><?= h((string)$r['account_name']) ?></td>
          <td class="mono"><?php
            if ((string)$r['dakhila'] !== '') {
                echo '<b>' . h((string)$r['dakhila']) . '</b>';
                if ((string)($r['stu_name'] ?? '') !== '') {
                    echo ' · ' . h((string)$r['stu_name']);
                }
            } else {
                echo '—';
            } ?></td>
          <td><?= dv($r['note']) ?></td>
          <td class="mono" style="font-weight:700;color:<?= $isInc ? 'var(--ok)' : 'var(--err)' ?>">
            <?= acc_money($r['amount']) ?></td>
          <td><?php
            if ($isVoid) {
                echo '<span class="badge b-mut">বাতিল</span>';
                if ((string)($r['void_reason'] ?? '') !== '') {
                    echo ' <span class="muted" style="font-size:12px">' . h((string)$r['void_reason']) . '</span>';
                }
            } else {
                echo '<span class="badge b-ok">সক্রিয়</span>';
            } ?></td>
        </tr>
      <?php endforeach; ?>
      </tbody>
    </table>
    <div class="attbar" style="margin-top:10px">
      <input type="text" name="reason" maxlength="190" placeholder="বাতিলের কারণ (ঐচ্ছিক)" style="min-width:240px">
      <button type="submit" class="danger">নির্বাচিত এন্ট্রি বাতিল করুন</button>
      <span class="muted" style="font-size:12px">সারি মোছে না — ব্যালেন্স ও বাকি থেকে বাদ হয়</span>
    </div>
  </form>
  <?php endif; ?>
<?php endif; ?>

<?php if ($f['tab'] !== 'records'): ?>
<script>
(function () {
  var form = document.getElementById('acc-form');
  if (!form) return;
  var MODE = form.getAttribute('data-mode') || 'bulk';
  var KIND = form.getAttribute('data-kind') || 'income';
  var el = function (id) { return document.getElementById(id); };
  var csrfEl = form.querySelector('[name=csrf]');
  var csrf = csrfEl ? csrfEl.value : '';
  var busy = {};
  var msgTimer = null;

  function money(n) {
    n = Number(n) || 0;
    var d = (Math.abs(n - Math.round(n)) < 0.005) ? 0 : 2;
    return n.toLocaleString('en-US', { minimumFractionDigits: d, maximumFractionDigits: d });
  }
  function trOf(inp) { return inp.closest ? inp.closest('tr.acc-row') : null; }
  function amtOf(tr) { return tr ? tr.querySelector('.acc-amt') : null; }
  function selOf(tr) { return tr ? tr.querySelector('.acc-sel') : null; }

  function msg(kind, text) {
    var d = el('acc-msg');
    if (!d) return;
    if (msgTimer) { clearTimeout(msgTimer); msgTimer = null; }
    if (!kind) { d.hidden = true; d.className = ''; d.textContent = ''; return; }
    d.className = 'flash ' + (kind === 'err' ? 'err' : 'ok');
    d.textContent = text;
    d.hidden = false;
    if (kind !== 'err') msgTimer = setTimeout(function () { msg('', ''); }, 6000);
  }

  // আয়: জমা/বাকি লাইভ + ঘরের মান অনুযায়ী টিক অটো
  function syncIncomeRow(tr, keepTick) {
    if (KIND !== 'income') return;
    var amt = amtOf(tr);
    if (!amt) return;
    var exp = Number(tr.getAttribute('data-exp')) || 0;
    var paid = Number(tr.getAttribute('data-paid')) || 0;
    var add = Number(amt.value) || 0;
    var due = Math.max(0, exp - paid - add);
    var cell = tr.querySelector('.acc-due');
    if (cell) {
      cell.innerHTML = due <= 0
        ? '<span style="color:var(--ok)">✓</span>'
        : '<span style="color:var(--warn)">' + money(due) + '</span>';
    }
    if (!keepTick) { var s = selOf(tr); if (s) s.checked = (add > 0); }
  }

  function recount() {
    var n = 0, sum = 0;
    form.querySelectorAll('tr.acc-row').forEach(function (tr) {
      var s = selOf(tr), a = amtOf(tr);
      if (s && s.checked) {
        n++;
        sum += (a ? Number(a.value) || 0 : 0);
      }
    });
    el('acc-n').textContent = n;
    el('acc-sum').textContent = '৳ ' + money(sum);
    el('acc-save').disabled = (n === 0 || sum <= 0);
  }

  function post(data) {
    data.csrf = csrf;
    return fetch('account_entry.php', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded;charset=UTF-8' },
      body: new URLSearchParams(data).toString(),
      credentials: 'same-origin'
    }).then(function (r) { return r.json(); });
  }

  // ---- সিঙ্গেল মোড: বদলালেই একটি সারি AJAX-এ সেভ ----
  function markOne(tr) {
    if (busy[tr]) return;
    var amt = amtOf(tr), sel = selOf(tr);
    if (!amt) return;
    var val = Number(amt.value) || 0;
    if (val <= 0) return;
    var prev = Number(amt.getAttribute('data-saved')) || 0;
    if (val === prev) return;
    var dkEl = tr.querySelector('input[name^="inc["][name$="[dakhila]"]');
    var catEl = form.querySelector('[name=category]');
    var campEl = form.querySelector('[name=campaign]');
    var roomSel = tr.querySelector('select[name$="[room]"]');
    var noteEl = tr.querySelector('input[name^="exp["][name$="[note]"]');
    var cSel = tr.querySelector('select[name$="[category]"]');
    var cat = (KIND === 'income')
      ? (catEl ? (Number(catEl.value) || 0) : 0)
      : (cSel ? (Number(cSel.value) || 0) : 0);
    var data = {
      action: 'mark_one', kind: KIND, amount: val, category_id: cat,
      campaign_id: (KIND === 'income' && campEl) ? (Number(campEl.value) || 0) : 0,
      dakhila: dkEl ? dkEl.value : '',
      note: noteEl ? noteEl.value : '',
      class: (form.querySelector('[name=class]') || {}).value || '',
      forik: (form.querySelector('[name=forik]') || {}).value || '',
      room: roomSel ? roomSel.value : 'fund'
    };
    busy[tr] = 1;
    tr.style.opacity = '.6';
    post(data).then(function (j) {
      busy[tr] = null;
      tr.style.opacity = '';
      if (j && j.ok === 1) {
        amt.setAttribute('data-saved', 0);
        amt.value = '';
        if (KIND === 'income') {
          tr.setAttribute('data-paid', j.paid || 0);
          syncIncomeRow(tr, false);
        } else if (sel) {
          sel.checked = false;
        }
        msg('ok', 'সেভ হয়েছে ✓');
      } else {
        amt.value = prev || '';
        msg('err', (j && j.error) || 'সংরক্ষণ ব্যর্থ — আবার চেষ্টা করুন।');
      }
      recount();
    }).catch(function () {
      busy[tr] = null;
      tr.style.opacity = '';
      amt.value = prev || '';
      msg('err', 'সার্ভার/নেটওয়ার্ক সমস্যা — পুরনো অবস্থা ফিরিয়ে এনেছি।');
      recount();
    });
  }

  form.addEventListener('input', function (ev) {
    var t = ev.target;
    if (t && t.classList && t.classList.contains('acc-amt')) {
      var tr = trOf(t);
      syncIncomeRow(tr, false);
      recount();
    }
  });
  form.addEventListener('change', function (ev) {
    var t = ev.target;
    if (!t || MODE !== 'single') return;
    if (t.classList.contains('acc-amt')) {
      markOne(trOf(t));
    } else if (t.classList.contains('acc-sel') && t.checked) {
      var tr = trOf(t);
      if (KIND === 'expense') markOne(tr);
    }
  });

  // ---- বাল্ক টুলবার ----
  form.querySelectorAll('[data-all]').forEach(function (b) {
    b.addEventListener('click', function () {
      var mode = b.getAttribute('data-all');
      form.querySelectorAll('tr.acc-row').forEach(function (tr) {
        var s = selOf(tr);
        if (s) s.checked = (mode === 'tick');
      });
      recount();
    });
  });
  var baqiBtn = form.querySelector('[data-baqi]');
  if (baqiBtn) baqiBtn.addEventListener('click', function () {
    form.querySelectorAll('tr.acc-row').forEach(function (tr) {
      var exp = Number(tr.getAttribute('data-exp')) || 0;
      var paid = Number(tr.getAttribute('data-paid')) || 0;
      var due = Math.max(0, exp - paid);
      var a = amtOf(tr), s = selOf(tr);
      if (due > 0) {
        if (a) a.value = due;
        if (s) s.checked = true;
      }
      syncIncomeRow(tr, true);
    });
    recount();
  });
  var gEl = el('acc-global');
  var gBtn = el('acc-global-apply');
  if (gBtn && gEl) gBtn.addEventListener('click', function () {
    var v = Number(gEl.value) || 0;
    if (v <= 0) { msg('err', 'আগে টাকার পরিমাণ লিখুন।'); return; }
    form.querySelectorAll('tr.acc-row').forEach(function (tr) {
      var a = amtOf(tr), s = selOf(tr);
      if (a) a.value = v;
      if (s) s.checked = true;
      syncIncomeRow(tr, true);
    });
    recount();
  });

  // ---- কীবোর্ড ----
  var amts = null;
  form.addEventListener('keydown', function (ev) {
    var t = ev.target;
    if (!t || !t.classList || !t.classList.contains('acc-amt')) {
      if ((ev.ctrlKey || ev.metaKey) && (ev.key === 's' || ev.key === 'S')) {
        ev.preventDefault();
        if (!el('acc-save').disabled) form.submit();
      }
      return;
    }
    var tr = trOf(t);
    if (ev.key === 'ArrowDown' || ev.key === 'ArrowUp') {
      ev.preventDefault();
      if (!amts) amts = Array.prototype.slice.call(form.querySelectorAll('.acc-amt'));
      var nxt = amts[amts.indexOf(t) + (ev.key === 'ArrowDown' ? 1 : -1)];
      if (nxt) nxt.focus();
      return;
    }
    if (ev.ctrlKey || ev.metaKey || ev.altKey) return;
    if (ev.key === 'Enter') {
      ev.preventDefault();
      if (!el('acc-save').disabled) form.submit();
      return;
    }
    if (ev.key === ' ' || ev.key === 'Spacebar') {
      ev.preventDefault();
      var s = selOf(tr); if (s) s.checked = !s.checked;
      recount();
      return;
    }
    // অঙ্ক-কী (০–৯) ও Backspace কখনো আটকানো হয় না — টাইপ করা টাকা মুছে যেত।
    // মুছতে চাইলে Esc; বাকিটা ব্রাউজারের স্বাভাবিক সম্পাদনা।
    if (ev.key === 'Escape') {
      ev.preventDefault();
      t.value = '';
      syncIncomeRow(tr, false);
      recount();
    }
  });

  recount();
})();
</script>
<?php endif; ?>
<?php layout_footer(); ?>
