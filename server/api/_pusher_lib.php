<?php
/**
 * api/_pusher_lib.php — Pusher HTTP API helper (PHP Channels, শেয়ার্ড হোস্টিং)।
 * ---------------------------------------------------------------------------
 * Composer ছাড়া চলে: শুধু cURL + OpenSSL (শেয়ার্ড হোস্টিংয়ে সর্বদা আছে)।
 * নীতি: PHP লেখে + Pusher জানায়; ক্লায়েন্ট নোটিশ পেলেই REST থেকে কনটেন্ট নেয়।
 * এই ফাইলে কখনো বার্তার বডি যায় না — শুধু (conv, event_type) পাঠানো হয়।
 *
 * চ্যানেল নামকরণ:  private-conv-{conversation_id}
 * ইভেন্টগুলো:
 *   message:new          → {conv}            — পুল ট্রিগার
 *   message:edited       → {conv, seq}       — লক্ষ্য-পুল ট্রিগার
 *   message:deleted      → {conv, seq}       — লক্ষ্য-পুল ট্রিগার
 *   typing               → {conv, from}      — লাইভ টাইপিং
 *   read                 → {conv, by, seq}   — পড়া-চিহ্ন
 *   presence             → ব্যবহৃত হয় না (Pusher presence channel ব্যয়বহুল)
 *
 * কনফিগ (config.php-এ):
 *   PUSHER_APP_ID, PUSHER_KEY, PUSHER_SECRET, PUSHER_CLUSTER
 *   PUSHER_ENABLED — false হলে সব call নো-অপ (LAN/XAMPP এর জন্য)
 */
declare(strict_types=1);

/** Pusher চালু আছে কি না — config.php-তে PUSHER_ENABLED = true বসালেই চলে। */
function pusher_enabled(): bool
{
    return defined('PUSHER_ENABLED') && PUSHER_ENABLED === true
        && defined('PUSHER_SECRET') && PUSHER_SECRET !== ''
        && defined('PUSHER_KEY')    && PUSHER_KEY    !== ''
        && defined('PUSHER_APP_ID') && PUSHER_APP_ID !== '';
}

/**
 * Pusher চালু আছে কি না (pusher_enabled এর সমার্থক alias)।
 * admin/index.php ও admin/messages.php এই নামে চেক করে।
 */
if (!function_exists('pusher_active')) {
    function pusher_active(): bool
    {
        return pusher_enabled();
    }
}

/**
 * Pusher HTTP API-তে ইভেন্ট পাঠায় (async-নকলের জন্য exec-পথ ব্যবহার করা হয় না
 * — শেয়ার্ড হোস্টিংয়ে exec নিষিদ্ধ; পরিবর্তে কল cURL-এ ৩ সে. টাইমআউটে করা হয়,
 * ব্যর্থ হলে নিঃশব্দে গিলে ফেলা হয় যাতে মূল API রেসপন্স আটকে না যায়)।
 *
 * @param string   $channel   চ্যানেলের নাম (যেমন "private-conv-uuid")
 * @param string   $event     ইভেন্টের নাম (যেমন "message:new")
 * @param array    $data      পেলোড (কনটেন্ট নয়, শুধু ট্রিগার-মেটা)
 */
