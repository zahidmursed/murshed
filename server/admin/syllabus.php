<?php
/**
 * admin/syllabus.php — পাঠ্যসূচি (সিলেবাস) ব্যবস্থাপনা: ক্লাসভিত্তিক PDF আপলোড।
 *
 *   GET  syllabus.php                  → সব ক্লাসের পাঠ্যসূচি-তালিকা + আপলোড ফর্ম
 *   POST syllabus.php (multipart)      → act=upload | delete
 *
 * নীতি:
 *   * ফাইল `uploads/syllabus/`-এ, নাম **সার্ভার-নির্ধারিত** (sha256-ভিত্তিক) —
 *     ব্যবহারকারীর দেওয়া নাম কখনো ডিস্কে যায় না (traversal/ওভাররাইট আটকায়)।
 *   * একই ক্লাস+ফরিকে দ্বিতীয় আপলোড = **প্রতিস্থাপন** (পুরনো ফাইল ডিস্ক থেকে
 *     মুছে যায়) — UNIQUE(scope_key) এটাই নিশ্চিত করে।
 *   * MIME magic-byte দিয়ে যাচাই (শুধু application/pdf), সীমা ২০MB।
 *   * অ্যাপের জন্য API: `api/syllabus_list.php` + `api/syllabus_download.php`।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';

$user = require_admin_panel();
$db = db();

const SYLLABUS_MAX_BYTES = 20 * 1024 * 1024;   // ২০MB

/** UNIQUE-কী: একই ক্লাস+ফরিকে একটাই ফাইল। */
function syllabus_scope_key(string $className, string $forik): string
{
    return $className . '|' . $forik;
}

/** ফাইলের নিরাপদ ডিরেক্টরি (uploads/syllabus/) — না থাকলে বানায়। */
function syllabus_dir(): ?string
{
    $root = realpath(UPLOAD_DIR);
    if ($root === false) {
        @mkdir(UPLOAD_DIR, 0755, true);
        $root = realpath(UPLOAD_DIR);
    }
    if ($root === false) {
        return null;
    }
    $dir = $root . '/syllabus';
    if (!is_dir($dir) && !@mkdir($dir, 0755, true) && !is_dir($dir)) {
        return null;
    }
    return $dir;
}

