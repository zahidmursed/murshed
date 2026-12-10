<?php
/**
 * tool/daily-backup.php — ডেটাবেজ + আপলোড-ফাইলের দৈনিক ব্যাকআপ (কোনো SaaS নয়)।
 *
 * **কেন (REVIEW-২০২৬-১১-০৮, ফাঁক #৪):** শেষ DB ডাম্প ছিল ০৩/১১ — অর্থাৎ
 * ফোন/পিসি নষ্ট হলে ৫ দিনের ছবি, বার্তা ও হিসাব ফেরানোর উপায় নেই। এখানে
 * `mysqldump` + `uploads/` জিপ, ৭ দিনের রিটেনশন, আর ব্যর্থ হলে অ-শূন্য exit।
 *
 * ব্যবহার (একবার):
 *   C:\xampp\php\php.exe tool\daily-backup.php
 * প্রতিদিন স্বয়ংক্রিয় (সাধারণ ইউজার-লেভেলে, অ্যাডমিন লাগে না):
 *   schtasks /Create /TN "Jamiatussunnah-DailyBackup" /SC DAILY /ST 02:30 ^
 *     /TR "\"C:\xampp\php\php.exe\" \"D:\xampp\htdocs\Jamiatussunnah_apps\tool\daily-backup.php\""
 *
 * আউটপুট: `_db_backup/db-YYYYmmdd-HHmm.sql` ও `_db_backup/uploads-YYYYmmdd-HHmm.zip`
 *  * পাসওয়ার্ড কমান্ড-লাইনে যায় না (MYSQL_PWD env) — process-list-এ দেখা যায় না।
 *  * ৬ ঘণ্টার ভেতর দ্বিতীয়বার চালালে থামে (টাস্ক-চেইন ডুপ-চাপ এড়ায়)।
 *  * ডাম্পের শেষে `-- Dump completed` না-মিললে ওই ফাইল মোছে (অর্ধেক ব্যাকআপ
 *    কখনো "ভালো" বলে রিপোর্ট হবে না — রিস্টোর-ড্রিলের আগেই ধরা পড়ে)।
 */
declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    fwrite(STDERR, "CLI only\n");
    exit(1);
}

require_once __DIR__ . '/../server/api/config.php';

$root = dirname(__DIR__);
$out  = $root . '/_db_backup';
if (!is_dir($out) && !mkdir($out, 0775, true)) {
    fwrite(STDERR, "আউটপুট ফোল্ডার তৈরি হয়নি: $out\n");
    exit(1);
}

// ── লক: ৬ ঘণ্টার ভেতর দ্বিতীয় রান নয় (টাস্ক ভুলভাবে বারবার চালালেও নিরাপদ)
$lock = $out . '/.daily-backup.lock';
if (is_file($lock) && (time() - (int)filemtime($lock)) < 6 * 3600) {
    fwrite(STDERR, "ইতিমধ্যে চলছে/এইমাত্র হয়েছে — লক: $lock\n");
    exit(2);
}
@file_put_contents($lock, date('c'));

$stamp = date('Ymd-Hi');
$dbFile = $out . "/db-$stamp.sql";

// ── mysqldump খোঁজা (XAMPP ডিফল্ট, তারপর PATH)
$candidates = [
    getenv('MYSQL_DUMP') ?: '',
    // PHP যে XAMPP-এ চলছে, তার পাশেই mysql/ — C: ধরে নিলে D:-ইনস্টলে ব্যর্থ হয়
    dirname(dirname(PHP_BINARY)) . DIRECTORY_SEPARATOR . 'mysql'
        . DIRECTORY_SEPARATOR . 'bin' . DIRECTORY_SEPARATOR . 'mysqldump.exe',
    'C:\\xampp\\mysql\\bin\\mysqldump.exe',
    'mysqldump',
];
$dump = '';
foreach ($candidates as $c) {
    if ($c === '') { continue; }
    if (strpos($c, '\\') !== false || strpos($c, '/') !== false) {
        if (is_file($c)) { $dump = $c; break; }
    } else {
        $which = trim((string)shell_exec('where ' . escapeshellarg($c) . ' 2>NUL'));
        if ($which !== '') { $dump = strtok($which, "\r\n"); break; }
    }
}
if ($dump === '') {
    fwrite(STDERR, "mysqldump পাওয়া যায়নি — MYSQL_DUMP env-এ পাথ দিন\n");
    @unlink($lock);
    exit(3);
}

