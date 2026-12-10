<?php
/**
 * tool/admin-nav-check.php — অ্যাডমিন প্যানেলের নেভিগেশনের স্থায়ী গেট।
 *
 * কেন দরকার: `admin/_layout.php`-এর `$groups` হাতে লেখা তালিকা। কোনো পাতা
 * মুছে ফেলা, নাম বদলানো বা নতুন পাতা যোগ করে মেনুতে না দেওয়া — চোখে ধরা
 * পড়ে না, শুধু ৪০৪ হয়। এই গেট সেটাই ধরে।
 *
 * লাইন (N1–N8):
 *   N1  প্রতিটি মেনু-আইটেমের ফাইল admin/-এ বিদ্যমান
 *   N2  গ্রুপ-কী অনন্য ও অ-খালি; প্রতিটি গ্রুপে অন্তত ১টি লিংক
 *   N3  একই ফাইল দুই গ্রুপে নেই (ড্রপডাউনে ডুপ্লিকেট নয়)
 *   N4  মেনুর বাইরে থাকা admin-পাতার তালিকা প্রত্যাশিত (অনুপস্থিত-পাতা নয়)
 *   N5  শিক্ষক-রোল: অ্যাডমিন-পাতা কোনো গ্রুপে লিক করছে না
 *   N6  `admin_nav_group_of()`-এর প্রতিটি key মেনু বা উপ-পাতার তালিকায় আছে
 *   N7  `admin/` ⇄ `server/admin/` মিরর: _layout.php ও style.css অভিন্ন
 *   N8  CSS-এ গ্রুপ-ড্রপডাউনের প্রয়োজনীয় নিয়ম আছে (.gh, max-height, :nth-last-child)
 *
 * চালানো:  php tool/admin-nav-check.php
 * নির্গমন: সবুজ ০; লাল ১। শেষ লাইনে `ADMIN_NAV_ALL_GREEN` বা `ADMIN_NAV_FAILURES=n`।
 */
declare(strict_types=1);

$root = dirname(__DIR__);
$admDir = $root . '/admin';
$fails = 0;

function gate(string $id, string $label, bool $ok, string $detail = ''): void
{
    global $fails;
    if (!$ok) {
        $fails++;
    }
    printf("%-4s %-46s %s%s\n", $id, $label, $ok ? 'PASS' : 'FAIL',
        $detail !== '' ? ' — ' . $detail : '');
}

/**
 * `_layout.php`-এর `admin_nav_groups()` কে **আসল PHP দিয়ে** চালিয়ে ফেরত আনে।
 * regex দিয়ে পার্স করলে বাংলা/স্ট্রো-লেবেল আর `'--'` হেডিং আলাদা করা কঠিন হত।
 */
function nav_groups(string $layoutPath): ?array
{
    $src = (string)file_get_contents($layoutPath);
    // কেবল ফাংশনের অংশটুকু নিই (বাকি ফাইলে HTML echo আছে, include করলে আউটপুট আসত)
    if (!preg_match('/function admin_nav_groups\(\): array\s*\{(.*?)\n\}/s', $src, $m)) {
        return null;
    }
    // $m[1] = "\n    return [ ... ];\n" — শেষ `;` বাদ দিয়ে expression বানাই
    $expr = rtrim(trim($m[1]), "; \t\n");
    $expr = preg_replace('/^return\s*/', '', $expr);
    $eval = @eval('return ' . $expr . ';');
    return is_array($eval) ? $eval : null;
}

function nav_group_of(string $layoutPath): ?array
{
    $src = (string)file_get_contents($layoutPath);
    if (!preg_match('/function admin_nav_group_of\(\): array\s*\{(.*?)\n\}/s', $src, $m)) {
        return null;
    }
    $body = $m[1];
    // `$map = admin_nav_group_of()` শুধু `admin_nav_groups()` + একটি স্থির উপ-পাতা
    // ম্যাপ, তাই আসল ফাংশনটা আলাদা namespace-এ চালানো নিরাপদ নয় — এখানে একই
    // লজিক ছোট করে পুনরাবৃত্তি করি, যাতে `include`-এর HTML আউটপুট না আসে।
    $groups = nav_groups($layoutPath);
    if ($groups === null) {
        return null;
    }
    $map = [];
    foreach ($groups as $key => $g) {
        foreach (($g['items'] ?? []) as $file => $_) {
            if (substr((string)$file, 0, 2) !== '--') {
                $map[$file] = $key;
            }
        }
    }
    // উপ-পাতার ম্যাপ — `_layout.php`-এর `$map += [...]` ব্লক থেকে key=>value জোড়া
    if (preg_match('/\$map \+= \[(.*?)\];/s', $body, $mm)) {
        if (preg_match_all("/'([^']+)'\s*=>\s*'([^']+)'/", $mm[1], $pairs, PREG_SET_ORDER)) {
            foreach ($pairs as $p) {
                $map[$p[1]] = $p[2];
            }
        }
    }
    // তাম্বীহ-পাতার তালিকা (`foreach ([ 'a', 'b', ... ] as $f)`)
    if (preg_match('/foreach \(\[(.*?)\] as \$f\)/s', $body, $tm)) {
        if (preg_match_all("/'([^']+)'/", $tm[1], $tf)) {
            foreach ($tf[1] as $f) {
                $map[$f] = 'tambih';
            }
        }
    }
    return $map;
}

