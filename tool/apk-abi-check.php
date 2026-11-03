<?php
/**
 * tool/apk-abi-check.php — ধাপ ৫b গেট: **APK-এর ABI-নির্বাচন** (ছোট ফাইল)।
 *
 *   php tool/apk-abi-check.php
 *   BASE=https://127.0.0.1/Jamiatussunnah_apps/api php tool/apk-abi-check.php
 *
 * দুই স্তরে মাপা হয়:
 *  ১) **ইউনিট** (`apk_pick()` টেম্প-ডির দিয়ে) — কনটেন্ট-না-ছেড়ে বাছাই-নিয়ম:
 *     ভ্যারিয়েন্ট আছে → সেটি; নেই → ডিফল্ট; অবৈধ/ট্রাইভার্সাল abi → ডিফল্ট;
 *     কাস্টম ডিরে ফলব্যাক হয় না (টেস্ট-ডির যেন লাইভ `updates/` ছুঁতে না পারে)।
 *  ২) **লাইভ HTTP** (`version.php` / `download_apk.php`) — রেসপন্সের sha256/সাইজ
 *     যে ফাইলটা বেছে হয়েছে তারই, `download_path`-এ abi বহন করে, এবং
 *     **sha256 ক্যাশ ফাইল-নাম ধরে** রাখে (নাহলে arm64-এর হ্যাশ armv7-এর
 *     রেসপন্সে লেগে অ্যাপ প্রতিবার SHA_MISMATCH-এ আপডেট ফেল করত)।
 *
 * ⚠️ এই গেট লাইভ `updates/`-এর **কোনো ফাইল লেখে/মোছে না** — টেম্প-ডিরে নকল
 * ফাইল, আর লাইভ ডিরে শুধু পড়া হয় (`.apk_hash.json` ক্যাশ রীজেনারেট হতে পারে)।
 *
 * ৩) **OTA-সামঞ্জস্য (B15/B16)** — `latest.apk` ও প্রতিটি ABI-ভ্যারিয়েন্ট একই
 * `build_number` দেখাচ্ছে কি না, এবং `latest.apk` কি কোনো **ট্রায়াল** (মেয়াদ-সহ)
 * আর্টিফ্যাক্টের হুবহু কপি — কারণ `build_trial_apk.bat` শুধু `latest.apk` বদলায়,
 * `build_release_apk.bat` চারটাই বদলায় (মাপা ২০২৬-১১-০৩: latest=+68 ট্রায়াল,
 * ABI-ফাইল=+66 → ফোনে পুরোনোটাই পৌঁছাত)।
 */
declare(strict_types=1);
require __DIR__ . '/../server/api/_apk_abi.php';

$BASE  = rtrim(getenv('BASE') ?: 'http://127.0.0.1/Jamiatussunnah_apps/api', '/');
$UPDIR = realpath(__DIR__ . '/../updates') ?: (dirname(__DIR__) . '/updates');

$fails = 0;
$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    printf("%-4s %s %-42s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) $fails++;
};

/** abi সেট করে apk_pick() ডাকে — প্রতিবার $_GET সাফ করে। */
function pick_with(string $abi, string $dir): array
{
    $_GET = $abi === '' ? [] : ['abi' => $abi];
    return apk_pick($dir);
}

// ---------------------------------------------------------------------------
// ১) ইউনিট: টেম্প-ডিরে বাছাই-নিয়ম
// ---------------------------------------------------------------------------
$tmp = (function (): string {
    $d = sys_get_temp_dir() . '/apkabi' . bin2hex(random_bytes(4));
    mkdir($d, 0777, true);
    return $d;
})();
register_shutdown_function(function () use ($tmp): void {
    foreach (glob($tmp . '/*') ?: [] as $f) { @unlink($f); }
    @rmdir($tmp);
});
$def  = $tmp . DIRECTORY_SEPARATOR . APK_STEM . '.apk';
file_put_contents($def, 'DEFAULT');

$r = pick_with('', $tmp);
$gate('B1', 'abi নেই → ডিফল্ট ফাইল', $r['path'] === $def && $r['variant'] === null,
    'picked=' . basename((string)$r['path']) . ' variant=' . var_export($r['variant'], true));

