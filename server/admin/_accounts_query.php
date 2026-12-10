<?php
/**
 * admin/_accounts_query.php — হিসাব (জমা · খরচ · ব্যালেন্স) নিয়ে সব লজিক এক জায়গায়।
 *
 * `account_entry.php` (এন্ট্রি), `account_report.php` (রিপোর্ট) ও API — তিনটিই
 * এখানেকার ফাংশন ডাকে (হাজিরার `_attendance_query.php`-র মডেল হুবহু)।
 *
 * পরিকল্পনা: PLAN-ACCOUNTS-2026-11-19.md (ধাপ ১)।
 *
 * নিরাপত্তা:
 *   * কলাম-নাম/অর্ডার কখনো ইউজার-ইনপুট নয় — সব স্থির বা allow-list।
 *   * সব মান prepared statement-এ; তারিখ ছাড়া কিছুই সোজা SQL-এ যায় না।
 *   * ব্যালেন্স কখনো সংরক্ষিত কলাম নয় — Σ(অ-void জমা) − Σ(অ-void খরচ)।
 *   * void হলে সারি মোছে না; ব্যালেন্স/বাকি থেকে বাদ পড়ে।
 */
declare(strict_types=1);

// ----------------------------------------------------------------- তারিখ ------
/** 'YYYY-MM-DD' যাচাই (হাজিরার নিয়ম হুবহু); 'today' গ্রহণযোগ্য। ভুল হলে null। */
function accounts_valid_date(string $d): ?string
{
    $d = trim($d);
    if ($d === '') {
        return null;
    }
    if ($d === 'today') {
        return date('Y-m-d');
    }
    $t = DateTime::createFromFormat('Y-m-d', $d);
    return ($t instanceof DateTime && $t->format('Y-m-d') === $d) ? $d : null;
}

/** টাকা-ফরম্যাট: পূর্ণ সংখ্যায় দশমিক নেই; হাজারে কমা। প্যানেল/রিপোর্ট/API একই। */
function accounts_money($v): string
{
    $v = (float)$v;
    return number_format($v, abs($v - round($v)) < 0.005 ? 0 : 2);
}

/** acc_* টেবিল ও প্রয়োজনীয় কলাম বসেছে কি? না হলে পেজ «আপডেট বাকি» দেখায়, API 503 দেয়। */
function accounts_tables_ready(): bool
{
    static $ok = null;
    if ($ok !== null) {
        return $ok;
    }
    try {
        // ১. acc_entries আছে এবং নতুন 'kind' কলাম আছে কিনা
        $r1 = db()->query("SHOW COLUMNS FROM acc_entries LIKE 'kind'");
        if (!$r1 || $r1->num_rows === 0) {
            return $ok = false;
        }
        // ২. acc_accounts আছে কি না
        $r2 = db()->query("SHOW TABLES LIKE 'acc\\_accounts'");
        if (!$r2 || $r2->num_rows === 0) {
            return $ok = false;
        }
        // ৩. acc_categories আছে কি না
        $r3 = db()->query("SHOW TABLES LIKE 'acc\\_categories'");
        if (!$r3 || $r3->num_rows === 0) {
            return $ok = false;
        }
        // ৪. acc_campaigns আছে কি না
        $r4 = db()->query("SHOW TABLES LIKE 'acc\\_campaigns'");
        if (!$r4 || $r4->num_rows === 0) {
            return $ok = false;
        }
        $ok = true;
    } catch (Throwable $e) {
        $ok = false;
    }
    return $ok;
}

