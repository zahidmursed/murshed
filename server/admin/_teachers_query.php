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
 *               class:string, forik:string, photos:string}
 */
function teachers_filter(array $get): array
{
    $q      = trim((string)($get['q'] ?? ''));
    $class  = trim((string)($get['class'] ?? ''));
    $forik  = trim((string)($get['forik'] ?? ''));
    $photos = (string)($get['photos'] ?? '');       // '' | yes | no | docs

    $where  = ['1=1'];
    $params = [];
    $types  = '';

    if ($class !== '') {
        $where[] = 't.class_name = ?';
        $params[] = $class;
        $types .= 's';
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

    return [
        'where'  => implode(' AND ', $where),
        'params' => $params,
        'types'  => $types,
        'q'      => $q,
        'class'  => $class,
        'forik'  => $forik,
        'photos' => $photos,
    ];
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
 * ফিল্টার মেনে শিক্ষক-তালিকা। [$limit] null হলে সব (এক্সপোর্টের জন্য)।
 * ক্রম: ক্লাস → ফরিক (সংখ্যা হিসেবে যেখানে সম্ভব) → নাম — গ্রুপিং-এর সাথে
 * মিলে যায়, তাই তালিকা পড়তে সহজ।
 */
function teachers_fetch(string $where, array $params, string $types,
                        ?int $limit = null, int $offset = 0): array
{
    $sql = "SELECT t.*, u.full_name AS photo_by_name
            FROM teachers t
            LEFT JOIN users u ON u.id = t.photo_by
            WHERE $where
            ORDER BY t.class_name,
                     (t.forik IS NULL OR t.forik = ''),
                     CAST(NULLIF(t.forik,'') AS UNSIGNED), t.forik,
                     COALESCE(NULLIF(t.name_bn,''), t.name_en)";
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