$r = pick_with('arm64-v8a', $tmp);
$gate('B2', 'ভ্যারিয়েন্ট নেই → ডিফল্টে ফিরে আসে (৪০৪ নয়)',
    $r['path'] === $def && $r['abi'] === 'arm64-v8a',
    'picked=' . basename((string)$r['path']) . ' abi=' . $r['abi']);

$arm = $tmp . DIRECTORY_SEPARATOR . APK_STEM . '-arm64-v8a.apk';
file_put_contents($arm, 'ARM64BYTES');
$r = pick_with('arm64-v8a', $tmp);
$gate('B3', 'ভ্যারিয়েন্ট আছে → সেই ছোট ফাইলটাই বাছে',
    $r['path'] === $arm && $r['variant'] === 'arm64-v8a',
    'picked=' . basename((string)$r['path']) . ' variant=' . var_export($r['variant'], true));

$r = pick_with('armeabi-v7a', $tmp);
$gate('B4', 'v7a চাইলে arm64 ফাইল দেয় না (লেগে-ভুল ABI আটকায়)',
    $r['path'] === $def && $r['variant'] === null,
    'picked=' . basename((string)$r['path']));

// অবৈধ/অচেনা/ট্রাইভার্সাল abi → খালি abi → ডিফল্ট ফাইল, কখনোই অন্য পাথ নয়
foreach (['../../server/api/config', 'arm64', 'x86_64/../arm64-v8a', 'aarch64', ''] as $bad) {
    $r = pick_with($bad, $tmp);
    $gate('B5', 'অবৈধ abi "' . $bad . '" → ডিফল্টে থামে',
        $r['abi'] === '' && $r['path'] === $def
        && strncmp((string)$r['path'], $tmp, strlen($tmp)) === 0,
        'abi=' . var_export($r['abi'], true) . ' picked=' . basename((string)$r['path']));
}

// কেস-বদল সহনশীল (ফোন 'ARM64-V8A' পাঠালেও চলবে) — তবে নাম হুবহু শ্বেটলিস্টড
$r = pick_with('ARM64-V8A', $tmp);
$gate('B5b', 'বড়-হরফে abi → ছোট-হরফে স্বীকৃত, ভ্যারিয়েন্টই বাছে',
    $r['abi'] === 'arm64-v8a' && $r['path'] === $arm,
    'abi=' . $r['abi'] . ' picked=' . basename((string)$r['path']));

// টেম্প-ডিরে ফলব্যাক নেই — লাইভ updates/ ছুঁতে পারবে না
@unlink($def); @unlink($arm);
$r = pick_with('arm64-v8a', $tmp);
$gate('B6', 'কাস্টম ডিরে ফলব্যাক নয় (লাইভ updates/ অক্ষুণ্ণ)',
    $r['path'] === null, 'picked=' . var_export($r['path'], true));

// ---------------------------------------------------------------------------
// ২) লাইভ HTTP: version.php / download_apk.php
// ---------------------------------------------------------------------------
function get(string $url, array $headers = []): array
{
    $ch = curl_init($url);
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 240,
        CURLOPT_FOLLOWLOCATION => false, CURLOPT_HTTPHEADER => $headers]);
    $b = curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    return ['code' => $code, 'body' => (string)$b];
}

$defFile = $UPDIR . '/' . APK_STEM . '.apk';
if (!is_file($defFile)) {
    $gate('B7', 'লাইভ APK আছে (version.php যাচাইয়ের জন্য)', false,
        'updates/' . APK_STEM . '.apk নেই — আগে বিল্ড চালান');
    echo PHP_EOL . ($fails === 0 ? 'APK_ABI_GATES_PASS' : 'APK_ABI_GATE_FAILURES=' . $fails) . PHP_EOL;
    exit(1);
}
$defSize = filesize($defFile);
$defSha  = hash_file('sha256', $defFile);

