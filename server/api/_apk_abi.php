<?php
/**
 * api/_apk_abi.php — আপডেট-APK-এর **ABI-নির্বাচন** (ধাপ ৫b: ছোট APK)।
 *
 * কেন: `build_release_apk.bat` split-per-ABI বানায় — arm64 ~৩৫MB, universal
 * ~১০৪MB। আগে সার্ভার `...-latest.apk`-তে যা থাকত সেটিই সবার দিত, ফলে
 *  (ক) ৩২-বিট ফোনে ৬৪-বিট ফাইল নামত → ইনস্টলই হতো না,
 *  (খ) সবাই ৩× বড় ফাইল নামাত (মোবাইল-হটস্পটে ধীর)।
 * এখন ফোন নিজের ABI জানায় (`?abi=` কুয়েরি বা `X-Device-Abi` হেডার — login-এ
 * পাঠানো `deviceInfo.abi`-এরই ছায়া), সার্ভার সেই ভ্যারিয়েন্ট বাছলে না-পেলে
 * ডিফল্ট ফাইলে ফিরে যায়।
 *
 * নাম-নীতি (`updates/`-এ):
 *   jamiatussunnah-apps-latest.apk               ← ডিফল্ট (universal বা arm64)
 *   jamiatussunnah-apps-latest-arm64-v8a.apk     ← split
 *   jamiatussunnah-apps-latest-armeabi-v7a.apk   ← split
 *   jamiatussunnah-apps-latest-x86_64.apk        (এমুলেটর/বিরল)
 *
 * ⚠️ ABI-স্ট্রিং **শ্বেটলিস্টড** — ব্যবহারকারী-নিয়ন্ত্রিত মান কখনোই পথ-অংশে
 * বসানো হয় না (পথ-ট্রাভার্সাল আটকায়)।
 *
 * `apk_pick()`-এর `$updatesDir` প্যারামিটার শুধু টেস্টের জন্য (`tool/apk-abi-check.php`
 * দরকারিভাবে খালি টেম্প-ডির দিয়ে যাচাই করে); ডিফল্ট কলেই রুট-`updates/` ফলব্যাক
 * খোঁজে — কাস্টম ডির দিলে সেটিই চূড়ান্ত, ফলব্যাক হয় না।
 */
declare(strict_types=1);

/** সমর্থিত ABI (Flutter-এর `--split-per-abi` ফাইল-নামের সঙ্গে হুবহু মিলতে হবে)। */
const APK_ABIS = ['arm64-v8a', 'armeabi-v7a', 'x86', 'x86_64'];

/** ডিফল্ট ফাইলের মূল-নাম (একটিই, ABI ট্যাগ শেষে বসে)। */
const APK_STEM = 'jamiatussunnah-apps-latest';

/** request থেকে ABI — কুয়েরি আগে, হেডার পরে; অবৈধ/অচেনা মান → খালি স্ট্রিং। */
function apk_abi_requested(): string
{
    $raw = (string)($_GET['abi'] ?? ($_SERVER['HTTP_X_DEVICE_ABI'] ?? ''));
    $raw = strtolower(trim($raw));
    return in_array($raw, APK_ABIS, true) ? $raw : '';
}

/**
 * বাছাই: চাওয়া ABI-র ফাইল থাকলে সেটি, নাহলে ডিফল্ট `...-latest.apk`।
 * ফেরত: ['path' => ?string, 'abi' => string (যা চাওয়া হয়েছিল),
 *         'variant' => ?string (যে ফাইলটা বাছা হলো তার ABI ট্যাগ)]
 */
function apk_pick(?string $updatesDir = null): array
{
    $abi   = apk_abi_requested();
    $custom = $updatesDir !== null;
    $dirs  = $custom ? [$updatesDir]
        : [__DIR__ . '/../updates', dirname(__DIR__, 2) . '/updates'];

    $names = [];
    if ($abi !== '') {
        $names[] = [APK_STEM . '-' . $abi . '.apk', $abi];
    }
    $names[] = [APK_STEM . '.apk', null];

    foreach ($dirs as $dir) {
        foreach ($names as $c) {
            $path = rtrim($dir, '/\\') . DIRECTORY_SEPARATOR . $c[0];
            if (is_file($path)) {
                return ['path' => $path, 'abi' => $abi, 'variant' => $c[1]];
            }
        }
    }
    return ['path' => null, 'abi' => $abi, 'variant' => null];
}
