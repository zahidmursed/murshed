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

$user = require_admin_panel();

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
                                 WHERE p2.call_id = c.id AND p2.state <> 'declined') AS peer_names
                          FROM call_sessions c
                          JOIN users u1 ON u1.id = c.caller_user_id
                          LEFT JOIN users u2 ON u2.id = c.callee_user_id
                         ORDER BY c.started_at DESC LIMIT 12");
$recentCalls = $histRes ? $histRes->fetch_all(MYSQLI_ASSOC) : [];

$preselectUser = trim((string)($_GET['user_id'] ?? ''));

layout_header('লাইভ অডিও কল (ব্রাউজার ↔ অ্যাপ)', $user);
?>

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
  ⚠️ <strong>সতর্কতা:</strong> মাইক্রোফোন ও কল পরিচালনার জন্য ব্রাউজারে <strong>HTTPS</strong> বা <strong>localhost</strong> কনটেক্সট আবশ্যক।<br>
  অনুগ্রহ করে <a href="https://localhost/Jamiatussunnah_apps/admin/call.php" style="color:#004085; text-decoration:underline;">https://localhost/Jamiatussunnah_apps/admin/call.php</a> অথবা আপনার অফিস পিসির পিন-করা HTTPS ঠিকানায় ব্রাউজারটি ওপেন করুন।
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
    <div class="call-card" id="callPanel">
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

      <div class="call-stats-strip" id="statsStrip">
        <div><strong>সংযোগ মান:</strong> <span id="statQuality">--</span></div>
        <div><strong>বিলম্ব (RTT):</strong> <span id="statRtt">--</span> ms &nbsp;|&nbsp; <strong>জিটার:</strong> <span id="statJitter">--</span> ms</div>
        <div><strong>প্যাকেট লস:</strong> <span id="statLoss">--</span> &nbsp;|&nbsp; <strong>বিটরেট:</strong> <span id="statBitrate">--</span> kbps</div>
      </div>

      <div class="call-actions">
        <button id="btnMute" class="btn ghost" disabled>🎤 মাইক বন্ধ</button>
        <button id="btnHangup" class="btn btn-hangup" disabled>🔴 কল শেষ</button>
      </div>
    </div>
  </div>

  <!-- ডান পাশ: শিক্ষক তালিকা ও কল ইতিহাস -->
  <div>
    <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:10px;">
      <h2 style="margin:0;">শিক্ষকদের তালিকা</h2>
      <input type="text" id="teacherSearch" placeholder="শিক্ষক খুঁজুন..." style="max-width:240px;">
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
          <tr data-name="<?= h(mb_strtolower($t['full_name'])) ?>" data-email="<?= h(mb_strtolower($t['email'])) ?>">
            <td><strong><?= h($t['full_name']) ?></strong></td>
            <td><?= h($t['email']) ?> <span class="badge b-mut"><?= h($t['role']) ?></span></td>
            <td>
              <span class="online-dot" id="dot-<?= h($t['id']) ?>"></span>
              <span id="pres-<?= h($t['id']) ?>" style="font-size:12px; color:var(--mut);">অফলাইন</span>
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

    <h2 style="margin-top:30px;">সাম্প্রতিক কলের রেকর্ড</h2>
    <table>
      <thead>
        <tr>
          <th>সময়</th>
          <th>কলার</th>
          <th>প্রাপক</th>
          <th>স্থায়িত্ব</th>
          <th>অবস্থা</th>
          <th>কারণ</th>
        </tr>
      </thead>
      <tbody>
        <?php if (empty($recentCalls)): ?>
          <tr><td colspan="6" style="text-align:center; color:var(--mut);">কোনো কলের রেকর্ড নেই</td></tr>
        <?php else: ?>
          <?php foreach ($recentCalls as $c): ?>
            <tr>
              <td><?= h(substr($c['started_at'], 11, 8)) ?> <small style="color:var(--mut);"><?= h(substr($c['started_at'], 0, 10)) ?></small></td>
              <td><?= h($c['caller_name']) ?></td>
              <td>
                <?php if ($c['callee_user_id'] === null): ?>
                  <span class="badge b-wait">গ্রুপ <?= (int)$c['peer_count'] ?> জন</span><br>
                  <small style="color:var(--mut);"><?= h(mb_substr((string)$c['peer_names'], 0, 60)) ?></small>
                <?php else: ?>
                  <?= h($c['callee_name']) ?>
                <?php endif; ?>
              </td>
              <td><strong><?= (int)$c['duration_s'] ?>s</strong></td>
              <td>
                <span class="badge <?= $c['state'] === 'ended' ? 'b-ok' : ($c['state'] === 'active' ? 'b-wait' : 'b-no') ?>">
                  <?= h($c['state']) ?>
                </span>
              </td>
              <td><small style="color:var(--mut);"><?= h($c['end_reason'] ?? '-') ?></small></td>
            </tr>
          <?php endforeach; ?>
        <?php endif; ?>
      </tbody>
    </table>
  </div>
</div>

<script src="assets/rtc.js"></script>
<script>
document.addEventListener('DOMContentLoaded', () => {
  if (!window.isSecureContext) {
    document.getElementById('secureWarning').style.display = 'block';
  }

  const ADMIN_ID = <?= json_encode($user['id']) ?>;
  const ADMIN_NAME = <?= json_encode($user['full_name']) ?>;
  const ADMIN_TOKEN = <?= json_encode($adminToken) ?>;
  const PRESELECT_ID = <?= json_encode($preselectUser) ?>;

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

    onStateChange: (phase, info) => {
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
    },

    onIncomingCall: (call) => {
      incomingCallerEl.textContent = call.callerName || 'মাদ্রাসার শিক্ষক';
      incomingModal.style.display = 'flex';
    },

    onError: (msg) => {
      alert(msg);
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

<?php
layout_footer();

