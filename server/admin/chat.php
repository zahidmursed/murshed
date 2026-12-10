<?php
/**
 * admin/chat.php — অ্যাডমিনের জন্য দুই-দিকের লাইভ চ্যাট-ভিউ (পাঠানো + লাইভ দেখা + লাইভ কল)।
 *
 * কেন আলাদা পাতা: `users.php`-এর «💬 বার্তা» মডাল একমুখী (পাঠানো যায়, উত্তর
 * দেখা যায় না), আর `messages.php`/`comm_ajax.php` নজরদারি-পথ — N-১৩ অনুযায়ী
 * ১-to-১ বার্তার লেখা সেখানে কুয়েরিতেই আনা হয় না। এই পাতাটি ভিন্ন: অ্যাডমিন
 * **নিজে সদস্য** such as কথোপকথনগুলো অ্যাপের নিজের API দিয়ে চালায় (টোকেন =
 * `browser-admin`, call.php/users.php-এর মতোই)। সদস্যপদ-যাচাই PHP-তেই
 * (`chat_membership`), তাই অন্যের ব্যক্তিগত থ্রেড এখানেও ঢোকে না — N-১৩ অটুট।
 *
 * লাইভ-লেয়ার (assets/chat_live.js): WebSocket :8090-এ `{type:'auth', token}` →
 * `message:new`/`message:edited`/`message:deleted`/`typing`/`read`/`presence`
 * ফ্রেম; কনটেন্ট সর্বদা `messages_pull.php` থেকে সদস্যপদ পেরিয়ে আসে (ws ফ্রেমে
 * লেখা নেই)। ws না-থাকলে ৪ সেকেন্ড পোলিং-ফলব্যাক। কল: `assets/rtc.js`-এর
 * BrowserCallManager (call.php-তে প্রমাণিত), অডিও+ভিডিও, ইনকামিং রিংসহ।
 *
 * নিরাপত্তা: পাতা শুধু admin role; সব আউটপুট DOM-এ textContent দিয়ে বসে
 * (innerHTML-এ ইউজার-কনটেন্ট নেই); টোকেন শুধু JS-কনফিগে (URL-এ নয়)।
 */
declare(strict_types=1);

require_once __DIR__ . '/_guard.php';
require_once __DIR__ . '/_layout.php';
require_once __DIR__ . '/../api/_chat_lib.php';

$user = require_admin_panel();

/**
 * ব্রাউজার-অ্যাডমিন টোকেন — call.php/users.php-এর হুবহু একই লজিক (একই
 * `device_id='browser-admin'` সারি), তা তিন পাতা এক টোকেনেই চলে।
 */
