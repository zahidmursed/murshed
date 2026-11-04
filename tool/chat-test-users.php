<?php
/**
 * tool/chat-test-users.php — স্থায়ী কিছু নয়: T-৫ লাইভ-চেকের জন্য ক্ষণস্থায়ী
 * test ইউজার + ১ দিনের টোকেন বানায়, প্রিন্ট করে দেয়।
 *
 *   php tool/chat-test-users.php          → আ, ব (১-to-১ চ্যাটের জন্য)
 *   php tool/chat-test-users.php extra     → সি (non-member / গ্রুপ-যোগের জন্য)
 *   php tool/chat-test-users.php --cleanup → সব test ইউজার মোছে ফেলে
 *     (FK CASCADE: conversations/messages/conversation_members/conversation_reads/
 *      auth_tokens সব নিয়ে যায়), তারপর খালি-হিসাব প্রিন্ট করে।
 *
 * ⚠️ আসল শিক্ষকদের `users`-এর সঙ্গে এদের রাখা হয় না — ইমেইল ডোমেইন
 * `invalid.local`, তাই চোখেই আলাদা।
 */
$m = new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
$m->set_charset('utf8mb4');

if (in_array('--cleanup', $argv, true)) {
    $m->query("DELETE FROM users WHERE email LIKE 'chat\\_%_test@invalid.local'");
    // ⚠️ গ্রুপ conv-এ user_a/user_b NULL আর created_by → ON DELETE SET NULL,
    // তাই সদস্য মুছে গেলেও **কথোপকথনের সারি থেকে যায়** (ফলাফল F11)।
    // কোনো সদস্য-নেই এমন conv মুছে ফেলা হয় (messages FK CASCADE-এ চলে যায়)।
    $m->query("DELETE FROM login_attempts WHERE email LIKE 'chat\_%_test@invalid.local'");
    $m->query('DELETE c FROM conversations c
               LEFT JOIN conversation_members m ON m.conversation_id = c.id
              WHERE m.conversation_id IS NULL');
    if ($m->errno) {
        echo "ORPHAN_PURGE_FAILED: " . $m->error . "\n";
    }
    $one = function (string $sql) use ($m): int {
        $r = $m->query($sql);
        if ($r === false) {
            echo "QUERY_FAILED: " . $m->error . "\n";
            return -1;
        }
        return (int)$r->fetch_row()[0];
    };
    echo 'CLEANUP_DONE'
       . ' test_users_left=' . $one("SELECT COUNT(*) FROM users WHERE email LIKE 'chat\\_%_test@invalid.local'")
       . ' conversations=' . $one('SELECT COUNT(*) FROM conversations')
       . ' orphans='         . $one('SELECT COUNT(*) FROM conversations c WHERE NOT EXISTS (SELECT 1 FROM conversation_members m WHERE m.conversation_id = c.id)')
       . ' messages='         . $one('SELECT COUNT(*) FROM messages')
       . ' members='          . $one('SELECT COUNT(*) FROM conversation_members')
       . ' reads='            . $one('SELECT COUNT(*) FROM conversation_reads')
       . "\n";
    exit(0);
}

if (in_array('--dump-tokens', $argv, true)) {
    // realtime গেট (Node) DB পড়তে পারে না — টোকেন একটি ফাইলে লেখা হয়,
    // `tool/.chat-tokens.json` (.gitignore-যুক্ত), শেষে মুছে ফেলা হয়।
    $r = $m->query("SELECT u.id, u.email, t.token FROM users u
                    JOIN auth_tokens t ON t.user_id = u.id
                    WHERE u.email LIKE 'chat\_%_test@invalid.local'
                    ORDER BY u.email, t.created_at DESC");
    $out = [];
    foreach ($r as $row) { $out[$row['email']] = ['id' => $row['id'], 'token' => $row['token']]; }
    file_put_contents(__DIR__ . '/.chat-tokens.json',
        json_encode($out, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES) . "
");
    echo "DUMPED " . count($out) . " tokens → tool/.chat-tokens.json
";
    exit(0);
}

$people = [
    ['chat_a_test@invalid.local', 'TEST-আ (স্বয়ংক্রিয়)'],
    ['chat_b_test@invalid.local', 'TEST-ব (স্বয়ংক্রিয়)'],
    ['chat_c_test@invalid.local', 'TEST-সি (স্বয়ংক্রিয়)'],
];
$take = in_array('extra', $argv, true) ? [2] : [0, 1];

foreach ($take as $i) {
    $p   = $people[$i];
    $hex = bin2hex(random_bytes(20));
    $id  = sprintf('%s-%s-%s-%s-%s', substr($hex, 0, 8), substr($hex, 8, 4),
        substr($hex, 12, 4), substr($hex, 16, 4), substr($hex, 20, 12));
    $st = $m->prepare('INSERT INTO users (id, email, full_name, role, password_hash, created_at)
                       VALUES (?, ?, ?, ?, ?, NOW())');
    // উৎপাদনের মতোই argon2id — নাহলে এই সাময়িক সারিগুলো
    // password-live-check-এর G5 ("সব হ্যাশ argon2id") স্থায়ী-ভুলভাবে লাল করে।
    $algo = defined('PASSWORD_ARGON2ID') ? PASSWORD_ARGON2ID : PASSWORD_DEFAULT;
    $opts = defined('PASSWORD_ARGON2ID')
        ? ['memory_cost' => 65536, 'time_cost' => 4, 'threads' => 2] : [];
    $hash = password_hash(bin2hex(random_bytes(16)), $algo, $opts);
    $role = 'teacher';
    $st->bind_param('sssss', $id, $p[0], $p[1], $role, $hash);
    $st->execute();
    $token = 'TESTCHAT' . substr(bin2hex(random_bytes(16)), 0, 24);
    $tk = $m->prepare('INSERT INTO auth_tokens (token, user_id, device_id, created_at, expires_at)
                       VALUES (?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL 1 DAY))');
    $dev = 'test-probe';
    $tk->bind_param('sss', $token, $id, $dev);
    $tk->execute();
    echo "USER$i=$id\nTOKEN$i=$token\n";
}
