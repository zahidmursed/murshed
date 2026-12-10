/*
 * admin/assets/comm_live.js — "যোগাযোগ কেন্দ্র"-এর লাইভ লেয়ার (বার্তা লগ + লাইভ কল)
 *
 * কী করে (সব `comm_ajax.php` থেকে, শুধু পড়া):
 *   • পিল বার: রিয়েলটাইম সার্ভারের অবস্থা (চালু/বন্ধ/সকেট/আপটাইম), কল-সংখ্যা,
 *     "শেষ হালনাগাদ" + স্বয়ংক্রিয় পল চালু/বন্ধ টগল
 *   • মানুষের তালিকা: প্রেজেন্স ডট (সবুজ = ৯০ সে.-এর ভেতরে `last_seen_at`) +
 *     "৩ মিনিট আগে" ধরনের আপেক্ষিক সময়; সার্চ ফিল্টার
 *   • কল-ইতিহাস টেবিল ও গ্রুপ-কল ব্যাজ (mesh: `callee_user_id` NULL)
 *   • থ্রেড টেইল: `after=<seq>` ডেল্টা নিয়ে নতুন বার্তা টেবিলে বসায়
 *     (**N-১৩**: ১-to-১ থ্রেডে লেখা কখনো আসে না — API-ই `NULL AS body` দেয়,
 *      এখানেও `textContent`, কনটেন্ট না-থাকলে "••• ব্যক্তিগত বার্তা")
 *   • টোস্ট: `alert()`-এর বদলে নিচে-ডানে স্বয়ং-মিলিয়ে-যাওয়া বার্তা
 *
 * কোনো লেখার কাজ এখানে নেই (পার্জ/মোছা পুরোনো CSRF-ফর্মেই)। ট্যাগ/স্পেস
 * হারানো যেন না হয়: সব ডেটা-ফিল্ড `textContent` দিয়ে বসে।
 */