// ------------------------------------------------------------- POST হ্যান্ডলার
//
// **নিরাপদ মোড়ক:** `api/config.php`-এ `mysqli_report(MYSQLI_REPORT_ERROR |
// MYSQLI_REPORT_STRICT)` আছে — অর্থাৎ DB ত্রুটি **exception ছোড়ে**, `false`
// ফেরে না। ধরা না-পড়লে সেটি fatal হয়ে 500 দেখায় (ব্যবহারকারী কারণ জানে না)।
// তাই পুরো ব্লকটি try/catch-এ মুড়ে দিই: যেকোনো DB সমস্যায় ফ্ল্যাশ-বার্তা
// দিয়ে ফর্মে ফেরত, আর বিস্তারিত error_log-এ (ব্যবহারকারীকে দেখানো হয় না)।
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
  try {
    csrf_verify();
    $act = (string)($_POST['act'] ?? '');

    if ($act === 'delete') {
        $id = (int)($_POST['id'] ?? 0);
        if ($id > 0) {
            $st = $db->prepare('SELECT storage_path FROM syllabus_files WHERE id = ? LIMIT 1');
            $st->bind_param('i', $id);
            $st->execute();
            $row = $st->get_result()->fetch_assoc();
            $st->close();
            if ($row) {
                $abs = upload_abs_path((string)$row['storage_path']);
                $st = $db->prepare('DELETE FROM syllabus_files WHERE id = ?');
                $st->bind_param('i', $id);
                $st->execute();
                $st->close();
                if ($abs !== null) {
                    @unlink($abs);
                }
                flash('✓ পাঠ্যসূচি মুছে ফেলা হয়েছে।');
            } else {
                flash('পাঠ্যসূচিটি পাওয়া যায়নি।', 'err');
            }
        }
        redirect('syllabus.php');
    }

    if ($act === 'upload') {
        $className = trim((string)($_POST['class_name'] ?? ''));
        $forik     = trim((string)($_POST['forik_no'] ?? ''));
        $title     = trim((string)($_POST['title'] ?? ''));
        $file      = $_FILES['pdf_file'] ?? null;

        if ($className === '' || mb_strlen($className) > 150) {
            flash('শ্রেণি নির্বাচন করা আবশ্যক।', 'err');
            redirect('syllabus.php');
        }
        if (mb_strlen($forik) > 32 || mb_strlen($title) > 190) {
            flash('ফরিক বা শিরোনাম নির্ধারিত সীমার চেয়ে বড়।', 'err');
            redirect('syllabus.php');
        }
        if (!is_array($file) || ($file['error'] ?? UPLOAD_ERR_NO_FILE) !== UPLOAD_ERR_OK) {
            flash('একটি PDF ফাইল বেছে নিন।', 'err');
            redirect('syllabus.php');
        }
        if ((int)$file['size'] > SYLLABUS_MAX_BYTES) {
            flash('ফাইলটি ২০MB-র ছোট হতে হবে।', 'err');
            redirect('syllabus.php');
        }
        $mime = (string)(new finfo(FILEINFO_MIME_TYPE))->file($file['tmp_name']);
        if ($mime !== 'application/pdf') {
            flash('কেবল PDF ফাইল গ্রহণযোগ্য।', 'err');
            redirect('syllabus.php');
        }

        $dir = syllabus_dir();
        if ($dir === null) {
            flash('আপলোড-ফোল্ডার তৈরি করা যায়নি (অনুমতি দেখুন)।', 'err');
            redirect('syllabus.php');
        }

        $sha  = hash_file('sha256', $file['tmp_name']);
        $name = $sha . '.pdf';                 // সার্ভার-নির্ধারিত, নিরাপদ
        $absNew = $dir . '/' . $name;
        $relNew = 'syllabus/' . $name;

        if (!move_uploaded_file($file['tmp_name'], $absNew)) {
            flash('ফাইল সেভ করা যায়নি।', 'err');
            redirect('syllabus.php');
        }

        $scope = syllabus_scope_key($className, $forik);

        // পুরনো ফাইলের পথ (প্রতিস্থাপনে ডিস্ক থেকে মুছতে)
        $st = $db->prepare('SELECT id, storage_path FROM syllabus_files WHERE scope_key = ? LIMIT 1');
        $st->bind_param('s', $scope);
        $st->execute();
        $old = $st->get_result()->fetch_assoc();
        $st->close();

        $size = (int)$file['size'];
        $uid  = (string)($user['id'] ?? '');
        $sql = 'INSERT INTO syllabus_files
                  (class_name, forik_no, scope_key, title, storage_path,
                   mime_type, file_size, file_sha256, uploaded_by, uploaded_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NOW())
                ON DUPLICATE KEY UPDATE
                  class_name   = VALUES(class_name),
                  forik_no     = VALUES(forik_no),
                  title        = VALUES(title),
                  storage_path = VALUES(storage_path),
                  mime_type    = VALUES(mime_type),
                  file_size    = VALUES(file_size),
                  file_sha256  = VALUES(file_sha256),
                  uploaded_by  = VALUES(uploaded_by),
                  uploaded_at  = VALUES(uploaded_at)';
        // টাইপ-স্ট্রিং সাবধানে: ৯টি প্যারামিটার = ৯টি অক্ষর।
        // `class_name s, forik_no s, scope_key s, title s, storage_path s,
        //  mime_type s, file_size i, file_sha256 s, uploaded_by s`
        // ⚠️ শেষে `i` হলে `uploaded_by` (UUID) সংখ্যায় রূপান্তরিত হয়ে `0`
        // হয় → FK (uploaded_by → users.id) ব্যর্থ → 500। তাই `ssssssiss`।
        $st = $db->prepare($sql);
        $st->bind_param('ssssssiss', $className, $forik, $scope, $title,
            $relNew, $mime, $size, $sha, $uid);
        $st->execute();
        $st->close();

        // পুরনো ফাইল সরানো — তবে নতুনটাই যদি আগের পথ হয়, ছোঁব না
        if ($old && (string)$old['storage_path'] !== $relNew) {
            $oldAbs = upload_abs_path((string)$old['storage_path']);
            if ($oldAbs !== null) {
                @unlink($oldAbs);
            }
        }

        flash($old ? '✓ পাঠ্যসূচি বদলে দেওয়া হয়েছে।' : '✓ নতুন পাঠ্যসূচি যোগ হয়েছে।');
        redirect('syllabus.php');
    }

    flash('অজানা অনুরোধ।', 'err');
    redirect('syllabus.php');
  } catch (Throwable $e) {
    // ব্যবহারকারীকে সংক্ষিপ্ত বার্তা; আসল কারণ শুধু লগে (পাথ/SQL ফাঁস নয়)
    error_log('[syllabus] ' . $e->getMessage());
    flash('সংরক্ষণ করা যায়নি — সার্ভার-ত্রুটি। একটু পরে আবার চেষ্টা করুন।', 'err');
    redirect('syllabus.php');
  }
}

