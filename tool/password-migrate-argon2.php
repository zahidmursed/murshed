<?php
/**
 * tool/password-migrate-argon2.php — F2/P0: পাসওয়ার্ড হ্যাশ মাইগ্রেশন।
 *
 * কী করে: `api/config.php`-এর নীতি (argon2id, শুধু হ্যাশ) অনুযায়ী
 * `users.password_hash` আপগ্রেড করে, আর ঐতিহাসিক `password_plain` কলাম
 * নিরাপদে নিঃশেষ (scrub) ও **ড্রপ** করে।
 *
 *   php tool/password-migrate-argon2.php              → অডিট (কিছুই লেখে না)
 *   php tool/password-migrate-argon2.php --apply      → সবার হ্যাশ argon2id (প্লেইন কপি থেকে)
 *   php tool/password-migrate-argon2.php --verify     → প্রত্যেক ইউজারের পাসওয়ার্ড হ্যাশে মিলছে?
 *   php tool/password-migrate-argon2.php --scrub      → password_plain = NULL (আগে ব্যাকআপ)
 *   php tool/password-migrate-argon2.php --verify --drop-column
 *                                                     → NULL-করণ + কলাম DROP (P0 চূড়ান্ত ধাপ)
 *
 * ⚠️ ক্রম নীতি: (১) অডিট — সব ইউজারের হ্যাশ নিজেদের প্লেইন কপির সঙ্গে মিলতে হবে,
 * না মিললে সেই ইউজার লগইনে আটকাবে, তা আগে ঠিক করুন; (২) --apply; (৩) --verify;
 * (৪) --scrub বা সরাসরি --verify --drop-column। কলাম ড্রপের পর নতুন
 * `admin/users.php` আপলোড করা থাকতে হবে (তার SQL আর ওই কলাম পড়ে না)।
 *
 * মাপা তথ্য: এই পিসির PHP ৭.৪.৩৩-এ argon2id চলে; ৬৪ MiB/৪/২ = ~৯০ মি.সে./হ্যাশ।
 */
require __DIR__ . '/../server/api/config.php';

$apply  = in_array('--apply',  $argv, true);
$verify = in_array('--verify', $argv, true);
$scrub  = in_array('--scrub',  $argv, true);
$drop   = in_array('--drop-column', $argv, true);

/** কলামটি এখনো আছে কি না — ড্রপের পরেও টুল চলতে হবে, তাই প্রতিটি কুয়েরি এর ওপর নির্ভরশীল। */
function plain_col_exists(): bool
{
    static $has = null;
    if ($has === null) {
        try {
            $r = db()->query("SHOW COLUMNS FROM users LIKE 'password_plain'");
            $has = $r !== false && $r->num_rows > 0;
        } catch (Throwable $e) {
            $has = false;
        }
    }
    return $has;
}
function plain_sel(): string
{
    return plain_col_exists() ? ', password_plain' : '';
}
function plain_count(): int
{
    if (!plain_col_exists()) return 0;
    return (int)db()->query('SELECT COUNT(*) c FROM users WHERE password_plain IS NOT NULL AND password_plain <> ""')
        ->fetch_assoc()['c'];
}

$algo = pw_algo();
$opts = pw_algo_options();
echo 'config  : PASSWORD_ALGO=' . PASSWORD_ALGO
   . '  resolved=' . ($algo === PASSWORD_ARGON2ID ? 'argon2id' : ($algo === PASSWORD_ARGON2I ? 'argon2i' : 'bcrypt'))
   . '  options=' . json_encode($opts)
   . '  plain_column=' . (plain_col_exists() ? 'আছে' : 'নেই (P0 সম্পন্ন)') . PHP_EOL;

$rows = db()->query('SELECT id, email, full_name, role, password_hash' . plain_sel() . ' FROM users ORDER BY created_at')->fetch_all(MYSQLI_ASSOC);
echo 'users   : ' . count($rows) . PHP_EOL . PHP_EOL;

