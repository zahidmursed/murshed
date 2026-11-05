<?php
/**
 * tool/ws-origin-check.php — V3 #৫৯-এর গেট: ws-অনুমোদনে Origin যাচাই।
 *
 * দুই অংশ:
 *   O1–O12  `ws_origin_ok()`-এর **ইউনিট** টেবিল (নেটওয়ার্ক ছাড়াই): খালি =
 *           নেটিভ ক্লায়েন্ট অনুমোদিত; localhost/.local/প্রাইভেট IP অনুমোদিত;
 *           পাবলিক IP/ডোমেইন/ভুল স্কিম/ভঙা URL বাতিল।
 *   L1–L5   **লাইভ** Apache পথ — `api/ws_auth.php`-এ আসল POST (টোকেন
 *           `tool/.chat-tokens.json` থেকে; না থাকলে আগে
 *           `php tool/chat-test-users.php` → `… extra` → `… --dump-tokens`)।
 *   L0b     প্রিফ্লাইট: টোকেন জীবিত কি না (`conversations_list.php` ২০০)। না-হলে
 *           **একটাই লাল লাইন** + সমাধান, L1–L5 বাদ — আগে ক্রমভুলে ৪টি লাইন
 *           `401 BAD_TOKEN`-এ লাল হত, Origin-ফিক্স ভাঙা বলে ভুল বোঝা যেত (মাপা)।
 *
 *   php tool/ws-origin-check.php
 *
 * ⚠️ এই গেট কিছু লেখে না (শুধু পড়া), তাই ক্লিনআপ-ধাপ নেই।
 */
require __DIR__ . '/../server/api/config.php';
require __DIR__ . '/../server/api/_chat_lib.php';

$base   = getenv('BASE') ?: 'http://127.0.0.1/Jamiatussunnah_apps';
$fails  = 0;
$gate   = function (string $id, string $what, bool $ok, string $got) use (&$fails) {
    printf("%-5s %s %s | %s\n", $id, $ok ? 'PASS' : 'FAIL', $what, $got);
    if (!$ok) { $fails++; }
};

// ---------------------------------------------------------------- A: ইউনিট
$cases = [
    // [origin, প্রত্যাশা, কেন]
    ['',                          true,  'Origin নেই = Flutter/নেটিভ ক্লায়েন্ট'],
    ['http://localhost',          true,  'লোকালহোস্ট'],
    ['https://127.0.0.1:443',     true,  'লুপব্যাক + পোর্ট (পোর্ট দেখা হয় না)'],
    ['http://192.168.100.119',    true,  'LAN IPv4 (হটস্পট/রাউটার বদলালেও চলবে)'],
    ['https://10.5.0.8:8090',     true,  'প্রাইভেট 10/8'],
    ['http://172.16.4.4',         true,  'প্রাইভেট 172.16/12'],
    ['http://madrasa.local',      true,  'mDNS ডোমেইন'],
    ['http://[::1]:8090',         true,  'IPv6 লুপব্যাক (ব্র্যাকেটসহ)'],
    ['https://evil.example.com',  false, 'পাবলিক ডোমেইন থেকে CSRF-সদৃশ ws'],
    ['http://8.8.8.8',            false, 'পাবলিক IP'],
    ['https://172.32.0.1',        false, '172.16/12-এর বাইরে (পাবলিক)'],
    ['ftp://127.0.0.1',           false, 'স্কিম http/https নয়'],
    ['গোলমাল',                    false, 'URL-ই নয়'],
];
$i = 0;
foreach ($cases as $c) {
    $i++;
    $got = ws_origin_ok($c[0]);
    $gate('O' . $i, 'ইউনিট: ' . $c[2], $got === $c[1],
        'origin=' . ($c[0] === '' ? '(খালি)' : $c[0]) . ' → ' . ($got ? 'অনুমোদিত' : 'বাতিল') .
        ' (চানো: ' . ($c[1] ? 'অনুমোদিত' : 'বাতিল') . ')');
}

// ------------------------------------------------------------- B: লাইভ HTTP
/** প্রিফ্লাইট: টোকেন দিয়ে একটি সহজ REST কল ২০০ দেয় কি না (HTTP কোড ফেরত)। */
function rest200(string $token): int
{
    $ch = curl_init((getenv('BASE') ?: 'http://127.0.0.1/Jamiatussunnah_apps')
        . '/api/conversations_list.php');
    curl_setopt($ch, CURLOPT_RETURNTRANSFER, true);
    curl_setopt($ch, CURLOPT_CONNECTTIMEOUT, 8);
    curl_setopt($ch, CURLOPT_TIMEOUT, 20);
    curl_setopt($ch, CURLOPT_HTTPHEADER, [
        'Accept: application/json',
        'Authorization: Bearer ' . $token,
    ]);
    curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    return $code;
}

