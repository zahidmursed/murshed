<?php
/**
 * tool/drop-legacy-group-tables.php — বাতিল নকশার খালি টেবিল দুটো মোচা
 * (`group_calls`, `group_call_participants`)
 *
 * প্রসঙ্গ: P৯-এর প্রথম নকশায় (PLAN-MESSAGING-CALL.md §১৮/১৯) গ্রুপ কলের জন্য
 * আলাদা `group_calls` রুম-টেবিল ধরা হয়েছিল এবং সেগুলো লাইভ DB-তে তৈরিও হয়েছিল
 * (২০২৬-১১-০৩ ~১৫:৪৬)। বাস্তবায়ন হয়েছে অন্য মডেলে — একটি `call_sessions` সারি +
 * `call_participants` (`server/schema.sql` §১৮-ক, গেট T-৩৫)। ফলে এই দুটো টেবিল
 * **খালি ও কোডে অব্যবহৃত** হয়ে আছে (grep-প্রমাণ: শুধু পুরোনো নকশা-ডক উদ্ধৃত করে)।
 * খালি-থাকাটাই বিপদ: পরে কেউ মনে করতে পারে গ্রুপ-কল এখানেই লেখে।
 *
 * নিরাপত্তা-নিয়ম (আপনার স্থায়ী নির্দেশ: DB-লেখা = ড্রাই-রান + যাচাই + ব্যাকআপ):
 *   ১) ডিফল্ট **--dry-run**: কিছুই লেখে না, শুধু যাচাই ছাপে
 *   ২) `--apply` চালালেও আগে শর্ত দেখে — টেবিল আছে? সারি ০? প্রতি-স্থাপন `call_participants`
 *      আছে? অন্য টেবিল থেকে FK আসে? — একটাও না মিললে DROP করে না
 *   ৩) DROP-এর আগে `SHOW CREATE TABLE` → `_db_backup/legacy-group-DDL-<সময়>.sql`
 *      (কোনো ডেটা নেই, তাই DDL-ই যথেষ্ট; ফেরা লাগলে এই ফাইল থেকেই হবে)
 *   ৪) ইডেম্পোটেন্ট: দ্বিতীয়বার চালালে "টেবিল নেই — করার কিছু নাই"
 *
 * ব্যবহার:
 *   php tool/drop-legacy-group-tables.php            # শুধু দেখবে
 *   php tool/drop-legacy-group-tables.php --apply    # শর্ত পূরণ হলে মোছবে
 */

$apply = in_array('--apply', $argv, true);
$mode  = $apply ? 'apply' : 'dry-run';

require __DIR__ . '/../server/api/config.php';   // DB_* ধ্রুবক + db()
$m = db();
$m->set_charset('utf8mb4');

$LEGACY = ['group_calls', 'group_call_participants'];
$REPLACER = 'call_participants';

$one = function (string $sql) use ($m): int {
    $r = $m->query($sql);
    if ($r === false) { return -1; }
    $row = $r->fetch_row();
    return $row === null ? 0 : (int)$row[0];
};

