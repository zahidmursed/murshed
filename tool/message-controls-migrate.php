<?php
/**
 * tool/message-controls-migrate.php — বার্তা-কন্ট্রোল (এডিট/রি-কল) স্কিমা মাইগ্রেশন।
 *
 * কী বসায়:
 *   ১) `messages.edited_at` / `messages.deleted_at` — **আগে থেকেই আছে**
 *      (`schema.sql:445-446`); এখানে শুধু যাচাই, না-থাকলে ADD COLUMN (Idempotent)।
 *   ২) নতুন টেবিল `message_events` — এডিট/রি-কলের **নোটিফিকেশন-আউটবক্স**।
 *
 * কেন আউটবক্স দরকার: পুল-ডেলিভারি কার্সর-ভিত্তিক (`messages_pull.php`: `seq > since`),
 * আর টেইল-কার্সর `messages.id` ধরে। একটি UPDATE (এডিট/মোছা) নতুন id বা বড় seq
 * তৈরি করে না → ওপাশের ফোন/ট্যাব পরিবর্তনটা **পরবর্তী পূর্ণ-সিঙ্ক না-হওয়া পর্যন্ত
 * জানতেই পারত না**। তাই আলাদাএকমুখী-ক্রমের ইভেন্ট-সারি (`id AUTO_INCREMENT`), যার
 * দ্বিতীয় কার্সর টেইল ও পুল দুই-ই বহন করে। **নীতি অপরিবর্তিত:** ইভেন্টে কনটেন্ট
 * নেই — শুধু কোন conv-এর কোন seq বদলেছে (`realtime_tail.php`-র মতোই)।
 *
 * ডিফল্ট **ড্রাই-রান**; `--apply` না দিলে কোনো লেখা হয় না। `--apply`-এর আগে
 * প্রাসঙ্গিক টেবিলের DDL ব্যাকআপ লেখা হয় (`_db_backup/`)।
 *
 *   php tool/message-controls-migrate.php            # যা হবে তাই দেখায়
 *   php tool/message-controls-migrate.php --apply     # প্রয়োগ (ব্যাকআপসহ)
 *   php tool/message-controls-migrate.php --verify    # প্রয়োগ-পরবর্তী নিশ্চিতকরণ
 */
declare(strict_types=1);
require_once __DIR__ . '/../server/api/config.php';

$apply  = in_array('--apply', $argv, true);
$verify = in_array('--verify', $argv, true);
$m = db();

function has_col(mysqli $m, string $table, string $col): bool
{
    // `SHOW COLUMNS ... LIKE ?` MariaDB-তে প্লেসহোল্ডার চায় না — নাম এখানে
    // কোড-স্থির (ইউজার-ইনপুট নয়), তাই এস্কেপ করে লিটারালই দিই।
    $rs = $m->query('SHOW COLUMNS FROM `' . $table . '` LIKE \''
        . $m->real_escape_string($col) . '\'');
    return $rs && $rs->num_rows > 0;
}
function has_table(mysqli $m, string $t): bool
{
    $rs = $m->query('SHOW TABLES LIKE \'' . $m->real_escape_string($t) . '\'');
    return $rs && $rs->num_rows > 0;
}

$wantTable = 'message_events';
$wantHides = 'message_hides';
$wantSigs  = 'call_signals';
$cols = ['messages' => ['edited_at', 'deleted_at']];

echo "লাইভ DB: " . $m->query('SELECT DATABASE() d')->fetch_assoc()['d'] . "\n";

$needAdd = [];
foreach ($cols as $table => $list) {
    foreach ($list as $col) {
        $ok = has_col($m, $table, $col);
        echo str_pad($table . '.' . $col, 28) . ($ok ? 'আছে' : 'নেই — ADD COLUMN দরকার') . "\n";
        if (!$ok) { $needAdd[] = [$table, $col]; }
    }
}
$needTable = !has_table($m, $wantTable);
echo str_pad($wantTable, 28) . ($needTable ? 'নেই — CREATE TABLE দরকার' : 'আছে') . "\n";
$needHides = !has_table($m, $wantHides);
echo str_pad($wantHides, 28) . ($needHides ? 'নেই — CREATE TABLE দরকার' : 'আছে') . "\n";
$needSigs = !has_table($m, $wantSigs);
echo str_pad($wantSigs, 28) . ($needSigs ? 'নেই — CREATE TABLE দরকার' : 'আছে') . "\n";

