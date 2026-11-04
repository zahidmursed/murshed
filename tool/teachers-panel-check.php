<?php
/**
 * tool/teachers-panel-check.php — অ্যাডমিন «শিক্ষক তালিকা» পাতার লাইভ গেট (T-৪৪)।
 *
 * প্রমাণ করে (HTTP-স্তর, আসল অ্যাপache + আসল DB):
 *  TP1 admin পাতা খোলে (তালিকা + ডেটা-মান চিপ)
 *  TP2 শিক্ষক ভূমিকা পাতা দেখে না (শুধু admin)
 *  TP3 সেশন-বিহীন অনুরোধে কোনো শিক্ষকের নাম নেই
 *  TP4 `?fragment=rows` আংশিক HTML দেয় (শেল ছাড়া) + `<!--META:`` হিসাব
 *  TP5 `?fragment=phones` শুধু নম্বর (text/plain), নাম/লেবেল মিশে যায় না
 *  TP6 `teachers_export.php?fmt=csv` এক্সপোর্টে হেডার + সারি মেলে
 *  TP7 ইনজেকশন-চেষ্টা (`q=' OR 1=1--`, `class=<script>`) → ২০০, PHP-এরর নেই,
 *      ফলাফল সংখ্যা বদলায় না (পরামিতি বাউন্ডেড)
 *  TP8 হিসাব অক্ষত: DB-র শিক্ষক-সংখ্যা = পাতার `total`, আর টেস্ট-ইউজার মোছা
 *
 * কোনো ডেটা লেখে না — শুধু দুই টেস্ট-ইউজার (`tch_*test@invalid.local`) বানায় ও মোছে।
 */
declare(strict_types=1);

$m = new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
$m->set_charset('utf8mb4');
$BASE = 'http://127.0.0.1/Jamiatussunnah_apps';
$fails = 0;

function req(string $url, ?array $post = null, ?string &$jar = null): array
{
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 25,
        CURLOPT_FOLLOWLOCATION => true, CURLOPT_HEADER => true,
        CURLOPT_COOKIEJAR => $jar, CURLOPT_COOKIEFILE => $jar ?: '',
    ]);
    if ($post !== null) {
        curl_setopt($ch, CURLOPT_POST, true);
        curl_setopt($ch, CURLOPT_POSTFIELDS, http_build_query($post));
    }
    $raw = (string)curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $hs = curl_getinfo($ch, CURLINFO_HEADER_SIZE);
    curl_close($ch);
    return ['code' => $code, 'head' => substr($raw, 0, (int)$hs), 'body' => substr($raw, (int)$hs)];
}

function uuid(): string
{
    $h = bin2hex(random_bytes(20));
    return sprintf('%s-%s-%s-%s-%s', substr($h, 0, 8), substr($h, 8, 4),
        substr($h, 12, 4), substr($h, 16, 4), substr($h, 20, 12));
}

$gate = static function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    echo str_pad($id, 6) . ($ok ? 'PASS ' : 'FAIL ') . str_pad($what, 46) . '| ' . $got . "\n";
    if (!$ok) { $GLOBALS['fails']++; }
};

// ---- টেস্ট-ইউজার: এক admin + এক teacher -------------------------------------
$m->query("DELETE FROM users WHERE email LIKE 'tch\\_%test@invalid.local'");
$mk = static function (string $email, string $name, string $role, string $pass) use ($m): void {
    $st = $m->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                       VALUES (?, ?, ?, ?, ?, NOW())');
    $h = password_hash($pass, PASSWORD_DEFAULT);
    $id = uuid();
    $st->bind_param('sssss', $id, $email, $name, $role, $h);
    $st->execute();
    $st->close();
};
$mk('tch_admin_test@invalid.local', 'গেট-অ্যাডমিন', 'admin', 'Gate-Pass!2026');
$mk('tch_teacher_test@invalid.local', 'গেট-শিক্ষক', 'teacher', 'Gate-Pass!2026');