$v = json_decode(get($BASE . '/version.php')['body'], true);
$gate('B7', 'version.php (abi-বিহীন) ডিফল্ট ফাইলের মানই দেয়',
    is_array($v) && ($v['ok'] ?? false) === true
    && (int)($v['apk_size'] ?? -1) === $defSize
    && strcasecmp((string)($v['sha256'] ?? ''), $defSha) === 0,
    'size=' . ($v['apk_size'] ?? '-') . '/' . $defSize
    . ' sha_ok=' . (strcasecmp((string)($v['sha256'] ?? ''), $defSha) === 0)
    . ' build=' . ($v['build_number'] ?? '-'));

$vArm = json_decode(get($BASE . '/version.php?abi=arm64-v8a')['body'], true);
$armFile = $UPDIR . '/' . APK_STEM . '-arm64-v8a.apk';
$expectArm = is_file($armFile) ? $armFile : $defFile;
$gate('B8', 'abi=arm64 → ভ্যারিয়েন্ট থাকলে সেটি, নাহলে ডিফল্ট',
    is_array($vArm) && (int)($vArm['apk_size'] ?? -1) === filesize($expectArm)
    && strcasecmp((string)($vArm['sha256'] ?? ''), (string)hash_file('sha256', $expectArm)) === 0
    && ($vArm['abi'] ?? '') === 'arm64-v8a',
    'size=' . ($vArm['apk_size'] ?? '-') . '/' . filesize($expectArm)
    . ' variant=' . var_export($vArm['apk_variant'] ?? null, true)
    . ' file=' . basename($expectArm));

$gate('B9', 'download_path-এ abi বহন করে (ডাউনলোড একই ফাইল পাবে)',
    is_array($vArm) && strpos((string)($vArm['download_path'] ?? ''), 'abi=arm64-v8a') !== false
    && strpos((string)($v['download_path'] ?? ''), '?') === false,
    'with-abi=' . ($vArm['download_path'] ?? '-') . ' | default=' . ($v['download_path'] ?? '-'));

// হোস্টাইল abi HTTP-তেও ফলব্যাক + কোনো ফাইল লিক নয়
$evil = json_decode(get($BASE . '/version.php?abi=../../config')['body'], true);
$gate('B10', 'ট্রাইভার্সাল abi → ২০০ + ডিফল্ট ফাইল (কনফিগ লিক নয়)',
    is_array($evil) && ($evil['ok'] ?? false) === true
    && (int)($evil['apk_size'] ?? -1) === $defSize && ($evil['abi'] ?? '') === '',
    'http_ok=' . var_export($evil['ok'] ?? null, true) . ' size=' . ($evil['apk_size'] ?? '-')
    . ' abi=' . var_export($evil['abi'] ?? null, true));

// হেডার-ভিত্তিক ABI (login-এর deviceInfo.abi-রই মতো)
$hdr = json_decode(get($BASE . '/version.php', ['X-Device-Abi: x86_64'])['body'], true);
$x86 = $UPDIR . '/' . APK_STEM . '-x86_64.apk';
$expX = is_file($x86) ? $x86 : $defFile;
$gate('B11', 'X-Device-Abi হেডারও চলছে',
    is_array($hdr) && (int)($hdr['apk_size'] ?? -1) === filesize($expX)
    && ($hdr['abi'] ?? '') === 'x86_64',
    'abi=' . ($hdr['abi'] ?? '-') . ' size=' . ($hdr['apk_size'] ?? '-') . '/' . filesize($expX));

// ডাউনলোড: সাইজ মিলবে, আর ভুল ভ্যারিয়েন্ট নয়
$d = get($BASE . '/download_apk.php?abi=armeabi-v7a');
$v7 = $UPDIR . '/' . APK_STEM . '-armeabi-v7a.apk';
$expV7 = is_file($v7) ? filesize($v7) : $defSize;
$gate('B12', 'download_apk.php?abi= → সেই ফাইলের বাইট-সংখ্যাই',
    $d['code'] === 200 && strlen($d['body']) === $expV7,
    'http=' . $d['code'] . ' bytes=' . strlen($d['body']) . ' expect=' . $expV7
    . ' variant_file=' . (is_file($v7) ? 'armeabi-v7a' : 'ডিফল্ট'));

