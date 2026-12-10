<?php
/**
 * POST /api/translit.php — বাংলা নাম → ইংরেজি + আরবি
 *
 * ফলাফল ফোনের NameTransliterator-এর হুবহু সমান (ঐ অ্যালগরিদম চালিয়ে
 * বিল্ড-টাইমে তৈরি টেবিল থেকে), তাই দুই প্ল্যাটফর্মে মেলে।
 *
 * ইনপুট : {"name":"মুশফিকুর রহমান"}   বা   name=<urlencoded>
 * আউটপুট: {"en":"…","ar":"…","hit":"exact|root|none"}
 *
 * শুধু পড়ার — কোনো ডেটা বদলায় না।
 */
require_once __DIR__ . '/config.php';
require_once __DIR__ . '/translit_lib.php';
if (!defined('TRANSLIT_LIBRARY_ONLY')) define('TRANSLIT_LIBRARY_ONLY', true);
require_once __DIR__ . '/../admin/transliterate.php';

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: private, max-age=600');

if (($_SERVER['REQUEST_METHOD'] ?? 'GET') !== 'POST') {
    http_response_code(405);
    echo json_encode(['ok' => false, 'error' => 'POST only'], JSON_UNESCAPED_UNICODE);
    exit;
}

$raw = file_get_contents('php://input') ?: '';
$in  = json_decode($raw, true);
if (!is_array($in)) {
    $in = $_POST;
}
$name = trim((string)($in['name'] ?? ''));

// বাংলা ছাড়া ইনপুটে কিছু করার নেই — ইংরেজি/আরবি ইতিমধ্যে থাকলে ফেরত
if ($name === '' || !preg_match('/[\x{0980}-\x{09FF}]/u', $name)) {
    echo json_encode(
        ['ok' => true, 'en' => '', 'ar' => '', 'hit' => 'none', 'source' => 'no-bengali'],
        JSON_UNESCAPED_UNICODE
    );
    exit;
}

if (mb_strlen($name) > 190) {
    http_response_code(400);
    echo json_encode(['ok' => false, 'error' => 'নাম খুব লম্বা'], JSON_UNESCAPED_UNICODE);
    exit;
}

$r = NameTranslit::lookup($name);
$mapped = BanglaTransliterator::applyMappings($name, $r['en'], $r['ar']);
$r['en'] = $mapped['en'];
$r['ar'] = $mapped['ar'];
if (!empty($mapped['changed'])) {
    $r['hit'] = 'mapping';
    $r['source'] = 'transliterate.php';
}
echo json_encode([
    'ok'     => true,
    'en'     => $r['en'],
    'ar'     => $r['ar'],
    'hit'    => $r['hit'],
    'source' => $r['source'],
], JSON_UNESCAPED_UNICODE);
