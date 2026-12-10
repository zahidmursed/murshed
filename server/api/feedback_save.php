<?php
/**
 * POST feedback_save.php
 * হেডার: Authorization: Bearer <token> (ঐচ্ছিক/লগইন থাকলে পরিচয় নেবে)
 *
 * বডি:
 *   {
 *     "type": "complaint" | "suggestion",
 *     "category": "academic" | "mess" | "discipline" | "admin" | "general",
 *     "is_anonymous": 0 | 1,
 *     "title": "অভিযোগ/পরামর্শের বিষয়",
 *     "description": "বিস্তারিত...",
 *     "user_name": "নাম (ঐচ্ছিক)",
 *     "user_phone": "মোবাইল (ঐচ্ছিক)"
 *   }
 * → {ok: true, tracking_code: "FB-202611-1234", feedback: {...}}
 */
declare(strict_types=1);

require_once __DIR__ . '/config.php';

if (!function_exists('current_user')) {
    function current_user(): ?array {
        $token = bearer_token();
        if ($token === '') return null;
        try {
            $stmt = db()->prepare(
                'SELECT u.* FROM auth_tokens t JOIN users u ON u.id = t.user_id
                  WHERE t.token = ? AND t.expires_at > NOW() LIMIT 1');
            $stmt->bind_param('s', $token);
            $stmt->execute();
            $user = $stmt->get_result()->fetch_assoc();
            if (!$user) return null;
            if (!empty($user['archived_at']) || (int)($user['is_suspended'] ?? 0) === 1) return null;
            unset($user['password_hash'], $user['password_plain']);
            return $user;
        } catch (Throwable $e) {
            return null;
        }
    }
}

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    fail('METHOD', 'POST প্রয়োজন', 405);
}

$user = current_user(); // null if not logged in

$b = body();
$type = trim((string)($b['type'] ?? 'complaint'));
if (!in_array($type, ['complaint', 'suggestion'], true)) {
    $type = 'complaint';
}

$category = trim((string)($b['category'] ?? 'general'));
$allowedCategories = ['academic', 'mess', 'discipline', 'admin', 'general'];
if (!in_array($category, $allowedCategories, true)) {
    $category = 'general';
}

$isAnonymous = !empty($b['is_anonymous']) ? 1 : 0;

$title = trim((string)($b['title'] ?? ''));
if ($title === '') {
    fail('ARGS', 'বিষয় বা শিরোনাম লিখুন', 400);
}
if (mb_strlen($title) > 190) {
    $title = mb_substr($title, 0, 190);
}

$desc = trim((string)($b['description'] ?? ''));
if ($desc === '') {
    fail('ARGS', 'বিস্তারিত বিবরণ লিখুন', 400);
}

$userId = null;
$userName = null;
$userPhone = null;

if ($isAnonymous === 0) {
    if ($user !== null) {
        $userId = (string)($user['id'] ?? '');
        $userName = (string)($user['full_name'] ?? $user['username'] ?? '');
        $userPhone = (string)($user['phone'] ?? '');
    }
    // ইউজার চাইলে ম্যানুয়ালি নাম/ফোন দিয়েও পাঠাতে পারেন
    if (!empty($b['user_name'])) {
        $userName = trim((string)$b['user_name']);
    }
    if (!empty($b['user_phone'])) {
        $userPhone = trim((string)$b['user_phone']);
    }
}

// Generate unique tracking code: FB-YYYYMM-XXXX
$prefix = 'FB-' . date('Ym') . '-';
$randPart = strtoupper(substr(bin2hex(random_bytes(3)), 0, 4));
$trackingCode = $prefix . $randPart;

$db = db();
try {
    ensure_feedback_table();
    $st = $db->prepare('INSERT INTO feedbacks
        (tracking_code, type, category, is_anonymous, user_id, user_name, user_phone, title, description, status)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, "pending")');
    $st->bind_param('sssisssss', $trackingCode, $type, $category, $isAnonymous, $userId, $userName, $userPhone, $title, $desc);
    $st->execute();
    $newId = (int)$db->insert_id;
    $st->close();
} catch (Throwable $e) {
    error_log('feedback_save: ' . $e->getMessage());
    fail('FEEDBACK_SAVE_ERROR', 'অভিযোগ সংরক্ষণ করা যায়নি: ' . $e->getMessage(), 500);
}

json_out([
    'ok'            => true,
    'tracking_code' => $trackingCode,
    'feedback'      => [
        'id'            => $newId,
        'tracking_code' => $trackingCode,
        'type'          => $type,
        'category'      => $category,
        'is_anonymous'  => $isAnonymous,
        'title'         => $title,
        'description'   => $desc,
        'status'        => 'pending',
        'created_at'    => date('Y-m-d H:i:s'),
    ],
]);