// পাসওয়ার্ড env-এ (কমান্ড-লাইন নয়) — child প্রসেস উত্তরাধিকারে পায়
putenv('MYSQL_PWD=' . DB_PASS);

$args = [
    escapeshellarg($dump),
    '--host=' . escapeshellarg(DB_HOST),
    '--user=' . escapeshellarg(DB_USER),
    '--single-transaction', '--quick', '--routines', '--triggers', '--events',
    '--default-character-set=utf8mb4',
    escapeshellarg(DB_NAME),
];
$cmd = implode(' ', $args) . ' > ' . escapeshellarg($dbFile) . ' 2>&1';
exec($cmd, $lines, $code);
putenv('MYSQL_PWD');

$tail = '';
if (is_file($dbFile)) {
    // বড় ফাইলেও মেমোরি খায় না — শেষ ২ KB-ই চাই
    $h = fopen($dbFile, 'rb');
    if ($h) {
        $size = filesize($dbFile);
        fseek($h, max(0, $size - 2048));
        $tail = (string)fread($h, 2048);
        fclose($h);
    }
}
if ($code !== 0 || !is_file($dbFile) || filesize($dbFile) < 1024
    || strpos($tail, 'Dump completed') === false) {
    if (is_file($dbFile)) { @unlink($dbFile); }   // অর্ধেক ডাম্প নয়
    fwrite(STDERR, "DB ডাম্প ব্যর্থ (exit=$code)\n" . implode("\n", array_slice($lines, -5)) . "\n");
    @unlink($lock);
    exit(4);
}

// ── uploads/ জিপ (এমপ্টি হলেও ফাইল বানাই — "কিছু নেই" প্রমাণও দরকার)
$zipFile = $out . "/uploads-$stamp.zip";
$zip = new ZipArchive();
if ($zip->open($zipFile, ZipArchive::CREATE | ZipArchive::OVERWRITE) !== true) {
    fwrite(STDERR, "ZIP খোলা যায়নি: $zipFile\n");
    @unlink($lock);
    exit(5);
}
$src = $root . '/server/uploads';
$count = 0;
if (is_dir($src)) {
    $it = new RecursiveIteratorIterator(
        new RecursiveDirectoryIterator($src, FilesystemIterator::SKIP_DOTS),
        RecursiveIteratorIterator::LEAVES_ONLY
    );
    foreach ($it as $f) {
        /** @var SplFileInfo $f */
        if (!$f->isFile()) { continue; }
        $abs = $f->getPathname();
        $rel = 'uploads/' . ltrim(str_replace('\\', '/', substr($abs, strlen($src))), '/');
        if ($zip->addFile($abs, $rel)) { $count++; }
    }
}
$zip->close();

// ── ৭ দিনের বেশি পুরোনো ব্যাকআপ মোছা
$removed = 0;
foreach (glob($out . '/db-*.sql') ?: [] as $f) {
    if (is_file($f) && filemtime($f) < time() - 7 * 86400) { if (@unlink($f)) { $removed++; } }
}
foreach (glob($out . '/uploads-*.zip') ?: [] as $f) {
    if (is_file($f) && filemtime($f) < time() - 7 * 86400) { if (@unlink($f)) { $removed++; } }
}

@unlink($lock);
printf("BACKUP_OK db=%s (%s bytes) uploads=%s (%d files, %s bytes) purged=%d\n",
    basename($dbFile), number_format((int)filesize($dbFile)),
    basename($zipFile), $count, is_file($zipFile) ? number_format((int)filesize($zipFile)) : '0',
    $removed);
exit(0);