$exists = function (string $t) use ($m): bool {
    $st = $m->prepare("SELECT COUNT(*) FROM information_schema.TABLES
                        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ?");
    $st->bind_param('s', $t);
    $st->execute();
    $c = (int)$st->get_result()->fetch_row()[0];
    $st->close();
    return $c === 1;
};

echo "মোড: $mode\n";
echo "  প্রতি-স্থাপন টেবিল `$REPLACER` : " . ($exists($REPLACER) ? 'আছে ✅ (mesh স্কিমা সক্রিয়)' : 'নেই ❌') . "\n\n";

$plan = [];         // [table => [exists, rows, refs]]
$blockers = [];
if (!$exists($REPLACER)) {
    $blockers[] = "`$REPLACER` নেই — mesh স্কিমা বসানোর (tool/mesh-migrate.php --apply) আগে পুরোনো টেবিল মোচা ঠিক নয়";
}

foreach ($LEGACY as $t) {
    $ex = $exists($t);
    $rows = $ex ? $one('SELECT COUNT(*) FROM `' . $t . '`') : 0;
    $refs = $ex ? $one("SELECT COUNT(*) FROM information_schema.KEY_COLUMN_USAGE
                        WHERE TABLE_SCHEMA = DATABASE()
                          AND REFERENCED_TABLE_NAME = '$t'") : 0;
    $plan[$t] = [$ex, $rows, $refs];
    printf("  %-26s : %s | সারি=%d | বহিঃ FK=%d\n", $t,
        $ex ? 'আছে' : 'নেই (সম্ভবত আগেই মোছা হয়েছে)', $rows, $refs);
    if ($ex && $rows !== 0) {
        $blockers[] = "$t-এ $rows সারি — শুধু খালি টেবিল মোছা হবে";
    }
    if ($ex && $refs !== 0) {
        $blockers[] = "$t-তে $refs টি বহিঃ FK — অন্য টেবিল নির্ভর করে, মোচা যাবে না";
    }
}

$todo = [];
foreach ($plan as $t => $p) {
    if ($p[0]) { $todo[] = $t; }
}
if (!$todo) {
    echo "\nকরণীয় কিছু নাই — দুটো টেবিলই নেই। MESH_LEGACY_ALREADY_CLEAN\n";
    exit(0);
}

if (!$blockers) {
    echo "\nশর্ত: সব খালি, বহিঃ FK নেই, প্রতি-স্থাপন আছে → মোচা যাবে ("
       . implode(', ', $todo) . ")\n";
} else {
    echo "\nথাামলাম:\n";
    foreach ($blockers as $b) { echo "  * $b\n"; }
    echo "\nকোনো লেখা হয়নি। MESH_LEGACY_BLOCKED\n";
    exit(2);
}

if (!$apply) {
    echo "\nডিফল্ট মোড — কোনো লেখা হয়নি। মোছার জন্য:\n";
    echo "  php tool/drop-legacy-group-tables.php --apply\n";
    echo "(DROP আগে DDL ব্যাকআপ `_db_backup/legacy-group-DDL-<সময়>.sql`-এ লেখা হবে)\n";
    exit(0);
}

// ---- ব্যাকআপ (DDL) — সারি ০ বলে ডেটা-ডাম্প দরকার নেই; রিক্রিয়েট-স্টেটমেন্টই যথেষ্ট
$bkDir = __DIR__ . '/../_db_backup';
if (!is_dir($bkDir)) { @mkdir($bkDir, 0775, true); }
$bkFile = $bkDir . '/legacy-group-DDL-' . date('Ymd-His') . '.sql';
$fp = fopen($bkFile, 'w');
if ($fp === false) {
    echo "\nব্যাকআপ ফাইল খোলা যায়নি ($bkFile) — কিছু মোছা হলো না।\nMESH_LEGACY_BLOCKED\n";
    exit(3);
}
fwrite($fp, "-- বাতিল গ্রুপ-কল টেবিলের DDL (রিক্রিয়েটের জন্য)\n");
fwrite($fp, "-- তারিখ: " . date('c') . " ; ডেটা-সারি ছিল ০, তাই শুধু টেবিল-গঠন\n\n");
foreach ($todo as $t) {
    $r = $m->query('SHOW CREATE TABLE `' . $t . '`');
    if ($r === false) { continue; }
    $row = $r->fetch_row();
    fwrite($fp, ($row[1] ?? '') . ";\n\n");
}
fclose($fp);
echo "  DDL ব্যাকআপ: $bkFile (" . number_format(filesize($bkFile)) . " বাইট)\n";

$dropped = [];
foreach ($todo as $t) {
    // দ্বিতীয়-বার সার্টিফিকেশন: ফাইল-খোলার মাঝে কেউ সারি ঢোকালে না-মিললে থামো
    if ($one('SELECT COUNT(*) FROM `' . $t . '`') !== 0) {
        echo "  $t: এখন সারি আছে — মোচা হলো না\n";
        continue;
    }
    if ($m->query('DROP TABLE `' . $t . '`') === false) {
        echo "  $t DROP ব্যর্থ: " . $m->error . "\n";
        continue;
    }
    $dropped[] = $t;
    echo "  $t মোছা হলো\n";
}

// ---- যাচাই
$left = 0;
foreach ($LEGACY as $t) {
    if ($exists($t)) { $left++; }
}
$replacerNow = $one("SELECT COUNT(*) FROM `$REPLACER`");
echo "\nযাচাই: পুরোনো টেবিল বাকি=$left (প্রত্যাশিত ০), `$REPLACER` সারি=$replacerNow"
   . ", `call_sessions` সারি=" . $one('SELECT COUNT(*) FROM call_sessions') . "\n";
if ($left === 0 && $exists($REPLACER)) {
    echo "MESH_LEGACY_DROPPED_OK\n";
    exit(0);
}
echo "MESH_LEGACY_PARTIAL — হাতে দেখুন (রোলব্যাক: mysql -u root " . DB_NAME . " < " . $bkFile . ")\n";
exit(4);
