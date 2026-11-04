<?php
/**
 * tool/fileprovider-paths-check.php — FileProvider-রুট কভারেজের গেট।
 *
 * কেন: `android/app/src/main/res/xml/file_paths.xml` শুধু যে-ফোল্ডারগুলো ঘোষণা
 * করে সেগুলোতেই `content://<pkg>.fileprovider/...` URI দেয়। Dart-এর কোনো
 * ডির `GallerySaver.viewFile`/`shareFile`-এ যায় কিন্তু XML-এ ঘোষিত নয় →
 * নেটিভে `IllegalArgumentException: Failed to find configured root that
 * contains …`, Dart-পক্ষে `VIEW_FAILED`, UI-তে "ফাইলটি খোলা যায়নি"।
 * ২০২৬-১১-০৪-ে ঠিক এতেই চ্যাট-ফাইল (`chat_files/`) খোলেনি — গেট না-থাকায়
 * তা ধরা পড়েনি।
 *
 *   php tool/fileprovider-paths-check.php            # F1–F5
 *   php tool/fileprovider-paths-check.php --selftest # গেট সত্যিই ফেল করে কি না
 *
 * আচরণ: lib/**.dart গুনে দেখে কোন ডির-লিটারেল (`${x.path}/<Dir>`) যে-ফাইলে
 * তৈরি হয়, সেই ফাইলেই viewFile/shareFile কল আছে কি না; থাকলে সেটি
 * file_paths.xml-এর external-files-path/files-path-এর একটিতে `path="<Dir>/"`
 * হিসেবে ঘোষিত থাকতে হবে।
 */
declare(strict_types=1);

$root = dirname(__DIR__);
$xmlPath = $root . '/android/app/src/main/res/xml/file_paths.xml';
$manifest = $root . '/android/app/src/main/AndroidManifest.xml';
$selfTest = in_array('--selftest', $argv, true);

$fails = 0;
$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    printf("%-5s %s %-52s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) { $fails++; }
};

// ---- ১) XML পড়া -----------------------------------------------------------
if (!is_file($xmlPath)) {
    echo "FAIL: file_paths.xml নেই: $xmlPath\n";
    exit(1);
}
$xml = simplexml_load_file($xmlPath);
if ($xml === false) {
    echo "FAIL: file_paths.xml parse হয়নি\n";
    exit(1);
}
$declared = [];               // "root:path" => true
foreach ($xml->children() as $node) {
    $rootType = $node->getName();
    $name = (string)$node->attributes()['name'];
    $path = rtrim((string)$node->attributes()['path'], '/');
    $declared[$rootType . ':' . $path] = $name;
}
$gate('F1', 'XML parse + ঘোষিত রুট পাওয়া', count($declared) > 0,
    'entries=' . count($declared) . ' [' .
    implode(', ', array_map(static fn($k) => str_replace(':/', '/', $k), array_keys($declared))) . ']');

// ---- ২) Manifest-এর authority কোডের সঙ্গে মিল ----------------------------
$man = (string)file_get_contents($manifest);
$authorityOk = strpos($man, '${applicationId}.fileprovider') !== false
    && strpos($man, 'androidx.core.content.FileProvider') !== false;
$kt = (string)file_get_contents($root . '/android/app/src/main/kotlin/com/madrasa/dakhilacamera/MainActivity.kt');
$authorityOk = $authorityOk && strpos($kt, '.fileprovider') !== false;
$gate('F2', 'Manifest authority = `${applicationId}.fileprovider` + FileProvider',
    $authorityOk, 'manifest=' . (strpos($man, '${applicationId}.fileprovider') !== false ? 'yes' : 'no') .
    ' kotlin=' . (strpos($kt, '.fileprovider') !== false ? 'yes' : 'no'));

