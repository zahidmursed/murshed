<?php
/**
 * admin/call.php — ব্রাউজার ↔ মোবাইল অ্যাপ WebRTC লাইভ অডিও কল প্যানেল (P৩b)
 *
 * অ্যাডমিন ব্রাউজার থেকে সরাসরি মাদ্রাসার যেকোনো শিক্ষকের সাথে রিয়েলটাইম
 * অডিও কলে কথা বলতে পারেন এবং শিক্ষকদের থেকে ইনকামিং কল রিসিভ করতে পারেন।
 *
 * 🔒 নিরাপত্তা ও প্রয়োজনীয়তা:
 *  - ব্রাউজারে getUserMedia-র জন্য HTTPS বা localhost আবশ্যক (Secure Context)।
 *  - WebSocket টানেল (Apache mod_proxy_wstunnel) অথবা সরাসরি ৮০৯০ পোর্ট।
 *  - কলের সিগন্যালিং Node রিয়েলটাইম সার্ভারে যায়, কোনো তৃতীয়-পক্ষ RTC গেটওয়ে নেই।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/../api/_call_lib.php';
require_once __DIR__ . '/../api/_pusher_lib.php';

$user = require_admin_panel();

/* ---------------------------------------------------------------- অ্যাকশন ----
 * «জোর করে শেষ» — চলমান/ডাক-অবস্থার কল অ্যাডমিন থেকে ভেঙে দেওয়া। সব লজিক
 * `call_force_end()`-এ (লাইব্রেরি): রাজ্য + অংশগ্রহণকারী + অডিট + `call_signals`
 * (যা Node টেইল করে ফোনে `hangup` পাঠায়, তাই ওপাশের স্ক্রিনও সঙ্গে সঙ্গে ভাঙে)।
 */
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST') {
    csrf_verify();
    if ((string)($_POST['act'] ?? '') === 'end_call') {
        $cid = substr(trim((string)($_POST['call_id'] ?? '')), 0, 36);
        $r = $cid === '' ? ['ok' => false, 'error' => 'ARGS'] : call_force_end($cid, (string)$user['id']);
        flash(
            ($r['ok'] ?? false)
                ? ((($r['deduped'] ?? false) === true)
                    ? 'এই কল আগেই শেষ হয়েছে — রেকর্ড অক্ষত'
                    : 'কল শেষ করা হয়েছে (রাজ্য: ' . (string)($r['state'] ?? '-') .
                      ', যা signalling পেয়েছে: ' . (int)($r['signalled'] ?? 0) . ')')
                : 'কল শেষ করা যায়নি (' . (string)($r['error'] ?? 'UNKNOWN') . ')',
            ($r['ok'] ?? false) ? 'ok' : 'err');
        header('Location: call.php');
        exit;
    }
    if ((string)($_POST['act'] ?? '') === 'delete_call') {
        $cid = substr(trim((string)($_POST['call_id'] ?? '')), 0, 36);
        if ($cid !== '') {
            $delSig = db()->prepare('DELETE FROM call_signals WHERE call_id = ?');
            $delSig->bind_param('s', $cid);
            $delSig->execute();
            $delSig->close();

            $delSes = db()->prepare('DELETE FROM call_sessions WHERE id = ?');
            $delSes->bind_param('s', $cid);
            $delSes->execute();
            $delSes->close();
            flash('✓ কল রেকর্ডটি মুছে ফেলা হয়েছে।');
        } else {
            flash('কল আইডি আবশ্যক', 'err');
        }
        header('Location: call.php');
        exit;
    }
    if ((string)($_POST['act'] ?? '') === 'clear_all_calls') {
        db()->query("DELETE FROM call_signals WHERE call_id IN (SELECT id FROM call_sessions WHERE state IN ('ended','canceled','declined','missed','failed'))");
        db()->query("DELETE FROM call_sessions WHERE state IN ('ended','canceled','declined','missed','failed')");
        flash('✓ সমস্ত পূর্ববর্তী সমাপ্ত কলের রেকর্ড সাফ করা হয়েছে।');
        header('Location: call.php');
        exit;
    }
    flash('অজানা অ্যাকশন', 'err');
    header('Location: call.php');
    exit;
}

