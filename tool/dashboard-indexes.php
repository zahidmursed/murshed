<?php
/**
 * tool/dashboard-indexes.php — ড্যাশবোর্ডের ভারী কুয়েরির জন্য additive ইনডেক্স।
 *
 *   php tool/dashboard-indexes.php            # কী আছে দেখে বাকিগুলো যোগ করে
 *   php tool/dashboard-indexes.php --dry-run  # শুধু দেখায়
 *
 * `SHOW INDEX` দিয়ে নাম মিলিয়ে idempotent; পুরোনো ডেটা/ইনডেক্স ছোঁয় না।
 */
declare(strict_types=1);

require_once dirname(__DIR__) . '/server/api/config.php';

$dry = in_array('--dry-run', $argv, true);
$wanted = [
    'students' => [
        'idx_dash_class'    => 'deleted_at, class_name, class_level',
        'idx_dash_captured' => 'deleted_at, is_captured',
        'idx_dash_level'    => 'deleted_at, class_level',
    ],
    'documents' => [
        'idx_dash_docs'    => 'deleted_at, doc_type, captured_at',
        'idx_dash_dakhila' => 'dakhila, doc_type',
    ],
    'sync_log' => [
        'idx_dash_sync' => 'synced_at',
    ],
];

$fails = 0;
foreach ($wanted as $table => $indexes) {
    foreach ($indexes as $name => $cols) {
        $safe = preg_replace('/[^a-zA-Z0-9_]/', '', $table);
        $rn = preg_replace('/[^a-zA-Z0-9_]/', '', $name);
        $has = db()->query("SHOW INDEX FROM `$safe` WHERE Key_name = '$rn'");
        if ($has && $has->num_rows > 0) {
            echo "SKIP  $safe.$rn (আছে)\n";
            continue;
        }
        echo ($dry ? 'DRY   ' : 'ADD   ') . "$safe.$rn ($cols)\n";
        if ($dry) { continue; }
        if (!db()->query("ALTER TABLE `$safe` ADD INDEX `$rn` ($cols)")) {
            echo 'FAIL  ' . db()->error . "\n";
            $fails++;
        }
    }
}
echo $fails === 0 ? "DASHBOARD_INDEXES_OK\n" : "DASHBOARD_INDEXES_FAIL=$fails\n";
exit($fails === 0 ? 0 : 1);
