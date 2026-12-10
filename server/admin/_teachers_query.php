<?php
/**
 * admin/_teachers_query.php — শিক্ষক-তালিকার ফিল্টার ও কোয়েরি (এক জায়গায়)।
 *
 * `teachers.php` (দেখানো) আর `teachers_export.php` (এক্সেল/CSV) — দুটোই
 * একই ফিল্টার-লজিক ব্যবহার করে, তাই যা দেখা যায় ঠিক তা-ই এক্সপোর্ট হয়।
 */
declare(strict_types=1);

/**
 * $_GET থেকে ফিল্টার তৈরি করে।
 *
 * @return array{where:string, params:array, types:string, q:string,
 *               class:string, forik:string, dept:string, photos:string,
 *               flag:string, sort:string}
 */
function teachers_filter(array $get): array
{
    $q      = trim((string)($get['q'] ?? ''));
    $class  = trim((string)($get['class'] ?? ''));
    $forik  = trim((string)($get['forik'] ?? ''));
    $dept   = trim((string)($get['dept'] ?? ''));
    $photos = (string)($get['photos'] ?? '');       // '' | yes | no | docs | nodocs
    $flag   = (string)($get['flag'] ?? '');         // '' | nophoto | nodoc | nomobile | complete | incomplete
    $sort   = (string)($get['sort'] ?? '');
    // শুধু পরিচিত কী-ই বোঝা হয় — ইউজার-ইনপুট কখনো সরাসরি SQL-এ যায় না
    if (!isset(teachers_sorts()[$sort])) {
        $sort = '';
    }

    $where  = ['1=1'];
    $params = [];
    $types  = '';

    if ($class !== '') {
        // 'none' = কেবল-বিভাগের স্টাফ (কোনো জামাতে বাঁধা নন) — মেনুতে আলাদা অপশন
        if ($class === 'none') {
            $where[] = "(t.class_name IS NULL OR t.class_name = '')";
        } else {
            $where[] = 't.class_name = ?';
            $params[] = $class;
            $types .= 's';
        }
    }
    if ($forik !== '') {
        // 'none' = পুরো-ক্লাস (forik খালি)
        if ($forik === 'none') {
            $where[] = "(t.forik IS NULL OR t.forik = '')";
        } else {
            $where[] = 't.forik = ?';
            $params[] = $forik;
            $types .= 's';
        }
    }
    if ($dept !== '') {
        $where[] = 't.department = ?';
        $params[] = $dept;
        $types .= 's';
    }
    if ($q !== '' && mb_strlen($q) <= 64) {
        // নাম/ক্লাস/ফরিক/মোবাইলের পাশাপাশি প্রাতিষ্ঠানিক তথ্য (UID/বিভাগ/পদবি) —
        // মাদ্রাসার স্টাফ-ডিরেক্টরি দেখার জন্যই এগুলো আলাদা কলামে আছে।
        $where[] = '(t.name_bn LIKE ? OR t.name_en LIKE ? OR t.class_name LIKE ?'
                 . ' OR t.forik LIKE ? OR t.mobile LIKE ?'
                 . ' OR t.department LIKE ? OR t.designation LIKE ?'
                 . ' OR t.uid = ?)';
        $like = '%' . str_replace(['%', '_'], ['\\%', '\\_'], $q) . '%';
        $types .= str_repeat('s', 7) . ($q !== '' && ctype_digit($q) ? 'i' : 's');
        array_push($params, $like, $like, $like, $like, $like, $like, $like);
        $params[] = ctype_digit($q) ? (int)$q : 0;   // অ-সংখ্যা হলে মিলবে না
    }
    if ($photos === 'yes') {
        $where[] = "t.photo_path IS NOT NULL AND t.photo_path != ''";
    } elseif ($photos === 'no') {
        $where[] = "(t.photo_path IS NULL OR t.photo_path = '')";
    } elseif ($photos === 'docs') {
        // ভোটার আইডি বা ফরম আছে — এমন শিক্ষক
        $where[] = 'EXISTS (SELECT 1 FROM teacher_docs d
                            WHERE d.class_name = t.class_name
                              AND d.forik = t.forik
                              AND d.storage_path IS NOT NULL
                              AND d.storage_path != \'\')';
    } elseif ($photos === 'nodocs') {
        $where[] = 'NOT EXISTS (SELECT 1 FROM teacher_docs d
                                WHERE d.class_name = t.class_name
                                  AND d.forik = t.forik
                                  AND d.storage_path IS NOT NULL
                                  AND d.storage_path != \'\')';
    }

    // দ্রুত "কে বাকি" — ডেটা-মানের তিন স্তম্ভ (ছবি / ডক / মোবাইল)
    $hasDocSql = 'EXISTS (SELECT 1 FROM teacher_docs fd
                           WHERE fd.class_name = t.class_name AND fd.forik = t.forik
                             AND fd.storage_path IS NOT NULL AND fd.storage_path <> \'\')';
    if ($flag === 'nophoto') {
        $where[] = "(t.photo_path IS NULL OR t.photo_path = '')";
    } elseif ($flag === 'nodoc') {
        $where[] = 'NOT ' . $hasDocSql;
    } elseif ($flag === 'nomobile') {
        $where[] = "(t.mobile IS NULL OR t.mobile = '')";
    } elseif ($flag === 'complete') {
        $where[] = "(t.photo_path IS NOT NULL AND t.photo_path <> ''
                     AND t.mobile IS NOT NULL AND t.mobile <> '' AND $hasDocSql)";
    } elseif ($flag === 'incomplete') {
        $where[] = "((t.photo_path IS NULL OR t.photo_path = '')
                     OR (t.mobile IS NULL OR t.mobile = '')
                     OR NOT $hasDocSql)";
    }

    return [
        'where'  => implode(' AND ', $where),
        'params' => $params,
        'types'  => $types,
        'q'      => $q,
        'class'  => $class,
        'forik'  => $forik,
        'dept'   => $dept,
        'photos' => $photos,
        'flag'   => $flag,
        'sort'   => $sort,
    ];
}