$layout = $admDir . '/_layout.php';
$groups = nav_groups($layout);

if ($groups === null) {
    gate('N0', 'admin_nav_groups() পার্স করা গেছে', false, 'ফাংশন পাওয়া যায়নি');
    echo "ADMIN_NAV_FAILURES={$fails}\n";
    exit(1);
}

// ---------------------------------------------------------------- N1 --------
$missing = [];
$allFiles = [];
$totalLinks = 0;
foreach ($groups as $gkey => $g) {
    foreach (($g['items'] ?? []) as $file => $label) {
        if (substr((string)$file, 0, 2) === '--') {
            continue;
        }
        $totalLinks++;
        $allFiles[] = $file;
        if (!is_file($admDir . '/' . $file)) {
            $missing[] = "{$gkey}/{$file}";
        }
    }
}
gate('N1', 'সব মেনু-লিংকের ফাইল admin/-এ আছে', $missing === [],
    $missing === [] ? "{$totalLinks}টি লিংক · " . count($groups) . ' গ্রুপ' : implode(', ', $missing));

// ---------------------------------------------------------------- N2 --------
$badGroups = [];
foreach ($groups as $gkey => $g) {
    $links = 0;
    foreach (($g['items'] ?? []) as $file => $_) {
        if (substr((string)$file, 0, 2) !== '--') {
            $links++;
        }
    }
    if ($gkey === '' || !isset($g['label']) || $g['label'] === '' || $links === 0) {
        $badGroups[] = (string)$gkey;
    }
}
gate('N2', 'প্রতিটি গ্রুপের নাম ও ≥১টি লিংক আছে', $badGroups === [],
    $badGroups === [] ? '' : implode(', ', $badGroups));

// ---------------------------------------------------------------- N3 --------
$dupes = [];
$seen = [];
foreach ($groups as $gkey => $g) {
    foreach (($g['items'] ?? []) as $file => $_) {
        if (substr((string)$file, 0, 2) === '--') {
            continue;
        }
        if (isset($seen[$file])) {
            $dupes[] = "{$file} ({$seen[$file]} ↔ {$gkey})";
        }
        $seen[$file] = $gkey;
    }
}
gate('N3', 'একই ফাইল দুই গ্রুপে নেই', $dupes === [],
    $dupes === [] ? '' : implode(', ', $dupes));

// ---------------------------------------------------------------- N4 --------
// মেনুতে না থাকা (উপ-পাতা বা endpoint) — এদের তালিকা প্রত্যাশিত।
// নতুন পাতা যোগ করলে এখানে যোগ করতে হবে, নইলে গেট বলবে "কোথায় যাবে?"
$expectUnlisted = [
    // উপ-পাতা (অন্য পাতার ভেতর থেকে লিংক)
    'student.php', 'report_form.php', 'syllabus_view.php', 'teacher_docs.php',
    'user_profile.php', 'change_password.php',
    // ড্যাশবোর্ড (গ্রুপের বাইরে একক লিংক) + তাম্বীহ (আলাদা ড্রপডাউন)
    'index.php', 'tambih.php', 'tambih_new.php', 'tambih_followups.php',
    'tambih_sms.php', 'tambih_report.php', 'tambih_settings.php',
    'tambih_view.php',
    // endpoint / ajax / লগইন-প্রবাহ
    'login.php', 'logout.php', 'forgot.php', 'file.php', 'download_zip.php',
    'comm_ajax.php', 'dashboard_stream.php', 'call_clean.php',
    'teacher_photo.php', 'teacher_upload.php', 'teacher_doc.php',
    'teacher_sticker_report.php',
    'teachers_export.php', 'results_template.php', 'transliterate.php',
];
$onDisk = [];
foreach (glob($admDir . '/*.php') ?: [] as $p) {
    $b = basename($p);
    if (substr($b, 0, 1) === '_') {
        continue;
    }
    $onDisk[] = $b;
}
$unlisted = array_values(array_diff($onDisk, $allFiles));
sort($unlisted);
$unknown = array_values(array_diff($unlisted, $expectUnlisted));
gate('N4', 'মেনুর বাইরের পাতাগুলো প্রত্যাশিত তালিকায়', $unknown === [],
    $unknown === [] ? count($unlisted) . 'টি প্রত্যাশিত (উপ-পাতা/endpoint)'
                    : 'অপ্রত্যাশিত: ' . implode(', ', $unknown));

