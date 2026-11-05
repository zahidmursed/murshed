<?php
/**
 * tool/bangla-text-check.php — বাংলা লেখায় নিজেরই ফেলে-আসা ত্রুটির গেট।
 *
 * কেন: এই প্রজেক্টে ডক/কমিট-বার্তায় বারবার একই জাতের ত্রুটি ধরা পড়েছে —
 *  (১) অন্য লিপির অক্ষর ঢোকা (দেৱনাগরী/CJK/সিরিলিক/হিব্রু/হাংগুল/থাই),
 *  (২) পুনরাবৃত্তি-ধরা ভুল বানান (তালিকা নিচে) আর বাংলা-শব্দের মাঝে ইংরেজি অক্ষর
 *      (যেমন "bলত", "এক thing"),
 *  (৩) অপ্রয়োজনীয় হাইফেন/আন্ডারস্কোর আর্টিফ্যাক্ট ("লেজি-_only", "BOM- ছাড়া")।
 * বানান-চেকার/`file -i` এগুলো ধরে না; এই স্ক্রিপ্ট ধরে।
 *
 *   php tool/bangla-text-check.php                    # পরিবর্তিত ট্র্যাকড ফাইল
 *   php tool/bangla-text-check.php HEAD~3..HEAD       # কমিট-বার্তা (রেঞ্জ)
 *   php tool/bangla-text-check.php file.md other.md   # ঠিকানা দিয়েও
 *
 * ফেল করলে exit 1 → গেট-চেইনে `&&`-সহ দৌড়ানো যায়।
 *
 * ⚠️ আর্টিফ্যাক্ট-নিয়মটি শুধু **কমিট-বার্তার** লাইনে লাগে (ফাইলে এই স্ক্রিপ্টের
 * নিজের উদাহরণ-লাইনগুলো যাতে ফেল না করে)। তাই কমিট-বার্তায় খারূপ-উদাহরণ
 * হুবহু লিখলে গেট নিজেই সেটি ধরে ফেলে — দরকার হলে বর্ণনা লিখুন, উদ্ধৃতি নয়।
 */
$modes = $argv;
array_shift($modes);
$msgRange = null;
$files = [];
$selftest = false;
foreach ($modes as $m) {
    if ($m === '--help' || $m === '-h') {
        echo "usage: php tool/bangla-text-check.php [HEAD~N..HEAD | file ... | --selftest]\n";
        exit(0);
    }
    if ($m === '--selftest') { $selftest = true; continue; }
    if (strpos($m, '..') !== false || preg_match('/^HEAD/', $m)) { $msgRange = $m; }
    else { $files[] = $m; }
}

if ($msgRange === null && !$selftest) {
    // ডিফল্ট: **পরিবর্তিত + স্ট্যাম্পড + নতুন (untracked)** — এক `git status
    // --porcelain`-এই তিনটাই আছে।
    // ⚠️ আগে `git diff --name-only HEAD`-ই চলত, আর সেটি নতুন ফাইল দেখায় না →
    // এই রাউন্ডের `messages_edit.php`/`message-controls-check.php` (তখন
    // অট্র্যাকড) গেট এড়িয়ে গেছে; দেৱনাগরী/চক্রপাণি অক্ষর সেখানে ঢুকে গিয়েছিল,
    // ধরা পড়েনি (মাপা ২০২৬-১১-০৪)।
    // ⚠️ `2>/dev/null` লেখাও যোগ করা যায় না: `shell_exec` Windows-এ cmd.exe
    // চালায়, যেখানে সেই রিডাইরেকশন "The system cannot find the path specified"
    // দেয় → ফল ০, চুপচাপ "CLEAN"। তাই রিডাইরেকশন ছাড়া; না-পড়া পথ `is_file()`
    // বাদ দিয়ে দেয়। নেগেটিভ-কন্ট্রোল: অট্র্যাকড ফাইলে দেৱনাগরী রাখলে এখন
    // LIPPI + MISHLAT দুটোই লাল হয়।
    $files = array_merge($files, array_values(array_filter(
        array_map(static function (string $ln): ?string {
            if (strlen($ln) < 4) { return null; }
            $xy = substr($ln, 0, 2);
            if ($xy !== '??' && trim($xy) === '') { return null; }   // অব্যবহৃত স্ট্যাটাস
            $p = trim(trim(substr($ln, 3), '"'));             // স্পেস-যুক্ত পথে কোট
            return ($p !== '' && is_file($p)
                    && preg_match('/\.(php|dart|js|md|json|txt)$/i', $p)) ? $p : null;
        },
        explode("\n", (string)shell_exec('git status --porcelain'))))));
    $files = array_values(array_unique($files));
    if (!$files) { $msgRange = 'HEAD~1..HEAD'; }
}

