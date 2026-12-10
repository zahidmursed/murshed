<?php
/**
 * tool/accounts-feature-check.php — হিসাব (জমা · খরচ · ব্যালেন্স) ফিচার-গেট।
 *
 * পুরোনো `tool/accounts-app-check.php` (মডিউল-অনুপস্থিতি প্রমাণ করত) স্থলাভিষিক্ত।
 * এখন হিসাব-মডিউল বর্তমান, তাই প্রমাণ করতে হবে **ফিচার কাজ করে**:
 *
 *   AC1/AC2  টোকেন ছাড়া save/pull → 401 NO_TOKEN
 *   AC3/AC4  ভুল তারিখ / rows ছাড়া save → 400 ARGS (কিছুই লেখা হয় না)
 *   AC5      দুই ছাত্রের জমা (একই ক্লাস·ফরিক) → saved=2
 *   AC6      pull → ২টি এন্ট্রি, summary.income=৮০০, **একটি রুম** (দ্বিতীয়বার
 *            নতুন খাতা ০ — ON DUPLICATE-তে পুনর্ব্যবহার)
 *   AC7      খরচ সেভ → saved=1; balance=৬০০ (খরচ ব্যালেন্স কমায়)
 *   AC8      void (অ্যাডমিন accounts_void) → ব্যালেন্স ফিরে ৮০০; সারি মোছে না
 *   AC9      বন্ধ চাঁদায় জমা → saved=0 · skipped=1 (নতুন আদায় বাতিল)
 *   AC10     খোলা চাঁদা: ব্যতিক্রম-হার, অ্যাডমিন roster-এ প্রত্যাশিত/বাকি,
 *            আদায়ের পর বাকি কমে
 *   AC11/12  ভুল HTTP মেথড → 405
 *   AC13     দুই API-তে টেবিল-গেট (accounts_tables_ready → 503 DB_MIGRATION)
 *   AC14     `forik='none'` → ভুয়া «ফরিক none» রুম নয়; ফাঁকা-রুম + স্কোপে খরচ ধরা
 *
 *   php tool/accounts-feature-check.php
 *   BASE=http://localhost/Jamiatussunnah_apps php tool/accounts-feature-check.php
 *
 * লাইভে (নিরাপদ — কোনো এন্ট্রি লেখা হয় না):
 *   BASE=https://jamiatussunnah.charkamlapurmadrasa.com \
 *   EMAIL=you@example.com PASSWORD=*** php tool/accounts-feature-check.php
 *   (অথবা TOKEN=… ) — লাইভ-মোডে কেবল 401/400/405 আর আজকের pull (read-only)।
 *
 * ⚠️ লোকাল মোড `9000001/9000002` (সংখ্যাবাচক) দাখিলা · `GATE-হিসাব-*` খাত/চাঁদা ·
 *    `accgen_*_test@invalid.local` ইউজার বানায়; শেষে (বা ব্যর্থ হলেও shutdown-এ)
 *    সব মোছে। অন্য টেস্ট-গেটের ক্রমে কোনো নির্ভরতা নেই।
 */
declare(strict_types=1);

$BASE = getenv('BASE') ?: 'http://127.0.0.1/Jamiatussunnah_apps';
$isLocal = (bool)preg_match('~^https?://(127\.0\.0\.1|localhost|\[::1\])~i', $BASE);
$fails = 0;

// লাইভ HTTPS-এ XAMPP PHP-curl-এর ডিফল্ট CA থাকে না
$caFile = '';
foreach ([
    (string)(getenv('CA') ?: ''),
    dirname(PHP_BINARY, 2) . DIRECTORY_SEPARATOR . 'apache' . DIRECTORY_SEPARATOR
        . 'bin' . DIRECTORY_SEPARATOR . 'curl-ca-bundle.crt',
    __DIR__ . DIRECTORY_SEPARATOR . 'lan-tls' . DIRECTORY_SEPARATOR . 'dakhila-lan-ca.crt',
] as $cand) {
    if ($cand !== '' && is_file($cand)) {
        $caFile = $cand;
        break;
    }
}

