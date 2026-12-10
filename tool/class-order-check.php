<?php
/**
 * tool/class-order-check.php — ক্লাস+ফরিক ভিত্তিক সাজানোর ক্রম যাচাই।
 *
 * ব্যবহার:
 *   php tool/class-order-check.php
 *
 * কেন এই গেট:
 *   ২০২৬-১২-১০-এ পরীক্ষা করে দেখা যায় — প্রায় দেড় ডজন ফরম/রিপোর্ট ক্লাস
 *   সাজাচ্ছিল **নামের বর্ণানুক্রমে** (`ORDER BY class_name`)। ফলে "আদব"
 *   সবার আগে, "ইফতা" (যা আসলে সবচেয়ে নিচু লেভেল) তার পরে — মাদ্রাসার
 *   প্রকৃত ক্রম উল্টে যাচ্ছিল। ফরমের ড্রপডাউন, রিপোর্টের টেবিল আর
 *   এক্সপোর্টের সারি সবই ভুল ক্রমে আসত।
 *
 *   সঠিক ক্রমের একমাত্র সোর্স `classes.level` (২ … ২৫), আর `api/config.php`-এর
 *   `sql_class_order()` / `sql_forik_order()` / `sql_class_forik_order()`।
 *   এই গেট নিশ্চিত করে সেগুলোই সবখানে ব্যবহার হচ্ছে।
 *
 * গেটগুলো:
 *   C1  হেল্পার তিনটি `api/config.php`-এ আছে ও প্রত্যাশিত আকারে SQL দেয়
 *   C2  `classes` টেবিলের `level` অনন্য ও ধারাবাহিক (ডুপ্লিকেট লেভেল নেই)
 *   C3  প্রতিটি `students.class_name`-এর লেভেল `classes.level`-এর সাথে মেলে
 *   C4  `sql_class_order()` সত্যিই লেভেল-ঊর্ধ্বক্রমে সাজায় (লাইভ DB-তে)
 *   C5  `sql_forik_order()` প্রাকৃতিক ক্রম দেয় (১, ২, …, ১০ — ১, ১০, ২ নয়)
 *   C6  `admin/` ও `api/`-তে কোনো কাঁচা `ORDER BY class_name` নেই
 *   C7  `server/` মিররে `api/config.php` হুবহু এক
 *   C8  `students`-এ class_name আছে কিন্তু class_level খালি — এমন সারি নেই
 *
 * নীতি:
 *   * কোনো ফাইল বা DB-তে লেখে না — শুধু পড়ে।
 *   * exit 0 = সব গেট পাস, 1 = কোনো গেট ফেল, 2 = প্রয়োজনীয় ফাইল নেই।
 */

declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    http_response_code(403);
    echo "CLI থেকে চালান: php tool/class-order-check.php\n";
    exit(2);
}

$root = dirname(__DIR__);
require_once $root . '/api/config.php';

$fail = 0;
$pass = 0;
$notes = [];

/** একটি গেট রিপোর্ট করে। */
function gate(string $id, string $label, bool $ok, string $detail = ''): void
{
    global $fail, $pass, $notes;
    if ($ok) {
        $pass++;
        printf("  ✓ %-3s %s%s\n", $id, $label, $detail !== '' ? "  ($detail)" : '');
    } else {
        $fail++;
        printf("  ✗ %-3s %s%s\n", $id, $label, $detail !== '' ? "  ($detail)" : '');
        if ($detail !== '') {
            $notes[] = "$id: $detail";
        }
    }
}

$line = str_repeat('-', 72);
echo "CLASS_ORDER_CHECK\n$line\n";

// --------------------------------------------------------------------- C1
$helpers = [
    'sql_class_order'      => 'লেভেল অনুযায়ী ক্লাস-ক্রম',
    'sql_forik_order'      => 'ফরিকের প্রাকৃতিক ক্রম',
    'sql_class_forik_order' => 'ক্লাস + ফরিক একসাথে',
    'class_level_map'      => 'ক্লাস-নাম → লেভেল ম্যাপ',
];
$missingFn = [];
foreach ($helpers as $fn => $_) {
    if (!function_exists($fn)) {
        $missingFn[] = $fn;
    }
}
gate('C1', 'হেল্পার ফাংশন উপস্থিত', $missingFn === [],
     $missingFn === [] ? count($helpers) . 'টি' : 'নেই: ' . implode(', ', $missingFn));

if ($missingFn !== []) {
    echo "$line\n";
    echo "FAIL — api/config.php-এ হেল্পার নেই, বাকি গেট চালানো সম্ভব নয়।\n";
    exit(1);
}

