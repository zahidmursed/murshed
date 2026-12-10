<?php
/**
 * api/_chat_lib.php — চ্যাট এন্ডপয়েন্টের সাধারণ অংশ (P১)।
 *
 * পরিকল্পনা: PLAN-MESSAGING-CALL.md §৪.২ / §৪.৭। নীতি দুটি:
 *
 *  1. **সদস্যপদই অনুমতি** — প্রতিটি কল `chat_membership()` দিয়ে শুরু হয়।
 *     ক্লায়েন্টে "আমি কি এই গ্রুপে?" লুকিয়ে রাখা হয় না; সার্ভারই ঠিক করে কে
 *     কী পড়তে/লেখতে পারে (NOT_MEMBER → 403)।
 *  2. **seq সার্ভার-এ আইকি** — ক্লায়েন্ট-ঘড়ি ভুল হলে কথোপকথনের ক্রম উল্টে
 *     যায়, তাই প্রতিটি বার্তাকে প্রতি-কথোপকথন ক্রমসূচক `seq` দিতে হয়। এটি
 *     `conversations.last_msg_seq`-কে `SELECT … FOR UPDATE` দিয়ে লক করে
 *     বাড়ে — দুইজন একই সাথে পাঠালেও দুবার একই seq পায় না।
 *
 * `api/.htaccess`-এর `^_`-নয় (ফাইলটি include-মাত্র; ব্রাউজারে খোলা যায় না)।
 */
declare(strict_types=1);

require_once __DIR__ . '/config.php';

/** বার্তার বডি: খালি নয়, সর্বোচ্চ ৪,০০০ অক্ষর (মোবাইল-চ্যাটের জন্য যথেষ্ট)। */
const CHAT_MAX_BODY = 4000;

/** "অনলাইন" বলতে এই মিনিট-সংখ্যার ভেতরে শেষ দেখা বোঝায় (P১-এর আনুমানিক presence)। */
const CHAT_PRESENCE_MINUTES = 5;

/**
 * বার্তা-কন্ট্রলের জানালা (ধাপ ১) — **সার্ভার-ঘড়িতে**, ফোনের ঘড়ি ভুল হলেও চলে না।
 *  * এডিট: ৫ মিনিট — মাদ্রাসার ব্যবহারে "ভুল লিখেছি ঠিক করি" এর জন্য যথেষ্ট,
 *    আর পুরোনো বার্তা চুপচাপ বদলানো অডিট-দৃষ্টিতে বিপদ।
 *  * রি-কল: ২ মিনিট — "চলে গেছে, ফিরিয়ে নাও" এর স্বাভাবিক জানালা।
 * অ্যাডমিন/ম্যানেজমেন্ট-কন্ট্রোল আলাদা: প্যানেল থেকে বার্তা মোছা **নীতিগতভাবে
 * বন্ধ** (N-১৩: ১-to-১-এর লেখা অ্যাডমিন দেখেই না), তাই এখানেও সেই নীতিই।
 */
const CHAT_EDIT_WINDOW_S   = 300;
const CHAT_RECALL_WINDOW_S = 120;

/**
 * ws_auth.php-এর Origin যাচাই (V3-এর #৫৯)। Node নিজের ws-হ্যান্ডশেক থেকে
 * `Origin` হেডারটি বডির `origin` ফিল্ডে পাঠায় — সিদ্ধান্ত **PHP-তেই** থাকে,
 * কারণ অনুমোদনের একমাত্র সত্য-উৎস PHP (Node কিছু অনুমান করে না)।
 *
 * এই পণ্যের স্কোপ **LAN Wi-Fi**, তাই "নিজের হোস্ট" মানেই লোকাল/প্রাইভেট
 * ঠিকানা — ম্যানুয়াল কনফিগ ছাড়াই হটস্পট/রাউটার/IP বদলালেও চলবে:
 *
 *  * **খালি Origin = অনুমোদিত।** Flutter/ডেস্কটপ নেটিভ ক্লায়েন্ট হ্যান্ডশেকে
 *    Origin পাঠায় না; না-পাঠানো মানেই অ-ব্রাউজার, ক্রস-সাইট CSRF-ঝুঁকি নেই।
 *  * ব্রাউজার পাঠালে স্কিম `http`/`https` শর্ত, আর হোস্টকে লাগে:
 *    `localhost` / `*.local`, অথবা **প্রাইভেট·রেজার্ভড IP**
 *    (10/8, 172.16/12, 192.168/16, 127/8, 169.254/16, ::1), অথবা এই
 *    সার্ভারের নিজের হোস্ট (`HTTP_HOST`/`SERVER_NAME`)।
 *  * পাবলিক IP/ডোমেইন (যেমন `https://evil.example.com`) → **বাতিল** — এটাই
 *    আসল হামলা-ধরন: ইন্টারনেটের কোনো পেজ থেকে LAN সার্ভারে ws খোলা।
 *  * পোর্ট দেখা হয় না (LAN-এ :80, :443, :8090 মিশ্রভাবে চলে)।
 *  * LAN-এর বাইরে (VPS/ডোমেইন) সাজাতে চাইলে `WS_EXTRA_ORIGINS`-এ হোস্ট
 *    যোগ করা যাবে; ডিফল্টে খালি।
 */