// ক্যাশ: ভিন্ন ভ্যারিয়েন্টে ভিন্ন হ্যাশ (ফাইল-নাম অনুযায়ী ক্যাশ মান)
$cacheFile = $UPDIR . '/.apk_hash.json';
$c1 = json_decode(get($BASE . '/version.php')['body'], true);
$c2 = json_decode(get($BASE . '/version.php?abi=arm64-v8a')['body'], true);
$cache = is_file($cacheFile)
    ? (json_decode((string)file_get_contents($cacheFile), true) ?: []) : [];
$keyed = is_array($cache) && !isset($cache['sha256']);
$gate('B13', 'sha256 ক্যাশ ফাইল-নাম ধরে (ভ্যারিয়েন্ট-মিশ্রণ আটকায়)',
    $keyed && !empty($cache),
    'shape=' . ($keyed ? 'per-file' : 'পুরোনো একক-অবজেক্ট')
    . ' keys=' . implode(',', array_keys(is_array($cache) ? $cache : [])));
$gate('B14', 'দুই কলেই sha256 নিজ নিজ ফাইলের সঙ্গে মেলে',
    strcasecmp((string)($c1['sha256'] ?? ''), (string)hash_file('sha256', $defFile)) === 0
    && strcasecmp((string)($c2['sha256'] ?? ''), (string)hash_file('sha256', $expectArm)) === 0,
    'default_sha_ok='
    . (strcasecmp((string)($c1['sha256'] ?? ''), (string)hash_file('sha256', $defFile)) === 0)
    . ' variant_sha_ok='
    . (strcasecmp((string)($c2['sha256'] ?? ''), (string)hash_file('sha256', $expectArm)) === 0));

// ---------------------------------------------------------------------------
// ৩) OTA-সামঞ্জস্য (ধাপ ৫b-র ফাঁদ): চারটি পরিচয় *একই বিল্ড* দেখাচ্ছে কি না
//
//   কেন দরকার: `build_release_apk.bat` চারটি নামেই (latest + arm64 + armv7) কপি
//   করে, কিন্তু `build_trial_apk.bat` **শুধু `latest.apk`-তে** বসায়। ফলে একবার
//   ট্রায়াল চালালে ফোন (যে `X-Device-Abi` পাঠায়) ABI-নামের **পুরোনো** ফাইলটাই
//   পেতে থাকে — নতুন ফিক্স ফোনে পৌঁছায় না, অথচ `latest.apk`-এ ট্রায়াল
//   (মেয়াদ-সহ) বিল্ড "সাধারণ আপডেট" হিসেবে ঝুলে থাকে। দুটোই চুপচাপ ঘোরে,
//   তাই এখানে **লাল করে** ধরা হয়।
// ---------------------------------------------------------------------------
$defBuild = is_array($v) ? (int)($v['build_number'] ?? -1) : -1;
$pairs = [
    'arm64-v8a'  => $UPDIR . '/' . APK_STEM . '-arm64-v8a.apk',
    'armeabi-v7a' => $UPDIR . '/' . APK_STEM . '-armeabi-v7a.apk',
    'x86_64'     => $UPDIR . '/' . APK_STEM . '-x86_64.apk',
];
$mismatch = [];
$seen = [];
foreach ($pairs as $abi => $file) {
    if (!is_file($file)) { continue; }          // ভ্যারিয়েন্ট নেই → ডিফল্টে ফিরে, সেটি সামঞ্জস্যপূর্ণ
    $j = json_decode(get($BASE . '/version.php?abi=' . $abi)['body'], true);
    $b = is_array($j) ? (int)($j['build_number'] ?? -1) : -1;
    $seen[$abi] = $b;
    if ($b !== $defBuild) { $mismatch[] = $abi . '=' . $b; }
}
$gate('B15', 'latest + প্রতিটি ABI-ভ্যারিয়েন্ট = একই build_number',
    $mismatch === [],
    'default=' . $defBuild . ' ' . json_encode($seen)
    . ($mismatch === [] ? '' : ' | অসামঞ্জস্য: ' . implode(' ', $mismatch)
        . ' → সমাধান: `build_release_apk.bat` (সব নামে একসঙ্গে বসায়), অথবা '
        . 'ট্রায়াল ফোনে চাইলে trial ফাইলগুলো ABI-নামেও কপি করুন'));

