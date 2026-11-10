<?php
/**
 * tool/deploy/build-hosting-zip.php — হোস্টিং-আপলোডযোগ্য webroot ZIP বানায়।
 * ---------------------------------------------------------------------------
 * উৎস = `server/` (ক্যানোনিকাল), শুধু ডিপ্লয়-মানগুলো বদলানো:
 *  - api/config.php → config-hosting.php টেমপ্লেট (DB প্লেসহোল্ডার, সাবডোমেইন, STUN)
 *  - api/create-admin.php → একবার-ব্যবহারযোগ্য প্রথম-অ্যাডমিন স্ক্রিপ্ট
 *  - রুট .htaccess → **কার্যকর served সংস্করণ** (admin/assets/rtc.js-ছাড়সহ;
 *    সোর্স htdocs.htaccess-এ সেই ছাড় নেই, সেটি দিলে কল/চ্যাট ভাঙত)
 *  - updates/ (APK) বাদ — প্রাথমিক ডিপ্লয়ে লাগে না; OTA-র সময় আলাদা আপলোড।
 *
 * চালানো:  php tool/deploy/build-hosting-zip.php
 * ফল:     tool/deploy/jamiatussunnah-hosting.zip  (cPanel-এ আপলোড → Extract)
 */
declare(strict_types=1);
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
$add("$dep/create-admin.php", 'api/create-admin.php');

// admin/ — পুরো ট্রি (.htaccess, assets, style.css সহ)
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
$checks = [
    'config DB প্লেসহোল্ডার' => strpos($cfg, 'PUT_DB_NAME') !== false,
    'config সাবডোমেইন'      => strpos($cfg, 'jamiatussunnah.charkamlapurmadrasa.com') !== false,
    'config STUN'           => strpos($cfg, 'stun:stun.l.google.com') !== false,
    'call_ice.php আছে'      => $z->locateName('api/call_ice.php') !== false,
    'create-admin আছে'      => $z->locateName('api/create-admin.php') !== false,
    'rtc.js আছে'            => $z->locateName('admin/assets/rtc.js') !== false,
    'chat_live.js আছে'      => $z->locateName('admin/assets/chat_live.js') !== false,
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