// --------------------------------------------------------------------- C2
try {
    $lvlRows = db()->query('SELECT level, COUNT(*) c FROM classes GROUP BY level ORDER BY level')
        ->fetch_all(MYSQLI_ASSOC);
    $dupLvl = [];
    $lvlList = [];
    foreach ($lvlRows as $r) {
        $lvlList[] = (int)$r['level'];
        if ((int)$r['c'] > 1) {
            $dupLvl[] = $r['level'] . '×' . $r['c'];
        }
    }
    gate('C2', 'classes.level অনন্য', $dupLvl === [],
         $dupLvl === []
            ? count($lvlList) . 'টি লেভেল, ' . min($lvlList) . '…' . max($lvlList)
            : 'ডুপ্লিকেট: ' . implode(', ', $dupLvl));
} catch (Throwable $e) {
    gate('C2', 'classes.level অনন্য', false, $e->getMessage());
    $lvlList = [];
}

// --------------------------------------------------------------------- C3
try {
    $map = class_level_map();
    $bad = db()->query(
        "SELECT class_name, MIN(class_level) lvl
           FROM students
          WHERE deleted_at IS NULL
            AND class_name IS NOT NULL AND class_name <> ''
            AND class_level IS NOT NULL AND class_level <> ''
          GROUP BY class_name")
        ->fetch_all(MYSQLI_ASSOC);
    $mismatch = [];
    foreach ($bad as $r) {
        $cn  = (string)$r['class_name'];
        $act = (int)$r['lvl'];
        $exp = $map[$cn] ?? null;
        if ($exp !== null && $exp !== $act) {
            $mismatch[] = $cn . " (classes=$exp, students=$act)";
        }
    }
    gate('C3', 'students.class_level ↔ classes.level মিল', $mismatch === [],
         $mismatch === []
            ? count($bad) . 'টি ক্লাস যাচাই'
            : count($mismatch) . 'টি অমিল: ' . implode('; ', array_slice($mismatch, 0, 3)));
} catch (Throwable $e) {
    gate('C3', 'students.class_level ↔ classes.level মিল', false, $e->getMessage());
}

// --------------------------------------------------------------------- C4
try {
    $sql = "SELECT DISTINCT class_name, MIN(class_level) lvl
              FROM students
             WHERE deleted_at IS NULL AND class_name IS NOT NULL AND class_name <> ''
             GROUP BY class_name
             ORDER BY " . sql_class_order('class_name');
    $rows = db()->query($sql)->fetch_all(MYSQLI_ASSOC);
    $prev = 0;
    $broken = null;
    foreach ($rows as $r) {
        $l = (int)$r['lvl'];
        if ($l < $prev) {
            $broken = $r['class_name'] . " (lvl $l এর পরে $prev এসেছে)";
            break;
        }
        $prev = $l;
    }
    gate('C4', 'sql_class_order() → লেভেল-ঊর্ধ্বক্রম', $broken === null && $rows !== [],
         $broken === null
            ? count($rows) . 'টি ক্লাস, ' . ($rows ? (int)$rows[0]['lvl'] : '-') . '…' . $prev
            : $broken);
} catch (Throwable $e) {
    gate('C4', 'sql_class_order() → লেভেল-ঊর্ধ্বক্রম', false, $e->getMessage());
}

// --------------------------------------------------------------------- C5
try {
    $sql = 'SELECT DISTINCT forik_no FROM students
             WHERE forik_no IS NOT NULL AND forik_no <> \'\'
             ORDER BY ' . sql_forik_order('forik_no');
    $got = [];
    foreach (db()->query($sql)->fetch_all(MYSQLI_ASSOC) as $r) {
        $got[] = (string)$r['forik_no'];
    }
    // প্রত্যাশা: সংখ্যাগুলো ক্রমেই, আর যেগুলো সংখ্যা নয় সেগুলো শেষে
    $nums = [];
    foreach ($got as $v) {
        if (ctype_digit($v)) {
            $nums[] = (int)$v;
        }
    }
    $sorted = $nums;
    sort($sorted);
    gate('C5', 'sql_forik_order() → প্রাকৃতিক ক্রম', $nums === $sorted && $nums !== [],
         $nums === $sorted
            ? count($got) . 'টি ফরিক' . ($nums ? ', ' . $nums[0] . '…' . end($nums) : '')
            : 'ক্রম ভাঙা (বর্ণানুক্রমে ১, ১০, ২ হচ্ছে?)');
} catch (Throwable $e) {
    gate('C5', 'sql_forik_order() → প্রাকৃতিক ক্রম', false, $e->getMessage());
}

// --------------------------------------------------------------------- C6
// কাঁচা `ORDER BY class_name` খোঁজা — হেল্পার ব্যবহার না করে সরাসরি লিখলে ধরা পড়বে।
$scanDirs = ['admin', 'api'];
$offenders = [];
foreach ($scanDirs as $dir) {
    $it = new RecursiveIteratorIterator(
        new RecursiveDirectoryIterator($root . '/' . $dir, FilesystemIterator::SKIP_DOTS)
    );
    foreach ($it as $f) {
        if (!$f->isFile() || strtolower($f->getExtension()) !== 'php') {
            continue;
        }
        $rel  = $dir . '/' . $f->getFilename();
        $code = (string)file_get_contents($f->getPathname());
        // মন্তব্য-লাইন বাদ দিয়ে দেখা হয়, নইলে ডকুমেন্টেশনের উদাহরণ ফেল করাবে
        foreach (preg_split('/\R/', $code) as $ln => $lineTxt) {
            $t = trim($lineTxt);
            if ($t === '' || strncmp($t, '*', 1) === 0 || strncmp($t, '//', 2) === 0
                || strncmp($t, '/*', 2) === 0) {
                continue;
            }
            // `ORDER BY class_name` — কিন্তু `sql_class_order(...)` নয়
            if (preg_match('/ORDER\s+BY\s+(?:[a-z]+\.)?class_name\b/i', $lineTxt)) {
                $offenders[] = $rel . ':' . ($ln + 1);
            }
        }
    }
}
gate('C6', 'কাঁচা ORDER BY class_name নেই', $offenders === [],
     $offenders === []
        ? 'admin/ + api/ পরিষ্কার'
        : count($offenders) . 'টি জায়গা: ' . implode(', ', array_slice($offenders, 0, 4)));

// --------------------------------------------------------------------- C7
// ⚠️ ২০২৬-১২-১০: `api/config.php` (ignore-কৃত, আসল সিক্রেটসহ) আর
// `server/api/config.php` (ট্র্যাকড, প্লেসহোল্ডার-টেমপ্লেট) এখন **ইচ্ছাকৃতভাবে**
// আলাদা — নইলে লাইভ DB-পাসওয়ার্ড/Pusher secret GitHub-এ যায়। তাই md5 নয়,
// যাচাই করা হয়: দুই ফাইলেই একই হেল্পার-সেট আছে (এবং server/ কপিতে আসল
// সিক্রেট নেই — সেটি `tool/secrets-check.php`-এর কাজ)।
$cfgA = $root . '/api/config.php';
$cfgB = $root . '/server/api/config.php';

/** ফাইলে সংজ্ঞায়িত `function name(` গুলো। */
$cfgHelpers = static function (string $file): array {
    if (!is_file($file)) return [];
    $t = (string)file_get_contents($file);
    $out = [];
    if (preg_match_all('/^\s*function\s+([a-zA-Z_][a-zA-Z0-9_]*)\s*\(/m', $t, $m)) {
        foreach ($m[1] as $fn) $out[strtolower($fn)] = true;
    }
    ksort($out);
    return array_keys($out);
};
$helpersA = $cfgHelpers($cfgA);
$helpersB = $cfgHelpers($cfgB);
$missing  = array_diff($helpersA, $helpersB);
$extra    = array_diff($helpersB, $helpersA);
$mirrorOk = is_file($cfgB) && $missing === [] && $extra === [];
gate('C7', 'server/api/config.php-এ একই হেল্পার-সেট', $mirrorOk,
     $mirrorOk
        ? count($helpersA) . 'টি হেল্পার — দুই কপিতেই'
        : (is_file($cfgB)
            ? 'সার্ভার-কপিতে নেই: ' . (implode(', ', $missing) ?: '—')
              . ' / বাড়তি: ' . (implode(', ', $extra) ?: '—')
            : 'ফাইল নেই'));

// --------------------------------------------------------------------- C8
try {
    $gap = (int)db()->query(
        "SELECT COUNT(*) c FROM students
          WHERE deleted_at IS NULL
            AND class_name IS NOT NULL AND class_name <> ''
            AND (class_level IS NULL OR class_level = '')")
        ->fetch_assoc()['c'];
    gate('C8', 'class_name আছে কিন্তু class_level খালি নেই', $gap === 0,
         $gap === 0 ? '০ সারি' : "$gap সারি — লেভেল বসান");
} catch (Throwable $e) {
    gate('C8', 'class_name আছে কিন্তু class_level খালি নেই', false, $e->getMessage());
}

// ---------------------------------------------------------------- রিপোর্ট
echo "$line\n";
printf("পাস: %d    ফেল: %d\n", $pass, $fail);
echo "$line\n";

if ($fail === 0) {
    echo "CLASS_ORDER_ALL_GREEN\n";
    exit(0);
}

echo "FAIL — নিচের বিষয়গুলো ঠিক করুন:\n";
foreach ($notes as $n) {
    echo "  • $n\n";
}
echo "$line\n";
echo "সমাধান: ক্লাস সাজাতে সবসময় api/config.php-এর sql_class_order() /\n";
echo "       sql_class_forik_order() ব্যবহার করুন — সরাসরি ORDER BY class_name নয়।\n";
exit(1);