// ------------------------------------------------------------------ খাত ------
/** খাত-তালিকা: kind='' দিলে ['income'=>[…], 'expense'=>[…]]; নইলে শুধু সেই kind। */
function accounts_categories(string $kind = ''): array
{
    $kind = ($kind === 'expense' || $kind === 'income') ? $kind : '';
    if ($kind === '') {
        return [
            'income'  => accounts_categories('income'),
            'expense' => accounts_categories('expense'),
        ];
    }
    if (!accounts_tables_ready()) {
        return [];
    }
    try {
        $st = db()->prepare(
            'SELECT id, kind, name, is_active FROM acc_categories
              WHERE kind = ? ORDER BY sort, name');
        $st->bind_param('s', $kind);
        $st->execute();
        return $st->get_result()->fetch_all(MYSQLI_ASSOC);
    } catch (Throwable $e) {
        error_log('accounts_categories: ' . $e->getMessage());
        return [];
    }
}

/** নতুন খাত যোগ (একই নাম+friendly হলে বিদ্যমান id ফেরত)। */
function accounts_category_add(string $kind, string $name): array
{
    $kind = ($kind === 'expense') ? 'expense' : 'income';
    $name = trim($name);
    if ($name === '' || mb_strlen($name) > 150) {
        return ['ok' => false, 'error' => 'খাতের নাম দিন (১৫০ অক্ষরের কম)।'];
    }
    $st = db()->prepare(
        'INSERT INTO acc_categories (kind, name, sort) VALUES (?, ?, 0)
         ON DUPLICATE KEY UPDATE id = LAST_INSERT_ID(id)');
    $st->bind_param('ss', $kind, $name);
    $st->execute();
    return ['ok' => true, 'id' => (int)db()->insert_id, 'kind' => $kind, 'name' => $name];
}

/** category_id-র kind (income/expense); না মিললে ''। */
function accounts_category_kind(int $id): string
{
    $st = db()->prepare('SELECT kind FROM acc_categories WHERE id = ? LIMIT 1');
    $st->bind_param('i', $id);
    $st->execute();
    $r = $st->get_result()->fetch_assoc();
    return $r ? (string)$r['kind'] : '';
}

// -------------------------------------------------------------- ফিল্টার ------
/** $_GET/$_POST থেকে নিরাপদ ফিল্টার — সব মান সীমিত ও যাচাইকৃত। */
function accounts_filter(array $get): array
{
    $tab = (string)($get['tab'] ?? '');
    if ($tab !== 'expense' && $tab !== 'records') {
        $tab = 'income';
    }
    $class = trim((string)($get['class'] ?? ''));
    if (mb_strlen($class) > 190) {
        $class = mb_substr($class, 0, 190);
    }
    $forik = trim((string)($get['forik'] ?? ''));
    if ($forik !== '' && $forik !== 'none' && mb_strlen($forik) > 32) {
        $forik = '';
    }
    $q = trim((string)($get['q'] ?? ''));
    if (mb_strlen($q) > 64) {
        $q = mb_substr($q, 0, 64);
    }
    $mode = ((string)($get['mode'] ?? '')) === 'single' ? 'single' : 'bulk';
    $category = (int)($get['category'] ?? 0);
    $campaign = (int)($get['campaign'] ?? 0);
    $from = accounts_valid_date((string)($get['from'] ?? '')) ?? date('Y-m-01');
    $to   = accounts_valid_date((string)($get['to'] ?? '')) ?? date('Y-m-d');
    if ($from > $to) {
        $sw = $from; $from = $to; $to = $sw;
    }
    return ['tab' => $tab, 'class' => $class, 'forik' => $forik, 'q' => $q,
            'mode' => $mode, 'category' => $category, 'campaign' => $campaign,
            'from' => $from, 'to' => $to];
}

/** ফিল্টার ধরে URL-কোয়েরি ('?' সহিত; খালি বাদ)। */
function accounts_keep_qs(array $f, array $over = []): string
{
    $q = array_merge([
        'tab'      => (string)($f['tab'] ?? ''),
        'class'    => (string)($f['class'] ?? ''),
        'forik'    => (string)($f['forik'] ?? ''),
        'q'        => (string)($f['q'] ?? ''),
        'mode'     => (string)($f['mode'] ?? ''),
        'category' => (int)($f['category'] ?? 0) > 0 ? (string)$f['category'] : '',
        'campaign' => (int)($f['campaign'] ?? 0) > 0 ? (string)$f['campaign'] : '',
        'from'     => (string)($f['from'] ?? ''),
        'to'       => (string)($f['to'] ?? ''),
    ], $over);
    $q = array_filter($q, static fn($v) => $v !== '' && $v !== null && $v !== 0 && $v !== '0');
    return $q ? '?' . http_build_query($q) : '';
}

// -------------------------------------------------------- ক্লাস/ফরিক ------
/** ক্লাস-তালিকা + প্রতি ক্লাসে ছাত্র-সংখ্যা (হাজিরার ক্রম হুবহু)। */
function accounts_class_options(): array
{
    $res = db()->query(
        "SELECT class_name, COUNT(*) AS total
           FROM students
          WHERE deleted_at IS NULL AND status = 'active'
            AND class_name IS NOT NULL AND class_name <> ''
          GROUP BY class_name
          ORDER BY MIN(CAST(NULLIF(class_level,'') AS UNSIGNED)) IS NULL,
                   MIN(CAST(NULLIF(class_level,'') AS UNSIGNED)), class_name");
    return $res ? $res->fetch_all(MYSQLI_ASSOC) : [];
}

/** নির্বাচিত ক্লাসের ফরিক-তালিকা (খালি ফরিক আলাদা 'none' অপশনে)। */
function accounts_forik_options(string $class): array
{
    if ($class === '') {
        return [];
    }
    $st = db()->prepare(
        "SELECT forik_no, COUNT(*) AS total
           FROM students
          WHERE deleted_at IS NULL AND status = 'active' AND class_name = ?
            AND forik_no IS NOT NULL AND forik_no <> ''
          GROUP BY forik_no
          ORDER BY CAST(NULLIF(forik_no,'') AS UNSIGNED), forik_no");
    $st->bind_param('s', $class);
    $st->execute();
    return $st->get_result()->fetch_all(MYSQLI_ASSOC);
}

/** ক্লাস+ফরিকের জিম্মাদার শিক্ষক (teachers থেকে) — নাম+মোবাইল; না পেলে null। */
function accounts_custodian(string $class, string $forik): ?array
{
    if ($class === '') {
        return null;
    }
    $st = db()->prepare(
        'SELECT name_bn, name_en, mobile FROM teachers
          WHERE class_name = ? AND forik = ? LIMIT 1');
    $st->bind_param('ss', $class, $forik);
    $st->execute();
    $r = $st->get_result()->fetch_assoc();
    if (!$r) {
        return null;
    }
    $name = trim((string)($r['name_bn'] ?? ''));
    if ($name === '') {
        $name = trim((string)($r['name_en'] ?? ''));
    }
    return ['name' => $name, 'mobile' => (string)($r['mobile'] ?? '')];
}

// ------------------------------------------------------------- রুম/তহবিল ------
/** ক্লাস(+ফরিক) ধরে রুম-খাতা নিশ্চিত করে id ফেরত (নতুন হলে তৈরি)। */
function accounts_room_ensure(string $class, string $forik, ?string $custodian): int
{
    $class  = trim($class);
    $forik  = trim($forik);
    $name   = $class !== '' ? $class : 'রুম';
    if ($forik !== '') {
        $name .= ' • ফরিক ' . $forik;
    }
    $st = db()->prepare(
        "INSERT INTO acc_accounts (kind, class_name, forik_no, name, custodian_name)
         VALUES ('room', ?, ?, ?, ?)
         ON DUPLICATE KEY UPDATE id = LAST_INSERT_ID(id),
                                 custodian_name = COALESCE(VALUES(custodian_name), custodian_name)");
    $st->bind_param('ssss', $class, $forik, $name, $custodian);
    $st->execute();
    return (int)db()->insert_id;
}

/** কেন্দ্রীয় তহবিলের id (একটি মাত্র; না থাকলে তৈরি)। */
function accounts_fund_id(): int
{
    $st = db()->prepare(
        "INSERT INTO acc_accounts (kind, class_name, forik_no, name)
         VALUES ('fund', '', '', 'কেন্দ্রীয় তহবিল')
         ON DUPLICATE KEY UPDATE id = LAST_INSERT_ID(id)");
    $st->execute();
    return (int)db()->insert_id;
}

// ---------------------------------------------------- চাঁদা (campaign) ------
/** ক্লাস/ফরিক-স্কোপে খোলা চাঁদার তালিকা (রিপোর্ট/এন্ট্রির ড্রপডাউন)। */
function accounts_campaign_options(): array
{
    if (!accounts_tables_ready()) {
        return [];
    }
    try {
        $res = db()->query(
            "SELECT c.id, c.category_id, c.title, c.default_amount, c.scope,
                    c.class_name, c.forik_no, c.starts_on, c.ends_on,
                    c.is_closed, cat.name AS category_name
               FROM acc_campaigns c
               LEFT JOIN acc_categories cat ON cat.id = c.category_id
              ORDER BY c.is_closed, c.id DESC");
        return $res ? $res->fetch_all(MYSQLI_ASSOC) : [];
    } catch (Throwable $e) {
        error_log('accounts_campaign_options: ' . $e->getMessage());
        return [];
    }
}

/** একক চাঁদা (নেইলে null)। */
function accounts_campaign(int $id): ?array
{
    if ($id <= 0 || !accounts_tables_ready()) {
        return null;
    }
    try {
        $st = db()->prepare('SELECT * FROM acc_campaigns WHERE id = ? LIMIT 1');
        $st->bind_param('i', $id);
        $st->execute();
        $r = $st->get_result()->fetch_assoc();
        return $r ?: null;
    } catch (Throwable $e) {
        error_log('accounts_campaign: ' . $e->getMessage());
        return null;
    }
}

/** চাঁদায় একটি ছাত্রের প্রত্যাশিত টাকা: ব্যতিক্রম-হার → চাঁদার ডিফল্ট। */
function accounts_campaign_expected(int $campaignId, float $default, string $dakhila, array $overrides): float
{
    return isset($overrides[$dakhila]) ? (float)$overrides[$dakhila] : $default;
}

/** চাঁদার ব্যতিক্রম-হার (অ্যাপ-ক্যাশে/রিপোর্ট); campaign=0 দিলে সব। */
function accounts_campaign_students(int $campaignId = 0): array
{
    if ($campaignId > 0) {
        $st = db()->prepare(
            'SELECT campaign_id, dakhila, expected_amount
               FROM acc_campaign_students WHERE campaign_id = ?
              ORDER BY campaign_id, CAST(dakhila AS UNSIGNED), dakhila');
        $st->bind_param('i', $campaignId);
    } else {
        $st = db()->prepare(
            'SELECT campaign_id, dakhila, expected_amount
               FROM acc_campaign_students
              ORDER BY campaign_id, CAST(dakhila AS UNSIGNED), dakhila');
    }
    $st->execute();
    return $st->get_result()->fetch_all(MYSQLI_ASSOC);
}

// -------------------------------------------------------------- রুম-তালিকা ------
/** রুম/তহবিল-তালিকা (ক্লাস/ফরিক স্কোপ) + সর্বকালীন ব্যালেন্স। অ্যাপ-ক্যাশে/রিপোর্ট। */
function accounts_list(array $f): array
{
    if (!accounts_tables_ready()) {
        return [];
    }
    try {
        $where  = ['1 = 1'];
        $params = [];
        $types  = '';
        if (($f['class'] ?? '') !== '') {
            $where[] = 'a.class_name = ?';
            $params[] = $f['class'];
            $types .= 's';
            if (($f['forik'] ?? '') === 'none') {
                $where[] = "(a.forik_no IS NULL OR a.forik_no = '')";
            } elseif (($f['forik'] ?? '') !== '') {
                $where[] = 'a.forik_no = ?';
                $params[] = $f['forik'];
                $types .= 's';
            }
        }
        $st = db()->prepare(
            "SELECT a.id, a.kind, a.name, a.class_name, a.forik_no, a.custodian_name,
                    COALESCE(SUM(CASE WHEN e.kind = 'income'  THEN e.amount ELSE 0 END), 0)
                  - COALESCE(SUM(CASE WHEN e.kind = 'expense' THEN e.amount ELSE 0 END), 0) AS balance
               FROM acc_accounts a
               LEFT JOIN acc_entries e ON e.account_id = a.id AND e.voided_at IS NULL
              WHERE " . implode(' AND ', $where) . "
              GROUP BY a.id, a.kind, a.name, a.class_name, a.forik_no, a.custodian_name
              ORDER BY a.kind, a.class_name, a.forik_no, a.name");
        if ($params) {
            $st->bind_param($types, ...$params);
        }
        $st->execute();
        return $st->get_result()->fetch_all(MYSQLI_ASSOC);
    } catch (Throwable $e) {
        error_log('accounts_list: ' . $e->getMessage());
        return [];
    }
}

// ------------------------------------------------------------- রোস্টার ------
/**
 * ছাত্র-তালিকা + প্রত্যাশিত/জমা/বাকি।
 *
 *   * campaign > 0 → প্রত্যাশিত = চাঁদার হার (ব্যতিক্রম-হারে ওভাররাইড), জমা =
 *     ওই চাঁদায় অ-void জমার যোগ (সর্বকালীন), বাকি = max(0, প্রত্যাশিত − জমা)।
 *   * campaign = 0 → প্রত্যাশিত/বাকি নেই; জমা = নির্বাচিত খাতে আজকের জমা।
 */
function accounts_roster(array $f): array
{
    if (!accounts_tables_ready()) {
        return [];
    }
    try {
        $where  = ['s.deleted_at IS NULL', "s.status = 'active'"];
    $params = [];
    $types  = '';
    if ($f['class'] !== '') {
        $where[] = 's.class_name = ?';
        $params[] = $f['class'];
        $types .= 's';
    }
    if ($f['forik'] === 'none') {
        $where[] = "(s.forik_no IS NULL OR s.forik_no = '')";
    } elseif ($f['forik'] !== '') {
        $where[] = 's.forik_no = ?';
        $params[] = $f['forik'];
        $types .= 's';
    }
    if ($f['q'] !== '') {
        $like = '%' . str_replace(['%', '_'], ['\\%', '\\_'], $f['q']) . '%';
        $where[] = '(s.dakhila LIKE ? OR s.stu_name LIKE ? OR s.stu_name_en LIKE ?'
                 . ' OR s.father_name LIKE ? OR s.forik_no LIKE ? OR s.guardian_mobile LIKE ?)';
        $types .= str_repeat('s', 6);
        for ($i = 0; $i < 6; $i++) {
            $params[] = $like;
        }
    }
    $st = db()->prepare(
        'SELECT s.dakhila, s.stu_name, s.class_name, s.forik_no, s.guardian_mobile
           FROM students s
          WHERE ' . implode(' AND ', $where) . '
          ORDER BY ' . sql_class_forik_order('s.class_name', 's.forik_no') . ',
                   CAST(s.dakhila AS UNSIGNED), s.dakhila');
    if ($params) {
        $st->bind_param($types, ...$params);
    }
    $st->execute();
    $rows = $st->get_result()->fetch_all(MYSQLI_ASSOC);
    if (!$rows) {
        return [];
    }

    $campaignId = (int)$f['campaign'];
    $paid = [];
    $expected = [];
    $default = 0.0;
    $overrides = [];

    if ($campaignId > 0) {
        $c = accounts_campaign($campaignId);
        $default = $c ? (float)$c['default_amount'] : 0.0;
        $ost = db()->prepare('SELECT dakhila, expected_amount FROM acc_campaign_students WHERE campaign_id = ?');
        $ost->bind_param('i', $campaignId);
        $ost->execute();
        foreach ($ost->get_result()->fetch_all(MYSQLI_ASSOC) as $r) {
            $overrides[(string)$r['dakhila']] = (float)$r['expected_amount'];
        }
        $pst = db()->prepare(
            "SELECT dakhila, COALESCE(SUM(amount),0) AS paid
               FROM acc_entries
              WHERE kind = 'income' AND voided_at IS NULL AND campaign_id = ?
              GROUP BY dakhila");
        $pst->bind_param('i', $campaignId);
        $pst->execute();
        foreach ($pst->get_result()->fetch_all(MYSQLI_ASSOC) as $r) {
            $paid[(string)$r['dakhila']] = (float)$r['paid'];
        }
    } elseif ((int)$f['category'] > 0) {
        $pst = db()->prepare(
            "SELECT dakhila, COALESCE(SUM(amount),0) AS paid
               FROM acc_entries
              WHERE kind = 'income' AND voided_at IS NULL
                AND entry_date = ? AND category_id = ?
              GROUP BY dakhila");
        $d = date('Y-m-d');
        $cat = (int)$f['category'];
        $pst->bind_param('si', $d, $cat);
        $pst->execute();
        foreach ($pst->get_result()->fetch_all(MYSQLI_ASSOC) as $r) {
            $paid[(string)$r['dakhila']] = (float)$r['paid'];
        }
    }

    $today = date('Y-m-d');
    foreach ($rows as &$r) {
        $dk = (string)$r['dakhila'];
        $got = $paid[$dk] ?? 0.0;
        $exp = 0.0;
        $due = null;
        if ($campaignId > 0) {
            $exp = accounts_campaign_expected($campaignId, $default, $dk, $overrides);
            $due = max(0.0, $exp - $got);
        }
        $r['expected'] = $exp;
        $r['paid'] = $got;
        $r['due'] = $due;
        $r['row_date'] = $today;
    }
    unset($r);
    return $rows;
    } catch (Throwable $e) {
        error_log('accounts_roster error: ' . $e->getMessage());
        return [];
    }
}

// ---------------------------------------------------------------- সেভ ------
/**
 * জমা/খরচ সেভ (ট্রানজেকশনে)। প্রতিটি সারি:
 *   ['kind'=>'income'|'expense', 'dakhila'=>…, 'category_id'=>int,
 *    'campaign_id'=>int|null, 'amount'=>float, 'note'=>…, 'class'=>…, 'forik'=>…]
 * ফেরত: ['saved'=>n, 'skipped'=>n, 'errors'=>[সারি-ইনডেক্স=>বার্তা], 'ids'=>[…] ]
 *
 *   * income: ছাত্র সক্রিয় কি যাচাই → তার নিজের class/forik থেকে রুম (স্ন্যাপশট)।
 *   * expense: নির্বাচিত class/forik → রুম; class খালি হলে কেন্দ্রীয় তহবিল।
 *   * বন্ধ চাঁদায় নতুন জমা বসে না۔
 */
function accounts_save(array $rows, ?string $userId, ?string $date = null): array
{
    $date = accounts_valid_date((string)$date) ?? date('Y-m-d');
    $out  = ['saved' => 0, 'skipped' => 0, 'errors' => [], 'ids' => []];

    // ১. ইনপুট যাচাই ও স্বাভাবিকীকরণ
    $clean = [];
    foreach ($rows as $i => $r) {
        $kind = ((string)($r['kind'] ?? '')) === 'expense' ? 'expense' : 'income';
        $categoryId = (int)($r['category_id'] ?? 0);
        $campaignId = (int)($r['campaign_id'] ?? 0);
        $amount = (float)($r['amount'] ?? 0);
        $dakhila = trim((string)($r['dakhila'] ?? ''));
        $note = trim((string)($r['note'] ?? ''));
        if (mb_strlen($note) > 190) {
            $note = mb_substr($note, 0, 190);
        }
        $class = trim((string)($r['class'] ?? ''));
        $forik = trim((string)($r['forik'] ?? ''));
        if ($forik === 'none') {
            $forik = '';   // «ফরিক ছাড়া» = ফাঁকা; নইলে ভুয়া «• ফরিক none» রুম তৈরি হয়
        }

        if ($categoryId <= 0) {
            $out['skipped']++; $out['errors'][$i] = 'খাত নির্বাচন করুন।'; continue;
        }
        if (accounts_category_kind($categoryId) !== $kind) {
            $out['skipped']++; $out['errors'][$i] = 'খাতের ধরন মেলেনি।'; continue;
        }
        if ($amount <= 0) {
            $out['skipped']++; continue;   // শূন্য/ফাঁকা — চুপচাপ বাদ
        }
        if ($kind === 'income' && $dakhila === '') {
            $out['skipped']++; $out['errors'][$i] = 'দাখিলা নেই।'; continue;
        }
        $clean[$i] = ['kind' => $kind, 'category_id' => $categoryId, 'campaign_id' => $campaignId,
                      'amount' => $amount, 'dakhila' => $dakhila, 'note' => $note,
                      'class' => $class, 'forik' => $forik];
    }
    if (!$clean) {
        return $out;
    }

    // ২. চাঁদা-যাচাই (বন্ধ হলে বাতিল)
    $campCache = [];
    foreach ($clean as $i => $r) {
        $cid = $r['campaign_id'];
        if ($cid <= 0) {
            continue;
        }
        if (!isset($campCache[$cid])) {
            $campCache[$cid] = accounts_campaign($cid);
        }
        $c = $campCache[$cid];
        if ($c === null) {
            $out['skipped']++; $out['errors'][$i] = 'চাঁদা পাওয়া যায়নি।'; unset($clean[$i]); continue;
        }
        if ((int)$c['is_closed'] === 1) {
            $out['skipped']++; $out['errors'][$i] = 'চাঁদা বন্ধ — নতুন জমা বসে না।'; unset($clean[$i]); continue;
        }
    }
    if (!$clean) {
        return $out;
    }

    // ৩. income সারির ছাত্র তথ্য (class/forik স্ন্যাপশট) একবারে
    $dks = [];
    foreach ($clean as $r) {
        if ($r['kind'] === 'income') {
            $dks[$r['dakhila']] = true;
        }
    }
    $stu = [];
    if ($dks) {
        $keys = [];
        foreach (array_keys($dks) as $dk) {
            $keys[] = "'" . db()->real_escape_string((string)$dk) . "'";
        }
        $rs = db()->query("SELECT dakhila, class_name, forik_no
                             FROM students
                            WHERE deleted_at IS NULL AND status = 'active'
                              AND dakhila IN (" . implode(',', $keys) . ')');
        while ($row = $rs->fetch_assoc()) {
            $stu[(string)$row['dakhila']] = $row;
        }
    }

    // ৪. ট্রানজেকশনে লেখা
    $ins = null;
    db()->begin_transaction();
    try {
        $ins = db()->prepare(
            'INSERT INTO acc_entries
                (entry_date, kind, category_id, campaign_id, dakhila,
                 account_id, amount, note, created_by)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)');
        foreach ($clean as $i => $r) {
            $accountId = 0;
            if ($r['kind'] === 'income') {
                if (!isset($stu[$r['dakhila']])) {
                    $out['skipped']++; $out['errors'][$i] = 'ছাত্র সক্রিয় নেই।'; continue;
                }
                $sc = (string)($stu[$r['dakhila']]['class_name'] ?? '');
                $sf = (string)($stu[$r['dakhila']]['forik_no'] ?? '');
                $cust = accounts_custodian($sc, $sf);
                $accountId = accounts_room_ensure($sc, $sf, $cust ? $cust['name'] : null);
            } else {
                if ($r['class'] !== '') {
                    $cust = accounts_custodian($r['class'], $r['forik']);
                    $accountId = accounts_room_ensure($r['class'], $r['forik'], $cust ? $cust['name'] : null);
                } else {
                    $accountId = accounts_fund_id();
                }
            }
            $campaignId = $r['campaign_id'] > 0 ? $r['campaign_id'] : null;
            $kind = $r['kind'];
            $cat = $r['category_id'];
            $amt = $r['amount'];
            $note = $r['note'];
            $dk = $r['kind'] === 'income' ? $r['dakhila'] : '';
            $ins->bind_param('ssiisidss', $date, $kind, $cat, $campaignId,
                             $dk, $accountId, $amt, $note, $userId);
            $ins->execute();
            $out['saved']++;
            $out['ids'][$i] = (int)db()->insert_id;
        }
        db()->commit();
    } catch (Throwable $e) {
        db()->rollback();
        $out['errors']['_'] = $e->getMessage();
        $out['saved'] = 0;
    }
    return $out;
}

/** একটি এন্ট্রি void (সারি মোছে না)। ফেরত: ['ok'=>bool, 'error'=>?]। */
function accounts_void(int $id, ?string $userId, string $reason): array
{
    if ($id <= 0) {
        return ['ok' => false, 'error' => 'এন্ট্রি পাওয়া যায়নি।'];
    }
    $reason = trim($reason);
    if (mb_strlen($reason) > 190) {
        $reason = mb_substr($reason, 0, 190);
    }
    $st = db()->prepare(
        'UPDATE acc_entries SET voided_at = NOW(), voided_by = ?, void_reason = ?
          WHERE id = ? AND voided_at IS NULL');
    $st->bind_param('ssi', $userId, $reason, $id);
    $st->execute();
    if ($st->affected_rows === 0) {
        return ['ok' => false, 'error' => 'আগেই বাতিল, অথবা এন্ট্রি নেই।'];
    }
    return ['ok' => true, 'error' => null];
}

// -------------------------------------------------------------- রেকর্ড ------
/** ক্লাস/ফরিক-স্কোপে সাম্প্রতিক এন্ট্রি (জমা+খরচ) — রেকর্ড ট্যাবের জন্য। */
function accounts_recent(array $f, int $limit = 200): array
{
    if (!accounts_tables_ready()) {
        return [];
    }
    try {
        $where  = ['1 = 1'];
        $params = [];
        $types  = '';
        $joinScope = '';
        if ($f['class'] !== '') {
            $joinScope = ' AND a.class_name = ?';
            $params[] = $f['class'];
            $types .= 's';
            if ($f['forik'] === 'none') {
                $joinScope .= " AND (a.forik_no IS NULL OR a.forik_no = '')";
            } elseif ($f['forik'] !== '') {
                $joinScope .= ' AND a.forik_no = ?';
                $params[] = $f['forik'];
                $types .= 's';
            }
        }
        if ($f['tab'] === 'expense') {
            $where[] = "e.kind = 'expense'";
        } elseif ($f['tab'] === 'income') {
            $where[] = "e.kind = 'income'";
        }
        $q = "SELECT e.id, e.entry_date, e.kind, e.amount, e.note, e.dakhila,
                     e.voided_at, e.void_reason, e.created_at,
                     c.name AS category_name,
                     a.name AS account_name, a.class_name, a.forik_no,
                     s.stu_name
                FROM acc_entries e
                JOIN acc_accounts a ON a.id = e.account_id
                LEFT JOIN acc_categories c ON c.id = e.category_id
                LEFT JOIN students s ON s.dakhila = e.dakhila
               WHERE " . implode(' AND ', $where) . $joinScope . "
               ORDER BY e.id DESC LIMIT " . max(1, min(500, $limit));
        $st = db()->prepare($q);
        if ($params) {
            $st->bind_param($types, ...$params);
        }
        $st->execute();
        return $st->get_result()->fetch_all(MYSQLI_ASSOC);
    } catch (Throwable $e) {
        error_log('accounts_recent: ' . $e->getMessage());
        return [];
    }
}

/**
 * তারিখ-রেঞ্জ + স্কোপ (ক্লাস/ফরিক) + kind/খাত/চাঁদা ফিল্টারে এন্ট্রি — void বাদ।
 * অ্যাপ-পুল (`accounts_pull.php`)-এর জন্য; রিপোর্টও পুনর্ব্যবহার করতে পারে।
 * $f-এ দরকার: from, to, class, forik, kind('' | income | expense), category, campaign।
 * ফেরত: সর্বশেষ আগে, সর্বোচ্চ $limit সারি (≤৫০০০ বলবৎ)।
 */
function accounts_entries(array $f, int $limit = 2000): array
{
    $where  = ['e.voided_at IS NULL'];
    $params = [];
    $types  = '';

    if (($f['from'] ?? '') !== '' && ($f['to'] ?? '') !== '') {
        $where[]  = 'e.entry_date BETWEEN ? AND ?';
        $params[] = (string)$f['from'];
        $params[] = (string)$f['to'];
        $types   .= 'ss';
    }
    if (($f['kind'] ?? '') === 'income' || ($f['kind'] ?? '') === 'expense') {
        $where[]  = 'e.kind = ?';
        $params[] = (string)$f['kind'];
        $types   .= 's';
    }
    if ((int)($f['category'] ?? 0) > 0) {
        $where[]  = 'e.category_id = ?';
        $params[] = (int)$f['category'];
        $types   .= 'i';
    }
    if ((int)($f['campaign'] ?? 0) > 0) {
        $where[]  = 'e.campaign_id = ?';
        $params[] = (int)$f['campaign'];
        $types   .= 'i';
    }
    // স্কোপ (ক্লাস/ফরিক) SQL-এর শেষে বসে — তাই প্যারামও শেষেই যোগ হয় (ক্রম মেলে)।
    $scope = accounts_scope_sql('a', $f, $params, $types);

    $limit = max(1, min(5000, $limit));
    $st = db()->prepare(
        "SELECT e.id, e.entry_date, e.kind, e.category_id, e.campaign_id,
                e.dakhila, e.account_id, e.amount, e.note, e.created_at,
                c.name AS category_name,
                a.name AS account_name, a.class_name, a.forik_no,
                s.stu_name
           FROM acc_entries e
           JOIN acc_accounts a ON a.id = e.account_id
           LEFT JOIN acc_categories c ON c.id = e.category_id
           LEFT JOIN students s ON s.dakhila = e.dakhila
          WHERE " . implode(' AND ', $where) . $scope . "
          ORDER BY e.entry_date DESC, e.id DESC
          LIMIT $limit");
    if ($params) {
        $st->bind_param($types, ...$params);
    }
    $st->execute();
    return $st->get_result()->fetch_all(MYSQLI_ASSOC);
}

// --------------------------------------------------- সারাংশ ও ব্যালেন্স ------
/**
 * স্কোপ-শর্ত (ক্লাস/ফরিক) alias-ভিত্তিক তৈরি করে; by-ref প্যারাম/টাইপে যোগ করে।
 * ফেরত: ' AND a.class_name = ? …' (স্কোপ না থাকলে '')। alias কখনো ইউজার-ইনপুট নয়।
 */
function accounts_scope_sql(string $alias, array $f, array &$params, string &$types): string
{
    if (($f['class'] ?? '') === '') {
        return '';
    }
    $sql = " AND $alias.class_name = ?";
    $params[] = $f['class'];
    $types .= 's';
    if (($f['forik'] ?? '') === 'none') {
        $sql .= " AND ($alias.forik_no IS NULL OR $alias.forik_no = '')";
    } elseif (($f['forik'] ?? '') !== '') {
        $sql .= " AND $alias.forik_no = ?";
        $params[] = $f['forik'];
        $types .= 's';
    }
    return $sql;
}

/**
 * তারিখ-রেঞ্জ + স্কোপে জমা/খরচ/ব্যালেন্স + ক্যাটাগরি ও রুম-ভিত্তিক ভাঙা।
 * ফেরত: ['income'=>,'expense'=>,'balance'=>,'by_category'=>[…],'by_room'=>[…]]
 */
function accounts_summary(array $f): array
{
    $empty = ['income' => 0.0, 'expense' => 0.0, 'balance' => 0.0,
              'by_category' => [], 'by_room' => []];
    if (!accounts_tables_ready()) {
        return $empty;
    }
    try {
        $scopeParams = [];
        $scopeTypes = '';
        $scopeSql = accounts_scope_sql('a', $f, $scopeParams, $scopeTypes);

        // মোট জমা/খরচ
        $params = array_merge([$f['from'], $f['to']], $scopeParams);
        $types  = 'ss' . $scopeTypes;
        $st = db()->prepare(
            "SELECT COALESCE(SUM(e.kind = 'income'), 0) AS inc_n,
                    COALESCE(SUM(CASE WHEN e.kind = 'income' THEN e.amount ELSE 0 END), 0) AS inc,
                    COALESCE(SUM(CASE WHEN e.kind = 'expense' THEN e.amount ELSE 0 END), 0) AS exp
               FROM acc_entries e JOIN acc_accounts a ON a.id = e.account_id
              WHERE e.voided_at IS NULL AND e.entry_date BETWEEN ? AND ?" . $scopeSql);
        $st->bind_param($types, ...$params);
        $st->execute();
        $t = $st->get_result()->fetch_assoc();
        $inc = (float)($t['inc'] ?? 0);
        $exp = (float)($t['exp'] ?? 0);

        // ক্যাটাগরি-ভিত্তিক
        $params = array_merge([$f['from'], $f['to']], $scopeParams);
        $st = db()->prepare(
            "SELECT c.id, c.kind, c.name,
                    COALESCE(SUM(e.amount), 0) AS total, COUNT(*) AS n
               FROM acc_entries e
               JOIN acc_categories c ON c.id = e.category_id
               JOIN acc_accounts a   ON a.id = e.account_id
              WHERE e.voided_at IS NULL AND e.entry_date BETWEEN ? AND ?" . $scopeSql . "
              GROUP BY c.id, c.kind, c.name
              ORDER BY c.kind, c.sort, c.name");
        $st->bind_param($types, ...$params);
        $st->execute();
        $byCat = $st->get_result()->fetch_all(MYSQLI_ASSOC);

        // রুম/তহবিল-ভিত্তিক (ব্যালেন্স)
        $params = array_merge([$f['from'], $f['to']], $scopeParams);
        $st = db()->prepare(
            "SELECT a.id, a.name, a.class_name, a.forik_no, a.kind AS acc_kind,
                    COALESCE(SUM(CASE WHEN e.kind = 'income'  THEN e.amount ELSE 0 END), 0) AS income,
                    COALESCE(SUM(CASE WHEN e.kind = 'expense' THEN e.amount ELSE 0 END), 0) AS expense
               FROM acc_entries e JOIN acc_accounts a ON a.id = e.account_id
              WHERE e.voided_at IS NULL AND e.entry_date BETWEEN ? AND ?" . $scopeSql . "
              GROUP BY a.id, a.name, a.class_name, a.forik_no, a.kind
              HAVING income > 0 OR expense > 0
              ORDER BY income DESC, a.name");
        $st->bind_param($types, ...$params);
        $st->execute();
        $byRoom = $st->get_result()->fetch_all(MYSQLI_ASSOC);

        return ['income' => $inc, 'expense' => $exp, 'balance' => $inc - $exp,
                'by_category' => $byCat, 'by_room' => $byRoom];
    } catch (Throwable $e) {
        error_log('accounts_summary error: ' . $e->getMessage());
        return $empty;
    }
}

/**
 * জমা/খরচ ট্রেন্ড — রেঞ্জ ৬২ দিনের কম হলে দৈনিক, নইলে মাসিক (রিপোর্ট-চার্ট)।
 * ফেরত: [['label'=>'2026-11-19'|'2026-11', 'income'=>float, 'expense'=>float], …]
 */
function accounts_trend(array $f, int $maxDaily = 62): array
{
    if (!accounts_tables_ready()) {
        return [];
    }
    try {
        $params = [];
        $types  = '';
        $scope  = accounts_scope_sql('a', $f, $params, $types);
        $days = (int)floor((strtotime($f['to']) - strtotime($f['from'])) / 86400) + 1;
        $label = $days <= $maxDaily ? 'e.entry_date' : "DATE_FORMAT(e.entry_date, '%Y-%m')";
        $args = array_merge([$f['from'], $f['to']], $params);
        $st = db()->prepare(
            "SELECT $label AS label,
                    COALESCE(SUM(CASE WHEN e.kind = 'income'  THEN e.amount ELSE 0 END), 0) AS income,
                    COALESCE(SUM(CASE WHEN e.kind = 'expense' THEN e.amount ELSE 0 END), 0) AS expense
               FROM acc_entries e JOIN acc_accounts a ON a.id = e.account_id
              WHERE e.voided_at IS NULL AND e.entry_date BETWEEN ? AND ?" . $scope . "
              GROUP BY label ORDER BY label");
        $st->bind_param('ss' . $types, ...$args);
        $st->execute();
        return $st->get_result()->fetch_all(MYSQLI_ASSOC);
    } catch (Throwable $e) {
        error_log('accounts_trend error: ' . $e->getMessage());
        return [];
    }
}

/**
 * রেঞ্জে চাঁদাভিত্তিক আদায় — রিপোর্টের «চাঁদা» ট্যাব।
 * ফেরত: [['id','title','category_name','is_closed','scope','n','collected'], …]
 */
function accounts_campaign_report(array $f): array
{
    if (!accounts_tables_ready()) {
        return [];
    }
    try {
        $params = [];
        $types  = '';
        $scope  = accounts_scope_sql('a', $f, $params, $types);
        $args = array_merge([$f['from'], $f['to']], $params);
        $st = db()->prepare(
            "SELECT c.id, c.title, c.default_amount, c.scope, c.class_name, c.forik_no,
                    c.is_closed, cat.name AS category_name,
                    COUNT(e.id) AS n, COALESCE(SUM(e.amount), 0) AS collected
               FROM acc_campaigns c
               LEFT JOIN acc_categories cat ON cat.id = c.category_id
               LEFT JOIN (SELECT e.id, e.campaign_id, e.amount
                            FROM acc_entries e JOIN acc_accounts a ON a.id = e.account_id
                           WHERE e.voided_at IS NULL AND e.kind = 'income'
                             AND e.entry_date BETWEEN ? AND ?" . $scope . ") e
                      ON e.campaign_id = c.id
              GROUP BY c.id, c.title, c.default_amount, c.scope, c.class_name, c.forik_no,
                       c.is_closed, cat.name
              ORDER BY c.is_closed, c.id DESC");
        $st->bind_param('ss' . $types, ...$args);
        $st->execute();
        return $st->get_result()->fetch_all(MYSQLI_ASSOC);
    } catch (Throwable $e) {
        error_log('accounts_campaign_report error: ' . $e->getMessage());
        return [];
    }
}

/** ড্যাশবোর্ড-কার্ড: এই মাসে জমা/খরচ/ব্যালেন্স। টেবিল না থাকলে null। */
function accounts_month_kpis(): ?array
{
    if (!accounts_tables_ready()) {
        return null;
    }
    try {
        $from = date('Y-m-01');
        $to   = date('Y-m-d');
        $st = db()->prepare(
            "SELECT COALESCE(SUM(CASE WHEN kind = 'income'  THEN amount ELSE 0 END), 0) AS inc,
                    COALESCE(SUM(CASE WHEN kind = 'expense' THEN amount ELSE 0 END), 0) AS exp
               FROM acc_entries
              WHERE voided_at IS NULL AND entry_date BETWEEN ? AND ?");
        $st->bind_param('ss', $from, $to);
        $st->execute();
        $r = $st->get_result()->fetch_assoc();
        $inc = (float)($r['inc'] ?? 0);
        $exp = (float)($r['exp'] ?? 0);
        return ['income' => $inc, 'expense' => $exp, 'balance' => $inc - $exp,
                'from' => $from, 'to' => $to];
    } catch (Throwable $e) {
        error_log('accounts_month_kpis: ' . $e->getMessage());
        return null;
    }
}

/** একটি রুম/তহবিলের ব্যালেন্স (অ-void জমা − খরচ, সর্বকালীন)। */
function accounts_account_balance(int $accountId): float
{
    if ($accountId <= 0) {
        return 0.0;
    }
    $st = db()->prepare(
        "SELECT COALESCE(SUM(CASE WHEN kind = 'income'  THEN amount ELSE 0 END), 0)
              - COALESCE(SUM(CASE WHEN kind = 'expense' THEN amount ELSE 0 END), 0) AS bal
           FROM acc_entries WHERE voided_at IS NULL AND account_id = ?");
    $st->bind_param('i', $accountId);
    $st->execute();
    return (float)($st->get_result()->fetch_assoc()['bal'] ?? 0);
}
