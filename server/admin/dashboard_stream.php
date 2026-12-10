<?php
/**
 * admin/dashboard_stream.php — ড্যাশবোর্ডের SSE (Server-Sent Events) পুশ।
 *
 * কী করে: ৩ সেকেন্ডে একবার হালকা "ভার্সন-স্ট্যাম্প" দেখে, কিছু বদলালে
 * `event: change` পাঠায়। ব্রাউজারের `dashboard_live.js` তখনই `index.php?format=json`
 * টেনে KPI/ফিড হালনাগাদ করে — ১৫ সে. পোলিং ব্যাকআপ হিসেবে থাকে।
 *
 * সুরক্ষা: কেবল admin সেশন; `session_write_close()` করা হয় যাতে স্ট্রিম খোলা
 * থাকলেও বাকি পেজ/API আটকে না যায়। প্রতি কানেকশন সর্বোচ্চ ২৫ সে.।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
$user = require_admin_panel();
session_write_close();

header('Content-Type: text/event-stream; charset=utf-8');
header('Cache-Control: no-cache, no-store');
header('X-Accel-Buffering: no');
header('Connection: keep-alive');

@set_time_limit(0);
ignore_user_abort(false);
while (ob_get_level() > 0) { @ob_end_flush(); }

function dash_stamp(): string
{
    $r = db()->query(
        "SELECT
           (SELECT COALESCE(MAX(updated_at), '1970-01-01') FROM documents) AS d,
           (SELECT COALESCE(MAX(updated_at), '1970-01-01') FROM students)  AS s,
           (SELECT COALESCE(MAX(synced_at),  '1970-01-01') FROM sync_log)  AS y,
           (SELECT COALESCE(MAX(updated_at), '1970-01-01') FROM attendance) AS a"
    )->fetch_assoc();
    return md5(json_encode($r));
}

echo "retry: 5000\n\n";
$last = '';
$end = time() + 25;
while (!connection_aborted() && time() < $end) {
    $cur = dash_stamp();
    if ($cur !== $last) {
        $last = $cur;
        echo "event: change\n";
        echo 'data: ' . $cur . "\n\n";
    } else {
        echo ": ping\n\n";
    }
    @flush();
    sleep(3);
}
echo "event: bye\ndata: 1\n\n";
@flush();
