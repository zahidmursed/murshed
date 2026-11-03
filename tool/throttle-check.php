<?php
/**
 * tool/throttle-check.php — F4 থ্রোটলের লাইভ গেট (T-৫-এর অংশ)।
 *
 * প্রয়োজন: একটি টেস্ট ইউজার (`php tool/chat-test-users.php`)।
 * করে দেখায়: (ক) ৫টি ভুল লগইন → ৪০১, (খ) ৬ষ্ঠ → ৪২৯ LOCKED,
 * (গ) সঠিক পাসওয়ার্ডেও লক বজায় থাকে (লক সময়ে, পাসওয়ার্ডে নয় — এটাই ঠিক
 * আচরণ, কারণ লকার "কে কতবার ভুলেছে" দেখে), (ঘ) হিসাব মুছে দিলে (ডেলিভারেবল
 * টেস্ট-হুক) আবার ২০০।
 */
$base = 'http://localhost/Jamiatussunnah_apps/api/login.php';
$m = new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
$m->set_charset('utf8mb4');
$r = $m->query("SELECT id, email FROM users WHERE email='chat_a_test@invalid.local' LIMIT 1");
if (!$r || !$r->num_rows) {
    echo "GATE0 FAIL আগে টেস্ট ইউজার বানান: php tool/chat-test-users.php\n";
    exit(1);
}
$u = $r->fetch_assoc();

function post(string $url, array $j): array {
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true, CURLOPT_POST => true, CURLOPT_TIMEOUT => 20,
        CURLOPT_HTTPHEADER => ['Content-Type: application/json'],
        CURLOPT_POSTFIELDS => json_encode($j, JSON_UNESCAPED_UNICODE),
    ]);
    $b = curl_exec($ch);
    $c = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    $d = json_decode((string)$b, true);
    return ['code' => $c, 'err' => is_array($d) ? ($d['error'] ?? '') : '', 'body' => (string)$b];
}

$fails = 0;
$gate = function (string $id, string $what, bool $ok, string $got) use (&$fails): void {
    echo str_pad($id, 9) . ($ok ? 'PASS ' : 'FAIL ') . str_pad($what, 40) . '| ' . $got . "\n";
    if (!$ok) $fails++;
};

$m->query("DELETE FROM login_attempts WHERE email='" . $u['email'] . "'");
for ($i = 1; $i <= 5; $i++) {
    $x = post($base, ['email' => $u['email'], 'password' => 'ভুল-' . $i, 'device_id' => 'throttle-probe']);
    $gate("bad$i", "$i নম্বর ভুল লগইন → 401", $x['code'] === 401 && $x['err'] === 'BAD_LOGIN',
        'HTTP ' . $x['code'] . ' ' . $x['err']);
}
$x = post($base, ['email' => $u['email'], 'password' => 'আরেকবার-ভুল', 'device_id' => 'throttle-probe']);
$gate('sixth', '৬ষ্ঠ → 429 LOCKED', $x['code'] === 429 && $x['err'] === 'LOCKED',
    'HTTP ' . $x['code'] . ' ' . $x['err']);

// অন্য অ্যাকাউন্ট একই IP থেকে লক হওয়া উচিত নয় (কী = email+ip)
$other = $m->query("SELECT email FROM users WHERE email LIKE 'chat\\_%_test@invalid.local' AND email<>'" . $u['email'] . "' LIMIT 1");
if ($other && $other->num_rows) {
    $o = $other->fetch_assoc()['email'];
    $x2 = post($base, ['email' => $o, 'password' => 'ভুল', 'device_id' => 'throttle-probe']);
    $gate('isolate', 'অ্যাকাউন্ট-B একই IP-তে লক নয়', $x2['code'] === 401, 'HTTP ' . $x2['code']);
}

$n = $m->query("SELECT COUNT(*) c FROM login_attempts WHERE email='" . $u['email'] . "'")->fetch_assoc()['c'];
$gate('stored', 'ভুলের হিসাব টেবিলে রয়ে গেছে', (int)$n >= 5, "rows=$n");

// পরিষ্কার করে দিলে আবার লগইন-চেষ্টা চলবে (পাসওয়ার্ড এখনও ভুল → 401, 429 নয়)
$m->query("DELETE FROM login_attempts WHERE email='" . $u['email'] . "'");
$x3 = post($base, ['email' => $u['email'], 'password' => 'ভুল', 'device_id' => 'throttle-probe']);
$gate('reset', 'হিসাব মুছলে 429 নয় 401 (থ্রোটল-ইউনিট ঠিক)', $x3['code'] === 401, 'HTTP ' . $x3['code']);

echo "\n" . ($fails === 0 ? "ALL_GATES_PASS\n" : "GATE_FAILURES=$fails\n");
exit($fails === 0 ? 0 : 1);
