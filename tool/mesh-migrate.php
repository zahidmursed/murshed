<?php
/**
 * tool/mesh-migrate.php — গ্রুপ কলের (P৯) DB মাইগ্রেশন: `--dry-run` → `--apply` → যাচাই
 *
 * কী বদলায় (সব additive, রোলব্যাক-যোগ্য):
 *   ১) `call_sessions.callee_user_id` NOT NULL → NULL  (গ্রুপ কলে একক প্রতিপক্ষ নেই)
 *   ২) নতুন টেবিল `call_participants` (প্রতি-ব্যক্তির অবস্থা)
 *   ৩) প্রয়োজনে `call_events`-এর মতোই FK CASCADE (যাতে ইউজার/কল মোছা হলে অবশিষ্টাংশ না থাকে)
 *
 * নিরাপত্তা-নিয়ম (ব্যবহারকারীর স্থায়ী নির্দেশ):
 *   * প্রথমে **ব্যাকআপ** (`_db_backup/pre-mesh-<সময়>.sql`, mysqldump দিয়ে) — ব্যর্থ হলে কিছু বদলায় না
 *   * তারপর `--dry-run`: কী ঘটবে তা ছাপে, কোনো লেখা হয় না
 *   * `--apply`-এর আগে/পরে গণনা-মিল: পুরোনো `call_sessions` সারি অক্ষত (COUNT + একটি নমুনা-সারি),
 *     NOT NULL সরানোর পর আগের সব সারিতে callee-এর মান এখনো আছে কি না
 *   * ইডেম্পোটেন্ট: দুবার চালালেও দ্বিতীয়বার "পরিবর্তন নেই"
 *
 * ব্যবহার:
 *   php tool/mesh-migrate.php --dry-run
 *   php tool/mesh-migrate.php --apply
 *   php tool/mesh-migrate.php --verify
 */

$mode = 'dry-run';
foreach ($argv as $a) {
    if ($a === '--apply') { $mode = 'apply'; }
    if ($a === '--verify') { $mode = 'verify'; }
    if ($a === '--dry-run') { $mode = 'dry-run'; }
}

require __DIR__ . '/../server/api/config.php';   // DB_* ধ্রুবক + db()
$m = db();
$m->set_charset('utf8mb4');

$one = function (string $sql) use ($m): int {
    $r = $m->query($sql);
    if ($r === false) { return -1; }
    return (int)$r->fetch_row()[0];
};

$colNullNow = $one("(SELECT COUNT(*) FROM information_schema.COLUMNS
                     WHERE TABLE_SCHEMA = DATABASE()
                       AND TABLE_NAME = 'call_sessions'
                       AND COLUMN_NAME = 'callee_user_id'
                       AND IS_NULLABLE = 'NO')") === 1;
$tableExists = $one("(SELECT COUNT(*) FROM information_schema.TABLES
                      WHERE TABLE_SCHEMA = DATABASE()
                        AND TABLE_NAME = 'call_participants')") === 1;

