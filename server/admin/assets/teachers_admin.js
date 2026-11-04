/*
 * admin/assets/teachers_admin.js — শিক্ষক-তালিকার লাইভ লেয়ার।
 *
 *   • ফিল্টার/সার্চ/চিপ বদলালেই `fragment=rows` এনে টেবিল বদলায় (পেজ রিলোড নয়)
 *   • URL replaceState/pushState — লিংক শেয়ারযোগ্য
 *   • পেজারও একইভাবে AJAX; ব্যাক বাটনে স্বাভাবিক রিলোড
 *   • ফোন-তালিকা কপি (`fragment=phones`), লিংক কপি, প্রিন্ট
 *   • লাইটবক্স (delegated — লাইভ-রিফ্রেশের পরও কাজ করে)
 *
 * কোনো ফ্রেমওয়ার্ক নেই; সব টেক্সট textContent-এ (XSS-নিরাপদ)।
 */
(function () {
  'use strict';

  var form = document.getElementById('tFilter');
  var results = document.getElementById('tResults');
  var flagInput = document.getElementById('tFlag');
  var chips = document.getElementById('tChips');
  var toastHost = document.getElementById('tToasts');
  if (!form || !results) { return; }

  var qTimer = null;

  function toast(msg, kind) {
    if (!toastHost) { return; }
    var t = document.createElement('div');
    t.className = 't-toast ' + (kind || '');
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

  function setMeta(meta) {
    var shown = document.getElementById('tShown');
    var total = document.getElementById('tTotal');
    var page = document.getElementById('tPage');
    if (shown) { shown.textContent = meta.shown; }
    if (total) { total.textContent = meta.total; }
    if (page) { page.textContent = 'পৃষ্ঠা ' + meta.page + '/' + meta.pages; }
    results.setAttribute('data-total', meta.total);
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
      })
      .catch(function () {
        results.classList.remove('loading');
        toast('তালিকা আনতে ব্যর্থ — আবার চেষ্টা করুন', 'err');
      });
  }

  function loadForm(push) {
    var p = params();
    var full = 'teachers.php' + (p.toString() ? '?' + p.toString() : '');
    p.set('fragment', 'rows');
    load('teachers.php?' + p.toString(), full, push);
  }

  form.addEventListener('submit', function (e) {
    e.preventDefault();
    loadForm(true);
  });
  form.querySelectorAll('select').forEach(function (s) {
    s.addEventListener('change', function () { loadForm(true); });
  });
  var q = form.querySelector('input[name=q]');
  if (q) {
    q.addEventListener('input', function () {
      clearTimeout(qTimer);
      qTimer = setTimeout(function () { loadForm(false); }, 350);
    });
  }

  if (chips) {
    chips.addEventListener('click', function (e) {
      var a = e.target.closest ? e.target.closest('a[data-flag]') : null;
      if (!a) { return; }
      e.preventDefault();
      if (flagInput) { flagInput.value = a.getAttribute('data-flag') || ''; }
      chips.querySelectorAll('.t-chip').forEach(function (c) {
        c.classList.toggle('on', c === a);
      });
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

  var cp = document.getElementById('tCopyPhones');
  if (cp) {
    cp.addEventListener('click', function () {
      var p = params();
      p.set('fragment', 'phones');
      cp.disabled = true;
      fetch('teachers.php?' + p.toString(), { credentials: 'same-origin', cache: 'no-store' })
        .then(function (r) { return r.text(); })
        .then(function (txt) {
          var nums = txt.split('\n').map(function (s) { return s.trim(); }).filter(Boolean);
          if (!nums.length) { toast('এই ফিল্টারে কোনো নম্বর নেই', 'err'); }
          else { copyText(nums.join('\n'), '📱 ' + nums.length + ' টি নম্বর কপি হয়েছে'); }
        })
        .catch(function () { toast('নম্বর আনতে ব্যর্থ', 'err'); })
        .then(function () { cp.disabled = false; });
    });
  }

  var cl = document.getElementById('tCopyLink');
  if (cl) {
    cl.addEventListener('click', function () {
      copyText(window.location.href, '🔗 ফিল্টার-লিংক কপি হয়েছে');
    });
  }
  var pr = document.getElementById('tPrint');
  if (pr) { pr.addEventListener('click', function () { window.print(); }); }

  /* ------------------------------------------------------ লাইটবক্স ---- */
  var box = document.getElementById('tlightbox');
  var current = null;
  if (box) {
    var img = box.querySelector('.lb-img');
    var nm = box.querySelector('.lb-name');
    var mt = box.querySelector('.lb-meta');
    var dc = box.querySelector('.lb-docs');
    var dl = box.querySelector('.lb-dl');
    var DOC = { VOTER_ID: 'ভোটার আইডি', FORM: 'ফরম' };

    var close = function () {
      box.hidden = true;
      document.body.style.overflow = '';
      img.src = '';
      current = null;
    };
    var open = function (btn) {
      current = btn;
      img.src = btn.getAttribute('data-big') || btn.getAttribute('data-src');
      nm.textContent = btn.getAttribute('data-name') || '';
      var meta = [];
      var dept = btn.getAttribute('data-dept') || '';
      var desig = btn.getAttribute('data-desig') || '';
      var uid = btn.getAttribute('data-uid') || '';
      var cls = btn.getAttribute('data-class') || '';
      var fr = btn.getAttribute('data-forik') || '';
      var mob = btn.getAttribute('data-mobile') || '';
      var at = btn.getAttribute('data-at') || '';
      var by = btn.getAttribute('data-by') || '';
      if (dept) { meta.push(dept); }
      if (desig) { meta.push(desig); }
      if (uid) { meta.push('UID ' + uid); }
      if (cls) { meta.push(cls); }
      if (fr) { meta.push('ফরিক ' + fr); }
      if (mob) { meta.push(mob); }
      if (at) { meta.push('ছবি: ' + at); }
      if (by) { meta.push('তুলেছেন: ' + by); }
      mt.textContent = meta.join(' · ');
      var docs = (btn.getAttribute('data-docs') || '').split(',').filter(function (x) { return x; });
      dc.textContent = '';
      docs.forEach(function (d, idx) {
        if (idx) { dc.appendChild(document.createTextNode(' · ')); }
        var a = document.createElement('a');
        a.className = 'dl';
        a.target = '_blank'; a.rel = 'noopener';
        a.href = 'teacher_doc.php?class_name=' + encodeURIComponent(cls)
               + '&forik=' + encodeURIComponent(fr) + '&doc_type=' + encodeURIComponent(d) + '&raw=1';
        a.textContent = DOC[d] || d;
        dc.appendChild(a);
      });
      dl.href = btn.getAttribute('data-big') || btn.getAttribute('data-src');
      box.hidden = false;
      document.body.style.overflow = 'hidden';
    };

    document.addEventListener('click', function (e) {
      var btn = e.target.closest ? e.target.closest('.js-preview') : null;
      if (btn) { open(btn); }
    });
    box.querySelector('.lb-close').addEventListener('click', close);
    box.querySelector('.lb-cls').addEventListener('click', close);
    box.addEventListener('click', function (e) { if (e.target === box) { close(); } });
    document.addEventListener('keydown', function (e) {
      if (e.key === 'Escape' && !box.hidden) { close(); }
    });
    var lbc = document.getElementById('lbCopy');
    if (lbc) {
      lbc.addEventListener('click', function () {
        if (!current) { return; }
        var txt = (current.getAttribute('data-name') || '') + '\n'
                + (current.getAttribute('data-class') || '') + ' · ফরিক '
                + (current.getAttribute('data-forik') || '') + '\n'
                + (current.getAttribute('data-mobile') || '');
        copyText(txt, '📋 শিক্ষকের তথ্য কপি হয়েছে');
      });
    }
  }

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
