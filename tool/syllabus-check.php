<?php
/**
 * tool/syllabus-check.php — 📚 "পাঠ্যসূচি" ফিচারের সম্পূর্ণতা-গেট।
 *
 * এই গেট সার্ভার চালু না করেই যাচাই করে যে ফিচারের ছয়টি স্তর একসঙ্গে
 * ঠিক আছে — কোনো একটিতে ফাঁক থাকলে অ্যাপে মেনু থাকবে কিন্তু ফাইল আসবে না,
 * কিংবা PDF ডাউনলোড হবে কিন্তু পড়া যাবে না:
 *
 *   S1  ডেটাবেজ      server/schema.sql-এ `syllabus_files` (কলাম + ইউনিক scope_key)
 *   S2  মাইগ্রেশন    tool/deploy/migration-syllabus-*.sql আছে ও idempotent
 *   S3  API-তালিকা   api/syllabus_list.php — টোকেন-গার্ড, storage_path ফাঁস নয়
 *   S4  API-ডাউনলোড  api/syllabus_download.php — realpath-গার্ড, sha হেডার
 *   S5  অ্যাডমিন     admin/syllabus.php (আপলোড/মুছুন) + syllabus_view.php
 *   S6  অ্যাপ         মডেল + সার্ভিস + স্ক্রিন + হোম-মেনু + SyncApi মেথড
 *   S7  আয়না        server/api ও server/admin-এ হুবহু কপি (0 drift)
 *
 *   php tool/syllabus-check.php
 *
 * ⚠️ শুধু পড়ে — কোনো ফাইল/ডেটাবেজ বদলায় না।
 */
declare(strict_types=1);

$root = dirname(__DIR__);
$fails = 0;

$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    printf("%-4s %s %-46s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) { $fails++; }
};

/** ফাইল পড়া — না থাকলে খালি স্ট্রিং (কলার নিজেই অস্তিত্ব যাচাই করে)। */
function slurp(string $path): string
{
    return is_file($path) ? (string)file_get_contents($path) : '';
}

function has(string $hay, string $needle): bool
{
    return $needle !== '' && strpos($hay, $needle) !== false;
}

echo "SYLLABUS_CHECK\n";
echo str_repeat('-', 78), "\n";

// ---------------------------------------------------------------- S1 ডেটাবেজ
$schemaPath = $root . '/server/schema.sql';
$schema = slurp($schemaPath);
$gate('S1', 'server/schema.sql আছে', $schema !== '', $schemaPath);

$hasTable = (bool)preg_match(
    '/CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?`?syllabus_files`?/i',
    $schema
);
$gate('S1', 'টেবিল syllabus_files ঘোষিত', $hasTable, $hasTable ? 'পাওয়া গেছে' : 'নেই');

// টেবিল-ব্লকটুকু কেটে নিয়ে ভেতরের কলাম যাচাই
$block = '';
if ($hasTable && preg_match(
    '/CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?`?syllabus_files`?\s*\((.*?)\n\)\s*ENGINE/is',
    $schema, $m
)) {
    $block = $m[1];
}
$needCols = ['class_name', 'forik_no', 'scope_key', 'title', 'storage_path',
             'mime_type', 'file_size', 'file_sha256', 'uploaded_by',
             'uploaded_at', 'updated_at'];
$missingCols = [];
foreach ($needCols as $c) {
    if (!preg_match('/^\s*`?' . preg_quote($c, '/') . '`?\s+\w/im', $block)) {
        $missingCols[] = $c;
    }
}
$gate('S1', 'সব প্রয়োজনীয় কলাম (' . count($needCols) . ')',
    $missingCols === [], $missingCols === [] ? 'সম্পূর্ণ' : ('নেই: ' . implode(',', $missingCols)));

$hasUniq = (bool)preg_match('/UNIQUE\s+KEY\s+`?\w+`?\s*\(\s*`?scope_key`?\s*\)/i', $block);
$gate('S1', 'scope_key-এ UNIQUE (এক ক্লাসে একটিই)', $hasUniq,
    $hasUniq ? 'আছে' : 'নেই — ডুপ্লিকেট আপলোড হবে');

// ------------------------------------------------------------ S2 মাইগ্রেশন
$migr = glob($root . '/tool/deploy/migration-syllabus-*.sql') ?: [];
$gate('S2', 'মাইগ্রেশন-স্ক্রিপ্ট আছে', $migr !== [], $migr ? basename($migr[0]) : 'নেই');
$migrSql = $migr ? slurp($migr[0]) : '';
$idem = has(strtoupper($migrSql), 'IF NOT EXISTS');
$gate('S2', 'মাইগ্রেশন idempotent (IF NOT EXISTS)', $idem,
    $idem ? 'দুবার চালালেও ভাঙে না' : 'পুনরায় চালালে এরর');

