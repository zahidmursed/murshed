<?php
/**
 * GET version.php
 * অ্যাপের স্বয়ংক্রিয়/ম্যানুয়াল আপডেট চেক এন্ডপয়েন্ট।
 * 
 * রিটার্ন ফরম্যাট:
 * {
 *   "ok": true,
 *   "version": "2.1.1",
 *   "build_number": 33,
 *   "release_notes": "...",
 *   "download_path": "download_apk.php",
 *   "apk_size": 23670716,
 *   "sha256": "..."
 * }
 */
require_once __DIR__ . '/config.php';

// updates ফোল্ডারে APK ফাইল
$apkFile = __DIR__ . '/../updates/dakhila-camera-latest.apk';
if (!file_exists($apkFile)) {
    // লোকাল ফলব্যাক যদি server/api হিসেবে এক্সিকিউট হয়
    $apkFile = dirname(__DIR__, 2) . '/updates/dakhila-camera-latest.apk';
}

$apkSize = file_exists($apkFile) ? filesize($apkFile) : 0;

// ── sha256 ক্যাশ ───────────────────────────────────────────────
// 23MB ফাইলের হ্যাশ প্রতি অনুরোধে গোনায় 200ms+ লাগে — মোবাইলে "আপডেট
// যাচাই" চাপলে ল্যাগ হয়। তাই (size, mtime) একই থাকলে ক্যাস্ট ফাইল থেকে
// হ্যাশ ফেরত দিই। APK বদলালেই mtime বদলায় — তাই ক্যাশ কখনো ভুল হ্যাশ দেয় না।
$sha256 = '';
$cacheFile = __DIR__ . '/../updates/.apk_hash.json';
if (file_exists($apkFile)) {
    $mtime = filemtime($apkFile);
    $cached = null;
    if (file_exists($cacheFile)) {
        $decoded = json_decode((string)file_get_contents($cacheFile), true);
        if (is_array($decoded)
            && ($decoded['size'] ?? null) === $apkSize
            && ($decoded['mtime'] ?? null) === $mtime
            && !empty($decoded['sha256'])) {
            $cached = (string)$decoded['sha256'];
        }
    }
    if ($cached !== null) {
        $sha256 = $cached;
    } else {
        $sha256 = hash_file('sha256', $apkFile);
        @file_put_contents($cacheFile, json_encode([
            'size'   => $apkSize,
            'mtime'  => $mtime,
            'sha256' => $sha256,
        ]), LOCK_EX);
    }
}

// ── APK থেকে আসল versionCode (অটো-ডিটেক্ট) ───────────────────────
// কেন দরকার: `flutter build --split-per-abi` দিলে Android প্রতিটি ABI-র
// versionCode-এ 1000×abi যোগ করে — build 32-এর arm64 APK = 2032, armv7 = 1032।
// হাতে নম্বর লিখে দিলে ফোন (2032) কখনোই "আপডেট পাওয়া গেছে" দেখাবে না।
// তাই APK-এর AndroidManifest.xml (binary AXML) থেকেই versionCode পড়ি —
// কেউ নম্বর না বদলালেও সবসময় সঠিক থাকে।
function apk_build_code(string $apk): int {
    if (!class_exists('ZipArchive')) return 0;
    $z = new ZipArchive();
    if ($z->open($apk) !== true) return 0;
    $raw = $z->getFromName('AndroidManifest.xml');
    $z->close();
    if ($raw === false || $raw === '') return 0;

    // AXML-এ versionCode একটি int32 attribute: 08 00 00 10 হলো
    // (attribute-এর header) এরপর little-endian ৪-বাইটের মান (2032 = F0 07 00 00)।
    // এই ৮-বাইটের গঠন versionCode-এর নিজস্ব — AXML-এ অন্য কোথাও আসে না।
    $hex = strtoupper(bin2hex($raw));
    if (preg_match('/08000010([0-9A-F]{8})/i', $hex, $m)) {
        $b = str_split($m[1], 2);
        return (int) hexdec($b[3] . $b[2] . $b[1] . $b[0]); // little-endian
    }
    return 0;
}

// ABI অফসেট (1000×abi) খুঁজে বাদ দিয়ে আসল build number
function base_build_code(int $code): int {
    if ($code <= 0) return 0;
    return (($code % 1000) + 1000) % 1000;
}

$apkCode = file_exists($apkFile) ? apk_build_code($apkFile) : 0;
$buildNumber = base_build_code($apkCode); // APK বসলে নিজে থেকেই ঠিক হবে

json_out([
    'ok'            => true,
    'version'       => '2.1.1',
    'build_number'  => $buildNumber,
    'apk_version_code' => $apkCode,   // ডায়াগনস্টিকের জন্য (ABI-অফসেটসহ)
    'release_date'  => date('Y-m-d'),
    'release_notes' => "• ডিফল্ট ল্যান সার্ভার URL যুক্ত করা হয়েছে (192.168.100.119)\n• ইন-অ্যাপ স্বয়ংক্রিয় APK আপডেট সিস্টেম\n• স্থায়িত্ব ও কর্মক্ষমতা উন্নয়ন",
    'download_path' => 'api/download_apk.php',
    'apk_size'      => $apkSize,
    'sha256'        => $sha256,
]);