// **B16 — `latest.apk` কি আসলেই সাধারণ (মেয়াদ-বিহীন) বিল্ড?**
// দুই স্তরে দেখা হয়: (১) `updates/.apk_provenance.json` — বিল্ড-স্ক্রিপ্টের লেপা
// প্রমাণপত্র (trial_days + build_number); লেপা থাকলে তা *আসল ফাইলের* build_number-এর
// সঙ্গেও মিলিয়ে দেখা হয়, তাই ফাইল বদলেও প্রমাণপত্র পুরোনো থাকলে ধরা পড়ে।
// (২) প্রমাণপত্র না-থাকলে `build/`-এর ট্রায়াল আর্টিফ্যাক্টের sha256-তুলনা (নিঃশেষ
// বিল্ডের পর সেটি ফাঁকা হতে পারে — তখন ফলাফল "প্রমাণ ছাড়া" বলে ছাপা হয়)।
$provFile = $UPDIR . '/.apk_provenance.json';
$prov = is_file($provFile) ? (json_decode((string)file_get_contents($provFile), true) ?: null) : null;
$trial = (array)glob(dirname(__DIR__) . '/build/app/outputs/flutter-apk/trial-*/*arm64-v8a.apk');
$defSha = is_file($UPDIR . '/' . APK_STEM . '.apk')
    ? hash_file('sha256', $UPDIR . '/' . APK_STEM . '.apk') : '';
$hitTrial = '';
foreach ($trial as $t) {
    if ($defSha !== '' && strcasecmp($defSha, (string)hash_file('sha256', $t)) === 0) {
        $hitTrial = basename(dirname($t)) . '/' . basename($t);
        break;
    }
}
if (is_array($prov) && isset($prov['trial_days'])) {
    $pTrial = (int)$prov['trial_days'];
    $pBuild = isset($prov['build_number']) ? (int)$prov['build_number'] : -1;
    $fresh  = ($pBuild === $defBuild);
    $gate('B16', '`latest.apk` = মেয়াদ-বিহীন বিল্ড (প্রমাণপত্রানুযায়ী)',
        $pTrial === 0 && $fresh,
        'provenance: trial_days=' . $pTrial . ' build=' . $pBuild
        . ' script=' . ($prov['script'] ?? '-') . ' built_at=' . ($prov['built_at'] ?? '-')
        . ' | লাইভ build=' . $defBuild . ($fresh ? ' (মিলেছে)' : ' **মিলেনি — প্রমাণপত্র পুরোনো**')
        . ($pTrial === 0 && $fresh ? '' : ' → যে ক্লায়েন্ট ABI হেডার পাঠায় না সে ভুল/মেয়াদ-সহ APK পাবে'));
} else {
    $gate('B16', '`latest.apk`-এ মেয়াদ-সহ ট্রায়াল বিল্ড বসে নেই (sha-তুলনা)',
        $hitTrial === '',
        'provenance-লেপা নেই (tool/build-apk.ps1 দিয়ে বসালে এটি নিজে থেকেই তৈরি হয়)'
        . ' | trial_artifacts=' . count($trial)
        . ' মিল=' . ($hitTrial === '' ? ($trial === [] ? 'ধরা নেই (build/ ফাঁকা — প্রমাণ দুর্বল)' : 'না') : $hitTrial)
        . ($hitTrial === '' ? '' : ' → হেডার-বিহীন ক্লায়েন্ট **মেয়াদ-সহ** APK "আপডেট" নামে পাবে'));
}

echo PHP_EOL
   . 'লাইভ updates/: ' . implode(', ', array_map('basename', glob($UPDIR . '/*.apk') ?: []))
   . ' | ডিফল্ট ' . $defSize . ' বাইট' . PHP_EOL;
echo PHP_EOL . ($fails === 0 ? 'APK_ABI_GATES_PASS' : 'APK_ABI_GATE_FAILURES=' . $fails) . PHP_EOL;
exit($fails === 0 ? 0 : 1);
