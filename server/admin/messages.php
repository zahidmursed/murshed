<?php
/**
 * admin/messages.php — অ্যাডমিনের চ্যাট-অডিট (P৩)।
 *
 * ⚠️ **গোপনীয়তার নীতি (সিদ্ধান্ত N-৪/N-৯):** এটি তদারকির পাতা — অ্যাডমিন
 * কেবল **admin** role-এর টোকেন/সেশনে খুলতে পারে (`require_admin_panel()`)।
 * শিক্ষক-অ্যাকাউন্ট এই পেজে ঢুকবে না; তাঁদের ১-to-১ বার্তাও তালিকায় কেবল
 * অ্যাডমিনই দেখে। পরের ধাপে প্রয়োজন হলে per-conv অডিট-লগ যোগ হবে।
 *
 * 🔒 **XSS:** বার্তার body ডেটাবেসে **raw** থাকে (গেট T-৬-এ প্রমাণিত; অ্যাপ
 * `Text()`-এ দেখায়) — তাই এখানে প্রতিটি আউটপুট `h()` দিয়ে এস্কেপ, `<script>`
 * বা `<img onerror>` টেক্সট হয়েই দেখাবে।
 *
 * F11: `users` ডিলিট হলে **group** conversation এতিম থাকে (`user_a/user_b`
 * NULL, `created_by` SET NULL) — নিচের "এতিম পরিষ্কার" বোতাম সেগুলো মুছে
 * ফেলে (messages FK CASCADE-এ চলে যায়)। POST-এ CSRF বাধ্যতামূলক।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/../api/_file_lib.php';   // F১১: ফাইল-ডিস্ক পার্জ (chat_files)
$user = require_admin_panel();

// ---- অ্যাকশন (POST + CSRF) ------------------------------------------------
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    $act = (string)($_POST['act'] ?? '');
    if ($act === 'purge_orphans') {
        $before = (int)(db()->query(
            'SELECT COUNT(*) c FROM conversations c
              WHERE NOT EXISTS (SELECT 1 FROM conversation_members m
                                WHERE m.conversation_id = c.id)')->fetch_assoc()['c'] ?? 0);
        db()->query('DELETE c FROM conversations c
                      LEFT JOIN conversation_members m ON m.conversation_id = c.id
                     WHERE m.conversation_id IS NULL');
        // F১১: এতিম কথোপকথনের সঙ্গে যুক্ত ফাইলের ডিস্ক-কপিও এখন খুঁজে পাওয়া যায় না
        $files = file_purge_orphans(5);
        flash($before === 0 ? 'এতিম কথোপকথন ছিল না'
                            : "$before টি এতিম কথোপকথন (ও তাদের বার্তা) মুছে ফেলা হয়েছে"
                              . ($files > 0 ? " — সঙ্গে $files টি ফাইল-কপিও" : ''));
    } elseif ($act === 'purge_old') {
        // N-৫ রিটেনশন: ১৮০ দিনের পুরোনো বার্তা (soft-delete-সহ) সরানো
        $days = max(30, min(3650, (int)($_POST['days'] ?? 180)));
        db()->begin_transaction();
        try {
            $st = db()->prepare(
                'DELETE m FROM messages m
                  WHERE m.created_at < DATE_SUB(NOW(), INTERVAL ? DAY)');
            $st->bind_param('i', $days);
            $st->execute();
            $n = $st->affected_rows;
            $st->close();
            db()->commit();
            // বার্তা-নেই হওয়া ফাইলগুলো এখন অর্বান — ডিস্কও পরিষ্কার (F১১)
            $files = file_purge_orphans(5);
            flash($n === 0 ? "$days দিনের আগে কোনো বার্তা নেই"
                           : "$n টি পুরোনো বার্তা মুছে ফেলা হয়েছে ($days দিন+)"
                             . ($files > 0 ? " — সঙ্গে $files টি ফাইল-কপি" : ''));
        } catch (Throwable $e) {
            db()->rollback();
            flash('পার্জ ব্যর্থ হয়েছে', 'err');
        }
    } elseif ($act === 'purge_files') {
        // ডিস্ক-পাতা থেকে সরাসরি: বার্তা-নেই/ব্যর্থ/মোছা ফাইলের কপি মোছা
        $files = file_purge_orphans(5);
        $stale = file_purge_stale();
        flash($files + $stale === 0
            ? 'মোছার মতো ফাইল-কপি পাওয়া যায়নি (৫ মিনিটের ভেতরের রাখা হয়)'
            : "$files টি অর্বান + $stale টি আধা-আপলোদ ফাইল-কপি মোছা হয়েছে", 'err');
    } else {
        flash('অজানা অ্যাকশন', 'err');
    }
    redirect('messages.php' . (isset($_GET['conv']) ? '?conv=' . urlencode((string)$_GET['conv']) : ''));
}

// ---- রিয়েলটাইম সার্ভারের অবস্থা (F6 দৃশ্যমানতা) ---------------------------
$rt = null;
$ctx = stream_context_create(['http' => ['timeout' => 0.4, 'ignore_errors' => true]]);
$raw = @file_get_contents('http://127.0.0.1:8090/health', false, $ctx);
if ($raw !== false) { $rt = json_decode($raw, true); }

// ---- নির্বাচিত কথোপকথন (থ্রেড দৃশ্য) -------------------------------------
$convId = substr(trim((string)($_GET['conv'] ?? '')), 0, 36);
$conv = null; $msgs = []; $members = [];
if ($convId !== '') {
    $st = db()->prepare('SELECT * FROM conversations WHERE id = ? LIMIT 1');
    $st->bind_param('s', $convId);
    $st->execute();
    $conv = $st->get_result()->fetch_assoc();
    $st->close();
    if ($conv) {
        $st = db()->prepare(
            'SELECT u.full_name, u.role, m.member_role, m.joined_at, m.left_at
               FROM conversation_members m JOIN users u ON u.id = m.user_id
              WHERE m.conversation_id = ? ORDER BY m.joined_at');
        $st->bind_param('s', $convId);
        $st->execute();
        $members = $st->get_result()->fetch_all(MYSQLI_ASSOC);
        $st->close();

        // 🔒 N-১৩: direct (১-to-১) বার্তার **body কুয়েরিতেই আনা হয় না** —
        // কেবল গ্রুপের কনটেন্ট। অ্যাডমিন-সেশন ফাঁস/লগ-শেয়ার হলেও ব্যক্তিগত
        // কথা পাতায় আসে না। মেটাডেটা (কে, কত, কখন, মোছা কি না) সব দেখায়।
        // গ্রুপে ফাইলের নাম/সাইজও আসে (P৭) — গ্রুপ-কনটেন্ট দেখার অনুমতিই আছে।
        $wantBody = ((string)($conv['kind'] ?? '')) === 'group';
        $st = db()->prepare(
            'SELECT m.seq, m.kind, ' . ($wantBody ? 'm.body' : 'NULL AS body') . ' ,
                    ' . ($wantBody ? 'a.file_name, a.size_bytes, a.mime_type'
                                   : 'NULL AS file_name, NULL AS size_bytes,
                                       NULL AS mime_type') . ',
                    m.created_at, m.deleted_at, m.reply_to_seq, u.full_name AS author
               FROM messages m
               LEFT JOIN attachments a ON a.id = m.attachment_id
               LEFT JOIN users u ON u.id = m.author_user_id
              WHERE m.conversation_id = ? ORDER BY m.seq DESC LIMIT 300');
        $st->bind_param('s', $convId);
        $st->execute();
        $msgs = array_reverse($st->get_result()->fetch_all(MYSQLI_ASSOC));
        $st->close();
    }
}

// ---- তালিকা (সব কথোপকথন, অ্যাডমিন-ভিউ) -----------------------------------
$orphans = (int)(db()->query(
    'SELECT COUNT(*) c FROM conversations c
      WHERE NOT EXISTS (SELECT 1 FROM conversation_members m
                        WHERE m.conversation_id = c.id)')->fetch_assoc()['c'] ?? 0);
$callStats = db()->query(
    'SELECT COUNT(*) AS total_calls,
            AVG(NULLIF(avg_rtt_ms, 0)) AS avg_rtt,
            MAX(max_jitter_ms) AS max_jitter,
            SUM(packet_loss) AS total_loss
       FROM call_sessions
      WHERE state IN (\'ended\', \'active\')'
)->fetch_assoc();
$totals = db()->query(
    'SELECT (SELECT COUNT(*) FROM conversations) AS convs,
            (SELECT COUNT(*) FROM messages) AS msgs,
            (SELECT COUNT(*) FROM messages WHERE deleted_at IS NOT NULL) AS deleted,
            (SELECT COUNT(*) FROM conversation_members WHERE left_at IS NULL) AS memberships'
)->fetch_assoc();

// 🔍 খোঁজ (GET `q`) — ধাপ ৩c-এর সার্ভার-পক্ষ। EXISTS-সাবকুয়েরি দিয়ে ফিল্টার
// করা হয়, তাই সদস্য-গণনা/প্রিভিউ ভুল হয় না। **N-১৩ বজায়**: ১-to-১ কথোপকথনে
// বার্তার লেখা/ফাইলের নাম কুয়েরিতে তোলা হয় না — সেখানে খোঁজে কেবল
// কথোপকথনের শিরোনাম আর সদস্যের নাম (গ্রুপে লেখা+নামও খোঁজা যায়)।
$search = mb_substr(trim((string)($_GET['q'] ?? '')), 0, 80);
$searchWhere = '';
$searchParams = [];
if ($search !== '') {
    $esc = str_replace(['\\', '%', '_'], ['\\\\', '\\%', '\\_'], $search);
    $like = '%' . $esc . '%';
    $searchWhere = "WHERE c.title LIKE ? ESCAPE '\\\\'
                      OR EXISTS (SELECT 1 FROM conversation_members sx
                                   JOIN users xu ON xu.id = sx.user_id
                                  WHERE sx.conversation_id = c.id
                                    AND xu.full_name LIKE ? ESCAPE '\\\\')
                      OR (c.kind = 'group' AND EXISTS (
                            SELECT 1 FROM messages gx
                            LEFT JOIN attachments ga ON ga.id = gx.attachment_id
                             WHERE gx.conversation_id = c.id AND gx.deleted_at IS NULL
                               AND (gx.body LIKE ? ESCAPE '\\\\'
                                    OR ga.file_name LIKE ? ESCAPE '\\\\')))";
    $searchParams = [$like, $like, $like, $like];
}

$listSql = 'SELECT c.id, c.kind, c.title, c.last_msg_seq, c.created_at,
            COUNT(DISTINCT m.user_id) AS members,
            SUM(CASE WHEN m.left_at IS NULL THEN 1 ELSE 0 END) AS active_members,
            GROUP_CONCAT(DISTINCT u.full_name ORDER BY u.full_name SEPARATOR \', \') AS names,
            CASE WHEN c.kind = \'group\' THEN
                   COALESCE(lm.body,
                            CASE WHEN lm.kind = \'attachment\' THEN \'📎 ফাইল\' END)
                 ELSE NULL END AS preview,
            lm.created_at AS preview_at
       FROM conversations c
       LEFT JOIN conversation_members m ON m.conversation_id = c.id
       LEFT JOIN users u ON u.id = m.user_id
       LEFT JOIN messages lm ON lm.conversation_id = c.id AND lm.seq = c.last_msg_seq '
    . $searchWhere .                      // খালি হলে পুরোনো তালিকাই (সব কথোপকথন)
    ' GROUP BY c.id ORDER BY c.last_msg_seq DESC, c.created_at DESC LIMIT 200';
$st = db()->prepare($listSql);
if ($search !== '') {
    $st->bind_param(str_repeat('s', count($searchParams)), ...$searchParams);
}
$st->execute();
$rows = $st->get_result()->fetch_all(MYSQLI_ASSOC);
$st->close();

layout_header('বার্তা লগ', $user);
?>
<div class="grid">
  <div class="card">
    <b><?= (int)$totals['convs'] ?></b> কথোপকথন ·
    <b><?= (int)$totals['msgs'] ?></b> বার্তা ·
    <b><?= (int)$totals['deleted'] ?></b> মোছা ·
    <b><?= (int)$totals['memberships'] ?></b> সক্রিয় সদস্য
    <?php if ($orphans > 0): ?>
      <br><span class="tag warn"><?= $orphans ?> টি এতিম (কোনো সদস্য নেই)</span>
    <?php endif; ?>
  </div>
  <div class="card">
    রিয়েলটাইম সার্ভার:
    <?php if (is_array($rt) && ($rt['ok'] ?? false) === true): ?>
      <span class="tag ok">চালু</span>
      সকেট <b><?= (int)($rt['sockets'] ?? 0) ?></b> · ইউজার
      <b><?= (int)($rt['users'] ?? 0) ?></b> · টেইল
      <b><?= (int)($rt['tail_id'] ?? 0) ?></b> · আপ
      <b><?= human_uptime((int)($rt['up_s'] ?? 0)) ?></b>
      <?php if (($rt['has_key'] ?? false) !== true): ?>
        <br><span class="tag warn">কী-ফাইল নেই (API প্রথম কলে বানাবে)</span>
      <?php endif; ?>
    <?php else: ?>
      <span class="tag warn">বন্ধ / সাড়া দেয় না</span>
      <br><small>চালাুন:
      <code>node tool/realtime-server/server.js --api-base http://127.0.0.1/Jamiatussunnah_apps</code>
      বা স্থায়ী করতে <code>pwsh -File tool/install-realtime-service.ps1</code>।
      বন্ধ থাকলেও অ্যাপ ৪-সেকেন্ড পোলিংয়ে চলতে থাকে।</small>
    <?php endif; ?>
  </div>
  <div class="card">
    <strong>কল কোয়ালিটি ও অবজার্ভেবিলিটি:</strong>
    <?php if ($callStats && (int)$callStats['total_calls'] > 0): ?>
      <br>মোট সম্পন্ন কল: <b><?= (int)$callStats['total_calls'] ?></b> টি
      <br>গড় RTT: <b><?= $callStats['avg_rtt'] !== null ? round((float)$callStats['avg_rtt']) . 'ms' : 'N/A' ?></b>
      &bull; সর্বোচ্চ জিটার: <b><?= $callStats['max_jitter'] !== null ? (int)$callStats['max_jitter'] . 'ms' : 'N/A' ?></b>
      <br>প্যাকেট লস: <b><?= (int)($callStats['total_loss'] ?? 0) ?></b> pkt
    <?php else: ?>
      <br><small style="color:var(--mut);">এখনও কোনো কলের কোয়ালিটি ডেটা সংগৃহীত হয়নি।</small>
    <?php endif; ?>
  </div>
</div>

<form method="get" class="row" style="gap:8px;margin:12px 0 6px">
  <input type="search" name="q" value="<?= h($search) ?>" maxlength="80"
         placeholder="🔍 খোঁজ: গ্রুপের শিরোনাম, সদস্যের নাম, বার্তার লেখা, ফাইলের নাম"
         style="min-width:280px">
  <button class="btn" type="submit">খুঁজুন</button>
  <?php if ($search !== ''): ?>
    <a class="btn ghost" href="messages.php">পরিষ্কার</a>
    <span class="tag"><?= count($rows) ?> টি কথোপকথনে মিল</span>
  <?php endif; ?>
</form>
<?php if ($search !== ''): ?>
  <p class="sub" style="margin:0 0 10px">
    🔒 N-১৩ অনুসারে **১-to-১ কথোপকথনের বার্তা-লেখা খোঁজা হয় না** (সেটি কুয়েরিতেই
    আনা হয় না) — সেখানে মিল আছে কেবল শিরোনাম/সদস্যের নামে। গ্রুপের বার্তা ও
    ফাইলের নাম খোঁজা যায়।
  </p>
<?php endif; ?>

<form method="post" class="row" style="gap:8px;margin:12px 0">
  <?= csrf_field() ?>
  <button class="btn" name="act" value="purge_orphans"
    onclick="return confirm('সদস্য-নেই কথোপকথন ও তাদের বার্তা মুছে যাবে। নিশ্চিত?')">
    এতিম কথোপকথন পরিষ্কার (F11)</button>
  <label>রিটেনশন পার্জ:
    <input type="number" name="days" value="180" min="30" max="3650" style="width:5em"> দিন+
  </label>
  <button class="btn ghost" name="act" value="purge_old"
    onclick="return confirm('এই দিনের বেশি পুরোনো সব বার্তা মুছে যাবে (N-৫)। নিশ্চিত?')">
    চালান</button>
</form>

<?php if ($conv): ?>
  <?php if ($conv['kind'] !== 'group'): ?>
    <div class="card" style="border-left:4px solid #b26a00">
      🔒 এটি একটি <b>১-to-১</b> কথোপকথন — N-১৩ নীতিতে শুধু <b>কে, কত বার্তা, কখন</b>
      দেখানো হয়; বার্তার ভেতরের কথা কুয়েরিতেই আনা হয়নি।
    </div>
  <?php endif; ?>
  <h2>থ্রেড: <?= h((string)($conv['title'] ?? 'কথোপকথন')) ?>
    <small>(<?= h((string)$conv['kind']) ?>, seq <?= (int)$conv['last_msg_seq'] ?>)</small></h2>
  <div class="grid">
    <div class="card">
      <b>সদস্য (<?= count($members) ?>)</b>
      <ul><?php foreach ($members as $m): ?>
        <li><?= h((string)$m['full_name']) ?>
          <span class="tag"><?= h((string)$m['member_role']) ?></span>
          <?php if (!empty($m['left_at'])): ?>
            <span class="tag warn">বের হয়েছেন <?= h(dt((string)$m['left_at'])) ?></span>
          <?php endif; ?></li>
      <?php endforeach; ?></ul>
    </div>
    <div class="card">
      <a class="btn ghost" href="messages.php">← তালিকায় ফেরত</a>
      <?php if (($conv['kind'] ?? '') === 'direct'): ?>
        <?php
          $targetPeerId = ($conv['user_a'] === $user['id']) ? $conv['user_b'] : $conv['user_a'];
          if ($targetPeerId):
        ?>
          <a class="btn" style="margin-left:8px;" href="call.php?user_id=<?= urlencode((string)$targetPeerId) ?>">📞 সরাসরি কল করুন</a>
        <?php endif; ?>
      <?php endif; ?>
    </div>
  </div>

  <table>
    <thead><tr><th>seq</th><th>প্রেরক</th><th>বার্তা</th><th>তথ্য</th></tr></thead>
    <tbody>
    <?php foreach ($msgs as $m): ?>
      <tr>
        <td><?= (int)$m['seq'] ?></td>
        <td><?= h((string)($m['author'] ?? '—')) ?></td>
        <td>
          <?php /* 🔒 h() — body raw থাকে, এখানেই এস্কেপ হয়; direct-এ কুয়েরিতেই NULL (N-১৩) */ ?>
          <?php if ($conv['kind'] !== 'group'): ?>
            <span class="muted">••• ব্যক্তিগত বার্তা</span>
          <?php else: ?>
            <span class="<?= $m['deleted_at'] ? 'muted' : '' ?>"><?= h((string)($m['body'] ?? '')) ?></span>
            <?php if ($m['kind'] === 'attachment' && ($m['file_name'] ?? '') !== ''): ?>
              <br><span class="muted">📎 <?= h((string)$m['file_name']) ?>
                (<?= number_format((int)$m['size_bytes'] / 1048576, 1) ?> MB,
                <?= h((string)($m['mime_type'] ?? '')) ?>)</span>
            <?php endif; ?>
          <?php endif; ?>
        </td>
        <td>
          <?= h(dt((string)$m['created_at'])) ?>
          <?php if ($m['kind'] !== 'text'): ?><span class="tag"><?= h((string)$m['kind']) ?></span><?php endif; ?>
          <?php if ($m['deleted_at']): ?><span class="tag warn">মোছা</span><?php endif; ?>
        </td>
      </tr>
    <?php endforeach; ?>
    <?php if (!$msgs): ?>
      <tr><td colspan="4" class="muted">এই কথোপকথনে বার্তা নেই</td></tr>
    <?php endif; ?>
    </tbody>
  </table>