// --------------------------------------------------------- S3 API-তালিকা
$listPath = $root . '/api/syllabus_list.php';
$list = slurp($listPath);
$gate('S3', 'api/syllabus_list.php আছে', $list !== '', $listPath);
$gate('S3', 'টোকেন-গার্ড (require_user)', has($list, 'require_user()'),
    has($list, 'require_user()') ? 'আছে' : 'নেই — যে কেউ পড়তে পারবে');
$gate('S3', 'storage_path JSON-এ যায় না', !has($list, "'storage_path'"),
    !has($list, "'storage_path'") ? 'সুরক্ষিত' : 'ফাঁস হচ্ছে!');
$gate('S3', 'FROM syllabus_files পড়ে', has($list, 'FROM syllabus_files'),
    has($list, 'FROM syllabus_files') ? 'ঠিক' : 'টেবিল-নাম ভুল');

// ------------------------------------------------------ S4 API-ডাউনলোড
$dlPath = $root . '/api/syllabus_download.php';
$dl = slurp($dlPath);
$gate('S4', 'api/syllabus_download.php আছে', $dl !== '', $dlPath);
$gate('S4', 'টোকেন-গার্ড (require_user)', has($dl, 'require_user()'),
    has($dl, 'require_user()') ? 'আছে' : 'নেই');
$gate('S4', 'realpath-যাচাই (traversal আটকায়)', has($dl, 'realpath('),
    has($dl, 'realpath(') ? 'আছে' : 'নেই — পথ-ভাঙা সম্ভব');
$gate('S4', 'sha256 হেডার পাঠায়', has($dl, 'X-File-Sha256'),
    has($dl, 'X-File-Sha256') ? 'আছে' : 'নেই — করাপশন ধরা পড়বে না');
$gate('S4', 'RFC 5987 ফাইল-নাম (বাংলা নাম)', has($dl, "filename*=UTF-8"),
    has($dl, "filename*=UTF-8") ? 'আছে' : 'নেই — নাম ভাঙবে');

// ----------------------------------------------------------- S5 অ্যাডমিন
$admPath = $root . '/admin/syllabus.php';
$adm = slurp($admPath);
$gate('S5', 'admin/syllabus.php আছে', $adm !== '', $admPath);
$gate('S5', 'অ্যাডমিন-গার্ড', has($adm, 'require_admin_panel()'),
    has($adm, 'require_admin_panel()') ? 'আছে' : 'নেই — ঝুঁকি!');
$gate('S5', 'CSRF-যাচাই', has($adm, 'csrf_verify()'),
    has($adm, 'csrf_verify()') ? 'আছে' : 'নেই');
$gate('S5', 'শুধু PDF গ্রহণ (ম্যাজিক-বাইট)',
    has($adm, 'application/pdf'), has($adm, 'application/pdf') ? 'আছে' : 'নেই');
$gate('S5', 'আকার-সীমা ঘোষিত', has($adm, 'SYLLABUS_MAX_BYTES'),
    has($adm, 'SYLLABUS_MAX_BYTES') ? 'আছে' : 'নেই');
$gate('S5', 'মুছলে ডিস্ক-ফাইলও যায় (unlink)', has($adm, 'unlink('),
    has($adm, 'unlink(') ? 'আছে' : 'নেই — অরফান ফাইল জমবে');

// bind_param-এর টাইপ-স্ট্রিং ও আর্গুমেন্ট-সংখ্যা মিলছে কি না।
// (একবার `ssssssisi` লেখা হয়েছিল যেখানে শেষে `s` দরকার ছিল — UUID `i`-তে
//  রূপান্তরিত হয়ে 0 হয়, FK ভেঙে আপলোডে 500। এই চেকটি সেই ভুল ধরবে।)
$bindOk = true;
$bindDetail = 'পাওয়া যায়নি';
$uidTypeOk = true;
$uidTypeDetail = 'কোনো bind_param-এ $uid নেই';
$sawUid = false;
if (preg_match_all("/bind_param\(\s*'([a-z]+)'\s*,\s*(.*?)\)\s*;/s", $adm, $bm, PREG_SET_ORDER)) {
    foreach ($bm as $one) {
        $types = $one[1];
        $args  = array_values(array_filter(
            array_map('trim', explode(',', $one[2])), 'strlen'
        ));
        if (strlen($types) !== count($args)) {
            $bindOk = false;
            $bindDetail = "টাইপ '{$types}' (" . strlen($types) . ') vs আর্গুমেন্ট '
                . count($args);
            break;
        }
        // সংখ্যা মিললেও **প্রতিটি** আর্গুমেন্টের টাইপ ঠিক হওয়া চাই:
        // `$uid` (UUID, 36 অক্ষর) `i` হলে ভেঙে যায় — `s` হতেই হবে।
        foreach ($args as $i => $arg) {
            $t = $types[$i] ?? '?';
            if ($arg === '$uid') {
                $sawUid = true;
                if ($t !== 's') {
                    $uidTypeOk = false;
                    $uidTypeDetail = "\$uid পজিশনে '{$t}' — 's' দরকার";
                } else {
                    $uidTypeDetail = "\$uid পজিশনে 's' — ঠিক";
                }
            }
            // int-ভেরিয়েবল `s` হিসেবে বাঁধলে চলে (নিরাপদ দিক), কিন্তু
            // UUID/স্ট্রিং `i` হিসেবে বাঁধা মানেই ডেটা নষ্ট — সেটাই ধরি।
            if ($arg === '$size' && $t !== 'i' && $t !== 's') {
                $bindOk = false;
                $bindDetail = "\$size পজিশনে '{$t}' — 'i' দরকার";
            }
        }
    }
    if ($bindOk && $uidTypeOk) {
        $bindDetail = count($bm) . 'টি bind_param ঠিক';
    }
}
$gate('S5', 'bind_param টাইপ ↔ আর্গুমেন্ট সংখ্যা', $bindOk, $bindDetail);
$gate('S5', 'uploaded_by (UUID) `s` হিসেবে বাঁধা', $uidTypeOk, $uidTypeDetail);


