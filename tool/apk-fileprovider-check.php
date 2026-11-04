<?php
/**
 * tool/apk-fileprovider-check.php — **বিল্ড-স্তরে** FileProvider-কনফিগ প্রমাণের গেট।
 *
 * কেন: `tool/fileprovider-paths-check.php` সোর্সের `file_paths.xml` দেখে, কিন্তু
 * রিলিজ বিল্ডে AGP রিসোর্স শ্রিংক করে — `res/xml/file_paths.xml` নাম বদলে
 * `res/<short>.xml` হয়ে যায়। ফলে "সোর্সে ফিক্স আছে, বিল্ডে নেই" ধরা পড়ে না
 * (এই বাগ +72-এ ছিল: 📎 ফাইল ফোনে খুলত না)। এটি **আসল APK-র ভেতর** দেখে।
 *
 *   php tool/apk-fileprovider-check.php [apk ...]     # ডিফল্ট: updates/ এর চারটি
 *   php tool/apk-fileprovider-check.php --selftest    # ফিক্স-বিহীন ফিক্সচার → ফেল প্রমাণ
 *
 * AAPT লাগে না: AXML-এর স্ট্রিং-পুল/plain বাইট grep-এর উপর নির্ভর, আর
 * ZipArchive দিয়ে এন্ট্রি পড়া হয় (Windows-এ `unzip` PATH-এ নাও থাকতে পারে)।
 */
declare(strict_types=1);

$ROOT = dirname(__DIR__);
$FAILS = 0;

$gate = static function (string $id, string $what, bool $ok, string $info = '') use (&$FAILS): void {
    if (!$ok) { $GLOBALS['FAILS']++; }
    echo str_pad($id, 6) . ($ok ? ' PASS ' : ' FAIL ') . $what .
         ($info !== '' ? '| ' . $info : '') . PHP_EOL;
};

/** AXML-এর স্ট্রিং-পুল UTF-16LE হতে পারে (AndroidManifest তাই) — দুই ধরনেই খুঁজি। */
function axml_has(string $bytes, string $needle): bool
{
    if (strpos($bytes, $needle) !== false) { return true; }
    $utf16 = '';
    foreach (str_split($needle) as $ch) { $utf16 .= $ch . "\x00"; }
    return strpos($bytes, $utf16) !== false;
}

/** একটি APK-তে FileProvider-কনফিগ এন্ট্রি খুঁজে বের করে (name→path সহ)। */
function provider_entries(string $apk): array
{
    $zip = new ZipArchive();
    if ($zip->open($apk) !== true) { return ['error' => 'ZIP_OPEN_FAILED']; }
    $hits = [];
    $manifest = '';
    for ($i = 0; $i < $zip->numFiles; $i++) {
        $name = (string)$zip->getNameIndex($i);
        if ($name === 'AndroidManifest.xml') {
            $manifest = (string)$zip->getFromName($name);
            continue;
        }
        if (preg_match('#^res/[^/]+\.xml$#', $name) !== 1) { continue; }
        $bytes = (string)$zip->getFromName($name);
        $n = substr_count($bytes, 'chat_files') + substr_count($bytes, "c\x00h\x00a\x00t\x00_\x00f\x00i\x00l\x00e\x00s");
        if ($n > 0) {
            $hits[] = ['entry' => $name, 'chat_files' => $n,
                       'has_external' => axml_has($bytes, 'external_chat_files'),
                       'has_internal' => axml_has($bytes, 'internal_chat_files'),
                       'has_export' => axml_has($bytes, 'external_export')
                                     || axml_has($bytes, 'internal_export'),
                       'size' => strlen($bytes)];
        }
    }
    $zip->close();
    return ['hits' => $hits, 'manifest' => $manifest, 'manifest_len' => strlen($manifest)];
}

/** প্রমোটেড বিল্ডের build_number (provenance)। */
function promoted_build(): ?int
{
    $j = json_decode((string)@file_get_contents(__DIR__ . '/../updates/.apk_provenance.json'), true);
    return is_array($j) && isset($j['build_number']) ? (int)$j['build_number'] : null;
}

