<?php
/** POST {email, password, device_id?, device{...}?} → {ok, token, user{...}, expires_at} */
require_once __DIR__ . '/config.php';
require_once __DIR__ . '/_throttle_lib.php';
require_once __DIR__ . '/_user_audit_lib.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') fail('METHOD', 'POST প্রয়োজন', 405);

$b = body();
$email = trim((string)($b['email'] ?? ''));
$pass  = (string)($b['password'] ?? '');
$dev   = substr(trim((string)($b['device_id'] ?? '')), 0, 180);

// ডিভাইস-তথ্য ঐচ্ছিক (অ্যাপ MethodChannel-এ পাঠায়) — মডেল-নাম ও সিস্টেম-তথ্য,
// কোনো ব্যক্তিগত শনাক্তকারী আইডি (IMEI/ফোন-নম্বর) নেই। পুরোনো অ্যাপ ছাড়াও
// লগইন কাজ করে, তাই মিসিং ফিল্ড থাকলেও কোনো সমস্যা হবে না।
$dClean = function (string $key, int $max) use ($b): string {
    $v = trim((string)($b['device'][$key] ?? ''));
    $v = preg_replace('/[^\x20-\x7E]/', '', $v) ?? '';   // কন্ট্রোল-ক্যারেক্টার বাদ
    return substr($v, 0, $max);
};
$dMfr   = $dClean('manufacturer', 90);
$dModel = $dClean('model', 120);
$dAnd   = $dClean('android', 24);
$dSdk   = (int)($b['device']['sdk'] ?? 0);
$dApp   = $dClean('app', 40);
$dAbi   = $dClean('abi', 40);

if ($email === '' || $pass === '') fail('ARGS', 'ইমেইল ও পাসওয়ার্ড দিন');

// F4: ব্রুট-ফোর্স থ্রোটল — ৫ ভুল → ৫ মিনিট (ওয়েব প্যানেলের নীতিরই অনুরূপ)
$ip = substr((string)($_SERVER['REMOTE_ADDR'] ?? ''), 0, 45);
throttle_guard($email, $ip);

$stmt = db()->prepare('SELECT * FROM users WHERE email = ? OR username = ? ORDER BY (email = ?) DESC LIMIT 1');
$stmt->bind_param('sss', $email, $email, $email);
$stmt->execute();
$user = $stmt->get_result()->fetch_assoc();

// ভুল ইমেইল/পাসওয়ার্ড — একই বার্তা (ইনুমারেশন এড়াতে) + brute-force ধীর করতে সামান্য দেরি
if (!$user || !pw_check($user, $pass)) {
    usleep(400000);   // ০.৪ সেকেন্ড — গেস ধীর করা (থাটার সঙ্গে দ্বৈত সুরক্ষা)
    throttle_note_failure($email, $ip);
    fail('BAD_LOGIN', 'ইমেইল বা পাসওয়ার্ড ভুল', 401);
}
if (!empty($user['archived_at'])) {
    fail('ACCOUNT_ARCHIVED', 'এই অ্যাকাউন্টটি আর্কাইভ করা হয়েছে। কর্তৃপক্ষের সাথে যোগাযোগ করুন।', 403);
}
if ((int)($user['is_suspended'] ?? 0) === 1) {
    throttle_clear($email, $ip);
    $reason = trim((string)($user['suspend_reason'] ?? ''));
    fail('ACCOUNT_SUSPENDED', 'আপনার অ্যাকাউন্টটি স্থগিত রাখা হয়েছে।'
        . ($reason !== '' ? " কারণ: $reason" : '') . ' কর্তৃপক্ষের সাথে যোগাযোগ করুন।', 403);
}
throttle_clear($email, $ip);   // সফল লগইন — এই ডিভাইসের ভুল-হিসাব মুছে গেল

// শেষ-লগইন (প্রোফাইল/অ্যাডমিনে দেখানো হয়) — পুরোনো স্কিমায় কলাম না-থাকলেও
// লগইন অব্যাহত থাকবে (মাইগ্রেশন চালালে চালু হবে)।
try {
    $st = db()->prepare('UPDATE users SET last_login_at = NOW(), last_login_ip = ? WHERE id = ?');
    $st->bind_param('ss', $ip, $user['id']);
    $st->execute();
    $st->close();
    $user['last_login_at'] = date('Y-m-d H:i:s');
    $user['last_login_ip'] = $ip;
} catch (Throwable $e) {
    // পুরোনো স্কিমা — লগইন আটকাবে না
}
user_audit_log((string)$user['id'], (string)$user['id'], 'login', $dev, $ip);

// পুরনো/মেয়াদোত্তীর্ণ টোকেন পরিষ্কার (হালকা হাউসকিপিং)
db()->query('DELETE FROM auth_tokens WHERE expires_at < NOW()');

$token  = new_token();
$days   = TOKEN_DAYS;
try {
    $stmt = db()->prepare(
        'INSERT INTO auth_tokens (token, user_id, device_id, device_manufacturer,
                                  device_model, android_version, sdk_int, app_version,
                                  abi, last_seen_at, expires_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL ? DAY))');
    $stmt->bind_param('ssssssissi', $token, $user['id'], $dev, $dMfr, $dModel,
        $dAnd, $dSdk, $dApp, $dAbi, $days);
    $stmt->execute();
} catch (Throwable $e) {
    // #৯৯: পুরোনো স্কিমায় device-* কলাম না-থাকলে পূর্ণ INSERT ৫০০ দিত —
    // অ্যাপ লাইভে লগইনই করতে পারত না। ন্যূনতম কলামে ফলব্যাক (ডিভাইস-তথ্য
    // কম জমে, লগইন চলে)। `api/fix-schema.php` চালালে পূর্ণ পথে ফেরে।
    $stmt = db()->prepare(
        'INSERT INTO auth_tokens (token, user_id, device_id, last_seen_at, expires_at)
         VALUES (?, ?, ?, NOW(), DATE_ADD(NOW(), INTERVAL ? DAY))');
    $stmt->bind_param('sssi', $token, $user['id'], $dev, $days);
    $stmt->execute();
}

// P0: প্লেইন-পাসওয়ার্ড কলাম আর নেই; হ্যাশ কখনোই ক্লায়েন্টে যায় না
unset($user['password_hash'], $user['password_plain']);
json_out([
    'ok'         => true,
    'token'      => $token,
    'expires_at' => gmdate('Y-m-d\TH:i:s\Z', strtotime("+$days days")),
    'must_change_password' => (int)($user['must_change_password'] ?? 0),
    'user'       => $user,
]);
