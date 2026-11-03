<?php
/** শিক্ষকের UID-ভিত্তিক ডকুমেন্ট আপলোড, বদল ও মুছুন। */
declare(strict_types=1);
require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_invite_lib.php';
require_once __DIR__ . '/_layout.php';
$user = require_admin_panel();
$className = trim((string)($_REQUEST['class_name'] ?? ''));
$forik = trim((string)($_REQUEST['forik'] ?? ''));
if ($className === '' || mb_strlen($className) > 150 || mb_strlen($forik) > 32) {
    http_response_code(400); exit('শিক্ষকের পরিচয় সঠিক নয়।');
}
$st = db()->prepare('SELECT uid, name_bn, name_en, photo_path, mime_type, file_size FROM teachers WHERE class_name = ? AND forik = ? LIMIT 1');
$st->bind_param('ss', $className, $forik); $st->execute();
$teacher = $st->get_result()->fetch_assoc(); $st->close();
if (!$teacher) { http_response_code(404); exit('শিক্ষক পাওয়া যায়নি।'); }
$uid = (int)($teacher['uid'] ?? 0);
$msg = '';
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $type = strtoupper(trim((string)($_POST['doc_type'] ?? '')));
    if (!in_array($type, ['PHOTO', 'VOTER_ID', 'FORM'], true)) {
        $msg = 'ডকুমেন্টের ধরন সঠিক নয়।';
    } elseif ($uid <= 0) {
        $msg = 'এই শিক্ষকের UID সেট করা নেই। আগে UID যোগ করুন।';
    } elseif (($_POST['action'] ?? '') === 'delete') {
        if ($type === 'PHOTO') {
            $oldPath = (string)($teacher['photo_path'] ?? '');
            if ($oldPath !== '') {
                $abs = upload_abs_path($oldPath);
                $st = db()->prepare('UPDATE teachers SET photo_path = NULL, mime_type = NULL, file_size = NULL, file_sha256 = NULL, photo_at = NOW(), photo_by = ? WHERE class_name = ? AND forik = ?');
                $st->bind_param('sss', $user['id'], $className, $forik); $st->execute(); $st->close();
                if ($abs !== null) { @unlink($abs); }
                $msg = 'ছবি মুছে ফেলা হয়েছে।';
            }
        } else {
            $st = db()->prepare('SELECT storage_path FROM teacher_docs WHERE class_name = ? AND forik = ? AND doc_type = ? LIMIT 1');
            $st->bind_param('sss', $className, $forik, $type); $st->execute();
            $doc = $st->get_result()->fetch_assoc(); $st->close();
            if ($doc) {
                $abs = upload_abs_path((string)$doc['storage_path']);
                $st = db()->prepare('UPDATE teacher_docs SET storage_path = NULL, file_ext = NULL, mime_type = NULL, file_size = NULL, file_sha256 = NULL, captured_at = NOW(), captured_by = ? WHERE class_name = ? AND forik = ? AND doc_type = ?');
                $st->bind_param('ssss', $user['id'], $className, $forik, $type); $st->execute(); $st->close();
                if ($abs !== null) { @unlink($abs); }
                $msg = 'ডকুমেন্ট মুছে ফেলা হয়েছে।';
            }
        }
    } else {
        $file = $_FILES['doc_file'] ?? null;
        $meta = invite_slots()[$type];
        if (!is_array($file) || ($file['error'] ?? UPLOAD_ERR_NO_FILE) !== UPLOAD_ERR_OK) {
            $msg = 'একটি ফাইল বেছে নিন।';
        } elseif ((int)$file['size'] > $meta[2]) {
            $msg = 'ফাইলটি নির্ধারিত সীমার চেয়ে বড়।';
        } else {
            $mime = (string)(new finfo(FILEINFO_MIME_TYPE))->file($file['tmp_name']);
            if (!in_array($mime, $meta[1], true)) {
                $msg = 'এই ডকুমেন্টের ফাইল ফরম্যাট গ্রহণযোগ্য নয়।';
            } else {
                $result = invite_store_file(['class_name' => $className, 'forik' => $forik], $type, $file, $mime);
                $msg = !empty($result['ok']) ? 'ডকুমেন্ট সেভ হয়েছে।' : (string)($result['msg'] ?? 'সেভ করা যায়নি।');
            }
        }
    }
}
$st = db()->prepare("SELECT doc_type, storage_path, mime_type, file_size, captured_at FROM teacher_docs WHERE class_name = ? AND forik = ? AND storage_path IS NOT NULL AND storage_path <> ''");
$st->bind_param('ss', $className, $forik); $st->execute();
$docs = [];
foreach ($st->get_result()->fetch_all(MYSQLI_ASSOC) as $doc) { $docs[$doc['doc_type']] = $doc; }
$st->close();
layout_header('শিক্ষক ডকুমেন্ট', $user);
?>
<p><a class="btn ghost" href="teachers.php">← শিক্ষক তালিকা</a></p>
<h2><?= h((string)($teacher['name_bn'] ?: $teacher['name_en'])) ?> — ডকুমেন্ট</h2>
<p class="muted">UID: <?= $uid ?: 'সেট করা নেই' ?> · <?= h($className) ?><?= $forik !== '' ? ' · ফরিক ' . h($forik) : '' ?></p>
<?php if ($msg !== ''): ?><p class="notice"><?= h($msg) ?></p><?php endif; ?>
<?php if ($uid <= 0): ?><p class="notice">ডকুমেন্ট UID অনুযায়ী রাখতে আগে শিক্ষকের UID নির্ধারণ করুন।</p><?php endif; ?>
<div class="docs">
<?php foreach (['PHOTO' => 'শিক্ষকের ছবি', 'VOTER_ID' => 'ভোটার আইডি', 'FORM' => 'ফরম'] as $type => $label):
    $doc = $type === 'PHOTO'
        ? (!empty($teacher['photo_path']) ? ['storage_path' => $teacher['photo_path'], 'mime_type' => $teacher['mime_type'] ?? '', 'file_size' => $teacher['file_size'] ?? null] : null)
        : ($docs[$type] ?? null);
    $viewUrl = $type === 'PHOTO'
        ? 'teacher_photo.php?class_name=' . rawurlencode($className) . '&forik=' . rawurlencode($forik)
        : 'teacher_doc.php?class_name=' . rawurlencode($className) . '&forik=' . rawurlencode($forik) . '&doc_type=' . $type;
    $mime = (string)($doc['mime_type'] ?? '');
    $isPdf = $mime === 'application/pdf' || ($type === 'FORM' && strtolower(pathinfo((string)($doc['storage_path'] ?? ''), PATHINFO_EXTENSION)) === 'pdf'); ?>
  <section class="doc"><h3><?= h($label) ?></h3>
  <div id="preview-<?= $type ?>" style="margin:8px 0;<?= $doc ? '' : 'display:none;' ?>">
    <?php if ($doc && !$isPdf): ?><img data-preview-img="<?= $type ?>" src="<?= h($viewUrl) ?>" alt="<?= h($label) ?> প্রিভিউ" style="max-width:100%;max-height:320px;object-fit:contain;border:1px solid #ddd;border-radius:8px">
    <?php elseif ($doc): ?><iframe data-preview-pdf="<?= $type ?>" src="<?= h($viewUrl) ?>" title="<?= h($label) ?> প্রিভিউ" style="width:100%;height:420px;border:1px solid #ddd;border-radius:8px"></iframe><?php endif; ?>
  </div>
  <?php if ($doc): ?><p><a class="btn ghost" target="_blank" rel="noopener" href="<?= h($viewUrl) ?>">দেখুন</a> <a class="btn ghost" href="<?= h($viewUrl) ?>&amp;raw=1">ডাউনলোড</a> · <?= h((string)($doc['file_size'] ?? '')) ?> bytes</p><?php else: ?><p class="muted">ফাইল নেই</p><?php endif; ?>
  <form method="post" enctype="multipart/form-data" style="display:flex;gap:8px;flex-wrap:wrap;align-items:center">
    <?= csrf_field() ?><input type="hidden" name="class_name" value="<?= h($className) ?>"><input type="hidden" name="forik" value="<?= h($forik) ?>"><input type="hidden" name="doc_type" value="<?= $type ?>"><input type="hidden" name="action" value="upload">
    <input type="file" name="doc_file" accept="<?= $type === 'FORM' ? 'image/jpeg,image/png,application/pdf' : 'image/jpeg,image/png' ?>" data-live-file="<?= $type ?>" <?= $type === 'PHOTO' ? 'capture="environment"' : '' ?> required><button class="tiny" type="submit"><?= $doc ? 'বদলে দিন' : 'আপলোড' ?></button>
  </form>
  <?php if ($doc): ?><form method="post" style="margin-top:8px" onsubmit="return confirm('এই ডকুমেন্ট স্থায়ীভাবে মুছবেন?')"><?= csrf_field() ?><input type="hidden" name="class_name" value="<?= h($className) ?>"><input type="hidden" name="forik" value="<?= h($forik) ?>"><input type="hidden" name="doc_type" value="<?= $type ?>"><input type="hidden" name="action" value="delete"><button class="tiny danger" type="submit">ডিলেট</button></form><?php endif; ?>
  </section>