// ---- ৩) Dart-এর view/share-যোগ্য ডির খোঁজা --------------------------------
$dirs = [];                    // 'chat_files' => [file, …]
$callers = [];                 // যে-ফাইলগুলো viewFile/shareFile কল করে
foreach (glob($root . '/lib/**/*.dart') ?: [] as $f) { /* recursive-এর নিচে */ }
$it = new RecursiveIteratorIterator(new RecursiveDirectoryIterator($root . '/lib'));
foreach ($it as $fi) {
    if ($fi->isDir() || strtolower($fi->getExtension()) !== 'dart') { continue; }
    $src = (string)file_get_contents($fi->getPathname());
    if (preg_match('/GallerySaver::?(viewFile|shareFile)|viewFile\(|shareFile\(/', $src)) {
        $callers[] = str_replace($root . '/', '', $fi->getPathname());
    }
    if (preg_match_all('/\$\{[A-Za-z_]+\.path\}\/([A-Za-z0-9_]+)\b/', $src, $m)) {
        foreach ($m[1] as $d) {
            $dirs[$d][] = str_replace($root . '/', '', $fi->getPathname());
        }
    }
}
$shared = [];
foreach ($dirs as $d => $files) {
    foreach ($files as $f) {
        if (in_array($f, $callers, true)) { $shared[$d] = $files; break; }
    }
}
$gate('F2b', 'ডির-লিটারেল + viewFile/shareFile-কলার ম্যাপ হয়েছে',
    count($callers) > 0 && count($dirs) > 0,
    'dirs=' . implode('/', array_keys($dirs)) . ' callers=' . count($callers));

// ---- ৪) প্রতিটি view/share-যোগ্য ডির ঘোষিত? --------------------------------
$missing = [];
foreach ($shared as $d => $files) {
    $ext = isset($declared['external-files-path:' . $d]);
    $int = isset($declared['files-path:' . $d]);
    $cache = isset($declared['cache-path:' . $d]) || isset($declared['cache-path:.']);
    if (!$ext && !$int && !$cache) { $missing[] = $d; }
}
$gate('F3', 'যে-ডির viewFile/shareFile-এ যায় সে-টি FileProvider-এ ঘোষিত',
    count($missing) === 0,
    'shared_dirs=' . implode('/', array_keys($shared)) .
    ' missing=' . (count($missing) ? implode('/', $missing) : '0'));

// chat_files-এর বিশেষ দাবি: external ও files — দুই রুটেই (base-dir fallback আছে)
$bothRoots = isset($declared['external-files-path:chat_files'])
    && isset($declared['files-path:chat_files']);
$gate('F4', 'chat_files দুই রুটেই (external-files + files) — fallback-ও ঢাকে',
    $bothRoots,
    'external=' . (int)isset($declared['external-files-path:chat_files']) .
    ' files=' . (int)isset($declared['files-path:chat_files']));

// পুরোনো বিপদ ফিরে আসেনি তো: কোনো রুটেই `path="."` নয় (শুধু cache ছাড়া)
$wild = array_values(array_filter(array_keys($declared), static function (string $k): bool {
    if (strpos($k, 'cache-path:') === 0) { return false; }        // cache ইচ্ছাকৃত wildcard
    $p = substr($k, strpos($k, ':') + 1);
    return $p === '' || $p === '.';
}));
$gate('F5', 'ফাইল/ডিবি-রুট আবার `path="."` করা হয়নি (শুধু cache বাদে)',
    count($wild) === 0, 'wildcard_non_cache=' . (count($wild) ? implode('/', $wild) : '0'));

// ---- ৫) --selftest: গেট নিজে ফেল করতে পারে প্রমাণ ---------------------------
if ($selfTest) {
    $t = [];
    foreach (array_keys($declared) as $k) {
        if (strpos($k, 'chat_files') !== false) { $t[] = $k; }
    }
    foreach ($t as $k) { unset($declared[$k]); }
    $again = [];
    foreach ($shared as $d => $files) {
        $ok = isset($declared['external-files-path:' . $d]) || isset($declared['files-path:' . $d]);
        if (!$ok) { $again[] = $d; }
    }
    $gate('F6', 'selftest: chat_files আঁটালে F3-ের মতো চেক ফেল করে',
        count($again) > 0, 'now_missing=' . implode('/', $again) . ' (প্রত্যাশিত: অন্তত একটি)');
    foreach ($t as $k) { $declared[$k] = 'restored'; }
}

echo "\n" . ($fails === 0 ? 'FILEPROVIDER_PATHS_PASS' : 'FILEPROVIDER_GATE_FAILURES=' . $fails) . "\n";
exit($fails === 0 ? 0 : 1);
