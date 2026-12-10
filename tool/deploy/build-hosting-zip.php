<?php
/**
 * tool/deploy/build-hosting-zip.php — হোস্টিং-আপলোডযোগ্য webroot ZIP বানায়।
 * ---------------------------------------------------------------------------
 * উৎস = `server/` (ক্যানোনিকাল), শুধু ডিপ্লয়-মানগুলো বদলানো:
 *  - api/config.php → config-hosting.php টেমপ্লেট (DB প্লেসহোল্ডার, সাবডোমেইন, STUN)
 *  - সেটআপ-স্ক্রিপ্ট (`create-admin.php`, `fix-schema.php`) **ডিফল্টে বাদ** —
 *    P0: লাইভ আপডেট-জিপে কখনোই ওয়েব-খোলা সেটআপ-এন্ডপয়েন্ট যাবে না।
 *    নতুন/খালি ডাটাবেজে একবার দরকার হলে `--with-setup` দিয়ে জিপ বানান, কাজ
 *    শেষে লাইভ থেকে ফাইল দুটি মুছে ফেলুন।
 *  - রুট .htaccess → **কার্যকর served সংস্করণ** (admin/assets/rtc.js-ছাড়সহ;
 *    সোর্স htdocs.htaccess-এ সেই ছাড় নেই, সেটি দিলে কল/চ্যাট ভাঙত)
 *  - updates/ (APK) বাদ — প্রাথমিক ডিপ্লয়ে লাগে না; OTA-র সময় আলাদা আপলোড।
 *
 * চালানো:  php tool/deploy/build-hosting-zip.php [--with-setup]
 * ফল:     tool/deploy/jamiatussunnah-hosting.zip  (cPanel-এ আপলোড → Extract)
 */
declare(strict_types=1);
$withSetup = in_array('--with-setup', $argv ?? [], true);
$root = dirname(__DIR__, 2);          // রিপো-রুট
$dep  = __DIR__;                       // tool/deploy
$server = "$root/server";
$out = "$dep/jamiatussunnah-hosting.zip";

$zip = new ZipArchive();
if ($zip->open($out, ZipArchive::CREATE | ZipArchive::OVERWRITE) !== true) {
    fwrite(STDERR, "ZIP খোলা যায়নি: $out\n"); exit(1);
}
$n = 0;
$add = function (string $abs, string $rel) use ($zip, &$n): void {
    if (!is_file($abs)) { fwrite(STDERR, "নেই: $abs\n"); exit(1); }
    $zip->addFile($abs, $rel);
    $n++;
};
$addTree = function (string $dir, string $prefix) use ($add): void {
    $it = new RecursiveIteratorIterator(
        new RecursiveDirectoryIterator($dir, FilesystemIterator::SKIP_DOTS),
        RecursiveIteratorIterator::LEAVES_ONLY);
    foreach ($it as $f) {
        if (!$f->isFile()) continue;
        $rel = $prefix . '/' . str_replace('\\', '/', substr($f->getPathname(), strlen($dir) + 1));
        $add($f->getPathname(), $rel);
    }
};

// রুট .htaccess — কার্যকর served সংস্করণ (রিপো-রুটে)
$add("$root/.htaccess", '.htaccess');

// api/ — config.php বাদে সব, তারপর হোস্টিং config + create-admin
$it = new RecursiveIteratorIterator(
    new RecursiveDirectoryIterator("$server/api", FilesystemIterator::SKIP_DOTS),
    RecursiveIteratorIterator::LEAVES_ONLY);
foreach ($it as $f) {
    if (!$f->isFile()) continue;
    $rel = 'api/' . str_replace('\\', '/', substr($f->getPathname(), strlen("$server/api") + 1));
    if ($rel === 'api/config.php') continue;   // LAN কনফিগ বাদ
    $add($f->getPathname(), $rel);
}
$add("$dep/config-hosting.php", 'api/config.php');
if ($withSetup) {
    // একবার-ব্যবহারের ইনস্টল-স্ক্রিপ্ট: শুধু নতুন ডাটাবেজে, --with-setup দিলে
    $add("$dep/create-admin.php", 'api/create-admin.php');
    // পুরোনো/আংশিক স্কিমার device-কলাম যোগ করার একবার-চলানো ফিক্স (#৯৯)
    $add("$dep/fix-schema.php", 'api/fix-schema.php');
}
$addTree("$server/admin", 'admin');

// uploads/ — শুধু .htaccess (ছবি/ডক নয়; ফোল্ডার নিজেই তৈরি হবে)
$add("$server/uploads/.htaccess", 'uploads/.htaccess');

$zip->close();
echo "ZIP তৈরি: $out\n";
echo "ফাইল: $n · সাইজ: " . round(filesize($out) / 1024) . " KB\n";

