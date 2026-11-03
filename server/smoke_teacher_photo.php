<?php
/**
 * অস্থায়ী লাইভ-সার্ভার টেস্ট: শিক্ষকের ছবি push_teacher.php → fetch_teacher.php
 * → pull.php (teachers) + 401-পরীক্ষা। শেষে সব ট্রেস মুছে ফেলে।
 * চালানো: php server/smoke_teacher_photo.php
 */
declare(strict_types=1);
$root = dirname(__DIR__);
// মূল ঠিকানা আর্গুমেন্টে দেওয়া যায় (Apache না চললে PHP বিল্ট-ইন সার্ভার ব্যবহার করুন):
//   php -S 127.0.0.1:8099 -t <প্রজেক্ট ডির> & php server/smoke_teacher_photo.php http://127.0.0.1:8099/api/
$base = $argv[1] ?? 'http://localhost/Jamiatussunnah_apps/api/';

// ১) সক্রিয় টোকেন (পরীক্ষার জন্য — কোনো লগইন/পাসওয়ার্ড প্রয়োজন নেই)
$db = new mysqli('127.0.0.1', 'root', '', 'dakhila_camera');
if ($db->connect_error) { exit("DB connect failed: {$db->connect_error}\n"); }
$db->set_charset('utf8mb4');
$tok = $db->query("SELECT token FROM auth_tokens
                   WHERE expires_at > NOW()
                   ORDER BY expires_at DESC LIMIT 1")->fetch_row()[0] ?? '';
if ($tok === '') { exit("no active token\n"); }
echo "token ok\n";

$cls = 'ZZTest';      // পরীক্ষার ক্লাস (পরে মুছে ফেলা হবে)
$frk = '1';
$dir = sys_get_temp_dir() . '/tphoto_' . getmypid();
@mkdir($dir);
// ২) ছোট PNG তৈরি (১×১)
$img = imagecreatetruecolor(24, 24);
imagefill($img, 0, 0, imagecolorallocate($img, 20, 140, 120));
$file = "$dir/photo.png";
imagepng($img, $file);
imagedestroy($img);
$sha = hash_file('sha256', $file);

function push(string $base, string $tok, string $cls, string $frk, string $file): array {
    $ch = curl_init($base . 'push_teacher.php');
    curl_setopt_array($ch, [
        CURLOPT_POST => true, CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 60,
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $tok],
        CURLOPT_POSTFIELDS => [
            'class_name' => $cls, 'forik' => $frk, 'name_bn' => 'পরীক্ষা শিক্ষক',
            'name_en' => 'Test Teacher', 'mobile' => '01700000000',
            'file' => new CURLFile($file, 'image/png', 'photo.png'),
        ],
    ]);
    $out = curl_exec($ch);
    $code = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $err = curl_error($ch);
    curl_close($ch);
    return ['code' => $code, 'body' => (string)$out, 'err' => $err];
}

// ৩) প্রথম আপলোড → skipped:false
$r1 = push($base, $tok, $cls, $frk, $file);
echo "push#1 http={$r1['code']} {$r1['body']}\n";
$j1 = json_decode($r1['body'], true) ?: [];
$okUpload = ($r1['code'] === 200 && !empty($j1['ok']) && empty($j1['skipped']));

// ৪) একই ছবি আবার → skipped:true (ডেডাপ)
$r2 = push($base, $tok, $cls, $frk, $file);
$j2 = json_decode($r2['body'], true) ?: [];
$okDedup = ($r2['code'] === 200 && !empty($j2['skipped'])
    && ($j2['storage_path'] ?? '') === ($j1['storage_path'] ?? 'X'));
echo "push#2 http={$r2['code']} {$r2['body']}\n";

// ৫) ডাউনলোড → sha যাচাই (CURLOPT_HEADER দিয়ে রেসপন্স-হেডারও পড়া হয়)
$ch = curl_init($base . 'fetch_teacher.php?class_name=' . rawurlencode($cls) . '&forik=' . $frk);
curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 60,
    CURLOPT_HEADER => true, CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $tok]]);
$raw = (string)curl_exec($ch);
$code = curl_getinfo($ch, CURLINFO_HTTP_CODE);
$hdrSize = (int)curl_getinfo($ch, CURLINFO_HEADER_SIZE);
curl_close($ch);
$hSha = substr($raw, 0, $hdrSize);
$body = substr($raw, $hdrSize);
preg_match('/X-File-Sha256:\s*([0-9a-fA-F]{64})/i', $hSha, $m);
$hdrSha = $m[1] ?? '';
preg_match('/X-File-Sha256:\s*([0-9a-fA-F]{64})/i', $hSha, $m);
$hdrSha = $m[1] ?? '';
$gotSha = hash('sha256', $body);
$okFetch = ($code === 200 && $gotSha === $sha && $gotSha === strtolower($hdrSha));
echo "fetch http={$code} bytes=" . strlen($body) . " sha_ok=" . ($gotSha === $sha ? 'y' : 'n')
   . " header_sha_ok=" . ($gotSha === strtolower($hdrSha) ? 'y' : 'n') . "\n";
echo "fetch-headers: " . str_replace(["\r\n", "\r"], ' | ', trim($hSha)) . "\n";

// ৬) pull.php-এ teachers আসছে কি না (বিল্ট-ইন সার্ভার মাঝে মাঝে ড্রপ করে — ২ বার চেষ্টা)
$pull = [];
$pullErr = '';
for ($try = 0; $try < 2 && empty($pull); $try++) {
    $ch = curl_init($base . 'pull.php?since=' . rawurlencode(gmdate('Y-m-d H:i:s', time() - 600)));
    curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 90,
        CURLOPT_HTTPHEADER => ['Authorization: Bearer ' . $tok]]);
    $txt = (string)curl_exec($ch);
    $pullErr = curl_error($ch);
    curl_close($ch);
    $pull = json_decode($txt, true) ?: [];
}
$found = false;
foreach (($pull['teachers'] ?? []) as $t) {
    if (($t['class_name'] ?? '') === $cls && ($t['forik'] ?? '') === $frk) $found = true;
}
echo 'pull keys=' . implode(',', array_keys($pull))
   . ' teachers=' . count($pull['teachers'] ?? []) . " our_row=" . ($found ? 'y' : 'n')
   . " err=$pullErr\n";

// ৭) টোকেন ছাড়া → 401
$ch = curl_init($base . 'fetch_teacher.php?class_name=' . rawurlencode($cls) . '&forik=' . $frk);
curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 30]);
curl_exec($ch);
$noAuth = curl_getinfo($ch, CURLINFO_HTTP_CODE);
curl_close($ch);
echo "no-auth http=$noAuth\n";

// ৮) পরিষ্কার: রো ও ফাইল মুছে ফেলা
$st = $db->prepare('DELETE FROM teachers WHERE class_name = ? AND forik = ?');
$st->bind_param('ss', $cls, $frk);
$st->execute();
$path = (string)($j1['storage_path'] ?? '');
$upRoot = dirname(__DIR__) . '/uploads/';
if ($path !== '' && is_file($upRoot . $path)) @unlink($upRoot . $path);
foreach (glob($dir . '/*') ?: [] as $f) @unlink($f);
@rmdir($dir);

$okAll = $okUpload && $okDedup && $okFetch && $found && $noAuth === 401;
echo ($okAll ? "RESULT: PASS\n" : "RESULT: FAIL (upload=$okUpload dedup=$okDedup fetch=$okFetch pull=$found noauth=$noAuth)\n");