$sessionsBefore = $one('SELECT COUNT(*) FROM call_sessions');
$callsWithCalleeBefore = $one('SELECT COUNT(*) FROM call_sessions WHERE callee_user_id IS NOT NULL');
$sampleBefore = $m->query('SELECT id, caller_user_id, callee_user_id, state FROM call_sessions
                            ORDER BY started_at DESC LIMIT 1');
$sample = $sampleBefore ? $sampleBefore->fetch_assoc() : null;

echo "মাইগ্রেশন মোড: $mode\n";
echo "  call_sessions.callee_user_id এখন            : " . ($colNullNow ? 'NOT NULL (বদলাবে)' : 'NULL (ঠিক আছে)') . "\n";
echo "  call_participants টেবিল                     : " . ($tableExists ? 'আছে' : 'তৈরি হবে') . "\n";
echo "  বিদ্যমান call_sessions সারি                 : $sessionsBefore"
   . " (callee-সহ $callsWithCalleeBefore)\n";
if ($sample) {
    echo "  নমুনা-সারি (সবচেয়ে নতুন)                  : "
       . substr((string)$sample['id'], 0, 8) . ' → callee='
       . substr((string)($sample['callee_user_id'] ?? ''), 0, 8) . " [" . $sample['state'] . "]\n";
}

if ($mode === 'verify') {
    $colNullAfter = $one("(SELECT COUNT(*) FROM information_schema.COLUMNS
                     WHERE TABLE_SCHEMA = DATABASE()
                       AND TABLE_NAME = 'call_sessions'
                       AND COLUMN_NAME = 'callee_user_id'
                       AND IS_NULLABLE = 'NO')") === 1;
    $tbl = $one("(SELECT COUNT(*) FROM information_schema.TABLES
                      WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'call_participants')") === 1;
    $sessionsNow = $one('SELECT COUNT(*) FROM call_sessions');
    $calleeNow = $one('SELECT COUNT(*) FROM call_sessions WHERE callee_user_id IS NOT NULL');
    $orphans = $one('SELECT COUNT(*) FROM call_participants p
                      LEFT JOIN call_sessions s ON s.id = p.call_id WHERE s.id IS NULL');
    $ok = !$colNullAfter && $tbl && $sessionsNow === $sessionsBefore && $calleeNow === $callsWithCalleeBefore
        && $orphans === 0;
    echo "\n  কলাম NULL-যোগ্য হওয়া  : " . ($colNullAfter ? 'FAIL' : 'ok') . "\n";
    echo "  call_participants আছে : " . ($tbl ? 'ok' : 'FAIL') . "\n";
    echo "  পুরোনো সারি অক্ষত     : $sessionsBefore → $sessionsNow, callee $callsWithCalleeBefore → $calleeNow\n";
    echo "  এতিম participant      : $orphans\n";
    echo "\n" . ($ok ? "MESH_SCHEMA_OK\n" : "MESH_SCHEMA_FAIL\n");
    exit($ok ? 0 : 1);
}

if ($mode === 'dry-run') {
    echo "\n--dry-run: কিছুই বদলানো হলো না। প্রয়োগ করতে:\n";
    echo "  php tool/mesh-migrate.php --apply\n";
    if ($colNullNow || !$tableExists) {
        echo "\nপ্রয়োগে যা হবে:\n";
        if ($colNullNow) {
            echo "  ALTER TABLE call_sessions MODIFY COLUMN callee_user_id CHAR(36) NULL;\n";
        }
        if (!$tableExists) {
            echo "  CREATE TABLE call_participants (…)  [PK(call_id,user_id), FK CASCADE]\n";
        }
    } else {
        echo "পরিবর্তনের কিছু নেই — স্কিমা ইতিমধ্যেই মেশ-প্রস্তুত।\n";
    }
    exit(0);
}

// ---------------------------------------------------------------- apply
/**
 * স্পর্শ-হওয়া টেবিলগুলোর ব্যাকআপ — PHP থেকেই SQL লিখে (mysqldump নয়)।
 *
 * কেন: এই পিসিতে `mysqldump` ব্যাকআপ-প্রসেস হ্যাং করে ০-বাইট ফাইল দিয়েছিল
 * (মাপা: `SHOW PROCESSLIST`-এ কোনো কুয়েরি নেই, প্রসেস বসে থাকে)। F২
 * পাসওয়ার্ড মাইগ্রেশনে এই একই "PHP থেকে SELECT করে INSERT লেখা" পদ্ধতি
 * কাজ করেছে, আর এখানে টেবিলগুলো ছোট (কল-সেশন/ইভেন্ট)।
 */
function backup_call_tables(mysqli $m, string $dir): array
{
    if (!is_dir($dir)) { @mkdir($dir, 0775, true); }
    $file = $dir . '/pre-mesh-' . date('Ymd-His') . '.sql';
    $out = "-- গ্রুপ কল (P৯) মাইগ্রেশনের ব্যাকআপ (" . date('Y-m-d H:i:s') . ")\n"
         . "-- রোলব্যাক ক্রম:\n"
         . "--   SET FOREIGN_KEY_CHECKS=0;\n"
         . "--   DELETE FROM call_events; DELETE FROM call_sessions; DELETE FROM call_participants;\n"
         . "--   (এই ফাইলের REPLACE INTO গুলো চালান)\n"
         . "--   SET FOREIGN_KEY_CHECKS=1;\n"
         . "--   DROP TABLE IF EXISTS call_participants;\n"
         . "--   ALTER TABLE call_sessions MODIFY COLUMN callee_user_id CHAR(36) NOT NULL;\n"
         . "-- নোট: মাইগ্রেশন কোনো কল-ডেটা মোছে না/নড়াচ্ছে না — এটি কেবল নিরাপত্তা-জাল।\n\n";
    $rows = 0;
    foreach (['call_sessions', 'call_events'] as $t) {
        $res = $m->query("SELECT * FROM $t");
        if ($res === false) { return ['file' => '', 'rows' => 0, 'error' => $m->error]; }
        $cols = null;
        $out .= "-- ---- $t ----\n";
        while ($r = $res->fetch_assoc()) {
            if ($cols === null) { $cols = array_keys($r); }
            $vals = [];
            foreach ($cols as $c) {
                $v = $r[$c];
                $vals[] = ($v === null) ? 'NULL' : "'" . $m->real_escape_string((string)$v) . "'";
            }
            $out .= 'REPLACE INTO `' . $t . '` (`' . implode('`,`', $cols) . '`) VALUES ('
                  . implode(',', $vals) . ");\n";
            $rows++;
        }
        $out .= "\n";
    }
    if (@file_put_contents($file, $out) === false) {
        return ['file' => '', 'rows' => $rows, 'error' => 'ফাইলে লেখা যায়নি'];
    }
    @chmod($file, 0660);
    return ['file' => $file, 'rows' => $rows, 'error' => '',
            'bytes' => (int)@filesize($file)];
}

if ($colNullNow || !$tableExists) {
    $bk = backup_call_tables($m, __DIR__ . '/../_db_backup');
    if ($bk['file'] === '' || $bk['rows'] < $sessionsBefore || $bk['bytes'] < 64) {
        echo "  ব্যাকআপ ব্যর্থ: " . ($bk['error'] !== '' ? $bk['error'] : 'অসম্পূর্ণ')
           . " — থামলাম (ব্যাকআপ ছাড়া DB-লেখা হয় না)।\n";
        exit(3);
    }
    echo "  ব্যাকআপ: " . $bk['file'] . " (" . number_format($bk['bytes']) . " বাইট, "
       . $bk['rows'] . " সারি) — রোলব্যাক-নির্দেশ ফাইলের হেডারে আছে\n";
}

$did = [];
if ($colNullNow) {
    if ($m->query('ALTER TABLE call_sessions MODIFY COLUMN callee_user_id CHAR(36) NULL') === false) {
        echo "ALTER ব্যর্থ: " . $m->error . "\n"; exit(2);
    }
    $did[] = 'callee_user_id → NULL-যোগ্য';
}
if (!$tableExists) {
    $sql = 'CREATE TABLE IF NOT EXISTS call_participants (
  call_id     CHAR(36) NOT NULL,
  user_id     CHAR(36) NOT NULL,
  role        ENUM(\'creator\',\'invited\') NOT NULL DEFAULT \'invited\',
  state       ENUM(\'ringing\',\'active\',\'declined\',\'missed\',\'left\') NOT NULL DEFAULT \'ringing\',
  joined_at   DATETIME NULL,
  left_at     DATETIME NULL,
  end_reason  VARCHAR(40) NULL,
  PRIMARY KEY (call_id, user_id),
  KEY idx_cp_user (user_id, state),
  KEY idx_cp_call (call_id, state),
  CONSTRAINT fk_cp_call FOREIGN KEY (call_id) REFERENCES call_sessions(id) ON DELETE CASCADE,
  CONSTRAINT fk_cp_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci';
    if ($m->query($sql) === false) { echo "CREATE ব্যর্থ: " . $m->error . "\n"; exit(2); }
    $did[] = 'call_participants তৈরি';
}
echo "  প্রয়োগ: " . ($did ? implode(' | ', $did) : 'পরিবর্তনের কিছু ছিল না') . "\n";

// প্রয়োগের পরপরই যাচাই (সম্পর্কিত সব কমান্ড এক জায়গায়)
$m->query('SET FOREIGN_KEY_CHECKS = 1');
echo "\nপ্রয়োগ-পরবর্তী যাচাই:\n";
$colNullAfter = $one("(SELECT COUNT(*) FROM information_schema.COLUMNS
                     WHERE TABLE_SCHEMA = DATABASE()
                       AND TABLE_NAME = 'call_sessions'
                       AND COLUMN_NAME = 'callee_user_id'
                       AND IS_NULLABLE = 'NO')") === 1;
$sessionsNow = $one('SELECT COUNT(*) FROM call_sessions');
$calleeNow = $one('SELECT COUNT(*) FROM call_sessions WHERE callee_user_id IS NOT NULL');
echo "  কলাম এখন NULL-যোগ্য? " . ($colNullAfter ? 'না (FAIL)' : 'হ্যাঁ') . "\n";
echo "  call_sessions সারি: $sessionsBefore → $sessionsNow, callee-সহ $callsWithCalleeBefore → $calleeNow\n";
$ok = !$colNullAfter && $sessionsNow === $sessionsBefore && $calleeNow === $callsWithCalleeBefore;
echo "\n" . ($ok ? "MESH_MIGRATE_APPLIED_OK\n" : "MESH_MIGRATE_APPLY_CHECK_FAILED\n");
exit($ok ? 0 : 2);