if (!function_exists('get_browser_admin_token')) {
    function get_browser_admin_token(string $userId): string
    {
        $st = db()->prepare(
            "SELECT token FROM auth_tokens
              WHERE user_id = ? AND device_id = 'browser-admin' AND expires_at > NOW()
              LIMIT 1");
        $st->bind_param('s', $userId);
        $st->execute();
        $row = $st->get_result()->fetch_assoc();
        $st->close();
        if ($row && !empty($row['token'])) {
            return (string)$row['token'];
        }
        $token = 'WEB' . bin2hex(random_bytes(24));
        $st = db()->prepare(
            "INSERT INTO auth_tokens (token, user_id, device_id, device_model, created_at, expires_at)
             VALUES (?, ?, 'browser-admin', 'Chrome/Browser (Admin Web)', NOW(), DATE_ADD(NOW(), INTERVAL 7 DAY))");
        $st->bind_param('ss', $token, $userId);
        $st->execute();
        $st->close();
        return $token;
    }
}

$adminToken = get_browser_admin_token($user['id']);
$preselect  = substr(trim((string)($_GET['conv'] ?? '')), 0, 36);
$peerParam  = substr(trim((string)($_GET['peer'] ?? '')), 0, 36);

layout_header('লাইভ চ্যাট', $user);
?>
<style>
/* লাইভ চ্যাট-ভিউ (স্বয়ংসম্পূর্ণ — প্যানেলের style.css-এর সাথে সংঘর্ষ এড়াতে উপসর্গ chat-) */
.chat-bar{display:flex;align-items:center;gap:10px;flex-wrap:wrap;margin:8px 0 12px}
.chat-pill{display:inline-flex;align-items:center;gap:6px;padding:3px 12px;border-radius:999px;font-size:13px;background:#eef2f7;border:1px solid #d7dee8;color:#333}
.chat-pill.ok{background:#e8f5e9;border-color:#a5d6a7;color:#1b5e20}
.chat-pill.bad{background:#ffebee;border-color:#ef9a9a;color:#b71c1c}
.chat-hint{font-size:12px;color:#667}
.chat-grid{display:grid;grid-template-columns:310px 1fr;gap:12px;min-height:540px}
@media (max-width:860px){.chat-grid{grid-template-columns:1fr}}
.chat-side{border:1px solid #d7dee8;border-radius:10px;background:#fff;display:flex;flex-direction:column;overflow:hidden}
.chat-side-top{padding:10px;border-bottom:1px solid #e3e8ef;display:flex;gap:8px}
.chat-side-top input{flex:1;min-width:0;padding:6px 10px;border:1px solid #cfd6e0;border-radius:8px;font-size:13px}
.chat-newbtn{padding:6px 12px;border:1px solid #1565c0;background:#1565c0;color:#fff;border-radius:8px;cursor:pointer;font-size:13px;white-space:nowrap}
.chat-newbtn:hover{background:#0d47a1}
.chat-list{overflow-y:auto;flex:1;max-height:560px}
.chat-item{display:block;width:100%;text-align:left;padding:10px 12px;border:0;border-bottom:1px solid #eef1f6;background:#fff;cursor:pointer;font:inherit}
.chat-item:hover{background:#f4f7fb}
.chat-item.on{background:#e3f0fd}
.chat-item .t{display:flex;align-items:center;gap:6px;font-weight:600;font-size:14px;color:#222}
.chat-item .p{font-size:12px;color:#667;margin-top:2px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.chat-item .meta{margin-left:auto;font-size:11px;color:#889;font-weight:400}
.chat-dot{width:9px;height:9px;border-radius:50%;background:#b0bec5;display:inline-block;flex:none}
.chat-dot.on{background:#2e7d32}
.chat-unread{background:#d32f2f;color:#fff;border-radius:999px;font-size:11px;padding:1px 7px;margin-left:6px}
.chat-thread{border:1px solid #d7dee8;border-radius:10px;background:#fff;display:flex;flex-direction:column;overflow:hidden}
.chat-thead{display:flex;align-items:center;gap:10px;padding:10px 14px;border-bottom:1px solid #e3e8ef;background:#fafbfd}
.chat-thead .name{font-weight:700;font-size:15px}
.chat-thead .sub{font-size:12px;color:#667}
.chat-callbtns{margin-left:auto;display:flex;gap:8px}
.chat-callbtns button{padding:6px 12px;border-radius:8px;border:1px solid #2e7d32;background:#fff;color:#2e7d32;cursor:pointer;font-size:13px}
.chat-callbtns button:hover{background:#e8f5e9}
.chat-msgs{flex:1;overflow-y:auto;padding:14px;background:#f4f6f9;min-height:340px;max-height:520px}
.chat-empty{color:#778;text-align:center;padding:40px 16px;font-size:14px}
.chat-row{display:flex;margin:6px 0}
.chat-row.mine{justify-content:flex-end}
.chat-bubble{max-width:72%;padding:7px 11px;border-radius:12px;background:#fff;border:1px solid #e0e5ec;font-size:14px;color:#222;position:relative;word-wrap:break-word;white-space:pre-wrap}
.chat-row.mine .chat-bubble{background:#dcefdc;border-color:#bcd9bc}
.chat-bubble .who{font-size:11px;font-weight:700;color:#1565c0;margin-bottom:2px}
.chat-bubble .tm{font-size:10px;color:#889;margin-left:8px;white-space:nowrap}
.chat-bubble .tick{font-size:11px;color:#5a8a5a;margin-left:4px}
.chat-bubble .tick.read{color:#1565c0}
.chat-bubble .editedmark{font-size:10px;color:#889}
.chat-bubble.deleted{color:#889;font-style:italic;background:#f1f2f4}
.chat-bubble.pending{opacity:.55}
.chat-quote{border-left:3px solid #90a4ae;background:#eceff1;border-radius:4px;padding:3px 8px;font-size:12px;color:#546e7a;margin-bottom:4px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:100%}
.chat-att{display:flex;align-items:center;gap:8px;margin-top:4px}
.chat-att button{padding:3px 10px;border-radius:6px;border:1px solid #1565c0;background:#fff;color:#1565c0;cursor:pointer;font-size:12px}
.chat-att-img{max-width:240px;max-height:180px;border-radius:8px;margin-top:6px;display:block;cursor:pointer}
.chat-acts{display:none;gap:6px;margin-top:4px}
.chat-row:hover .chat-acts{display:flex}
.chat-acts button{border:0;background:none;color:#1565c0;font-size:11px;cursor:pointer;padding:0}
.chat-sys{text-align:center;color:#78909c;font-size:12px;margin:8px 0}
.chat-typing{min-height:18px;padding:0 14px;font-size:12px;color:#2e7d32;background:#f4f6f9}
.chat-compose{border-top:1px solid #e3e8ef;padding:10px;background:#fafbfd}
.chat-replychip{display:none;align-items:center;gap:8px;font-size:12px;color:#546e7a;background:#eceff1;border-radius:6px;padding:4px 8px;margin-bottom:6px}
.chat-replychip button{border:0;background:none;cursor:pointer;color:#b71c1c;font-size:13px}
.chat-compose-row{display:flex;gap:8px}
.chat-compose textarea{flex:1;resize:vertical;min-height:44px;max-height:140px;padding:8px 10px;border:1px solid #cfd6e0;border-radius:8px;font:inherit;font-size:14px}
.chat-send{padding:8px 18px;border:0;border-radius:8px;background:#1565c0;color:#fff;cursor:pointer;font-size:14px}
.chat-send:disabled{background:#90a4ae;cursor:default}
.chat-note{font-size:11px;color:#78909c;margin-top:6px}
/* মডাল (নতুন বার্তা + ইনকামিং কল) */
.chat-modal{display:none;position:fixed;inset:0;background:rgba(15,25,40,.45);z-index:60;align-items:center;justify-content:center}
.chat-modal .box{background:#fff;border-radius:12px;max-width:430px;width:92%;max-height:80vh;overflow:auto;padding:18px;box-shadow:0 10px 40px rgba(0,0,0,.25)}
.chat-modal h2{margin:0 0 10px;font-size:17px}
.chat-modal .x{float:right;border:0;background:none;font-size:20px;cursor:pointer;color:#667}
.chat-pick{display:flex;align-items:center;gap:8px;width:100%;text-align:left;padding:9px 10px;border:1px solid #e3e8ef;border-radius:8px;background:#fff;cursor:pointer;margin-bottom:6px;font:inherit;font-size:14px}
.chat-pick:hover{background:#f4f7fb}
.chat-pick .role{margin-left:auto;font-size:11px;color:#889}
/* কল-প্যানেল (ভাসমান) */
.chat-callpanel{display:none;position:fixed;right:18px;bottom:18px;width:340px;background:#10202f;color:#eee;border-radius:14px;padding:14px;z-index:55;box-shadow:0 10px 36px rgba(0,0,0,.4)}
.chat-callpanel .ph{font-size:13px;color:#9fc3e8}
.chat-callpanel .peer{font-size:16px;font-weight:700;margin:2px 0}
.chat-callpanel .timer{font-size:13px;color:#b8c9d9}
.chat-callpanel .qual{font-size:11px;color:#8fa5b8;margin-top:4px;min-height:14px}
.chat-callpanel .notice{font-size:12px;color:#ffd54f;margin-top:4px;min-height:14px}
.chat-callbtnrow{display:flex;gap:8px;margin-top:10px}
.chat-callbtnrow button{flex:1;padding:8px 6px;border-radius:8px;border:0;cursor:pointer;font-size:13px}
.chat-c-mute{background:#37474f;color:#eee}
.chat-c-mute.on{background:#ff8f00;color:#222}
.chat-c-hangup{background:#d32f2f;color:#fff}
.chat-videobox{display:none;position:relative;margin-top:8px}
.chat-videobox video.remote{width:100%;border-radius:8px;background:#000;max-height:240px}
.chat-videobox video.local{position:absolute;right:6px;bottom:6px;width:84px;border-radius:6px;border:1px solid #456;background:#000}
.chat-incoming .box{text-align:center}
.chat-incoming .caller{font-size:19px;font-weight:700;margin:8px 0}
.chat-incoming .mode{font-size:13px;color:#667;margin-bottom:12px}
.chat-incoming .row{display:flex;gap:10px}
.chat-incoming .row button{flex:1;padding:10px;border-radius:8px;border:0;cursor:pointer;font-size:15px}
.chat-accept{background:#2e7d32;color:#fff}
.chat-decline{background:#d32f2f;color:#fff}
.chat-toast{position:fixed;left:50%;bottom:24px;transform:translateX(-50%);background:#263238;color:#fff;padding:9px 18px;border-radius:8px;font-size:13px;z-index:80;display:none;max-width:80%}
.chat-toast.err{background:#b71c1c}
.chat-secure{display:none;background:#fff8e1;border:1px solid #ffe082;border-radius:8px;padding:10px 14px;font-size:13px;color:#6d4c00;margin-bottom:10px}
</style>

<div class="chat-secure" id="chatSecure">
  ⚠️ মাইক/ক্যামেরার জন্য <b>HTTPS বা localhost</b> আবশ্যক। এখন চলছে: <span id="chatOrigin"></span> —
  <a href="http://localhost/Jamiatussunnah_apps/admin/chat.php">localhost সংস্করণ</a> অথবা
  <a href="http://127.0.0.1/Jamiatussunnah_apps/admin/chat.php">127.0.0.1 সংস্করণ</a> খুলুন।
</div>

<div class="chat-bar">
  <span class="chat-pill" id="chatWsPill">রিয়েলটাইম: সংযোগ হচ্ছে…</span>
  <span class="chat-pill" id="chatOnlinePill">অনলাইন: —</span>
  <span class="chat-hint">কেবল আপনার নিজের কথোপকথন (সদস্যপদ-যাচাই করা) — অন্যের ১-to-১ লেখা এখানেও নেই (N-১৩)</span>
</div>

<div class="chat-grid">
  <div class="chat-side">
    <div class="chat-side-top">
      <button class="chat-newbtn" id="chatNewBtn" type="button">＋ নতুন বার্তা</button>
      <input type="text" id="chatSearch" placeholder="কথোপকথন খুঁজুন…" aria-label="কথোপকথন খুঁজুন">
    </div>
    <div class="chat-list" id="chatList">
      <div class="chat-empty">তালিকা লোড হচ্ছে…</div>
    </div>
  </div>

  <div class="chat-thread">
    <div class="chat-thead">
      <div>
        <div class="name" id="chatPeerName">কথোপকথন বেছে নিন</div>
        <div class="sub" id="chatPeerSub">বাঁ পাশ থেকে একটি থ্রেড খুলুন, অথবা «নতুন বার্তা» দিন</div>
      </div>
      <div class="chat-callbtns" id="chatCallBtns" style="display:none">
        <button type="button" id="chatAudioBtn" title="অডিও কল">📞 অডিও</button>
        <button type="button" id="chatVideoBtn" title="ভিডিও কল">📹 ভিডিও</button>
      </div>
    </div>
    <div class="chat-msgs" id="chatMsgs">
      <div class="chat-empty">এখানে বার্তা দেখা যাবে — পাঠানো ও প্রাপ্তি দুই-ই লাইভ।</div>
    </div>
    <div class="chat-typing" id="chatTyping"></div>
    <div class="chat-compose">
      <div class="chat-replychip" id="chatReplyChip">
        <span id="chatReplyText"></span>
        <button type="button" id="chatReplyCancel" title="বাতিল">✕</button>
      </div>
      <div class="chat-compose-row">
        <textarea id="chatBody" rows="2" maxlength="4000" placeholder="বার্তা লিখুন… (Enter = পাঠান, Shift+Enter = নতুন লাইন)" disabled></textarea>
        <button class="chat-send" id="chatSend" type="button" disabled>পাঠান</button>
      </div>
      <div class="chat-note">ফাইল-বার্তা এখান থেকে পাঠানো যায় না (অ্যাপ থেকে পাঠান) — প্রাপ্ত ফাইল নামানো/দেখা যায়। গ্রুপে কল নেই (ব্রাউজার ১-to-১)।</div>
    </div>
  </div>
</div>

<!-- নতুন কথোপকথন: ইউজার-তালিকা -->
<div class="chat-modal" id="chatNewModal" role="dialog" aria-modal="true" aria-label="নতুন বার্তা">
  <div class="box">
    <button class="x" type="button" id="chatNewClose" aria-label="বন্ধ">×</button>
    <h2>💬 কার সাথে কথা বলবেন?</h2>
    <div id="chatPeople"><div class="chat-empty">তালিকা লোড হচ্ছে…</div></div>
  </div>
</div>

<!-- ইনকামিং কল -->
<div class="chat-modal chat-incoming" id="chatIncoming" role="dialog" aria-modal="true" aria-label="ইনকামিং কল">
  <div class="box">
    <div style="font-size:34px" id="chatIncomingIcon">📞</div>
    <div class="caller" id="chatIncomingName">—</div>
    <div class="mode" id="chatIncomingMode">অডিও কল আসছে…</div>
    <div class="row">
      <button class="chat-decline" type="button" id="chatDecline">অস্বীকার</button>
      <button class="chat-accept" type="button" id="chatAccept">রিসিভ</button>
    </div>
  </div>
</div>

<!-- ভাসমান কল-প্যানেল -->
<div class="chat-callpanel" id="chatCallPanel">
  <div class="ph" id="chatCallPhase">—</div>
  <div class="peer" id="chatCallPeer">—</div>
  <div class="timer" id="chatCallTimer">০০:০০</div>
  <div class="chat-videobox" id="chatVideoBox">
    <video class="remote" id="chatRemoteVideo" autoplay playsinline></video>
    <video class="local" id="chatLocalVideo" autoplay playsinline muted></video>
  </div>
  <div class="qual" id="chatCallQual"></div>
  <div class="notice" id="chatCallNotice"></div>
  <div class="chat-callbtnrow">
    <button class="chat-c-mute" type="button" id="chatMute">🎤 মিউট</button>
    <button class="chat-c-mute" type="button" id="chatCamToggle" style="display:none">📷 ক্যামেরা</button>
    <button class="chat-c-hangup" type="button" id="chatHangup">শেষ করুন</button>
  </div>
</div>

<div class="chat-toast" id="chatToast"></div>

<script>
window.CHAT_CFG = <?= json_encode([
    'apiBase'       => '../api',
    'meId'          => $user['id'],
    'meName'        => $user['full_name'],
    'token'         => $adminToken,
    'preselect'     => $preselect,
    'peer'          => $peerParam,
    'maxBody'       => CHAT_MAX_BODY,
    'editWindowS'   => CHAT_EDIT_WINDOW_S,
    'recallWindowS' => CHAT_RECALL_WINDOW_S,
    'iceServers'    => ice_servers(),
    // Pusher — লাইভ সার্ভারে Pusher JS SDK চালু হলে ব্যবহার হয়
    'pusherKey'     => defined('PUSHER_ENABLED') && PUSHER_ENABLED ? PUSHER_KEY : null,
    'pusherCluster' => defined('PUSHER_CLUSTER') ? PUSHER_CLUSTER : 'ap1',
], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) ?>;
</script>
<?php if (defined('PUSHER_ENABLED') && PUSHER_ENABLED): ?>
<!-- Pusher JS SDK — লাইভ সার্ভারে Pusher মোড -->
<script src="https://js.pusher.com/8.4.0/pusher.min.js"></script>
<?php endif; ?>
<!-- ?v=filemtime: স্ট্যাটিক JS ৭ দিন ক্যাশ হয় — নতুন ফলব্যাক/ফিক্স বদলালে
     ব্রাউজার পুরোনো কপি চালিয়ে «এখনো কাজ করছে না» দেখাত (#১০০) -->
<script src="assets/rtc.js?v=<?= (int)@filemtime(__DIR__ . '/assets/rtc.js') ?>"></script>
<script src="assets/chat_live.js?v=<?= (int)@filemtime(__DIR__ . '/assets/chat_live.js') ?>"></script>
<?php
layout_footer();