<?php
/**
 * admin/_attendance_query.php — ছাত্র-হাজিরার ফিল্টার, রোস্টার ও সেভ-লজিক।
 *
 * পরিকল্পনা: PLAN-ATTENDANCE.md (পর্যায় ০–১)। `attendance.php` (এন্ট্রি) এবং
 * ভবিষ্যতের `attendance_report.php` — দুটোই এখানেকার কোয়েরিই ব্যবহার করবে
 * (_teachers_query.php-র মডেলে: সব লজিক এক জায়গায়, দেখা ও এক্সপোর্ট একই)।
 *
 * নিরাপত্তা:
 *   * কলাম-নাম কখনো ইউজার-ইনপুট নয় — সব স্থির/allow-list।
 *   * সব মান prepared statement-এ; তারিখ ছাড়া কিছুই SQL-এ যায় না।
 *   * status → ['P','A','L']; 'D' হলো মুছে-ফেলার টোকেন (ডিবি ENUM-এর বাইরে,
 *     কেবল সেভ-অ্যাকশন)।
 *   * সার্চ LIKE-এর `%`/`_` escape — students.php-র প্যাটার্ন হুবহু।
 */
declare(strict_types=1);

/** স্ট্যাটাস → বাংলা লেবেল (ডিবি ENUM-এর সাথে মিল থাকতে হবে)। */
function attendance_statuses(): array
{
    return ['P' => 'উপস্থিত', 'A' => 'অনুপস্থিত', 'L' => 'ছুটি'];
}

/** মুছে-ফেলার টোকেন (সেভে পাঠানো হয়, ডিবিতে স্ট্যাটাস হিসেবে বসে না)। */
function attendance_delete_token(): string
{
    return 'D';
}

/**
 * তারিখ যাচাই: 'YYYY-MM-DD' নয়/নড়াচড়া হলে null; 'today' গ্রহণযোগ্য।
 * কোনো সীমা-নিয়ম নেই — অ্যাডমিন চাইলে পুরোনো তারিখেও হাজিরা দিতে পারবেন।
 */
function attendance_valid_date(string $d): ?string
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

/** $_GET/$_POST থেকে নিরাপদ ফিল্টার — সব মান সীমিত ও যাচাইকৃত। */
function attendance_filter(array $get): array
{
    $date = attendance_valid_date((string)($get['date'] ?? '')) ?? date('Y-m-d');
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
    // এন্ট্রি-মোড: 'single' (প্রতি ক্লিকে সঙ্গে সঙ্গে সেভ) বা 'bulk' (ডিফল্ট —
    // জমিয়ে একটিই POST; পরিকল্পনা §৫.২/§৫.৩)। অজানা মান নিরাপদে বাল্ক।
    $mode = (string)($get['mode'] ?? '');
    if ($mode !== 'single') {
        $mode = 'bulk';
    }
    return ['date' => $date, 'class' => $class, 'forik' => $forik,
            'q' => $q, 'mode' => $mode];
}

/** ফিল্টার ধরে URL বানানো — ফেরত '?' সহিত, সব খালি হলে খালি স্ট্রিং। */
function attendance_keep_qs(array $f, array $over = []): string
{
    $q = array_merge([
        'date'  => (string)($f['date'] ?? ''),
        'class' => (string)($f['class'] ?? ''),
        'forik' => (string)($f['forik'] ?? ''),
        'q'     => (string)($f['q'] ?? ''),
        'mode'  => (string)($f['mode'] ?? ''),
    ], $over);
    $q = array_filter($q, static fn($v) => $v !== '' && $v !== null);
    return $q ? '?' . http_build_query($q) : '';
}

/**
 * ক্লাস-তালিকা + প্রতি ক্লাসে ছাত্র-সংখ্যা।
 * ক্রম ড্যাশবোর্ডের হিসাব হুবহু: ক্লাস-লেভেল (সংখ্যা) → নাম।
 */