/** @return array{ok:int,bad:int,noplan:int,argon:int,bcrypt:int,nolabel:int} */
function audit(array $rows): array
{
    $t = ['ok' => 0, 'bad' => 0, 'noplan' => 0, 'argon' => 0, 'bcrypt' => 0, 'nolabel' => 0];
    printf("%-34s %-7s %-9s %-6s %-9s %s\n", 'email', 'role', 'hash', 'plain', 'verify', 'নোট');
    foreach ($rows as $r) {
        $hash  = (string)($r['password_hash'] ?? '');
        $plain = (string)($r['password_plain'] ?? '');
        $a     = pw_algo_of($hash);
        if ($a === 'argon2id' || $a === 'argon2i') $t['argon']++;
        elseif ($a === 'bcrypt') $t['bcrypt']++;
        else $t['nolabel']++;

        if ($hash === '') {
            $v = '-';
            $note = 'হ্যাশ নেই';
            if ($plain === '') { $t['noplan']++; $note = 'হ্যাশও নেই, প্লেইনও নেই — লগইন অসম্ভব'; }
        } elseif ($plain === '') {
            $v = '?';
            $note = 'প্লেইন কপি নেই — পরের লগইনে স্বয়ংক্রিয় আপগ্রেড';
            $t['noplan']++;
            $t['ok']++;
        } else {
            $v = password_verify($plain, $hash) ? 'OK' : 'FAIL';
            $note = $v === 'OK' ? 'মিলছে' : '⚠️ হ্যাশ প্লেইন কপির সঙ্গে মেলে না — এই ইউজার আটকাবে!';
            if ($v === 'OK') $t['ok']++; else $t['bad']++;
        }
        printf("%-34s %-7s %-9s %-6s %-9s %s\n",
            $r['email'], $r['role'], $a, $plain === '' ? 'নেই' : 'আছে', $v, $note);
    }
    echo PHP_EOL . 'সারসংক্ষেপ: verify_ok=' . $t['ok']
       . ' verify_fail=' . $t['bad']
       . ' প্লেইন-নেই=' . $t['noplan']
       . ' argon=' . $t['argon'] . ' bcrypt=' . $t['bcrypt'] . ' অন্য=' . $t['nolabel'] . PHP_EOL;
    return $t;
}

$tally = audit($rows);

/**
 * ব্যবহারকারীর হ্যাশ + (থাকলে) প্লেইন কপি `_db_backup/`-এ SQL রোলব্যাক ফাইলে
 * তোলে। রুটের `.htaccess` `.sql` ব্লক করে (মাপা: ৪০৩), তবু ফাইলটিতে
 * মানুষ-পাঠ্য পাসওয়ার্ড থাকে — ইন্টারনেটে/ক্লাউডে পাঠাবেন না।
 */
function backup_users(string $tag): string
{
    $dir  = __DIR__ . '/../_db_backup';
    if (!is_dir($dir)) { mkdir($dir, 0775, true); }
    $file = $dir . '/users-' . $tag . '-' . date('Ymd-His') . '.sql';
    $hasPlain = plain_col_exists();
    $rows = db()->query('SELECT id, email, role, password_hash' . plain_sel() . ' FROM users')->fetch_all(MYSQLI_ASSOC);
    $out  = "-- F2 পাসওয়ার্ড মাইগ্রেশনের {$tag} ব্যাকআপ (" . date('Y-m-d H:i:s') . ")\n"
          . "-- রোলব্যাক: এই ফাইলের UPDATE গুলো mysql-তে চালান।\n";
    if ($hasPlain) {
        $out .= "-- সতর্কতা: password_plain কলামের মান এখানে আছে (রোলব্যাকের জন্য দরকার)।\n";
    }
    foreach ($rows as $r) {
        $out .= "UPDATE users SET password_hash='"
              . db()->real_escape_string((string)$r['password_hash']) . "'";
        if ($hasPlain) {
            $out .= ", password_plain='"
                  . db()->real_escape_string((string)($r['password_plain'] ?? '')) . "'";
        }
        $out .= " WHERE id='" . db()->real_escape_string((string)$r['id']) . "';\n";
    }
    file_put_contents($file, $out);
    @chmod($file, 0660);
    printf('ব্যাকআপ (%s): %s — %d সারি, %d বাইট' . PHP_EOL,
        $tag, $file, count($rows), filesize($file));
    return $file;
}

if (!$apply && !$verify && !$scrub && !$drop) {
    echo PHP_EOL . ($tally['bad'] === 0
        ? 'AUDIT_PASS — হ্যাশ-ভিত্তিক লগইনে যাওয়া নিরাপদ। পরের ধাপ: --apply' . PHP_EOL
        : 'AUDIT_FAIL — ' . $tally['bad'] . 'টি ইউজারের হ্যাশ প্লেইন কপির সঙ্গে মেলে না; --apply চালান (সেগুলোও ঠিক করে দেবে)' . PHP_EOL);
    exit($tally['bad'] === 0 ? 0 : 1);
}