// --- detection tables -------------------------------------------------------
$foreign = '/[\x{0530}-\x{05FF}\x{0900}-\x{0963}\x{0966}-\x{097F}\x{0E00}-\x{0E7F}'
         . '\x{3040}-\x{30FF}\x{3130}-\x{318F}\x{4E00}-\x{9FFF}\x{AC00}-\x{D7AF}'
         . '\x{0400}-\x{04FF}\x{0370}-\x{03FF}\x{FB1D}-\x{FB4F}]/u';
// বাংলা অক্ষরের মাঝে ASCII অক্ষর ("bলত", "thing" লেপা) — হুইটস্পেস-বিহীন জায়গায়
// [-_]? : হাইফেন/আন্ডারস্কোর থাকলেও ধরে (যেমন বাংলা-শব্দের মাঝে ইংরেজি
// অক্ষর-জোট — এই রাউন্ডে ধরা পড়েছে)।
// বাঁ-পাশের শ্রেণিতে **বাংলা সংখ্যা বাদ** (০৯E৬–০৯EF): নাহলে "P৮-P১১"-এর
// মতো ফেজ-রেঞ্জ ফল-পজিটিভ হত (মাপা)।
$mixedLatin = '/[\x{0980}-\x{09E5}\x{09F0}-\x{09FF}][-_]?[A-Za-z]{1,}[\x{0980}-\x{09FF}]/u';
// দেৱনাগরী/চক্রপাণি-লিপির অক্ষর বাংলা-এর মতো দেখতে, তাই `$foreign` সেগুলো ধরে;
// কিন্তু `lib/utils/translit/`-এ সেই লিপি **নিজের ডোমেইন-উদাহরণ** (ইন্টার-ইন্ডিক
// ট্রান্সলিটারেশন) — সেখানে LIPPI নিয়মটি প্রযোজ্য নয়।
$lippiExempt = '/[\/\\\\]translit[\/\\\\]/';
// ইংরেজি শব্দের আগে/পরে বাংলা-যুক্ত আর্টিফ্যাক্ট: "-_ ", "_only"
// আর্টিফ্যাক্ট: "লেজি-_only", "BOM- ছাড়া"। মার্কডাউন বুলেট "- বাংলা" যেন
// ফল-পজিটিভ না হয়, তাই হাইফেনের আগে একটি লাতিন/সংখ্যা থাকতে হবে।
// ডান-পাশের শব্দটিও স্বতন্ত্র হতে হবে: `read-only`/`metadata_only`-র মতো
// বৈধ কোড-নাম যেন ধরা না পড়ে (আগে সেগুলো ফল-পজিটিভ দিত)।
$artifact = '/(?<![A-Za-z0-9])[-_](?:only|all|the|a|an)\b|(?<=[A-Za-z0-9])[-_]\s+[\x{0980}-\x{09FF}]/u';
// আগে ধরা পড়া বানান-ভুলের তালিকা (মূল: `্য`+`পা`/`র`-এর জায়গায় ভুল ইনপুট)
$typos = ['ম্যাপা', 'মিলেনই', 'ড্যামেজ', 'চালেনি', 'ভঙে', 'সতের', 'জores', 'পেয়েছয', 'ম্যাপন'];

if ($selftest) {
    // নিয়মগুলো **ফাঁকা-পাস নয়** — আর্টিফ্যাক্ট-নিয়মটি ঠিক দুই দিকেই মাপা:
    // বৈধ CLI ফ্ল্যাগ (`grep -a`) ধরে না, গদ্যের আর্টিফ্যাক্ট ("লেজি-_only",
    // "BOM- ছাড়া") ধরে। ২০২৬-১১-০৫-এ কমিট 8e169f2-এর বার্তায় `-a` ধরা
    // পড়েছিল — সেটিই এই ফিক্সচারের জন্ম।
    $cases = [
        ['out' => false, 'line' => 'মার্কার হিসেবে `grep -a` দিয়ে ০ এলে'],
        ['out' => false, 'line' => 'ফাইলটি read-only রাখো'],
        ['out' => false, 'line' => 'ফেজ P৮-P১১ পর্যন্ত চলবে'],
        ['out' => true,  'line' => 'লেজি-_only ধাঁচের আর্টিফ্যাক্ট'],
        ['out' => true,  'line' => 'BOM- ছাড়া ফাইল'],
    ];
    $bad = 0;
    foreach ($cases as $c) {
        $prose = preg_replace('/`[^`]*`/u', ' ', $c['line']);
        $got = (bool)(preg_match($artifact, $prose) || preg_match($foreign, $c['line'])
                      || preg_match($mixedLatin, $c['line']));
        if ($got !== $c['out']) {
            $bad++;
            printf("BAD  expect=%d got=%d | %s\n", (int)$c['out'], (int)$got, $c['line']);
        } else {
            printf("OK   expect=%d got=%d | %s\n", (int)$c['out'], (int)$got, $c['line']);
        }
    }
    echo $bad ? "SELFTEST_FAILURES=$bad\n" : "SELFTEST_PROVES_RULES_BITTEN\n";
    exit($bad ? 1 : 0);
}

