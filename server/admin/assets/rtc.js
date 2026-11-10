/**
 * admin/assets/rtc.js - ব্রাউজার ↔ অ্যাপ WebRTC কল পরিচালক (P৩b + P৬)
 *
 * বিশুদ্ধ Vanilla JS — বাইরের লাইব্রেরি নেই (adapter.js বা socket.io নয়)।
 * স্ট্যান্ডার্ড RTCPeerConnection + getUserMedia + WebSocket সিগন্যালিং।
 *
 * বৈশিষ্ট্য:
 *  - Automatic wss:// / ws:// স্কিম সনাক্তকরণ ও পুনর্সংযোগ
 *  - CallService.dart-এর মতো একই সিগন্যাল-ইভেন্ট প্রোটোকল (ring, offer, answer, ice, accept, busy, hangup)
 *  - ICE ক্যান্ডিডেট বাফারিং (SDP-এর আগে আসা ক্যান্ডিডেট ধরে রাখা)
 *  - কল মান পর্যবেক্ষণ (RTT, জিটার, প্যাকেট হারানো, বিটরেট)
 *  - Web Audio API থেকে সংশ্লেষিত রিং টোন (কোনো mp3 নেই, HTTPS ছাড়াও কাজ করে)
 *  - P৬: ভিডিও কল — placeVideoCall(), DOM <video> উপাদানে রেন্ডার
 */
'use strict';

class BrowserCallManager {
  constructor(cfg) {
    this.apiBase = (cfg.apiBase || '../api').replace(/\/+$/, '');
    this.wsUrl = cfg.wsUrl || this.detectWsUrl();
    this.token = cfg.authToken || '';
    this.meId = cfg.currentUserId || '';
    this.meName = cfg.currentUserName || '';
    // ICE (STUN/TURN) সার্ভার থেকে injected (call.php/chat.php → config.php)।
    // খালি = LAN host-only; ইন্টারনেটে config-এ STUN/TURN বসালে সেটিই ব্যবহৃত।
    this.iceServers = Array.isArray(cfg.iceServers) ? cfg.iceServers : [];

    // কলব্যাক
    this.onStateChange = cfg.onStateChange || (() => {});
    this.onQuality = cfg.onQuality || (() => {});
    this.onError = cfg.onError || (() => {});
    // R-৯: রিং পৌঁছেছে/নিশ্চিত হয়নি — ব্লকিং alert নয়, ইনলাইন নোটিশ
    this.onNotice = cfg.onNotice || (() => {});
    this.onIncomingCall = cfg.onIncomingCall || (() => {});
    this.onPresenceUpdate = cfg.onPresenceUpdate || (() => {});

    // স্ট্রিম ও পিয়ার
    this.ws = null;
    this.pc = null;
    this.localStream = null;
    this.remoteAudio = new Audio();
    this.remoteAudio.autoplay = true;

    // P৬: ভিডিও DOM উপাদান (কলার পেজে <video> element-এর রেফারেন্স সেট করতে হবে)
    this.localVideo = null;   // <video> এলিমেন্ট লোকাল ক্যামেরার জন্য
    this.remoteVideo = null;  // <video> এলিমেন্ট রিমোট ভিডিওর জন্য
    this.callMode = 'audio';  // 'audio' | 'video'

    this.callId = null;
    this.convId = null;
    this.peerId = null;
    this.peerName = '';
    this.isCaller = false;
    this.phase = 'idle'; // idle, outgoing_ringing, incoming_ringing, connecting, active, ended

    this.pendingOffer = null;
    this.pendingIce = [];
    this.onlineUsers = new Set();

    this.statsTimer = null;
    this.pingTimer = null;
    this.reconnectTimer = null;
    this.ringToneTimer = null;
    this.ringTimeoutTimer = null;
    this.audioCtx = null;

    this.lastBytesReceived = 0;
    this.lastStatsTime = 0;
  }

  detectWsUrl() {
    const isHttps = window.location.protocol === 'https:';
    const proto = isHttps ? 'wss:' : 'ws:';
    const host = window.location.hostname;
    if (isHttps) {
      // Apache mod_proxy_wstunnel পাথ
      return `${proto}//${host}/Jamiatussunnah_apps/ws/`;
    }
    // লোকাল পোর্টে সরাসরি
    return `${proto}//${host}:8090/`;
  }

  init() {
    this.connectWs();
  }

