<?php
/**
 * tool/deploy/build-patch-20261118.php
 * ─────────────────────────────────────────────────────────────────────────────
 * লাইভ সার্ভারে আপলোড করার জন্য ১৬ নভেম্বর – ১৮ নভেম্বর ২০২৬ প্যাচ জিপ বানায়।
 *
 * জিপে থাকবে:
 *   server/api/   → api/     (হোস্টিংয়ে সরাসরি api/)
 *   server/admin/ → admin/   (হোস্টিংয়ে সরাসরি admin/)
 *   migration SQL → (আলাদা, DB-তে রান করতে হবে)
 *
 * চালানো:  php tool/deploy/build-patch-20261118.php
 * আউটপুট: tool/deploy/patch-20261118.zip
 *           tool/deploy/patch-20261118-migration.sql  (DB-তে রান করুন)
 */
declare(strict_types=1);

$root   = dirname(__DIR__, 2);           // D:\xampp\htdocs\Jamiatussunnah_apps
$server = "$root/server";
$dep    = __DIR__;
$zipOut = "$dep/patch-20261118.zip";
$sqlOut = "$dep/patch-20261118-migration.sql";

// ── পরিবর্তিত ফাইল তালিকা (server/ ফোল্ডার-ভিত্তিক) ──────────────────────
// হোস্টিংয়ে zip-এ যে path হবে সেটাই key, source absolute path value
$files = [

    // ── ১৮ নভেম্বর: ক্লাস রুটিন ──────────────────────────────────────────
    'admin/routine.php'              => "$server/admin/routine.php",
    'api/routine_pull.php'           => "$server/api/routine_pull.php",
    'api/routine_save.php'           => "$server/api/routine_save.php",

    // ── ১৭ নভেম্বর: অভিযোগ ও পরামর্শ (Feedback) ─────────────────────────
    'admin/feedback.php'             => "$server/admin/feedback.php",
    'admin/_layout.php'              => "$server/admin/_layout.php",
    'api/feedback_pull.php'          => "$server/api/feedback_pull.php",
    'api/feedback_save.php'          => "$server/api/feedback_save.php",

    // ── ১৭ নভেম্বর: হিসাব/আর্থিক মডিউল (Accounts) ───────────────────────
    'admin/accounts.php'             => "$server/admin/accounts.php",
    'admin/account_report.php'       => "$server/admin/account_report.php",
    'admin/account_entry.php'        => "$server/admin/account_entry.php",
    'admin/account_entry-2.php'      => "$server/admin/account_entry-2.php",
    'admin/_accounts_query.php'      => "$server/admin/_accounts_query.php",
    'admin/style.css'                => "$server/admin/style.css",
    'admin/index.php'                => "$server/admin/index.php",

    // ── ১৬ নভেম্বর: হিসাব API ────────────────────────────────────────────
    'api/accounts_pull.php'          => "$server/api/accounts_pull.php",
    'api/account_entry_save.php'     => "$server/api/account_entry_save.php",

    // ── সংশ্লিষ্ট শেয়ার্ড ফাইল (নিরাপদে অন্তর্ভুক্ত) ──────────────────
    'api/attendance_save.php'        => "$server/api/attendance_save.php",
    'api/attendance_pull.php'        => "$server/api/attendance_pull.php",
    'api/version.php'                => "$server/api/version.php",
];

// ── যাচাই: সব ফাইল আছে কি? ───────────────────────────────────────────────
$missing = 0;
foreach ($files as $dest => $src) {
    if (!is_file($src)) {
        echo "⚠️  নেই: $src\n";
        $missing++;
    }
}
if ($missing > 0) {
    echo "মোট $missing ফাইল নেই — বন্ধ করা হলো।\n";
    exit(1);
}

// ── ZIP তৈরি ───────────────────────────────────────────────────────────────
$zip = new ZipArchive();
if ($zip->open($zipOut, ZipArchive::CREATE | ZipArchive::OVERWRITE) !== true) {
    fwrite(STDERR, "জিপ খোলা যায়নি: $zipOut\n");
    exit(1);
}

$totalBytes = 0;
foreach ($files as $dest => $src) {
    $zip->addFile($src, $dest);
    $totalBytes += filesize($src);
    echo "  + $dest\n";
}
$zip->close();

$zipMB   = round(filesize($zipOut) / 1024 / 1024, 2);
$srcMB   = round($totalBytes / 1024 / 1024, 2);
$fCount  = count($files);

echo "\n✅ ZIP তৈরি: patch-20261118.zip\n";
echo "   ফাইল সংখ্যা : $fCount\n";
echo "   মূল আকার   : {$srcMB} MB\n";
echo "   জিপ আকার   : {$zipMB} MB\n";

// ── Migration SQL কপি / জোড়া দেওয়া ───────────────────────────────────────
$sql1 = "$dep/migration-accounts-20261116.sql";
$sql2 = "$dep/migration-feedback-routine-20261117.sql";

$combined  = "-- ═══════════════════════════════════════════════════════\n";
$combined .= "-- Jamiatussunnah Apps — Patch 2026-11-16 to 2026-11-18\n";
$combined .= "-- লাইভ DB-তে রান করুন (phpMyAdmin বা CLI)\n";
$combined .= "-- ═══════════════════════════════════════════════════════\n\n";

foreach ([
    '── migration-accounts-20261116.sql ──' => $sql1,
    '── migration-feedback-routine-20261117.sql ──' => $sql2,
] as $label => $path) {
    if (is_file($path)) {
        $combined .= "\n-- $label\n";
        $combined .= file_get_contents($path) . "\n";
    } else {
        echo "⚠️  SQL নেই: $path\n";
    }
}

file_put_contents($sqlOut, $combined);
$sqlKB = round(filesize($sqlOut) / 1024, 1);

echo "\n✅ Migration SQL: patch-20261118-migration.sql ({$sqlKB} KB)\n";
echo "\n";
echo "══════════════════════════════════════════════════════\n";
echo " লাইভ সার্ভার আপডেট নির্দেশ:\n";
echo "══════════════════════════════════════════════════════\n";
echo " ১. phpMyAdmin → patch-20261118-migration.sql রান করুন\n";
echo " ২. patch-20261118.zip আপলোড করুন (document root)\n";
echo " ৩. Extract করুন — api/ ও admin/ ফোল্ডারে ফাইল যাবে\n";
echo " ৪. অ্যাপ খুলুন → ক্লাস রুটিন স্ক্রিন পরীক্ষা করুন\n";
echo "══════════════════════════════════════════════════════\n";

exit(0);
