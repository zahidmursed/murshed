<?php
/**
 * tool/schema-parity-check.php — `schema.sql` আর কোডের প্রত্যাশার মিল যাচাই।
 *
 * ব্যবহার:
 *   php tool/schema-parity-check.php
 *
 * কেন এই গেট:
 *   ২০২৬-১২-১০-এ ধরা পড়ে যে `class_routines` / `class_routine_time` /
 *   `routine_periods` লাইভ DB-তে আছে, কিন্তু ক্যানোনিক্যাল `schema.sql`-এ
 *   ছিল না — ফলে **ফ্রেশ ইনস্টল বা রিস্টোরে রুটিন ফিচার চুপচাপ খালি** হয়ে
 *   যেত। এই স্ক্রিপ্ট ঠিক সেই শ্রেণির ফাঁক ধরে: কোডের `FROM <table>` /
 *   `INTO <table>` / `UPDATE <table>` যত টেবিল পড়ে, তার প্রতিটির
 *   `CREATE TABLE` schema.sql-এ আছে কি না।
 *
 * নীতি:
 *   * কোনো ডেটাবেজে সংযোগ করে না — শুধু ফাইল পড়ে। কোনো কিছু লেখে না।
 *   * exit 0 = সব টেবিল পাওয়া গেছে, 1 = ফাঁক আছে, 2 = ফাইল পাওয়া যায়নি।
 */

declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    http_response_code(403);
    echo "CLI থেকে চালান: php tool/schema-parity-check.php\n";
    exit(2);
}

$root   = dirname(__DIR__);
// ⚠️ ক্যানোনিক্যাল ফাইল `server/schema.sql` (রুটের `schema.sql` DEPRECATED)।
$schema = $root . '/server/schema.sql';
if (!is_file($schema)) {
    fwrite(STDERR, "server/schema.sql পাওয়া যায়নি: $schema\n");
    exit(2);
}

// ---------------------------------------------------------------- schema.sql
$sqlText = (string)file_get_contents($schema);

/** schema.sql-এ ঘোষিত টেবিলের নাম (lowercase)। */
function schema_tables(string $sql): array
{
    $out = [];
    if (preg_match_all(
        '/CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?`?([A-Za-z0-9_]+)`?/i',
        $sql, $m
    )) {
        foreach ($m[1] as $t) {
            $out[strtolower($t)] = true;
        }
    }
    return $out;
}

// ------------------------------------------------------------- কোড-স্ক্যান
/**
 * PHP ফাইলে ব্যবহৃত টেবিল-নাম (FROM / JOIN / INSERT INTO / UPDATE / DELETE FROM)।
 *
 * ইচ্ছাকৃতভাবে সংকীর্ণ: শুধু `FROM <name>` ও `JOIN <name>` ধরা হয়, আর তার
 * পরের টোকেন `(` বা `,` বা সংরক্ষিত কীওয়ার্ড হলে বাদ পড়ে। নইলে
 * `FROM td` (HTML), `FROM dual`, `FROM (SELECT …)` এসব ভুয়া মিল ঢুকে যেত।
 */
function code_tables(string $file): array
{
    $txt = (string)file_get_contents($file);

    // ১. কমেন্ট/HTML বাদ — নইলে "FROM English name" জাতীয় ইংরেজি বাক্য
    //    আর `<!-- … -->` টেবিল-নাম হিসেবে ধরা পড়ে।
    $txt = preg_replace(['~/\*.*?\*/~s', '~<!--.*?-->~s', '~(^|\s)//[^\n]*~'], ' ', $txt) ?? $txt;

    // ২. সব PHP-ভেরিয়েবল বাদ। `$join GROUP BY` জাতীয় SQL-স্ক্র্যাপিং হলে
    //    `FROM $join` সরালে `FROM GROUP` মিলে যেত — তাই আগেই সব `$var`-কে
    //    অ-শনাক্তকারী প্রতীকে বদলে দেওয়া হয়।
    $txt = preg_replace('/\$[A-Za-z_][A-Za-z0-9_]*/', '__V__', $txt) ?? $txt;

    // ৩. শুধু `FROM/JOIN <শনাক্তকারী>`; পরে অবশ্যই ক্লজ-সীমান্ত থাকতে হবে।
    $pat = '/\b(?:FROM|JOIN)\s+`([A-Za-z_][A-Za-z0-9_]*)`'
        . '|\b(?:FROM|JOIN)\s+([A-Za-z_][A-Za-z0-9_]*)\s*(?=[\s,;)]|$)/i';
    $out = [];
    if (preg_match_all($pat, $txt, $m, PREG_SET_ORDER)) {
        foreach ($m as $hit) {
            $t = strtolower(trim(($hit[1] ?? '') !== '' ? $hit[1] : ($hit[2] ?? '')));
            if ($t !== '') $out[$t] = true;
        }
    }
    return $out;
}

