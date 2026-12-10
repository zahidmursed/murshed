/**
 * admin/assets/chat_live.js — «লাইভ চ্যাট» পাতার লাইভ লেয়ার (দুই-দিকের চ্যাট + কল)।
 *
 * নীতি (chat.php-এর ডকব্লক দেখুন):
 *  - কনটেন্ট সর্বদা অ্যাপের নিজের API থেকে, Bearer টোকেনে সদস্যপদ পেরিয়ে
 *    (`messages_pull.php`) — ws ফ্রেমে বার্তার লেখা নেই, শুধু «কিছু এসেছে»।
 *  - ws সুস্থ থাকলে ফ্রেম-চালিত পুল; না থাকলে ৪ সেকেন্ড পোলিং-ফলব্যাক।
 *  - সব ইউজার-কনটেন্ট textContent/createElement দিয়ে বসে (innerHTML নয়) — XSS বন্ধ।
 *  - কল: rtc.js-এর BrowserCallManager (call.php-তে প্রমাণিত ইঞ্জিন, অপরিবর্তিত)।
 */
'use strict';
(function () {
  const CFG = window.CHAT_CFG || {};
  const API = (CFG.apiBase || '../api').replace(/\/+$/, '');
  const ME = CFG.meId || '';
  const $ = (id) => document.getElementById(id);

  // --------------------------------------------------------------- অবস্থা ----
  let convs = [];                 // conversations_list.php-এর তালিকা
  let active = null;              // খোলা কথোপকথন
  let msgs = [];                  // খোলা থ্রেডের বার্তা (seq-ক্রমে)
  let afterId = 0;                // গ্লোবাল messages.id কার্সর (#৮০-এর পথ)
  let serverNow = null;           // সার্ভার-ঘড়ি (এডিট/রি-কল জানালা মাপতে)
  let online = new Set();         // ws presence (সকেট-সত্য)
  let peerReadLive = {};          // conv → ওপাশের পড়া seq (ws 'read' ফ্রেম)
  let knownConvs = new Set();     // সাবস্ক্রাইব করা conv
  let ws = null, wsOk = false, wsRetry = null, pingTimer = null;
  let editSeq = null;             // কম্পোজার এডিট-মোডে কি না
  let replyTo = null;             // উত্তর-চিপ
  let typingTimer = null, lastTypingSent = 0;
  let callManager = null, callSeconds = 0, callTimer = null, muted = false, camOn = true;
  let authWarned = false;

  // --------------------------------------------------------------- হেল্পার ----
  function el(tag, cls, text) {
    const n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text !== undefined && text !== null) n.textContent = text;
    return n;
  }
  function toast(msg, isErr) {
    const t = $('chatToast');
    t.textContent = msg;
    t.className = 'chat-toast' + (isErr ? ' err' : '');
    t.style.display = 'block';
    clearTimeout(t._h);
    t._h = setTimeout(() => { t.style.display = 'none'; }, 3800);
  }
  function uuid4() {
    if (window.crypto && crypto.randomUUID) return crypto.randomUUID();
    const b = crypto.getRandomValues(new Uint8Array(16));
    b[6] = (b[6] & 0x0f) | 0x40; b[8] = (b[8] & 0x3f) | 0x80;
    const h = Array.from(b, (x) => x.toString(16).padStart(2, '0')).join('');
    return h.slice(0, 8) + '-' + h.slice(8, 12) + '-' + h.slice(12, 16) + '-' + h.slice(16, 20) + '-' + h.slice(20);
  }
  // #১০০: আগে API-ব্যর্থতা নিঃশব্দে গিলে ফেলা হত — লাইভে «কিছুই হচ্ছে না»
  // দেখাত, কারণ অজানা থাকত। প্রতিটি আলাদা ব্যর্থতা একবার টোস্টে দেখাই।
  const apiWarned = {};
  function warnApi(what, j) {
    const key = what + '|' + (j.error || '') + '|' + (j.message || '');
    if (apiWarned[key]) return;
    apiWarned[key] = true;
    toast(what + ': ' + (j.message || j.error || 'ব্যর্থ'), true);
  }
  function parseServerTime(s) {
    if (!s) return null;
    const d = new Date(String(s).replace(' ', 'T'));
    return isNaN(d.getTime()) ? null : d;
  }
  function hhmm(s) {
    const d = parseServerTime(s);
    if (!d) return '';
    return String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0');
  }
  function ageSeconds(createdAt) {
    const c = parseServerTime(createdAt);
    const n = parseServerTime(serverNow) || new Date();
    if (!c) return 1e9;
    return Math.max(0, (n.getTime() - c.getTime()) / 1000);
  }
  function humanSize(b) {
    b = Number(b) || 0;
    if (b < 1024) return b + ' B';
    if (b < 1048576) return (b / 1024).toFixed(1) + ' KB';
    return (b / 1048576).toFixed(2) + ' MB';
  }
  async function api(ep, payload) {
    const opts = { headers: { 'Authorization': 'Bearer ' + CFG.token } };
    if (payload !== undefined) {
      opts.method = 'POST';
      opts.headers['Content-Type'] = 'application/json';
      opts.body = JSON.stringify(payload);
    }
    let res;
    try { res = await fetch(API + '/' + ep, opts); }
    catch (e) { return { ok: false, error: 'NETWORK', message: 'সার্ভারে পৌঁছানো যায়নি' }; }
    let j = null;
    try { j = await res.json(); } catch (e) { j = null; }
    if (!j) return { ok: false, error: 'HTTP_' + res.status, message: 'অপ্রত্যাশিত উত্তর (HTTP ' + res.status + ')' };
    if (res.status === 401 && !authWarned) {
      authWarned = true;
      toast('সেশন শেষ — পাতাটি রিফ্রেশ করুন (টোকেনের মেয়াদ ৭ দিন)', true);
    }
    return j;
  }
  function peerOf(c) {
    if (!c || c.kind !== 'direct') return null;
    return (c.peers || []).find((p) => !p.is_me) || null;
  }
  function nameOf(userId) {
    if (userId === ME) return CFG.meName || 'আমি';
    for (const c of convs) {
      const p = (c.peers || []).find((x) => x.id === userId);
      if (p) return p.name;
    }
    return 'ইউজার';
  }
  function isOnline(userId) { return online.has(userId); }

  // --------------------------------------------------------------- তালিকা ----
  async function loadConvs() {
    const j = await api('conversations_list.php');
    if (!j.ok) { warnApi('কথোপকথন-তালিকা', j); return; }
    convs = j.conversations || [];
    for (const c of convs) {
      if (!knownConvs.has(c.id)) {
        knownConvs.add(c.id);
        wsSend({ type: 'subscribe', conv: c.id });
        // Pusher মোডে private চ্যানেলে সাবস্ক্রাইব
        if (isPusherMode()) pusherSubscribe(c.id);
      }
      if (peerReadLive[c.id] === undefined) peerReadLive[c.id] = c.peer_read || 0;
      else peerReadLive[c.id] = Math.max(peerReadLive[c.id], c.peer_read || 0);
    }
    renderConvList();
    if (active) {
      const fresh = convs.find((c) => c.id === active.id);
      if (fresh) { active = fresh; renderThreadHead(); }
    }
  }

  function renderConvList() {
    const box = $('chatList');
    const q = ($('chatSearch').value || '').trim().toLowerCase();
    box.textContent = '';
    const shown = convs.filter((c) => !q || String(c.title || '').toLowerCase().indexOf(q) !== -1);
    if (!shown.length) {
      box.appendChild(el('div', 'chat-empty', q ? 'মিলল না।' : 'কোনো কথোপকথন নেই — «নতুন বার্তা» দিয়ে শুরু করুন।'));
      return;
    }
    for (const c of shown) {
      const b = el('button', 'chat-item' + (active && active.id === c.id ? ' on' : ''));
      b.type = 'button';
      const t = el('div', 't');
      const peer = peerOf(c);
      const dot = el('span', 'chat-dot' + (peer && isOnline(peer.id) ? ' on' : ''));
      t.appendChild(dot);
      t.appendChild(el('span', null, c.title || 'কথোপকথন'));
      if (c.kind === 'group') t.appendChild(el('span', 'chat-hint', '👥'));
      if (c.unread > 0) t.appendChild(el('span', 'chat-unread', String(c.unread)));
      const meta = el('span', 'meta', hhmm(c.preview_at));
      t.appendChild(meta);
      b.appendChild(t);
      let pv = c.preview || 'এখনো বার্তা নেই';
      if (c.preview_from === ME && c.preview) pv = 'আপনি: ' + pv;
      b.appendChild(el('div', 'p', pv));
      b.addEventListener('click', () => openConv(c.id));
      box.appendChild(b);
    }
  }

  // --------------------------------------------------------------- থ্রেড ----
  async function openConv(convId) {
    const c = convs.find((x) => x.id === convId);
    if (!c) { toast('কথোপকথনটি তালিকায় নেই', true); return; }
    active = c;
    editSeq = null; replyTo = null;
    $('chatReplyChip').style.display = 'none';
    $('chatBody').value = '';
    updateComposerMode();
    msgs = [];
    renderConvList();
    renderThreadHead();
    $('chatMsgs').textContent = '';
    $('chatMsgs').appendChild(el('div', 'chat-empty', 'ইতিহাস লোড হচ্ছে…'));
    // ইতিহাস: এই conv-এর seq-কার্সর (গ্লোবাল afterId অক্ষত থাকে)
    const j = await api('messages_pull.php?since_seq=0&conversation_id=' + encodeURIComponent(convId));
    if (!j.ok) {
      $('chatMsgs').textContent = '';
      $('chatMsgs').appendChild(el('div', 'chat-empty', j.message || 'ইতিহাস আনা যায়নি'));
      return;
    }
    serverNow = j.now || serverNow;
    msgs = j.messages || [];
    renderMsgs(true);
    markRead();
    $('chatBody').disabled = false;
    $('chatSend').disabled = false;
    $('chatBody').focus();
  }

  function renderThreadHead() {
    if (!active) return;
    const peer = peerOf(active);
    $('chatPeerName').textContent = active.title || 'কথোপকথন';
    if (active.kind === 'direct' && peer) {
      $('chatPeerSub').textContent = isOnline(peer.id)
        ? '🟢 এখন অনলাইন — বার্তা সাথে সাথে পাবেন'
        : '⚫ অফলাইন — পরবর্তী সংযোগে পাবেন';
    } else {
      const n = (active.peers || []).filter((p) => !p.is_me).length;
      $('chatPeerSub').textContent = '👥 গ্রুপ · ' + n + ' জন সদস্য';
    }
    // ব্রাউজার ১-to-১ কলই পারে (rtc.js গ্রুপ-রিং অস্বীকার করে)
    $('chatCallBtns').style.display = (active.kind === 'direct' && peer) ? 'flex' : 'none';
  }

  function upsertMsg(m) {
    // client_id-মিলকে অগ্রাধিকার: আশাবাদী বুদবুদ (seq=0) নিশ্চিত বার্তায় বদলায়
    const i = msgs.findIndex((x) => (m.client_id && x.client_id === m.client_id) || x.seq === m.seq);
    const merged = i === -1 ? Object.assign({}, m) : Object.assign({}, msgs[i], m);
    // সার্ভারের chat_msg_out-এ `pending` কী নেই → merge-এ আশাবাদী চিহ্ন থেকে যেত;
    // নিশ্চিত (seq>0) বার্তা এলে স্পষ্ট মোছা হয় (নইলে «পাঠানো হচ্ছে…» চিরস্থায়ী)।
    if ((m.seq || 0) > 0) merged.pending = false;
    if (i === -1) msgs.push(merged);
    else msgs[i] = merged;
    msgs.sort((a, b) => (a.seq || 0) - (b.seq || 0));
  }

  function renderMsgs(scrollBottom) {
    const box = $('chatMsgs');
    const nearBottom = box.scrollHeight - box.scrollTop - box.clientHeight < 80;
    box.textContent = '';
    if (!msgs.length) {
      box.appendChild(el('div', 'chat-empty', 'এখনো বার্তা নেই — প্রথম বার্তাটি পাঠান।'));
      return;
    }
    for (const m of msgs) {
      if (m.kind === 'system') {
        box.appendChild(el('div', 'chat-sys', m.body || ''));
        continue;
      }
      const mine = m.author === ME;
      const row = el('div', 'chat-row' + (mine ? ' mine' : ''));
      const bub = el('div', 'chat-bubble' + (m.deleted ? ' deleted' : '') + (m.pending ? ' pending' : ''));
      if (!mine && active && active.kind === 'group') {
        bub.appendChild(el('div', 'who', nameOf(m.author)));
      }
      if (m.deleted) {
        bub.appendChild(el('span', null, '🚫 বার্তাটি মোছা হয়েছে'));
      } else {
        if (m.reply_to) {
          const q = msgs.find((x) => x.seq === m.reply_to);
          const qt = el('div', 'chat-quote');
          qt.textContent = q ? (q.deleted ? 'মোছা বার্তা' : String(q.body || '').slice(0, 90)) : 'বার্তা #' + m.reply_to;
          bub.appendChild(qt);
        }
        if (m.kind === 'attachment' && m.attachment) {
          bub.appendChild(el('div', null, '📎 ' + m.attachment.name + ' (' + humanSize(m.attachment.size) + ')'));
          const att = el('div', 'chat-att');
          const dl = el('button', null, 'নামান');
          dl.type = 'button';
          dl.addEventListener('click', () => downloadAttachment(m.attachment));
          att.appendChild(dl);
          bub.appendChild(att);
          if (String(m.attachment.mime || '').indexOf('image/') === 0) {
            previewImage(m.attachment, bub);
          }
        } else {
          bub.appendChild(el('span', null, m.body || ''));
        }
        if (m.edited) bub.appendChild(el('span', 'editedmark', ' (সংশোধিত)'));
      }
      const tm = el('span', 'tm', hhmm(m.created_at) + (m.pending ? ' · পাঠানো হচ্ছে…' : ''));
      bub.appendChild(tm);
      if (mine && !m.pending && active && active.kind === 'direct') {
        const pr = Math.max(peerReadLive[active.id] || 0, active.peer_read || 0);
        const read = m.seq > 0 && pr >= m.seq;
        bub.appendChild(el('span', 'tick' + (read ? ' read' : ''), read ? '✓✓' : '✓'));
      }
      // নিজের বার্তায় কন্ট্রোল — জানালা সার্ভার-ঘড়িতে মাপা (সার্ভারই শেষ সিদ্ধান্ত)
      if (mine && !m.deleted && m.kind === 'text' && m.seq > 0) {
        const acts = el('div', 'chat-acts');
        const age = ageSeconds(m.created_at);
        if (age <= (CFG.editWindowS || 300)) {
          const ed = el('button', null, 'সংশোধন');
          ed.type = 'button';
          ed.addEventListener('click', () => startEdit(m));
          acts.appendChild(ed);
        }
        if (age <= (CFG.recallWindowS || 120)) {
          const del = el('button', null, 'মুছুন');
          del.type = 'button';
          del.addEventListener('click', () => deleteMsg(m));
          acts.appendChild(del);
        }
        const rp = el('button', null, 'উত্তর');
        rp.type = 'button';
        rp.addEventListener('click', () => startReply(m));
        acts.appendChild(rp);
        bub.appendChild(acts);
      } else if (!mine && !m.deleted && m.seq > 0) {
        const acts = el('div', 'chat-acts');
        const rp = el('button', null, 'উত্তর');
        rp.type = 'button';
        rp.addEventListener('click', () => startReply(m));
        acts.appendChild(rp);
        bub.appendChild(acts);
      }
      row.appendChild(bub);
      box.appendChild(row);
    }
    if (scrollBottom || nearBottom) box.scrollTop = box.scrollHeight;
  }

  async function downloadAttachment(att) {
    try {
      const res = await fetch(API + '/file_get.php?id=' + encodeURIComponent(att.id), {
        headers: { 'Authorization': 'Bearer ' + CFG.token }
      });
      if (!res.ok) { toast('ফাইল নামানো যায়নি (HTTP ' + res.status + ')', true); return; }
      const blob = await res.blob();
      const a = document.createElement('a');
      a.href = URL.createObjectURL(blob);
      a.download = att.name || 'file';
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(a.href), 30000);
    } catch (e) { toast('ফাইল নামানো ব্যর্থ', true); }
  }

  async function previewImage(att, bub) {
    try {
      const res = await fetch(API + '/file_get.php?id=' + encodeURIComponent(att.id), {
        headers: { 'Authorization': 'Bearer ' + CFG.token }
      });
      if (!res.ok) return;
      const blob = await res.blob();
      const img = el('img', 'chat-att-img');
      img.alt = att.name || 'ছবি';
      img.src = URL.createObjectURL(blob);
      img.addEventListener('click', () => window.open(img.src, '_blank'));
      bub.appendChild(img);
    } catch (e) { /* প্রিভিউ নীরবে ব্যর্থ হলেও «নামান» বাটন থাকে */ }
  }

  // --------------------------------------------------------------- পাঠানো ----
  function updateComposerMode() {
    const chip = $('chatReplyChip');
    if (editSeq) {
      chip.style.display = 'flex';
      $('chatReplyText').textContent = 'সংশোধন করছেন: বার্তা #' + editSeq;
      $('chatSend').textContent = 'হালনাগাদ';
    } else if (replyTo) {
      chip.style.display = 'flex';
      $('chatReplyText').textContent = 'উত্তর: ' + String(replyTo.body || '').slice(0, 70);
      $('chatSend').textContent = 'পাঠান';
    } else {
      chip.style.display = 'none';
      $('chatSend').textContent = 'পাঠান';
    }
  }
  function startEdit(m) {
    editSeq = m.seq; replyTo = null;
    $('chatBody').value = m.body || '';
    updateComposerMode();
    $('chatBody').focus();
  }
  function startReply(m) {
    replyTo = m; editSeq = null;
    updateComposerMode();
    $('chatBody').focus();
  }
  function cancelChip() {
    editSeq = null; replyTo = null;
    $('chatBody').value = '';
    updateComposerMode();
  }

  async function deleteMsg(m) {
    if (!active) return;
    if (!window.confirm('বার্তাটি সবার কাছ থেকে মুছে ফেলবেন? (২ মিনিটের জানালা)')) return;
    const j = await api('messages_delete.php', { conversation_id: active.id, seq: m.seq, mode: 'everyone' });
    if (!j.ok) { toast(j.message || 'মোছা যায়নি', true); return; }
    await targetedPull([m.seq]);
    toast('বার্তাটি মোছা হয়েছে');
  }

  async function send() {
    if (!active) return;
    const body = $('chatBody').value.trim();
    if (!body) return;
    if (body.length > (CFG.maxBody || 4000)) { toast('বার্তা খুব বড়', true); return; }
    $('chatSend').disabled = true;
    try {
      if (editSeq) {
        const j = await api('messages_edit.php', { conversation_id: active.id, seq: editSeq, body });
        if (!j.ok) { toast(j.message || 'সংশোধন ব্যর্থ', true); return; }
        const s = editSeq;
        cancelChip();
        await targetedPull([s]);
        toast('সংশোধিত হয়েছে');
        return;
      }
      const cid = uuid4();
      const payload = { conversation_id: active.id, client_msg_id: cid, body };
      if (replyTo) payload.reply_to_seq = replyTo.seq;
      // আশাবাদী বুদবুদ: সার্ভার-উত্তরের আগেই দেখা যায়, পুলে client_id মিলে বদলায়
      upsertMsg({
        seq: 0, client_id: cid, conv: active.id, author: ME, kind: 'text',
        body, reply_to: replyTo ? replyTo.seq : null,
        created_at: serverNow || '', pending: true, deleted: false
      });
      renderMsgs(true);
      const j = await api('messages_send.php', payload);
      if (!j.ok) {
        msgs = msgs.filter((x) => x.client_id !== cid);
        renderMsgs(true);
        toast(j.message || 'পাঠানো ব্যর্থ — লেখাটি রেখে দিন, আবার চেষ্টা করুন', true);
        return;
      }
      replyTo = null;
      $('chatBody').value = '';
      updateComposerMode();
      await pull();           // নিজের বার্তাটাই কার্সর এগিয়ে দেয়
      await loadConvs();      // প্রিভিউ/unread তাজা
    } finally {
      $('chatSend').disabled = !active;
      $('chatBody').focus();
    }
  }

  // --------------------------------------------------------------- পুল ----
  async function pull() {
    const j = await api('messages_pull.php?after_id=' + afterId);
    if (!j.ok) { warnApi('বার্তা আনতে', j); return; }
    afterId = j.max_id || afterId;
    serverNow = j.now || serverNow;
    let touched = false;
    for (const m of (j.messages || [])) {
      if (active && m.conv === active.id) { upsertMsg(m); touched = true; }
      const c = convs.find((x) => x.id === m.conv);
      if (c) {
        c.last_seq = Math.max(c.last_seq || 0, m.seq || 0);
        if (!m.deleted) {
          c.preview = m.kind === 'attachment' ? '📎 ফাইল' : String(m.body || '').slice(0, 120);
          c.preview_at = m.created_at;
          c.preview_from = m.author;
        }
        if (m.author !== ME && (!active || active.id !== m.conv)) c.unread = (c.unread || 0) + 1;
      }
    }
    if (touched) { renderMsgs(false); markRead(); }
    if ((j.messages || []).length) renderConvList();
  }

  async function targetedPull(seqs) {
    if (!active || !seqs.length) return;
    const j = await api('messages_pull.php?conversation_id=' + encodeURIComponent(active.id)
      + '&seqs=' + seqs.join(','));
    if (!j.ok) return;
    serverNow = j.now || serverNow;
    for (const m of (j.messages || [])) upsertMsg(m);
    renderMsgs(false);
  }

  async function markRead() {
    if (!active || document.visibilityState !== 'visible') return;
    const maxSeq = msgs.reduce((a, m) => Math.max(a, m.seq || 0), 0);
    if (!maxSeq) return;
    const c = convs.find((x) => x.id === active.id);
    if (c) c.unread = 0;
    wsSend({ type: 'read', conv: active.id, seq: maxSeq });
    await api('messages_read.php', { conversation_id: active.id, read_seq: maxSeq });
    renderConvList();
  }

  // --------------------------------------------------------------- WebSocket / Pusher ----
  // লাইভ সার্ভারে (HTTPS): Pusher চ্যানেল। LAN-এ: পুরোনো ws মোড।
  // Pusher JS SDK চালু থাকলে সেটিই ব্যবহার হয়; না থাকলে ws-ফলব্যাক।
  let pusher = null, pusherChans = {};

  function isPusherMode() {
    return window.Pusher && CFG.pusherKey;
  }

  // ── Pusher মোড ──────────────────────────────────────────────────────────
  function pusherConnect() {
    if (!isPusherMode()) { wsConnect(); return; }
    pusher = new Pusher(CFG.pusherKey, {
      cluster: CFG.pusherCluster || 'ap1',
      authEndpoint: API + '/pusher_auth.php',
      auth: {
        headers: { 'Authorization': 'Bearer ' + CFG.token }
      }
    });
    pusher.connection.bind('connected', () => {
      wsOk = true; wsPill();
      pull(); loadConvs();
    });
    pusher.connection.bind('disconnected', () => { wsOk = false; wsPill(); });
    pusher.connection.bind('failed',       () => { wsOk = false; wsPill(); });
  }

  function pusherSubscribe(convId) {
    if (!isPusherMode() || pusherChans[convId]) return;
    const ch = pusher.subscribe('private-conv-' + convId);
    pusherChans[convId] = ch;
    ch.bind('message:new',     () => pull());
    ch.bind('message:edited',  (d) => { if (active && d.conv === active.id) targetedPull([d.seq]); });
    ch.bind('message:deleted', (d) => { if (active && d.conv === active.id) targetedPull([d.seq]); loadConvs(); });
    ch.bind('typing', (d) => {
      if (active && d.conv === active.id && d.from !== ME) {
        $('chatTyping').textContent = nameOf(d.from) + ' লিখছেন…';
        clearTimeout(typingTimer);
        typingTimer = setTimeout(() => { $('chatTyping').textContent = ''; }, 3000);
      }
    });
    ch.bind('read', (d) => {
      if (d.by !== ME) {
        peerReadLive[d.conv] = Math.max(peerReadLive[d.conv] || 0, d.seq || 0);
        if (active && d.conv === active.id) renderMsgs(false);
      }
    });
  }

  function wsSend(obj) {
    // Pusher মোডে ws নেই — typing HTTP-এ যায়, signal outbox-এ
    if (isPusherMode()) {
      // typing → pusher_typing.php
      if (obj.type === 'typing' && obj.conv) {
        fetch(API + '/pusher_typing.php', {
          method: 'POST',
          headers: { 'Authorization': 'Bearer ' + CFG.token, 'Content-Type': 'application/json' },
          body: JSON.stringify({ conversation_id: obj.conv })
        }).catch(() => {});
      }
      return false;
    }
    if (ws && ws.readyState === WebSocket.OPEN) { ws.send(JSON.stringify(obj)); return true; }
    return false;
  }

  function wsPill() {
    const p = $('chatWsPill');
    if (wsOk) {
      p.textContent = isPusherMode() ? 'Pusher লাইভ ⚡' : 'রিয়েলটাইম: লাইভ সংযুক্ত';
      p.className = 'chat-pill ok';
    } else {
      p.textContent = isPusherMode() ? 'Pusher সংযোগ হচ্ছে…' : 'রিয়েলটাইম: পোলিং মোড (৪ সে.)';
      p.className = 'chat-pill bad';
    }
    $('chatOnlinePill').textContent = 'অনলাইন: ' + online.size + ' জন';
  }

  // ── পুরোনো ws মোড (LAN fallback) ──────────────────────────────────────
  function wsSchedule() {
    if (wsRetry) return;
    wsRetry = setTimeout(() => { wsRetry = null; wsConnect(); }, 3000);
  }
  function wsConnect() {
    // rtc.js-এর মতোই স্কিম-সনাক্তকরণ (https হলে Apache wss-টানেল, নইলে সরাসরি :8090)
    const https = window.location.protocol === 'https:';
    const base = window.location.pathname.replace(/\/admin\/.*$/, '').replace(/\/+$/, '');
    const url = https
      ? 'wss://' + window.location.hostname + base + '/ws/'
      : 'ws://' + window.location.hostname + ':8090/';
    try { ws = new WebSocket(url); } catch (e) { wsSchedule(); return; }
    ws.onopen = () => {
      wsSend({ type: 'auth', token: CFG.token });
      clearInterval(pingTimer);
      pingTimer = setInterval(() => { if (ws && ws.readyState === WebSocket.OPEN) ws.send(JSON.stringify({ type: 'ping', t: Date.now() })); }, 15000);
    };
    ws.onmessage = (evt) => {
      let m = null;
      try { m = JSON.parse(evt.data); } catch (e) { return; }
      handleWs(m);
    };
    ws.onclose = () => {
      wsOk = false; wsPill();
      clearInterval(pingTimer); pingTimer = null;
      wsSchedule();
    };
    ws.onerror = () => { try { ws.close(); } catch (e) {} };
  }
  function handleWs(m) {
    switch (m.type) {
      case 'ready':
        wsOk = true; wsPill();
        for (const c of (m.conversations || [])) knownConvs.add(c);
        pull(); loadConvs();
        break;
      case 'presence': {
        online = new Set((m.online || []).map((u) => u.user_id));
        wsPill(); renderConvList(); renderThreadHead();
        break;
      }
      case 'message:new':
        pull();
        break;
      case 'message:edited':
      case 'message:deleted':
        if (active && m.conv === active.id) targetedPull([m.seq]);
        loadConvs();
        break;
      case 'typing':
        if (active && m.conv === active.id && m.from !== ME) {
          $('chatTyping').textContent = nameOf(m.from) + ' লিখছেন…';
          clearTimeout(typingTimer);
          typingTimer = setTimeout(() => { $('chatTyping').textContent = ''; }, 3000);
        }
        break;
      case 'read':
        if (m.by !== ME) {
          peerReadLive[m.conv] = Math.max(peerReadLive[m.conv] || 0, m.seq || 0);
          if (active && m.conv === active.id) renderMsgs(false);
        }
        break;
      case 'subscribed':
        break;
      case 'error':
        if (m.error === 'NOT_MEMBER') loadConvs();
        break;
    }
  }

  // --------------------------------------------------------------- নতুন চ্যাট ----
  async function openNewModal() {
    $('chatNewModal').style.display = 'flex';
    const box = $('chatPeople');
    box.textContent = '';
    box.appendChild(el('div', 'chat-empty', 'তালিকা লোড হচ্ছে…'));
    const j = await api('chat_users.php');
    box.textContent = '';
    if (!j.ok) { box.appendChild(el('div', 'chat-empty', j.message || 'তালিকা আনা যায়নি')); return; }
    const users = (j.users || []).filter((u) => !u.is_me);
    if (!users.length) { box.appendChild(el('div', 'chat-empty', 'অন্য কোনো ইউজার নেই')); return; }
    for (const u of users) {
      const b = el('button', 'chat-pick');
      b.type = 'button';
      b.appendChild(el('span', 'chat-dot' + (u.online ? ' on' : '')));
      b.appendChild(el('span', null, u.name));
      b.appendChild(el('span', 'role', u.role === 'admin' ? 'অ্যাডমিন' : 'শিক্ষক'));
      b.addEventListener('click', async () => {
        $('chatNewModal').style.display = 'none';
        const o = await api('conversations_open.php', { peer_user_id: u.id });
        if (!o.ok || !o.conversation) { toast(o.message || 'কথোপকথন খোলা যায়নি', true); return; }
        wsSend({ type: 'subscribe', conv: o.conversation.id });
        await loadConvs();
        await openConv(o.conversation.id);
      });
      box.appendChild(b);
    }
  }

  // --------------------------------------------------------------- কল ----
  function fmtCallTime(s) {
    return String(Math.floor(s / 60)).padStart(2, '0') + ':' + String(s % 60).padStart(2, '0');
  }
  function startCallTimer() {
    clearInterval(callTimer); callSeconds = 0;
    $('chatCallTimer').textContent = fmtCallTime(0);
    callTimer = setInterval(() => { callSeconds++; $('chatCallTimer').textContent = fmtCallTime(callSeconds); }, 1000);
  }
  function stopCallTimer() { clearInterval(callTimer); callTimer = null; }

  function renderCallPhase(phase, info) {
    const panel = $('chatCallPanel');
    const labels = {
      idle: 'অপেক্ষমাণ', outgoing_ringing: 'রিং হচ্ছে…', incoming_ringing: 'ইনকামিং কল',
      connecting: 'সংযোগ হচ্ছে…', active: 'সংযুক্ত', ended: 'কল সমাপ্ত'
    };
    if (phase === 'idle') {
      panel.style.display = 'none';
      $('chatVideoBox').style.display = 'none';
      stopCallTimer();
      muted = false; camOn = true;
      $('chatMute').className = 'chat-c-mute';
      return;
    }
    panel.style.display = 'block';
    $('chatCallPhase').textContent = labels[phase] || phase;
    $('chatCallPeer').textContent = info.peerName || '—';
    $('chatCallNotice').textContent = '';
    const isVideo = info.mode === 'video';
    $('chatVideoBox').style.display = (isVideo && (phase === 'active' || phase === 'connecting')) ? 'block' : 'none';
    $('chatCamToggle').style.display = isVideo ? 'block' : 'none';
    if (phase === 'active') startCallTimer();
    if (phase === 'ended' || phase === 'idle') stopCallTimer();
    if (phase === 'incoming_ringing') {
      $('chatIncomingName').textContent = info.peerName || 'ইউজার';
      $('chatIncomingMode').textContent = isVideo ? '📹 ভিডিও কল আসছে…' : '📞 অডিও কল আসছে…';
      $('chatIncomingIcon').textContent = isVideo ? '📹' : '📞';
      $('chatIncoming').style.display = 'flex';
    } else {
      $('chatIncoming').style.display = 'none';
    }
  }

  function initCalls() {
    if (!window.BrowserCallManager) return;
    callManager = new BrowserCallManager({
      apiBase: API,
      authToken: CFG.token,
      currentUserId: ME,
      currentUserName: CFG.meName || '',
      iceServers: CFG.iceServers || [],
      onStateChange: renderCallPhase,
      onIncomingCall: () => { /* renderCallPhase('incoming_ringing') মডাল খোলে */ },
      onNotice: (msg) => { $('chatCallNotice').textContent = msg; },
      onError: (msg) => {
        $('chatCallNotice').textContent = String(msg).split('\n')[0];
        toast(String(msg).split('\n')[0], true);
      },
      onQuality: (q) => {
        $('chatCallQual').textContent = 'মান: ' + q.quality + ' · RTT ' + q.rtt + 'ms · জিটার ' + q.jitter + 'ms'
          + (q.videoWidth ? ' · ভিডিও ' + q.videoWidth + 'x' + q.videoHeight + '@' + q.videoFps : '');
      },
      onPresenceUpdate: (set) => {
        online = set;
        wsPill(); renderConvList(); renderThreadHead();
      }
    });
    callManager.localVideo = $('chatLocalVideo');
    callManager.remoteVideo = $('chatRemoteVideo');
    callManager.init();

    $('chatAudioBtn').addEventListener('click', () => placeFromThread('audio'));
    $('chatVideoBtn').addEventListener('click', () => placeFromThread('video'));
    $('chatAccept').addEventListener('click', () => { $('chatIncoming').style.display = 'none'; callManager.acceptCall(); });
    $('chatDecline').addEventListener('click', () => { $('chatIncoming').style.display = 'none'; callManager.declineCall(); });
    $('chatHangup').addEventListener('click', () => callManager.hangup('hangup'));
    $('chatMute').addEventListener('click', () => {
      muted = !muted;
      callManager.mute(muted);
      $('chatMute').className = 'chat-c-mute' + (muted ? ' on' : '');
      $('chatMute').textContent = muted ? '🔇 আনমিউট' : '🎤 মিউট';
    });
    $('chatCamToggle').addEventListener('click', () => {
      camOn = !camOn;
      callManager.toggleVideo(camOn);
      $('chatCamToggle').className = 'chat-c-mute' + (camOn ? '' : ' on');
    });
  }

  function placeFromThread(mode) {
    if (!active || !callManager) return;
    const peer = peerOf(active);
    if (!peer) { toast('গ্রুপ কল ব্রাউজার থেকে চালানো যায় না — অ্যাপ ব্যবহার করুন', true); return; }
    if (callManager.phase !== 'idle') { toast('আরেকটি কল চলমান — আগে সেটি শেষ করুন', true); return; }
    if (mode === 'video') callManager.placeVideoCall(peer.id, peer.name, active.id);
    else callManager.placeCall(peer.id, peer.name, active.id);
  }

  // --------------------------------------------------------------- আরম্ভ ----
  function init() {
    // secure context (কল-এর জন্য) — rtc.js নিজেও আটকায়, এটি আগাম সতর্কতা
    const isLocalhost = ['localhost', '127.0.0.1', '::1'].indexOf(window.location.hostname) !== -1;
    if (!window.isSecureContext && !isLocalhost) {
      $('chatSecure').style.display = 'block';
      $('chatOrigin').textContent = window.location.origin;
    }

    $('chatNewBtn').addEventListener('click', openNewModal);
    $('chatNewClose').addEventListener('click', () => { $('chatNewModal').style.display = 'none'; });
    $('chatNewModal').addEventListener('click', (e) => { if (e.target === $('chatNewModal')) $('chatNewModal').style.display = 'none'; });
    $('chatSearch').addEventListener('input', renderConvList);
    $('chatSend').addEventListener('click', send);
    $('chatReplyCancel').addEventListener('click', cancelChip);
    $('chatBody').addEventListener('keydown', (e) => {
      if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); send(); }
    });
    $('chatBody').addEventListener('input', () => {
      const now = Date.now();
      if (active && now - lastTypingSent > 2000) {
        lastTypingSent = now;
        wsSend({ type: 'typing', conv: active.id });
      }
    });
    document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') { markRead(); pull(); } });

    pusherConnect();   // Pusher মোড হলে Pusher, না হলে ws
    wsPill();
    initCalls();
    loadConvs().then(async () => {
      // প্রথম পুল: গ্লোবাল কার্সর চালু
      await pull();
      // Pusher মোডে নতুন কথোপকথনের চ্যানেলে সাবস্ক্রাইব
      if (isPusherMode()) {
        for (const c of convs) pusherSubscribe(c.id);
      }
      if (CFG.preselect) { await openConv(CFG.preselect); }
      else if (CFG.peer) {
        const o = await api('conversations_open.php', { peer_user_id: CFG.peer });
        if (o.ok && o.conversation) { await loadConvs(); await openConv(o.conversation.id); }
      }
    });

    // ফলব্যাক: ws না থাকলে ৪ সে. পুল; তালিকা সবসময় ১৫ সে.-এ তাজা (ws-সুস্থেও
    // নিরাপত্তা-পুল, যাতে কোনো ফ্রেম হারালেও বার্তা আটকে না থাকে)
    setInterval(() => { if (!wsOk) { pull(); loadConvs(); } }, 4000);
    setInterval(() => { loadConvs(); if (wsOk) pull(); }, 15000);
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
  else init();
})();