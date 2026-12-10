<?php
/**
 * api/account_sessions.php — GET → নিজের সক্রিয় ডিভাইস-সেশন (২০২৬-১১-১৮)।
 * পূর্ণ টোকেন কখনো যায় না; `key` = টোকেনের ১২-অক্ষরের প্রিফিক্স।
 */
require_once __DIR__ . '/config.php';
require_once __DIR__ . '/_account_lib.php';

if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'GET') fail('METHOD', 'GET প্রয়োজন', 405);

$me = require_user();
$list = account_sessions_payload((string)$me['id'], bearer_token());

json_out(['ok' => true, 'sessions' => $list, 'session_count' => count($list)]);