if ($apply) {
    echo PHP_EOL . '--- --apply: argon2id-এ উঠানো হচ্ছে ---' . PHP_EOL;
    // হ্যাশ লেখার আগে পুরো users-এর হ্যাশ+প্লেইন কপি ব্যাকআপ (রোলব্যাক-যোগ্য)
    backup_users('pre-apply');
    $st = db()->prepare('UPDATE users SET password_hash = ? WHERE id = ?');
    $done = 0; $skipped = 0; $fail = 0; $nocopy = 0;
    $ms = microtime(true);
    foreach ($rows as $r) {
        $plain = (string)($r['password_plain'] ?? '');
        $hash  = (string)($r['password_hash'] ?? '');
        if ($plain === '') {
            // প্লেইন কপি নেই → পাসওয়ার্ড জানা যায় না; pw_check() পরের লগইনে আপগ্রেড করবে
            if ($hash !== '' && !pw_needs_upgrade($hash)) { $skipped++; continue; }
            $nocopy++;
            printf("%-34s SKIP (প্লেইন কপি নেই — পরের লগইনে আপগ্রেড হবে)\n", $r['email']);
            continue;
        }
        // আগে যাচাই: পুরোনো হ্যাশ প্লেইন কপির সঙ্গে মেলে কি না (না মিললেও এটিই সত্য)
        $new = pw_store($plain)['hash'];
        if (!password_verify($plain, $new)) { $fail++; printf("%-34s FAIL (নতুন হ্যাশ মেলেনি)\n", $r['email']); continue; }
        $uid = (string)$r['id'];
        $st->bind_param('ss', $new, $uid);
        $st->execute();
        $done++;
        printf("%-34s UPGRADED %s -> %s (যাচাই OK)\n", $r['email'], pw_algo_of($hash), pw_algo_of($new));
    }
    $st->close();
    printf('apply: upgraded=%d already_current=%d plain-নেই=%d fail=%d  সময়=%dms' . PHP_EOL,
        $done, $skipped, $nocopy, $fail, (int)round((microtime(true) - $ms) * 1000));
    if ($fail > 0) { echo 'APPLY_FAIL' . PHP_EOL; exit(1); }
}

if ($verify) {
    echo PHP_EOL . '--- --verify: pw_check()-এর আসল পথ দিয়ে (হ্যাশ-ভিত্তিক) ---' . PHP_EOL;
    $fresh = db()->query('SELECT id, email, role, password_hash' . plain_sel() . ' FROM users')->fetch_all(MYSQLI_ASSOC);
    $ok = 0; $bad = 0; $unknown = 0;
    foreach ($fresh as $r) {
        $plain = (string)($r['password_plain'] ?? '');
        if ($plain === '') { $unknown++; printf("%-34s UNKNOWN (প্লেইন কপি নেই — পরীক্ষা করা যায় না)\n", $r['email']); continue; }
        $good = pw_check($r, $plain);
        $wrong = pw_check($r, $plain . 'x');   // ভুল পাসওয়ার্ড অবশ্যই প্রত্যাখ্যান
        if ($good && !$wrong) { $ok++; printf("%-34s PASS (algo=%s)\n", $r['email'], pw_algo_of((string)$r['password_hash'])); }
        else { $bad++; printf("%-34s FAIL (good=%d wrong_accepted=%d)\n", $r['email'], (int)$good, (int)!$wrong); }
    }
    printf('verify: pass=%d fail=%d অ-পরীক্ষিত=%d' . PHP_EOL, $ok, $bad, $unknown);
    if ($bad > 0) { echo 'VERIFY_FAIL — --scrub এখন ধরবেন না' . PHP_EOL; exit(1); }
}

if ($scrub) {
    if (!$verify) {
        echo PHP_EOL . '⚠️ --scrub-এর আগে --verify পাস করা জরুরি (একসাথে দিলেই চলবে: --verify --scrub)' . PHP_EOL;
        exit(1);
    }
    if (!plain_col_exists()) {
        echo PHP_EOL . 'SCRUB_SKIP — password_plain কলাম আগেই নেই (P0 সম্পন্ন)' . PHP_EOL;
    } else {
        $withPlain = plain_count();
        backup_users('pre-scrub');

        db()->query('UPDATE users SET password_plain = NULL WHERE password_plain IS NOT NULL');
        $left = plain_count();
        printf('scrub: আগে_প্লেইন_সারি=%d এখন_বাকি=%d' . PHP_EOL, $withPlain, $left);
        echo $left === 0
            ? 'SCRUB_DONE — ডেটাবেসে আর কোনো মানুষ-পাঠ্য পাসওয়ার্ড নেই। চূড়ান্ত ধাপ: --verify --drop-column' . PHP_EOL
            : 'SCRUB_PARTIAL — ' . $left . 'টি সারি বাকি (আবার চালান)' . PHP_EOL;
    }
}

if ($drop) {
    if (!$verify) {
        echo PHP_EOL . '⚠️ --drop-column-এর আগে --verify পাস করা জরুরি (--verify --drop-column)' . PHP_EOL;
        exit(1);
    }
    if (!plain_col_exists()) {
        echo PHP_EOL . 'DROP_SKIP — password_plain কলাম আগেই নেই (P0 সম্পন্ন)' . PHP_EOL;
    } elseif (plain_count() > 0) {
        echo PHP_EOL . 'DROP_REFUSED — কলামে এখনো প্লেইন কপি আছে; আগে --verify --scrub চালান' . PHP_EOL;
        exit(1);
    } else {
        backup_users('pre-drop');
        try {
            db()->query('ALTER TABLE users DROP COLUMN password_plain');
            echo PHP_EOL . 'DROP_DONE — users.password_plain সরানো হয়েছে; এখন পাসওয়ার্ড শুধুই হ্যাশ।' . PHP_EOL;
        } catch (Throwable $e) {
            echo PHP_EOL . 'DROP_FAIL — ' . $e->getMessage() . PHP_EOL;
            exit(1);
        }
    }
}

echo PHP_EOL . 'END' . PHP_EOL;