if ($verify) {
    $okCols = true;
    foreach ($cols as $table => $list) {
        foreach ($list as $col) { if (!has_col($m, $table, $col)) { $okCols = false; } }
    }
    $hasIdx = false;
    if (has_table($m, $wantTable)) {
        $rs = $m->query("SHOW INDEX FROM `$wantTable`");
        foreach ($rs as $i) { if ($i['Key_name'] === 'idx_evt_conv_seq') { $hasIdx = true; } }
    }
    $rows = has_table($m, $wantTable)
        ? (int)$m->query("SELECT COUNT(*) c FROM `$wantTable`")->fetch_assoc()['c'] : -1;
    $hidesOk = has_table($m, $wantHides) && has_table($m, $wantSigs);
    echo "\nVERIFY columns=" . var_export($okCols, true)
        . " table=" . var_export(has_table($m, $wantTable), true)
        . " hides_table=" . var_export(has_table($m, $wantHides), true)
        . " signals_table=" . var_export(has_table($m, $wantSigs), true)
        . " idx_evt_conv_seq=" . var_export($hasIdx, true)
        . " rows=" . $rows . "\n";
    $allOk = $okCols && has_table($m, $wantTable) && $hasIdx
           && has_table($m, $wantHides) && has_table($m, $wantSigs);
    echo ($allOk ? "MESSAGE_CONTROLS_SCHEMA_OK\n" : "MESSAGE_CONTROLS_SCHEMA_INCOMPLETE\n");
    exit($allOk ? 0 : 1);
}

if (!$needTable && !$needHides && !$needSigs && !$needAdd) {
    echo "\nকিছুই বদলানোর দরকার নেই — স্কিমা প্রস্তুত।\n";
    exit(0);
}
if (!$apply) {
    echo "\nড্রাই-রান: কিছু লেখা হয়নি। প্রয়োগ: php tool/message-controls-migrate.php --apply\n";
    exit(0);
}

/* ব্যাকআপ: প্রয়োগ-আগে DDL (সারি না, কাঠামো) — রোলব্যাক-হ্যান্ডের জন্য। */
if (!is_dir(__DIR__ . '/../_db_backup')) { @mkdir(__DIR__ . '/../_db_backup', 0775, true); }
$stamp = date('Ymd-His');
$ddl = "-- message-controls DDL backup " . date('c') . "\n";
foreach (['messages', $wantTable] as $t) {
    if (!has_table($m, $t)) { continue; }
    $row = $m->query("SHOW CREATE TABLE `$t`")->fetch_assoc();
    $ddl .= (string)($row['Create Table'] ?? '') . ";\n\n";
}
$bf = __DIR__ . "/../_db_backup/message-controls-DDL-$stamp.sql";
if (file_put_contents($bf, $ddl) === false) {
    echo "ব্যাকআপ লেখা যায়নি: $bf — থামলাম\n"; exit(1);
}
echo "\nব্যাকআপ (DDL): $bf (" . strlen($ddl) . " বাইট)\n";

foreach ($needAdd as [$table, $col]) {
    $m->query("ALTER TABLE `$table` ADD COLUMN `$col` DATETIME NULL");
    echo "ADD COLUMN $table.$col — " . ($m->error ? 'ফেল: ' . $m->error : 'ঠিক') . "\n";
}

