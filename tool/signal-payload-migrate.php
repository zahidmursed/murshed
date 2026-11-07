<?php
/**
 * tool/signal-payload-migrate.php — `call_signals`-এ `payload` কলাম (টাস্ক #৮৭)।
 *
 * **কেন দরকার:** অ্যাডমিনের «জোর করে শেষ» ছাড়া বাকি সব কল-সিগন্যাল
 * (`ring`/`offer`/`answer`/`ice`/`accept`/`hangup`/`cancel`) আজও **শুধু
 * WebSocket**- দিয়ে যায়। যার ws ভাঙা (Doze-জমা, নেট ছেঁড়া, রি-কানেক্টের
 * মাঝের জানালা) সে বার্তা-পুলিংয়ে থাকে, কিন্তু `MessageSource.send()` সেই
 * অবস্থায় ফাঁকা — মানে তার ডাক/SDP/ICE **device-এর ভেতরেই নষ্ট হয়** (মাপা
 * ০৭/Nov: 192.168.100.242 প্রতি ৪ সে. `messages_pull.php` + প্রতি ৫ সে.
 * `call_signals_pull.php` টানছে, অথচ node-লগে তার `AUTH_OK` নেই; ৫টি ডাকই
 * `missed/ring_timeout`)। HTTP-পথ বানাতে আউটবক্স-সারিতে **পেলোড** লাগবে,
 * কারণ `offer`/`answer`/`ice` বার্তা শুধু ইভেন্ট-নামে প্রকাশ্য না।
 *
 * **কী বসায়:** `call_signals.payload MEDIUMTEXT NULL` — JSON (অ্যাপের ws-ফ্রেমের
 * `payload`-এর হুবহু এক আকৃতি: `{"sdp":…,"type":…}` / `{"candidate":…}`)।
 * পুরোনো সারি (অ্যাডমিনের force-end) NULL-ই থাকে → টেইল/পুল দুই-ই NULL দেখলে
 * আগের আচরণই রাখে, তাই মাইগ্রেশন-ক্রমে কোনো ঝুঁকি নেই।
 *
 * ডিফল্ট **ড্রাই-রান**; `--apply` না দিলে কিছু লেখে না। `--apply`-এর আগে
 * `SHOW CREATE TABLE` → `_db_backup/call_signals-DDL-*.sql`। ইডেম্পোটেন্ট:
 * কলাম থাকলে কিছুই করে না, `--verify` শুধু নিশ্চিত করে।
 *
 *   php tool/signal-payload-migrate.php            # যা হবে তাই দেখায়
 *   php tool/signal-payload-migrate.php --apply    # ব্যাকআপসহ প্রয়োগ
 *   php tool/signal-payload-migrate.php --verify   # প্রয়োগ-পরবর্তী নিশ্চিতকরণ
 */
declare(strict_types=1);
require_once __DIR__ . '/../server/api/config.php';

$apply  = in_array('--apply', $argv, true);
$verify = in_array('--verify', $argv, true);
$m = db();

function has_col(mysqli $m, string $table, string $col): bool
{
    // নাম কোড-স্থির (ইউজার-ইনপুট নয়); MariaDB `SHOW COLUMNS LIKE ?` প্লেসহোল্ডার
    // সাপোর্ট করে না, তাই এস্কেপ-করা লিটারালই।
    $rs = $m->query('SHOW COLUMNS FROM `' . $table . '` LIKE \''
        . $m->real_escape_string($col) . '\'');
    return $rs && $rs->num_rows > 0;
}

echo "লাইভ DB: " . $m->query('SELECT DATABASE() d')->fetch_assoc()['d'] . "\n";

$present = has_col($m, 'call_signals', 'payload');
$kind = $m->query("SELECT DATA_TYPE t, IS_NULLABLE n FROM information_schema.columns
                    WHERE table_schema = DATABASE()
                      AND table_name = 'call_signals' AND column_name = 'payload'");
$row = $kind ? $kind->fetch_assoc() : null;
echo "call_signals.payload : " . ($present
        ? ('আছে (' . $row['t'] . ', nullable=' . $row['n'] . ')')
        : 'নেই — MEDIUMTEXT NULL দরকার') . "\n";

// ইনডেক্স আগে থেকেই আছে কি না দেখানো (পুল/টেইল দুটোই `to_user_id, id` ধরে চলে)
$idx = $m->query("SELECT INDEX_NAME nm, GROUP_CONCAT(COLUMN_NAME ORDER BY SEQ_IN_INDEX) cols
                   FROM information_schema.statistics
                  WHERE table_schema = DATABASE() AND table_name = 'call_signals'
                  GROUP BY INDEX_NAME");
while ($i = $idx ? $idx->fetch_assoc() : null) {
    echo "  index " . $i['nm'] . " = (" . $i['cols'] . ")\n";
}

if ($verify) {
    if (!$present) {
        fwrite(STDERR, "SIGNAL_PAYLOAD_SCHEMA_MISSING — কলাম নেই, --apply চালান\n");
        exit(1);
    }
    if ($row['t'] !== 'mediumtext' || $row['n'] !== 'YES') {
        fwrite(STDERR, "SIGNAL_PAYLOAD_SCHEMA_UNEXPECTED — " . $row['t']
            . " nullable=" . $row['n'] . "\n");
        exit(1);
    }
    echo "SIGNAL_PAYLOAD_SCHEMA_OK (মিগ্রেশন-ক্রমে পুরোনো সারি অক্ষত: "
        . (int)$m->query('SELECT COUNT(*) c FROM call_signals')->fetch_assoc()['c']
        . " সারি)\n";
    exit(0);
}

if (!$apply) {
    echo ($present
        ? "DRY_RUN: কিছু করার নেই (কলাম ইতিমধ্যে আছে) — প্রয়োগ বাদ\n"
        : "DRY_RUN: হবে →  ALTER TABLE call_signals ADD COLUMN payload MEDIUMTEXT NULL\n"
          . "         (প্রথমে SHOW CREATE TABLE → _db_backup/call_signals-DDL-<সময়-ছাপ>.sql)\n");
    echo "প্রয়োগ: php tool/signal-payload-migrate.php --apply\n";
    exit(0);
}

if ($present) {
    echo "আগেই আছে — কিছু করা হলো না (idempotent)\n";
    exit(0);
}

$dir = __DIR__ . '/../_db_backup';
if (!is_dir($dir)) { mkdir($dir, 0775, true); }
$ddl = $m->query('SHOW CREATE TABLE call_signals')->fetch_assoc()['Create Table'];
$file = $dir . '/call_signals-DDL-' . date('Ymd-His') . '.sql';
file_put_contents($file, $ddl . ";\n");
echo "ব্যাকআপ DDL: " . $file . " (" . strlen($ddl) . " বাইট)\n";

if (!$m->query('ALTER TABLE call_signals ADD COLUMN payload MEDIUMTEXT NULL')) {
    fwrite(STDERR, "ALTER ব্যর্থ: " . $m->error . "\n");
    exit(1);
}
echo "প্রয়োগ হলো: call_signals.payload MEDIUMTEXT NULL\n";
echo "যাচাই: php tool/signal-payload-migrate.php --verify\n";
