/*
 * admin/assets/dashboard_live.js — ড্যাশবোর্ডের লাইভ লেয়ার (ধাপ ১–২)।
 *
 *   • প্রতি ১৫ সে. `index.php?format=json` থেকে KPI + অ্যাক্টিভিটি
 *   • নতুন আপলোড এলে টেবিলের উপরে হাইলাইট + টোস্ট
 *   • স্বয়ংক্রিয় টগল (লোকালস্টোরেজ), ট্যাব লুকানো থাকলে পোলিং বন্ধ
 *   • কোনো লাইব্রেরি/CDN নেই; সব টেক্সট textContent-এ (XSS-নিরাপদ)
 */
(function () {
  'use strict';

  var REFRESH_MS = 15000;
  var timer = null;
  var auto = true;
  var lastKey = '';
  var busy = false;
  var stream = null;

  function $(id) { return document.getElementById(id); }
  function setText(id, v) { var e = $(id); if (e) { e.textContent = String(v); } }
  function setBar(id, pct) { var e = $(id); if (e) { e.style.width = Math.max(0, Math.min(100, pct)) + '%'; } }
  function toast(msg, kind) {
    var host = $('dashToasts');
    if (!host) { return; }
    var t = document.createElement('div');
    t.className = 'dash-toast ' + (kind || '');
    t.textContent = msg;
    host.appendChild(t);
    setTimeout(function () { if (t.parentNode) { t.parentNode.removeChild(t); } }, kind === 'err' ? 8000 : 4500);
  }
  function status(text, cls) {
    var d = $('dashDot'), s = $('dashStatus');
    if (d) { d.className = 'dash-dot' + (cls ? ' ' + cls : ''); }
    if (s) { s.textContent = text; }
  }

  function applyKpis(d) {
    var s = d.students || {}, k = d.docs || {}, a = d.attendance || {};
    setText('kTotal', s.total || 0);
    setText('kTotalSub', (s.deleted || 0) > 0 ? (s.deleted + ' জন নিষ্ক্রিয়') : 'সব সক্রিয়');
    setText('kCaptured', s.captured || 0);
    var pc = s.total > 0 ? Math.round(s.captured * 100 / s.total) : 0;
    setText('kCapturedSub', pc + '% সম্পন্ন');
    setBar('kCapturedBar', pc);
    setText('kPending', s.pending || 0);
    setText('kComplete', s.complete || 0);
    var pd = s.total > 0 ? Math.round(s.complete * 100 / s.total) : 0;
    setText('kCompleteSub', pd + '%');
    setBar('kCompleteBar', pd);
    setText('kDocs', k.total || 0);
    setText('kDocsSub', k.bytes_h || '—');
    setText('kVerified', k.verified || 0);
    setText('kVerifiedSub', (k.unverified || 0) + ' টি বাকি · ' + (k.uploaders || 0) + ' জন ইউজার');
    setBar('kVerifiedBar', k.total > 0 ? Math.round(k.verified * 100 / k.total) : 0);

    setText('kAtt', a.marked || 0);
    var badge = $('kAttBadge');
    if (badge) {
      badge.className = 'badge ' + (a.marked === 0 ? 'b-wait' : (a.done ? 'b-ok' : 'b-wait'));
      badge.textContent = a.marked === 0 ? 'শুরু হয়নি'
        : (a.done ? '🎉 সম্পূর্ণ' : (a.classes + '/' + a.class_all + ' ক্লাস'));
    }
    setText('kAttSub', a.marked > 0 ? ('✓ ' + a.present + ' · ✕ ' + a.absent) : '');
    setBar('kAttBar', a.pct || 0);
  }

  function setDelta(id, n) {
    var e = $(id);
    if (!e) { return; }
    e.textContent = (n > 0 ? '+' : '') + n;
    e.className = 'delta ' + (n > 0 ? 'pos' : (n < 0 ? 'neg' : 'zero'));
  }

  function ageLabel(h) {
    if (h === null || h === undefined) { return 'নেই'; }
    if (h < 1) { return 'এইমাত্র'; }
    if (h < 24) { return h + ' ঘণ্টা'; }
    return Math.floor(h / 24) + ' দিন';
  }

  function applyExtra(d) {
    var t = d.today || {};
    setText('tPhotos', t.photos || 0);
    setText('tPhotosY', t.photos_y || 0);
    setDelta('tPhotosDelta', t.photos_delta || 0);
    setText('tDocs', t.docs || 0);
    setText('tDocsY', t.docs_y || 0);
    setDelta('tDocsDelta', t.docs_delta || 0);

    var pp = (t.photos_y > 0) ? Math.min(100, Math.round(t.photos * 100 / t.photos_y)) : (t.photos > 0 ? 100 : 0);
    var pd = (t.docs_y > 0) ? Math.min(100, Math.round(t.docs * 100 / t.docs_y)) : (t.docs > 0 ? 100 : 0);
    setBar('tPhotosBar', pp);
    setBar('tDocsBar', pd);
    var pb = $('tPhotosBar'), db = $('tDocsBar');
    if (pb) { pb.className = pp < 100 ? 'warn' : ''; }
    if (db) { db.className = pd < 100 ? 'warn' : ''; }

    var s = d.server || {};
    var rtOk  = s.rt_ok;
    var rtMode = s.rt_mode || (rtOk ? 'ws' : 'polling');
    setText('hRt', rtOk ? (rtMode === 'pusher' ? 'Pusher ⚡' : 'চালু') : 'বন্ধ');
    setText('hRtSub', rtOk
      ? (rtMode === 'pusher' ? 'Pusher লাইভ · Cluster ap1' : ((s.sockets || 0) + ' সকেট · ' + (s.users || 0) + ' ইউজার'))
      : 'সার্ভার সাড়া দেয় না');
    setText('hDb', s.db_h || '—');
    setText('hDisk', (s.disk_pct || 0) + '%');
    setText('hDiskSub', (s.disk_h || '—') + ' / ' + (s.disk_total_h || '—'));
    setText('hBackup', ageLabel(s.backup_age_h));
    setText('hSync', ageLabel(s.sync_age_h));
    var rtb = $('hRt');
    if (rtb && rtb.closest) {
      var card = rtb.closest('.srv');
      if (card) {
        card.classList.remove('ok', 'bad', 'warn');
        card.classList.add(rtOk ? 'ok' : 'bad');
      }
    }
  }

  function applyAlerts(list) {
    var host = $('dashAlerts');
    if (!host) { return; }
    var arr = list || [];
    host.hidden = arr.length === 0;
    host.textContent = '';
    if (!arr.length) { return; }
    var n = document.createElement('span');
    n.className = 'n';
    n.id = 'dashAlertN';
    n.textContent = '⚠️ ' + arr.length + 'টি নজর';
    host.appendChild(n);
    arr.forEach(function (a) {
      var el = document.createElement('a');
      el.className = 'da-' + (a.level || 'info');
      el.href = a.link || '#';
      el.textContent = a.text || '';
      host.appendChild(el);
    });
  }

  function applyQuality(q) {
    if (!q) { return; }
    var score = Number(q.score) || 0;
    setText('qScore', score);
    var ring = $('qRing');
    if (ring) {
      ring.style.setProperty('--p', score);
      ring.className = 'q-ring grade-' + (q.grade || 'D');
    }
    setText('qGrade', (q.grade_label || '') + ' (' + (q.grade || '') + ')');
    var parts = q.parts || {};
    ['photo', 'docs', 'mobile', 'parents', 'addr', 'birth', 'result'].forEach(function (k) {
      var v = Number(parts[k]) || 0;
      setText('qp-' + k + '-n', v + '%');
      setBar('qp-' + k, v);
      var bar = $('qp-' + k);
      if (bar) { bar.className = v < 80 ? 'warn' : ''; }
    });
    var t = q.teachers || {};
    setText('qTeach', (Number(t.score) || 0) + '/১০০');
    setText('qTeachPhoto', t.photo || 0);
    setText('qTeachDocs', t.docs || 0);
  }

  function rowFor(item, isNew) {    var tr = document.createElement('tr');
    tr.setAttribute('data-key', item.key || '');
    if (isNew) { tr.className = 'feed-new'; }

    var td = document.createElement('td');
    td.textContent = item.at || '';
    tr.appendChild(td);

    td = document.createElement('td');
    var a = document.createElement('a');
    a.href = 'student.php?dakhila=' + encodeURIComponent(item.dakhila || '');
    a.textContent = item.dakhila || '';
    td.appendChild(a);
    tr.appendChild(td);

    td = document.createElement('td');
    td.textContent = item.name || '';
    tr.appendChild(td);

    td = document.createElement('td');
    td.textContent = item.class || '';
    tr.appendChild(td);

    td = document.createElement('td');
    td.textContent = item.type || '';
    tr.appendChild(td);

    td = document.createElement('td');
    td.textContent = item.by || '—';
    tr.appendChild(td);

    td = document.createElement('td');
    var b = document.createElement('span');
    b.className = 'badge ' + (item.verified ? 'b-ok' : 'b-wait');
    b.textContent = item.verified ? 'হ্যাঁ' : 'বাকি';
    td.appendChild(b);
    tr.appendChild(td);

    if (isNew) {
      setTimeout(function () { tr.classList.remove('feed-new'); }, 2600);
    }
    return tr;
  }

  function trimFeed() {
    var feed = $('liveFeed');
    if (!feed) { return; }
    var rows = feed.querySelectorAll('tr[data-key]');
    for (var i = 12; i < rows.length; i++) { rows[i].parentNode.removeChild(rows[i]); }
  }

  function applyFeed(items) {
    var feed = $('liveFeed');
    if (!feed) { return; }
    var list = items || [];
    var firstKey = list.length ? (list[0].key || '') : '';

    var empty = $('feedEmpty');
    if (!lastKey && firstKey) {
      // পেজ খালি ছিল, এখন প্রথম আপলোড এল — সব দেখাই
      if (!feed.querySelector('tr[data-key]')) {
        if (empty) { empty.parentNode.removeChild(empty); }
        list.slice().reverse().forEach(function (item) {
          feed.insertBefore(rowFor(item, false), feed.firstChild);
        });
        trimFeed();
        toast('🔔 ' + list.length + ' টি নতুন আপডেট এসেছে', 'ok');
      }
      lastKey = firstKey;
      return;
    }
    if (!firstKey || firstKey === lastKey) { return; }

    var fresh = [];
    for (var i = 0; i < list.length; i++) {
      if ((list[i].key || '') === lastKey) { break; }
      fresh.push(list[i]);
    }
    if (!fresh.length) { lastKey = firstKey; return; }

    if (empty) { empty.parentNode.removeChild(empty); }
    fresh.reverse().forEach(function (item) {
      feed.insertBefore(rowFor(item, true), feed.firstChild);
    });
    trimFeed();
    lastKey = firstKey;
    toast('🔔 ' + fresh.length + ' টি নতুন আপডেট এসেছে', 'ok');
  }

  function tick() {
    if (busy || document.hidden || !auto) { return; }
    busy = true;
    fetch('index.php?format=json&_=' + Date.now(), { credentials: 'same-origin', cache: 'no-store' })
      .then(function (r) {
        if (!r.ok) { throw new Error('HTTP ' + r.status); }
        return r.json();
      })
      .then(function (d) {
        if (!d || !d.ok) { throw new Error('bad payload'); }
        applyKpis(d);
        applyExtra(d);
        applyAlerts(d.alerts);
        applyQuality(d.quality);
        applyFeed(d.activity);
        setText('dashUpdated', 'হালনাগাদ ' + (d.at || ''));
        status('লাইভ', 'on');
      })
      .catch(function () {
        status('সংযোগ ব্যর্থ', 'err');
      })
      .then(function () { busy = false; });
  }

  function schedule() {
    if (timer) { clearInterval(timer); timer = null; }
    if (auto) { timer = setInterval(tick, REFRESH_MS); }
  }

  function connectStream() {
    if (!window.EventSource || stream) { return; }
    try {
      stream = new EventSource('dashboard_stream.php');
      stream.addEventListener('change', function () { tick(); });
    } catch (e) {
      stream = null;
    }
  }

  function closeStream() {
    if (stream) { stream.close(); stream = null; }
  }

  document.addEventListener('DOMContentLoaded', function () {
    var first = document.querySelector('#liveFeed tr[data-key]');
    if (first) { lastKey = first.getAttribute('data-key') || ''; }
    var sw = $('dashAuto');
    try {
      var saved = localStorage.getItem('dash_auto');
      if (saved === '0') { auto = false; }
    } catch (e) {}
    if (sw) {
      sw.checked = auto;
      if (!auto) { status('থামানো', ''); }
      sw.addEventListener('change', function () {
        auto = sw.checked;
        try { localStorage.setItem('dash_auto', auto ? '1' : '0'); } catch (e) {}
        status(auto ? 'লাইভ' : 'থামানো', auto ? 'on' : '');
        schedule();
        if (auto) { connectStream(); tick(); } else { closeStream(); }
      });
    }
    var rf = $('dashRefresh');
    if (rf) {
      rf.addEventListener('click', function () {
        tick();
        toast('↻ হালনাগাদ করা হচ্ছে…', 'ok');
      });
    }
    document.addEventListener('visibilitychange', function () {
      if (!document.hidden && auto) { connectStream(); tick(); }
      if (document.hidden) { closeStream(); }
    });
    schedule();
    if (auto) { connectStream(); }
    // প্রথম পোলে ডেটা মিলিয়ে নেওয়া (KPI-তে সামান্য বিলম্ব হলেও ঠিক)
    setTimeout(tick, 1200);
  });
})();
