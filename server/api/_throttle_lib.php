<?php
/**
 * api/_throttle_lib.php — লগইন-ব্রুট-ফোর্স থ্রোটল (ফিক্স F4)।
 *
 * নীতি ওয়েব-প্যানেলেরই অনুসরণ (`admin/_guard.php`: ৫ ভুল → ৫ মিনিট), যাতে
 * দুই প্রান্তে আচরণ এক থাকে। চ্যাট/কল যোগ হওয়ায় লগইন-টোকেনের মূল্য বেড়েছে —
 * টোকেন হাতিয়ে মানে সব বার্তা — তাই অ্যাপ-এন্ডপয়েন্টেও এটি দরকার।
 *
 * ⚠️ সহনশীলতা: `login_attempts` টেবিল না থাকলে (পুরোনো সার্ভার যেখানে এখনো
 * `schema.sql` বসায়নি) সব ফাংশন **নীরবে কিছু না করে** ফিরে যায়। থ্রোটল
 * না-থাকা মানে লগইন বন্ধ নয় — বরং পুরোনো আচরণ; স্কিমা-হালনাগাদ ভেঙে দেওয়া
 * অ্যাডমিনের কাজ, ব্যবহারকারীর লগইন নয়।
 */
declare(strict_types=1);

const THROTTLE_MAX   = 5;     // পরপর কত ভুল
const THROTTLE_WINDOW = 300;  // সেকেন্ডে (৫ মিনিট)

/** থ্রোটল-টেবিল এই ইনস্টলে আছে কি না (প্রতি রিকোয়েস্টে একবারই দেখা হয়)। */
function throttle_table_exists(): bool
{
    static $has = null;
    if ($has !== null) {
        return $has;
    }
    try {
        $r = db()->query("SELECT COUNT(*) AS c FROM information_schema.tables
                          WHERE table_schema = DATABASE()
                            AND table_name = 'login_attempts'");
        $has = $r !== false && (int)($r->fetch_assoc()['c'] ?? 0) > 0;
    } catch (Throwable $e) {
        $has = false;
    }
    return $has;
}

/**
 * ইতিমধ্যে সীমা ছাড়িয়েছে? ছাড়িয়ে থাকলে `fail()` দিয়ে 429 পাঠিয়ে দেয়
 * (ফাংশন এক্সিকিউট করে না)। ছাড়ানো থাকলে বাকি সময়-সেকেন্ড ফেরত দেয়।
 */
function throttle_guard(string $email, string $ip): int
{
    if (!throttle_table_exists()) {
        return 0;
    }
    try {
        $st = db()->prepare('SELECT COUNT(*) AS c, MAX(failed_at) AS last_at
                               FROM login_attempts
                              WHERE email = ? AND ip = ?
                                AND failed_at > DATE_SUB(NOW(), INTERVAL ? SECOND)');
        $window = THROTTLE_WINDOW;
        $st->bind_param('ssi', $email, $ip, $window);
        $st->execute();
        $r = $st->get_result()->fetch_assoc();
        $st->close();
        $n = (int)($r['c'] ?? 0);
        if ($n < THROTTLE_MAX) {
            return 0;
        }
        // কখন উন্মুক্ত হবে — সবচেয়ে নতুন ভুল + উইন্ডো
        $wait = THROTTLE_WINDOW;
        if (!empty($r['last_at'])) {
            $left = strtotime((string)$r['last_at']) + THROTTLE_WINDOW - time();
            if ($left > 0) $wait = min($wait, $left);
        }
        fail('LOCKED',
            'অনেকবার ভুল হয়েছে — ' . (int)ceil($wait / 60) . ' মিনিট পর চেষ্টা করুন',
            429);
    } catch (Throwable $e) {
        // থ্রোটল-টুল ভেঙে লগইন আটকাবে না
    }
    return 0;
}

/** ভুল লগইন লেখো, আর পুরোনো (১ ঘণ্টার বেশি) সারি হালকাভাবে পরিষ্কার করো। */
function throttle_note_failure(string $email, string $ip): void
{
    if (!throttle_table_exists()) {
        return;
    }
    try {
        $st = db()->prepare('INSERT INTO login_attempts (email, ip, failed_at)
                             VALUES (?, ?, NOW())');
        $st->bind_param('ss', $email, $ip);
        $st->execute();
        $st->close();
        db()->query('DELETE FROM login_attempts WHERE failed_at < DATE_SUB(NOW(), INTERVAL 1 HOUR)');
    } catch (Throwable $e) {
        // লগ লেখা ব্যর্থ হলেও লগইন-উত্তর (401) ঠিক থাকে
    }
}

/** সফল লগইন — ওই IP+ইমেইলের হিসাব মুছে ফেলো (ভুল টাইপের ইতিহাস বহনায় না)। */
function throttle_clear(string $email, string $ip): void
{
    if (!throttle_table_exists()) {
        return;
    }
    try {
        $st = db()->prepare('DELETE FROM login_attempts WHERE email = ? AND ip = ?');
        $st->bind_param('ss', $email, $ip);
        $st->execute();
        $st->close();
    } catch (Throwable $e) {
        //
    }
}