(function () {
  'use strict';

  var API = (document.currentScript && document.currentScript.getAttribute('data-api')) || 'comm_ajax.php';
  var REFRESH = { pills: 15000, people: 6000, calls: 10000, thread: 5000 };
  var on = true, timer = null;

  function $(sel, root) { return (root || document).querySelector(sel); }
  function $all(sel, root) { return Array.prototype.slice.call((root || document).querySelectorAll(sel)); }
  function el(tag, cls, text) {
    var n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text !== undefined && text !== null) n.textContent = String(text);
    return n;
  }
  function ago(sec) {
    if (sec === null || sec === undefined) return 'কখনো নয়';
    if (sec < 60) return sec + ' সেকেন্ড আগে';
    if (sec < 3600) return Math.floor(sec / 60) + ' মিনিট আগে';
    if (sec < 86400) return Math.floor(sec / 3600) + ' ঘণ্টা আগে';
    return Math.floor(sec / 86400) + ' দিন আগে';
  }
  function seqCells(root) { return $all('td[data-seq-row]', root); }
  // তালিকার চিপ (সব/গ্রুপ/১-to-১) — শুধু দৃশ্যমানতা বদলায়, ডেটা নয়
  function initChips() {
    var table = $('[data-live=list]');
    if (!table) return;
    $all('.chip[data-filter]').forEach(function (chip) {
      chip.addEventListener('click', function () {
        var want = chip.getAttribute('data-filter') || '';
        $all('.chip[data-filter]').forEach(function (c) {
          c.setAttribute('aria-pressed', c === chip ? 'true' : 'false');
        });
        var shown = 0;
        $all('tbody tr[data-kind]', table).forEach(function (tr) {
          var ok = !want || tr.getAttribute('data-kind') === want;
          tr.style.display = ok ? '' : 'none';
          if (ok) shown++;
        });
        var cnt = $('[data-chip-count]');
        if (cnt) cnt.textContent = shown + ' টি দেখানো হচ্ছে';
      });
    });
  }
  function initial(name) {
    var s = String(name || '?').trim();
    return s ? s.charAt(0) : '?';
  }

  // ---- টোস্ট -------------------------------------------------------------
  function toast(msg, kind) {
    var host = $('#commToasts');
    if (!host) {
      host = el('div'); host.id = 'commToasts'; document.body.appendChild(host);
    }
    var t = el('div', 'toast ' + (kind || ''), msg);
    host.appendChild(t);
    setTimeout(function () { t.remove(); }, kind === 'err' ? 9000 : 4500);
  }
  window.commToast = toast;   // call.php-র onNotice/onError এখান থেকেই নেয়

  function get(params, cb) {
    var qs = Object.keys(params).map(function (k) {
      return encodeURIComponent(k) + '=' + encodeURIComponent(params[k]);
    }).join('&');
    fetch(API + '?' + qs, { credentials: 'same-origin' })
      .then(function (r) { return r.status === 401 ? Promise.reject(new Error('FORBIDDEN')) : r.json(); })
      .then(cb)
      .catch(function (e) {
        setPill('api', 'বন্ধ', 'err');
        if (String(e.message) === 'FORBIDDEN') stop('সেশন শেষ — আবার লগইন করুন');
      });
  }
  function stop(reason) {
    on = false;
    if (timer) { clearInterval(timer); timer = null; }
    var b = $('#autoRefresh');
    if (b) { b.checked = false; }
    setPill('api', reason, 'err');
  }

  function setPill(key, text, cls) {
    var p = $('[data-pill=' + key + ']');
    if (!p) return;
    p.className = 'pill' + (cls ? ' ' + cls : '');
    p.textContent = text;
  }

  // ---- পিল বার -----------------------------------------------------------
  function refreshPills() {
    get({ action: 'overview' }, function (j) {
      if (!j || !j.ok) return;
      var rt = j.realtime;
      setPill('rt', rt && rt.ok ? (
              rt.mode === 'pusher'
                ? ('Pusher লাইভ ⚡ · Cluster ' + (rt.sub || 'ap1'))
                : ('রিয়েলটাইম চালু · সকেট ' + (rt.sockets || 0) + ' · ইউজার ' + (rt.users || 0))
              ) : 'পোলিং মোড (৪ সে.)',
              rt && rt.ok ? 'ok' : 'warn');
      var c = j.chat || {};
      setPill('msgs', c.msgs + ' বার্তা', '');
      setPill('convs', (c.convs || 0) + ' কথোপকথন', (c.orphans || 0) > 0 ? 'warn' : '');
      var k = j.calls || {};
      setPill('calls', (k.live || 0) + ' চলমান · ' + (k.ringing || 0) + ' রিং · ' + (k.calls || 0) + ' মোট',
              (k.live || 0) > 0 ? 'ok' : '');
      var q = $('#statRtt');   // কল প্যানেলে থাকলে কোয়ালিটি পিলও তাজা করা হয়
      if (!q) {
        setPill('qual', k.avg_rtt ? ('গড় RTT ' + Math.round(k.avg_rtt) + 'ms · জিটার ' + (k.max_jitter || 0) + 'ms') : 'কোয়ালিটি ডেটা নেই', '');
      }
      var ts = $('[data-pill=updated]');
      if (ts) ts.textContent = 'শেষ হালনাগাদ ' + new Date().toLocaleTimeString();
    });
  }

  // ---- মানুষ / কথোপকথন বেছে নেওয়া -------------------------------------
  function refreshPeople() {
    var list = $('[data-live=people]');
    if (!list) return;
    var filter = ($('[data-role=search]') || {}).value || '';
    get({ action: 'people' }, function (j) {
      if (!j || !j.ok) return;
      var keep = {};
      (j.people || []).forEach(function (p) { keep[p.id] = p; });
      $all('[data-user]', list).forEach(function (row) {
        var p = keep[row.getAttribute('data-user')];
        if (!p) return;
        var dot = $('.dot', row);
        if (dot) dot.className = 'dot' + (p.online ? ' on' : '');
        var lbl = $('[data-when]', row);
        if (lbl) lbl.textContent = p.online ? 'অনলাইন' : ago(p.age_s);
      });
      // সার্চ (নাম/ইমেইল, অপেক্ষক-নিরপেক্ষ)
      var f = String(filter).trim().toLowerCase();
      $all('.row-i', list).forEach(function (row) {
        row.style.display = (!f || (row.textContent || '').toLowerCase().indexOf(f) >= 0) ? '' : 'none';
      });
    });
  }

  // ---- কল-ইতিহাস ---------------------------------------------------------
  function cell(row, cls, text) { var td = el('td', cls, text); row.appendChild(td); return td; }
  function refreshCalls() {
    var body = $('[data-live=calls]');
    if (!body) return;
    get({ action: 'calls' }, function (j) {
      if (!j || !j.ok) return;
      body.textContent = '';
      (j.calls || []).forEach(function (c) {
        var tr = el('tr');
        cell(tr, 'mono', (c.started_at || '').slice(11, 19) + ' ' + (c.started_at || '').slice(0, 10));
        cell(tr, '', c.caller_name || '—');
        var to = cell(tr, '');
        if (!c.callee_user_id) {
          to.appendChild(el('span', 'badge b-wait', 'গ্রুপ ' + (c.peer_count || 0) + ' জন'));
          to.appendChild(el('br'));
          to.appendChild(el('small', 'muted', (c.peer_names || '').slice(0, 60)));
          // #৮১: প্রতি-ব্যক্তির অবস্থা + কারণ (`end_reason`) — «কে যোগ দেয়নি»
          // বনাম «যোগ দিয়েও মিডিয়া খোলেনি» এখান থেকেই PC-তে দেখা যায়
          if (c.peer_states) {
            to.appendChild(el('br'));
            to.appendChild(el('small', 'muted', String(c.peer_states).slice(0, 120)));
          }
        } else {
          to.textContent = c.callee_name || '—';
        }
        cell(tr, 'mono', (c.duration_s || 0) + 'সে.');
        var st = cell(tr, '');
        st.appendChild(el('span', 'badge ' + (c.state === 'ended' ? 'b-ok' : (c.state === 'active' ? 'b-wait' : 'b-no')), c.state));
        cell(tr, 'muted', c.end_reason || '—');
        body.appendChild(tr);
      });
      if (!(j.calls || []).length) {
        var none = el('tr'); var td = cell(none, 'muted', 'কোনো কলের রেকর্ড নেই'); td.colSpan = 6; none.appendChild(td);
        body.appendChild(none);
      }
    });
  }

  // ---- থ্রেড টেইল (নতুন বার্তা হাতে-হাতে যোগ) ---------------------------
  function refreshThread() {
    var body = $('[data-live=thread]');
    if (!body) return;
    var conv = body.getAttribute('data-conv') || '';
    var max = parseInt(body.getAttribute('data-max') || '0', 10);
    seqCells(body).forEach(function (td) {
      var v = parseInt(td.textContent, 10);
      if (v > max) max = v;
    });
    get({ action: 'thread', conv: conv, after: max }, function (j) {
      if (!j || !j.ok) return;
      var added = 0;
      (j.messages || []).forEach(function (m) {
        var tr = el('tr');
        cell(tr, 'mono', m.seq).setAttribute('data-seq-row', '');
        cell(tr, '', m.author || '—');
        var td = cell(tr, '');
        if (j.privacy !== 'group_content') {
          td.appendChild(el('span', 'muted', '••• ব্যক্তিগত বার্তা'));
        } else {
          td.appendChild(el('span', m.deleted_at ? 'muted' : '', m.body || ''));
          if (m.kind === 'attachment' && m.file_name) {
            td.appendChild(el('br'));
            td.appendChild(el('span', 'muted', '📎 ' + m.file_name + ' (' +
              (Math.round((m.size_bytes || 0) / 102400) / 10) + ' MB, ' + (m.mime_type || '') + ')'));
          }
        }
        var info = cell(tr, 'muted', m.created_at);
        if (m.deleted_at) info.appendChild(el('span', 'tag warn', 'মোছা'));
        body.appendChild(tr);
        added++;
      });
      body.setAttribute('data-max', max);
      if (added > 0) {
        var holder = body.parentElement;
        while (holder && holder.scrollHeight <= holder.clientHeight) holder = holder.parentElement;
        if (holder) holder.scrollTop = holder.scrollHeight;
        toast(added + 'টি নতুন বার্তা এসেছে', 'ok');
      }
    });
  }

  function tick() {
    refreshPills(); refreshPeople(); refreshCalls(); refreshThread();
  }

  function start() {
    if (timer) clearInterval(timer);
    tick();
    timer = setInterval(function () { if (on && !document.hidden) tick(); },
      Math.min(REFRESH.thread, REFRESH.people));
  }

  document.addEventListener('DOMContentLoaded', function () {
    var sw = $('#autoRefresh');
    if (sw) {
      sw.checked = on;
      sw.addEventListener('change', function () {
        on = sw.checked;
        setPill('api', on ? 'লাইভ' : 'থামানো', on ? 'ok' : 'warn');
        if (on) start();
      });
    }
    var s = $('[data-role=search]');
    if (s) s.addEventListener('input', refreshPeople);
    // থ্রেড টেবিলের সর্বোচ্চ seq প্রাথমিকভাবে বসিয়ে নেওয়া হয় (দ্বৈত-প্রদর্শন এড়াতে)
    var tb = $('[data-live=thread]');
    if (tb) {
      var mx = 0;
      seqCells(tb).forEach(function (td) {
        var v = parseInt(td.textContent, 10);
        if (v > mx) mx = v;
      });
      tb.setAttribute('data-max', String(mx));
    }
    initChips();
    setPill('api', 'লাইভ', 'ok');
    // কল প্যানেলের শর্টকাট: Enter = নির্বাচিত/প্রথম শিক্ষককে ডাক, Esc = কল শেষ
    if (document.querySelector('[data-live=calls]')) {
      document.addEventListener('keydown', function (ev) {
        var tag = (ev.target && ev.target.tagName || '').toLowerCase();
        if (tag === 'input' || tag === 'textarea' || tag === 'select') return;
        if (ev.key === 'Enter') {
          var cur = document.querySelector('.row-i[aria-current=true] .btn-call-teacher')
               || document.querySelector('#teachersTbody .btn-call-teacher');
          if (cur) { ev.preventDefault(); cur.click(); }
        } else if (ev.key === 'Escape') {
          var h = document.getElementById('btnHangup');
          if (h && !h.disabled) { h.click(); }
        }
      });
    }
    start();
    document.addEventListener('visibilitychange', function () { if (!document.hidden) tick(); });
  });
})();