function attendance_class_options(): array
{
    $res = db()->query(
        "SELECT class_name, COUNT(*) AS total
           FROM students
          WHERE deleted_at IS NULL AND class_name IS NOT NULL AND class_name <> ''
          GROUP BY class_name
          ORDER BY MIN(CAST(NULLIF(class_level,'') AS UNSIGNED)) IS NULL,
                   MIN(CAST(NULLIF(class_level,'') AS UNSIGNED)), class_name");
    return $res ? $res->fetch_all(MYSQLI_ASSOC) : [];
}

/**
 * নির্বাচিত ক্লাসের ফরিক-তালিকা। খালি ফরিক এখানে আসে না — সেটি আলাদা
 * অপশন 'none' (ফরিক ছাড়া) হিসেবে UI-তে বসে (teachers.php-র নিয়ম হুবহু)।
 */
function attendance_forik_options(string $class): array
{
    if ($class === '') {
        return [];
    }
    $st = db()->prepare(
        "SELECT forik_no, COUNT(*) AS total
           FROM students
          WHERE deleted_at IS NULL AND class_name = ?
            AND forik_no IS NOT NULL AND forik_no <> ''
          GROUP BY forik_no
          ORDER BY CAST(NULLIF(forik_no,'') AS UNSIGNED), forik_no");
    $st->bind_param('s', $class);
    $st->execute();
    return $st->get_result()->fetch_all(MYSQLI_ASSOC);
}

/**
 * আগের "কার্যকর তারিখ" — এই স্কোপে (ক্লাস/ফরিক) যেখানে সবচেয়ে সাম্প্রতিক
 * হাজিরা আছে $date-এর আগে। 'গত দিন থেকে কপি'-র জন্য (পরিকল্পনা §৫.৪)।
 * কোনোটিই না থাকলে null।
 */
function attendance_prev_date(string $date, string $class = '', string $forik = ''): ?string
{
    $where = ["att_date < ?", "period = ''"];
    $params = [$date];
    $types  = 's';
    if ($class !== '') {
        $where[] = 'class_name = ?';
        $params[] = $class;
        $types .= 's';
    }
    if ($forik === 'none') {
        $where[] = "(forik_no IS NULL OR forik_no = '')";
    } elseif ($forik !== '') {
        $where[] = 'forik_no = ?';
        $params[] = $forik;
        $types .= 's';
    }
    $st = db()->prepare('SELECT MAX(att_date) AS d FROM attendance WHERE ' . implode(' AND ', $where));
    $st->bind_param($types, ...$params);
    $st->execute();
    $d = (string)($st->get_result()->fetch_assoc()['d'] ?? '');
    return $d === '' ? null : $d;
}

/**
 * রোস্টার: ফিল্টার মেনে ছাত্র + সেই তারিখের আগের মার্ক (LEFT JOIN)।
 * ক্রম: ক্লাস → ফরিক (সংখ্যা হিসেবে) → দাখিলা।
 *
 * খাতা-নোট: JOIN-এর তারিখ সবচেয়ে আগের '?' — তাই বাইড-প্যারামিটারও আগে বসে।
 */
function attendance_roster(array $f): array
{
    // ফেজ ১: অন/অফ — নিষ্ক্রিয় ছাত্র রোস্টারে আসে না (পুরোনো মার্ক/রিপোর্ট অটুট)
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
    $w = implode(' AND ', $where);

    $stmt = db()->prepare(
        "SELECT s.dakhila, s.stu_name, s.class_name, s.forik_no, s.guardian_mobile,
                a.status AS prev_status, a.marked_at AS prev_at
           FROM students s
           LEFT JOIN attendance a
                  ON a.dakhila = s.dakhila AND a.att_date = ? AND a.period = ''
          WHERE $w
          ORDER BY " . sql_class_forik_order('s.class_name', 's.forik_no') . ",
                   CAST(s.dakhila AS UNSIGNED), s.dakhila");
    array_unshift($params, $f['date']);
    $stmt->bind_param('s' . $types, ...$params);
    $stmt->execute();
    return $stmt->get_result()->fetch_all(MYSQLI_ASSOC);
}

/**
 * হাজিরা সেভ (ট্রানজেকশনে)।
 *
 *   $rows = [['dakhila' => …, 'status' => 'P'|'A'|'L'|'D'], …]
 *   ফেরত: ['saved' => n, 'deleted' => n, 'skipped' => n] (+ ব্যর্থ হলে 'error')
 *
 *   * শুধু সক্রিয় (deleted_at IS NULL) ছাত্রদেরই লেখা/মুছা হয় — বাকি skipped।
 *   * class_name/forik_no স্ন্যাপশট সেভের মুহূর্তে students থেকে নেওয়া হয়
 *     (INSERT…SELECT), তাই ক্লায়েন্ট ভুল/মিথ্যা ক্লাস পাঠালেও ডিবিতে ভুল যায় না।
 *   * UNIQUE(att_date, period, dakhila) → পুনরায় মার্ক = আপডেট, ডুপ্লিকেট নয়।
 */
function attendance_save(string $date, array $rows, ?string $userId): array
{
    $date = attendance_valid_date($date) ?? '';
    if ($date === '') {
        return ['saved' => 0, 'deleted' => 0, 'skipped' => count($rows),
                'error' => 'তারিখ সঠিক নয়।'];
    }
    $allowed = array_merge(array_keys(attendance_statuses()), [attendance_delete_token()]);

    // ১. ইনপুট যাচাই — ভুল/অবৈধ সারি বাদ
    $clean = [];
    foreach ($rows as $r) {
        $dk = trim((string)($r['dakhila'] ?? ''));
        $st = (string)($r['status'] ?? '');
        if ($dk === '' || mb_strlen($dk) > 64 || !in_array($st, $allowed, true)) {
            continue;
        }
        $clean[] = ['dakhila' => $dk, 'status' => $st];
    }
    $skipped = count($rows) - count($clean);
    if (!$clean) {
        return ['saved' => 0, 'deleted' => 0, 'skipped' => $skipped];
    }

    // ২. কোন দাখিলা সত্যিই সক্রিয় ছাত্র — শুধু তাদের উপরই কাজ হবে
    $keys = [];
    foreach ($clean as $r) {
        $keys[] = "'" . db()->real_escape_string($r['dakhila']) . "'";
    }
    $exists = [];
    $rs = db()->query('SELECT dakhila FROM students
                        WHERE deleted_at IS NULL
                          AND dakhila IN (' . implode(',', $keys) . ')');
    while ($row = $rs->fetch_assoc()) {
        $exists[(string)$row['dakhila']] = true;
    }

    // ৩. ট্রানজেকশনে লেখা/মুছা
    $saved   = 0;
    $deleted = 0;
    db()->begin_transaction();
    try {
        $ins = db()->prepare(
            "INSERT INTO attendance
                    (att_date, period, dakhila, class_name, forik_no, status, marked_by)
             SELECT ?, '', s.dakhila,
                    COALESCE(NULLIF(s.class_name,''), ''),
                    COALESCE(NULLIF(s.forik_no,''), ''),
                    ?, ?
               FROM students s
              WHERE s.dakhila = ? AND s.deleted_at IS NULL
             ON DUPLICATE KEY UPDATE status   = VALUES(status),
                                     marked_by = VALUES(marked_by),
                                     marked_at = CURRENT_TIMESTAMP");
        $del = db()->prepare(
            "DELETE FROM attendance
              WHERE att_date = ? AND period = '' AND dakhila = ?");
        foreach ($clean as $r) {
            if (!isset($exists[$r['dakhila']])) {
                $skipped++;
                continue;
            }
            if ($r['status'] === attendance_delete_token()) {
                $del->bind_param('ss', $date, $r['dakhila']);
                $del->execute();
                $deleted++;
            } else {
                $st = $r['status'];
                $ins->bind_param('ssss', $date, $st, $userId, $r['dakhila']);
                $ins->execute();
                $saved++;
            }
        }
        db()->commit();
    } catch (Throwable $e) {
        db()->rollback();
        return ['saved' => 0, 'deleted' => 0, 'skipped' => $skipped + count($clean),
                'error' => $e->getMessage()];
    }
    return ['saved' => $saved, 'deleted' => $deleted, 'skipped' => $skipped];
}

// ------------------------------------------------------------------ রিপোর্ট ---
/**
 * রিপোর্ট-ফিল্টার: from/to (ডিফল্ট চলতি মাস; ≤৩৬৬ দিন, বেশি হলে `to`-র ৩৬৬ দিন
 * আগে ক্ল্যাম্প + সতর্কতা), ক্লাস/ফরিক (এন্ট্রির ফিল্টারের হুবহু নিয়ম),
 * ট্যাব (summary|matrix) ও absent (শুধু অনুপস্থিত — ম্যাট্রিক্সে)।
 */
function attendance_report_filter(array $get): array
{
    $from = attendance_valid_date((string)($get['from'] ?? '')) ?? date('Y-m-01');
    $to   = attendance_valid_date((string)($get['to'] ?? '')) ?? date('Y-m-d');
    if ($from > $to) {
        $sw = $from; $from = $to; $to = $sw;
    }
    $clamped = false;
    if ((int)floor((strtotime($to) - strtotime($from)) / 86400) > 365) {
        $from = date('Y-m-d', strtotime($to . ' -365 days'));
        $clamped = true;
    }
    $class = trim((string)($get['class'] ?? ''));
    if (mb_strlen($class) > 190) {
        $class = mb_substr($class, 0, 190);
    }
    $forik = trim((string)($get['forik'] ?? ''));
    if ($forik !== '' && $forik !== 'none' && mb_strlen($forik) > 32) {
        $forik = '';
    }
    $tab = (string)($get['tab'] ?? '');
    if ($tab !== 'matrix') {
        $tab = 'summary';
    }
    return [
        'from' => $from, 'to' => $to, 'class' => $class, 'forik' => $forik,
        'tab' => $tab, 'absent' => ((string)($get['absent'] ?? '')) === '1',
        'clamped' => $clamped,
    ];
}

/** রিপোর্টের URL-কোয়েরি ('?' সহিত; খালি সব বাদ)। */
function attendance_report_keep_qs(array $f, array $over = []): string
{
    $q = array_merge([
        'from'   => (string)($f['from'] ?? ''),
        'to'     => (string)($f['to'] ?? ''),
        'class'  => (string)($f['class'] ?? ''),
        'forik'  => (string)($f['forik'] ?? ''),
        'tab'    => (string)($f['tab'] ?? ''),
        'absent' => !empty($f['absent']) ? '1' : '',
    ], $over);
    $q = array_filter($q, static fn($v) => $v !== '' && $v !== null);
    return $q ? '?' . http_build_query($q) : '';
}

/**
 * স্কোপ-শর্ত (ক্লাস/ফরিক) — `$alias` টেবিলের class_name/forik_no কলামে বসে।
 * `$params`/`$types` রিফারেন্সে যোগ হয় (বাইড-অর্ডার: SQL-এ শর্তের ক্রমে)।
 */
function attendance_scope_sql(string $alias, string $class, string $forik,
                              array &$params, string &$types): string
{
    $parts = [];
    if ($class !== '') {
        $parts[] = "$alias.class_name = ?";
        $params[] = $class;
        $types  .= 's';
    }
    if ($forik === 'none') {
        $parts[] = "($alias.forik_no IS NULL OR $alias.forik_no = '')";
    } elseif ($forik !== '') {
        $parts[] = "$alias.forik_no = ?";
        $params[] = $forik;
        $types  .= 's';
    }
    return $parts ? implode(' AND ', $parts) : '';
}

/**
 * ক্লাসভিত্তিক সামারী (স্ন্যাপশট ক্লাস ধরে — ঐতিহাসিক রিপোর্ট স্থির থাকে)।
 * সর্বনিম্ন শতাংশ আগে, তাই "কোথায় কাজ বাকি" এক নজরে।
 */
function attendance_report_summary(array $f): array
{
    $params = [$f['from'], $f['to']];
    $types  = 'ss';
    $scope  = attendance_scope_sql('a', $f['class'], $f['forik'], $params, $types);
    $st = db()->prepare(
        "SELECT a.class_name,
                COUNT(DISTINCT a.att_date)              AS days_marked,
                COUNT(*)                                 AS marks,
                COALESCE(SUM(a.status = 'P'), 0)         AS present,
                COALESCE(SUM(a.status = 'A'), 0)         AS absent,
                COALESCE(SUM(a.status = 'L'), 0)         AS `leave`,
                ROUND(100 * SUM(a.status = 'P') / NULLIF(COUNT(*), 0), 1) AS pct
           FROM attendance a
          WHERE a.att_date BETWEEN ? AND ? AND a.period = ''"
        . ($scope !== '' ? " AND $scope" : '') . "
          GROUP BY a.class_name
          ORDER BY pct ASC, a.class_name");
    $st->bind_param($types, ...$params);
    $st->execute();
    $rows = $st->get_result()->fetch_all(MYSQLI_ASSOC);
    foreach ($rows as &$r) {
        $r['days_marked'] = (int)$r['days_marked'];
        $r['marks']  = (int)$r['marks'];
        $r['present'] = (int)$r['present'];
        $r['absent'] = (int)$r['absent'];
        $r['leave']  = (int)$r['leave'];
        $r['pct']    = (float)($r['pct'] ?? 0);
    }
    return $rows;
}

/**
 * ১৪ দিনের ট্রেন্ড ($to-তে শেষ, রেঞ্জের ভেতরে) — খালি দিনও ফেরত;
 * `pct` = দৈনিক উপস্থিতিশতাংশ, কোনো মার্ক না থাকলে null।
 */
function attendance_report_trend(array $f): array
{
    $s = max($f['from'], date('Y-m-d', strtotime($f['to'] . ' -13 days')));
    $params = [$s, $f['to']];
    $types  = 'ss';
    $scope  = attendance_scope_sql('a', $f['class'], $f['forik'], $params, $types);
    $st = db()->prepare(
        "SELECT att_date, COALESCE(SUM(status = 'P'), 0) AS p, COUNT(*) AS n
           FROM attendance a
          WHERE att_date BETWEEN ? AND ? AND period = ''"
        . ($scope !== '' ? " AND $scope" : '') . "
          GROUP BY att_date ORDER BY att_date");
    $st->bind_param($types, ...$params);
    $st->execute();
    $map = [];
    foreach ($st->get_result()->fetch_all(MYSQLI_ASSOC) as $r) {
        $map[(string)$r['att_date']] = ['p' => (int)$r['p'], 'n' => (int)$r['n']];
    }
    $out = [];
    $d = $s;
    for ($i = 0; $i < 400; $i++) {   // ≤৩৬৬+ দিনের গার্ড
        $m = $map[$d] ?? null;
        $out[] = [
            'd'   => $d,
            'p'   => $m['p'] ?? 0,
            'n'   => $m['n'] ?? 0,
            'pct' => ($m !== null && $m['n'] > 0)
                        ? round(100 * $m['p'] / $m['n'], 1) : null,
        ];
        if ($d >= $f['to']) {
            break;
        }
        $d = date('Y-m-d', strtotime($d . ' +1 day'));
    }
    return $out;
}

/**
 * ম্যাট্রিক্স-ডেটা: ছাত্র (বর্তমান ক্লাস/ফরিক-স্কোপে, ক্রমসহ) + তাদের মার্ক
 * + কলাম হিসেবে তারিখ-সেট।
 *
 *   * মার্ক দাখিলা ধরে জোড়া লাগানো হয় (স্কোপ-নিরপেক্ষ) — রোস্টার ফিল্টার করা
 *     ছাত্রই দেখাবে, গ্রুপ বর্তমান ক্লাস/ফরিকে (ফিল্টারের সাথে সামঞ্জস্য)।
 *     ক্লাস-বদলের ছাত্রে স্ন্যাপশট/বর্তমান পার্থক্য আসতে পারে — খুব কমই প্রযোজ্য;
 *     সামারী ট্যাব স্ন্যাপশট ধরে (ঐতিহাসিক সত্যতা)।
 *   * তারিখ-কলাম = যে তারিখে অন্তত একটি মার্ক আছে (সব-খালি কলাম বাদ)।
 *   * absent=1 → রেঞ্জে অন্তত একবার 'A' পাওয়া ছাত্রই থাকে।
 */
function attendance_report_matrix(array $f): array
{
    // ১. রেঞ্জের মার্ক (sparse: [dakhila][date] = status)
    $marks = [];
    $dateSet = [];
    $st = db()->prepare(
        "SELECT dakhila, att_date, status FROM attendance
          WHERE att_date BETWEEN ? AND ? AND period = ''");
    $st->bind_param('ss', $f['from'], $f['to']);
    $st->execute();
    foreach ($st->get_result()->fetch_all(MYSQLI_ASSOC) as $r) {
        $dk = (string)$r['dakhila'];
        $dt = (string)$r['att_date'];
        $marks[$dk][$dt] = (string)$r['status'];
        $dateSet[$dt] = true;
    }
    $dates = array_keys($dateSet);
    sort($dates);

    // ২. ছাত্র-তালিকা (বর্তমান স্কোপ, গ্রুপ-ক্রমে)
    $params = [];
    $types  = '';
    $scope  = attendance_scope_sql('s', $f['class'], $f['forik'], $params, $types);
    $st = db()->prepare(
        "SELECT s.dakhila, s.stu_name, s.class_name, s.forik_no
           FROM students s
          WHERE s.deleted_at IS NULL"
        . ($scope !== '' ? " AND $scope" : '') . "
          ORDER BY " . sql_class_forik_order('s.class_name', 's.forik_no') . ",
                   CAST(s.dakhila AS UNSIGNED), s.dakhila");
    if ($params) {
        $st->bind_param($types, ...$params);
    }
    $st->execute();

    // ৩. হিসাব + absent-ফিল্টার
    $rows = [];
    foreach ($st->get_result()->fetch_all(MYSQLI_ASSOC) as $r) {
        $dk  = (string)$r['dakhila'];
        $mk  = $marks[$dk] ?? [];
        $hasA = false;
        $p = 0;
        foreach ($mk as $s) {
            if ($s === 'A') { $hasA = true; }
            if ($s === 'P') { $p++; }
        }
        if ($f['absent'] && !$hasA) {
            continue;
        }
        $rows[] = [
            'dakhila'  => $dk,
            'stu_name' => (string)$r['stu_name'],
            'g_class'  => (string)$r['class_name'],
            'g_forik'  => (string)$r['forik_no'],
            'p'        => $p,
            'm'        => count($mk),
            'marks'    => $mk,
        ];
    }
    return ['dates' => $dates, 'rows' => $rows];
}


