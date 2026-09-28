<?php
/**
 * admin/teacher_upload.php — ডকুমেন্ট-আমন্ত্রণের পাবলিক আপলোড-পেজ (অ্যাডমিন লগইন লাগে না)।
 *
 * শিক্ষক `?k=<টোকেন>` লিংক খুলে নিজের ফোন থেকেই ছবি/ভোটার আইডি/ফরম পাঠান।
 * ফল `push_teacher_doc.php`/`push_teacher.php`-এর হুবহু একই জায়গায় জমা হয়,
 * তাই অ্যাপ ও ওয়েব-প্যানেল দুটোই একই ফল দেখায়।
 *
 * নিরাপত্তা —
 *  * শুধু বৈধ টোকেন (ও মেয়াদ) — লিংক ছাড়া কিছুই খোলে না।
 *  * CSRF: GET-এ সেশনে টোকেনের hash রাখা হয়, POST-এ মিলিয়ে দেখা হয়।
 *  * ফাইলের ধরন magic-byte দিয়ে যাচাই; নাম server-নির্ধারিত।
 *  * এক লিংকে সর্বোচ্চ INVITE_MAX_UPLOADS বার; প্রতিবার IP ও সময় রেখে দেওয়া হয়।
 */
declare(strict_types=1);

session_start();
require_once __DIR__ . '/_guard.php';      // db(), h(), UPLOAD_DIR
require_once __DIR__ . '/_invite_lib.php';

$token = trim((string)($_GET['k'] ?? $_POST['k'] ?? ''));
$inv   = $token === '' ? null : invite_find($token);
$err   = '';
$done  = [];