function acc_req(string $url, ?array $post = null, ?string $token = null): array
{
    global $caFile;
    $ch = curl_init($url);
    $hdr = [];
    if ($token !== null) {
        $hdr[] = 'Authorization: Bearer ' . $token;
    }
    if ($post !== null) {
        $hdr[] = 'Content-Type: application/json';
    }
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT        => 25,
        CURLOPT_CONNECTTIMEOUT => 12,
        CURLOPT_HTTPHEADER     => $hdr,
    ]);
    if ($caFile !== '') {
        curl_setopt($ch, CURLOPT_CAINFO, $caFile);
    }
    if ($post !== null) {
        curl_setopt($ch, CURLOPT_POST, true);
        curl_setopt($ch, CURLOPT_POSTFIELDS, json_encode($post, JSON_UNESCAPED_UNICODE));
    }
    $b = curl_exec($ch);
    $c = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    return ['code' => $c, 'body' => (string)$b, 'json' => json_decode((string)$b, true)];
}

function acc_uuid(): string
{
    $h = bin2hex(random_bytes(20));
    return sprintf('%s-%s-%s-%s-%s', substr($h, 0, 8), substr($h, 8, 4),
        substr($h, 12, 4), substr($h, 16, 4), substr($h, 20, 12));
}

$gate = static function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    printf("%-4s %s %s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) {
        $fails++;
    }
};