$gate('S5', 'admin/syllabus_view.php আছে',
    is_file($root . '/admin/syllabus_view.php'),
    is_file($root . '/admin/syllabus_view.php') ? 'আছে' : 'নেই');

$layout = slurp($root . '/admin/_layout.php');
$gate('S5', 'অ্যাডমিন-নেভিতে লিংক', has($layout, 'syllabus.php'),
    has($layout, 'syllabus.php') ? 'আছে' : 'নেই — মেনুতে দেখা যাবে না');

// --------------------------------------------------------------- S6 অ্যাপ
$dart = [
    'মডেল'        => '/lib/models/syllabus_models.dart',
    'সার্ভিস'     => '/lib/services/syllabus_service.dart',
    'স্ক্রিন'     => '/lib/screens/syllabus_screen.dart',
];
foreach ($dart as $label => $rel) {
    $ok = is_file($root . $rel);
    $gate('S6', "$label ($rel)", $ok, $ok ? 'আছে' : 'নেই');
}

$home = slurp($root . '/lib/screens/home_screen.dart');
$gate('S6', 'হোম-মেনুতে «পাঠ্যসূচি» টাইল', has($home, "label: 'পাঠ্যসূচি'"),
    has($home, "label: 'পাঠ্যসূচি'") ? 'আছে' : 'নেই — ব্যবহারকারী খুঁজে পাবে না');
$gate('S6', 'মেনু → SyllabusScreen', has($home, 'SyllabusScreen()'),
    has($home, 'SyllabusScreen()') ? 'ঠিক' : 'গন্তব্য নেই');

$api = slurp($root . '/lib/services/sync_api.dart');
$gate('S6', 'SyncApi.downloadSyllabus', has($api, 'downloadSyllabus('),
    has($api, 'downloadSyllabus(') ? 'আছে' : 'নেই');
$gate('S6', 'ডাউনলোড syllabus_download.php-এ যায়',
    has($api, 'syllabus_download.php'),
    has($api, 'syllabus_download.php') ? 'ঠিক' : 'ভুল এন্ডপয়েন্ট');
$gate('S6', 'sha256 মিলিয়ে দেখা হয় (_writeResponse expectSha256)',
    has($api, 'expectSha256'), has($api, 'expectSha256') ? 'আছে' : 'নেই');

$svc = slurp($root . '/lib/services/syllabus_service.dart');
$gate('S6', 'সার্ভিস syllabus_list.php ডাকে',
    has($svc, 'syllabus_list.php'),
    has($svc, 'syllabus_list.php') ? 'ঠিক' : 'নেই');
$gate('S6', 'অফলাইন-ক্যাশ আছে', has($svc, 'syllabus.cached_list'),
    has($svc, 'syllabus.cached_list') ? 'আছে' : 'নেই — নেট ছাড়া ফাঁকা');

// ------------------------------------------------------------- S7 আয়না
$mirrors = [
    'api/syllabus_list.php', 'api/syllabus_download.php',
    'admin/syllabus.php', 'admin/syllabus_view.php', 'admin/_layout.php',
];
$drift = [];
foreach ($mirrors as $rel) {
    $a = $root . '/' . $rel;
    $b = $root . '/server/' . $rel;
    if (!is_file($b) || md5_file($a) !== md5_file($b)) {
        $drift[] = $rel;
    }
}
$gate('S7', 'server/ আয়নায় ০ drift', $drift === [],
    $drift === [] ? (count($mirrors) . ' ফাইল মিলেছে') : ('আলাদা: ' . implode(', ', $drift)));

echo str_repeat('-', 78), "\n";
if ($fails === 0) {
    echo "PASS — পাঠ্যসূচি ফিচারের সব স্তর ঠিক আছে।\n";
    exit(0);
}
echo "FAIL — $fails টি জায়গায় ফাঁক।\n";
exit(1);