/**
 * সাজানোরের অপশন — কী => [লেবেল, ORDER-BY টুকরো, গ্রুপ-ভুক্ত-অংশ]।
 *
 * অর্ডার-বাই টুকরোগুলো এখানেই কঠোরভাবে লেখা, তাই ইউজার-ইনপুট কখনো
 * কলাম-নাম হিসেবে প্রবেশ করতে পারে না (SQL-injection-এর পথই বন্ধ)।
 */
function teachers_sorts(): array
{
    // ক্লাস-ক্রম একাডেমিক লেভেল অনুযায়ী (বর্ণানুক্রমে নয়) — কেন্দ্রীয় হেল্পার।
    $cls  = sql_class_order('t.class_name');
    $clsF = sql_class_forik_order('t.class_name', 't.forik');
    $dept = "(t.department IS NULL OR t.department = ''), t.department";
    $blankCls = "(t.class_name = '')";
    $name = "COALESCE(NULLIF(t.name_bn,''), t.name_en)";

    return [
        ''          => ['বিভাগ → জামাত → ফরিক (ডিফল্ট)', "$dept, $blankCls, $clsF, $name"],
        'name'      => ['নাম',            $name],
        'uid'       => ['UID',            "t.uid IS NULL, t.uid, $name"],
        'dept'      => ['বিভাগ → জামাত',   "$dept, $blankCls, $clsF, $name"],
        'updated'   => ['সর্বশেষ হালনাগাদ', "t.updated_at DESC, $name"],
        'forik'     => ['ফরিক',           sql_forik_order('t.forik')],
        'nophoto'   => ['ছবি নেই আগে',   "(t.photo_path IS NULL OR t.photo_path = '') DESC, $clsF"],
        'nodoc'     => ['ডকুমেন্ট নেই আগে', "NOT EXISTS (SELECT 1 FROM teacher_docs d WHERE d.class_name = t.class_name AND d.forik = t.forik AND d.storage_path IS NOT NULL AND d.storage_path != '') DESC, $clsF"],
        'nomobile'  => ['মোবাইল নেই আগে', "(t.mobile IS NULL OR t.mobile = '') DESC, $clsF"],
    ];
}

/**
 * ক্লাসভিত্তিক অগ্রগতি (মোট / ছবি আছে / ডকুমেন্ট আছে)।
 *
 * "কে বাকি" কাজের তালিকা বানাতে ব্যবহার হয়, তাই সাজানোর দেওয়া হয়েছে
 * সবচেয়ে বেশি ছবি-বাকি ক্লাসগুলোকে আগে (সবচেয়ে কাজযোগ্য কাজ আগে দেখানো)।
 */
