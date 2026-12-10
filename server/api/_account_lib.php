<?php
/**
 * api/_account_lib.php — অ্যাকাউন্ট/সেশন-সহায়ক (২০২৬-১১-১৮)।
 *
 * `me.php`, `account_sessions.php` ও অ্যাডমিন রিসেট-পাতা একই নিয়মে সেশন
 * দেখাবে। টোকেন কখনোই পূর্ণ ফেরত যায় না — কেবল ১২-অক্ষরের প্রিফিক্স
 * (`key`), যা দিয়ে নিজের অন্য-সেশন বাতিল হয়।
 */
declare(strict_types=1);

/** সেশন-তালিকা — পুরোনো স্কিমায় device-কলাম না থাকলে সরল সেটে ফলব্যাক। */
function account_sessions_rows(string $uid): array
{
    try {
        $cols = 'token, device_id, device_model, device_manufacturer,
                 android_version, app_version, abi, last_seen_at, expires_at';
        $st = db()->prepare("SELECT $cols FROM auth_tokens
                              WHERE user_id = ? AND expires_at > NOW()
                              ORDER BY last_seen_at DESC");
        $st->bind_param('s', $uid);
        $st->execute();
        return $st->get_result()->fetch_all(MYSQLI_ASSOC);
    } catch (Throwable $e) {
        $st = db()->prepare('SELECT token, device_id, last_seen_at, expires_at
                               FROM auth_tokens
                              WHERE user_id = ? AND expires_at > NOW()
                              ORDER BY last_seen_at DESC');
        $st->bind_param('s', $uid);
        $st->execute();
        return $st->get_result()->fetch_all(MYSQLI_ASSOC);
    }
}

/**
 * API-উপযোগী সেশন-অ্যারে। `$myToken` দিয়ে current-ফ্ল্যাগ বসে।
 * কোনো অবস্থাতেই পূর্ণ টোকেন বাইরে যায় না।
 */
function account_sessions_payload(string $uid, string $myToken = ''): array
{
    $rows = account_sessions_rows($uid);
    $out = [];
    $now = time();
    foreach ($rows as $r) {
        $tok = (string)$r['token'];
        $label = trim((string)($r['device_manufacturer'] ?? '') . ' '
            . (string)($r['device_model'] ?? ''));
        if ($label === '') {
            $label = (string)($r['device_id'] ?? '') !== ''
                ? (string)$r['device_id'] : 'অজ্ঞাত ডিভাইস';
        }
        $seen = strtotime((string)($r['last_seen_at'] ?? ''));
        $out[] = [
            'key'          => substr($tok, 0, 12),
            'label'        => $label,
            'device_id'    => (string)($r['device_id'] ?? ''),
            'android'      => (string)($r['android_version'] ?? ''),
            'app_version'  => (string)($r['app_version'] ?? ''),
            'last_seen_at' => $r['last_seen_at'] !== null
                ? gmdate('Y-m-d\TH:i:s\Z', (int)$seen) : null,
            'expires_at'   => $r['expires_at'] !== null
                ? gmdate('Y-m-d\TH:i:s\Z', (int)strtotime((string)$r['expires_at'])) : null,
            'online'       => $seen !== false && ($now - $seen) <= 300,
            'current'      => $myToken !== '' && hash_equals($tok, $myToken),
        ];
    }
    return $out;
}

/**
 * এক-বারের অস্থায়ী পাসওয়ার্ড — বিভ্রান্তিকর অক্ষর (0/O, 1/I/l) বাদ।
 * ১০ অক্ষর ≈ ৫০ বিট এনট্রপি; অ্যাডমিন স্ক্রিনে একবার দেখিয়ে ফোনে জানানো হয়।
 */
function random_temp_password(int $len = 10): string
{
    $alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    $max = strlen($alphabet) - 1;
    $out = '';
    for ($i = 0; $i < $len; $i++) {
        $out .= $alphabet[random_int(0, $max)];
    }
    return $out;
}