$hits = 0;
$report = function (string $where, int $line, string $text) use (&$hits) {
    $hits++;
    $t = trim(preg_replace('/\s+/u', ' ', mb_substr($text, 0, 190)));
    echo "$where" . ($line ? ":$line" : '') . "  $t\n";
};

foreach ($files as $f) {
    if (!is_file($f)) { continue; }
    $skipLippi = preg_match($lippiExempt, $f);
    $lines = file($f);
    foreach ($lines as $i => $ln) {
        if (!$skipLippi && preg_match($foreign, $ln)) { $report('LIPPI  ' . $f, $i + 1, $ln); }
        if (preg_match($mixedLatin, $ln, $m)) {
            // বৈধ মিশ্রণ বাদ: ইংরেজি শব্দ/কোড-চিহ্ন যখন স্পেস দিয়ে আলাদা
            $report('MISHLAT ' . $f, $i + 1, $ln);
        }
        if (strpos($ln, '$typos = [') !== false) { continue; }   // তালিকাটি নিজে বাদ
        foreach ($typos as $ty) {
            if (strpos($ln, $ty) !== false) { $report('TYPO   ' . $f, $i + 1, $ln); }
        }
    }
}

if ($msgRange !== null) {
    // `%`-ফরম্যাট cmd.exe-র মধ্য দিয়ে ভাঙে ("The system cannot find the path
    // specified") — তাই sha-নিয়ে `git cat-file`। এই গেট কখনো চুপ করে "সবুজ"
    // দেখাবে না: কিছু পড়া না গেলে নিজেই ফেল করে।
    $shas = array_values(array_filter(explode("\n",
        trim((string)shell_exec('git rev-list ' . escapeshellarg($msgRange) . ' 2>&1')))));
    if (!$shas || strpos((string)$shas[0], 'fatal') === 0) {
        echo "GIT_UNAVAILABLE — কমিট-বার্তা পড়া যায়নি; হাতে দেখুন\n";
        $hits++;
        $shas = [];
    }
    foreach ($shas as $sha) {
        $obj = (string)shell_exec('git cat-file commit ' . escapeshellarg($sha) . ' 2>&1');
        $pos = strpos($obj, "\n\n");                       // হেডার-এর পরেই বডি
        $body = $pos === false ? '' : substr($obj, $pos + 2);
        $h = substr($sha, 0, 7);
        foreach (explode("\n", $body) as $i => $ln) {
            if (preg_match($foreign, $ln)) { $report('LIPPI  msg ' . substr($h, 0, 7), $i + 1, $ln); }
            if (preg_match($mixedLatin, $ln)) { $report('MISHLAT msg ' . substr($h, 0, 7), $i + 1, $ln); }
            // ⚠️ আর্টিফ্যাক্ট নিয়ম **ইনলাইন-কোড বিচ্ছিন্ন করে** চালাতে হয়:
            // মাপা ফল-পজিটিভ — কমিট-বার্তায় `` `grep -a` দিয়ে `` লাইনে "-a"
            // টি "লেজি-_only" ধাঁচের আর্টিফ্যাক্ট ভেবে ধরা হয়েছিল (৮e169f2)।
            // ব্যাকটিকের ভেতরের লেখা **কোড**, গদ্য নয় — তাই ওই অংশ ফাঁকা করে
            // মিলিয়ে দেখা হয়; বাকি নিয়মগুলো (LIPPI/MISHLAT/TYPO) কোড-স্প্যান
            // দেখে না, কারণ বিদেশি-লিপি/ভুল-বানান কোডেও বিপদ।
            $prose = preg_replace('/`[^`]*`/u', ' ', $ln);
            if (preg_match($artifact, $prose)) { $report('ARTIFACT msg ' . substr($h, 0, 7), $i + 1, $ln); }
            if (strpos($ln, '$typos = [') !== false) { continue; }   // তালিকাটি নিজে বাদ
            foreach ($typos as $ty) {
                if (strpos($ln, $ty) !== false) { $report('TYPO   msg ' . substr($h, 0, 7), $i + 1, $ln); }
            }
        }
    }
}

echo $hits ? "\nBANGLA_TEXT_FAILURES=$hits — লেখা ঠিক করে আবার চালান\n"
            : "\nBANGLA_TEXT_CLEAN\n";
exit($hits ? 1 : 0);