function teachers_class_progress(): array
{
    $res = db()->query(
        "SELECT t.class_name AS c,
                COUNT(*) AS total,
                SUM(t.photo_path IS NOT NULL AND t.photo_path <> '') AS photo,
                SUM(EXISTS (SELECT 1 FROM teacher_docs d
                             WHERE d.class_name = t.class_name
                               AND d.forik = t.forik
                               AND d.storage_path IS NOT NULL
                               AND d.storage_path <> '')) AS docs
           FROM teachers t
          GROUP BY t.class_name
          ORDER BY SUM(t.photo_path IS NULL OR t.photo_path = '') / COUNT(*) DESC,
                   t.class_name");
    $out = [];
    while ($r = $res->fetch_assoc()) {
        $r['total'] = (int)$r['total'];
        $r['photo'] = (int)$r['photo'];
        $r['docs']  = (int)$r['docs'];
        $out[] = $r;
    }
    return $out;
}

/** সাজানোর-অপশন তালিকা (ড্রপডাউনের জন্য)। */
function teachers_sort_options(): array
{
    return teachers_sorts();
}

/**
 * ORDER BY ঠিক করে দেয়।
 *
 * গ্রুপ ভিউ খোলা থাকলে ক্লাস → ফরিকের উপরে নির্বাচিত সাজানোর যোগ হয়
 * (গ্রুপ-হেডার একসাথেই বসে থাকে); সাধারণ ভিউতে শুধু নির্বাচিতটিই চলে।
 */
function teachers_order_by(string $sort, bool $group): string
{
    $all = teachers_sorts();
    $chosen = $all[$sort][1] ?? $all[''][1];
    if ($group && $sort !== '') {
        $prefix = "(t.department IS NULL OR t.department = ''), t.department, "
                . "(t.class_name = ''), " . sql_class_order('t.class_name') . ', '
                . sql_forik_order('t.forik');
        return $prefix . ', ' . $chosen;
    }
    return $chosen;
}

/** ফিল্টার মেনে শিক্ষক-সংখ্যা। */
function teachers_count(string $where, array $params, string $types): int
{
    $st = db()->prepare("SELECT COUNT(*) AS c FROM teachers t WHERE $where");
    if ($params) $st->bind_param($types, ...$params);
    $st->execute();
    return (int)($st->get_result()->fetch_assoc()['c'] ?? 0);
}

/**
 * বিভাগ ও (বিভাগ+জামাত) ভিত্তিক মোট সংখ্যা — গ্রুপ-হেডারে "এই পৃষ্ঠা" নয়,
 * পুরো ফিল্টারের হিসাব দেখানোর জন্য।
 */
function teachers_group_counts(string $where, array $params, string $types): array
{
    $out = ['dept' => [], 'cls' => []];
    $st = db()->prepare("SELECT t.department AS d, t.class_name AS c, COUNT(*) AS n
                           FROM teachers t WHERE $where
                          GROUP BY t.department, t.class_name");
    if ($params) $st->bind_param($types, ...$params);
    $st->execute();
    foreach ($st->get_result()->fetch_all(MYSQLI_ASSOC) as $r) {
        $d = (string)$r['d'];
        $out['dept'][$d] = ($out['dept'][$d] ?? 0) + (int)$r['n'];
        $out['cls'][$d . "\x1f" . (string)$r['c']] = (int)$r['n'];
    }
    $st->close();
    return $out;
}

/**
 * ফিল্টার মেনে শিক্ষক-তালিকা। [$limit] null হলে সব (এক্সপোর্টের জন্য)।
 * ক্রম: ক্লাস → ফরিক (সংখ্যা হিসেবে যেখানে সম্ভব) → নাম — গ্রুপিং-এর সাথে
 * মিলে যায়, তাই তালিকা পড়তে সহজ।
 */
function teachers_fetch(string $where, array $params, string $types,
                        ?int $limit = null, int $offset = 0,
                        string $sort = '', bool $group = true): array
{
    $sql = "SELECT t.*, u.full_name AS photo_by_name
            FROM teachers t
            LEFT JOIN users u ON u.id = t.photo_by
            WHERE $where
            ORDER BY " . teachers_order_by($sort, $group);
    $types2 = $types;
    $params2 = $params;
    if ($limit !== null) {
        $sql .= ' LIMIT ? OFFSET ?';
        $types2 .= 'ii';
        $params2[] = $limit;
        $params2[] = max(0, $offset);
    }
    $st = db()->prepare($sql);
    if ($params2) $st->bind_param($types2, ...$params2);
    $st->execute();
    return $st->get_result()->fetch_all(MYSQLI_ASSOC);
}

/** প্রতি (ক্লাস, ফরিক)-এর ডকুমেন্ট (ভোটার আইডি/ফরম) — এক কোয়েরিতে। */
function teachers_docs_map(): array
{
    $rows = [];
    $res = db()->query('SELECT class_name, forik, doc_type, storage_path,
                               file_ext, file_size, file_sha256, captured_at
                        FROM teacher_docs');
    if ($res) {
        while ($r = $res->fetch_assoc()) {
            $rows[$r['class_name'] . "\x1f" . $r['forik']][$r['doc_type']] = $r;
        }
    }
    return $rows;
}

/** ডকুমেন্ট-লেবেল (তালিকা/এক্সপোর্ট দুটোতেই একই)। */
function teacher_doc_labels(): array
{
    return [['VOTER_ID', 'ভোটার আইডি'], ['FORM', 'ফরম']];
}