function ws_origin_ok(string $origin): bool
{
    $origin = trim($origin);
    if ($origin === '') return true;                 // নেটিভ ক্লায়েন্ট
    $p = parse_url($origin);
    if (!is_array($p) || empty($p['host'])) return false;
    $scheme = isset($p['scheme']) ? strtolower($p['scheme']) : '';
    if ($scheme !== 'http' && $scheme !== 'https') return false;

    $host = strtolower($p['host']);
    if (substr($host, 0, 1) === '[') $host = trim($host, '[]');   // [::1] লিটারােল
    if ($host === 'localhost' || substr($host, -6) === '.local') return true;

    if (filter_var($host, FILTER_VALIDATE_IP)) {
        // প্রাইভেট/রেজার্ভড IP-তে `NO_PRIV_RANGE|NO_RES_RANGE` ফেল করে → সেটাই চানো
        $public = filter_var($host, FILTER_VALIDATE_IP,
            FILTER_FLAG_NO_PRIV_RANGE | FILTER_FLAG_NO_RES_RANGE);
        return $public === false;
    }

    foreach (['HTTP_HOST', 'SERVER_NAME'] as $k) {
        if (empty($_SERVER[$k])) continue;
        $h = strtolower((string)$_SERVER[$k]);
        $i = strpos($h, ':');                         // "192.168.1.5:443" → হোস্টটাই চাই
        if ($i !== false) $h = substr($h, 0, $i);
        if ($h === $host) return true;
    }
    foreach ((defined('WS_EXTRA_ORIGINS') ? WS_EXTRA_ORIGINS : array()) as $extra) {
        if (strtolower((string)$extra) === $host) return true;
    }
    return false;
}

/**
 * ইউজার এই কথোপকথনে **সক্রিয়** সদস্য কি না — না হলে 403।
 * ফেরত: ['conversation' => row, 'member' => row]
 */