// ---- selftest: ফিক্স-বিহীন ফাইল যাতে ফেল করে --------------------------------
if (in_array('--selftest', $argv, true)) {
    $tmp = tempnam(sys_get_temp_dir(), 'fpcheck') . '.apk';
    $z = new ZipArchive();
    if ($z->open($tmp, ZipArchive::CREATE | ZipArchive::OVERWRITE) !== true) {
        echo "FIXTURE_CREATE_FAILED\n"; exit(1);
    }
    // পুরোনো (+72-জাতীয়) কনফিগ: chat_files নেই, বাকি রুট আছে
    $z->addFromString('res/xx.xml',
        '<?xml version="1.0" encoding="utf-8"?>' .
        '<paths><external-files-path name="external_export" path="Export/" />' .
        '<files-path name="internal_docs" path="DakhilaCamera/" /></paths>');
    $z->addFromString('AndroidManifest.xml', "\x03\x00" . 'com.madrasa.dakhilacamera.fileprovider');
    $z->close();
    $r = provider_entries($tmp);
    $caught = empty($r['hits']);
    $gate('S1', 'ফিক্সচার (chat_files-বিহীন) গেটকে ফেল করাচ্ছে — ফাঁকা-পাস নয়',
        $caught, 'hits=' . count($r['hits'] ?? []));
    @unlink($tmp);
    echo ($FAILS === 0 ? "SELFTEST_PROVES_GATE_BITES\n" : "SELFTEST_FAILURES=$FAILS\n");
    exit($FAILS === 0 ? 0 : 1);
}

$apks = array_values(array_filter(array_slice($argv, 1),
    static fn (string $a): bool => strpos($a, '--') !== 0));
if (!$apks) {
    foreach (['jamiatussunnah-apps-latest.apk',
              'jamiatussunnah-apps-latest-arm64-v8a.apk',
              'jamiatussunnah-apps-latest-armeabi-v7a.apk',
              'jamiatussunnah-apps-latest-x86_64.apk'] as $f) {
        $p = $ROOT . '/updates/' . $f;
        if (is_file($p)) { $apks[] = $p; }
    }
}
if (!$apks) {
    $gate('P0', 'পরীক্ষারযোগ্য APK পাওয়া গেছে', false, 'updates/ খালি?');
    echo "APK_FILEPROVIDER_GATE_FAILURES=1\n"; exit(1);
}

$pb = promoted_build();
$gate('P0', 'প্রমোটেড build_number জানা (provenance)', $pb !== null, 'build=' . var_export($pb, true));

foreach ($apks as $apk) {
    $tag = basename($apk);
    if (!is_file($apk)) { $gate('P1', $tag . ': ফাইল পড়া গেছে', false); continue; }
    $r = provider_entries($apk);
    $hits = $r['hits'] ?? [];
    $gate('P1', $tag . ': res/*.xml-এ `chat_files` সহ এন্ট্রি আছে (শ্রিংক-কৃত নাম ধরে)',
        count($hits) >= 1, 'entries=' . count($hits) .
        (count($hits) === 1 ? ' name=' . $hits[0]['entry'] . ' count=' . $hits[0]['chat_files'] : ''));
    $one = $hits[0] ?? null;
    $gate('P2', $tag . ': external **ও** internal — দুই রুটই প্যাকেটড কনফিগে',
        $one !== null && $one['has_external'] && $one['has_internal'],
        $one === null ? 'n/a' : 'ext=' . var_export($one['has_external'], true) .
        ' int=' . var_export($one['has_internal'], true));
    $gate('P3', $tag . ': একই এন্ট্রিতে পুরোনো রুট (Export) আছে — সেটিই FileProvider ফাইল',
        $one !== null && $one['has_export'], $one === null ? 'n/a' : 'bytes=' . $one['size']);
    $gate('P4', $tag . ': AndroidManifest-এ authority `…dakhilacamera.fileprovider`',
        axml_has($r['manifest'] ?? '', 'com.madrasa.dakhilacamera.fileprovider'),
        'manifest_bytes=' . (int)($r['manifest_len'] ?? 0));
}

echo PHP_EOL . ($FAILS === 0 ? "APK_FILEPROVIDER_GATES_PASS"
                             : "APK_FILEPROVIDER_GATE_FAILURES=$FAILS") . PHP_EOL;
exit($FAILS === 0 ? 0 : 1);