/** সাধারণ পেজের HTML (অ্যাডমিন-চেলস নয় — এটি শিক্ষকের পেজ)। */
function up_head(string $title): void
{ ?>
<!doctype html>
<html lang="bn">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title><?= h($title) ?></title>
<style>
  :root { --ink:#16232b; --mut:#5c6f79; --line:#d8e2e0; --card:#fff;
          --teal:#0f766e; --teal2:#26a69a; --bg:#f2f6f5; }
  * { box-sizing: border-box; }
  body { margin:0; background:var(--bg); color:var(--ink);
         font-family: system-ui, "Segoe UI", sans-serif; line-height:1.55; }
  .wrap { max-width: 560px; margin: 0 auto; padding: 18px 14px 48px; }
  .top { background: var(--teal); color:#fff; padding: 16px 14px; text-align:center; }
  .top h1 { margin:0; font-size:18px; }
  .top p { margin:4px 0 0; font-size:13px; opacity:.9; }
  .card { background:var(--card); border:1px solid var(--line);
          border-radius:14px; padding:14px; margin-top:12px; }
  .who { font-size:17px; font-weight:600; }
  .who small { display:block; font-weight:400; font-size:13px; color:var(--mut); }
  .slot { display:flex; gap:10px; align-items:center; flex-wrap:wrap;
          padding:10px 0 4px; border-top:1px dashed var(--line); }
  .slot:first-of-type { border-top:0; }
  .slot b { flex:0 0 92px; }
  .slot .hint { flex:1; font-size:12px; color:var(--mut); }
  .badge { font-size:12px; padding:2px 8px; border-radius:20px;
           background:#e6f4f1; color:var(--teal); }
  .badge.off { background:#f2f4f4; color:var(--mut); }
  form { display:flex; gap:8px; align-items:center; flex-wrap:wrap;
         padding: 6px 0 12px; }
  button { font: inherit; cursor:pointer; border-radius:10px; padding:9px 14px;
           border:1px solid var(--teal2); background:var(--teal2); color:#fff; }
  input[type=file] { max-width:100%; font-size:13px; }
  .ok { background:#e7f7ef; border:1px solid #9dd9bd; color:#12633f;
        padding:10px 12px; border-radius:10px; margin-top:10px; font-size:14px; }
  .bad { background:#fdecec; border:1px solid #e7a2a2; color:#8f2323;
         padding:10px 12px; border-radius:10px; margin-top:10px; font-size:14px; }
  .foot { text-align:center; color:var(--mut); font-size:12px; margin-top:18px; }
  @media print { body { background:#fff; } .top { background:#fff; color:#000;
    border-bottom:2px solid #000; } }
</style>
</head>
<body>
<div class="top">
  <h1>দাখিলা ক্যামেরা · শিক্ষক ডকুমেন্ট</h1>
  <p>নিচের ছবিগুলো বেছে নিন — অ্যাপ বা লগইন লাগে না</p>
</div>
<div class="wrap">
<?php }

function up_foot(): void
{ ?>
  <p class="foot">আপনার ছবি সরাসরি মাদ্রাসার সার্ভারে জমা হয়। সমস্যা হলে অফিসে জানান।</p>
</div>
</body>
</html>
<?php }


// ------------------------------------------------------------------ গেট ----
if ($inv === null) {
    up_head('লিংকটি কাজ করছে না');
    echo '<div class="wrap"><div class="bad">'
       . 'এই লিংকটি আর কাজ করছে না (মেয়াদ শেষ বা বাতিল হয়েছে)।<br>'
       . 'অফিসে জানালে নতুন লিংক দেওয়া হবে।</div></div>';
    up_foot();
    exit;
}

$className = (string)$inv['class_name'];
$forik     = (string)$inv['forik'];

$st = db()->prepare('SELECT name_bn, name_en, photo_path FROM teachers
                     WHERE class_name = ? AND forik = ? LIMIT 1');
$st->bind_param('ss', $className, $forik);
$st->execute();
$t = $st->get_result()->fetch_assoc() ?: [];
$st->close();
$teacherName = (string)($t['name_bn'] ?: ($t['name_en'] ?? 'শিক্ষক'));

// প্রতি স্লট জমা হয়েছে কি না
$docMap = invite_docs_map();
$key    = $className . "\x1f" . $forik;
$status = ['PHOTO' => !empty($t['photo_path'])];
foreach (invite_slots() as $slot => $meta) {
    if ($slot !== 'PHOTO') {
        $status[$slot] = !empty($docMap[$key][$slot]['storage_path']);
    }
}

// ------------------------------------------------------------------ পোস্ট ----
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    // CSRF: GET-এ বসানো সেশন-হ্যাশের সাথে POST-এর টোকেন-হ্যাশ মিলতে হবে
    $sess = isset($_SESSION['invite_csrf']) ? (string)$_SESSION['invite_csrf'] : '';
    if ($sess === '' || !hash_equals($sess, hash('sha256', $token))) {
        $err = 'সেশন শেষ হয়ে গেছে। পেজটি একবার রিফ্রেশ করে আবার চেষ্টা করুন।';
    } elseif ((int)$inv['used_count'] >= INVITE_MAX_UPLOADS) {
        $err = 'এই লিংকের আপলোড-সীমা শেষ হয়েছে। অফিসে জানান।';
    } else {
        $slot = strtoupper(trim((string)($_POST['slot'] ?? '')));
        $file = $_FILES['file'] ?? null;
        $meta = invite_slot_valid($slot) ? invite_slots()[$slot] : null;
        if ($meta === null) {
            $err = 'স্লট ঠিক নেই।';
        } elseif (!$file || ($file['error'] ?? UPLOAD_ERR_NO_FILE) !== UPLOAD_ERR_OK) {
            $err = 'কোনো ফাইল বাছাই করা হয়নি।';
        } elseif ((int)$file['size'] > $meta[2]) {
            $err = 'ফাইলটি বেশি বড় (সীমা ' . round($meta[2] / 1048576, 1) . ' MB)।';
        } else {
            $finfo = new finfo(FILEINFO_MIME_TYPE);
            $mime  = (string)$finfo->file($file['tmp_name']);
            if (!in_array($mime, $meta[1], true)) {
                $err = $slot === 'FORM'
                    ? 'ফরমে JPG/PNG/PDF গ্রহণযোগ্য।'
                    : 'এখানে শুধু JPG বা PNG চলবে।';
            } else {
                $r = invite_store_file($inv, $slot, $file, $mime);
                if (!empty($r['ok'])) {
                    $done[] = $r['label'] . (!empty($r['skipped']) ? ' (আগেই জমা ছিল)' : '');
                    $status[$slot] = true;
                } else {
                    $err = (string)$r['msg'];
                }
            }
        }
    }
    $ip = substr((string)($_SERVER['REMOTE_ADDR'] ?? ''), 0, 45);
    $st = db()->prepare('UPDATE teacher_invites
                         SET used_count = used_count + 1, last_used_at = NOW(), used_ip = ?
                       WHERE token = ?');
    $st->bind_param('ss', $ip, $token);
    $st->execute();
    $st->close();
}

// POST-এর পরও সেশনে হ্যাশ থাকতে হয় (পেজ খোলার সময় বসানো)
$sessHash = hash('sha256', $token);
if (!isset($_SESSION['invite_csrf']) || !hash_equals((string)$_SESSION['invite_csrf'], $sessHash)) {
    $_SESSION['invite_csrf'] = $sessHash;
}

// ------------------------------------------------------------------ HTML ----
up_head('শিক্ষক ডকুমেন্ট');
?>
<div class="wrap">
  <div class="card">
    <div class="who"><?= h($teacherName) ?>
      <small><?= h($className) ?><?= $forik !== '' ? ' · ফরিক ' . h($forik) : '' ?></small>
    </div>
  </div>

  <?php foreach ($done as $d): ?>
    <div class="ok">✓ <?= h($d) ?> জমা হয়েছে।</div>
  <?php endforeach; ?>
  <?php if ($err !== ''): ?>
    <div class="bad"><?= h($err) ?></div>
  <?php endif; ?>

  <div class="card">
    <?php foreach (invite_slots() as $slot => [$label, $allowed, $maxBytes]): ?>
      <div class="slot">
        <b><?= h($label) ?></b>
        <span class="badge<?= $status[$slot] ? '' : ' off' ?>">
          <?= $status[$slot] ? '✓ জমা হয়েছে' : 'বাকি' ?>
        </span>
        <span class="hint">
          <?= $slot === 'FORM' ? 'JPG/PNG/PDF' : 'JPG/PNG' ?> · সর্বোচ্চ <?= round($maxBytes / 1048576, 1) ?> MB
        </span>
      </div>
      <form method="post" enctype="multipart/form-data">
        <input type="hidden" name="k" value="<?= h($token) ?>">
        <input type="hidden" name="slot" value="<?= h($slot) ?>">
        <input type="file" name="file"
               accept="image/*<?= $slot === 'FORM' ? ',application/pdf' : '' ?>"
               <?= $slot === 'FORM' ? '' : 'capture="environment"' ?> required>
        <button type="submit"><?= $status[$slot] ? 'নতুন করে পাঠান' : 'পাঠান' ?></button>
      </form>
    <?php endforeach; ?>
  </div>
  <p class="foot">সব জমা হলে অফিসকে জানাবেন — লিংক আর কাজে লাগবে না।</p>
</div>
<?php up_foot();
