<?php
/**
 * admin/backup.php — ডাটাবেজ ব্যাকআপ ও ডাউনলোডার।
 * সম্পূর্ণ স্কিমা ও ডাটা সহ স্বয়ংসম্পূর্ণ .sql ফাইল স্ট্রিম করে।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();

$action = (string)($_GET['action'] ?? '');

if ($action === 'download') {
    if (($user['role'] ?? '') !== 'admin') {
        flash('err', 'শুধুমাত্র পূর্ণাঙ্গ অ্যাডমিন ডাটাবেজ ব্যাকআপ নিতে পারেন।');
        header('Location: backup.php');
        exit;
    }

    $db = db();
    $dbName = DB_NAME;
    $dateStr = date('Y-m-d_H-i-s');
    $filename = "dakhila_backup_{$dateStr}.sql";

    header('Content-Type: application/sql; charset=utf-8');
    header('Content-Disposition: attachment; filename="' . $filename . '"');
    header('Cache-Control: no-cache, no-store, must-revalidate');
    header('X-Content-Type-Options: nosniff');

    if (ob_get_level()) {
        ob_end_clean();
    }
    $out = fopen('php://output', 'wb');

    fwrite($out, "-- Jamiatussunnah Apps Database Backup\n");
    fwrite($out, "-- Time: " . date('Y-m-d H:i:s') . "\n");
    fwrite($out, "-- Database: {$dbName}\n\n");
    fwrite($out, "SET NAMES utf8mb4;\nSET FOREIGN_KEY_CHECKS = 0;\nSET AUTOCOMMIT = 0;\nSTART TRANSACTION;\n\n");

    $tablesResult = $db->query('SHOW FULL TABLES WHERE Table_type = \'BASE TABLE\'');
    $tables = [];
    while ($row = $tablesResult->fetch_row()) {
        $tables[] = $row[0];
    }

    foreach ($tables as $table) {
        $tEscaped = '`' . str_replace('`', '``', $table) . '`';
        fwrite($out, "DROP TABLE IF EXISTS {$tEscaped};\n");
        $createRes = $db->query("SHOW CREATE TABLE {$tEscaped}");
        if ($createRes && ($cRow = $createRes->fetch_row())) {
            fwrite($out, $cRow[1] . ";\n\n");
        }

        $dataRes = $db->query("SELECT * FROM {$tEscaped}");
        if ($dataRes && $dataRes->num_rows > 0) {
            $numFields = $dataRes->field_count;
            $batchCount = 0;
            $firstInBatch = true;

            while ($row = $dataRes->fetch_row()) {
                if ($batchCount === 0) {
                    fwrite($out, "INSERT INTO {$tEscaped} VALUES\n");
                    $firstInBatch = true;
                }

                $values = [];
                for ($i = 0; $i < $numFields; $i++) {
                    $values[] = ($row[$i] === null) ? 'NULL' : ("'" . $db->real_escape_string((string)$row[$i]) . "'");
                }

                fwrite($out, ($firstInBatch ? "  (" : " ,(") . implode(', ', $values) . ")\n");
                $firstInBatch = false;
                $batchCount++;

                if ($batchCount >= 100) {
                    fwrite($out, ";\n");
                    $batchCount = 0;
                }
            }
            if ($batchCount > 0) {
                fwrite($out, ";\n");
            }
        }
        fwrite($out, "\n");
    }

    fwrite($out, "SET FOREIGN_KEY_CHECKS = 1;\nCOMMIT;\n");
    fclose($out);
    exit;
}

$db = db();
$stats = [
    'students'  => (int)$db->query('SELECT COUNT(*) FROM students WHERE deleted_at IS NULL')->fetch_row()[0],
    'documents' => (int)$db->query('SELECT COUNT(*) FROM documents WHERE deleted_at IS NULL')->fetch_row()[0],
    'users'     => (int)$db->query('SELECT COUNT(*) FROM users')->fetch_row()[0],
    'sync_log'  => (int)$db->query('SELECT COUNT(*) FROM sync_log')->fetch_row()[0],
];

layout_header('ডাটাবেজ ব্যাকআপ', $user);
?>
<div class="card" style="max-width: 750px; margin: 20px auto; background: #fff; padding: 24px; border-radius: 8px;">
  <h2 style="margin-top:0; color: var(--teal-2);">💾 সম্পূর্ণ ডাটাবেজ ব্যাকআপ (.SQL)</h2>
  <p>এক ক্লিকে মাদ্রাসার ডাটাবেজের সম্পূর্ণ ব্যাকআপ ফাইল (SQL dump) ডাউনলোড করে নিরাপদ স্থানে সংরক্ষণ করুন।</p>

  <div style="background: #f8fafc; border: 1px solid #e2e8f0; border-radius: 6px; padding: 14px; margin: 18px 0;">
    <strong>📊 বর্তমান অবস্থা:</strong>
    <ul style="margin: 6px 0 0 18px; line-height: 1.7;">
      <li>মোট শিক্ষার্থী (সক্রিয়): <strong><?= number_format($stats['students']) ?> জন</strong></li>
      <li>ডকুমেন্টস/ছবি রেকর্ড: <strong><?= number_format($stats['documents']) ?> টি</strong></li>
      <li>ইউজার: <strong><?= number_format($stats['users']) ?> জন</strong></li>
      <li>সিঙ্ক হিস্ট্রি লগ: <strong><?= number_format($stats['sync_log']) ?> টি</strong></li>
    </ul>
  </div>

  <div style="display: flex; gap: 12px; align-items: center;">
    <a href="backup.php?action=download" class="btn">⬇️ ডাটাবেজ ব্যাকআপ ডাউনলোড (.sql)</a>
    <a href="students.php" class="btn ghost">← ছাত্র তালিকায় ফিরুন</a>
  </div>
</div>
<?php layout_footer(); ?>