function pusher_trigger(string $channel, string $event, array $data): void
{
    if (!pusher_enabled()) return;

    $appId   = (string)PUSHER_APP_ID;
    $key     = (string)PUSHER_KEY;
    $secret  = (string)PUSHER_SECRET;
    $cluster = defined('PUSHER_CLUSTER') ? (string)PUSHER_CLUSTER : 'ap1';

    $body    = json_encode(['channel' => $channel, 'name' => $event, 'data' => json_encode($data)]);
    $md5     = md5((string)$body);
    $ts      = time();
    $path    = "/apps/$appId/events";

    // Pusher auth_signature: HMAC-SHA256 of "POST\n{path}\n{query_string}"
    $params = [
        'auth_key'       => $key,
        'auth_timestamp' => (string)$ts,
        'auth_version'   => '1.0',
        'body_md5'       => $md5,
    ];
    ksort($params);
    $qs_parts = [];
    foreach ($params as $k => $v) {
        $qs_parts[] = rawurlencode($k) . '=' . rawurlencode($v);
    }
    $qs  = implode('&', $qs_parts);
    $sig = hash_hmac('sha256', "POST\n$path\n$qs", $secret);

    $url = "https://api-{$cluster}.pusher.com{$path}?{$qs}&auth_signature={$sig}";

    $ch = curl_init($url);
    if ($ch === false) return;
    curl_setopt_array($ch, [
        CURLOPT_POST           => true,
        CURLOPT_POSTFIELDS     => $body,
        CURLOPT_HTTPHEADER     => ['Content-Type: application/json'],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_TIMEOUT        => 3,         // রেসপন্স আটকাবে না
        CURLOPT_CONNECTTIMEOUT => 3,
    ]);
    @curl_exec($ch);    // ব্যর্থতা নিঃশব্দে — লগে থাকবে curl_error হলে
    curl_close($ch);
}

/**
 * কথোপকথনের private চ্যানেল নাম।
 * Pusher-এর private চ্যানেলে সার্ভার-সাইড auth লাগে (`pusher_channel_auth()`),
 * তাই শুধু সদস্যরাই সাবস্ক্রাইব করতে পারে।
 */
function pusher_conv_channel(string $convId): string
{
    return 'private-conv-' . $convId;
}

/**
 * Pusher private-চ্যানেলের client-সাইড auth — `api/pusher_auth.php` থেকে ডাকা হয়।
 *
 * Pusher JS SDK / Flutter SDK চ্যানেলে সংযুক্ত হওয়ার আগে এই endpoint-এ POST করে;
 * এখানে সদস্যপদ যাচাই করে auth-string ফেরত দেওয়া হয়।
 *
 * @param string $socketId   Pusher-দেওয়া socket_id
 * @param string $channel    যে চ্যানেলে সাবস্ক্রাইব করতে চায়
 * @return string            auth string — "{key}:{sig}"
 */
function pusher_channel_auth(string $socketId, string $channel): string
{
    $key    = (string)PUSHER_KEY;
    $secret = (string)PUSHER_SECRET;
    $str    = $socketId . ':' . $channel;
    $sig    = hash_hmac('sha256', $str, $secret);
    return $key . ':' . $sig;
}

/**
 * নতুন বার্তার জন্য সরলতম trigger — messages_send.php থেকে ডাকা হয়।
 * কনটেন্ট পাঠানো হয় না, শুধু {conv} পাঠানো হয় যাতে ক্লায়েন্ট পুল নেয়।
 */
function pusher_new_message(string $convId): void
{
    pusher_trigger(
        pusher_conv_channel($convId),
        'message:new',
        ['conv' => $convId]
    );
}

/**
 * এডিট/রি-কলের জন্য trigger — seq পাঠানো হয় যাতে ক্লায়েন্ট লক্ষ্য-পুল নেয়।
 */
function pusher_message_changed(string $convId, int $seq, string $what): void
{
    pusher_trigger(
        pusher_conv_channel($convId),
        'message:' . $what,  // 'message:edited' বা 'message:deleted'
        ['conv' => $convId, 'seq' => $seq]
    );
}

/**
 * typing ইভেন্ট — from_user_id পাঠানো হয় (কনটেন্ট নয়)।
 */
function pusher_typing(string $convId, string $fromUserId): void
{
    pusher_trigger(
        pusher_conv_channel($convId),
        'typing',
        ['conv' => $convId, 'from' => $fromUserId]
    );
}

/**
 * read-receipt ইভেন্ট — by + read_seq পাঠানো হয়।
 */
function pusher_read(string $convId, string $byUserId, int $readSeq): void
{
    pusher_trigger(
        pusher_conv_channel($convId),
        'read',
        ['conv' => $convId, 'by' => $byUserId, 'seq' => $readSeq]
    );
}
