<?php
/**
 * tool/deploy/build-updates-zip.php — লাইভ হোস্টিংয়ের জন্য **OTA-আপডেট জিপ**।
 * ---------------------------------------------------------------------------
 * কেন আলাদা জিপ: মূল `jamiatussunnah-hosting.zip` ইচ্ছাকৃতভাবে `updates/` বাদ
 * দেয় (প্রথম ডিপ্লয়ে APK লাগে না, ~১৪৮MB)। কিন্তু OTA চালু করতে হোস্টিংয়ের
 * document root-এ `updates/` ফোল্ডার লাগে — `api/version.php` ও
 * `api/download_apk.php` দুটোই `../updates/` থেকে ফাইল পড়ে।
 *
 * বানায়:  tool/deploy/jamiatussunnah-updates.zip
 *           └─ updates/ jamiatussunnah-apps-latest.apk (+৩টি ABI ভ্যারিয়েন্ট)
 *                      .apk_provenance.json
 *
 * চালানো:  php tool/deploy/build-updates-zip.php
 * তারপর:   cPanel File Manager → document root → Upload → Extract
 *
 * যাচাই (মিথ্যা-সবুজ নয়):
 *  - provenance-এর build/version > 0
 *  - চারটি APK-র manifest versionName/versionCode provenance-এর সঙ্গে মেলে
 *  - latest.apk ও arm64 ভ্যারিয়েন্টের sha256 এক (build-skriptের কপি-নীতি)
 *  - জিপ-খোলা হয়ে ভেতরের ফাইলের sha256 আবার মাপা (রাইট-পরে-পড়ো প্রমাণ)
 */
declare(strict_types=1);

$root = dirname(__DIR__, 2);
$dep  = __DIR__;
$src  = "$root/updates";
$out  = "$dep/jamiatussunnah-updates.zip";

require_once "$root/server/api/_apk_manifest.php";

$provFile = "$src/.apk_provenance.json";
if (!is_file($provFile)) { fwrite(STDERR, "প্রোভেন্যান্স নেই: $provFile\n"); exit(1); }
$prov = json_decode((string)file_get_contents($provFile), true);
if (!is_array($prov)) { fwrite(STDERR, "প্রোভেন্যান্স পড়া যায়নি\n"); exit(1); }

$build = (int)($prov['build_number'] ?? 0);
$ver   = trim((string)($prov['version'] ?? ''));
$trial = (int)($prov['trial_days'] ?? 0);
$bad   = 0;
$say   = function (bool $ok, string $label, string $detail = '') use (&$bad): void {
    echo ($ok ? 'PASS ' : 'FAIL ') . $label . ($detail !== '' ? " ($detail)" : '') . "\n";
    if (!$ok) $bad++;
};

$say($build > 0, 'provenance build_number', "build=$build");
$say($ver !== '', 'provenance version', "version=$ver");
$say($trial === 0, 'provenance trial_days=0 (রিলিজ)', "trial_days=$trial");

// প্রত্যাশিত নাম: latest + তিনটি ABI (split-per-abi)
$files = [
    'jamiatussunnah-apps-latest.apk'               => null,
    'jamiatussunnah-apps-latest-arm64-v8a.apk'     => 'arm64-v8a',
    'jamiatussunnah-apps-latest-armeabi-v7a.apk'   => 'armeabi-v7a',
    'jamiatussunnah-apps-latest-x86_64.apk'        => 'x86_64',
];

$sha = [];
$total = 0;
foreach ($files as $name => $abi) {
    $path = "$src/$name";
    if (!is_file($path)) { $say(false, "ফাইল আছে: $name"); continue; }
    $size = (int)filesize($path);
    $total += $size;
    $sha[$name] = hash_file('sha256', $path);
    $m = apk_manifest_info($path);
    $code = (int)($m['versionCode'] ?? 0);
    $base = function_exists('base_build_code') ? base_build_code($code) : $code;
    $mver = trim((string)($m['versionName'] ?? ''));
    $say($base === $build && $mver === $ver, "manifest: $name",
        "build=$base version=$mver size=" . round($size / 1048576, 1) . 'MB');
}

// build-skript latest-এ arm64-র হুবহু কপি রাখে — মিললে ABI-বাছাই নিরাপদ
$say(
    isset($sha['jamiatussunnah-apps-latest.apk'], $sha['jamiatussunnah-apps-latest-arm64-v8a.apk'])
        && $sha['jamiatussunnah-apps-latest.apk'] === $sha['jamiatussunnah-apps-latest-arm64-v8a.apk'],
    'latest.apk == arm64 sha256',
    substr((string)($sha['jamiatussunnah-apps-latest.apk'] ?? ''), 0, 12) . '…'
);

if ($bad > 0) { echo "UPDATES_ZIP_ABORT (ফাঁকা-জিপ বানানো হয়নি)\n"; exit(1); }

$zip = new ZipArchive();
if ($zip->open($out, ZipArchive::CREATE | ZipArchive::OVERWRITE) !== true) {
    fwrite(STDERR, "জিপ খোলা যায়নি: $out\n"); exit(1);
}
foreach (array_keys($files) as $name) {
    $zip->addFile("$src/$name", "updates/$name");
}
$zip->addFile($provFile, 'updates/.apk_provenance.json');
$verFile = "$root/server/api/version.php";
if (is_file($verFile)) {
    $zip->addFile($verFile, 'api/version.php');
}
$zip->close();

// রাইট-পরে-পড়ো: ভেতরের প্রতিটি APK-র sha256 উৎসের সঙ্গে মিলছে কি না
$z = new ZipArchive();
if ($z->open($out) !== true) { fwrite(STDERR, "বানানো জিপ খোলা যায়নি\n"); exit(1); }
$okZip = true;
foreach (array_keys($files) as $name) {
    $entry = $z->getFromName("updates/$name");
    if ($entry === false) { $okZip = false; echo "FAIL জিপে নেই: $name\n"; continue; }
    if (hash('sha256', $entry) !== $sha[$name]) { $okZip = false; echo "FAIL হ্যাশ অমিল: $name\n"; }
}
if ($z->locateName('api/version.php') === false) {
    $okZip = false;
    echo "FAIL জিপে নেই: api/version.php\n";
}
$z->close();
$say($okZip, 'জিপ-ভেতরের sha256 উৎসের সমান + api/version.php অন্তর্ভুক্ত', count($files) . ' ফাইল');

echo "ZIP: $out\n";
echo 'ফাইল: ' . (count($files) + 2) . ' · সাইজ: ' . round(filesize($out) / 1048576, 1) . " MB\n";
echo "UPLOAD: cPanel File Manager → document root → Upload → Extract (updates/ এবং api/version.php দুটিই স্বয়ংক্রিয় আপডেট হবে)\n";
echo $bad === 0 ? "UPDATES_ZIP_OK\n" : "UPDATES_ZIP_FAILURES=$bad\n";
exit($bad === 0 ? 0 : 1);
