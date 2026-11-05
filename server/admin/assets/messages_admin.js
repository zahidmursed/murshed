/*
 * admin/assets/messages_admin.js — "যোগাযোগ কেন্দ্র"-এর লাইভ লেয়ার।
 *
 * সব ডেটা `comm_ajax.php` (শুধু পড়া) + `messages.php?fragment=list` (এস্কেপড HTML)
 * থেকে আসে — কোনো লেখা/পার্জ এখানে নেই (সেগুলো CSRF-ফর্মেই)।
 *
 *   • KPI + রিয়েলটাইম পিল (৮ সে.)
 *   • কথোপকথন-তালিকা লাইভ (৮ সে.) — scroll ধরে রেখে, নতুন এলে টোস্ট
 *   • থ্রেড-টেইল (`after=seq`) — নতুন বার্তা নিচে যোগ, স্ক্রল-অবস্থাrespect
 *   • থ্রেড-ফিল্টার (লেখা/ফাইল/মোছা) + ইন-থ্রেড সার্চ
 *   • টোস্ট / কপি / কীবোর্ড শর্টকাট
 *
 * N-১৩: ১-to-১ থ্রেডে API-ই body দেয় না; এখানেও শুধু "••• ব্যক্তিগত বার্তা"।
 */
(function () {
  'use strict';

  var S = document.getElementById('msgScript');
  if (!S) { return; }
  var API = S.getAttribute('data-api') || 'comm_ajax.php';
  var CONV = S.getAttribute('data-conv') || '';
  var LIST = S.getAttribute('data-list') || '';
  var MAX = parseInt(S.getAttribute('data-max') || '0', 10) || 0;
  // `message_events.id` কার্সর — এডিট/রি-কল `seq` বাড়ায় না, তাই ইন-প্লেস বদল
  // এই কার্সরেই আসে (টাস্ক #৭১)। null = এখনো initialized নয় (প্রথম কলে শুধু
  // কার্সর নেওয়া হয়, পুরোনো ইভেন্ট পুনরায় প্রয়োগ হয় না)।
  var EVT = null;
  var TICK = 8000;
  var auto = true;
  var timer = null;
  var lastList = '';
  var filterMode = '';
  var busy = { overview: false, list: false, thread: false };

  function $(id) { return document.getElementById(id); }
  function $all(sel, root) { return Array.prototype.slice.call((root || document).querySelectorAll(sel)); }
  function el(tag, cls, text) {
    var n = document.createElement(tag);
    if (cls) { n.className = cls; }
    if (text !== undefined && text !== null) { n.textContent = String(text); }
    return n;
  }
  function toast(msg, kind) {
    var host = $('commToasts');
    if (!host) { host = el('div'); host.id = 'commToasts'; document.body.appendChild(host); }
    var t = el('div', 'toast ' + (kind || ''), msg);
    host.appendChild(t);
    setTimeout(function () { if (t.parentNode) { t.parentNode.removeChild(t); } }, kind === 'err' ? 9000 : 4500);
  }
  function setStatus(text, cls) {
    var d = $('msgDot'), s = $('msgStatus');
    if (d) { d.className = 'msg-dot' + (cls ? ' ' + cls : ''); }
    if (s) { s.textContent = text; }
  }
  function stamp() {
    var u = $('msgUpdated');
    if (u) { u.textContent = 'হালনাগাদ ' + new Date().toLocaleTimeString('bn-BD', { hour: '2-digit', minute: '2-digit', second: '2-digit' }); }
  }
  function get(params, cb, done) {
    var qs = Object.keys(params).map(function (k) {
      return encodeURIComponent(k) + '=' + encodeURIComponent(params[k]);
    }).join('&');
    fetch(API + '?' + qs, { credentials: 'same-origin', cache: 'no-store' })
      .then(function (r) {
        if (r.status === 401) { throw new Error('FORBIDDEN'); }
        if (!r.ok) { throw new Error('HTTP ' + r.status); }
        return r.json();
      })
      .then(cb)
      .catch(function (e) {
        setStatus('সংযোগ ব্যর্থ', 'err');
        if (String(e.message) === 'FORBIDDEN') { stop('সেশন শেষ — আবার লগইন করুন'); }
      })
      .then(function () { if (done) { done(); } });
  }
  function stop(msg) {
    auto = false;
    var a = $('msgAuto');
    if (a) { a.checked = false; }
    if (timer) { clearInterval(timer); timer = null; }
    setStatus(msg || 'থামানো', 'err');
  }

  /* ------------------------------------------------------------- KPI ---- */
  function refreshOverview() {
    if (busy.overview) { return; }
    busy.overview = true;
    get({ action: 'overview' }, function (j) {
      if (!j || !j.ok) { return; }
      var c = j.chat || {}, k = j.calls || {}, rt = j.realtime || {};
      if ($('kConvs')) { $('kConvs').textContent = c.convs || 0; }
      if ($('kConvsSub')) { $('kConvsSub').textContent = 'গ্রুপ ' + (c.grp || 0) + ' · ১:১ ' + (c.drc || 0); }
      if ($('kMsgs')) { $('kMsgs').textContent = c.msgs || 0; }
      if ($('kMsgsSub')) { $('kMsgsSub').textContent = 'মোছা ' + (c.deleted || 0); }
      if ($('kMembers')) { $('kMembers').textContent = c.memberships || 0; }
      if ($('kOrphans')) { $('kOrphans').textContent = c.orphans || 0; }
      if ($('kCalls')) { $('kCalls').textContent = k.calls || 0; }
      if ($('kCallsSub')) { $('kCallsSub').textContent = 'চলমান ' + (k.live || 0) + ' · রিং ' + (k.ringing || 0); }
      if (rt.ok) {
        if ($('kRt')) { $('kRt').textContent = rt.sockets || 0; }
        if ($('kRtSub')) { $('kRtSub').textContent = (rt.users || 0) + ' ইউজার সংযুক্ত'; }
        setStatus('রিয়েলটাইম চালু', 'on');
      } else {
        if ($('kRt')) { $('kRt').textContent = '—'; }
        if ($('kRtSub')) { $('kRtSub').textContent = 'সার্ভার বন্ধ'; }
        setStatus('রিয়েলটাইম বন্ধ', '');
      }
      stamp();
    }, function () { busy.overview = false; });
  }

  /* --------------------------------------------------------- তালিকা ---- */
  function refreshList() {
    if (!LIST || busy.list) { return; }
    busy.list = true;
    fetch(LIST + '&_=' + Date.now(), { credentials: 'same-origin', cache: 'no-store' })
      .then(function (r) {
        if (!r.ok || r.redirected || /login\.php/i.test(r.url || '')) { throw new Error('FORBIDDEN'); }
        return r.text();
      })
      .then(function (html) {
        busy.list = false;
        if (html === lastList) { return; }
        lastList = html;
        var box = $('convList');
        if (!box) { return; }
        var before = box.querySelectorAll('.msg-conv').length;
        var top = box.scrollTop;
        box.innerHTML = html;
        box.scrollTop = top;
        var now = box.querySelectorAll('.msg-conv').length;
        var m = /MSG_TOTAL:(\d+)/.exec(html);
        var shown = $('convShown');
        if (shown && m) { shown.textContent = 'দেখানো ' + now + ' / মোট ' + m[1]; }
        if (now > before && before > 0) { toast('💬 ' + (now - before) + ' টি নতুন কথোপকথন', 'ok'); }
      })
      .catch(function (e) {
        busy.list = false;
        setStatus('সংযোগ ব্যর্থ', 'err');
        if (String(e.message) === 'FORBIDDEN') { stop('সেশন শেষ — আবার লগইন করুন'); }
      });
  }

  /* ---------------------------------------------------------- থ্রেড ---- */
  function nearBottom() {
    var box = $('threadBox');
    if (!box) { return true; }
    return box.scrollHeight - box.scrollTop - box.clientHeight < 90;
  }
  function scrollBottom() {
    var box = $('threadBox');
    if (box) { box.scrollTop = box.scrollHeight; }
    var n = $('msgNew');
    if (n) { n.hidden = true; }
  }
  function humanSize(b) {
    b = Number(b) || 0;
    if (b <= 0) { return '0 B'; }
    if (b < 1024) { return b + ' B'; }
    if (b < 1048576) { return (b / 1024).toFixed(1) + ' KB'; }
    if (b < 1073741824) { return (b / 1048576).toFixed(1) + ' MB'; }
    return (b / 1073741824).toFixed(2) + ' GB';
  }
  function appendBubble(m, privacy) {
    var host = $('threadBubbles');
    if (!host) { return; }
    var empty = $('threadEmpty');
    if (empty) { empty.remove(); }
    var deleted = m.deleted_at ? '1' : '0';
    var body = privacy === 'group_content' ? String(m.body || '') : '';
    var file = privacy === 'group_content' ? String(m.file_name || '') : '';
    var b = el('div', 'bubble msg-bubble');
    b.setAttribute('data-seq', m.seq);
    b.setAttribute('data-kind', m.kind || 'text');
    b.setAttribute('data-deleted', deleted);
    b.setAttribute('data-search', (body + ' ' + file).toLowerCase());
    b.appendChild(el('span', 'who', m.author || '—'));
    b.appendChild(el('span', 'at', m.created_at || ''));
    var bodyEl = el('div', 'msg-body');
    if (privacy !== 'group_content') {
      bodyEl.appendChild(el('span', 'muted', '••• ব্যক্তিগত বার্তা (N-১৩)'));
    } else {
      bodyEl.appendChild(el('span', 'txt' + (m.deleted_at ? ' muted' : ''), body));
      if (file) {
        var att = el('span', 'att', '📎 ' + file + ' ');
        att.appendChild(el('span', 'muted', '(' + humanSize(m.size_bytes) + ', ' + (m.mime_type || '') + ')'));
        bodyEl.appendChild(att);
      }
    }
    b.appendChild(bodyEl);
    var meta = el('div', 'meta-line');
    meta.appendChild(el('span', '', '#' + m.seq));
    if ((m.kind || 'text') !== 'text') { meta.appendChild(el('span', 'tag', m.kind)); }
    if (m.deleted_at) { meta.appendChild(el('span', 'tag warn', 'মোছা')); }
    b.appendChild(meta);
    host.appendChild(b);
    return b;
  }
  // ইন-প্লেস বদল (সংশোধন/রি-কল) বর্তমান বাবলে বসায় — নতুন বার্তা নয়, তাই
  // `after=<seq>` ডেল্টায় এসব আসে না (টাস্ক #৭১)।
  function applyChanges(changes, privacy) {
    var host = $('threadBubbles');
    if (!host || !changes || !changes.length) { return 0; }
    var touched = 0;
    changes.forEach(function (c) {
      var b = host.querySelector('.msg-bubble[data-seq="' + c.seq + '"]');
      if (!b) { return; }                       // এই seq এখনো দেখানো হয় না
      touched++;
      var isDel = c.type === 'deleted' || c.deleted === true;
      if (isDel) { b.setAttribute('data-deleted', '1'); }
      if (c.kind) { b.setAttribute('data-kind', String(c.kind)); }
      if (privacy === 'group_content' && typeof c.body === 'string') {
        var t = b.querySelector('.txt');
        if (t) {
          t.textContent = c.body;
          if (isDel) { t.classList.add('muted'); }
        }
        b.setAttribute('data-search', c.body.toLowerCase());
      }
      var meta = b.querySelector('.meta-line');
      if (!meta) { return; }
      var label = isDel ? 'মোছা' : 'সংশোধিত';
      var has = false;
      $all('.tag', meta).forEach(function (s) {
        if (String(s.textContent || '').indexOf(label) >= 0) { has = true; }
      });
      if (!has) { meta.appendChild(el('span', 'tag' + (isDel ? ' warn' : ''), label)); }
      b.setAttribute('data-edited', (c.edited || c.type === 'edited') ? '1'
        : (b.getAttribute('data-edited') || '0'));
    });
    return touched;
  }
  function refreshThread() {
    if (!CONV || busy.thread) { return; }
    busy.thread = true;
    var params = { action: 'thread', conv: CONV, after: MAX };
    if (EVT !== null) { params.since_evt = EVT; }   // প্রথম কলে কার্সর-ইনিশিয়ালাইজ
    get(params, function (j) {
      if (!j || !j.ok) { return; }
      var added = 0, stick = nearBottom();
      (j.messages || []).forEach(function (m) {
        appendBubble(m, j.privacy);
        if (m.seq > MAX) { MAX = m.seq; }
        added++;
      });
      if (added > 0) {
        var host = $('threadBubbles');
        if (host) { host.setAttribute('data-max', String(MAX)); }
        applyFilter();
        if (stick) { scrollBottom(); }
        else {
          var n = $('msgNew');
          if (n) { n.textContent = '↓ ' + added + ' নতুন বার্তা'; n.hidden = false; }
          toast('✉️ ' + added + ' টি নতুন বার্তা', 'ok');
        }
      }
      var touched = applyChanges(j.changes || [], j.privacy);
      if (touched > 0) { applyFilter(); }
      if (typeof j.max_evt === 'number') { EVT = j.max_evt; }
      stamp();
    }, function () { busy.thread = false; });
  }

  /* -------------------------------------------------- থ্রেড-ফিল্টার ---- */
  function applyFilter() {
    var host = $('threadBubbles');
    if (!host) { return; }
    var term = ($('threadSearch') && $('threadSearch').value || '').trim().toLowerCase();
    var all = $all('.msg-bubble', host);
    var shown = 0;
    all.forEach(function (b) {
      var ok;
      if (filterMode === 'deleted') { ok = b.getAttribute('data-deleted') === '1'; }
      else if (filterMode === 'attachment') { ok = b.getAttribute('data-kind') === 'attachment'; }
      else if (filterMode === 'text') { ok = b.getAttribute('data-kind') === 'text'; }
      else { ok = true; }
      if (ok && term && String(b.getAttribute('data-search') || '').indexOf(term) < 0) { ok = false; }
      b.hidden = !ok;
      if (ok) { shown++; }
    });
    var label = $('threadShown');
    if (label) { label.textContent = 'দেখানো ' + shown + ' / ' + all.length; }
  }

  function initFilters() {
    $all('.chip[data-mfilter]').forEach(function (c) {
      c.addEventListener('click', function () {
        filterMode = c.getAttribute('data-mfilter') || '';
        $all('.chip[data-mfilter]').forEach(function (x) {
          x.setAttribute('aria-pressed', x === c ? 'true' : 'false');
        });
        applyFilter();
      });
    });
    var s = $('threadSearch');
    if (s) { s.addEventListener('input', applyFilter); }
    applyFilter();
  }

  /* --------------------------------------------------------- কপি ---- */
  function copyText(txt) {
    var done = function () { toast('📋 কপি হয়েছে', 'ok'); };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(txt).then(done, function () { fallback(txt, done); });
    } else { fallback(txt, done); }
  }
  function fallback(txt, done) {
    var ta = el('textarea');
    ta.value = txt; ta.style.position = 'fixed'; ta.style.opacity = '0';
    document.body.appendChild(ta); ta.select();
    try { document.execCommand('copy'); done(); } catch (e) { toast('কপি ব্যর্থ', 'err'); }
    document.body.removeChild(ta);
  }

  /* ---------------------------------------------------------- tick ---- */
  function tick() {
    if (document.hidden || !auto) { return; }
    refreshOverview();
    refreshList();
    refreshThread();
  }
  function schedule() {
    if (timer) { clearInterval(timer); timer = null; }
    if (auto) { timer = setInterval(tick, TICK); }
  }

  /* ---------------------------------------------------------- init ---- */
  document.addEventListener('DOMContentLoaded', function () {
    var box = $('convList');
    if (box) { lastList = box.innerHTML; }
    var tb = $('threadBox');
    if (tb) { tb.scrollTop = tb.scrollHeight; }
    initFilters();

    var a = $('msgAuto');
    try {
      var saved = localStorage.getItem('msg_auto');
      if (saved === '0') { auto = false; }
    } catch (e) {}
    if (a) {
      a.checked = auto;
      if (!auto) { setStatus('থামানো', ''); }
      a.addEventListener('change', function () {
        auto = a.checked;
        try { localStorage.setItem('msg_auto', auto ? '1' : '0'); } catch (e) {}
        if (auto) { setStatus('রিয়েলটাইম চালু', 'on'); tick(); }
        else { setStatus('থামানো', ''); }
        schedule();
      });
    }
    var rf = $('msgRefresh');
    if (rf) {
      rf.addEventListener('click', function () {
        refreshOverview(); refreshList(); refreshThread(); stamp();
        toast('↻ হালনাগাদ হয়েছে', 'ok');
      });
    }
    var nb = $('msgNew');
    if (nb) { nb.addEventListener('click', scrollBottom); }
    var tb2 = $('toBottom');
    if (tb2) { tb2.addEventListener('click', scrollBottom); }

    document.addEventListener('click', function (e) {
      var c = e.target.closest ? e.target.closest('[data-copy]') : null;
      if (c) { copyText(c.getAttribute('data-copy') || ''); }
    });
    document.addEventListener('keydown', function (e) {
      var tag = (e.target && e.target.tagName || '').toLowerCase();
      var typing = tag === 'input' || tag === 'textarea' || tag === 'select';
      if (e.key === '/' && !typing) {
        e.preventDefault();
        var q = document.querySelector('input[name=q]');
        if (q) { q.focus(); }
      } else if (e.key === 'Escape' && typing) {
        e.target.blur();
      }
    });
    document.addEventListener('visibilitychange', function () { if (!document.hidden) { tick(); } });

    schedule();
    tick();
  });
})();