/** স্ক্যান-বহির্ভূত (SQL-কীওয়ার্ড যেগুলো regex ধরে ফেলে)। */
const NOT_TABLES = [
    'select', 'dual', 'if', 'not', 'exists', 'table', 'temporary', 'view',
    'the', 'this', 'that', 'set', 'values', 'where', 'and', 'or', 'as',
    'information_schema', 'mysql', 'performance_schema', 'sys',
    // SQL-ক্লজ: `GROUP BY` → regex "GROUP" ধরে ফেলে
    'group', 'order', 'by', 'limit', 'having', 'union', 'update', 'delete',
];

$declared = schema_tables($sqlText);

$dirs = ['api', 'admin'];
$used = [];   // table => [files...]
foreach ($dirs as $dir) {
    $it = new RecursiveIteratorIterator(
        new RecursiveDirectoryIterator($root . '/' . $dir, FilesystemIterator::SKIP_DOTS)
    );
    foreach ($it as $f) {
        if (!$f->isFile() || strtolower($f->getExtension()) !== 'php') {
            continue;
        }
        foreach (array_keys(code_tables($f->getPathname())) as $t) {
            if (isset(NOT_TABLES[$t])) continue;
            $used[$t][] = str_replace('\\', '/', substr($f->getPathname(), strlen($root) + 1));
        }
    }
}

ksort($used);

// ইচ্ছাকৃত ব্যতিক্রম — কোডে ব্যবহৃত কিন্তু schema.sql-এ ইচ্ছাকৃতভাবে নেই।
// প্রতিটির কারণ এখানেই লিখিত থাকতে হবে, নইলে গেট চিরকাল লাল থাকবে।
const ALLOWED_ABSENT = [
    // মাল্টি-মাদ্রাসা কাজের অংশ; `admin/_invite_lib.php` information_schema
    // দিয়ে টেবিল-exists যাচাই করে, টেবিল না থাকলেও ঠিকঠাক চলে।
    'app_meta' => 'multi-madrasa (table-exists guard in _invite_lib.php)',
];

$missing = [];
$ok = 0;
foreach ($used as $t => $files) {
    if (isset($declared[$t]) || isset(ALLOWED_ABSENT[$t])) {
        $ok++;
    } else {
        $missing[$t] = $files;
    }
}

// ---------------------------------------------------------------- রিপোর্ট
$line = str_repeat('-', 72);
echo "SCHEMA_PARITY_CHECK\n$line\n";
printf("schema.sql-এ ঘোষিত টেবিল : %d\n", count($declared));
printf("কোডে ব্যবহৃত টেবিল       : %d\n", count($used));
printf("মিলেছে                    : %d\n", $ok);
printf("schema.sql-এ নেই          : %d\n", count($missing));
echo "$line\n";

if ($missing === []) {
    echo "PASS — কোডের সব টেবিল schema.sql-এ আছে।\n";
    exit(0);
}

echo "FAIL — নিচের টেবিল কোডে ব্যবহৃত কিন্তু schema.sql-এ CREATE TABLE নেই:\n";
foreach ($missing as $t => $files) {
    printf("  ✗ %-28s (%d ফাইলে)  যেমন: %s\n",
        $t, count($files), $files[0]);
}
echo "$line\n";
echo "সমাধান: schema.sql-এ টেবিলগুলোর CREATE TABLE IF NOT EXISTS যোগ করুন,\n";
echo "       নইলে ফ্রেশ ইনস্টল/রিস্টোরে সংশ্লিষ্ট ফিচার চুপচাপ ভাঙবে।\n";
exit(1);