<?php endforeach; ?></div>
<script>
(function () {
  var urls = {};
  document.querySelectorAll('[data-live-file]').forEach(function (input) {
    input.addEventListener('change', function () {
      var type = input.getAttribute('data-live-file');
      var file = input.files && input.files[0];
      var box = document.getElementById('preview-' + type);
      if (!file || !box) return;
      if (urls[type]) URL.revokeObjectURL(urls[type]);
      urls[type] = URL.createObjectURL(file);
      box.style.display = 'block';
      var isPdf = file.type === 'application/pdf';
      var target = box.querySelector(isPdf ? '[data-preview-pdf]' : '[data-preview-img]');
      if (!target) {
        target = document.createElement(isPdf ? 'iframe' : 'img');
        if (isPdf) { target.style.cssText = 'width:100%;height:420px;border:1px solid #ddd;border-radius:8px'; target.title = 'লাইভ প্রিভিউ'; }
        else { target.style.cssText = 'max-width:100%;max-height:320px;object-fit:contain;border:1px solid #ddd;border-radius:8px'; target.alt = 'লাইভ প্রিভিউ'; }
        target.setAttribute(isPdf ? 'data-preview-pdf' : 'data-preview-img', type);
        box.replaceChildren(target);
      }
      target.src = urls[type];
    });
  });
})();
</script>
<?php layout_footer(); ?>