// যাচাই: জিপের ভেতর config.php হোস্টিং-টেমপ্লেট কি না + মূল ফাইল আছে কি না
$z = new ZipArchive();
$z->open($out);
$cfg = $z->getFromName('api/config.php');
$rtcJs  = (string)$z->getFromName('admin/assets/rtc.js');
$chatJs = (string)$z->getFromName('admin/assets/chat_live.js');

// Pusher key কখনো এই ফাইলে হার্ডকোড করা যাবে না — এই ফাইলটি git-এ ট্র্যাকড।
// প্রত্যাশিত কী আসে লোকাল (gitignore-কৃত) config-hosting.local.php থেকে;
// না থাকলে শুধু "কী বসানো আছে কি না" যাচাই হয়, মান জানা না-থাকলেও।
$expectKey = defined('PUSHER_KEY') ? (string)PUSHER_KEY : '';
$cfgKeyOk  = $expectKey !== ''
    ? strpos($cfg, "'" . $expectKey . "'") !== false
    : (strpos($cfg, 'PUT_PUSHER_KEY') === false && preg_match('/PUSHER_KEY[^0-9a-f]*[0-9a-f]{20,}/i', $cfg) === 1);

$checks = [
    // placeholder বাদ = real value বসানো আছে; placeholder থাকলে মানে এখনো পূরণ করা হয়নি
    'config DB বসানো (placeholder নেই)' => strpos($cfg, 'PUT_DB_NAME') === false,
    'config সাবডোমেইন'      => strpos($cfg, 'jamiatussunnah.charkamlapurmadrasa.com') !== false,
    'config STUN'           => strpos($cfg, 'stun:stun.l.google.com') !== false,
    'config TURN (Metered) বসানো' => strpos($cfg, 'turn:global.relay.metered.ca') !== false
        && strpos($cfg, 'YOUR_USERNAME') === false,
    'config Pusher চালু'    => strpos($cfg, 'PUSHER_ENABLED') !== false && $cfgKeyOk,
    'config Pusher Secret বসানো (placeholder নেই)' => strpos($cfg, 'PUT_PUSHER_SECRET') === false,
    'call_ice.php আছে'      => $z->locateName('api/call_ice.php') !== false,
    'pusher_auth.php আছে'   => $z->locateName('api/pusher_auth.php') !== false,
    '_pusher_lib.php আছে'   => $z->locateName('api/_pusher_lib.php') !== false,
    'config সময়-অঞ্চল (Asia/Dhaka)' => strpos($cfg, "date_default_timezone_set('Asia/Dhaka')") !== false,
    'config প্লেইন-পাসওয়ার্ড নেই' => strpos($cfg, 'const PASSWORD_STORAGE') === false
        && strpos($cfg, "ADD COLUMN password_plain") === false,
    'setup স্ক্রিপ্ট বাদ (P0)' => $withSetup
        ? ($z->locateName('api/create-admin.php') !== false && $z->locateName('api/fix-schema.php') !== false)
        : ($z->locateName('api/create-admin.php') === false && $z->locateName('api/fix-schema.php') === false),
    'rtc.js আছে'            => $z->locateName('admin/assets/rtc.js') !== false,
    'chat_live.js আছে'      => $z->locateName('admin/assets/chat_live.js') !== false,
    'chat_live.js Pusher মোড' => strpos($chatJs, 'isPusherMode') !== false
        && strpos($chatJs, 'pusherConnect') !== false
        && strpos($chatJs, 'pusher_auth.php') !== false,
    'rtc.js HTTP সিগন্যাল'  => strpos($rtcJs, 'call_signals_pull.php') !== false
        && strpos($rtcJs, 'call_signal_send.php') !== false
        && strpos($rtcJs, 'sendSignalFrame') !== false,
    'ws-পথ হার্ডকোড বাদ'    => strpos($rtcJs, "'/Jamiatussunnah_apps/ws/'") === false
        && strpos($chatJs, "'/Jamiatussunnah_apps/ws/'") === false,
    'রুট .htaccess rtc-ছাড়' => strpos($z->getFromName('.htaccess'), 'admin/assets/rtc.js') !== false
        || strpos($z->getFromName('.htaccess'), 'Jamiatussunnah_apps/|dakhila_camera/') !== false,
    'LAN config বাদ'        => strpos($cfg, "'dakhila_camera'") === false,
];
$z->close();
$bad = 0;
foreach ($checks as $label => $ok) {
    echo ($ok ? 'PASS ' : 'FAIL ') . $label . "\n";
    if (!$ok) $bad++;
}
echo $bad === 0 ? "HOSTING_ZIP_OK\n" : "HOSTING_ZIP_FAILURES=$bad\n";
exit($bad === 0 ? 0 : 1);