  // ---------------------------------------------------------------------------
  // WebSocket ট্রান্সপোর্ট
  // ---------------------------------------------------------------------------
  connectWs() {
    if (this.ws && (this.ws.readyState === WebSocket.OPEN || this.ws.readyState === WebSocket.CONNECTING)) {
      return;
    }
    try {
      this.ws = new WebSocket(this.wsUrl);
    } catch (e) {
      this.scheduleReconnect();
      return;
    }

    this.ws.onopen = () => {
      this.sendWs({ type: 'auth', token: this.token });
      this.startPing();
    };

    this.ws.onmessage = (evt) => {
      let msg = null;
      try {
        msg = JSON.parse(evt.data);
      } catch (_) {
        return;
      }
      this.handleWsMessage(msg);
    };

    this.ws.onclose = () => {
      this.stopPing();
      this.scheduleReconnect();
    };

    this.ws.onerror = () => {
      try { this.ws.close(); } catch (_) {}
    };
  }

  sendWs(data) {
    if (this.ws && this.ws.readyState === WebSocket.OPEN) {
      this.ws.send(JSON.stringify(data));
      return true;
    }
    return false;
  }

  startPing() {
    this.stopPing();
    this.pingTimer = setInterval(() => {
      this.sendWs({ type: 'ping', t: Date.now() });
    }, 15000);
  }

  stopPing() {
    if (this.pingTimer) {
      clearInterval(this.pingTimer);
      this.pingTimer = null;
    }
  }