$m->query(
    "CREATE TABLE IF NOT EXISTS `$wantTable` (
       id             BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
       conversation_id CHAR(36) NOT NULL,
       message_seq    BIGINT NOT NULL,
       message_client CHAR(36) NULL,
       type           ENUM('edited','deleted') NOT NULL,
       actor_user_id  CHAR(36) NOT NULL,
       created_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
       KEY idx_evt_conv_seq (conversation_id, message_seq),
       KEY idx_evt_author (actor_user_id),
       CONSTRAINT fk_evt_conv FOREIGN KEY (conversation_id)
         REFERENCES conversations(id) ON DELETE CASCADE,
       CONSTRAINT fk_evt_actor FOREIGN KEY (actor_user_id)
         REFERENCES users(id) ON DELETE CASCADE
     ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci");
    // ⚠️ `COLLATE` ইচ্ছাই দেওয়া: টেবিল-ডিফল্ট (utf8mb4_general_ci) দিলে FK-তে
    // errno 150 ("constraint is incorrectly formed") ওঠে, কারণ
    // `conversations.id`/`users.id` — দুটোই **utf8mb4_unicode_ci**। মাপা: প্রোব-টেবিলে
    // collate দিয়েলে fk_conv+fk_actor দুটোই OK।
echo "CREATE TABLE $wantTable — " . ($m->error ? 'ফেল: ' . $m->error : 'ঠিক') . "\n";

// `message_hides` — **"শুধু আমার ফোনে লুকানো"** প্রতি-বার্তা-প্রতি-ব্যবহারকারী।
// ⚠️ পুরোনো প্রথম-খসরা `conversation_members.visible_from_seq` এগিয়ে দিয়েছিল,
// যা সেই সদস্যের **সব পুরোনো** বার্তা লুকিয়ে দিত (একটি বার্তা লুকাতে গিয়ে পুরো
// ইতিহাস মুছে যাওয়া) — তাই প্রতি-সারি হাইড টেবিলই সঠিক মডেল।
$m->query(
    "CREATE TABLE IF NOT EXISTS `$wantHides` (
       message_id  BIGINT NOT NULL,
       user_id     CHAR(36) NOT NULL,
       created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
       PRIMARY KEY (message_id, user_id),
       KEY idx_hides_user (user_id),
       CONSTRAINT fk_hides_msg FOREIGN KEY (message_id)
         REFERENCES messages(id) ON DELETE CASCADE,
       CONSTRAINT fk_hides_user FOREIGN KEY (user_id)
         REFERENCES users(id) ON DELETE CASCADE
     ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci");
echo "CREATE TABLE $wantHides — " . ($m->error ? 'ফেল: ' . $m->error : 'ঠিক') . "\n";

// `call_signals` — **সার্ভার-পাঠানো কল-সিগন্যালের আউটবক্স** (অ্যাডমিনের
// «জোর করে শেষ»)। আর্কিটেকচার নীতি: PHP একমাত্র লেখক, Node শুধু টেইল করে
// (`realtime_tail.php`), ফোন/ব্রাউজার নিজেদের `signal` হ্যান্ডলারেই ভাঙে —
// তাই অ্যাডমিনের বোতাম আসলেই দুই ফোনের স্ক্রিন বন্ধ করে, শুধু ডেটা বদলায় না।
$m->query(
    "CREATE TABLE IF NOT EXISTS `$wantSigs` (
       id              BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
       call_id         CHAR(36) NOT NULL,
       conversation_id CHAR(36) NOT NULL,
       to_user_id      CHAR(36) NOT NULL,
       event           VARCHAR(16) NOT NULL,
       actor_user_id   CHAR(36) NOT NULL,
       created_at      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
       KEY idx_sig_to (to_user_id, id),
       KEY idx_sig_conv (conversation_id),
       CONSTRAINT fk_sig_conv FOREIGN KEY (conversation_id)
         REFERENCES conversations(id) ON DELETE CASCADE,
       CONSTRAINT fk_sig_to FOREIGN KEY (to_user_id)
         REFERENCES users(id) ON DELETE CASCADE,
       CONSTRAINT fk_sig_actor FOREIGN KEY (actor_user_id)
         REFERENCES users(id) ON DELETE CASCADE
     ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci");
echo "CREATE TABLE $wantSigs — " . ($m->error ? 'ফেল: ' . $m->error : 'ঠিক') . "\n";

echo "\nসম্পন্ন। যাচাই: php tool/message-controls-migrate.php --verify\n";
exit($m->error ? 1 : 0);
