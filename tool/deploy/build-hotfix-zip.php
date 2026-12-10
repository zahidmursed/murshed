<?php
/**
 * build-hotfix-zip.php — **শুধু বদলানো ফাইল** নিয়ে ছোট লাইভ-প্যাচ জিপ (#৯৯/#১০০)।
 *
 * কেন: পুরো hosting-zip এক্সট্র্যাক্ট করলে `api/config.php` **টেমপ্লেট**
 * (DB প্লেসহোল্ডার) দিয়ে লাইভের কাজ-করা config মুছে যাওয়ার ঝুঁকি। এই জিপে
 * config.php নেই — শুধু ঠিক যে ফাইলগুলো বদলেছে; ডকুমেন্ট-রুটে এক্সট্র্যাক্ট
 * করলেই হবে, কিছু কনফিগার করতে হয় না।
 *
 *   php tool/deploy/build-hotfix-zip.php
 */
declare(strict_types=1);

$root = dirname(__DIR__, 2);
$out  = __DIR__ . '/jamiatussunnah-hotfix-99-100.zip';
@unlink($out);

$files = [
    'admin/users.php',
    'admin/_layout.php',
    'admin/index.php',
    'admin/chat.php',
    'admin/call.php',
    'admin/assets/rtc.js',
    'admin/assets/chat_live.js',
    'api/login.php',
    'api/fix-schema.php',   // একবার-চালানো; কাজ শেষে মুছতে হবে
];

$z = new ZipArchive();
if ($z->open($out, ZipArchive::CREATE | ZipArchive::OVERWRITE) !== true) {
    fwrite(STDERR, "ZIP খোলা যায়নি\n");
    exit(1);
}
$n = 0;
foreach ($files as $rel) {
    // fix-schema কেবল deploy-কিটে থাকে; লাইভে api/ দরকার
    $src = $rel === 'api/fix-schema.php'
        ? __DIR__ . '/fix-schema.php'
        : $root . '/server/' . $rel;
    if (!is_file($src)) {
        fwrite(STDERR, "নেই: $rel\n");
        exit(1);
    }
    $z->addFile($src, $rel);
    $n++;
}
$z->close();
echo "ZIP: $out\nফাইল: $n · সাইজ: " . round(filesize($out) / 1024) . " KB\n";

$z = new ZipArchive();
$z->open($out);
$rtc = (string)$z->getFromName('admin/assets/rtc.js');
$checks = [
    'config.php নেই (লাইভের config অটুট)' => $z->locateName('api/config.php') === false,
    'fix-schema আছে'                      => $z->locateName('api/fix-schema.php') !== false,
    'rtc.js HTTP সিগন্যাল'                => strpos($rtc, 'call_signals_pull.php') !== false
        && strpos($rtc, 'sendSignalFrame') !== false,
    'JS ক্যাশ-বাস্ট (chat.php)'            => strpos((string)$z->getFromName('admin/chat.php'), 'assets/rtc.js?v=') !== false,
    'login ফলব্যাক'                        => strpos((string)$z->getFromName('api/login.php'), 'ন্যূনতম কলামে ফলব্যাক') !== false,
];
$z->close();
$bad = 0;
foreach ($checks as $label => $ok) {
    echo ($ok ? 'PASS ' : 'FAIL ') . $label . "\n";
    if (!$ok) { $bad++; }
}
echo $bad === 0 ? "HOTFIX_ZIP_OK\n" : "HOTFIX_ZIP_FAILURES=$bad\n";
exit($bad === 0 ? 0 : 1);
