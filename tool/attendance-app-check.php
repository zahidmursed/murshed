<?php
/**
 * tool/attendance-app-check.php — অ্যাপ-হাজিরার সার্ভার-গেট (ধাপ ১)।
 *
 * প্রমাণ করে `attendance_save.php` ও `attendance_pull.php`:
 *   AT1/AT2  টোকেন ছাড়া save/pull → 401 NO_TOKEN
 *   AT3/AT4  ভুল তারিখ / rows ছাড়া → 400 ARGS (কিছুই লেখা হয় না)
 *   AT5      P/A সেভ → saved=2
 *   AT6      pull → ঠিক ২টি মার্ক, class/forik স্ন্যাপশট, marked_by = টেস্ট-ইউজার
 *   AT7      আবার সেভ (A/L) → আপডেট, ডুপ্লিকেট নয় (ইউনিক-কি কাজ করছে)
 *   AT8      অবৈধ status বাদ → saved=1 ↑ skipped=1, পুরোনো মার্ক অটুট
 *   AT9      status=D → মার্ক মুছে (deleted=1)
 *   AT10     class/forik ফিল্টার (none সহ)
 *   AT11     উল্টো from/to → অদলবদল, ডেটা ঠিক
 *   AT12     অ্যাডমিন-প্যানেলের `attendance_roster()`/`attendance_report_summary()`
 *            একই মার্ক দেখে — অ্যাপ ও প্যানেল একই সোর্স (মূল প্রতিশ্রুতি)
 *   AT13/14  ভুল HTTP মেথড → 405
 *
 *   php tool/attendance-app-check.php
 *   BASE=http://localhost/Jamiatussunnah_apps php tool/attendance-app-check.php
 *
 * লাইভে (নিরাপদ — কোনো হাজিরা লেখা হয় না):
 *   BASE=https://jamiatussunnah.charkamlapurmadrasa.com \
 *   EMAIL=you@example.com PASSWORD=*** php tool/attendance-app-check.php
 *   (অথবা TOKEN=… )
 *   লাইভ-মোডে শুধু 401/400/405 আর আজকের pull (read-only) যাচাই হয় —
 *   আসল কোনো ছাত্রের মার্ক বদলানো হয় না।
 *
 * ⚠️ লোকাল মোড `GATEAT9001/9002` দাখিলা ও `attgen_*_test@invalid.local`
 *    ইউজার বানায়; শেষে (বা ব্যর্থ হলেও shutdown-এ) সব মোছে — CASCADE-তে
 *    attendance-ও যায়। অন্য টেস্ট-গেটের ক্রমে কোনো নির্ভরতা নেই।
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

function att_req(string $url, ?array $post = null, ?string $token = null): array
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

function att_uuid(): string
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

$marksOf = static function (array $j, string $dakhila): array {
    foreach (($j['marks'] ?? []) as $m) {
        if ((string)($m['dakhila'] ?? '') === $dakhila) {
            return $m;
        }
    }
    return [];
};

// ============================================================
// লাইভ-মোড: DB ছোঁয়া যায় না ⇒ শুধু অ-ধ্বংসাত্মক যাচাই
// ============================================================
if (!$isLocal) {
    echo "BASE = $BASE\nমোড = লাইভ (অ-ধ্বংসাত্মক — কোনো হাজিরা লেখা হবে না)\n\n";

    $email = (string)(getenv('EMAIL') ?: '');
    $pass  = (string)(getenv('PASSWORD') ?: '');
    $token = (string)(getenv('TOKEN') ?: '');

    if ($token === '' && $email !== '' && $pass !== '') {
        $r = att_req("$BASE/api/login.php",
            ['email' => $email, 'password' => $pass, 'device_id' => 'attendance-gate']);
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

    $r = att_req("$BASE/api/ping.php", null, $token);
    $gate('L2', 'টোকেন বৈধ (ping)',
        $r['code'] === 200 && (($r['json']['ok'] ?? false) === true),
        'http=' . $r['code']);

    $r = att_req("$BASE/api/attendance_pull.php", null, null);
    $gate('L3', 'টোকেন ছাড়া pull → 401 NO_TOKEN',
        $r['code'] === 401 && (($r['json']['error'] ?? '') === 'NO_TOKEN'),
        'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

    $r = att_req("$BASE/api/attendance_save.php", ['date' => date('Y-m-d'), 'rows' => []], null);
    $gate('L4', 'টোকেন ছাড়া save → 401 NO_TOKEN',
        $r['code'] === 401 && (($r['json']['error'] ?? '') === 'NO_TOKEN'),
        'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

    $today = date('Y-m-d');
    $r = att_req("$BASE/api/attendance_pull.php?from=$today&to=$today", null, $token);
    $gate('L5', 'লাইভ pull (আজ, read-only) → 200 + marks অ্যারে',
        $r['code'] === 200 && (($r['json']['ok'] ?? false) === true)
            && is_array($r['json']['marks'] ?? null),
        'http=' . $r['code'] . ' marks=' . (is_array($r['json']['marks'] ?? null)
            ? count($r['json']['marks']) : 'নেই'));

    $r = att_req("$BASE/api/attendance_save.php", ['date' => $today], $token);
    $gate('L6', 'rows ছাড়া save → 400 ARGS (কিছু লেখেনি)',
        $r['code'] === 400 && (($r['json']['error'] ?? '') === 'ARGS'),
        'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

    $r = att_req("$BASE/api/attendance_save.php", ['date' => '0000-00-00', 'rows' => []], $token);
    $gate('L7', 'ভুল তারিখ → 400 ARGS (কিছু লেখেনি)',
        $r['code'] === 400 && (($r['json']['error'] ?? '') === 'ARGS'),
        'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

    $r = att_req("$BASE/api/attendance_save.php", null, $token);
    $gate('L8', 'GET দিয়ে save → 405 METHOD',
        $r['code'] === 405 && (($r['json']['error'] ?? '') === 'METHOD'),
        'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

    echo "\nফল: " . ($fails === 0 ? 'সব গেট পাস' : $fails . ' ব্যর্থ')
        . " (লাইভে কোনো মার্ক লেখা হয়নি)\n";
    echo $fails === 0 ? "ATTENDANCE_GATES_PASS\n" : "ATTENDANCE_GATES_FAIL=$fails\n";
    exit($fails === 0 ? 0 : 1);
}

// ============================================================
// লোকাল: টেস্ট-ছাত্র + ইউজার/টোকেন
// ============================================================
$DBNAME = 'dakhila_camera';
$m = @new mysqli('127.0.0.1', 'root', '', $DBNAME);
if ($m->connect_errno) {
    echo "লোকাল DB-তে connect ব্যর্থ: {$m->connect_error}\n";
    exit(2);
}
$m->set_charset('utf8mb4');

$DAKH1 = 'GATEAT9001';
$DAKH2 = 'GATEAT9002';
$CLASS = 'GATE-হাজিরা-ক্লাস';
$FORIK = '9';
$DATE  = '2001-02-03';

$cleanup = static function () use ($m, $DAKH1, $DAKH2): void {
    $st = $m->prepare('DELETE FROM students WHERE dakhila IN (?, ?)');
    $st->bind_param('ss', $DAKH1, $DAKH2);
    $st->execute();
    $st->close();
    $m->query("DELETE FROM users WHERE email LIKE 'attgen\\_%test@invalid.local'");
};
$cleanup();
register_shutdown_function($cleanup);

// আগের রানের অবশিষ্ট থাকলে সরানো হয়েছে; এখন তাজা দুটি ছাত্র
$st = $m->prepare(
    'INSERT INTO students (dakhila, stu_name, class_name, forik_no, guardian_mobile, updated_at)
     VALUES (?, ?, ?, ?, ?, NOW()), (?, ?, ?, ?, ?, NOW())');
$names = ['গেট-ছাত্র-এক', 'গেট-ছাত্র-দুই'];
$mob   = ['01700000001', '01700000002'];
$st->bind_param('ssssssssss',
    $DAKH1, $names[0], $CLASS, $FORIK, $mob[0],
    $DAKH2, $names[1], $CLASS, $FORIK, $mob[1]);
$st->execute();
$st->close();

// টেস্ট-ইউজার (teacher) + টোকেন
$uid = att_uuid();
$email = 'attgen_1_test@invalid.local';
$st = $m->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                   VALUES (?, ?, ?, ?, ?, NOW())');
$role = 'teacher';
$hash = password_hash('x', PASSWORD_DEFAULT);
$full = 'হাজিরা-গেট';
$st->bind_param('sssss', $uid, $email, $full, $role, $hash);
$st->execute();
$st->close();

$token = 'GATEATT' . substr(bin2hex(random_bytes(16)), 0, 16);
$dev   = 'attendance-gate';
$st = $m->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                   VALUES (?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))');
$st->bind_param('sss', $token, $uid, $dev);
$st->execute();
$st->close();

echo "BASE = $BASE\nমোড = লোকাল\nছাত্র: $DAKH1, $DAKH2 · ক্লাস: $CLASS · তারিখ: $DATE\n\n";

$r = att_req("$BASE/api/attendance_save.php", ['date' => $DATE, 'rows' => []], null);
$gate('AT1', 'টোকেন ছাড়া save → 401 NO_TOKEN',
    $r['code'] === 401 && (($r['json']['error'] ?? '') === 'NO_TOKEN'),
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$r = att_req("$BASE/api/attendance_pull.php?from=$DATE&to=$DATE", null, null);
$gate('AT2', 'টোকেন ছাড়া pull → 401 NO_TOKEN',
    $r['code'] === 401 && (($r['json']['error'] ?? '') === 'NO_TOKEN'),
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$r = att_req("$BASE/api/attendance_save.php",
    ['date' => '2001-13-40', 'rows' => [['dakhila' => $DAKH1, 'status' => 'P']]], $token);
$gate('AT3', 'ভুল তারিখ → 400 ARGS',
    $r['code'] === 400 && (($r['json']['error'] ?? '') === 'ARGS'),
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$r = att_req("$BASE/api/attendance_save.php", ['date' => $DATE], $token);
$gate('AT4', 'rows ছাড়া → 400 ARGS',
    $r['code'] === 400 && (($r['json']['error'] ?? '') === 'ARGS'),
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$r = att_req("$BASE/api/attendance_save.php", ['date' => $DATE, 'rows' => [
    ['dakhila' => $DAKH1, 'status' => 'P'],
    ['dakhila' => $DAKH2, 'status' => 'A'],
]], $token);
$gate('AT5', 'P/A সেভ → saved=2',
    $r['code'] === 200 && (int)($r['json']['saved'] ?? -1) === 2,
    'http=' . $r['code'] . ' saved=' . ($r['json']['saved'] ?? '?'));

$r = att_req("$BASE/api/attendance_pull.php?from=$DATE&to=$DATE&class="
    . rawurlencode($CLASS) . '&forik=' . rawurlencode($FORIK), null, $token);
$j = $r['json'];
$one = $marksOf($j, $DAKH1);
$two = $marksOf($j, $DAKH2);
$gate('AT6', 'pull → ২টি মার্ক, স্কোপ-স্ন্যাপশট, marked_by',
    $r['code'] === 200 && count($j['marks'] ?? []) === 2
        && ($one['status'] ?? '') === 'P' && ($two['status'] ?? '') === 'A'
        && ($one['class_name'] ?? '') === $CLASS && ($one['forik_no'] ?? '') === $FORIK
        && ($one['marked_by'] ?? '') === $uid,
    'http=' . $r['code'] . ' rows=' . count($j['marks'] ?? [])
        . ' P=' . ($one['status'] ?? '-') . ' A=' . ($two['status'] ?? '-')
        . ' by=' . ($one['marked_by'] ?? '-'));

$r = att_req("$BASE/api/attendance_save.php", ['date' => $DATE, 'rows' => [
    ['dakhila' => $DAKH1, 'status' => 'A'],
    ['dakhila' => $DAKH2, 'status' => 'L'],
]], $token);
$p = att_req("$BASE/api/attendance_pull.php?from=$DATE&to=$DATE&class="
    . rawurlencode($CLASS), null, $token);
$one2 = $marksOf($p['json'], $DAKH1);
$two2 = $marksOf($p['json'], $DAKH2);
$gate('AT7', 'আবার সেভ → আপডেট, ডুপ্লিকেট নয় (ইউনিক-কি)',
    $r['code'] === 200 && (int)($r['json']['saved'] ?? -1) === 2
        && count($p['json']['marks'] ?? []) === 2
        && ($one2['status'] ?? '') === 'A' && ($two2['status'] ?? '') === 'L',
    'saved=' . ($r['json']['saved'] ?? '?') . ' rows=' . count($p['json']['marks'] ?? [])
        . ' A=' . ($one2['status'] ?? '-') . ' L=' . ($two2['status'] ?? '-'));

$r = att_req("$BASE/api/attendance_save.php", ['date' => $DATE, 'rows' => [
    ['dakhila' => $DAKH1, 'status' => 'P'],
    ['dakhila' => $DAKH2, 'status' => 'Z'],
]], $token);
$p = att_req("$BASE/api/attendance_pull.php?from=$DATE&to=$DATE&class="
    . rawurlencode($CLASS), null, $token);
$one3 = $marksOf($p['json'], $DAKH1);
$two3 = $marksOf($p['json'], $DAKH2);
$gate('AT8', 'অবৈধ status বাদ → saved=1 · skipped=1; পুরোনো L অটুট',
    $r['code'] === 200 && (int)($r['json']['saved'] ?? -1) === 1
        && (int)($r['json']['skipped'] ?? -1) === 1
        && ($one3['status'] ?? '') === 'P' && ($two3['status'] ?? '') === 'L',
    'saved=' . ($r['json']['saved'] ?? '?') . ' skipped=' . ($r['json']['skipped'] ?? '?')
        . ' A-status=' . ($two3['status'] ?? '-'));

$r = att_req("$BASE/api/attendance_save.php", ['date' => $DATE, 'rows' => [
    ['dakhila' => $DAKH2, 'status' => 'D'],
]], $token);
$p = att_req("$BASE/api/attendance_pull.php?from=$DATE&to=$DATE&class="
    . rawurlencode($CLASS), null, $token);
$gate('AT9', 'status=D → মার্ক মুছে (deleted=1)',
    $r['code'] === 200 && (int)($r['json']['deleted'] ?? -1) === 1
        && count($p['json']['marks'] ?? []) === 1
        && ($marksOf($p['json'], $DAKH2) === []),
    'deleted=' . ($r['json']['deleted'] ?? '?') . ' rows='
        . count($p['json']['marks'] ?? []));

$pA = att_req("$BASE/api/attendance_pull.php?from=$DATE&to=$DATE&class="
    . rawurlencode($CLASS), null, $token);
$pB = att_req("$BASE/api/attendance_pull.php?from=$DATE&to=$DATE&class="
    . rawurlencode('অন্য-ক্লাস'), null, $token);
$pN = att_req("$BASE/api/attendance_pull.php?from=$DATE&to=$DATE&class="
    . rawurlencode($CLASS) . '&forik=none', null, $token);
$pF = att_req("$BASE/api/attendance_pull.php?from=$DATE&to=$DATE&class="
    . rawurlencode($CLASS) . '&forik=' . rawurlencode($FORIK), null, $token);
$gate('AT10', 'class/forik ফিল্টার (ভুল ক্লাস ও none = ০)',
    count($pA['json']['marks'] ?? []) === 1
        && count($pB['json']['marks'] ?? []) === 0
        && count($pN['json']['marks'] ?? []) === 0
        && count($pF['json']['marks'] ?? []) === 1,
    'A=' . count($pA['json']['marks'] ?? []) . ' B='
        . count($pB['json']['marks'] ?? []) . ' none='
        . count($pN['json']['marks'] ?? []) . ' forik='
        . count($pF['json']['marks'] ?? []));

$rev = att_req("$BASE/api/attendance_pull.php?from=2001-02-04&to=2001-02-03&class="
    . rawurlencode($CLASS), null, $token);
$gate('AT11', 'উল্টো from/to → অদলবদল করে ঠিক রেঞ্জ',
    $rev['code'] === 200
        && ($rev['json']['from'] ?? '') === '2001-02-03'
        && ($rev['json']['to'] ?? '') === '2001-02-04'
        && count($rev['json']['marks'] ?? []) === 1,
    'from=' . ($rev['json']['from'] ?? '-') . ' to=' . ($rev['json']['to'] ?? '-')
        . ' rows=' . count($rev['json']['marks'] ?? []));

// ---- AT12: অ্যাডমিন-প্যানেলের একই ফাংশন/রিপোর্ট মার্কটি দেখে ----
require_once __DIR__ . '/../api/config.php';
require_once __DIR__ . '/../admin/_attendance_query.php';
$roster = attendance_roster(['date' => $DATE, 'class' => $CLASS, 'forik' => '',
    'q' => '', 'mode' => 'bulk']);
$rStatus = '';
foreach ($roster as $row) {
    if ((string)$row['dakhila'] === $DAKH1) {
        $rStatus = (string)($row['prev_status'] ?? '');
    }
}
$sum = attendance_report_summary(['from' => $DATE, 'to' => $DATE, 'class' => $CLASS,
    'forik' => '', 'tab' => 'summary', 'absent' => false, 'clamped' => false]);
$s0 = $sum[0] ?? [];
$gate('AT12', 'অ্যাডমিন roster/report একই মার্ক দেখে (একই সোর্স)',
    $rStatus === 'P' && (int)($s0['marks'] ?? -1) === 1
        && (int)($s0['present'] ?? -1) === 1,
    'roster-P=' . ($rStatus !== '' ? $rStatus : '-')
        . ' report-marks=' . ($s0['marks'] ?? '?') . ' present=' . ($s0['present'] ?? '?'));

$r = att_req("$BASE/api/attendance_save.php", null, $token);
$gate('AT13', 'GET দিয়ে save → 405 METHOD',
    $r['code'] === 405 && (($r['json']['error'] ?? '') === 'METHOD'),
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$r = att_req("$BASE/api/attendance_pull.php?from=$DATE&to=$DATE", [], $token);
$gate('AT14', 'POST দিয়ে pull → 405 METHOD',
    $r['code'] === 405 && (($r['json']['error'] ?? '') === 'METHOD'),
    'http=' . $r['code'] . ' error=' . ($r['json']['error'] ?? '-'));

$cleanup();
$left = $m->query("SELECT COUNT(*) c FROM attendance WHERE dakhila IN ('"
    . $m->real_escape_string($DAKH1) . "','" . $m->real_escape_string($DAKH2) . "')")
    ->fetch_assoc();
echo "\nপরিষ্কার: টেস্ট-মার্ক বাকি = " . (int)($left['c'] ?? -1) . " (০ প্রত্যাশিত)\n";
echo 'ফল: ' . ($fails === 0 ? 'সব গেট পাস' : $fails . ' ব্যর্থ') . "\n";
echo $fails === 0 ? "ATTENDANCE_GATES_PASS\n" : "ATTENDANCE_GATES_FAIL=$fails\n";
exit($fails === 0 ? 0 : 1);
