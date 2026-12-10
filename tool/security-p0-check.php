<?php
/**
 * tool/security-p0-check.php — P0 নিরাপত্তা-সেটের **শুধু-পড়া** গেট।
 * ---------------------------------------------------------------------------
 * কোনো ডেটাবেস/সার্ভার ছোঁয় না — সোর্স ফাইল মিলিয়েই দাবি করে:
 *
 *   S1  সময়-অঞ্চল তিন কনফিগেই `Asia/Dhaka`-পিন (PHP UTC-DB ঢাকা ফাঁক বন্ধ)
 *   S2  `PASSWORD_STORAGE`/'plain' মোডের কোড আর নেই (শুধু হ্যাশ)
 *   S3  স্কিমা (LAN + হোস্টিং) থেকে `password_plain` কলাম বাদ
 *   S4  admin/users.php প্লেইন কলাম পড়ে/লেখে না, পুরোনো মানও দেখায় না
 *   S5  change_password.php-এ প্লেইন-মোডের সতর্কবার্তা নেই
 *   S6  create_user.php শুধু হ্যাশ লিখে
 *   S7  `api/`↔`server/api/` ও `admin/`↔`server/admin/` মিরর অভিন্ন
 *   S8  হোস্টিং-জিপ ডিফল্টে create-admin/fix-schema বাদ (`--with-setup` ছাড়া)
 *   S9  লগইন যাচাই এখনো `password_verify`-ভিত্তিক
 *
 * চালানো:  php tool/security-p0-check.php
 * ফল:      SECURITY_P0_PASS  (exit 0) / SECURITY_P0_FAILURES=N (exit 1)
 */
declare(strict_types=1);

$root = dirname(__DIR__);
$read = function (string $rel) use ($root): string {
    $p = $root . '/' . $rel;
    return is_file($p) ? (string)file_get_contents($p) : '';
};

$cfgApi     = $read('api/config.php');
$cfgServer  = $read('server/api/config.php');
$cfgHost    = $read('tool/deploy/config-hosting.php');
$adminUsers = $read('admin/users.php');
$adminPw    = $read('admin/change_password.php');
$createUser = $read('api/create_user.php');
$schemaLan  = $read('schema.sql');
$schemaHost = $read('server/schema.sql');
$schemaDep  = $read('tool/deploy/schema-hosting.sql');
$builder    = $read('tool/deploy/build-hosting-zip.php');
$login      = $read('api/login.php');

$mk = fn(bool $ok, string $got): array => ['ok' => $ok, 'got' => $got];

$tz = "date_default_timezone_set('Asia/Dhaka')";

$checks = [
    'S1 সময়-অঞ্চল তিন কনফিগেই Asia/Dhaka' => $mk(
        strpos($cfgApi, $tz) !== false
            && strpos($cfgServer, $tz) !== false
            && strpos($cfgHost, $tz) !== false,
        'api=' . (strpos($cfgApi, $tz) !== false ? 'yes' : 'NO')
            . ' server=' . (strpos($cfgServer, $tz) !== false ? 'yes' : 'NO')
            . ' hosting=' . (strpos($cfgHost, $tz) !== false ? 'yes' : 'NO')
    ),
    'S2 প্লেইন-মোড কোড নেই (তিন কনফিগ)' => $mk(
        strpos($cfgApi, 'PASSWORD_STORAGE') === false
            && strpos($cfgServer, 'PASSWORD_STORAGE') === false
            && strpos($cfgHost, 'PASSWORD_STORAGE') === false
            && strpos($cfgApi, 'ADD COLUMN password_plain') === false
            && strpos($cfgHost, 'ADD COLUMN password_plain') === false,
        'PASSWORD_STORAGE/auto-add = অনুপস্থিত'
    ),
    'S3 স্কিমা থেকে password_plain বাদ (৩ ফাইল)' => $mk(
        $schemaLan !== '' && strpos($schemaLan, 'password_plain') === false
            && $schemaHost !== '' && strpos($schemaHost, 'password_plain') === false
            && $schemaDep !== '' && strpos($schemaDep, 'password_plain') === false,
        'LAN=' . (strpos($schemaLan, 'password_plain') === false ? 'পরিষ্কার' : 'আছে')
            . ' server=' . (strpos($schemaHost, 'password_plain') === false ? 'পরিষ্কার' : 'আছে')
            . ' hosting=' . (strpos($schemaDep, 'password_plain') === false ? 'পরিষ্কার' : 'আছে')
    ),
    'S4 admin/users.php প্লেইন কলাম ছোঁয় না' => $mk(
        strpos($adminUsers, 'password_plain') === false
            && strpos($adminUsers, '$plainOn') === false,
        'password_plain/$plainOn = অনুপস্থিত'
    ),
    'S5 change_password-এ প্লেইন-সতর্কবার্তা নেই' => $mk(
        strpos($adminPw, 'pw_plain_enabled') === false
            && strpos($adminPw, 'password_plain') === false,
        'পুরোনো সতর্কবার্তা = নেই'
    ),
    'S6 create_user শুধু হ্যাশ লিখে' => $mk(
        strpos($createUser, 'password_plain') === false,
        'INSERT = hash-only'
    ),
    'S7 মিরর অভিন্ন (api/admin)' => (function () use ($root): array {
        $pairs = [
            'api/config.php'             => 'server/api/config.php',
            'admin/users.php'            => 'server/admin/users.php',
            'admin/change_password.php'  => 'server/admin/change_password.php',
            'api/create_user.php'        => 'server/api/create_user.php',
        ];
        $bad = [];
        foreach ($pairs as $a => $b) {
            $fa = $root . '/' . $a;
            $fb = $root . '/' . $b;
            if (!is_file($fa) || !is_file($fb) || sha1_file($fa) !== sha1_file($fb)) {
                $bad[] = $a;
            }
        }
        return ['ok' => $bad === [], 'got' => $bad === [] ? '৪/৪ জোড়া এক' : 'ভিন্ন: ' . implode(', ', $bad)];
    })(),
    'S8 ZIP ডিফল্টে সেটআপ-স্ক্রিপ্ট বাদ' => $mk(
        strpos($builder, "'--with-setup'") !== false
            && strpos($builder, 'if ($withSetup)') !== false
            && strpos($builder, "'setup স্ক্রিপ্ট বাদ (P0)'") !== false,
        '--with-setup-অপ্টইন = আছে'
    ),
    'S9 লগইন password_verify-ভিত্তিক' => $mk(
        strpos($login, 'pw_check(') !== false || strpos($cfgApi, 'password_verify($plain, $hash)') !== false,
        'hash-verify = আছে'
    ),
];

$bad = 0;
foreach ($checks as $label => $r) {
    echo ($r['ok'] ? 'PASS ' : 'FAIL ') . $label . ' | ' . $r['got'] . PHP_EOL;
    if (!$r['ok']) {
        $bad++;
    }
}
echo $bad === 0 ? 'SECURITY_P0_PASS' . PHP_EOL : 'SECURITY_P0_FAILURES=' . $bad . PHP_EOL;
exit($bad === 0 ? 0 : 1);
