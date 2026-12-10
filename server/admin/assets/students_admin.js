/*
 * admin/assets/students_admin.js — ছাত্র-তালিকার লাইভ লেয়ার।
 *
 *   • সার্চ/সিলেক্ট বদলালেই `fragment=rows` এনে টেবিল বদলায় (রিলোড নয়)
 *   • URL replaceState/pushState — শেয়ারযোগ্য
 *   • কুইক-চিপ (ছবি/ডক/মোবাইল/সম্পাদিত) — এক ক্লিকে ফিল্টার
 *   • দাখিলা-তালিকা কপি (`fragment=dakhilas`), লিংক কপি, প্রিন্ট
 *   • পেজার AJAX; ব্যাক বাটনে স্বাভাবিক রিলোড
 */
(function () {
  'use strict';

  var form = document.getElementById('sFilter');
  var results = document.getElementById('sResults');
  var quickInput = document.getElementById('sQuick');
  var chips = document.getElementById('sChips');
  var toastHost = document.getElementById('sToasts');
  if (!form || !results) { return; }

  var bulkForm = document.getElementById('sBulkForm');
  var bulkN = document.getElementById('sBulkN');
  var bulkScope = document.getElementById('sBulkScope');
  var bulkAct = document.getElementById('sBulkAct');
  var classFields = document.getElementById('sClassFields');
  var bulkAll = document.getElementById('sBulkAll');
  var bulkClear = document.getElementById('sBulkClear');
  var targetClass = document.getElementById('sTargetClass');
  var drawer = document.getElementById('sDrawer');
  var drawerBody = document.getElementById('sDrawerBody');
  var currentTotal = parseInt((document.getElementById('sTotal') || {}).textContent || '0', 10) || 0;

  var qTimer = null;

  function toast(msg, kind) {
    if (!toastHost) { return; }
    var t = document.createElement('div');
    t.className = 's-toast ' + (kind || '');
    t.textContent = msg;
    toastHost.appendChild(t);
    setTimeout(function () { if (t.parentNode) { t.parentNode.removeChild(t); } }, kind === 'err' ? 8000 : 4200);
  }

  function params() {
    var p = new URLSearchParams();
    new FormData(form).forEach(function (v, k) {
      if (String(v).trim() !== '') { p.append(k, v); }
    });
    return p;
  }

  function setQuick(q) {
    if (quickInput) { quickInput.value = q; }
    if (chips) {
      chips.querySelectorAll('.s-chip').forEach(function (c) {
        c.classList.toggle('on', (c.getAttribute('data-quick') || '') === q);
      });
    }
  }

  function setMeta(meta) {
    var shown = document.getElementById('sShown');
    var total = document.getElementById('sTotal');
    var page = document.getElementById('sPage');
    if (shown) { shown.textContent = meta.shown; }
    if (total) { total.textContent = meta.total; }
    if (page) { page.textContent = 'পৃষ্ঠা ' + meta.page + '/' + meta.pages; }
    currentTotal = parseInt(meta.total, 10) || 0;
    results.setAttribute('data-total', meta.total);
    updateBulk();
  }

  function selectedCount() {
    return results.querySelectorAll('.s-chk:checked').length;
  }

  function updateBulk() {
    if (!bulkForm) { return; }
    var all = !!(bulkAll && bulkAll.checked);
    var n = all ? currentTotal : selectedCount();
    if (bulkN) { bulkN.textContent = n; }
    if (bulkScope) { bulkScope.value = all ? 'filtered' : 'selected'; }
    bulkForm.hidden = n === 0;
    if (classFields) {
      classFields.hidden = !(bulkAct && bulkAct.value === 'bulk_class');
    }
  }

  function bindHeader() {
    var h = results.querySelector('#sChkAll');
    if (!h) { return; }
    h.checked = false;
    h.addEventListener('change', function () {
      results.querySelectorAll('.s-chk').forEach(function (c) { c.checked = h.checked; });
      updateBulk();
    });
  }

  function columnPrefs() {
    var hidden = [];
    try { hidden = JSON.parse(localStorage.getItem('s_cols') || '[]'); } catch (e) {}
    return Array.isArray(hidden) ? hidden : [];
  }

  function applyViewPrefs() {
    var hidden = columnPrefs();
    var set = {};
    hidden.forEach(function (c) { set[c] = 1; });
    results.querySelectorAll('.s-table [data-col]').forEach(function (el) {
      el.style.display = set[el.getAttribute('data-col')] ? 'none' : '';
    });
    var dense = false;
    try { dense = localStorage.getItem('s_dense') === '1'; } catch (e) {}
    results.querySelectorAll('.s-table').forEach(function (t) {
      t.classList.toggle('compact', dense);
    });
    var btn = document.getElementById('sDense');
    if (btn) {
      btn.textContent = dense ? 'স্বাভাবিক' : 'ঘন';
      btn.setAttribute('aria-pressed', dense ? 'true' : 'false');
    }
    var pop = document.getElementById('sColsPop');
    if (pop) {
      pop.querySelectorAll('input[data-col]').forEach(function (cb) {
        cb.checked = !set[cb.getAttribute('data-col')];
      });
    }
  }

  function closeDrawer() {
    if (!drawer) { return; }
    drawer.hidden = true;
    document.body.style.overflow = '';
    if (drawerBody) { drawerBody.innerHTML = ''; }
  }

  function openDrawer(dakhila) {
    if (!drawer || !drawerBody) { return; }
    drawerBody.innerHTML = '<div class="sp-empty">লোড হচ্ছে…</div>';
    drawer.hidden = false;
    document.body.style.overflow = 'hidden';
    fetch('students.php?fragment=profile&dakhila=' + encodeURIComponent(dakhila),
          { credentials: 'same-origin', cache: 'no-store' })
      .then(function (r) { if (!r.ok) { throw new Error('HTTP ' + r.status); } return r.text(); })
      .then(function (html) { drawerBody.innerHTML = html; })
      .catch(function () {
        drawerBody.innerHTML = '<div class="sp-empty">প্রোফাইল আনতে ব্যর্থ — আবার চেষ্টা করুন।</div>';
      });
  }

  function load(url, historyUrl, push) {
    results.classList.add('loading');
    fetch(url, { credentials: 'same-origin', cache: 'no-store' })
      .then(function (r) {
        if (!r.ok) { throw new Error('HTTP ' + r.status); }
        return r.text();
      })
      .then(function (html) {
        results.innerHTML = html;
        var m = /<!--META:(\{.*?\})-->/.exec(html);
        if (m) { try { setMeta(JSON.parse(m[1])); } catch (e) {} }
        results.classList.remove('loading');
        if (historyUrl) {
          if (push) { history.pushState(null, '', historyUrl); }
          else { history.replaceState(null, '', historyUrl); }
        }
        if (bulkForm) {
          bulkForm.action = historyUrl || window.location.href;
          bulkForm.hidden = true;
        }
        if (bulkAll) { bulkAll.checked = false; }
        if (bulkAct) { bulkAct.value = ''; }
        bindHeader();
        updateBulk();
        applyViewPrefs();
      })
      .catch(function () {
        results.classList.remove('loading');
        toast('তালিকা আনতে ব্যর্থ — আবার চেষ্টা করুন', 'err');
      });
  }

  function loadForm(push) {
    var p = params();
    var full = 'students.php' + (p.toString() ? '?' + p.toString() : '');
    p.set('fragment', 'rows');
    load('students.php?' + p.toString(), full, push);
  }

  form.addEventListener('submit', function (e) {
    e.preventDefault();
    loadForm(true);
  });

  form.querySelectorAll('select').forEach(function (s) {
    s.addEventListener('change', function () {
      var name = s.getAttribute('name') || '';
      if (name === 'docs' || name === 'missing') { setQuick(''); }
      loadForm(true);
    });
  });

  var q = form.querySelector('input[name=q]');
  if (q) {
    q.addEventListener('input', function () {
      clearTimeout(qTimer);
      qTimer = setTimeout(function () { loadForm(false); }, 350);
    });
  }
  var fa = form.querySelector('input[name=father]');
  if (fa) {
    fa.addEventListener('input', function () {
      clearTimeout(qTimer);
      qTimer = setTimeout(function () { loadForm(false); }, 350);
    });
  }

  if (chips) {
    chips.addEventListener('click', function (e) {
      var a = e.target.closest ? e.target.closest('a[data-quick]') : null;
      if (!a) { return; }
      e.preventDefault();
      var qk = a.getAttribute('data-quick') || '';
      setQuick(qk);
      // চিপ বদলালে docs/missing সিলেক্ট আগের ফিল্টার ধরে রাখে না
      var ds = form.querySelector('select[name=docs]');
      var ms = form.querySelector('select[name=missing]');
      if (ds) { ds.value = ''; }
      if (ms) { ms.value = ''; }
      loadForm(true);
    });
  }

  results.addEventListener('click', function (e) {
    var a = e.target.closest ? e.target.closest('a[data-frag]') : null;
    if (a) {
      e.preventDefault();
      load(a.getAttribute('data-frag'), a.getAttribute('href'), true);
    }
  });

  window.addEventListener('popstate', function () { window.location.reload(); });

  function copyText(txt, okMsg) {
    var done = function () { toast(okMsg || 'কপি হয়েছে', 'ok'); };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(txt).then(done, function () { fallback(txt, done); });
    } else { fallback(txt, done); }
  }
  function fallback(txt, done) {
    var ta = document.createElement('textarea');
    ta.value = txt; ta.style.position = 'fixed'; ta.style.opacity = '0';
    document.body.appendChild(ta); ta.select();
    try { document.execCommand('copy'); done(); } catch (e) { toast('কপি ব্যর্থ', 'err'); }
    document.body.removeChild(ta);
  }

  var cd = document.getElementById('sCopyDakhila');
  if (cd) {
    cd.addEventListener('click', function () {
      var p = params();
      p.set('fragment', 'dakhilas');
      cd.disabled = true;
      fetch('students.php?' + p.toString(), { credentials: 'same-origin', cache: 'no-store' })
        .then(function (r) { return r.text(); })
        .then(function (txt) {
          var rows = txt.split('\n').map(function (s) { return s.trim(); }).filter(Boolean);
          if (!rows.length) { toast('এই ফিল্টারে কোনো দাখিলা নেই', 'err'); }
          else { copyText(rows.join('\n'), '📋 ' + rows.length + ' টি দাখিলা কপি হয়েছে'); }
        })
        .catch(function () { toast('দাখিলা আনতে ব্যর্থ', 'err'); })
        .then(function () { cd.disabled = false; });
    });
  }

  var cl = document.getElementById('sCopyLink');
  if (cl) {
    cl.addEventListener('click', function () {
      copyText(window.location.href, '🔗 ফিল্টার-লিংক কপি হয়েছে');
    });
  }
  var pr = document.getElementById('sPrint');
  if (pr) { pr.addEventListener('click', function () { window.print(); }); }

  results.addEventListener('change', function (e) {
    if (e.target && e.target.classList && e.target.classList.contains('s-chk')) {
      updateBulk();
    }
  });
  if (bulkAll) {
    bulkAll.addEventListener('change', function () {
      if (bulkAll.checked) {
        results.querySelectorAll('.s-chk').forEach(function (c) { c.checked = false; });
      }
      updateBulk();
    });
  }
  if (bulkAct) { bulkAct.addEventListener('change', updateBulk); }
  if (bulkClear) {
    bulkClear.addEventListener('click', function () {
      results.querySelectorAll('.s-chk').forEach(function (c) { c.checked = false; });
      if (bulkAll) { bulkAll.checked = false; }
      if (bulkAct) { bulkAct.value = ''; }
      updateBulk();
    });
  }
  if (bulkForm) {
    bulkForm.addEventListener('submit', function (e) {
      e.preventDefault();
      var act = bulkAct ? bulkAct.value : '';
      if (!act) { toast('প্রথমে কাজ বাছুন', 'err'); return; }
      if (act === 'bulk_class' && (!targetClass || targetClass.value === '')) {
        toast('লক্ষ্য শ্রেণি বাছুন', 'err');
        return;
      }
      var all = !!(bulkAll && bulkAll.checked);
      var n = all ? currentTotal : selectedCount();
      if (!n) { toast('কোনো ছাত্র নির্বাচিত নয়', 'err'); return; }
      var label = {
        bulk_class: 'শ্রেণি/ফরিক পরিবর্তন',
        bulk_verify: 'ডক যাচাইকৃত চিহ্নিত',
        bulk_unverify: 'ডক যাচাই বাতিল',
        bulk_recount: 'ডক-হিসাব রিফ্রেশ',
        bulk_csv: 'CSV ডাউনলোড',
      }[act] || act;
      var who = all ? ('সব ফিল্টার — ' + n + ' জন') : (n + ' জন');
      if (act === 'bulk_csv') {
        if (!window.confirm(who + '-এর CSV ডাউনলোড হবে। নিশ্চিত?')) { return; }
        bulkForm.submit();
        return;
      }
      if (!window.confirm(who + '-এর ' + label + ' করা হবে। নিশ্চিত?')) { return; }
      bulkForm.submit();
    });
  }

  document.addEventListener('click', function (e) {
    var qb = e.target.closest ? e.target.closest('.s-quick') : null;
    if (qb) {
      e.preventDefault();
      openDrawer(qb.getAttribute('data-dakhila') || '');
      return;
    }
    if (e.target.closest && e.target.closest('[data-sclose]')) {
      closeDrawer();
      return;
    }
    var tr = e.target.closest ? e.target.closest('tr.s-rowlink') : null;
    if (tr && !(e.target.closest('a,button,input,label,select,textarea'))) {
      openDrawer(tr.getAttribute('data-dakhila') || '');
    }
  });
  document.addEventListener('keydown', function (e) {
    if (e.key === 'Escape' && drawer && !drawer.hidden) { closeDrawer(); }
  });

  var colsPop = document.getElementById('sColsPop');
  if (colsPop) {
    colsPop.querySelectorAll('input[data-col]').forEach(function (cb) {
      cb.addEventListener('change', function () {
        var hidden = [];
        colsPop.querySelectorAll('input[data-col]').forEach(function (x) {
          if (!x.checked) { hidden.push(x.getAttribute('data-col')); }
        });
        try { localStorage.setItem('s_cols', JSON.stringify(hidden)); } catch (e) {}
        applyViewPrefs();
      });
    });
  }
  var denseBtn = document.getElementById('sDense');
  if (denseBtn) {
    denseBtn.addEventListener('click', function () {
      var d = false;
      try { d = localStorage.getItem('s_dense') === '1'; } catch (e) {}
      try { localStorage.setItem('s_dense', d ? '0' : '1'); } catch (e) {}
      applyViewPrefs();
    });
  }

  bindHeader();
  updateBulk();
  applyViewPrefs();

  document.addEventListener('keydown', function (e) {
    var tag = (e.target && e.target.tagName || '').toLowerCase();
    var typing = tag === 'input' || tag === 'textarea' || tag === 'select';
    if (e.key === '/' && !typing) {
      e.preventDefault();
      var s = form.querySelector('input[name=q]');
      if (s) { s.focus(); s.select(); }
    }
  });
})();
