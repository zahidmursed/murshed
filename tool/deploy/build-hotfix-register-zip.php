<?php
/**
 * build-hotfix-register-zip.php — register.php 500 ঠিক করার হটফিক্স।
 *
 * কী ঠিক হয়েছে:
 *  - registration_requests ও registration_attempts টেবিল না থাকলে auto-create
 *  - fix-schema.php-এও এই টেবিল যোগের চেক আছে
 *
 * ব্যবহার: php tool/deploy/build-hotfix-register-zip.php
 * তারপর: jamiatussunnah-hotfix-register.zip → cPanel File Manager-এ এক্সট্র্যাক্ট
 */
declare(strict_types=1);

$root = dirname(__DIR__, 2);
$out  = __DIR__ . '/jamiatussunnah-hotfix-register.zip';
@unlink($out);

$files = [
    'api/register.php',    // টেবিল auto-create সহ
    'api/fix-schema.php',  // registration টেবিল চেক যোগ; কাজ শেষে মুছতে হবে
];

$z = new ZipArchive();
if ($z->open($out, ZipArchive::CREATE | ZipArchive::OVERWRITE) !== true) {
    fwrite(STDERR, "ZIP খোলা যায়নি\n");
    exit(1);
}
$n = 0;
foreach ($files as $rel) {
    if ($rel === 'api/fix-schema.php') {
        $src = __DIR__ . '/fix-schema.php';
    } else {
        $src = $root . '/server/' . $rel;
    }
    if (!is_file($src)) {
        fwrite(STDERR, "নেই: $src\n");
        exit(1);
    }
    $z->addFile($src, $rel);
    echo "ADD $rel\n";
    $n++;
}
$z->close();
echo "ZIP: $out\nফাইল: $n · সাইজ: " . round(filesize($out) / 1024) . " KB\n";

// যাচাই
$z = new ZipArchive();
$z->open($out);
$reg = (string)$z->getFromName('api/register.php');
$fix = (string)$z->getFromName('api/fix-schema.php');
$checks = [
    'config.php নেই (লাইভের config অটুট)'           => $z->locateName('api/config.php') === false,
    'register.php আছে'                               => $z->locateName('api/register.php') !== false,
    'fix-schema.php আছে'                             => $z->locateName('api/fix-schema.php') !== false,
    'register — registration_requests CREATE আছে'    => strpos($reg, 'registration_requests') !== false,
    'register — registration_attempts CREATE আছে'    => strpos($reg, 'registration_attempts') !== false,
    'fix-schema — registration_requests চেক আছে'    => strpos($fix, 'registration_requests') !== false,
];
$z->close();
$bad = 0;
foreach ($checks as $label => $ok) {
    echo ($ok ? 'PASS ' : 'FAIL ') . $label . "\n";
    if (!$ok) $bad++;
}
echo $bad === 0 ? "HOTFIX_ZIP_OK\n" : "HOTFIX_ZIP_FAILURES=$bad\n";
exit($bad === 0 ? 0 : 1);
