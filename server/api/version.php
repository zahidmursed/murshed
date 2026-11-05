<?php
/**
 * GET version.php
 * অ্যাপের স্বয়ংক্রিয়/ম্যানুয়াল আপডেট চেক এন্ডপয়েন্ট।
 *
 * `version` ও `build_number` — দুটোই **APK থেকেই** পড়া হয় (`_apk_manifest.php`),
 * কোনোটিই এখানে হাতে লেখা নেই। তাই `pubspec.yaml`-এ সংস্করণ-নাম/বিল্ড-নম্বর
 * বদলালে (যেমন `-VersionBump patch`) এখানে কিছুই বদলাতে হবে না — নিজে থেকেই
 * সঠিক মান দেখাবে।
 *
 * রিটার্ন ফরম্যাট:
 * {
 *   "ok": true,
 *   "version": "2.1.1",        // APK-র manifest থেকে (versionName)
 *   "build_number": 47,         // একইভাবে APK থেকে, ABI-অফসেট খুঁজে বাদ দিয়ে
 *   "apk_version_code": 2047,    // ডায়াগনস্টিক — কাঁচা versionCode (ABI-অফসেটসহ)
 *   "release_notes": "...",
 *   "download_path": "download_apk.php",
 *   "apk_size": 23670716,
 *   "sha256": "..."
 * }
 */
require_once __DIR__ . '/config.php';
require_once __DIR__ . '/_apk_manifest.php';
require_once __DIR__ . '/_apk_abi.php';

// ── ABI-বাছাই (ধাপ ৫b: ছোট APK) ────────────────────────────────────
// ফোন `X-Device-Abi` (বা `?abi=`) পাঠায় → সেই ভ্যারিয়েন্টের ফাইল বাছা হয়;
// না-থাকলে ডিফল্ট `...-latest.apk`। এতে ৩২-বিট ফোনে ৩২-বিট ফাইল নামে
// (আগে arm64 ফাইল নামত → ইনস্টলই হতো না), আর সাইজ ~৩× কমে।
$pick    = apk_pick();
$apkFile = $pick['path'];

$apkSize = $apkFile !== null ? filesize($apkFile) : 0;

// ── sha256 ক্যাশ ───────────────────────────────────────────────
// ১০০MB ফাইলের হ্যাশ প্রতি অনুরোধে গোনায় সময় লাগে — মোবাইলে "আপডেট যাচাই"
// চাপলে ল্যাগ হয়। তাই (size, mtime) একই থাকলে ক্যাশ থেকে হ্যাশ ফেরত দেওয়া হয়।
// ⚠️ ABI-ভ্যারিয়েন্ট বাড়ায় ক্যাশ এখন **ফাইল-নাম ধরে** রাখে — নাহলে arm64-এর
// হ্যাশ armv7-এর রেসপন্সে লেগে অ্যাপ প্রতিবার `SHA_MISMATCH`-এ আপডেট ফেল করত।
$sha256 = '';
$cacheFile = dirname((string)($apkFile ?: __DIR__ . '/../updates/x')) . '/.apk_hash.json';
if ($apkFile !== null) {
    $size  = (int)filesize($apkFile);
    $mtime = (int)filemtime($apkFile);
    $key   = basename($apkFile);
    $all   = [];
    if (is_file($cacheFile)) {
        $decoded = json_decode((string)file_get_contents($cacheFile), true);
        // পুরোনো শেপ (একটি অবজেক্ট) হলে উপেক্ষা — নতুন শেপ: {name: {...}}
        if (is_array($decoded) && isset($decoded['sha256'])) {
            $decoded = [];
        }
        $all = is_array($decoded) ? $decoded : [];
    }
    $row = $all[$key] ?? null;
    if (is_array($row)
        && (int)($row['size'] ?? -1) === $size
        && (int)($row['mtime'] ?? -1) === $mtime
        && !empty($row['sha256'])) {
        $sha256 = (string)$row['sha256'];
    } else {
        $sha256 = hash_file('sha256', $apkFile);
        $all[$key] = ['size' => $size, 'mtime' => $mtime, 'sha256' => $sha256];
        @file_put_contents($cacheFile, json_encode($all), LOCK_EX);
    }
}

// ── APK থেকে সংস্করণ-নাম ও বিল্ড-নম্বর (অটো-ডিটেক্ট) ──────────────
// `--split-per-abi` বিল্ডে Android প্রতিটি ABI-র versionCode-এ 1000×abi যোগ করে
// (build 47-এর arm64 = 2047, armv7 = 1047) — তাই `base_build_code()` দিয়ে অফসেট
// খুঁজে বাদ দিতে হয়, নইলে ফোনে "আপডেট পাওয়া গেছে" কখনোই দেখাবে না।
$manifest = $apkFile !== null ? apk_manifest_info($apkFile) : [];
$apkCode = (int)($manifest['versionCode'] ?? 0);
$buildNumber = base_build_code($apkCode); // APK বসলে নিজে থেকেই ঠিক হবে