$login = static function (string $email) use ($BASE): ?string {
    $jar = tempnam(sys_get_temp_dir(), 'ck');
    $page = req("$BASE/admin/login.php", null, $jar);
    if (!preg_match('/name="csrf"[^>]*value="([^"]+)"/', $page['body'], $mm)) { return null; }
    req("$BASE/admin/login.php", ['csrf' => $mm[1], 'email' => $email, 'password' => 'Gate-Pass!2026'], $jar);
    return $jar;
};
$jarA = $login('tch_admin_test@invalid.local');
$jarT = $login('tch_teacher_test@invalid.local');
if ($jarA === null || $jarT === null) {
    $gate('TP0', 'লগইন (CSRF টোকেন) দুই ভূমিকাতেই', false, 'টোকেন নেই');
    exit(1);
}

$dbCount = (int)$m->query('SELECT COUNT(*) c FROM teachers')->fetch_assoc()['c'];
$aSample = $m->query('SELECT name_bn FROM teachers WHERE name_bn IS NOT NULL AND name_bn != "" LIMIT 1')
            ->fetch_assoc()['name_bn'] ?? '';

// ---- TP1–TP3 ---------------------------------------------------------------
$p = req("$BASE/admin/teachers.php", null, $jarA);
$gate('TP1', 'admin: শিক্ষক-তালিকা পাতা খোলে', $p['code'] === 200
    && strpos($p['body'], 'শিক্ষক') !== false
    && (strpos($p['body'], 'data-man') !== false || strpos($p['body'], '📷') !== false),
    'HTTP ' . $p['code'] . ' bytes=' . strlen($p['body']));

$pT = req("$BASE/admin/teachers.php", null, $jarT);
$gate('TP2', 'শিক্ষক: তালিকা দেখে না (শুধু admin)',
    $aSample === '' || strpos($pT['body'], $aSample) === false,
    'HTTP ' . $pT['code'] . ' leak=' . var_export($aSample !== '' && strpos($pT['body'], $aSample) !== false, true));

$noJar = null;
$pAnon = req("$BASE/admin/teachers.php", null, $noJar);
$gate('TP3', 'সেশন ছাড়া: কোনো শিক্ষকের নাম নেই',
    $aSample === '' || strpos($pAnon['body'], $aSample) === false,
    'HTTP ' . $pAnon['code'] . ' body=' . strlen($pAnon['body']));

// ---- TP4: ফ্র্যাগমেন্ট ------------------------------------------------------
$fr = req("$BASE/admin/teachers.php?fragment=rows&per=20", null, $jarA);
$meta = [];
if (preg_match('/<!--META:(.*?)-->/', $fr['body'], $mmf)) {
    $meta = json_decode($mmf[1], true) ?: [];
}
$gate('TP4', '`fragment=rows` → আংশিক HTML + META হিসাব (লাইভ ফিল্টার)',
    $fr['code'] === 200 && stripos($fr['body'], '<html') === false
      && isset($meta['total']) && (int)$meta['total'] === $dbCount,
    'bytes=' . strlen($fr['body']) . ' full_shell='
      . var_export(stripos($fr['body'], '<html') !== false, true)
      . ' meta_total=' . (int)($meta['total'] ?? -1) . ' db=' . $dbCount);

// নেগেটিভ কন্ট্রোল (ডিফারেন্সিয়াল): একই পাতার **ফুল** রেসপন্সে শেল থাকেই — তাই
// TP4-এর `full_shell=false` খালি দাবি নয়, ফ্র্যাগমেন্ট-পথ সত্যিই আলাদা।
$gate('TP4b', 'ডিফারেন্সিয়াল: ফুল পাতায় শেল আছে (TP4 ফাঁকা-পাস নয়)',
    stripos($p['body'], '<html') !== false && stripos($fr['body'], '<html') === false,
    'full_shell=' . var_export(stripos($p['body'], '<html') !== false, true)
      . ' frag_shell=' . var_export(stripos($fr['body'], '<html') !== false, true));

