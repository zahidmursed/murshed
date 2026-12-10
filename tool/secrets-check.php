<?php
/**
 * tool/secrets-check.php — প্লেইনটেক্সট সিক্রেট যেন কমিটে না ঢোকে।
 *
 * ব্যবহার:
 *   php tool/secrets-check.php
 *
 * কেন এই গেট:
 *   ২০২৬-১২-১০-এ ধরা পড়ে যে `server/api/config.php` (ট্র্যাকড) আর
 *   `tool/deploy/config-hosting.php`-এ **লাইভ DB-পাসওয়ার্ড ও Pusher
 *   secret** সোজা লেখা ছিল, আর `4257bb8` কমিটে `server/api/config.php`
 *   মিরর হিসেবে ওঠার সময় সিক্রেটটাও GitHub-এ চলে যায়। `api/` ও `admin/`
 *   gitignore-কৃত বলে ধরা পড়েনি — কিন্তু `server/` ট্র্যাকড।
 *
 * নীতি:
 *   * কোনো কিছু লেখে না, নেটওয়ার্কে যায় না — শুধু `git ls-files` ও ফাইল পড়ে।
 *   * **শুধু ট্র্যাকড ফাইল** স্ক্যান হয়। ignore-কৃত `api/config.php`-তে
 *     আসল মান থাকা স্বাভাবিক — সেটা গিটে যায় না।
 *   * exit 0 = পরিষ্কার, 1 = সিক্রেট পাওয়া গেছে, 2 = git/ফাইল সমস্যা।
 */

declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    http_response_code(403);
    echo "CLI থেকে চালান: php tool/secrets-check.php\n";
    exit(2);
}

$root = dirname(__DIR__);

// ---------------------------------------------------------------- ট্র্যাকড ফাইল
/**
 * `git ls-files` — শুধু ট্র্যাকড, ignore-কৃত বাদ। ব্যর্থ হলে exit 2.
 */
function tracked_files(string $root): array
{
    $out = [];
    $rc  = 0;
    exec('git -C ' . escapeshellarg($root) . ' ls-files -z 2>&1', $raw, $rc);
    if ($rc !== 0) {
        fwrite(STDERR, "git ls-files ব্যর্থ (exit $rc) — রিপো রুট: $root\n");
        exit(2);
    }
    $blob = implode("\n", $raw);
    foreach (explode("\0", $blob) as $f) {
        $f = trim($f, "\r\n");
        if ($f !== '') $out[] = $f;
    }
    return $out;
}

// ---------------------------------------------------------------- প্যাটার্ন
/**
 * প্রতিটি প্যাটার্ন: নাম => [regex, কেন বিপজ্জনক]।
 *
 * ⚠️ ইচ্ছাকৃতভাবে **সুনির্দিষ্ট**: শুধু আসল মানের আকার ধরা হয়, প্লেসহোল্ডার
 * নয়। নইলে `PUT_PUSHER_SECRET`, `DB_PASS=''` বা ডকুমেন্টেশনের উদাহরণ
 * (`const DB_PASS = '…';`) ভুয়া লাল জ্বালাত।
 */
