<?php
/**
 * GET call_ice.php
 * হেডার: Authorization: Bearer <token>
 * → {ok, ice_servers:[{urls, username?, credential?}]}
 *
 * অ্যাপের কল-ইঞ্জিন (`CallService._initPeer`) সংযোগ তৈরির আগে এই এন্ডপয়েন্ট
 * থেকে ICE-সার্ভার (STUN/TURN) টেনে নেয়। কেন আলাদা এন্ডপয়েন্ট:
 *  * TURN-এর username/credential যেন **APK-তে হার্ডকোড না হয়** — সার্ভারের
 *    `config.php`-এ থাকে, বদলালে সব ফোন সঙ্গে সঙ্গে পায় (APK-বিল্ড লাগে না)।
 *  * টোকেন-গার্ড: লগইন-করা ইউজার ছাড়া কেউ TURN-ক্রেডেনশিয়াল পায় না।
 *
 * LAN-এ `ICE_SERVERS = []` → এখানেও খালি অ্যারে ফেরে, অ্যাপ আগের host-only
 * আচরণেই চলে। ইন্টারনেট/শেয়ার্ড-হোস্টিংয়ে config-এ STUN/TURN বসালে সেটিই যায়।
 */
require_once __DIR__ . '/config.php';

require_user();   // লগইন বাধ্যতামূলক — ক্রেডেনশিয়াল প্রকাশ্যে নয়

json_out([
    'ok'          => true,
    'ice_servers' => ice_servers(),
]);