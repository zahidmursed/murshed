<?php
/**
 * GET download_apk.php  (ঐচ্ছিক: ?abi=arm64-v8a বা হেডার X-Device-Abi)
 * অ্যাপ আপডেটের APK সরাসরি স্ট্রিম করে — কোনো টোকেন লাগে না, যাতে যেকোনো
 * শিক্ষক/প্রধান Settings → "আপডেট যাচাই" চেপে আপডেট নিতে পারেন।
 *
 * ⚠️ `version.php` যে ফাইলটা নিয়ে সাইজ/sha256 বলেছিল, **সেটিই** দিতে হবে —
 * তাই বাছাইটা একই হেল্পারে (`_apk_abi.php`) রাখা হয়েছে। ভুল ভ্যারিয়েন্ট নামলে
 * অ্যাপ `SHA_MISMATCH`-এ ডাউনলোড ফেল করবে (এটিই প্রমাণ যে দুটো এক জায়গা থেকে
 * বাছা হয়)।
 */
require_once __DIR__ . '/config.php';
require_once __DIR__ . '/_apk_abi.php';

$pick = apk_pick();
$apkFile = $pick['path'];
if ($apkFile === null) {
    fail('NOT_FOUND', 'APK ফাইল পাওয়া যায়নি', 404);
}

// নামে ABI ট্যাগ থাকে — ফোনে কী নামাচ্ছে দেখেই বোঝা যায় (৩২/৬৪-বিট সন্দেহে)
$filename = 'jamiatussunnah-apps-update'
    . ($pick['variant'] !== null ? '-' . $pick['variant'] : '') . '.apk';

$size = (int)filesize($apkFile);
header('Content-Description: File Transfer');
header('Content-Type: application/vnd.android.package-archive');
header('Content-Disposition: attachment; filename="' . $filename . '"');
header('Expires: 0');
header('Cache-Control: must-revalidate');
header('Pragma: public');
header('Content-Length: ' . (string)$size);
header('X-Content-Type-Options: nosniff');
header('X-Apk-Abi: ' . ($pick['variant'] ?? 'default'));

if (ob_get_level() > 0) {
    ob_end_clean();      // ১০০MB বডি বাফারে ধরলে PHP-মেমোরি ফাতা-বাঁধা
}
set_time_limit(0);
readfile($apkFile);
exit;