function patterns(): array
{
    // মান লেখার দুই রূপ এই কোডবেসে দুটোই আছে:
    //   ১. `const PUSHER_SECRET = 'xxx';`    → নাম, স্পেস, `=`, মান
    //   ২. `define('PUSHER_SECRET', 'xxx');` → নাম, **ক্লোজিং কোট**, কমা, মান
    //
    // ⚠️ ফাঁদ (এখানে একবার ভুল হয়েছিল): ২ নম্বর রূপে নামের ঠিক পরে একটা
    //    **ক্লোজিং কোট** বসে — `SECRET'`। তাই `\bNAME\b\s*(?:=|\s*,\s*)`
    //    কখনোই কমা পর্যন্ত পৌঁছায় না: `\s*` শূন্য মিলে, তারপর `,` চায়
    //    কিন্তু পায় `'` — ম্যাচ ফেল। ফলে `define()` রূপটি চুপচাপ বাদ পড়ছিল।
    //    সমাধান: সেপারেটরের আগেই ঐচ্ছিক কোট খেয়ে নেওয়া।
    $assign = '[\'"]?\s*(?:=|\s*,\s*)[\'"]?';

    return [
        // Pusher secret: এই অ্যাপে ২০ hex (Pusher-এর ফরম্যাট)। ন্যূনতম ২০ hex
        // ধরা হলো যাতে উদাহরণ/শর্ট-কোড না ধরা পড়ে।
        'Pusher secret' => [
            '/\bPUSHER_SECRET\b' . $assign . '[0-9a-f]{20,}/i',
            'Pusher secret লিক হলে যে কেউ আপনার চ্যানেলে মেসেজ পাঠাতে পারবে',
        ],
        'Pusher key' => [
            '/\bPUSHER_KEY\b' . $assign . '[0-9a-f]{20,}/i',
            'Pusher key পাবলিক হলেও secret-এর সাথে জোড়া লেগে ক্ষতি করে',
        ],
        // DB পাসওয়ার্ড: মানের আগে অবশ্যই একটা কোট থাকতে হবে — নইলে
        // `mysqli(DB_HOST, DB_USER, DB_PASS, DB_NAME)` জাতীয় ফাংশন-কল
        // "পাসওয়ার্ড" হিসেবে ধরা পড়ে। তাই `=` রূপই যথেষ্ট।
        'DB password' => [
            '/\bDB_PASS\w*\b\s*=\s*[\'"](?!\s*[\'"])(?!PUT_|YOUR_|CHANGE_|xxx)[^\'"\s]{4,}[\'"]/i',
            'ডেটাবেস পাসওয়ার্ড — সরাসরি পুরো ডেটা ফাঁসের ঝুঁকি',
        ],
        // যেকোনো *_SECRET / *SECRET_KEY ধরা। প্লেসহোল্ডার (`PUT_…`, `YOUR_…`)
        // বাদ — নইলে টেমপ্লেট নিজেই লাল হয়ে থাকে।
        'সাধারণ secret' => [
            '/\b[A-Z][A-Z0-9_]*SECRET[A-Z0-9_]*\b' . $assign
                . '(?!(?:PUT_|YOUR_|CHANGE_|xxx))[^\'"\s]{16,}/',
            'গোপন কী — কমিটে থাকা মানে ইতিহাস থেকে মুছতে হবে',
        ],
        // AWS / GitHub টোকেন।
        'AWS access key' => [
            '/\bAKIA[0-9A-Z]{16}\b/',
            'AWS access key',
        ],
        'GitHub token' => [
            '/\bgh[pousr]_[A-Za-z0-9]{36,}\b/',
            'GitHub personal access token',
        ],
        // PEM প্রাইভেট কী।
        'প্রাইভেট কী (PEM)' => [
            '/-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----/',
            'প্রাইভেট কী — সার্টিফিকেট/SSH ছিনতাই',
        ],
    ];
}

/**
 * যে ফাইলগুলো স্ক্যান থেকে বাদ — কারণ লিখিত থাকতে হবে।
 * এগুলো নিজেরাই সিক্রেট-ডিটেকশনের নিয়ম/ডক, তাই প্যাটার্ন-টেক্সট থাকবেই।
 */
const SKIP_FILES = [
    'tool/secrets-check.php',   // নিজেই — প্যাটার্ন এখানে লেখা
];

/** বাইনারি/অসম্ভাব্য এক্সটেনশন — পড়ে লাভ নেই, সময় নষ্ট। */
const SKIP_EXT = [
    'png', 'jpg', 'jpeg', 'gif', 'webp', 'ico', 'bmp', 'pdf',
    'zip', 'apk', 'aab', 'jar', 'so', 'dll', 'exe', 'ttf', 'otf', 'woff', 'woff2',
    'mp3', 'mp4', 'wav', 'ogg', 'webm',
];

