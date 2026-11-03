<?php
/**
 * api/_realtime_lib.php — WebSocket সার্ভারের (Node) জন্য ভিত্তি (P২)।
 *
 * আর্কিটেকচার-সিদ্ধান্ত (PLAN §৪.১ পড়ুন): **PHP-ই একমাত্র লেখক, Node শুধু
 * পড়ে ও জানায়।** Node MySQL ছোঁয়া না — সে প্রতি ~৪০০ মি.সে.ে
 * `realtime_tail.php?since_seq=…` ডাকে, আর নতুন বার্তার **নোটিফিকেশন**
 * (`conv`, `seq`) সাবস্ক্রাইব করা সকেটে পাঠায়। বার্তার ভেতরের কথা ws-এ যায় না —
 * ক্লায়েন্ট নোটিশ পেলেই `messages_pull.php` থেকে টেনে নেয়। ফলে:
 *   * চ্যাট-বিষয়বস্তু একটি প্রসেসের লগ/মেমোরিতেও পড়ে না
 *   * Node-এ conv-সদস্যতার অনুমোদন-কোড লিখতে হয় না (PHP-তেই আছে)
 *   * PHP→Node HTTP emit বাদ — একই Apache-থ্রেডে নিজে-করে-ডাকা call
 *     লোডে ডেডলক করতে পারত; টেইল-পোলিং সে ঝুঁকিও বহন করে না
 *
 * সুরক্ষা: এই এন্ডপয়েন্ট শুধু **লুপব্যাক** থেকে চলবে, আর সঙ্গে একটি গোপন কী
 * (`uploads/realtime.key` — `uploads/.htaccess`-এ এখন `*.key`-ও 403)।
 */
declare(strict_types=1);

require_once __DIR__ . '/config.php';

/** কী-ফাইলের পাথ (ওয়েবরুটের ভেতর, কিন্তু ব্রাউজারে পড়া যায় না)। */
function realtime_key_path(): string
{
    return realpath(__DIR__ . '/../uploads') ?: (dirname(__DIR__) . '/uploads');
}

/**
 * গোপন কী — না থাকলে একবার তৈরি করে লেখে (প্রথম চালাতেই স্বয়ংক্রিয়)।
 * ফাইল লেখা গেলে না খালি স্ট্রিং → realtime নিষ্ক্রিয় ধরা হয়।
 */
function realtime_secret(): string
{
    $file = rtrim(realtime_key_path(), '/\\') . '/realtime.key';
    if (is_file($file)) {
        $s = trim((string)file_get_contents($file));
        if ($s !== '' && preg_match('/^[0-9a-f]{16,128}$/i', $s)) {
            return strtolower($s);
        }
    }
    $new = bin2hex(random_bytes(24));
    if (@file_put_contents($file, $new . "\n") !== false) {
        return $new;
    }
    return '';
}

/** লুপব্যাক-অনুরোধ কি না (ফোনের LAN IP থেকে আসলে চলবে না)। */
function realtime_is_local(): bool
{
    $ip = (string)($_SERVER['REMOTE_ADDR'] ?? '');
    return $ip === '127.0.0.1' || $ip === '::1' || strpos($ip, '127.') === 0;
}

/**
 * Node-এর অনুরোধ গ্রহণযোগ্য কি না — লুপব্যাক + সঠিক কী। না হলে fail()।
 * `$key` আসে `?key=` বা হেডার `X-Realtime-Key` থেকে।
 */
function realtime_authorize(string $key = ''): void
{
    if (!realtime_is_local()) {
        fail('LOCAL_ONLY', 'এই এন্ডপয়েন্ট শুধু সার্ভার-প্রসেসের জন্য', 403);
    }
    if ($key === '') {
        $key = (string)($_SERVER['HTTP_X_REALTIME_KEY'] ?? '');
    }
    $secret = realtime_secret();
    if ($secret === '') {
        fail('REALTIME_OFF', 'realtime কী তৈরি করা যায়নি (uploads/ দেখুন)', 503);
    }
    if (!hash_equals($secret, strtolower(trim($key)))) {
        fail('BAD_KEY', 'রিয়্যালটাইম কী মেলেনি', 403);
    }
}