  scheduleReconnect() {
    if (this.reconnectTimer) return;
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = null;
      this.connectWs();
    }, 3000);
  }

  // ---------------------------------------------------------------------------
  // সিগন্যাল হ্যান্ডলার
  // ---------------------------------------------------------------------------
  handleWsMessage(m) {
    if (m.type === 'auth:ok') {
      if (m.user_id) this.meId = m.user_id;
      return;
    }

    if (m.type === 'presence') {
      this.onlineUsers.clear();
      if (Array.isArray(m.online)) {
        for (const u of m.online) {
          if (u.user_id) this.onlineUsers.add(u.user_id);
        }
      }
      this.onPresenceUpdate(this.onlineUsers);
      return;
    }

    // R-৯: ৬ সে.-এ অ্যাক না-এলে সার্ভার জানায় — কল থামে না, শুধু সতর্কবার্তা
    if (m.type === 'signal:unconfirmed') {
      if (this.phase === 'outgoing_ringing' && (!this.callId || m.call_id === this.callId)) {
        this.onNotice('রিং পৌঁছানোর নিশ্চিততা নেই — ওপাশের ফোন ব্যস্ত/জমে থাকা হতে পারে');
      }
      return;
    }

    if (m.type === 'signal:undelivered') {
      if (this.phase === 'outgoing_ringing' && (!this.callId || m.call_id === this.callId)) {
        this.onError('ওপাশের ফোনে কল পৌঁছায়নি — ফোনটি অফলাইনে থাকতে পারে');
        this.teardown('undelivered');
      }
      return;
    }

    if (m.type !== 'signal') return;

    // নিজের পাঠানো রিলে করা সিগন্যাল উপেক্ষা
    if (m.from && m.from === this.meId) return;

    const event = m.event;
    const callId = m.call_id || '';

    switch (event) {
      case 'ring':
        // P৯ মেশ: গ্রুপ কল এই প্যানেলে সমর্থিত নয় (১-to-১ RTP স্ট্রিম) —
        // গ্রহণ করলে পুরো সেশন ভেঙে যেত, তাই স্পষ্টভাবে অস্বীকার
        if (m.group || (Array.isArray(m.callee_user_ids) && m.callee_user_ids.length)) {
          this.sendWs({ type: 'signal', conv: m.conv, to: m.from,
                        call_id: callId, event: 'busy' });
          this.onNotice('গ্রুপ কল শুধু অ্যাপ থেকেই চালানো যায় (ব্রাউজার: ১-to-১)');
          return;
        }
        if (this.phase !== 'idle') {
          // ব্যস্ত আছি
          this.sendWs({
            type: 'signal', conv: m.conv, to: m.from,
            call_id: callId, event: 'busy'
          });
          return;
        }
        this.callId = callId;
        this.convId = m.conv;
        this.peerId = m.from;
        this.peerName = m.caller_name || m.from;
        this.isCaller = false;
        this.callMode = m.mode || 'audio'; // P৬: ভিডিও কল কি না জানা দরকার
        this.setPhase('incoming_ringing');
        this.startRingTone(false);
        // R-৯: রিং পেতেই অ্যাক — প্রেরক (আগে অ্যাডমিন-ট্যাব, এখন ফোন) না-পেলে
        // ৬ সে.-এ `signal:unconfirmed` পায়; এটি ডেলিভারির প্রমাণ
        this.sendWs({
          type: 'signal', conv: m.conv, to: m.from,
          call_id: callId, event: 'ack',
        });
        this.onIncomingCall({
          callId: this.callId,
          convId: this.convId,
          from: this.peerId,
          callerName: this.peerName,
          mode: this.callMode // P৬: UI-তে ভিডিও আইকন দেখানোর জন্য
        });
        break;

      case 'ack':
        // ওপাশের অ্যাপ/ট্যাব ডাকটি পেয়েছে — ডেলিভারির প্রমাণ (R-৯)
        if (this.phase === 'outgoing_ringing' && (!this.callId || m.call_id === callId)) {
          this.onNotice('ওপাশের ফোনে রিং পৌঁছেছে ✓');
        }
        break;

      case 'busy':
        if (this.callId === callId) {
          this.onError('অপর প্রান্ত এই মুহূর্তে ব্যস্ত আছেন');
          this.teardown('busy');
        }
        break;

      case 'decline':
        if (this.callId === callId) {
          this.onError('কলটি কেটে দেওয়া হয়েছে');
          this.teardown('declined');
        }
        break;

      case 'cancel':
        if (this.callId === callId) {
          this.onError('কলার কলটি বাতিল করেছেন');
          this.teardown('canceled');
        }
        break;

      case 'hangup':
        if (this.callId === callId) {
          this.teardown('remote_hangup');
        }
        break;

      case 'accept':
        if (this.isCaller && this.phase === 'outgoing_ringing') {
          this.stopRingTone();
          this.setPhase('connecting');
        }
        break;

      case 'offer':
        if (!this.isCaller) {
          const payload = m.payload;
          if (this.phase === 'incoming_ringing') {
            this.pendingOffer = payload;
          } else if (this.pc) {
            this.applyRemote(payload);
          }
        }
        break;

      case 'answer':
        if (this.isCaller && this.pc) {
          this.stopRingTone();
          this.applyRemote(m.payload).then(() => {
            this.setPhase('active');
            this.startStats();
          }).catch(e => {
            this.onError('মিডিয়া স্ট্রিম সেটআপ ব্যর্থ: ' + e);
            this.teardown('failed');
          });
        }
        break;

      case 'ice':
        if (m.payload && m.payload.candidate) {
          const cand = new RTCIceCandidate({
            candidate: m.payload.candidate,
            sdpMid: m.payload.sdpMid || null,
            sdpMLineIndex: m.payload.sdpMLineIndex !== undefined ? m.payload.sdpMLineIndex : null
          });
          if (this.pc && this.pc.remoteDescription && this.pc.remoteDescription.type) {
            this.pc.addIceCandidate(cand).catch(() => {});
          } else {
            if (this.pendingIce.length < 50) this.pendingIce.push(cand);
          }
        }
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // কল তৈরি ও সংযোগ
  // ---------------------------------------------------------------------------

  /** P৩b: অডিও কল */
  async placeCall(peerUserId, peerName, convId = '') {
    return this._placeCall(peerUserId, peerName, convId, 'audio');
  }

  /** P৬: ভিডিও কল — localVideo ও remoteVideo DOM element আগেই সেট করতে হবে */
  async placeVideoCall(peerUserId, peerName, convId = '') {
    return this._placeCall(peerUserId, peerName, convId, 'video');
  }

  async _placeCall(peerUserId, peerName, convId, mode) {
    // ─── Secure context চেক ──────────────────────────────────────────────────
    // Chrome/Edge: http://127.0.0.1 এবং http://localhost দুটোই secure context
    // হিসেবে গণ্য হয়, কিন্তু http://192.168.x.x বা http://domain.com হয় না।
    // তবু getUserMedia আটকালে বোধগম্য নির্দেশ দিই।
    const isLocalhost = ['localhost', '127.0.0.1', '::1'].includes(window.location.hostname);
    const isSecure    = window.isSecureContext || isLocalhost;

    if (!isSecure) {
      const err = 'মাইক্রোফোন ব্যবহারের জন্য HTTPS বা localhost আবশ্যক!\n\n'
                + 'এখন আপনি চালাচ্ছেন: ' + window.location.origin + '\n\n'
                + 'সমাধান:\n'
                + '১) http://localhost/Jamiatussunnah_apps/admin/call.php খুলুন\n'
                + '   অথবা\n'
                + '২) http://127.0.0.1/Jamiatussunnah_apps/admin/call.php খুলুন';
      this.onError(err);
      this._showSecureWarning(err);
      return false;
    }

    // navigator.mediaDevices আছে কিনা পরীক্ষা
    if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
      const err = 'এই ব্রাউজারে মাইক্রোফোন API সমর্থিত নয়।\n'
                + 'Chrome, Edge বা Firefox-এর সর্বশেষ সংস্করণ ব্যবহার করুন।';
      this.onError(err);
      return false;
    }

    if (this.phase !== 'idle') {
      this.onError('আরেকটি কল বর্তমানে চলমান');
      return false;
    }

    this.callMode = mode;

    try {
      // ১) কথোপকথন প্রস্তুত
      if (!convId) {
        const res = await this.apiCall('conversations_open.php', { peer_user_id: peerUserId });
        if (!res.ok || !res.conversation) throw new Error(res.message || 'কথোপকথন খোলা যায়নি');
        convId = res.conversation.id;
      }

      // ২) সার্ভারে কল সেশন তৈরি (mode পাঠানো হয়)
      const cRes = await this.apiCall('call_create.php', {
        conversation_id: convId,
        callee_user_id: peerUserId,
        mode: mode
      });
      if (!cRes.ok || !cRes.call_id) throw new Error(cRes.message || 'কল শুরু করা যায়নি');

      this.callId = cRes.call_id;
      this.convId = convId;
      this.peerId = peerUserId;
      this.peerName = peerName;
      this.isCaller = true;

      this.setPhase('outgoing_ringing');
      this.startRingTone(true);

      // ৩) রিং সিগন্যাল (mode সহ)
      this.sendSignal({ event: 'ring', to: peerUserId, mode: mode });

      // ৪) WebRTC ইনিশিয়ালাইজ ও অফার প্রদান
      await this.initPeer(mode);
      const offerConstraints = { offerToReceiveAudio: true };
      if (mode === 'video') offerConstraints.offerToReceiveVideo = true;
      const offer = await this.pc.createOffer(offerConstraints);
      await this.pc.setLocalDescription(offer);

      this.sendSignal({
        event: 'offer',
        to: peerUserId,
        payload: { sdp: offer.sdp, type: offer.type }
      });

      // ৪৫ সেকেন্ডের টাইমআউট
      this.ringTimeoutTimer = setTimeout(() => {
        if (this.phase === 'outgoing_ringing') {
          this.onError('উত্তর পাওয়া যায়নি — রিং শেষ');
          this.hangup('timeout');
        }
      }, 45000);

      return true;
    } catch (e) {
      this.onError('কল শুরু ব্যর্থ: ' + (e.message || e));
      this.teardown('failed');
      return false;
    }
  }

  /** secure context warning UI প্যানেলে দেখায় */
  _showSecureWarning(msg) {
    const el = document.getElementById('secureWarning');
    if (el) {
      el.style.display = 'block';
      el.innerHTML = '⚠️ <b>Secure Context প্রয়োজন</b><br>'
        + '<small>http://127.0.0.1 বা http://localhost ব্যবহার করুন — IP ঠিকানা (192.168.x.x) কাজ করে না।</small><br><br>'
        + '<a href="http://localhost/Jamiatussunnah_apps/admin/call.php" style="color:#004085;text-decoration:underline">http://localhost/Jamiatussunnah_apps/admin/call.php</a> &nbsp;|&nbsp; '
        + '<a href="http://127.0.0.1/Jamiatussunnah_apps/admin/call.php" style="color:#004085;text-decoration:underline">http://127.0.0.1/Jamiatussunnah_apps/admin/call.php</a>';
    }
  }

  async acceptCall() {
    if (this.phase !== 'incoming_ringing') return;
    this.stopRingTone();
    this.setPhase('connecting');

    try {
      await this.initPeer(this.callMode);

      if (this.pendingOffer) {
        await this.applyRemote(this.pendingOffer);
        this.pendingOffer = null;
      }

      const answer = await this.pc.createAnswer();
      await this.pc.setLocalDescription(answer);

      // এক্সেপ্ট সিগন্যাল ও স্টেট আপডেট
      this.sendSignal({ event: 'accept', to: this.peerId });
      await this.apiCall('call_state.php', { call_id: this.callId, state: 'active' });

      // অ্যানসার সিগন্যাল প্রেরণ
      this.sendSignal({
        event: 'answer',
        to: this.peerId,
        payload: { sdp: answer.sdp, type: answer.type }
      });

      this.setPhase('active');
      this.startStats();
    } catch (e) {
      this.onError('কল রিসিভ ব্যর্থ: ' + (e.message || e));
      this.declineCall();
    }
  }

  async declineCall() {
    if (!this.callId) return;
    this.stopRingTone();
    this.sendSignal({ event: 'decline', to: this.peerId });
    await this.apiCall('call_state.php', {
      call_id: this.callId, state: 'declined', end_reason: 'declined'
    }).catch(() => {});
    this.teardown('declined');
  }

  async hangup(reason = 'hangup') {
    this.stopRingTone();
    if (this.callId && this.peerId) {
      this.sendSignal({ event: 'hangup', to: this.peerId });
      await this.apiCall('call_state.php', {
        call_id: this.callId, state: 'ended', end_reason: reason
      }).catch(() => {});
    }
    this.teardown(reason);
  }

  // ---------------------------------------------------------------------------
  // WebRTC পিয়ার তৈরি ও স্ট্রিম কনফিগারেশন
  // ---------------------------------------------------------------------------
  async initPeer(mode = 'audio') {
    // ─── getUserMedia: তিনটি পর্যায়ে চেষ্টা ───────────────────────────────
    // ১) আদর্শ constraints  ২) basic audio  ৩) সর্বনিম্ন (কোনো constraint নেই)
    // "Requested device not found" / "NotFoundError" / "NotReadableError" সবেতে
    // fallback কাজ করবে। প্রতিটি failure console-এ লগ করা হয় ডিবাগের জন্য।
    const idealConstraints = {
      audio: {
        echoCancellation: true,
        noiseSuppression: true,
        autoGainControl: true,
        channelCount: 1
      },
      video: mode === 'video'
        ? { facingMode: 'user', width: { ideal: 480 }, height: { ideal: 360 }, frameRate: { ideal: 24 } }
        : false
    };
    const basicConstraints = {
      audio: true,
      video: mode === 'video' ? true : false
    };
    const minimalConstraints = { audio: true, video: false };

    const attempts = [idealConstraints, basicConstraints];
    if (mode !== 'video') attempts.push(minimalConstraints);

    let lastErr = null;
    for (const c of attempts) {
      try {
        this.localStream = await navigator.mediaDevices.getUserMedia(c);
        lastErr = null;
        break;
      } catch (e) {
        lastErr = e;
        console.warn('[rtc.js] getUserMedia fallback:', e.name, e.message, '→ retry with simpler constraints');
      }
    }

    if (lastErr || !this.localStream) {
      // বাংলায় বোধগম্য error বার্তা
      const n = lastErr ? lastErr.name : '';
      let msg = 'মাইক্রোফোন ব্যবহার করা যাচ্ছে না।\n\n';
      if (n === 'NotAllowedError' || n === 'PermissionDeniedError') {
        msg += 'কারণ: ব্রাউজার মাইক্রোফোনের অনুমতি দেয়নি।\n'
             + 'ঠিক করুন: ঠিকানা বারের বাম দিকে 🔒/🎤 আইকনে ক্লিক → মাইক্রোফোন → অনুমতি দিন → পেজ রিফ্রেশ করুন।';
      } else if (n === 'NotFoundError' || n === 'DevicesNotFoundError') {
        msg += 'কারণ: কম্পিউটারে কোনো মাইক্রোফোন সংযুক্ত নেই বা অপারেটিং সিস্টেম ব্লক করেছে।\n'
             + 'ঠিক করুন: একটি মাইক্রোফোন/হেডসেট লাগান অথবা Windows Settings → Privacy → Microphone → Apps can access microphone চালু করুন।';
      } else if (n === 'NotReadableError' || n === 'TrackStartError') {
        msg += 'কারণ: মাইক্রোফোন অন্য একটি প্রোগ্রাম ব্যবহার করছে (Zoom, Teams, Skype ইত্যাদি)।\n'
             + 'ঠিক করুন: অন্য অ্যাপ বন্ধ করুন অথবা কম্পিউটার রিস্টার্ট করুন।';
      } else if (n === 'OverconstrainedError' || n === 'ConstraintNotSatisfiedError') {
        msg += 'কারণ: ব্রাউজার নির্দিষ্ট অডিও সেটিং সমর্থন করছে না।\n'
             + 'ঠিক করুন: Chrome বা Edge ব্রাউজার ব্যবহার করুন।';
      } else {
        msg += 'কারণ: ' + (lastErr ? lastErr.message : 'অজানা') + '\n'
             + 'ঠিক করুন: HTTPS বা http://localhost ব্যবহার করুন এবং মাইক্রোফোন অনুমতি নিশ্চিত করুন।';
      }
      throw new Error(msg);
    }

    // P৬: লোকাল ভিডিও উপাদানে স্ট্রিম বাঁধো
    if (mode === 'video' && this.localVideo) {
      this.localVideo.srcObject = this.localStream;
      this.localVideo.muted = true;
      this.localVideo.play().catch(() => {});
    }

    this.pc = new RTCPeerConnection({
      iceServers: this.iceServers // config থেকে; খালি হলে LAN host-only
    });

    for (const track of this.localStream.getAudioTracks()) {
      this.pc.addTrack(track, this.localStream);
    }
    if (mode === 'video') {
      for (const track of this.localStream.getVideoTracks()) {
        this.pc.addTrack(track, this.localStream);
      }
    }

    this.pc.ontrack = (evt) => {
      if (evt.streams && evt.streams[0]) {
        const stream = evt.streams[0];
        if (mode === 'video' && evt.track.kind === 'video' && this.remoteVideo) {
          this.remoteVideo.srcObject = stream;
          this.remoteVideo.play().catch(() => {});
        } else if (evt.track.kind === 'audio') {
          this.remoteAudio.srcObject = stream;
          this.remoteAudio.play().catch(() => {});
        }
      }
    };

    this.pc.onicecandidate = (evt) => {
      if (evt.candidate) {
        this.sendSignal({
          event: 'ice',
          to: this.peerId,
          payload: {
            candidate: evt.candidate.candidate,
            sdpMid: evt.candidate.sdpMid,
            sdpMLineIndex: evt.candidate.sdpMLineIndex
          }
        });
      }
    };

    this.pc.onconnectionstatechange = () => {
      if (!this.pc) return;
      const state = this.pc.connectionState;
      if (state === 'connected') {
        this.setPhase('active');
        this.startStats();
      } else if (state === 'failed' || state === 'disconnected') {
        if (this.phase === 'active') {
          this.onError('সংযোগ বিচ্ছিন্ন হয়েছে');
          this.teardown('failed');
        }
      }
    };
  }

  async applyRemote(desc) {
    if (!this.pc) return;
    await this.pc.setRemoteDescription(new RTCSessionDescription(desc));
    // বাফার করা ICE ক্যান্ডিডেট ছাড়া
    const pending = [...this.pendingIce];
    this.pendingIce = [];
    for (const cand of pending) {
      try { await this.pc.addIceCandidate(cand); } catch (_) {}
    }
  }

  sendSignal(part) {
    if (!this.convId || !this.callId) return;
    this.sendWs({
      type: 'signal',
      conv: this.convId,
      call_id: this.callId,
      ...part
    });
  }

  setPhase(p) {
    this.phase = p;
    this.onStateChange(this.phase, {
      callId: this.callId,
      peerId: this.peerId,
      peerName: this.peerName,
      isCaller: this.isCaller,
      mode: this.callMode // P৬
    });
  }

  mute(muted) {
    if (this.localStream) {
      for (const t of this.localStream.getAudioTracks()) {
        t.enabled = !muted;
      }
      return true;
    }
    return false;
  }

  /** P৬: ভিডিও ট্র্যাক চালু/বন্ধ */
  toggleVideo(videoOn) {
    if (this.localStream) {
      for (const t of this.localStream.getVideoTracks()) {
        t.enabled = videoOn;
      }
      return true;
    }
    return false;
  }

  /** P৬: ফ্রন্ট ↔ রিয়ার ক্যামেরা (শুধু মোবাইল ব্রাউজারে প্রযোজ্য) */
  async switchCamera() {
    if (!this.localStream) return false;
    const videoTrack = this.localStream.getVideoTracks()[0];
    if (!videoTrack) return false;
    const settings = videoTrack.getSettings();
    const newFacing = settings.facingMode === 'user' ? 'environment' : 'user';
    try {
      const newStream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: newFacing, width: { ideal: 480 }, height: { ideal: 360 } }
      });
      const newTrack = newStream.getVideoTracks()[0];
      const sender = this.pc.getSenders().find(s => s.track && s.track.kind === 'video');
      if (sender) await sender.replaceTrack(newTrack);
      videoTrack.stop();
      return true;
    } catch (e) {
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // গুণমান পর্যবেক্ষণ (getStats)
  // ---------------------------------------------------------------------------
  startStats() {
    this.stopStats();
    this.lastBytesReceived = 0;
    this.lastStatsTime = Date.now();
    this.statsTimer = setInterval(() => this.sampleQuality(), 2000);
  }

  stopStats() {
    if (this.statsTimer) {
      clearInterval(this.statsTimer);
      this.statsTimer = null;
    }
  }

  async sampleQuality() {
    if (!this.pc || this.phase !== 'active') return;
    try {
      const stats = await this.pc.getStats();
      let rtt = null;
      let jitter = null;
      let packetsLost = 0;
      let bytes = 0;
      // P৬: ভিডিও মেট্রিক্স
      let videoWidth = 0;
      let videoHeight = 0;
      let videoFps = 0;
      let framesDropped = 0;

      stats.forEach((report) => {
        if (report.type === 'candidate-pair' && report.state === 'succeeded') {
          if (typeof report.currentRoundTripTime === 'number') {
            rtt = Math.round(report.currentRoundTripTime * 1000);
          }
        }
        if (report.type === 'inbound-rtp' && report.kind === 'audio') {
          if (typeof report.jitter === 'number') {
            jitter = Math.round(report.jitter * 1000);
          }
          if (typeof report.packetsLost === 'number') {
            packetsLost = report.packetsLost;
          }
          if (typeof report.bytesReceived === 'number') {
            bytes = report.bytesReceived;
          }
        }
        // P৬: ভিডিও ইনবাউন্ড
        if (report.type === 'inbound-rtp' && report.kind === 'video') {
          if (report.frameWidth) videoWidth = report.frameWidth;
          if (report.frameHeight) videoHeight = report.frameHeight;
          if (report.framesPerSecond) videoFps = Math.round(report.framesPerSecond);
          if (report.framesDropped) framesDropped = report.framesDropped;
        }
      });

      const now = Date.now();
      const dt = (now - this.lastStatsTime) / 1000;
      let bitrate = 0;
      if (dt > 0 && bytes > this.lastBytesReceived && this.lastBytesReceived > 0) {
        bitrate = Math.round(((bytes - this.lastBytesReceived) * 8) / (dt * 1000));
      }
      this.lastBytesReceived = bytes;
      this.lastStatsTime = now;

      let qualityLabel = 'উত্তম';
      if ((rtt !== null && rtt > 300) || (jitter !== null && jitter > 60) || framesDropped > 15) {
        qualityLabel = 'দুর্বল';
      } else if ((rtt !== null && rtt > 150) || (jitter !== null && jitter > 30)) {
        qualityLabel = 'মাঝারি';
      }

      this.onQuality({
        rtt: rtt !== null ? rtt : '--',
        jitter: jitter !== null ? jitter : '--',
        lost: packetsLost,
        bitrate: bitrate > 0 ? bitrate : '--',
        quality: qualityLabel,
        // P৬
        videoWidth, videoHeight, videoFps, framesDropped
      });
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // অডিও সংশ্লেষণ (Web Audio Ringtone)
  // ---------------------------------------------------------------------------
  ensureAudioCtx() {
    if (!this.audioCtx) {
      const AudioCtx = window.AudioContext || window.webkitAudioContext;
      if (AudioCtx) this.audioCtx = new AudioCtx();
    }
    if (this.audioCtx && this.audioCtx.state === 'suspended') {
      this.audioCtx.resume().catch(() => {});
    }
    return this.audioCtx;
  }

  startRingTone(isOutgoing) {
    this.stopRingTone();
    const ctx = this.ensureAudioCtx();
    if (!ctx) return;

    const playBeep = () => {
      try {
        const osc1 = ctx.createOscillator();
        const osc2 = ctx.createOscillator();
        const gain = ctx.createGain();

        // আউটগোয়িং: 440Hz + 480Hz (ইউরোপিয়ান/টেলিফোন সুর)
        // ইনকামিং: 480Hz + 620Hz
        osc1.frequency.value = isOutgoing ? 440 : 480;
        osc2.frequency.value = isOutgoing ? 480 : 620;

        gain.gain.setValueAtTime(0.08, ctx.currentTime);
        gain.gain.exponentialRampToValueAtTime(0.001, ctx.currentTime + (isOutgoing ? 1.2 : 0.8));

        osc1.connect(gain);
        osc2.connect(gain);
        gain.connect(ctx.destination);

        osc1.start();
        osc2.start();
        osc1.stop(ctx.currentTime + (isOutgoing ? 1.2 : 0.8));
        osc2.stop(ctx.currentTime + (isOutgoing ? 1.2 : 0.8));
      } catch (_) {}
    };

    playBeep();
    this.ringToneTimer = setInterval(playBeep, isOutgoing ? 3000 : 2500);
  }

  stopRingTone() {
    if (this.ringToneTimer) {
      clearInterval(this.ringToneTimer);
      this.ringToneTimer = null;
    }
  }

  // ---------------------------------------------------------------------------
  // রিসোর্স মুক্ত করা
  // ---------------------------------------------------------------------------
  teardown(reason) {
    this.stopRingTone();
    this.stopStats();
    if (this.ringTimeoutTimer) {
      clearTimeout(this.ringTimeoutTimer);
      this.ringTimeoutTimer = null;
    }

    // ─── DB-তে call বন্ধ করা ────────────────────────────────────────────────
    // hangup() আলাদাভাবে call_state.php ডাকে — teardown() শুধু local cleanup।
    // কিন্তু _placeCall ভেতরে fail হলে (getUserMedia, createOffer ইত্যাদি)
    // hangup() ডাকা হয় না, তাই এখানেই DB update করতে হবে।
    // hangup() যদি আগেই ডেকে থাকে তাহলে state 'ended'/'canceled' — এই update
    // ignored হবে (transition মেনে চলে বলে কোনো ক্ষতি নেই)।
    if (this.callId) {
      const cid = this.callId;
      const state = (reason === 'declined') ? 'declined'
                  : (reason === 'timeout' || reason === 'missed') ? 'missed'
                  : (reason === 'failed' || reason === 'undelivered') ? 'failed'
                  : (reason === 'remote_hangup' || reason === 'hangup') ? 'ended'
                  : 'canceled';
      // fire-and-forget (teardown is sync — don't await)
      this.apiCall('call_state.php', {
        call_id: cid,
        state: state,
        end_reason: reason || 'client_teardown'
      }).catch(() => {});
    }

    if (this.localStream) {
      for (const t of this.localStream.getTracks()) t.stop();
      this.localStream = null;
    }
    if (this.pc) {
      try { this.pc.close(); } catch (_) {}
      this.pc = null;
    }
    this.remoteAudio.srcObject = null;
    // P৬: ভিডিও উপাদান পরিষ্কার
    if (this.localVideo) this.localVideo.srcObject = null;
    if (this.remoteVideo) this.remoteVideo.srcObject = null;

    this.pendingOffer = null;
    this.pendingIce = [];

    this.callId = null;
    this.convId = null;
    this.peerId = null;
    this.callMode = 'audio';

    this.setPhase('ended');
    setTimeout(() => {
      if (this.phase === 'ended') this.setPhase('idle');
    }, 2000);
  }

  // ---------------------------------------------------------------------------
  // REST API হেল্পার
  // ---------------------------------------------------------------------------
  async apiCall(endpoint, payload = null) {
    const url = `${this.apiBase}/${endpoint}`;
    const opts = {
      method: payload !== null ? 'POST' : 'GET',
      headers: {
        'Content-Type': 'application/json',
        'Authorization': `Bearer ${this.token}`
      }
    };
    if (payload !== null) {
      opts.body = JSON.stringify(payload);
    }
    const res = await fetch(url, opts);
    return res.json();
  }
}

window.BrowserCallManager = BrowserCallManager;
