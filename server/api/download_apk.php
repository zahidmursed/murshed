<?php
/**
 * GET download_apk.php
 * অ্যাপ আপডেট APK সরাসরি স্ট্রিম করে।
 * কোনো টোকেন অথেনটিকেশন আবশ্যক নয় যেন যেকোনো শিক্ষক সহজে আপডেট ডাউনলোড করতে পারেন।
 */
require_once __DIR__ . '/config.php';

// updates ফোল্ডারে APK ফাইল
$apkFile = __DIR__ . '/../updates/dakhila-camera-latest.apk';
if (!file_exists($apkFile)) {
    $apkFile = dirname(__DIR__, 2) . '/updates/dakhila-camera-latest.apk';
}

if (!file_exists($apkFile)) {
    fail('NOT_FOUND', 'APK ফাইল পাওয়া যায়নি', 404);
}

$filename = 'dakhila-camera-update.apk';
header('Content-Description: File Transfer');
header('Content-Type: application/vnd.android.package-archive');
header('Content-Disposition: attachment; filename="' . $filename . '"');
header('Expires: 0');
header('Cache-Control: must-revalidate');
header('Pragma: public');
header('Content-Length: ' . (string)filesize($apkFile));
header('X-Content-Type-Options: nosniff');

readfile($apkFile);
exit;
