<?php
/**
 * GET realtime_sweep.php?key=<uploads/realtime.key>
 * → {ok, users, ringing_before, ringing_after, active_before, active_after}
 *
 * আটকে-থাকা কল-সেশন গ্লোবাল সূপ। `call_expire_stale()` লেজি (ইউজার নিজে কোনো
 * কল-API না-ডাকলে চলে না), তাই ফোন নেট হারানো/সার্ভার-রিস্টার্টের পর একটি
 * `ringing` সারি ঘণ্টার পর ঘণ্টা ঝুলে থাকে — অ্যাডমিন-পাতায় "চলতি কল" দেখায়
 * ও ওই ইউজারের পরের কল `BUSY` পায়। Node সার্ভার নিয়মিত এই এন্ডপয়েন্ট ডাকে
 * (`--sweep-ms`, ডিফল্ট ২ মিনিট), তাই অবস্থা সার্ভার-ঘড়িতেই ঠিক হয়।
 *
 * নিরাপত্তা: `realtime_tail.php`-এর নীতিই — শুধু লুপব্যাক + শেয়ার্ড কী
 * (`uploads/realtime.key`); কনটেন্ট ফেরত দেয় না, শুধু কাউন্ট (N-১৩ সামঞ্জস্য)।
 */
require_once __DIR__ . '/_realtime_lib.php';
require_once __DIR__ . '/_call_lib.php';

realtime_authorize((string)($_GET['key'] ?? ''));

$out = call_expire_all_stale();
json_out(['ok' => true] + $out);