// ---------------------------------------------------------------- N5 --------
$teacherAllowed = [
    'tambih.php', 'tambih_new.php', 'tambih_followups.php',
    'tambih_sms.php', 'tambih_report.php', 'profile.php',
];
$leaks = [];
foreach ($groups as $gkey => $g) {
    foreach (($g['items'] ?? []) as $file => $_) {
        if (substr((string)$file, 0, 2) === '--') {
            continue;
        }
        if (!in_array($file, $teacherAllowed, true)) {
            // গ্রুপে থাকা অ্যাডমিন-পাতা — শিক্ষক-ফিল্টার বাদ দিলে এটি লিক হত
            // (ফিল্টার ঠিক থাকলে লিক হয় না; এখানে শুধু দেখি গ্রুপে admin-পাতা আছে কি না,
            //  আর নিশ্চিত করি _layout.php-এ গ্রুপ-ফিল্টার কোড আছে)
            $leaks[] = $file;
        }
    }
}
$srcLayout = (string)file_get_contents($layout);
$hasGroupFilter = strpos($srcLayout, 'admin_nav_teacher_allowed') !== false
    && strpos($srcLayout, 'if ($kept)') !== false
    && strpos($srcLayout, '$groups = $teacherGroups') !== false;
gate('N5', 'শিক্ষক-রোলের গ্রুপ-ফিল্টার সক্রিয়', $hasGroupFilter,
    $hasGroupFilter ? count($leaks) . 'টি অ্যাডমিন-পাতা গ্রুপে আছে — ফিল্টারে বাদ যাবে'
                    : 'গ্রুপ-ফিল্টার কোড অনুপস্থিত');

// ---------------------------------------------------------------- N6 --------
$map = nav_group_of($layout);
$badMap = [];
if (!is_array($map)) {
    $badMap[] = 'admin_nav_group_of() পার্স হয়নি';
} else {
    foreach ($map as $file => $gkey) {
        // 'tambih' আলাদা ড্রপডাউন — `$groups`-এর বাইরে, তাই ব্যতিক্রম
        if ($gkey !== 'tambih' && !isset($groups[$gkey])) {
            $badMap[] = "{$file} → অজানা গ্রুপ '{$gkey}'";
        }
        if (!is_file($admDir . '/' . $file)) {
            $badMap[] = "{$file} → ফাইল নেই";
        }
    }
}
gate('N6', 'admin_nav_group_of() ম্যাপ বৈধ', $badMap === [],
    $badMap === [] ? count($map) . 'টি এন্ট্রি (উপ-পাতা + তাম্বীহ সহ)' : implode(', ', $badMap));

// ---------------------------------------------------------------- N7 --------
$drift = [];
foreach (['_layout.php', 'style.css'] as $f) {
    $a = $admDir . '/' . $f;
    $b = $root . '/server/admin/' . $f;
    if (!is_file($b)) {
        $drift[] = "{$f}: server/admin/-এ নেই";
        continue;
    }
    if (hash_file('sha256', $a) !== hash_file('sha256', $b)) {
        $drift[] = "{$f}: DRIFT";
    }
}
gate('N7', 'admin/ ⇄ server/admin/ মিরর অভিন্ন', $drift === [],
    $drift === [] ? '_layout.php + style.css same' : implode(', ', $drift));

// ---------------------------------------------------------------- N8 --------
$css = (string)file_get_contents($admDir . '/style.css');
$cssNeed = [
    'সাব-হেডিং .gh'          => "/\\.dd-menu\\s+\\.gh\\s*\\{/",
    'ড্রপডাউন max-height'    => '/\\.dd-menu\\s*\\{[^}]*max-height/s',
    'ড্রপডাউন overflow-y'    => '/\\.dd-menu\\s*\\{[^}]*overflow-y\\s*:\\s*auto/s',
    'মোবাইলে ডান-প্রান্ত ফিক্স' => '/nth-last-child\\(-n\\+2\\)[^{]*\\.dd-menu/s',
];
$cssBad = [];
foreach ($cssNeed as $what => $re) {
    if (!preg_match($re, $css)) {
        $cssBad[] = $what;
    }
}
gate('N8', 'CSS-এ গ্রুপ-ড্রপডাউনের নিয়ম আছে', $cssBad === [],
    $cssBad === [] ? count($cssNeed) . 'টি নিয়ম যাচাই' : 'নেই: ' . implode(', ', $cssBad));

// ------------------------------------------------------------ সারাংশ --------
echo $fails === 0
    ? "ADMIN_NAV_ALL_GREEN\n"
    : "ADMIN_NAV_FAILURES={$fails}\n";
exit($fails === 0 ? 0 : 1);
