<?php
/**
 * build-hotfix-mbstring-zip.php
 * mbstring polyfill সহ config.php + register.php হটফিক্স।
 *
 * গুরুত্বপূর্ণ: এই zip-এ config.php আছে — তাই extract করার পরে
 * লাইভের api/config.php-তে DB credentials হারিয়ে যাবে।
 * তাই এই zip-টা আলাদাভাবে extract করবেন না — শুধু
 * jamiatussunnah-hotfix-mbstring.zip থেকে api/config.php হাতে
 * ডাউনলোড করে cPanel → File Manager → Edit করে polyfill block
 * লাইভের config.php-তে যোগ করুন (নিচের নির্দেশনা দেখুন)।
 *
 * অথবা: register.php-ই যথেষ্ট যদি config.php আলাদা update করেন।
 */
declare(strict_types=1);

$root = dirname(__DIR__, 2);
$out  = __DIR__ . '/jamiatussunnah-hotfix-mbstring.zip';
@unlink($out);

$z = new ZipArchive();
$z->open($out, ZipArchive::CREATE | ZipArchive::OVERWRITE);

// register.php — production ready (debug code ছাড়া)
$z->addFile($root . '/server/api/register.php', 'api/register.php');
$z->addFile($root . '/server/api/translit.php', 'api/translit.php');
$z->addFile($root . '/server/api/call_signal_send.php', 'api/call_signal_send.php');
$z->addFile($root . '/server/api/_pusher_lib.php', 'api/_pusher_lib.php');
$z->addFile($root . '/server/api/_chat_lib.php', 'api/_chat_lib.php');
$z->addFile($root . '/server/api/call_create.php', 'api/call_create.php');
$z->addFile($root . '/server/api/call_ice.php', 'api/call_ice.php');
$z->addFile($root . '/server/admin/index.php', 'admin/index.php');
$z->addFile($root . '/server/admin/messages.php', 'admin/messages.php');
$z->addFile($root . '/server/admin/assets/rtc.js', 'admin/assets/rtc.js');

// config-hosting.php → লাইভে api/config.php হিসেবে যাবে
// ⚠️ এটি extract করবেন না সরাসরি — হাতে polyfill block কপি করুন
$z->addFile(__DIR__ . '/config-hosting.php', 'config-hosting-WITH-POLYFILL.php');

$z->close();
echo "ZIP: $out\n";
echo "Size: " . round(filesize($out)/1024) . " KB\n";

// verify
$z = new ZipArchive();
$z->open($out);
$reg    = (string)$z->getFromName('api/register.php');
$cfg    = (string)$z->getFromName('config-hosting-WITH-POLYFILL.php');
$checks = [
    'config.php নেই (safe)'          => $z->locateName('api/config.php') === false,
    'register.php আছে'               => $z->locateName('api/register.php') !== false,
    'config-hosting polyfill আছে'    => $z->locateName('config-hosting-WITH-POLYFILL.php') !== false,
    'polyfill mb_strlen আছে'         => strpos($cfg, 'mb_strlen') !== false,
    'polyfill mb_substr আছে'         => strpos($cfg, 'mb_substr') !== false,
    'register mb_strlen ব্যবহার করে' => strpos($reg, 'mb_strlen') !== false,
    'register debug code নেই'        => strpos($reg, 'set_exception_handler') === false,
];
$z->close();
$bad = 0;
foreach ($checks as $label => $ok) {
    echo ($ok ? 'PASS ' : 'FAIL ') . $label . "\n";
    if (!$ok) $bad++;
}
echo $bad === 0 ? "HOTFIX_ZIP_OK\n" : "HOTFIX_ZIP_FAILURES=$bad\n";
exit($bad === 0 ? 0 : 1);