// -------------------------------------------------------------- ডেটা আনা
//
// **প্রতিরক্ষামূলক পড়া:** টেবিল/কলাম না-থাকলে `$db->query()` `false` ফেরে,
// আর `false->fetch_assoc()` হলো fatal error → পেজ 500 দেখায় (ব্যবহারকারী
// কিছুই বুঝতে পারে না)। তাই প্রতিটি কোয়েরি আলাদা করে যাচাই করি: ব্যর্থ হলে
// খালি ফল নিয়ে এগোই, আর `$dbErrors`-এ কারণ জমা রাখি — পরে পেজের উপরে
// স্পষ্ট বার্তা দেখানো হয়। মাইগ্রেশন চালানোর আগেও পেজ খোলে, ভাঙে না।
$dbErrors = [];

/** ব্যর্থ-সহায়ক কোয়েরি: সফল হলে resultset, নাহলে null + কারণ জমা। */
$safeQuery = static function (string $label, string $sql) use ($db, &$dbErrors) {
    $res = @$db->query($sql);
    if ($res === false) {
        $dbErrors[$label] = $db->error;
        return null;
    }
    return $res;
};

$classes = [];
$res = $safeQuery('students', "SELECT DISTINCT class_name FROM students
                    WHERE deleted_at IS NULL AND class_name <> ''
                    ORDER BY " . sql_class_order('class_name'));
if ($res !== null) {
    while ($r = $res->fetch_assoc()) {
        $classes[] = (string)$r['class_name'];
    }
}
// রুটিনে থাকা ক্লাসও (ছাত্র-তালিকায় না-থাকলেও) — ড্রপডাউনে রাখা দরকার
$res = $safeQuery('class_routines', "SELECT DISTINCT class_name FROM class_routines
                    WHERE class_name <> '' ORDER BY " . sql_class_order('class_name'));
if ($res !== null) {
    while ($r = $res->fetch_assoc()) {
        if (!in_array($r['class_name'], $classes, true)) {
            $classes[] = (string)$r['class_name'];
        }
    }
}
// দুটো সোর্স মিলিয়ে একসাথে — লেভেল-ক্রমে সাজানো (বর্ণানুক্রমে নয়)
$lvlOf = class_level_map();
usort($classes, static function ($a, $b) use ($lvlOf) {
    $la = $lvlOf[$a] ?? PHP_INT_MAX;
    $lb = $lvlOf[$b] ?? PHP_INT_MAX;
    return $la <=> $lb ?: strcmp((string)$a, (string)$b);
});

$foriks = [];
$res = $safeQuery('foriks', "SELECT DISTINCT forik_no FROM (
                     SELECT forik_no FROM students
                      WHERE deleted_at IS NULL AND forik_no <> ''
                     UNION
                     SELECT forik_no FROM class_routines WHERE forik_no <> ''
                   ) t ORDER BY CAST(forik_no AS UNSIGNED), forik_no");
if ($res !== null) {
    while ($r = $res->fetch_assoc()) {
        $foriks[] = (string)$r['forik_no'];
    }
}

$items = [];
$res = $safeQuery('syllabus_files', 'SELECT id, class_name, forik_no, title, storage_path,
                          file_size, uploaded_at
                     FROM syllabus_files
                    ORDER BY ' . sql_class_forik_order('class_name', 'forik_no'));
if ($res !== null) {
    while ($r = $res->fetch_assoc()) {
        $items[] = $r;
    }
}

// টেবিলটাই নেই → আপলোড ফর্ম দেখানো অর্থহীন (জমা দিলে ব্যর্থ হবে)। তাই
// স্পষ্ট নির্দেশ দেখিয়ে থামি — 500 নয়।
$missingTable = isset($dbErrors['syllabus_files']);

layout_header('পাঠ্যসূচি', $user);

if ($dbErrors !== []) {
    echo '<div class="panel" style="border-left:4px solid #c62828;'
        . 'background:#ffebee;padding:12px 16px;margin-bottom:16px">';
    echo '<b>ডেটাবেজে সমস্যা — পাঠ্যসূচি ঠিকমতো চলবে না।</b><ul style="margin:8px 0 0 18px">';
    foreach ($dbErrors as $label => $err) {
        echo '<li><code>' . h($label) . '</code> — ' . h($err) . '</li>';
    }
    echo '</ul>';
    if ($missingTable) {
        echo '<p style="margin:10px 0 0">সমাধান: <code>syllabus_files</code> টেবিলটি নেই। '
            . 'একবার এই মাইগ্রেশন চালান —<br>'
            . '<code>mysql -u root dakhila_camera &lt; tool/deploy/migration-syllabus-20261210.sql</code>'
            . '<br>অথবা phpMyAdmin → Import → <code>tool/deploy/migration-syllabus-20261210.sql</code>'
            . '</p>';
    }
    echo '</div>';
}

if ($missingTable) {
    echo '<p class="muted">টেবিল যোগ করার পরে এই পেজ রিফ্রেশ করুন।</p>';
    layout_footer();
    exit;
}

?>
<h2>পাঠ্যসূচি (সিলেবাস)</h2>
<p class="muted">
  প্রতি শ্রেণির (চাইলে ফরিক-ভিত্তিকও) পাঠ্যসূচি PDF আপলোড করুন — অ্যাপের
  <b>পাঠ্যসূচি</b> স্ক্রিন থেকে শিক্ষক ও অভিভাবক সেটি দেখতে ও নামাতে পারবেন।
  একই শ্রেণি+ফরিকে আবার আপলোড করলে পুরনোটি <b>প্রতিস্থাপিত</b> হবে।
</p>

<section class="panel" style="margin-bottom:18px">
  <h3>নতুন আপলোড / প্রতিস্থাপন</h3>
  <form method="post" enctype="multipart/form-data"
        style="display:grid;gap:10px;max-width:620px">
    <?= csrf_field() ?>
    <input type="hidden" name="act" value="upload">

    <label>শ্রেণি <span class="muted">(আবশ্যক)</span>
      <input type="text" name="class_name" list="syllabus-classes"
             placeholder="যেমন: হিফয সবকী" required maxlength="150">
      <datalist id="syllabus-classes">
        <?php foreach ($classes as $c): ?>
          <option value="<?= h($c) ?>"></option>
        <?php endforeach; ?>
      </datalist>
    </label>

    <label>ফরিক <span class="muted">(ঐচ্ছিক — খালি রাখলে পুরো শ্রেণির জন্য)</span>
      <input type="text" name="forik_no" list="syllabus-foriks"
             placeholder="যেমন: 3" maxlength="32">
      <datalist id="syllabus-foriks">
        <?php foreach ($foriks as $f): ?>
          <option value="<?= h($f) ?>"></option>
        <?php endforeach; ?>
      </datalist>
    </label>

    <label>শিরোনাম <span class="muted">(ঐচ্ছিক — তালিকায় দেখাবে)</span>
      <input type="text" name="title" placeholder="যেমন: ২০২৭ শিক্ষাবর্ষের সিলেবাস"
             maxlength="190">
    </label>

    <label>PDF ফাইল <span class="muted">(সর্বোচ্চ ২০MB)</span>
      <input type="file" name="pdf_file" accept="application/pdf" required>
    </label>

    <div><button type="submit">আপলোড করুন</button></div>
  </form>
</section>

<h3>সংরক্ষিত পাঠ্যসূচি (<?= count($items) ?>)</h3>
<?php if ($items === []): ?>
  <p class="muted">এখনো কোনো পাঠ্যসূচি আপলোড করা হয়নি।</p>
<?php else: ?>
<table class="tdocs">
  <thead>
    <tr>
      <th>শ্রেণি</th><th>ফরিক</th><th>শিরোনাম</th>
      <th>সাইজ</th><th>আপলোড</th><th></th>
    </tr>
  </thead>
  <tbody>
  <?php foreach ($items as $it):
      $size = (int)$it['file_size'];
      $sizeTxt = $size >= 1048576
          ? number_format($size / 1048576, 1) . ' MB'
          : number_format(max(1, (int)round($size / 1024))) . ' KB'; ?>
    <tr>
      <td class="nm"><?= h((string)$it['class_name']) ?></td>
      <td class="mono"><?= $it['forik_no'] !== '' ? h((string)$it['forik_no']) : '—' ?></td>
      <td><?= $it['title'] !== '' ? h((string)$it['title']) : '<span class="muted">—</span>' ?></td>
      <td class="mono"><?= h($sizeTxt) ?></td>
      <td class="mono"><?= h(substr((string)$it['uploaded_at'], 0, 16)) ?></td>
      <td>
        <a class="btn ghost" target="_blank" rel="noopener"
           href="syllabus_view.php?id=<?= (int)$it['id'] ?>">দেখুন</a>
        <form method="post" style="display:inline"
              onsubmit="return confirm('এই পাঠ্যসূচিটি স্থায়ীভাবে মুছবেন?')">
          <?= csrf_field() ?>
          <input type="hidden" name="act" value="delete">
          <input type="hidden" name="id" value="<?= (int)$it['id'] ?>">
          <button class="tiny danger" type="submit">মুছুন</button>
        </form>
      </td>
    </tr>
  <?php endforeach; ?>
  </tbody>
</table>
<?php endif; ?>
<?php layout_footer(); ?>