// অ্যাডমিন ব্রাউজার সেশনের জন্য auth_tokens প্রস্তুত করা
function get_browser_admin_token(string $userId): string
{
    $st = db()->prepare("SELECT token FROM auth_tokens WHERE user_id = ? AND device_id = 'browser-admin' AND expires_at > NOW() LIMIT 1");
    $st->bind_param('s', $userId);
    $st->execute();
    $row = $st->get_result()->fetch_assoc();
    $st->close();
    if ($row && !empty($row['token'])) {
        return (string)$row['token'];
    }

    $token = 'WEB' . bin2hex(random_bytes(24));
    $st = db()->prepare("INSERT INTO auth_tokens (token, user_id, device_id, device_model, created_at, expires_at)
                         VALUES (?, ?, 'browser-admin', 'Chrome/Browser (Admin Web)', NOW(), DATE_ADD(NOW(), INTERVAL 7 DAY))");
    $st->bind_param('ss', $token, $userId);
    $st->execute();
    $st->close();
    return $token;
}

$adminToken = get_browser_admin_token($user['id']);

// শিক্ষকদের তালিকা
$tRes = db()->prepare('SELECT u.id, u.full_name, u.email, u.role,
                              (SELECT MAX(last_seen_at) FROM auth_tokens WHERE user_id = u.id) AS last_seen
                         FROM users u
                        WHERE u.id != ?
                        ORDER BY u.full_name ASC');
$tRes->bind_param('s', $user['id']);
$tRes->execute();
$teachers = $tRes->get_result()->fetch_all(MYSQLI_ASSOC);
$tRes->close();

// সাম্প্রতিক ১২টি কলের ইতিহাস (গ্রুপসহ — mesh-এর পর `callee_user_id` NULL হতে
// পারে, তাই u2 LEFT JOIN; সদস্যের নাম আসে `call_participants` থেকে)
$histRes = db()->query("SELECT c.id, c.mode, c.state, c.duration_s, c.end_reason, c.started_at,
                               c.callee_user_id,
                               u1.full_name AS caller_name, u2.full_name AS callee_name,
                               (SELECT COUNT(*) FROM call_participants p
                                 WHERE p.call_id = c.id AND p.state <> 'declined') AS peer_count,
                               (SELECT GROUP_CONCAT(u3.full_name ORDER BY p2.joined_at SEPARATOR ', ')
                                  FROM call_participants p2 JOIN users u3 ON u3.id = p2.user_id
                                 WHERE p2.call_id = c.id AND p2.state <> 'declined') AS peer_names,
                               -- #৮১: সবার অবস্থা+কারণ (declined/missed-ও) — «যোগ দেয়নি»
                               -- বনাম «মাইক/পারমিশন আটকেছে» এখান থেকেই আলাদা হয়
                               (SELECT GROUP_CONCAT(
                                      CONCAT(u4.full_name, ':', p3.state,
                                             IFNULL(CONCAT('/', p3.end_reason), ''))
                                      ORDER BY p3.role DESC, u4.full_name SEPARATOR ' · ')
                                  FROM call_participants p3 JOIN users u4 ON u4.id = p3.user_id
                                 WHERE p3.call_id = c.id) AS peer_states
                          FROM call_sessions c
                          JOIN users u1 ON u1.id = c.caller_user_id
                          LEFT JOIN users u2 ON u2.id = c.callee_user_id
                         ORDER BY c.started_at DESC LIMIT 12");
$recentCalls = $histRes ? $histRes->fetch_all(MYSQLI_ASSOC) : [];

$preselectUser = trim((string)($_GET['user_id'] ?? ''));

layout_header('লাইভ অডিও কল (ব্রাউজার ↔ অ্যাপ)', $user);
?>
<link rel="stylesheet" href="assets/comm.css">
<div class="comm-bar">
  <span class="pill" data-pill="rt">রিয়েলটাইম: যাচাই হচ্ছে…</span>
  <span class="pill" data-pill="calls">কল: —</span>
  <span class="pill" data-pill="qual">কোয়ালিটি: —</span>
  <span class="pill" data-pill="api">লাইভ</span>
  <span class="spacer"></span>
  <label class="comm-hint" title="নিষ্ক্রিয় করলে পেজ আর নিজ থেকে হালনাগাদ হবে না"><input type="checkbox" id="autoRefresh" checked> স্বয়ংক্রিয় হালনাগাদ</label>
  <span class="comm-hint" data-pill="updated"></span>
  <span class="comm-hint"><span class="kbd">Enter</span> ডাক দিন · <span class="kbd">Esc</span> শেষ</span>
</div>

<style>
/* লাইভ কল উইন্ডো ও প্রেজেন্স স্টাইল */
.call-container { display: grid; grid-template-columns: 1fr; gap: 20px; }
@media (min-width: 900px) {
  .call-container { grid-template-columns: 360px 1fr; }
}

.call-card {
  background: var(--card); border: 2px solid var(--teal);
  border-radius: 14px; padding: 22px; text-align: center;
  box-shadow: 0 8px 24px rgba(0, 137, 123, 0.12);
  position: sticky; top: 16px;
}

.call-avatar {
  width: 76px; height: 76px; border-radius: 50%;
  background: linear-gradient(135deg, var(--teal), var(--teal-2));
  color: #fff; font-size: 32px; font-weight: 700;
  display: flex; align-items: center; justify-content: center;
  margin: 0 auto 12px; box-shadow: 0 4px 12px rgba(0, 105, 92, 0.25);
}

.call-name { font-size: 19px; font-weight: 700; margin: 4px 0; }
.call-phase-badge {
  display: inline-block; padding: 4px 14px; border-radius: 20px;
  font-size: 13px; font-weight: 700; margin: 8px 0;
}
.phase-idle { background: #f0f4f3; color: var(--mut); }
.phase-ringing { background: #fff3e0; color: #e65100; animation: pulseRing 1.5s infinite; }
.phase-active { background: #e8f5e9; color: var(--ok); }
.phase-ended { background: #ffebee; color: var(--err); }

@keyframes pulseRing {
  0% { transform: scale(1); }
  50% { transform: scale(1.05); }
  100% { transform: scale(1); }
}

.call-timer { font-size: 26px; font-weight: 700; font-family: monospace; margin: 10px 0; }

.call-stats-strip {
  background: #f7faf9; border: 1px solid var(--line);
  border-radius: 10px; padding: 10px; font-size: 12px;
  margin: 14px 0; text-align: left; line-height: 1.6;
}

.call-actions { display: flex; gap: 10px; justify-content: center; margin-top: 16px; }
.btn-hangup { background: var(--err); border-color: var(--err); color: #fff; }
.btn-hangup:hover { background: #8e1b14; }

.online-dot {
  display: inline-block; width: 10px; height: 10px; border-radius: 50%;
  background: #ccc; margin-right: 6px;
}
.online-dot.on { background: #00c853; box-shadow: 0 0 6px #00e676; }

/* ইনকামিং কল মডাল */
.incoming-modal {
  position: fixed; inset: 0; background: rgba(0,0,0,0.65);
  display: flex; align-items: center; justify-content: center; z-index: 9999;
}
.incoming-box {
  background: #fff; border-radius: 16px; padding: 26px; width: 90%; max-width: 420px;
  text-align: center; box-shadow: 0 16px 40px rgba(0,0,0,0.3);
  animation: modalPop .25s ease-out;
}
@keyframes modalPop {
  0% { transform: scale(0.85); opacity: 0; }
  100% { transform: scale(1); opacity: 1; }
}
.incoming-icon {
  font-size: 48px; display: inline-block; margin-bottom: 10px;
  animation: shake 1s infinite;
}
@keyframes shake {
  0%, 100% { transform: rotate(0deg); }
  25% { transform: rotate(-15deg); }
  75% { transform: rotate(15deg); }
}

.secure-warn {
  background: #fff3cd; color: #856404; border: 1px solid #ffeeba;
  padding: 12px 16px; border-radius: 10px; margin-bottom: 16px; font-weight: 600;
}
</style>

<div id="secureWarning" class="secure-warn" style="display: none;">
  ⚠️ <strong>Secure Context প্রয়োজন</strong> — মাইক্রোফোন ব্যবহারের জন্য ব্রাউজারে HTTPS বা localhost আবশ্যক।<br>
  নিচের যেকোনো একটি ঠিকানায় পেজটি খুলুন:<br>
  <a href="http://localhost/Jamiatussunnah_apps/admin/call.php" style="color:#004085; text-decoration:underline;">http://localhost/Jamiatussunnah_apps/admin/call.php</a>
  &nbsp;|&nbsp;
  <a href="http://127.0.0.1/Jamiatussunnah_apps/admin/call.php" style="color:#004085; text-decoration:underline;">http://127.0.0.1/Jamiatussunnah_apps/admin/call.php</a>
</div>

<!-- মাইক্রোফোন permission চেকার -->
<div id="micCheckBanner" style="display:none; background:#e8f5e9; border:1px solid #a5d6a7;
     padding:12px 16px; border-radius:10px; margin-bottom:14px;">
  <b>✅ মাইক্রোফোন সংযুক্ত ও প্রস্তুত</b>
  <span id="micDeviceName" style="color:var(--mut); font-size:13px; margin-left:8px;"></span>
</div>
<div id="micErrBanner" style="display:none; background:#fff3e0; border:1px solid #ffcc80;
     padding:12px 16px; border-radius:10px; margin-bottom:14px;">
  <b>⚠️ মাইক্রোফোন সমস্যা</b><br>
  <span id="micErrMsg" style="font-size:13px;"></span><br>
  <div style="margin-top:10px; display:flex; gap:8px; flex-wrap:wrap;">
    <button class="btn tiny" onclick="checkMic()">🔄 আবার চেক করুন</button>
    <a class="btn tiny ghost" href="https://support.google.com/chrome/answer/2693767" target="_blank" rel="noopener">
      Chrome মাইক অনুমতি গাইড ↗
    </a>
    <button class="btn tiny ghost" onclick="openMicSettings()">⚙️ Chrome মাইক সেটিং</button>
  </div>
</div>

<!-- ইনকামিং কল ওভারলে (ডিফল্ট লুকানো) -->
<div id="incomingModal" class="incoming-modal" style="display: none;">
  <div class="incoming-box">
    <div class="incoming-icon">📞</div>
    <h3 style="margin:0 0 6px; font-size:20px;">ইনকামিং অডিও কল</h3>
    <p id="incomingCallerName" style="font-size:17px; font-weight:700; margin:4px 0 18px; color:var(--teal-2);"></p>
    <div style="display:flex; gap:12px; justify-content:center;">
      <button id="btnAccept" class="btn" style="background:var(--ok); border-color:var(--ok); padding:10px 22px; font-size:16px;">
        📞 ধরুন (Accept)
      </button>
      <button id="btnDecline" class="btn btn-hangup" style="padding:10px 22px; font-size:16px;">
        ✕ কেটে দিন
      </button>
    </div>
  </div>
</div>

<div class="call-container">
  <!-- বাম পাশ: লাইভ কল উইন্ডো -->
  <div>
    <div class="call-card call-hero" id="callPanel" data-phase="idle">
      <div class="call-avatar" id="avatarInitial">📞</div>
      <div id="videoContainer" style="display:none; position:relative; width:100%; aspect-ratio:4/3; background:#111; border-radius:12px; overflow:hidden; margin:12px 0;">
        <video id="remoteVideo" autoplay playsinline style="width:100%; height:100%; object-fit:cover;"></video>
        <video id="localVideo" autoplay playsinline muted style="position:absolute; bottom:8px; right:8px; width:80px; height:60px; object-fit:cover; border-radius:6px; border:2px solid #fff;"></video>
      </div>
      <div class="call-name" id="peerDisplayName">কোনো কল চলমান নেই</div>
      <div style="font-size:13px; color:var(--mut);" id="peerSubText">শিক্ষক নির্বাচন করে কল শুরু করুন</div>
      
      <div>
        <span class="call-phase-badge phase-idle" id="phaseBadge">অপেক্ষমাণ (Idle)</span>
      </div>

      <div class="call-timer" id="callTimer">০০:০০</div>

      <?php /* R-৯: ইনলাইন নোটিশ — ব্লকিং alert নয় */ ?>
      <div id="callNotice" style="display:none; font-size:13px; margin:6px 0;
           padding:8px 10px; border-radius:8px; background:#fff8e1; color:#8d6e00;"></div>

      <!-- কোয়ালিটি মেটার: সংখ্যার পাশে বার (লাল/হলুদ/সবুজ + মান, তাই রঙ
           না-দেখেও বোঝা যায়) — কম্পন/জিটার/হারানো LAN-এর আসল সমস্যা -->
      <div class="qm" id="statsStrip">
        <div class="q"><span>সংযোগ মান</span><span class="bar" id="barQual"><i></i></span><span class="val" id="statQuality">--</span></div>
        <div class="q"><span>বিলম্ব RTT</span><span class="bar" id="barRtt"><i></i></span><span class="val" id="statRtt">--</span></div>
        <div class="q"><span>জিটার</span><span class="bar" id="barJitter"><i></i></span><span class="val" id="statJitter">--</span></div>
        <div class="q"><span>হারানো</span><span class="bar" id="barLoss"><i></i></span><span class="val" id="statLoss">--</span></div>
        <div class="q"><span>বিটরেট</span><span class="bar" id="barBitrate"><i></i></span><span class="val" id="statBitrate">--</span></div>
      </div>

      <div class="call-actions">
        <button id="btnMute" class="btn ghost" disabled>🎤 মাইক বন্ধ</button>
        <button id="btnHangup" class="btn btn-hangup" disabled>🔴 কল শেষ</button>
        <button id="btnForceClean" class="btn ghost" style="font-size:12px;color:var(--mut);border-color:var(--line)"
                onclick="forceCleanCalls()" title="আটকে-থাকা পূর্ববর্তী কল পরিষ্কার করুন">
          🧹 আটকা কল সাফ
        </button>
      </div>
    </div>
  </div>

  <!-- ডান পাশ: শিক্ষক তালিকা ও কল ইতিহাস -->
  <div>
    <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:10px;">
      <h2 style="margin:0;">শিক্ষকদের তালিকা</h2>
      <input type="search" id="teacherSearch" data-role="search" maxlength="60"
             placeholder="🔍 নাম বা ইমেইল" style="max-width:260px;">
    </div>

    <table>
      <thead>
        <tr>
          <th>শিক্ষক</th>
          <th>ইমেইল / পদবী</th>
          <th>প্রেজেন্স (LAN)</th>
          <th>একশন</th>
        </tr>
      </thead>
      <tbody id="teachersTbody">
        <?php foreach ($teachers as $t): ?>
          <tr data-user="<?= h($t['id']) ?>"
              data-name="<?= h(mb_strtolower($t['full_name'])) ?>" data-email="<?= h(mb_strtolower($t['email'])) ?>">
            <td><strong><?= h($t['full_name']) ?></strong></td>
            <td><?= h($t['email']) ?> <span class="badge b-mut"><?= h($t['role']) ?></span></td>
            <td>
              <span class="online-dot" id="dot-<?= h($t['id']) ?>"></span>
              <span id="pres-<?= h($t['id']) ?>" data-when style="font-size:12px; color:var(--mut);">অফলাইন</span>
            </td>
            <td>
              <div style="display:flex; gap:6px; flex-wrap:wrap;">
                <button class="btn tiny btn-call-teacher"
                        data-id="<?= h($t['id']) ?>"
                        data-name="<?= h($t['full_name']) ?>">
                  📞 কল
                </button>
                <button class="btn tiny ghost btn-video-call-teacher"
                        data-id="<?= h($t['id']) ?>"
                        data-name="<?= h($t['full_name']) ?>"
                        style="color:var(--teal-2); border-color:var(--teal-2);">
                  📹 ভিডিও
                </button>
              </div>
            </td>
          </tr>
        <?php endforeach; ?>
      </tbody>
    </table>

    <div style="display:flex; justify-content:space-between; align-items:center; margin-top:30px; margin-bottom:10px;">
      <h2 style="margin:0;">সাম্প্রতিক কলের রেকর্ড</h2>
      <?php if (!empty($recentCalls)): ?>
        <form method="post" action="call.php" style="display:inline;"
              onsubmit="return confirm('সমস্ত পূর্ববর্তী সমাপ্ত কলের রেকর্ড স্থায়ীভাবে মুছে ফেলবেন?');">
          <?= csrf_field() ?>
          <input type="hidden" name="act" value="clear_all_calls">
          <button class="btn tiny ghost" type="submit" style="color:#b3261e; border-color:#b3261e;">
            🧹 সব কলের হিস্টোরি মুছুন
          </button>
        </form>
      <?php endif; ?>
    </div>
    <table>
      <thead>
        <tr>
          <th>সময়</th>
          <th>কলার</th>
          <th>প্রাপক</th>
          <th>স্থায়িত্ব</th>
          <th>অবস্থা</th>
          <th>কারণ</th>
          <th>একশন</th>
        </tr>
      </thead>
      <tbody data-live="calls">
        <?php if (empty($recentCalls)): ?>
          <tr><td colspan="7" style="text-align:center; color:var(--mut);">কোনো কলের রেকর্ড নেই</td></tr>
        <?php else: ?>
          <?php foreach ($recentCalls as $c): ?>
            <tr>
              <td><?= h(substr($c['started_at'], 11, 8)) ?> <small style="color:var(--mut);"><?= h(substr($c['started_at'], 0, 10)) ?></small></td>
              <td><?= h($c['caller_name']) ?></td>
              <td>
                <?php if ($c['callee_user_id'] === null): ?>
                  <span class="badge b-wait">গ্রুপ <?= (int)$c['peer_count'] ?> জন</span><br>
                  <small style="color:var(--mut);"><?= h(mb_substr((string)$c['peer_names'], 0, 60)) ?></small>
                  <?php if (!empty($c['peer_states'])): ?>
                    <br><small style="color:var(--mut);"><?= h(mb_substr((string)$c['peer_states'], 0, 120)) ?></small>
                  <?php endif; ?>
                <?php else: ?>
                  <?= h($c['callee_name']) ?>
                <?php endif; ?>
              </td>
              <td><strong><?= (int)$c['duration_s'] ?>s</strong></td>
              <td>
                <span class="badge <?= $c['state'] === 'ended' ? 'b-ok' : ($c['state'] === 'active' ? 'b-wait' : 'b-no') ?>">
                  <?= h($c['state']) ?>
                </span>
                <?php /* চলমান/ডাক-অবস্থাই কেবল ভাঙার বিষয় — শেষ হওয়ায় বোতাম নেই */ ?>
                <?php if (in_array((string)$c['state'], ['ringing', 'active'], true)): ?>
                  <form method="post" action="call.php" style="display:inline"
                        onsubmit="return confirm('এই কলটি জোর করে শেষ করবেন? দুই পাশেই স্ক্রিন বন্ধ হবে।');">
                    <?= csrf_field() ?>
                    <input type="hidden" name="act" value="end_call">
                    <input type="hidden" name="call_id" value="<?= h((string)$c['id']) ?>">
                    <button class="btn tiny ghost" type="submit"
                            style="color:#b3261e; border-color:#b3261e; margin-left:6px;">🛑 শেষ করুন</button>
                  </form>
                <?php endif; ?>
              </td>
              <td><small style="color:var(--mut);"><?= h($c['end_reason'] ?? '-') ?></small></td>
              <td>
                <form method="post" action="call.php" style="display:inline"
                      onsubmit="return confirm('এই কল রেকর্ডটি মুছে ফেলবেন?');">
                  <?= csrf_field() ?>
                  <input type="hidden" name="act" value="delete_call">
                  <input type="hidden" name="call_id" value="<?= h((string)$c['id']) ?>">
                  <button class="btn tiny ghost" type="submit"
                          title="কল রেকর্ড মুছুন"
                          style="color:#b3261e; border-color:#b3261e;">🗑️</button>
                </form>
              </td>
            </tr>
          <?php endforeach; ?>
        <?php endif; ?>
      </tbody>
    </table>
  </div>
</div>

<script src="assets/rtc.js?v=<?= (int)@filemtime(__DIR__ . '/assets/rtc.js') ?>"></script>
<script>
document.addEventListener('DOMContentLoaded', () => {
  // ─── Secure context + microphone চেক ──────────────────────────────────────
  const isLocalhost = ['localhost', '127.0.0.1', '::1'].includes(window.location.hostname);
  if (!window.isSecureContext && !isLocalhost) {
    document.getElementById('secureWarning').style.display = 'block';
  }

  // পেজ লোডেই মাইক্রোফোন চেক করি (silent — অনুমতি না-দিলে error banner দেখাই)
  checkMic();

  const ADMIN_ID = <?= json_encode($user['id']) ?>;
  const ADMIN_NAME = <?= json_encode($user['full_name']) ?>;
  const ADMIN_TOKEN = <?= json_encode($adminToken) ?>;
  const PRESELECT_ID = <?= json_encode($preselectUser) ?>;
  // ICE (STUN/TURN) config.php থেকে — LAN-এ খালি, ইন্টারনেটে সার্ভার-সেট
  const ICE_SERVERS = <?= json_encode(ice_servers(), JSON_UNESCAPED_SLASHES) ?>;

  const avatarEl = document.getElementById('avatarInitial');
  const peerDisplayEl = document.getElementById('peerDisplayName');
  const peerSubEl = document.getElementById('peerSubText');
  const phaseBadgeEl = document.getElementById('phaseBadge');
  const timerEl = document.getElementById('callTimer');
  const btnMute = document.getElementById('btnMute');
  const btnHangup = document.getElementById('btnHangup');
  const incomingModal = document.getElementById('incomingModal');
  const incomingCallerEl = document.getElementById('incomingCallerName');
  const btnAccept = document.getElementById('btnAccept');
  const btnDecline = document.getElementById('btnDecline');
  const noticeEl = document.getElementById('callNotice');

  let callTimerInterval = null;
  let callSeconds = 0;
  let isMuted = false;

  function formatTime(sec) {
    const m = Math.floor(sec / 60).toString().padStart(2, '0');
    const s = (sec % 60).toString().padStart(2, '0');
    return `${m}:${s}`;
  }

  function startTimer() {
    stopTimer();
    callSeconds = 0;
    timerEl.textContent = formatTime(0);
    callTimerInterval = setInterval(() => {
      callSeconds++;
      timerEl.textContent = formatTime(callSeconds);
    }, 1000);
  }

  function stopTimer() {
    if (callTimerInterval) {
      clearInterval(callTimerInterval);
      callTimerInterval = null;
    }
  }

  // কল ম্যানেজার ইনিশিয়ালাইজ
  const callManager = new BrowserCallManager({
    apiBase: '../api',
    authToken: ADMIN_TOKEN,
    currentUserId: ADMIN_ID,
    currentUserName: ADMIN_NAME,
    iceServers: ICE_SERVERS,

    onStateChange: (phase, info) => {
      // CSS (comm.css) data-phase দেখে রঙ/পালস বদলায় — ব্যাজের লেখার সঙ্গে
      // দ্বন্দ্ব না থাকে বলে phase-গুলোই ম্যাপ করা হলো
      const heroEl = document.getElementById('callPanel');
      if (heroEl) heroEl.setAttribute('data-phase',
        (phase === 'outgoing_ringing' || phase === 'incoming_ringing') ? 'ringing'
          : (phase === 'active' ? 'active' : (phase === 'connecting' ? 'connecting'
              : (phase === 'ended' ? 'ended' : 'idle'))));
      phaseBadgeEl.className = 'call-phase-badge';
      switch (phase) {
        case 'idle':
          phaseBadgeEl.classList.add('phase-idle');
          phaseBadgeEl.textContent = 'অপেক্ষমাণ (Idle)';
          peerDisplayEl.textContent = 'কোনো কল চলমান নেই';
          peerSubEl.textContent = 'শিক্ষক নির্বাচন করে কল শুরু করুন';
          avatarEl.textContent = '📞';
          btnMute.disabled = true;
          btnHangup.disabled = true;
          stopTimer();
          timerEl.textContent = '০০:০০';
          document.getElementById('statQuality').textContent = '--';
          document.getElementById('statRtt').textContent = '--';
          document.getElementById('statJitter').textContent = '--';
          document.getElementById('statLoss').textContent = '--';
          document.getElementById('statBitrate').textContent = '--';
          break;

        case 'outgoing_ringing':
          phaseBadgeEl.classList.add('phase-ringing');
          phaseBadgeEl.textContent = 'রিং হচ্ছে...';
          peerDisplayEl.textContent = info.peerName || 'শিক্ষক';
          peerSubEl.textContent = 'ওপাশের উত্তরের অপেক্ষা করা হচ্ছে';
          avatarEl.textContent = (info.peerName || 'U').charAt(0).toUpperCase();
          btnMute.disabled = false;
          btnHangup.disabled = false;
          break;

        case 'incoming_ringing':
          phaseBadgeEl.classList.add('phase-ringing');
          phaseBadgeEl.textContent = 'ইনকামিং কল আসছে!';
          peerDisplayEl.textContent = info.peerName || 'শিক্ষক';
          peerSubEl.textContent = 'কল রিসিভ বা বাতিল করুন';
          avatarEl.textContent = (info.peerName || 'U').charAt(0).toUpperCase();
          break;

        case 'connecting':
          phaseBadgeEl.classList.add('phase-ringing');
          phaseBadgeEl.textContent = 'সংযোগ স্থাপন হচ্ছে...';
          btnMute.disabled = false;
          btnHangup.disabled = false;
          break;

        case 'active':
          phaseBadgeEl.classList.add('phase-active');
          phaseBadgeEl.textContent = 'সংযুক্ত (Active)';
          peerSubEl.textContent = info.mode === 'video' ? '📹 ভিডিও কল চলমান' : '📞 অডিও কল চলমান';
          if (info.mode === 'video') {
            document.getElementById('videoContainer').style.display = 'block';
            avatarEl.style.display = 'none';
          }
          btnMute.disabled = false;
          btnHangup.disabled = false;
          startTimer();
          break;

        case 'ended':
          phaseBadgeEl.classList.add('phase-ended');
          phaseBadgeEl.textContent = 'কল সমাপ্ত';
          peerSubEl.textContent = 'কল বিচ্ছিন্ন হয়েছে';
          document.getElementById('videoContainer').style.display = 'none';
          avatarEl.style.display = 'inline-flex';
          btnMute.disabled = true;
          btnHangup.disabled = true;
          stopTimer();
          break;
      }
    },

    onQuality: (q) => {
      document.getElementById('statQuality').textContent = q.quality;
      document.getElementById('statRtt').textContent = q.rtt;
      document.getElementById('statJitter').textContent = q.jitter;
      document.getElementById('statLoss').textContent = q.lost;
      document.getElementById('statBitrate').textContent = q.bitrate;
      // সংখ্যা থেকে শতাংশ: কম-ভালো (RTT/জিটার/হারানো) বা বেশি-ভালো (বিটরেট)
      const num = (v) => { const x = parseFloat(String(v).replace(/[^0-9.-]/g, '')); return isNaN(x) ? 0 : x; };
      const meter = (id, pct, bad) => {
        const b = document.getElementById(id);
        if (!b) return;
        b.firstElementChild.style.width = Math.max(0, Math.min(100, pct)) + '%';
        b.className = 'bar' + (bad === true ? ' bad' : (bad === 'mid' ? ' mid' : ''));
      };
      const rtt = num(q.rtt), jit = num(q.jitter), lost = num(q.lost), kbps = num(q.bitrate);
      meter('barRtt', 100 - Math.min(100, (rtt / 400) * 100), rtt > 250 ? true : (rtt > 120 ? 'mid' : false));
      meter('barJitter', 100 - Math.min(100, (jit / 120) * 100), jit > 60 ? true : (jit > 30 ? 'mid' : false));
      meter('barLoss', 100 - Math.min(100, (lost / 40) * 100), lost > 15 ? true : (lost > 5 ? 'mid' : false));
      meter('barBitrate', Math.min(100, (kbps / 40) * 100), kbps > 0 && kbps < 16 ? 'mid' : false);
      meter('barQual', q.quality && /ভাল|achch|excellent|ভালো/i.test(String(q.quality)) ? 92 : 55, false);
    },

    onIncomingCall: (call) => {
      incomingCallerEl.textContent = call.callerName || 'মাদ্রাসার শিক্ষক';
      incomingModal.style.display = 'flex';
    },

    onError: (msg) => {
      // পুরোনো আচরণ alert() — পুরো ট্যাব আটকে দিত; এখন টোস্ট + inline notice
      const nl = document.getElementById('callNotice');
      if (nl) {
        nl.textContent = msg.split('\n')[0]; // প্রথম লাইন মাত্র (বাকিটা বিস্তারিত)
        nl.style.display = 'block';
        nl.style.background = '#ffebee';
        nl.style.color = 'var(--err)';
        nl.style.border = '1px solid #ef9a9a';
      }
      // মাইক সমস্যা হলে error banner খুলে দিন
      if (msg.includes('মাইক') || msg.includes('device') || msg.includes('Device')
          || msg.includes('NotFound') || msg.includes('NotAllowed') || msg.includes('NotReadable')) {
        const eb = document.getElementById('micErrBanner');
        const em = document.getElementById('micErrMsg');
        if (eb && em) { em.textContent = msg.split('\n')[0]; eb.style.display = 'block'; }
      }
    },

    // R-৯: ক্যালি/প্রেরকের ডেলিভারি-অবস্থা ইনলাইন দেখায় (ফোনের UI-এর সমমান)
    onNotice: (msg) => {
      if (!noticeEl) return;
      noticeEl.textContent = msg || '';
      noticeEl.style.display = msg ? 'block' : 'none';
    },

    onPresenceUpdate: (onlineSet) => {
      document.querySelectorAll('.online-dot').forEach(dot => {
        const uid = dot.id.replace('dot-', '');
        const isOnline = onlineSet.has(uid);
        const presLabel = document.getElementById('pres-' + uid);
        if (isOnline) {
          dot.classList.add('on');
          if (presLabel) {
            presLabel.textContent = 'অনলাইন';
            presLabel.style.color = 'var(--ok)';
          }
        } else {
          dot.classList.remove('on');
          if (presLabel) {
            presLabel.textContent = 'অফলাইন';
            presLabel.style.color = 'var(--mut)';
          }
        }
      });
    }
  });

  callManager.localVideo = document.getElementById('localVideo');
  callManager.remoteVideo = document.getElementById('remoteVideo');
  callManager.init();

  // ─── Tab/window বন্ধ করার আগে কল শেষ করা ──────────────────────────────
  window.addEventListener('beforeunload', () => {
    if (callManager.phase !== 'idle' && callManager.callId) {
      callManager.hangup('tab_closed');
    }
  });

  // শিক্ষক খোঁজা (ফিল্টার)
  document.getElementById('teacherSearch').addEventListener('input', (e) => {
    const q = e.target.value.toLowerCase().trim();
    document.querySelectorAll('#teachersTbody tr').forEach(row => {
      const name = row.getAttribute('data-name') || '';
      const email = row.getAttribute('data-email') || '';
      row.style.display = (!q || name.includes(q) || email.includes(q)) ? '' : 'none';
    });
  });

  // কল করার বোতাম ক্লিক
  document.querySelectorAll('.btn-call-teacher').forEach(btn => {
    btn.addEventListener('click', async () => {
      const uid = btn.getAttribute('data-id');
      const uname = btn.getAttribute('data-name');
      await callManager.placeCall(uid, uname);
    });
  });

  // ভিডিও কল বোতাম ক্লিক
  document.querySelectorAll('.btn-video-call-teacher').forEach(btn => {
    btn.addEventListener('click', async () => {
      const uid = btn.getAttribute('data-id');
      const uname = btn.getAttribute('data-name');
      await callManager.placeVideoCall(uid, uname);
    });
  });

  // হ্যাংআপ
  btnHangup.addEventListener('click', () => {
    callManager.hangup('hangup');
  });

  // মাইক মিউট
  btnMute.addEventListener('click', () => {
    isMuted = !isMuted;
    callManager.mute(isMuted);
    btnMute.textContent = isMuted ? '🔇 মাইক চালু' : '🎤 মাইক বন্ধ';
    btnMute.classList.toggle('ghost', !isMuted);
  });

  // ইনকামিং কল একশন
  btnAccept.addEventListener('click', () => {
    incomingModal.style.display = 'none';
    callManager.acceptCall();
  });

  btnDecline.addEventListener('click', () => {
    incomingModal.style.display = 'none';
    callManager.declineCall();
  });

  // যদি ইউআরএল প্যারামিটারে ইউজার আইডি থাকে তবে সরাসরি কল প্রস্তুত
  if (PRESELECT_ID) {
    const btn = document.querySelector(`.btn-call-teacher[data-id="${PRESELECT_ID}"]`);
    if (btn) btn.click();
  }
});
</script>

<div id="commToasts"></div>
<script>
/* ═══ আটকা কল সাফ করার ফাংশন ═══ */
async function forceCleanCalls() {
  const btn = document.getElementById('btnForceClean');
  if (btn) { btn.disabled = true; btn.textContent = '⏳ সাফ হচ্ছে…'; }
  try {
    const r = await fetch('call_clean.php', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ csrf: document.querySelector('meta[name="csrf"]')?.content || '' })
    });
    const d = await r.json().catch(() => ({}));
    if (btn) { btn.disabled = false; btn.textContent = '🧹 আটকা কল সাফ'; }
    const nl = document.getElementById('callNotice');
    if (nl) {
      nl.textContent = d.msg || ('✓ ' + (d.cleaned || 0) + 'টি আটকা কল সাফ হয়েছে — এখন নতুন কল করুন।');
      nl.style.display = 'block';
      nl.style.background = '#e8f5e9';
      nl.style.color = 'var(--ok)';
      nl.style.border = '1px solid #a5d6a7';
    }
  } catch(e) {
    if (btn) { btn.disabled = false; btn.textContent = '🧹 আটকা কল সাফ'; }
  }
}

/* ═══ মাইক্রোফোন চেকার ═══ */
async function checkMic() {
  const ok  = document.getElementById('micCheckBanner');
  const err = document.getElementById('micErrBanner');
  const nm  = document.getElementById('micDeviceName');
  const em  = document.getElementById('micErrMsg');

  if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
    if (err) { err.style.display = 'block'; em.textContent = 'এই ব্রাউজার getUserMedia সমর্থন করে না। Chrome বা Edge ব্যবহার করুন।'; }
    return;
  }

  /* Permission API দিয়ে আগেভাগে দেখা (ব্লক না করে) */
  try {
    if (navigator.permissions) {
      const perm = await navigator.permissions.query({ name: 'microphone' });
      if (perm.state === 'denied') {
        if (ok) ok.style.display = 'none';
        if (err) {
          err.style.display = 'block';
          em.textContent = 'মাইক্রোফোনের অনুমতি ব্লক করা আছে। ঠিকানা বারের 🔒 আইকনে ক্লিক করুন → মাইক্রোফোন → অনুমতি দিন → রিফ্রেশ করুন।';
        }
        return;
      }
    }
  } catch (_) {}

  /* সত্যিকারের device চেক */
  let stream = null;
  try {
    stream = await navigator.mediaDevices.getUserMedia({ audio: true, video: false });
    /* সফল — device নাম খোঁজা */
    let devName = '';
    try {
      const devices = await navigator.mediaDevices.enumerateDevices();
      const mic = devices.find(d => d.kind === 'audioinput' && d.deviceId !== '');
      if (mic) devName = mic.label || 'মাইক্রোফোন';
    } catch (_) {}
    if (ok) { ok.style.display = 'block'; if (nm) nm.textContent = devName ? '(' + devName + ')' : ''; }
    if (err) err.style.display = 'none';
  } catch (e) {
    if (ok) ok.style.display = 'none';
    if (err) {
      err.style.display = 'block';
      const n = e.name || '';
      let msg = '';
      if (n === 'NotAllowedError' || n === 'PermissionDeniedError') {
        msg = 'মাইক্রোফোনের অনুমতি দেওয়া হয়নি। ঠিকানা বারের 🔒 আইকনে ক্লিক → মাইক্রোফোন → অনুমতি দিন → পেজ রিফ্রেশ করুন।';
      } else if (n === 'NotFoundError' || n === 'DevicesNotFoundError') {
        msg = 'কম্পিউটারে কোনো মাইক্রোফোন পাওয়া যায়নি। একটি হেডসেট বা USB মাইক্রোফোন সংযুক্ত করুন।';
      } else if (n === 'NotReadableError' || n === 'TrackStartError') {
        msg = 'মাইক্রোফোন অন্য একটি অ্যাপ ব্যবহার করছে (Zoom, Teams, Skype ইত্যাদি)। ওই অ্যাপ বন্ধ করুন।';
      } else {
        msg = 'মাইক্রোফোন সমস্যা: ' + (e.message || n || 'অজানা ত্রুটি');
      }
      if (em) em.textContent = msg;
    }
  } finally {
    if (stream) { stream.getTracks().forEach(t => t.stop()); }
  }
}

function openMicSettings() {
  /* Chrome-এর মিডিয়া সেটিং পেজ খোলে */
  window.open('chrome://settings/content/microphone', '_blank');
  /* Chrome block করলে fallback */
  setTimeout(() => {
    window.open('https://support.google.com/chrome/answer/2693767', '_blank');
  }, 500);
}
</script>
<script src="assets/comm_live.js" data-api="comm_ajax.php"></script>

<?php
layout_footer();