// সংস্করণ-নামও একই APK থেকে। APK না থাকলে বা পার্স ব্যর্থ হলে এই ডিফল্ট —
// APK ছাড়া সাইটে সংস্করণ-তথ্যের উপায়ই নেই, তাই ফলব্যাক রাখা দরকার।
$versionName = trim((string)($manifest['versionName'] ?? ''));
if ($versionName === '') {
    $versionName = '2.1.1';
}

// ডাউনলোডও যেন একই ভ্যারিয়েন্ট পায় — ABI কুয়েরিতে বহন করানো হয়
$downloadPath = 'api/download_apk.php'
    . ($pick['abi'] !== '' ? '?abi=' . rawurlencode($pick['abi']) : '');


json_out([
    'ok'            => true,
    'version'       => $versionName,
    'build_number'  => $buildNumber,
    'apk_version_code' => $apkCode,   // ডায়াগনস্টিকের জন্য (ABI-অফসেটসহ)
    'release_date'  => date('Y-m-d'),
    'release_notes' => "• গ্রুপ কলে কথা এখন স্পিকারে আসে (আগে কানে-লাগানো ছোট স্পিকারে ছিল); মাইক চালু না-হলে কারণ দেখায় আর আবার চাপা যায় (সংস্করণ ৮০ থেকে)
• নতুন বা ছোট কথোপকথনের বার্তা আর বাদ পড়ত না — নোটিফিকেশনে আসত, থ্রেড খালি থাকত; পুল-কার্সর ঠিক করা হয়েছে (সংস্করণ ৭৯ থেকে)
• উত্তর (Reply) দিলে কোন বার্তার উত্তর, সেটি এখন বাবলের ভেতরে উদ্ধৃতি-লাইনে দেখায় (সংস্করণ ৭৮ থেকে)
• কল চাপলে যাঁকে ডাকা হচ্ছে তিনি ভুলভাবে বেছে যাওয়া হতো («এই ব্যক্তি এই কথোপকথনে নেই») — সার্ভার-পক্ষ ঠিক হয়েছে, পুরোনো সংস্করণেও চলবে
• আপডেট-পরীক্ষায় এখন নিজের বিল্ড নম্বরও দেখায় (সংস্করণ ৭৭ থেকে)
• বার্তায় দীর্ঘ-চাপ: কপি · উত্তর · এগিয়ে দিন · সংশোধন (৫ মিনিট) · সবার-থেকে ফিরিয়ে নিন (২ মিনিট) · শুধু এই ফোনে লুকান
• ফিরিয়ে নেওয়া বার্তা আর লেখা বা ফাইলের নাম দেখায় না; সংযোগ-বিহীন কিউ-থাকা বার্তাও বাতিল করা যায়
• সিঙ্ক-স্ক্রিনের \"সব ঠিক করুন\" প্রতিটি সমস্যার আসল কারণ আলাদা করে বলে (মোবাইল ডেটা চালু / Apache বন্ধ)
• 📎 ফাইল এখন ফোনে খোলা যায় (ছবি/PDF/Word/Excel) — আগে ডাউনলোড হলেও খোলার অ্যাপ না-পেয়ে ভুল দেখাত
• চ্যাটে ফাইল টুকরো-টুকরো করে যায়; মাঝপথে থামলে বাকিটুকু থেকে আবার শুরু হয়
• গ্রুপ কল (LAN, ৪ জন পর্যন্ত) — একসাথে কথা, কে যোগ দিয়েছে বা কেটে গেছে দেখায়
• কল রিং হলে 'ওপাশের ফোনে পৌঁছেছে' নোটিশ; ফোন নীরব থাকলেও সংযোগ আর ভাঙে না
• নতুন বার্তায় লাইভ অ্যালার্ট, পাসওয়ার্ড Argon2id, সেশন বাতিল, চ্যাট-সার্চ",
    'download_path' => $downloadPath,
    'apk_size'      => $apkSize,
    'sha256'        => $sha256,
    // ডিবাগ: কোন ABI চাওয়া হয়েছিল আর কোন ফাইল বাছা হয়েছে (ছোট-APK ফ্লো)
    'abi'           => $pick['abi'],
    'apk_variant'   => $pick['variant'],
]);