function chat_membership(array $user, string $convId): array
{
    if ($convId === '' || strlen($convId) > 36) {
        fail('ARGS', 'কথোপকথনের আইডি ঠিক নয়', 400);
    }
    $st = db()->prepare(
        'SELECT c.*, m.member_role, m.joined_at, m.left_at,
                m.visible_from_seq, m.last_notified_seq
           FROM conversations c
           JOIN conversation_members m ON m.conversation_id = c.id
          WHERE c.id = ? AND m.user_id = ? LIMIT 1');
    $uid = $user['id'];
    $st->bind_param('ss', $convId, $uid);
    $st->execute();
    $row = $st->get_result()->fetch_assoc();
    $st->close();
    if (!$row) {
        // সেলফ-হিলিং: direct কথোপকথনে user_a বা user_b হলে সদস্যপদ নিশ্চিত করো
        $cst = db()->prepare('SELECT * FROM conversations WHERE id = ? LIMIT 1');
        $cst->bind_param('s', $convId);
        $cst->execute();
        $crow = $cst->get_result()->fetch_assoc();
        $cst->close();
        if ($crow && $crow['kind'] === 'direct' && ($crow['user_a'] === $uid || $crow['user_b'] === $uid)) {
            chat_add_member($convId, (string)$crow['user_a'], 'member', 0);
            chat_add_member($convId, (string)$crow['user_b'], 'member', 0);
            // পুনরায় মেম্বারশিপ তুলি
            $st2 = db()->prepare(
                'SELECT c.*, m.member_role, m.joined_at, m.left_at,
                        m.visible_from_seq, m.last_notified_seq
                   FROM conversations c
                   JOIN conversation_members m ON m.conversation_id = c.id
                  WHERE c.id = ? AND m.user_id = ? LIMIT 1');
            $st2->bind_param('ss', $convId, $uid);
            $st2->execute();
            $row = $st2->get_result()->fetch_assoc();
            $st2->close();
        }
    }
    if (!$row) {
        // আগের বার্তায় বানান-ভুল ছিল, আর সেটি তিনটি আলাদা কারণ
        // (কথোপকথন-সারি নেই / সদস্যপদ নেই / সদস্য-সারি মুছে গেছে) একটিতেই গুঁজে দিত।
        fail('NOT_MEMBER',
            'আপনি এই কথোপকথনের সদস্য নন — বা থ্রেডটি এখনো সার্ভারে তৈরি হয়নি। '
            . 'বার্তা-তালিকা টেনে তাজা করে আবার চেষ্টা করুন', 403);
    }
    if (!empty($row['left_at'])) {
        fail('LEFT_CONVERSATION',
            'আপনি এই কথোপকথন থেকে বের হয়ে গেছেন — আবার যোগ দিন', 403);
    }
    return [
        'conversation' => $row,
        'member'       => $row,
    ];
}

/** জোড়া নর্মালাইজ করে (user_a < user_b) — এক জোড়ার দুই thread হওয়া আটকায়। */
function chat_pair(string $a, string $b): array
{
    return strcmp($a, $b) <= 0 ? [$a, $b] : [$b, $a];
}

/**
 * direct কথোপকথন খোলে / আগে থেকে থাকলে সেটিই ফেরত দেয়।
 *
 * প্রতিদ্বন্দ্বী পাশ (race) — দুজনে একই সাথে একে অপরকে খোলে — `uq_conv_pair`
 * ধরে; সেটি ভায়োলেট হলে কী-ডুপ-এর ভেতরই আবার SELECT করে একই conv পাওয়া যায়।
 */
function chat_open_direct(string $meId, string $peerId): array
{
    if ($meId === $peerId) {
        fail('SELF_CHAT', 'নিজের সাথে কথোপকথন খোলা যায় না', 400);
    }
    $st = db()->prepare('SELECT id FROM users WHERE id = ? LIMIT 1');
    $st->bind_param('s', $peerId);
    $st->execute();
    if (!$st->get_result()->fetch_assoc()) {
        $st->close();
        fail('NO_USER', 'এই ইউজার খুঁজে পাওয়া যায়নি', 404);
    }
    $st->close();

    list($a, $b) = chat_pair($meId, $peerId);
    $st = db()->prepare('SELECT * FROM conversations
                          WHERE kind = \'direct\' AND user_a = ? AND user_b = ? LIMIT 1');
    $st->bind_param('ss', $a, $b);
    $st->execute();
    $conv = $st->get_result()->fetch_assoc();
    $st->close();
    if ($conv) {
        chat_add_member($conv['id'], $a, 'member', 0);
        chat_add_member($conv['id'], $b, 'member', 0);
        return $conv;
    }

    $convId = uuid4();
    $ins    = db()->prepare('INSERT INTO conversations
                             (id, kind, user_a, user_b, created_by, last_msg_seq)
                             VALUES (?, \'direct\', ?, ?, ?, 0)');
    $by = $meId;
    // ৪টি প্লেসহোল্ডার (id, user_a, user_b, created_by) — kind/last_msg_seq লিটারেল
    $ins->bind_param('ssss', $convId, $a, $b, $by);
    try {
        $ins->execute();
    } catch (mysqli_sql_exception $e) {
        // 1062 = কে-ডুপ → প্রতিপক্ষ ঠিক এই মুহূর্তে একই conv খুলেছে; সেটিই নিন
        $st = db()->prepare('SELECT * FROM conversations
                              WHERE kind = \'direct\' AND user_a = ? AND user_b = ? LIMIT 1');
        $st->bind_param('ss', $a, $b);
        $st->execute();
        $again = $st->get_result()->fetch_assoc();
        $st->close();
        if ($again) {
            return $again;
        }
        fail('DB_ERROR', 'কথোপকথন খোলা যায়নি', 500);
    }
    $ins->close();

    chat_add_member($convId, $a, 'member', 0);
    chat_add_member($convId, $b, 'member', 0);
    return [
        'id'           => $convId,
        'kind'         => 'direct',
        'user_a'       => $a,
        'user_b'       => $b,
        'title'        => null,
        'last_msg_seq' => 0,
    ];
}

/**
 * সদস্য যোগ (নতুন সারি) বা আগে বের হয়ে থাকলে পুনরায় চালু।
 *
 * ⚠️ `visible_from_seq` এই মুহূর্তের `conversations.last_msg_seq` — নতুন সদস্য
 * যোগ দেওয়ার **আগের** বার্তা দেখে না (সিদ্ধান্ত N-৯ ডিফল্ট b), আর পুরোনো
 * বার্তা/সদস্য-তারিখ টেবিলেই থাকে বলে অ্যাডমিন অডিট অটুট (N-১০)।
 */
function chat_add_member(string $convId, string $userId, string $role, ?int $fromSeq = null): void
{
    if ($fromSeq === null) {
        $fromSeq = chat_conv_last_seq($convId);
    }
    $st = db()->prepare(
        'INSERT INTO conversation_members
           (conversation_id, user_id, member_role, joined_at, left_at, visible_from_seq)
         VALUES (?, ?, ?, NOW(), NULL, ?)
         ON DUPLICATE KEY UPDATE
           member_role = VALUES(member_role),
           joined_at   = NOW(),
           left_at     = NULL,
           visible_from_seq = GREATEST(visible_from_seq, VALUES(visible_from_seq))');
    $st->bind_param('sssi', $convId, $userId, $role, $fromSeq);
    $st->execute();
    $st->close();
}

function chat_conv_last_seq(string $convId): int
{
    $st = db()->prepare('SELECT last_msg_seq FROM conversations WHERE id = ? LIMIT 1');
    $st->bind_param('s', $convId);
    $st->execute();
    $row = $st->get_result()->fetch_assoc();
    $st->close();
    return (int)($row['last_msg_seq'] ?? 0);
}

/**
 * পরের seq বরাদ্দ — ট্রানজেকশনের **ভেতরে** ডাকতে হয় (`seq > visible_from_seq`
 * সহ সব পুল-কোয়েরি `uq_msg_conv_seq` ইনডেক্স দিয়ে চলে)।
 */
function chat_next_seq(string $convId): int
{
    $st = db()->prepare('SELECT last_msg_seq FROM conversations WHERE id = ? FOR UPDATE');
    $st->bind_param('s', $convId);
    $st->execute();
    $row = $st->get_result()->fetch_assoc();
    $st->close();
    if (!$row) {
        fail('NOT_FOUND', 'কথোপকথন খুঁজে পাওয়া যায়নি', 404);
    }
    $next = (int)$row['last_msg_seq'] + 1;
    $up = db()->prepare('UPDATE conversations SET last_msg_seq = ? WHERE id = ?');
    $up->bind_param('is', $next, $convId);
    $up->execute();
    $up->close();
    return $next;
}

/** বার্তার সারি → JSON-অবজেক্ট (অ্যাপ যা পড়ে ঠিক তাই, extra কলাম বাদ)। */
function chat_msg_out(array $r): array
{
    $out = [
        'seq'         => (int)$r['seq'],
        'conv'        => $r['conversation_id'],
        'author'      => $r['author_user_id'],
        'client_id'   => $r['client_msg_id'],
        'kind'        => $r['kind'],
        'body'        => $r['body'],
        'reply_to'    => $r['reply_to_seq'] === null ? null : (int)$r['reply_to_seq'],
        'created_at'  => $r['created_at'],
        'deleted'     => !empty($r['deleted_at']),
    ];
    // এডিট-চিহ্ন: যে কলারই `edited_at` সিলেক্ট করুক না কেন, থাকলেই ফেরে
    // (messages_pull.php-এর পুরোনো কলার এটি না-পাঠালে আগের মতোই)।
    if (array_key_exists('edited_at', $r)) {
        $out['edited'] = !empty($r['edited_at']);
        if (!empty($r['edited_at'])) { $out['edited_at'] = $r['edited_at']; }
    }
    // ফাইল-বার্তা (P৭): `messages_pull.php` attachments-ের কয়েকটি কলাম JOIN করে
    // আনে; অন্য কলার (সিস্টেম-বার্তা ইত্যাদি) এই কলাম না পেলে আগের মতোই যায়।
    if (array_key_exists('attachment_id', $r) && $r['attachment_id'] !== null && $r['attachment_id'] !== '') {
        $out['attachment'] = [
            'id'    => (string)$r['attachment_id'],
            'kind'  => (string)($r['att_kind'] ?? 'document'),
            'name'  => (string)($r['att_name'] ?? 'file'),
            'mime'  => (string)($r['att_mime'] ?? 'application/octet-stream'),
            'size'  => (int)($r['att_size'] ?? 0),
            'sha256'=> (string)($r['att_sha'] ?? ''),
            'state' => (string)($r['att_state'] ?? 'ready'),
        ];
    } else {
        $out['attachment'] = null;
    }
    return $out;
}

/** বডি পরিশোধন: ট্রিম + দৈর্ঘ্য-যাচাই; খালি/বেশি হলে 400। */
function chat_clean_body($raw): string
{
    $s = trim((string)$raw);
    if ($s === '') {
        fail('EMPTY_BODY', 'বার্তা খালি রাখা যাবে না', 400);
    }
    if (mb_strlen($s) > CHAT_MAX_BODY) {
        fail('TOO_LONG', 'বার্তা সর্বোচ্চ ' . CHAT_MAX_BODY . ' অক্ষর', 400);
    }
    return $s;
}

/**
 * নোটিফিকেশন-আউটবক্সে একটি পরিবর্তন-ইভেন্ট (`message_events`) বসায়।
 *
 * **কেন আলাদা টেবিল:** ডেলিভারি দুই-ই কার্সর-ভিত্তিক — ক্লায়েন্ট পুল `m.seq > since`,
 * Node টেইল `messages.id > since`। একটি ইন-প্লেস `UPDATE` (সংশোধন/রি-কল) নতুন id
 * বা বড় seq তৈরি করে না, তাই ওপাশের ডিভাইস পরিবর্তনটা **পরবর্তী পূর্ণ-সিঙ্ক বা
 * অ্যাপ-রিলোড না-হওয়া পর্যন্ত অদৃশ্য** থাকত। আউটবক্সে নিজস্ব একতরফা
 * `id AUTO_INCREMENT` → দ্বিতীয় কার্সর; বহন হয় শুধু (conv, seq, type) —
 * **কনটেন্ট এখানে কখনো বসে না** (N-৪/N-১৩)।
 *
 * কলকে অবশ্যই ট্রানজাকশনের ভেতর থেকে ডাকতে হয় (ডেটা+ইভেন্ট একসঙ্গে)।
 */
function chat_log_message_event(string $convId, int $seq, $msgId, string $type, string $actorId): int
{
    if (!in_array($type, ['edited', 'deleted'], true)) {
        fail('ARGS', 'অজানা ইভেন্ট-ধরন: ' . $type, 400);
    }
    $client = null;
    if ($msgId !== null && $msgId !== '') {
        $cs = db()->prepare('SELECT client_msg_id FROM messages WHERE id = ? LIMIT 1');
        $mid = (int)$msgId;
        $cs->bind_param('i', $mid);
        $cs->execute();
        $row = $cs->get_result()->fetch_assoc();
        $client = (string)($row['client_msg_id'] ?? '');
        $cs->close();
        if ($client === '') { $client = null; }
    }
    $st = db()->prepare('INSERT INTO message_events
                           (conversation_id, message_seq, message_client, type, actor_user_id)
                         VALUES (?, ?, ?, ?, ?)');
    $st->bind_param('sisss', $convId, $seq, $client, $type, $actorId);
    $st->execute();
    $id = (int)db()->insert_id;
    $st->close();
    return $id;
}

/**
 * presence (P১-এর আনুমানিক রূপ): এই ইউজারের **যেকোনো** সেশন
 * `auth_tokens.last_seen_at`-এ CHAT_PRESENCE_MINUTES মিনিটের মধ্যে দেখা গেছে?
 *
 * প্রকৃত realtime presence P২-এ WebSocket সার্ভারের সকেট-টেবিল থেকে আসে
 * (PLAN §৪.৩)। এখানে শুধু টোকেন-স্পর্শই মাপ — অর্থাৎ "চ্যাট/সিঙ্ক ব্যবহার করেছে"।
 */
function chat_online_user_ids(array $ids): array
{
    $ids = array_values(array_unique(array_filter(array_map('strval', $ids))));
    if (!$ids) {
        return [];
    }
    $in = implode(',', array_fill(0, count($ids), '?'));
    $st = db()->prepare(
        "SELECT DISTINCT user_id FROM auth_tokens
          WHERE user_id IN ($in)
            AND last_seen_at > DATE_SUB(NOW(), INTERVAL " . CHAT_PRESENCE_MINUTES . " MINUTE)");
    $types = str_repeat('s', count($ids));
    $st->bind_param($types, ...$ids);
    $st->execute();
    $out = [];
    foreach ($st->get_result() as $r) {
        $out[] = $r['user_id'];
    }
    $st->close();
    return $out;
}

/**
 * সিস্টেম-বার্তা ("X গ্রুপটি তৈরি করেছেন", "Y যোগ দিয়েছেন") — ট্রানজেকশনের
 * ভেতরে ডাকতে হয়, কারণ seq বরাদ্দ `conversations` সারি লক করে।
 */
function chat_add_system_message(string $convId, string $authorId, string $text): int
{
    $seq  = chat_next_seq($convId);
    $cid  = uuid4();   // প্রতি বার্তার নিজস্ব UUID — uq_msg_client ভাঙে না
    $body = $text;
    $no   = null;      // reply_to_seq = NULL
    $st = db()->prepare(
        'INSERT INTO messages
           (conversation_id, seq, author_user_id, client_msg_id, kind, body, reply_to_seq)
         VALUES (?, ?, ?, ?, \'system\', ?, ?)');
    $st->bind_param('sisssi', $convId, $seq, $authorId, $cid, $body, $no);
    $st->execute();
    $st->close();
    return $seq;
}

/**
 * কথোপকথনের সব সক্রিয় সদস্য (আইডি → নাম/রোল/রোল-নাম প্রিভিউয়ের জন্য)।
 *
 * ⚠️ `$meId` দিলে প্রতি-সারিতে `is_me` বসে। অ্যাপ সেটি **আক্ষরিকভাবেই পড়ে**
 * (`chat_models.dart`: `isMe: m['is_me'] == true`) এবং তারপর
 * `peers.firstWhere((p) => !p.isMe)` দিয়ে প্রতিপক্ষ বেছে নেয়। ফিল্ডটি না-দিলে
 * সবাই "আমি নই" হয় → প্রথম সারি (=owner, প্রায়ই নিজেকেই) প্রতিপক্ষ ধরা হয় →
 * কলে 403 «এই ব্যক্তি এই কথোপকথনে নেই» (মাপা: গেট K20-এর নেগেটিভ কন্ট্রোল)।
 */
function chat_members(string $convId, ?string $meId = null): array
{
    $st = db()->prepare(
        'SELECT u.id, u.full_name, u.role, m.member_role, m.joined_at
           FROM conversation_members m
           JOIN users u ON u.id = m.user_id
          WHERE m.conversation_id = ? AND m.left_at IS NULL
          ORDER BY FIELD(m.member_role,\'owner\',\'admin\',\'member\'), u.full_name');
    $st->bind_param('s', $convId);
    $st->execute();
    $rows = [];
    foreach ($st->get_result() as $r) {
        $rows[] = [
            'id'      => $r['id'],
            'name'    => $r['full_name'],
            'role'    => $r['role'],
            'm_role'  => $r['member_role'],
            'is_me'   => $meId !== null && $r['id'] === $meId,
        ];
    }
    $st->close();
    return $rows;
}