<?php else: ?>
  <table>
    <thead><tr>
      <th>ধরন</th><th>শিরোনাম</th><th>সদস্য</th><th>শেষ বার্তা</th><th>সর্বশেষ</th><th>তথ্য</th>
    </tr></thead>
    <tbody>
    <?php foreach ($rows as $r): ?>
      <tr>
        <td><span class="tag"><?= $r['kind'] === 'group' ? 'গ্রুপ' : '১-to-১' ?></span></td>
        <td>
          <?php if ($r['kind'] === 'group'): ?>
            <a href="messages.php?conv=<?= h(rawurlencode((string)$r['id'])) ?>"><?= h((string)$r['title']) ?></a>
          <?php else: ?>
            <a href="messages.php?conv=<?= h(rawurlencode((string)$r['id'])) ?>"><?= h((string)$r['names']) ?></a>
          <?php endif; ?>
        </td>
        <td><?= (int)$r['active_members'] ?><?= ((int)$r['members'] !== (int)$r['active_members']) ? ' (+' . ((int)$r['members'] - (int)$r['active_members']) . ' বের)' : '' ?></td>
        <td>
          <?php if ($r['preview'] !== null): ?>
            <span title="<?= h((string)$r['preview']) ?>"><?= h(mb_substr((string)$r['preview'], 0, 80)) ?></span>
          <?php elseif ($r['kind'] !== 'group'): ?>
            <span class="muted">১-to-১ — কনটেন্ট গোপন (N-১৩)</span>
          <?php else: ?><span class="muted">—</span><?php endif; ?>
        </td>
        <td><?= $r['preview_at'] ? h(dt((string)$r['preview_at'])) : h(dt((string)$r['created_at'])) ?></td>
        <td>seq <b><?= (int)$r['last_msg_seq'] ?></b></td>
      </tr>
    <?php endforeach; ?>
    <?php if (!$rows): ?>
      <tr><td colspan="6" class="muted">
        এখনো কোনো কথোপকথন নেই — অ্যাপ থেকে (ListScreen → ⋮ → বার্তা ও কল) শুরু হয়
      </td></tr>
    <?php endif; ?>
    </tbody>
  </table>
<?php endif; ?>

<?php
layout_footer();

/** সেকেন্ডকে "৩ ঘ ১২ মি" বানায় (রিয়েলটাইম আপটাইম দেখানোর জন্য)। */
function human_uptime(int $s): string
{
    if ($s < 60) return $s . ' সেকেন্ড';
    if ($s < 3600) return intdiv($s, 60) . ' মিনিট';
    return intdiv($s, 3600) . ' ঘণ্টা ' . intdiv($s % 3600, 60) . ' মিনিট';
}