// ---------------------------------------------------------------- স্ক্যান
$files   = tracked_files($root);
$pats    = patterns();
$hits    = [];   // [file, line, name, reason, masked]
$scanned = 0;
$skipped = 0;

foreach ($files as $rel) {
    if (in_array($rel, SKIP_FILES, true)) { $skipped++; continue; }

    $ext = strtolower(pathinfo($rel, PATHINFO_EXTENSION));
    if (in_array($ext, SKIP_EXT, true)) { $skipped++; continue; }

    $abs = $root . '/' . $rel;
    if (!is_file($abs)) { $skipped++; continue; }
    // বড় ফাইল (জিপ-বেস৬৪, মিনিফায়েড বান্ডল) — ২ MB-এর ওপরে স্ক্যান নয়।
    if (filesize($abs) > 2 * 1024 * 1024) { $skipped++; continue; }

    $text = (string)file_get_contents($abs);
    if ($text === '') { $skipped++; continue; }
    $scanned++;

    foreach ($pats as $name => [$re, $reason]) {
        if (!preg_match_all($re, $text, $m, PREG_OFFSET_CAPTURE)) continue;

        foreach ($m[0] as [$matchText, $offset]) {
            $line = substr_count(substr($text, 0, $offset), "\n") + 1;
            // মান কখনো পুরোটা ছাপি না — শেষ ৪ অক্ষরই যথেষ্ট শনাক্তের জন্য।
            $masked = preg_replace_callback(
                '/([\'"])([^\'"]{6,})([\'"])/',
                static function (array $x): string {
                    $v = $x[2];
                    return $x[1] . str_repeat('•', max(0, strlen($v) - 4))
                        . substr($v, -4) . $x[3];
                },
                $matchText
            ) ?? '<masked>';
            $hits[] = [$rel, $line, $name, $reason, $masked];
        }
    }
}

// ---------------------------------------------------------------- রিপোর্ট
$line = str_repeat('-', 72);
echo "SECRETS_CHECK\n$line\n";
printf("ট্র্যাকড ফাইল        : %d\n", count($files));
printf("স্ক্যান হয়েছে       : %d\n", $scanned);
printf("বাদ (বাইনারি/বড়/নিজ) : %d\n", $skipped);
printf("সন্দেহজনক মিল         : %d\n", count($hits));
echo "$line\n";

if ($hits === []) {
    echo "PASS — ট্র্যাকড ফাইলে প্লেইনটেক্সট সিক্রেট নেই।\n";
    exit(0);
}

echo "FAIL — নিচের ফাইলে সিক্রেট আছে বলে মনে হচ্ছে:\n";
foreach ($hits as [$rel, $lineNo, $name, $reason, $masked]) {
    printf("  ✗ %s:%d\n", $rel, $lineNo);
    printf("      ধরন : %s\n", $name);
    printf("      মান : %s\n", $masked);
    printf("      ঝুঁকি: %s\n", $reason);
}
echo "$line\n";
echo "সমাধান:\n";
echo "  ১) মানটি সোর্স থেকে সরিয়ে env/লোকাল কনফিগে নিন\n";
echo "     (যেমন `tool/deploy/config-hosting.local.php` — gitignore-এ দিন)।\n";
echo "  ২) ফাইলটি ট্র্যাকড হলে `git rm --cached <file>` + .gitignore।\n";
echo "  ৩) ইতিমধ্যে কমিট হয়ে গেলে শুধু ফাইল মুছলে হবে না — কী **রোটেট** করুন\n";
echo "     (Pusher dashboard / DB পাসওয়ার্ড), নইলে ইতিহাস থেকে উদ্ধারযোগ্য।\n";
echo "  ৪) ইচ্ছাকৃত ব্যতিক্রম হলে SKIP_FILES-এ কারণসহ যোগ করুন।\n";
exit(1);