// ============================================================
// লাইভ-মোড: DB ছোঁয়া যায় না ⇒ শুধু অ-ধ্বংসাত্মক যাচাই
// ============================================================
if (!$isLocal) {
    echo "BASE = $BASE\nমোড = লাইভ (অ-ধ্বংসাত্মক — কোনো এন্ট্রি লেখা হবে না)\n\n";

    $email = (string)(getenv('EMAIL') ?: '');
    $pass  = (string)(getenv('PASSWORD') ?: '');
    $token = (string)(getenv('TOKEN') ?: '');

    if ($token === '' && $email !== '' && $pass !== '') {
        $r = acc_req("$BASE/api/login.php",
            ['email' => $email, 'password' => $pass, 'device_id' => 'accounts-gate']);
        $token = (string)($r['json']['token'] ?? '');
        $gate('L1', 'লগইন (ইমেইল/পাসওয়ার্ড)',
            $r['code'] === 200 && $token !== '',
            'http=' . $r['code'] . ($token !== '' ? ' token=পাওয়া গেছে' : ' token=নেই'));
    } else {
        $gate('L1', 'টোকেন আছে', $token !== '',
            $token !== '' ? 'TOKEN env ব্যবহৃত' : 'EMAIL/PASSWORD/TOKEN কিছুই নেই');
    }
    if ($token === '') {
        echo "\nটোকেন ছাড়া লাইভ-গেট চলবে না — EMAIL/PASSWORD বা TOKEN দিন।\n";
        exit(2);
    }

    $r = acc_req("$BASE/api/ping.php", null, $token);
    $gate('L2', 'টোকেন বৈধ (ping)',
        $r['code'] === 200 && (($r['json']['ok'] ?? false) === true),
        'http=' . $r['code']);

    $r = acc_req("$BASE/api/accounts_pull.php", null, null);
    $gate('L3', 'টোকেন ছাড়া pull → 401 NO_TOKEN',
        $r['code'] === 401 && (($r['json']['error'] ?? '') === 'NO_TOKEN'),
        'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

    $r = acc_req("$BASE/api/account_entry_save.php", ['date' => date('Y-m-d'), 'rows' => []], null);
    $gate('L4', 'টোকেন ছাড়া save → 401 NO_TOKEN',
        $r['code'] === 401 && (($r['json']['error'] ?? '') === 'NO_TOKEN'),
        'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

    $today = date('Y-m-d');
    $r = acc_req("$BASE/api/accounts_pull.php?from=$today&to=$today", null, $token);
    $okPull = $r['code'] === 200 && (($r['json']['ok'] ?? false) === true)
        && is_array($r['json']['entries'] ?? null) && is_array($r['json']['summary'] ?? null);
    $gate('L5', 'লাইভ pull (আজ, read-only) → 200 + entries/summary',
        $okPull,
        'http=' . $r['code'] . ' entries=' . (is_array($r['json']['entries'] ?? null)
            ? count($r['json']['entries']) : 'নেই'));

    $r = acc_req("$BASE/api/account_entry_save.php", ['date' => $today], $token);
    $gate('L6', 'rows ছাড়া save → 400 ARGS (কিছু লেখেনি)',
        $r['code'] === 400 && (($r['json']['error'] ?? '') === 'ARGS'),
        'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

    $r = acc_req("$BASE/api/account_entry_save.php", ['date' => '0000-00-00', 'rows' => []], $token);
    $gate('L7', 'ভুল তারিখ → 400 ARGS (কিছু লেখেনি)',
        $r['code'] === 400 && (($r['json']['error'] ?? '') === 'ARGS'),
        'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

    $r = acc_req("$BASE/api/account_entry_save.php", null, $token);
    $gate('L8', 'GET দিয়ে save → 405 METHOD',
        $r['code'] === 405 && (($r['json']['error'] ?? '') === 'METHOD'),
        'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

    echo "\nফল: " . ($fails === 0 ? 'সব গেট পাস' : $fails . ' ব্যর্থ')
        . " (লাইভে কোনো এন্ট্রি লেখা হয়নি)\n";
    echo $fails === 0 ? "ACCOUNTS_GATES_PASS\n" : "ACCOUNTS_GATES_FAIL=$fails\n";
    exit($fails === 0 ? 0 : 1);
}

// ============================================================
// লোকাল: টেস্ট-ছাত্র + ইউজার/টোকেন + খাত + চাঁদা
// ============================================================
$DBNAME = 'dakhila_camera';
$m = @new mysqli('127.0.0.1', 'root', '', $DBNAME);
if ($m->connect_errno) {
    echo "লোকাল DB-তে connect ব্যর্থ: {$m->connect_error}\n";
    exit(2);
}
$m->set_charset('utf8mb4');

// হিসাব-টেবিল না থাকলে গেট চালানো অর্থহীন — মাইগ্রেশন লাগবে (ধাপ ২/৯)।
$hasAcc = false;
if ($r = $m->query("SHOW TABLES LIKE 'acc\\_entries'")) {
    $hasAcc = $r->num_rows > 0;
}
if (!$hasAcc) {
    echo "লোকাল DB-তে acc_* টেবিল নেই — আগে মাইগ্রেশন চালান।\n";
    echo "  phpMyAdmin → dakhila_camera → tool/deploy/migration-accounts-20261119.sql\n";
    exit(2);
}

// সংখ্যাবাচক দাখিলা — PHP অ্যারে-কী-তে numeric-string int হয়ে যায়; আগে এই
// পথে (array_keys → real_escape_string) TypeError-এ প্যানেল ৫০০ দিত। তাই
// গেটে ইচ্ছাকৃতভাবে সংখ্যাবাচক দাখিলা রাখা হলো, যাতে রিগ্রেশন ধরা পড়ে।
$DAKH1 = '9000001';
$DAKH2 = '9000002';
$CLASS = 'GATE-হিসাব-ক্লাস';
$FORIK = '3';
$DATE  = '2001-03-04';
$CATI  = 'GATE-হিসাব-জমা';
$CATE  = 'GATE-হিসাব-খরচ';

$cleanup = static function () use ($m, $DAKH1, $DAKH2, $CLASS, $CATI, $CATE): void {
    // ১. টেস্ট-এন্ট্রি (ছাত্র/রুম/চাঁদা — যেকোনো সূত্রে) আগে
    $st = $m->prepare('DELETE FROM acc_entries WHERE dakhila IN (?, ?)');
    $st->bind_param('ss', $DAKH1, $DAKH2);
    $st->execute();
    $st->close();
    $st = $m->prepare(
        'DELETE FROM acc_entries WHERE account_id IN
            (SELECT id FROM acc_accounts WHERE class_name = ?)');
    $st->bind_param('s', $CLASS);
    $st->execute();
    $st->close();
    $m->query("DELETE FROM acc_entries WHERE campaign_id IN
                (SELECT id FROM acc_campaigns WHERE title LIKE 'GATE-হিসাব-%')");
    // ২. রুম/তহবিল + চাঁদা + খাত
    $st = $m->prepare('DELETE FROM acc_accounts WHERE class_name = ?');
    $st->bind_param('s', $CLASS);
    $st->execute();
    $st->close();
    $m->query("DELETE FROM acc_campaign_students WHERE campaign_id IN
                (SELECT id FROM acc_campaigns WHERE title LIKE 'GATE-হিসাব-%')");
    $m->query("DELETE FROM acc_campaigns WHERE title LIKE 'GATE-হিসাব-%'");
    $st = $m->prepare('DELETE FROM acc_categories WHERE name IN (?, ?)');
    $st->bind_param('ss', $CATI, $CATE);
    $st->execute();
    $st->close();
    // ৩. ছাত্র + ইউজার
    $st = $m->prepare('DELETE FROM students WHERE dakhila IN (?, ?)');
    $st->bind_param('ss', $DAKH1, $DAKH2);
    $st->execute();
    $st->close();
    $m->query("DELETE FROM users WHERE email LIKE 'accgen\\_%test@invalid.local'");
};
$cleanup();
register_shutdown_function($cleanup);

// তাজা দুটি ছাত্র (একই ক্লাস·ফরিক — রুম পুনর্ব্যবহার যাচাইয়ের জন্য)
$st = $m->prepare(
    'INSERT INTO students (dakhila, stu_name, class_name, forik_no, guardian_mobile, updated_at)
     VALUES (?, ?, ?, ?, ?, NOW()), (?, ?, ?, ?, ?, NOW())');
$n1 = 'গেট-হিসাব-এক';
$n2 = 'গেট-হিসাব-দুই';
$mb1 = '01700000011';
$mb2 = '01700000012';
$st->bind_param('ssssssssss',
    $DAKH1, $n1, $CLASS, $FORIK, $mb1,
    $DAKH2, $n2, $CLASS, $FORIK, $mb2);
$st->execute();
$st->close();

// টেস্ট-ইউজার (teacher) + টোকেন
$uid = acc_uuid();
$email = 'accgen_1_test@invalid.local';
$st = $m->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                   VALUES (?, ?, ?, ?, ?, NOW())');
$role = 'teacher';
$hash = password_hash('x', PASSWORD_DEFAULT);
$full = 'হিসাব-গেট';
$st->bind_param('sssss', $uid, $email, $full, $role, $hash);
$st->execute();
$st->close();

$token = 'GATEACC' . substr(bin2hex(random_bytes(16)), 0, 16);
$dev   = 'accounts-gate';
$st = $m->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                   VALUES (?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))');
$st->bind_param('sss', $token, $uid, $dev);
$st->execute();
$st->close();

// টেস্ট-খাত (idempotent) — seeded খাত স্পর্শ না করে নিজস্ব ব্যবহার
$m->query("INSERT INTO acc_categories (kind, name, sort) VALUES ('income', '$CATI', 0)
            ON DUPLICATE KEY UPDATE id = LAST_INSERT_ID(id)");
$CAT_IN = (int)$m->insert_id;
$m->query("INSERT INTO acc_categories (kind, name, sort) VALUES ('expense', '$CATE', 0)
            ON DUPLICATE KEY UPDATE id = LAST_INSERT_ID(id)");
$CAT_EX = (int)$m->insert_id;

// চাঁদা: একটি বন্ধ (আদায় বাতিল) ও একটি খোলা (হার+ব্যতিক্রম+বাকি)
$eClass = $m->real_escape_string($CLASS);
$eForik = $m->real_escape_string($FORIK);
$m->query("INSERT INTO acc_campaigns
             (title, category_id, default_amount, scope, class_name, forik_no, is_closed)
           VALUES ('GATE-হিসাব-চাঁদা-বন্ধ', $CAT_IN, 100, 'room', '$eClass', '$eForik', 1)");
$CAMP_CLOSED = (int)$m->insert_id;
$m->query("INSERT INTO acc_campaigns
             (title, category_id, default_amount, scope, class_name, forik_no, is_closed)
           VALUES ('GATE-হিসাব-চাঁদা-খোলা', $CAT_IN, 100, 'room', '$eClass', '$eForik', 0)");
$CAMP_OPEN = (int)$m->insert_id;
$st = $m->prepare('INSERT INTO acc_campaign_students (campaign_id, dakhila, expected_amount)
                   VALUES (?, ?, 150)');
$st->bind_param('is', $CAMP_OPEN, $DAKH1);
$st->execute();
$st->close();

echo "BASE = $BASE\nমোড = লোকাল\nছাত্র: $DAKH1, $DAKH2 · ক্লাস: $CLASS · ফরিক: $FORIK · তারিখ: $DATE\n";
echo "খাত: জমা#$CAT_IN · খরচ#$CAT_EX · চাঁদা: বন্ধ#$CAMP_CLOSED · খোলা#$CAMP_OPEN\n\n";

$SAVE = "$BASE/api/account_entry_save.php";
$PULL = "$BASE/api/accounts_pull.php";

// ---------------------------------------------------------------- AC1–AC4 ---
$r = acc_req($SAVE, ['date' => $DATE, 'rows' => []], null);
$gate('AC1', 'টোকেন ছাড়া save → 401 NO_TOKEN',
    $r['code'] === 401 && (($r['json']['error'] ?? '') === 'NO_TOKEN'),
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$r = acc_req("$PULL?from=$DATE&to=$DATE", null, null);
$gate('AC2', 'টোকেন ছাড়া pull → 401 NO_TOKEN',
    $r['code'] === 401 && (($r['json']['error'] ?? '') === 'NO_TOKEN'),
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$r = acc_req($SAVE, ['date' => '2001-13-40', 'rows' => [
    ['kind' => 'income', 'dakhila' => $DAKH1, 'category_id' => $CAT_IN, 'amount' => 500],
]], $token);
$gate('AC3', 'ভুল তারিখ → 400 ARGS',
    $r['code'] === 400 && (($r['json']['error'] ?? '') === 'ARGS'),
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$r = acc_req($SAVE, ['date' => $DATE], $token);
$gate('AC4', 'rows ছাড়া → 400 ARGS',
    $r['code'] === 400 && (($r['json']['error'] ?? '') === 'ARGS'),
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

// ------------------------------------------------------------------- AC5 ---
$r = acc_req($SAVE, ['date' => $DATE, 'rows' => [
    ['kind' => 'income', 'dakhila' => $DAKH1, 'category_id' => $CAT_IN, 'amount' => 500],
    ['kind' => 'income', 'dakhila' => $DAKH2, 'category_id' => $CAT_IN, 'amount' => 300],
]], $token);
$gate('AC5', 'দুই ছাত্রের জমা (একই ক্লাস·ফরিক) → saved=2',
    $r['code'] === 200 && (int)($r['json']['saved'] ?? -1) === 2,
    'http=' . $r['code'] . ' saved=' . ($r['json']['saved'] ?? '?'));

// ------------------------------------------------------------------- AC6 ---
$r = acc_req("$PULL?from=$DATE&to=$DATE&class=" . rawurlencode($CLASS), null, $token);
$j = $r['json'];
$inc = (float)($j['summary']['income'] ?? -1);
$rooms = is_array($j['accounts'] ?? null) ? count($j['accounts']) : -1;
$gate('AC6', 'pull → ২টি এন্ট্রি · income=৮০০ · একটি রুম (নতুন খাতা ০)',
    $r['code'] === 200 && count($j['entries'] ?? []) === 2
        && abs($inc - 800.0) < 0.01 && $rooms === 1,
    'http=' . $r['code'] . ' entries=' . count($j['entries'] ?? [])
        . ' income=' . ($j['summary']['income'] ?? '?') . ' rooms=' . $rooms);

// ------------------------------------------------------------------- AC7 ---
$r = acc_req($SAVE, ['date' => $DATE, 'rows' => [
    ['kind' => 'expense', 'category_id' => $CAT_EX, 'amount' => 200,
     'note' => 'গেট-পরীক্ষা', 'class' => $CLASS, 'forik' => $FORIK],
]], $token);
$savedExp = (int)($r['json']['saved'] ?? -1);
$p = acc_req("$PULL?from=$DATE&to=$DATE&class=" . rawurlencode($CLASS), null, $token);
$exp = (float)($p['json']['summary']['expense'] ?? -1);
$bal = (float)($p['json']['summary']['balance'] ?? -1);
$rooms2 = is_array($p['json']['accounts'] ?? null) ? count($p['json']['accounts']) : -1;
$gate('AC7', 'খরচ সেভ → saved=1 · expense=২০০ · balance=৬০০ · রুম একই',
    $r['code'] === 200 && $savedExp === 1
        && abs($exp - 200.0) < 0.01 && abs($bal - 600.0) < 0.01 && $rooms2 === 1,
    'saved=' . $savedExp . ' expense=' . ($p['json']['summary']['expense'] ?? '?')
        . ' balance=' . ($p['json']['summary']['balance'] ?? '?') . ' rooms=' . $rooms2);

// ------------------------------------------------------------------- AC8 ---
// void: খরচ-এন্ট্রিটি বাতিল → ব্যালেন্স ফিরে ৮০০; সারি মোছে না (voided_at বসে)।
require_once __DIR__ . '/../api/config.php';
require_once __DIR__ . '/../admin/_accounts_query.php';

$expId = 0;
foreach (($p['json']['entries'] ?? []) as $e) {
    if ((string)($e['kind'] ?? '') === 'expense') {
        $expId = (int)$e['id'];
    }
}
$void = $expId > 0 ? accounts_void($expId, $uid, 'গেট-পরীক্ষা') : ['ok' => false];
$pv = acc_req("$PULL?from=$DATE&to=$DATE&class=" . rawurlencode($CLASS), null, $token);
$balV = (float)($pv['json']['summary']['balance'] ?? -1);
$rowKept = $m->query('SELECT COUNT(*) c FROM acc_entries WHERE id = ' . $expId
    . ' AND voided_at IS NOT NULL')->fetch_assoc();
$gate('AC8', 'void → ব্যালেন্স ফিরে ৮০০ · সারি মোছে না (voided_at বসে)',
    $expId > 0 && ($void['ok'] ?? false) === true && abs($balV - 800.0) < 0.01
        && (int)($rowKept['c'] ?? 0) === 1,
    'expId=' . $expId . ' void=' . (($void['ok'] ?? false) ? 'ok' : 'fail')
        . ' balance=' . ($pv['json']['summary']['balance'] ?? '?')
        . ' সারি-অটুট=' . ($rowKept['c'] ?? '?'));

// ------------------------------------------------------------------- AC9 ---
$r = acc_req($SAVE, ['date' => $DATE, 'rows' => [
    ['kind' => 'income', 'dakhila' => $DAKH1, 'category_id' => $CAT_IN,
     'campaign_id' => $CAMP_CLOSED, 'amount' => 100],
]], $token);
$gate('AC9', 'বন্ধ চাঁদায় জমা → saved=0 · skipped=1 (আদায় বাতিল)',
    $r['code'] === 200 && (int)($r['json']['saved'] ?? -1) === 0
        && (int)($r['json']['skipped'] ?? -1) === 1,
    'http=' . $r['code'] . ' saved=' . ($r['json']['saved'] ?? '?')
        . ' skipped=' . ($r['json']['skipped'] ?? '?'));

// ------------------------------------------------------------------ AC10 ---
// খোলা চাঁদা: ব্যতিক্রম-হার (DAKH1=150, DAKH2=100) → অ্যাডমিন roster-এ প্রত্যাশিত;
// আদায়ের পর বাকি কমে। (একই `accounts_roster()` — প্যানেল/অ্যাপ এক সোর্স।)
$rf = ['class' => $CLASS, 'forik' => $FORIK, 'q' => '', 'campaign' => $CAMP_OPEN,
       'category' => 0];
$rost1 = accounts_roster($rf);
$goldExp = [];
foreach ($rost1 as $row) {
    $goldExp[(string)$row['dakhila']] = (float)($row['expected'] ?? -1);
}
$beforeOk = abs(($goldExp[$DAKH1] ?? -1) - 150.0) < 0.01
    && abs(($goldExp[$DAKH2] ?? -1) - 100.0) < 0.01;

$r = acc_req($SAVE, ['date' => $DATE, 'rows' => [
    ['kind' => 'income', 'dakhila' => $DAKH1, 'category_id' => $CAT_IN,
     'campaign_id' => $CAMP_OPEN, 'amount' => 100],
]], $token);
$savedCamp = (int)($r['json']['saved'] ?? -1);

$rost2 = accounts_roster($rf);
$due1 = null;
$due2 = null;
foreach ($rost2 as $row) {
    if ((string)$row['dakhila'] === $DAKH1) {
        $due1 = (float)($row['due'] ?? -1);
    }
    if ((string)$row['dakhila'] === $DAKH2) {
        $due2 = (float)($row['due'] ?? -1);
    }
}
$gate('AC10', 'চাঁদা: ব্যতিক্রম-হার (১৫০/১০০) · আদায়ের পর বাকি ৫০/১০০',
    $beforeOk && $savedCamp === 1
        && abs((float)$due1 - 50.0) < 0.01 && abs((float)$due2 - 100.0) < 0.01,
    'expected=' . ($goldExp[$DAKH1] ?? '?') . '/' . ($goldExp[$DAKH2] ?? '?')
        . ' saved=' . $savedCamp . ' due=' . ($due1 ?? '?') . '/' . ($due2 ?? '?'));

// --------------------------------------------------------------- AC11/12 ---
$r = acc_req($SAVE, null, $token);
$gate('AC11', 'GET দিয়ে save → 405 METHOD',
    $r['code'] === 405 && (($r['json']['error'] ?? '') === 'METHOD'),
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$r = acc_req("$PULL?from=$DATE&to=$DATE", [], $token);
$gate('AC12', 'POST দিয়ে pull → 405 METHOD',
    $r['code'] === 405 && (($r['json']['error'] ?? '') === 'METHOD'),
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

// ------------------------------------------------------------------ AC13 ---
// টেবিল-অনুপস্থিতিতে 503 DB_MIGRATION — দুই API-তেই গেট আছে কি না (কোড-যাচাই)।
$gateOk = true;
$checked = 0;
foreach (['api/accounts_pull.php', 'server/api/accounts_pull.php',
          'api/account_entry_save.php', 'server/api/account_entry_save.php'] as $rel) {
    $f = dirname(__DIR__) . '/' . $rel;
    if (!is_file($f)) {
        continue;
    }
    $checked++;
    $src = (string)file_get_contents($f);
    if (strpos($src, 'accounts_tables_ready()') === false
        || strpos($src, "'DB_MIGRATION'") === false
        || strpos($src, '503') === false) {
        $gateOk = false;
    }
}
$gate('AC13', 'দুই API-তে টেবিল-গেট (503 DB_MIGRATION)',
    $gateOk && $checked === 4, 'ফাইল-যাচাই=' . $checked . '/4');

// ------------------------------------------------------------------ AC14 ---
// রিগ্রেশন: `forik='none'` («ফরিক ছাড়া») দিয়ে খরচ দিলে ভুয়া «• ফরিক none»
// রুম তৈরি হতে পারবে না — রুমের forik_no ফাঁকা হবে ও `forik=none` স্কোপে
// (IS NULL OR = '') সেই খরচ ধরা পড়বে। (আগের বাগ: টেবিলে আক্ষরিক 'none' বসত,
// তাই স্কোপে মিলত না ও খরচ ড্যাশবোর্ডে অদৃশ্য হত।)
$r = acc_req($SAVE, ['date' => $DATE, 'rows' => [
    ['kind' => 'expense', 'category_id' => $CAT_EX, 'amount' => 50,
     'note' => 'গেট-পরীক্ষা-none', 'class' => $CLASS, 'forik' => 'none'],
]], $token);

$q = $m->prepare("SELECT COUNT(*) c FROM acc_accounts
                   WHERE class_name = ? AND forik_no = 'none'");
$q->bind_param('s', $CLASS);
$q->execute();
$fakeRoom = (int)($q->get_result()->fetch_assoc()['c'] ?? -1);
$q->close();

$q = $m->prepare("SELECT COUNT(*) c FROM acc_accounts
                   WHERE class_name = ? AND (forik_no IS NULL OR forik_no = '')");
$q->bind_param('s', $CLASS);
$q->execute();
$realRoom = (int)($q->get_result()->fetch_assoc()['c'] ?? -1);
$q->close();

$pn = acc_req("$PULL?from=$DATE&to=$DATE&class=" . rawurlencode($CLASS)
    . '&forik=none', null, $token);
$expN = (float)($pn['json']['summary']['expense'] ?? -1);

$gate('AC14', "forik='none' → ভুয়া-রুম নেই · ফাঁকা-রুম ১ · স্কোপে খরচ ৫০",
    $r['code'] === 200 && (int)($r['json']['saved'] ?? -1) === 1
        && $fakeRoom === 0 && $realRoom === 1 && abs($expN - 50.0) < 0.01,
    'saved=' . ($r['json']['saved'] ?? '?') . ' ভুয়া-রুম=' . $fakeRoom
        . ' ফাঁকা-রুম=' . $realRoom . ' expense=' . ($pn['json']['summary']['expense'] ?? '?'));

// ------------------------------------------------------------- পরিষ্কার ------
$cleanup();
$leftE = $m->query("SELECT COUNT(*) c FROM acc_entries WHERE dakhila IN ('"
    . $m->real_escape_string($DAKH1) . "','" . $m->real_escape_string($DAKH2) . "')")
    ->fetch_assoc();
$leftA = $m->prepare('SELECT COUNT(*) c FROM acc_accounts WHERE class_name = ?');
$leftA->bind_param('s', $CLASS);
$leftA->execute();
$leftAc = $leftA->get_result()->fetch_assoc();
$leftA->close();
echo "\nপরিষ্কার: টেস্ট-এন্ট্রি বাকি = " . (int)($leftE['c'] ?? -1)
    . " · টেস্ট-রুম বাকি = " . (int)($leftAc['c'] ?? -1) . " (০ প্রত্যাশিত)\n";
echo 'ফল: ' . ($fails === 0 ? 'সব গেট পাস' : $fails . ' ব্যর্থ') . "\n";
echo $fails === 0 ? "ACCOUNTS_GATES_PASS\n" : "ACCOUNTS_GATES_FAIL=$fails\n";
exit($fails === 0 ? 0 : 1);