$tokFile = __DIR__ . '/.chat-tokens.json';
$token = null;
if (is_file($tokFile)) {
    $j = json_decode((string)file_get_contents($tokFile), true);
    if (is_array($j)) {
        foreach ($j as $row) {
            if (is_array($row) && !empty($row['token'])) { $token = $row['token']; break; }
        }
    }
}
if ($token === null) {
    $gate('L0', 'টোকেন-ফাইল (`tool/.chat-tokens.json`) পাওয়া', false,
        'আগে: php tool/chat-test-users.php && … extra && … --dump-tokens');
} else {
    $post = function (array $body) use ($base, $token) {
        $ch = curl_init($base . '/api/ws_auth.php');
        $headers = ['Accept: application/json', 'Authorization: Bearer ' . $token];
        if (isset($body['origin'])) $headers[] = 'X-Test-Origin: ' . $body['origin'];
        curl_setopt_array($ch, [
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_CONNECTTIMEOUT => 8,
            CURLOPT_TIMEOUT        => 20,
            CURLOPT_CUSTOMREQUEST  => 'POST',
            CURLOPT_HTTPHEADER     => $headers,
            CURLOPT_POSTFIELDS     => json_encode($body),
        ]);
        $out = curl_exec($ch);
        $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
        curl_close($ch);
        $json = is_string($out) ? json_decode($out, true) : null;
        return ['http' => $code, 'json' => is_array($json) ? $json : []];
    };

    $alive = rest200($token);
    if ($alive !== 200) {
        // আগের ব্যর্থতা ৪টি লাইনে মিশে যেত (`401 BAD_TOKEN`) — অথচ কারণ ছিল
        // ক্রম: অন্য গেট (`admin-inbox`/`chat-smoke`) টেস্ট-ইউজার মুছে ফেলে,
        // `tool/.chat-tokens.json`-এ পুরোনো বাতিল টোকেন থেকে যায়। এখন একটিই
        // স্পষ্ট লাল লাইন + সমাধান, L1–L5 বাদ (লাল নয়, যাচাই-অসম্পূর্ণ)।
        $gate('L0b', 'টোকেন জীবিত? (`conversations_list.php` ২০০ প্রত্যাশিত)', false,
            'http=' . $alive . ' — আগে: php tool/chat-test-users.php && php tool/chat-test-users.php extra'
                . ' && php tool/chat-test-users.php --dump-tokens · L1–L5 বাদ');
        echo "\n" . ($fails === 0 ? "WS_ORIGIN_GATES_PASS\n" : "WS_ORIGIN_GATE_FAILURES=" . $fails . "\n");
        exit(1);
    }

    $r = $post(['origin' => 'https://evil.example.com']);
    $gate('L1', 'পাবলিক ডোমেইনের Origin → ৪০৩ BAD_ORIGIN',
        $r['http'] === 403 && ($r['json']['error'] ?? '') === 'BAD_ORIGIN',
        'http=' . $r['http'] . ' error=' . ($r['json']['error'] ?? '-'));

    $r = $post(['origin' => 'https://192.168.100.119']);
    $gate('L2', 'LAN-IP Origin (অ্যাডমিন প্যানেল যেটি আসলেই ব্যবহার করে) → ২০০',
        $r['http'] === 200 && ($r['json']['ok'] ?? false) === true,
        'http=' . $r['http'] . ' ok=' . var_export($r['json']['ok'] ?? null, true));

    $r = $post([]);
    $gate('L3', 'Origin ছাড়া (নেটিভ অ্যাপের পথ) → ২০০ — ফিক্সে অ্যাপ ভাঙেনি',
        $r['http'] === 200 && ($r['json']['ok'] ?? false) === true,
        'http=' . $r['http'] . ' ok=' . var_export($r['json']['ok'] ?? null, true));

    $r = $post(['origin' => 'https://192.168.100.119', 'conversation_id' => 'nope-not-a-uuid']);
    // সদস্যপদ-চেক আগে/পরে যা-ই হোক, Origin পাস করেছে মানে ৪০৩ BAD_ORIGIN নয়
    $gate('L4', 'Origin পাস করলে বাকি যাচাই (সদস্যপদ) আগের মতোই',
        ($r['json']['error'] ?? '') !== 'BAD_ORIGIN',
        'http=' . $r['http'] . ' error=' . ($r['json']['error'] ?? '-'));

    $r = $post(['origin' => 'http://127.0.0.1']);
    $gate('L5', 'সার্ভার-নিজের হোস্ট (HTTP_HOST মিল) → ২০০',
        $r['http'] === 200, 'http=' . $r['http'] . ' ok=' . var_export($r['json']['ok'] ?? null, true));
}

echo "\n" . ($fails === 0 ? "WS_ORIGIN_GATES_PASS\n" : "WS_ORIGIN_GATE_FAILURES=" . $fails . "\n");
exit($fails === 0 ? 0 : 1);