// ---- TP5: ফোন-তালিকা ------------------------------------------------------
$ph = req("$BASE/admin/teachers.php?fragment=phones", null, $jarA);
$lines = array_filter(explode("\n", trim($ph['body'])));
$allDigits = true;
foreach ($lines as $ln) { if (preg_match('/^\d{6,15}$/', trim($ln)) !== 1) { $allDigits = false; break; } }
$gate('TP5', '`fragment=phones` → শুধু নম্বর (text/plain), নাম মিশেনি',
    $ph['code'] === 200 && stripos($ph['head'], 'text/plain') !== false
      && $allDigits && ($aSample === '' || strpos($ph['body'], $aSample) === false),
    'type=' . trim((string)preg_replace('/;.*$/', '', substr(
        (string)strstr($ph['head'], 'Content-Type:'), 13))) . ' lines=' . count($lines));

// ---- TP6: CSV এক্সপোর্ট ---------------------------------------------------
$csv = req("$BASE/admin/teachers_export.php?fmt=csv", null, $jarA);
$csvRows = array_filter(explode("\n", trim($csv['body'])));
$gate('TP6', 'CSV এক্সপোর্ট: হেডার + প্রতি-শিক্ষক এক সারি',
    $csv['code'] === 200 && stripos($csv['head'], 'csv') !== false
      && count($csvRows) >= 2 && count($csvRows) - 1 === $dbCount,
    'rows=' . (count($csvRows) - 1) . ' db=' . $dbCount . ' head=' . substr(trim((string)($csvRows[0] ?? '')), 0, 28));

// ---- TP7: ইনজেকশন/এক্সএসএস চেষ্টা -----------------------------------------
$inj = req("$BASE/admin/teachers.php?fragment=rows&per=20&q=" . rawurlencode("' OR 1=1-- "), null, $jarA);
$injMeta = [];
if (preg_match('/<!--META:(.*?)-->/s', $inj['body'], $mmi)) { $injMeta = json_decode($mmi[1], true) ?: []; }
$xss = req("$BASE/admin/teachers.php?per=20&class=" . rawurlencode('<img src=x onerror=alert(3)>'), null, $jarA);
$phpErr = '/(Fatal error|Parse error|Warning|Notice|Deprecated):.* on line \d+/';
$gate('TP7', 'ইনজেকশন/এক্সএসএস পরামিতি → ২০০, PHP-এরর নেই, হিসাব অক্ষত',
    $inj['code'] === 200 && $xss['code'] === 200
      && (int)($injMeta['total'] ?? -1) === 0
      && preg_match($phpErr, $inj['body']) === 0
      && preg_match($phpErr, $xss['body']) === 0
      && strpos($xss['body'], '<img src=x onerror=alert(3)>') === false,
    'inj_total=' . (int)($injMeta['total'] ?? -1) . ' (প্রত্যাশিত ০)'
      . ' reflected_raw=' . var_export(strpos($xss['body'], '<img src=x onerror=alert(3)>') !== false, true));

// ---- TP8: পরিষ্কার-হিসাব --------------------------------------------------
foreach ([$jarA, $jarT] as $f) { if ($f && is_file($f)) { @unlink($f); } }
$m->query("DELETE FROM users WHERE email LIKE 'tch\\_%test@invalid.local'");
$after = (int)$m->query('SELECT COUNT(*) c FROM teachers')->fetch_assoc()['c'];
$left = (int)$m->query("SELECT COUNT(*) c FROM users WHERE email LIKE 'tch\\_%test@invalid.local'")->fetch_assoc()['c'];
$gate('TP8', 'শেষ হিসাব: শিক্ষক সংখ্যা অক্ষত, টেস্ট-ইউজার ০',
    $after === $dbCount && $left === 0, "teachers_before={$dbCount} after={$after} test_users=$left");

echo PHP_EOL . ($fails === 0 ? 'TEACHERS_PANEL_GATES_PASS' : "TEACHERS_PANEL_GATE_FAILURES=$fails") . PHP_EOL;
exit($fails === 0 ? 0 : 1);
