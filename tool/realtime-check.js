#!/usr/bin/env node
/**
 * tool/realtime-check.js — P২ রিয়েলটাইম গেট (T-৩/T-৭ এর লাইভ রূপ)।
 *
 * প্রস্তুতি:
 *   php tool/chat-test-users.php          # (A,B,C) — থাকলে আবার লাগে না
 *   php tool/chat-test-users.php --dump-tokens
 *   node tool/realtime-server/server.js --api-base http://127.0.0.1/Jamiatussunnah_apps &
 *   node tool/realtime-check.js
 *
 * F1 — HTTPS/`wss://` টানেল মাপতে (Apache mod_proxy_wstunnel চালুর পর):
 *   WS_URL=wss://127.0.0.1/Jamiatussunnah_apps/ws/ node tool/realtime-check.js
 *   (CA পিন: tool/lan-tls/dakhila-lan-ca.crt · /health সরাসরি ৮০৯০-তেই যায়)
 *
 * মাপা হয়: health, ready/auth, presence যোগ-বিয়োগ, বার্তা-নোটিফিকেশনের
 * ল্যাটেন্সি (৫ বার), typing রিলে, আর **NOT_MEMBER** (C অন্যের কথোপকথনে
 * subscribe করতে পারবে না), কল-সিগন্যালের গন্তব্য-রাউটিং — **সাবস্ক্রাইবার-শূন্য
 * নতুন কথোপকথনেও রিং পৌঁছায়** (R13) ও গন্তব্য অফলাইন হলে প্রেরক নোটিশ পায় (R15)।
 *
 * পরের স্তরগুলো ফাইলের ভেতরে এক-এক করে ব্যাখ্যাত: R১৮ ফ্লাড-লিমিট, R২১/R২২
 * রিং-অ্যাক, R২৩ গ্রুপে নজর `call_id:to`-ধরে, R২৪ Doze-হার্টবিট, R২৫ রিং-আগে
 * লাইভনেস প্রোব, R২৬/R২৭ ইন-ব্যান্ড auth ও অ-অনুমোদিত সকেট-টাইমআউট, R২৮
 * সংশোধন/রি-কলের নোটিশ, **R২৯/R২৯b — HTTP-আউটবক্সে (`call_signal_send.php`)
 * লেখা ডাক ws-ডাকিনীকে পৌঁছায় ও নজর-ব্যবস্থা চালায়** (টাস্ক #৯০/#৯১)।
 */
'use strict';
const fs = require('fs');
const path = require('path');
const http = require('http');
const crypto = require('crypto');
const net = require('net');
const tls = require('tls');

const API = process.env.API_BASE || 'http://127.0.0.1/Jamiatussunnah_apps';
const WS = process.env.WS_URL || 'ws://127.0.0.1:8090/';
const tokens = JSON.parse(fs.readFileSync(path.join(__dirname, '.chat-tokens.json'), 'utf8'));
const A = tokens['chat_a_test@invalid.local'];
const B = tokens['chat_b_test@invalid.local'];
const C = tokens['chat_c_test@invalid.local'];
if (!A || !B || !C) { console.log('SETUP FAIL টোকেন ফাইলে A/B/C তিনজনই নেই'); process.exit(1); }

let fails = 0;
const gate = (id, what, ok, got) => {
  console.log(id.padEnd(9) + (ok ? 'PASS ' : 'FAIL ') + what.padEnd(38) + '| ' + got);
  if (!ok) fails++;
};
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// --------------------------------------------------------- সরল WS ক্লায়েন্ট
function connect(token, hd = {}, opts = {}) {
  return new Promise((resolve, reject) => {
    const u = new URL(WS);
    const key = crypto.randomBytes(16).toString('base64');
    const port = parseInt(u.port || (u.protocol === 'wss:' ? 443 : 80), 10);
    // F1: `wss://` মানে Apache-র মধ্য দিয়ে টানেল (mod_proxy_wstunnel) — TLS
    // ভেতরে, Node ব্যাকএন্ড ১২৭.0.0.1:8090। CA পিন করা হয় LAN সার্টিফিকেটের।
    const secure = u.protocol === 'wss:';
    let sock;
    if (secure) {
      const caFile = path.join(__dirname, 'lan-tls', 'dakhila-lan-ca.crt');
      const isIp = /^\d+\.\d+\.\d+\.\d+$/.test(u.hostname);
      if (!fs.existsSync(caFile)) {
        return reject(new Error('CA নেই: ' + caFile + ' (tool/lan-tls দেখুন)'));
      }
      sock = tls.connect({
        host: u.hostname, port,
        servername: isIp ? undefined : u.hostname,
        ca: fs.readFileSync(caFile),
      });
    } else {
      sock = net.connect(port, u.hostname);
    }
    const handlers = [];
    const inbox = [];           // wait() ডাকার আগে-আসা বার্তা এখানে জমে
    let up = false, buf = Buffer.alloc(0);
    sock.on('error', reject);
    const open = () => {
      // R১৯-এর জন্য ঐচ্ছিক হেডার (যেমন `Origin`) — ব্রাউজার যা পাঠায় তাই নকল করা
      const extra = Object.entries(hd || {})
        .map(([k, v]) => `${k}: ${v}\r\n`).join('');
      // R২৬: `opts.inBand` দিলে হেডারে টোকেন **যায় না** (ব্রাউজার পারে না) —
      // গেট নিজেই প্রথম বার্তায় `{type:'auth', token}` পাঠাবে।
      const authLine = opts.inBand ? '' : `Authorization: Bearer ${token}\r\n`;
      sock.write(`GET ${u.pathname || '/'} HTTP/1.1\r\nHost: ${u.host}\r\n`
        + 'Upgrade: websocket\r\nConnection: Upgrade\r\n'
        + `Sec-WebSocket-Key: ${key}\r\nSec-WebSocket-Version: 13\r\n`
        + authLine + extra + '\r\n');
    };
    sock.on(secure ? 'secureConnect' : 'connect', open);
    sock.on('data', (chunk) => {
      buf = Buffer.concat([buf, chunk]);
      if (!up) {
        const i = buf.indexOf('\r\n\r\n');
        if (i < 0) return;
        const head = buf.subarray(0, i).toString();
        if (!/101/.test(head)) { reject(new Error('no 101: ' + head.split('\r\n')[0])); return; }
        up = true; buf = buf.subarray(i + 4);
      }
      for (;;) {
        if (buf.length < 2) return;
        const len0 = buf[1] & 0x7f;
        let off = 2, len = len0;
        if (len0 === 126) { if (buf.length < 4) return; len = buf.readUInt16BE(2); off = 4; }
        else if (len0 === 127) { if (buf.length < 10) return; len = Number(buf.readBigUInt64BE(2)); off = 10; }
        if (buf.length < off + len) return;
        const op = buf[0] & 0x0f;
        const payload = buf.subarray(off, off + len);
        buf = buf.subarray(off + len);
        if (op === 8) { api.closed = true; return; }        // close
        if (op === 9) {
          // R২৪: `noWsPong` সত্যি হলে পং দেওয়া থামে — Doze-ফোনের অনুকরণ
          if (api.noWsPong) continue;
          // RFC 6455: সার্ভারের PING-এ **PONG ফেরত দিতেই হয়**। না দিলে সার্ভার
          // দুই পিং-চক্রে (~১৫ সে., PING_MS=৫০০০/ALIVE_MS=১০০০০-এর পর) সকেটটি
          // 'মৃত' ধরে presence থেকে নামিয়ে দেয় — ২০২৬-১১-০৩-এ R১৬ এতেই
          // ভেঙেছিল (প্রোডাকশনে Dart `web_socket_channel` ও ব্রাউজার নিজেই পং
          // দেয়, তাই ত্রুটিটি গেট-ক্লায়েন্টের নিজস্ব)।
          try {
            const pl = Buffer.from(payload);
            const mk = crypto.randomBytes(4);
            const hd = Buffer.alloc(2); hd[0] = 0x8a; hd[1] = 0x80 | pl.length;
            const mm = Buffer.allocUnsafe(pl.length);
            for (let i = 0; i < pl.length; i++) mm[i] = pl[i] ^ mk[i & 3];
            sock.write(Buffer.concat([hd, mk, mm]));
          } catch (_) { /* সকেট ইতিমধ্যে বন্ধ */ }
          continue;
        }
        if (len && op === 1) {
          let obj = null;
          try { obj = JSON.parse(payload.toString('utf8')); } catch (_) { }
          if (obj) { inbox.push(obj); handlers.forEach((h) => h(obj)); }
        }
      }
    });
    const api = {
      sock,
      noWsPong: false,   // R২৪: গেট চাইলে নিজে থেকে ws-PONG বন্ধ করে
      on(fn) { handlers.push(fn); },
      wait(type, ms = 3000) {
        return new Promise((res, rej) => {
          const hit = inbox.findIndex((m) => m.type === type);
          if (hit >= 0) return res(inbox.splice(hit, 1)[0]);   // আগে-আসাটা ব্যবহার
          const to = setTimeout(() => rej(new Error('timeout ' + type)), ms);
          handlers.push(function h(m) {
            const i = inbox.indexOf(m);
            if (m.type === type) { if (i >= 0) inbox.splice(i, 1); clearTimeout(to); res(m); }
          });
        });
      },
      waitFor(pred, ms = 3000) {
        return new Promise((res, rej) => {
          const hit = inbox.findIndex(pred);
          if (hit >= 0) return res(inbox.splice(hit, 1)[0]);
          const to = setTimeout(() => rej(new Error('no-match')), ms);
          handlers.push((m) => {
            if (pred(m)) {
              const i = inbox.indexOf(m);
              if (i >= 0) inbox.splice(i, 1);
              clearTimeout(to); res(m);
            }
          });
        });
      },
      // সময়-মাপের গেটে (R১৬) **ব্যাকলগ চলে না**: আগে-আসা presence ফ্রেমে
      // নতুন ইউজারটিই থাকে না, তাই `waitFor`instantly মিলিয়ে false-PASS দিত
      // (মাপা: wss-রানে `ms=0`)। এটি শুধু *এর পরে* আসা ফ্রেম দেখে।
      waitNew(pred, ms = 3000) {
        return new Promise((res, rej) => {
          const to = setTimeout(() => rej(new Error('no-new-match')), ms);
          const h = (m) => {
            if (!pred(m)) return;
            clearTimeout(to);
            const i = inbox.indexOf(m);
            if (i >= 0) inbox.splice(i, 1);
            const j = handlers.indexOf(h);
            if (j >= 0) handlers.splice(j, 1);
            res(m);
          };
          handlers.push(h);
        });
      },
      send(obj) {
        const payload = Buffer.from(JSON.stringify(obj));
        const len = payload.length;
        let header;
        if (len < 126) { header = Buffer.alloc(2); header[1] = 0x80 | len; }
        else if (len < 65536) { header = Buffer.alloc(4); header[1] = 0x80 | 126; header.writeUInt16BE(len, 2); }
        else { header = Buffer.alloc(10); header[1] = 0x80 | 127; header.writeBigUInt64BE(BigInt(len), 2); }
        header[0] = 0x81; // FIN + TEXT
        const mask = crypto.randomBytes(4);
        const masked = Buffer.allocUnsafe(len);
        for (let i = 0; i < len; i++) masked[i] = payload[i] ^ mask[i & 3];
        sock.write(Buffer.concat([header, mask, masked]));
      },
      close() {
        try {
          const mask = crypto.randomBytes(4);
          const f = Buffer.alloc(6);
          f[0] = 0x88; f[1] = 0x80; mask.copy(f, 2);
          sock.write(f); sock.end();
        } catch (_) { }
        try { sock.destroy(); } catch (_) { }
      },
      // P২.৩ গেট (R১৬): close ফ্রেম না পাঠিয়ে RST — সার্ভারকে 'মৃত সকেট'
      // কত তাড়াতাড়ি presence থেকে নামাতে হয় তা মাপার জন্য
      hardClose() {
        try { if (sock.resetAndDestroy) sock.resetAndDestroy(); else sock.destroy(); } catch (_) { }
      },
    };
    // TLS হ্যান্ডশেক (wss) সাধারণ TCP-এর চেয়ে ধীর — ৪ সেকেন্ড
    setTimeout(() => (up ? resolve(api) : reject(new Error('handshake-timeout'))), 4000);
  });
}

function rest(pathname, body, token) {
  return new Promise((resolve, reject) => {
    const u = new URL(API + pathname);
    const payload = JSON.stringify(body);
    const req = http.request({
      hostname: u.hostname, path: u.pathname + u.search, method: 'POST',
      headers: {
        'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(payload),
        ...(token ? { Authorization: 'Bearer ' + token } : {}),
      },
    }, (res) => {
      let d = ''; res.on('data', (c) => d += c);
      res.on('end', () => { let j = null; try { j = JSON.parse(d); } catch (_) { } resolve({ status: res.statusCode, json: j }); });
    });
    req.on('error', reject); req.setTimeout(6000, () => req.destroy(new Error('timeout')));
    req.write(payload); req.end();
  });
}
function getJson(pathname) {
  return new Promise((resolve, reject) => {
    http.get(API.replace('http://', 'http://') + pathname, (res) => {
      let d = ''; res.on('data', (c) => d += c);
      res.on('end', () => { try { resolve(JSON.parse(d)); } catch (_) { resolve(null); } });
    }).on('error', reject).setTimeout(4000, function () { this.destroy(); });
  });
}

(async () => {
  // R1 — /health (ws সার্ভারের নিজস্ব HTTP)
  // nB: `wss://` মানে Apache টানেল — টানেলের ভেতর /health নেই (শুধু /ws),
  // তাই স্বাস্থ্য-চেক সর্বদা Node-র সরাসরি ৮০৯০-তেই যায়।
  const wsHost = (() => { try { return new URL(WS).hostname; } catch (_) { return '127.0.0.1'; } })();
  const healthUrl = (WS.startsWith('wss:') || WS.startsWith('https:'))
    ? ('http://' + wsHost + ':8090/health')
    : (WS.replace(/^ws:/, 'http:').replace(/\/$/, '') + '/health');
  console.log('transport = ' + WS + '   health = ' + healthUrl);
  const h1 = await new Promise((res) => {
    http.get(healthUrl, (r) => { let d = ''; r.on('data', (c) => d += c); r.on('end', () => { try { res(JSON.parse(d)); } catch (_) { res(null); } }); })
      .on('error', () => res(null));
  });
  gate('R1', '/health JSON', !!h1 && h1.ok === true, JSON.stringify(h1));
  if (!h1 || !h1.ok) { console.log('সার্ভার চালু নয় — node tool/realtime-server/server.js'); process.exit(1); }

  // R0 — **টোকেন-ফাইল তাজা?** `tool/.chat-tokens.json`-এ আগের রানের পুরোনো
  // টোকেন থাকতে পারে (ইউজার CASCADE-এ মুছে গেলেও ফাইলটি থাকে)। তাহলে ঠিক
  // `connect()`-এর `wait('ready')` টাইমআউট হত আর পুরো স্যুট `CHECK_ERROR timeout
  // ready`-এ ভাসত — কারণ বুঝা যেত না কোথায় গোলোযোগ (মাপা ২০২৬-১১-০৪)।
  // তাই WS-এর আগেই একটি REST কল দিয়ে টোকেন যাচাই, আর পরিষ্কার বার্তা।
  const t0 = await rest('/api/conversations_list.php', {}, A.token);
  gate('R0', 'টোকেন ফাইল তাজা (REST 200)', t0.status === 200,
    'HTTP ' + t0.status + ' — ' + (t0.status === 401
      ? 'পুরোনো টোকেন: php tool/chat-test-users.php && php tool/chat-test-users.php extra'
        + ' && php tool/chat-test-users.php --dump-tokens'
      : JSON.stringify(t0.json).slice(0, 60)));
  if (t0.status !== 200) { process.exit(1); }

  // A ও B কানেক্ট (auth PHP-তেই)
  const a = await connect(A.token);
  const ra = await a.wait('ready');
  gate('R2', 'A ready + conversations[]', ra.user_id === A.id && Array.isArray(ra.conversations),
    'user=' + String(ra.user_id).slice(0, 8) + ' convs=' + ra.conversations.length);

  const b = await connect(B.token);
  const rb = await b.wait('ready');
  gate('R3', 'B ready', rb.user_id === B.id, 'user=' + String(rb.user_id).slice(0, 8));

  // presence: B কানেক্টের পর A-কে জানানো হয়। A-এর নিজের snapshot (B-এর
  // আগে-আসা) প্রথমে আসতে পারে — তাই যে-স্ন্যাপশটে B আছে সেটিই অপেক্ষা করা হয়।
  let presenceSeen = null;
  for (let i = 0; i < 25 && !presenceSeen; i++) {
    const p = await a.wait('presence', 1200).catch(() => null);
    if (p && (p.online || []).some((x) => x.user_id === B.id)) presenceSeen = p;
  }
  gate('R4', 'presence-এ B দেখায়', !!presenceSeen,
    presenceSeen ? 'online=' + presenceSeen.online.length : 'কখনো B এল না');

  // ১-to-১ কথোপকথন REST-এ খোলা হয় (লেখা সব PHP-র)
  const open = await rest('/api/conversations_open.php', { peer_user_id: B.id }, A.token);
  const conv = open.json && open.json.conversation && open.json.conversation.id;
  gate('R5', 'conversation খোলা (REST)', !!conv, 'conv=' + conv);
  a.send({ type: 'subscribe', conv });
  b.send({ type: 'subscribe', conv });
  await a.wait('subscribed', 3000); await b.wait('subscribed', 3000);

  // R6 — ল্যাটেনসি: ৫টি বার্তা পাঠিয়ে B-তে পৌঁছানোর সময় মাপা
  const lat = [];
  for (let i = 0; i < 5; i++) {
    const t0 = Date.now();
    const recv = b.wait('message:new', 5000);
    await rest('/api/messages_send.php',
      { conversation_id: conv, client_msg_id: crypto.randomUUID(), body: 'realtime-' + i }, A.token);
    await recv;
    lat.push(Date.now() - t0);
  }
  const sorted = [...lat].sort((x, y) => x - y);
  const p95 = sorted[sorted.length - 1];
  gate('R6', 'বার্তা-নোটিশ ≤৭০০মি.সে. (৫ বার)', p95 <= 700, 'ms=' + lat.join(','));

  // R7 — typing রিলে
  const typed = b.wait('typing', 3000);
  a.send({ type: 'typing', conv });
  const tmsg = await typed;
  gate('R7', 'typing রিলে (A→B)', tmsg.from === A.id, 'from=' + String(tmsg.from).slice(0, 8));

  // R8 — C অন্যের কথোপকথনে subscribe করতে পারবে না (অনুমোদন PHP-তে)
  const c = await connect(C.token);
  await c.wait('ready');
  c.send({ type: 'subscribe', conv });
  const denied = await c.wait('error', 3000);
  gate('R8', 'C subscribe → NOT_MEMBER', denied.error === 'NOT_MEMBER', 'error=' + denied.error);

  // R11/R12 — কল-সিগন্যাল রিলে (P৪): Node কিছু বোঝে না, শুধু পাশে পৌঁছে দেয়
  const cid = crypto.randomUUID();
  const sigP = (m) => m.type === 'signal' && m.event === 'ring' && m.call_id === cid;
  const sigB = b.waitFor(sigP, 4000).catch(() => null);
  a.send({ type: 'signal', conv, to: B.id, event: 'ring', call_id: cid });
  const gotSig = await sigB;
  gate('R11', 'signal রিলে A→B (conv-সদস্য)', !!gotSig && gotSig.to === B.id,
    gotSig ? 'to=' + String(gotSig.to).slice(0, 8) + ' from=' + String(gotSig.from).slice(0, 8) : 'পায় না');

  // R12 — C এই conv-এ সাবস্ক্রাইব করতে পারেনি (R8) → সিগন্যালও পাবে না
  let cSaw = false;
  c.on((m) => { if (sigP(m)) cSaw = true; });
  a.send({ type: 'signal', conv, to: B.id, event: 'ring', call_id: crypto.randomUUID() });
  await sleep(700);
  gate('R12', 'নন-সদস্য (C) সিগন্যাল পায় না', !cSaw, 'cSaw=' + cSaw);

  // R13 — **প্রোডাকশন-পথ**: কানেক্টের *পরে* খোলা কথোপকথনে কোনো subscribe
  // হয়নি, তাই সাবস্ক্রাইবার শূন্য — পুরোনো রিলে রিং ফেলে দিত। Node এখন PHP-কে
  // জিজ্ঞেস করে সদস্যপদ দেখে ও auto-join করে।
  const open2 = await rest('/api/conversations_open.php', { peer_user_id: C.id }, A.token);
  const conv2 = open2.json && open2.json.conversation && open2.json.conversation.id;
  const cid2 = crypto.randomUUID();
  const sigC = c.waitFor((m) => m.type === 'signal' && m.call_id === cid2, 4000).catch(() => null);
  a.send({ type: 'signal', conv: conv2, to: C.id, event: 'ring', call_id: cid2 });
  const gotC = await sigC;
  gate('R13', 'নতুন conv-এ ring (সাবস্ক্রাইবার ০)', !!gotC && gotC.to === C.id,
    'conv=' + String(conv2).slice(0, 8) + ' got=' + (gotC ? gotC.event : 'না'));

  // R14 — নন-সদস্য **প্রেরক**: PHP-যাচাইয় ধরছে, NOT_MEMBER ফেরত (আগে নীরবে ড্রপ)
  const nsP = c.waitFor(
    (m) => m.type === 'error' && m.error === 'NOT_MEMBER' && m.conv === conv, 4000).catch(() => null);
  c.send({ type: 'signal', conv, to: B.id, event: 'ring', call_id: crypto.randomUUID() });
  const ns = await nsP;
  gate('R14', 'নন-সদস্য signal → NOT_MEMBER', !!ns, ns ? 'error=' + ns.error : 'কোনো উত্তর নেই');

  // R9 — B ডিসকানেক্ট হলে presence থেকে ওঠে
  const pB = new Promise((res) => {
    let n = 0;
    const iv = setInterval(() => { }, 500);
    a.on((m) => {
      if (m.type === 'presence') {
        n++;
        if (!m.online.some((x) => x.user_id === B.id)) { clearInterval(iv); res(m); }
        else if (n > 20) { clearInterval(iv); res(m); }
      }
    });
    setTimeout(() => { clearInterval(iv); res({ timeout: true }); }, 12000);
  });
  b.close();
  const after = await pB;
  gate('R9', 'ডিসকানেক্টে presence কমে', !!after.online && !after.online.some((x) => x.user_id === B.id),
    'online=' + (after.online ? after.online.length : 'timeout'));

  // R15 — গন্তব্যের কোনো সকেট নেই (ফোন বন্ধ/অ্যাপ বন্ধ) → প্রেরক নোটিশ পায়।
  // এটিই কল UI-তে "কল পৌঁছায়নি" বার্তার উৎস; আগে বার্তা নীরবে হারাত।
  const cid3 = crypto.randomUUID();
  const und = a.waitFor((m) => m.type === 'signal:undelivered' && m.call_id === cid3, 5000)
    .catch(() => null);
  a.send({ type: 'signal', conv, to: B.id, event: 'ring', call_id: cid3 });
  const gotU = await und;
  gate('R15', 'অফলাইন গন্তব্য → undelivered', !!gotU && gotU.to === B.id,
    gotU ? 'to=' + String(gotU.to).slice(0, 8) : 'নোটিশ আসেনি');

  // R16 — P২.৩: সকেট RST-এ মারা গেলে presence কত তাড়াতাড়ি আপডেট হয়?
  // (পুরোনো নীতিতে ping ২০/alive ৬০ → সর্বোচ্চ ~৮০ সে. লেগেছিল)
  const healthNow = () => new Promise((res) => {
    http.get(healthUrl, (r) => { let d = ''; r.on('data', (c5) => d += c5); r.on('end', () => { try { res(JSON.parse(d)); } catch (_) { res(null); } }); })
      .on('error', () => res(null));
  });
  const h0 = await healthNow();
  // RST-এর *আগে* C presence-এ আছে কি না — না থাকলে সময়-মাপটা অর্থহীন,
  // তাই সেটিও লাইনের সঙ্গে ছাপা হয়
  const pre = await a.waitNew((m) => m.type === 'presence', 12000).catch(() => null);
  const cWasOnline = !!pre && (pre.online || []).some((x) => x.user_id === C.id);
  // **ট্রান্সপোর্ট-সাপেক্ষ সীমা (মাপা ২০২৬-১১-০৩):**
  //  * সোজা ws — TCP RST সঙ্গে সঙ্গেই ধরা পড়ে: `ms=2` (ping/alive-এর দরকারই হয় না)
  //  * wss = Apache `mod_proxy_wstunnel`-এর ভেতর দিয়ে: ক্লায়েন্ট RST পাঠায়,
  //    Apache-র ডাউনস্ট্রিম সকেট মরা, তবু **ওপরের পাইপটি সে নিজের টাইমআউট
  //    (ProxyTimeout/Timeout) না-পড়া পর্যন্ত খোলা ধরে** → Node-র পিং-লেখা সফল হয়,
  //    পং ফেরত আসে না, অথচ /health-এ সকেট-সংখ্যা ~৯০ সে.-ও ২-ই থাকে।
  // তাই টানেলে সীমা ১৫০ সে.; আসল প্রতিরোধ = রিং-এক/রি-রাউট + Apache টাইমআউট
  // কমানো (রোডম্যাপের ফলো-আপ), আর ping/alive শুধু *সত্যিকারের* হাং-সকেট ধরে।
  const viaTunnel = WS.startsWith('wss:');
  const R16_LIMIT = viaTunnel ? 150000 : 55000;
  const rstAt = Date.now();
  let goneMs = -1;
  const goneP = a.waitNew((m) => m.type === 'presence'
    && !(m.online || []).some((x) => x.user_id === C.id), R16_LIMIT + 2000)
    .then(() => { goneMs = Date.now() - rstAt; })
    .catch(() => { goneMs = -1; });
  c.hardClose();
  await goneP;
  let r16 = 'ms=' + goneMs + ' ধরার-আগে-C-অনলাইন=' + cWasOnline;
  if (goneMs < 0 || goneMs > R16_LIMIT) {
    // ব্যর্থতার *কারণ* দেখা দরকার: পিং/অ্যালাইভ টাইমারের আগেই কি সকেট সত্যিই পড়ে?
    let dropMs = -1;
    const polls = Math.max(1, Math.ceil((R16_LIMIT - 50000) / 2000));
    for (let i = 0; i < polls && dropMs < 0; i++) {
      await sleep(2000);
      const h = await healthNow();
      if (h && h0 && h.sockets < h0.sockets) dropMs = Date.now() - rstAt;
    }
    r16 += ' | /health sockets ' + (h0 && h0.sockets) + '→' +
      (dropMs >= 0 ? dropMs + 'ms-এ পড়েছে' : (polls * 2) + 'সে.-ও পড়েনি') +
      ' (ping=' + (h0 && h0.ping_ms) + ' alive=' + (h0 && h0.alive_ms) + ')';
  }
  gate('R16', 'RST → presence ≤' + (viaTunnel ? '১৫০সে. (টানেল)' : '৫৫সে.'),
    goneMs >= 0 && goneMs <= R16_LIMIT, r16);

  // R17 — presence-নীতি /health-এ দৃশ্যমান (অপারেশন চেক: টিউনিং কেমন বসেছে)
  const hc = await new Promise((res) => {
    http.get(healthUrl, (r) => { let d = ''; r.on('data', (c4) => d += c4); r.on('end', () => { try { res(JSON.parse(d)); } catch (_) { res(null); } }); })
      .on('error', () => res(null));
  });
  gate('R17', '/health ping_ms+alive_ms ≤ ৫০সে.', !!hc && (hc.ping_ms + hc.alive_ms) <= 50000,
    'ping=' + (hc && hc.ping_ms) + ' alive=' + (hc && hc.alive_ms));

  // R18 — V3 #৫৯ (দ্বিতীয় অর্ধ): inbound ফ্লাড লিমিট — ৬০ সে.-তে ১২০+ ফ্রেম
  // হলে এরর-ফ্রেম + সকেট বন্ধ (মানুষের ব্যবহার এই সীমার অনেক নিচে থাকে)
  const fl = await connect(A.token);
  await fl.wait('ready', 5000);
  let flClosed = false;
  fl.sock.on('close', () => { flClosed = true; });
  fl.sock.on('end', () => { flClosed = true; });
  const rlP = fl.waitFor((m) => m.type === 'error' && m.error === 'RATE_LIMITED', 8000)
    .catch(() => null);
  for (let i = 0; i < 200; i++) fl.send({ type: 'ping', t: i });
  const rl = await rlP;
  // সার্ভারের বন্ধ-টাইমার ১৫০ মি.সে., কিন্তু চেইনের লোডে Node-এর ইভেন্ট-লুপ দেরি
  // করায় স্থির ৪০০ মি.সে. অপেক্ষা **মিথ্যা-লাল** দিত (মাপা ০৫/Nov ২০:১৩-এর
  // চেইন-রান: `limit=120 closed=false`, অথচ একই স্যুট আলাদা দুই রানে সবুজ)।
  // তাই ৩ সেকেন্ড পর্যন্ত মাপা — বন্ধ হলেই থামে, দেরি কত তা ডিটেইলে ছাপে।
  const closeT0 = Date.now();
  while (!flClosed && Date.now() - closeT0 < 3000) await sleep(50);
  const closeMs = flClosed ? Date.now() - closeT0 : -1;
  gate('R18', 'inbound ফ্লাড → RATE_LIMITED + সকেট বন্ধ (≤৩সে.)', !!rl && flClosed,
    'limit=' + (rl ? rl.limit_per_min : 'নেই') + ' closed=' + flClosed +
    ' close_ms=' + closeMs + ' [টাইমার ১৫০মি.সে.]');

  // R19 — ব্রাউজারের `Origin` টানেল-সহ Node→ws_auth.php পর্যন্ত পৌঁছায়; খারাপ → ব্লক
  let badErr = null;
  try {
    const bad = await connect(A.token, { Origin: 'https://evil.example.com' });
    badErr = await bad.wait('error', 6000).catch(() => null);
  } catch (e) { badErr = { error: 'handshake:' + e.message }; }
  gate('R19', 'খারাপ Origin-সহ কানেক্ট → BAD_ORIGIN',
    !!badErr && badErr.error === 'BAD_ORIGIN', 'error=' + (badErr && badErr.error));

  // R20 — নিজের হোস্টের Origin-এ ব্রাউজার-কল (P৩b) ভাঙে না
  const selfOrigin = new URL(WS.replace(/^wss:/, 'https:').replace(/^ws:/, 'http:')).origin;
  let okReady = null;
  try {
    const okc = await connect(A.token, { Origin: selfOrigin });
    okReady = await okc.wait('ready', 6000).catch(() => null);
    okc.close();
  } catch (e) { okReady = null; }
  gate('R20', 'নিজের হোস্টের (' + selfOrigin + ') Origin → ready',
    !!okReady && !!okReady.user_id,
    'user=' + (okReady && okReady.user_id ? String(okReady.user_id).slice(0, 8) : 'no ready'));

  // R21/R22 — R-৯-এর প্রোটোকল-অর্ধ: রিং-অ্যাক ও "নিশ্চিত হয়নি" নোটিশ
  // (R৯-এ `b` বন্ধ হয়ে গেছে, তাই এখানে B-টোকেনেই নতুন সকেট খোলা হয়)
  const d = await connect(B.token);
  await d.wait('ready', 5000);
  const ackCid = crypto.randomUUID();
  const noAckCid = crypto.randomUUID();
  const unconfP = a.waitFor((m) => m.type === 'signal:unconfirmed' && m.call_id === ackCid, 9000)
    .catch(() => null);
  const ackGoneP = a.waitFor((m) => m.type === 'signal' && m.event === 'ack' && m.call_id === ackCid, 6000)
    .catch(() => null);
  const ringForAck = d.waitFor((m) => m.type === 'signal' && m.event === 'ring' && m.call_id === ackCid, 5000)
    .catch(() => null);
  a.send({ type: 'signal', conv, to: B.id, event: 'ring', call_id: ackCid });
  const gotRing = await ringForAck;
  if (gotRing) {
    d.send({ type: 'signal', conv, to: A.id, event: 'ack', call_id: ackCid });
  }
  const gotAck = await ackGoneP;
  const falseUnconf = await unconfP;
  gate('R21', 'ক্যালি অ্যাক করলে প্রেরক `ack` পায় আর "unconfirmed" আসে না',
    !!gotRing && !!gotAck && !falseUnconf,
    'ring=' + !!gotRing + ' ack=' + !!gotAck + ' unconfirmed=' + !!falseUnconf);

  const un3 = a.waitFor((m) => m.type === 'signal:unconfirmed' && m.call_id === noAckCid, 9000)
    .catch(() => null);
  const t3 = Date.now();
  a.send({ type: 'signal', conv, to: B.id, event: 'ring', call_id: noAckCid });
  const gotU3 = await un3;
  gate('R22', 'অ্যাক না-এলে ~৬সে.-এ প্রেরককে signal:unconfirmed (কালো-গর্ত ধরা)',
    !!gotU3 && (Date.now() - t3) < 8500,
    gotU3 ? 'ms=' + (Date.now() - t3) + ' to=' + String(gotU3.to).slice(0, 8) : 'নোটিশ আসেনি');
  d.close();

  // R23 — P৯ মেশ: **একই `call_id`-তে দুই পিয়ার** ডাকলে নজর পিয়ার-ধরে আলাদা
  // (B অ্যাক করে না → তার জন্যই `unconfirmed`; C অ্যাক করায় তার জন্য আসে না।
  //  `call_id`-একায় কী হলে এই দুটি নজর একে অপরকে মিউট করে দিত)
  const peerB = await connect(B.token); await peerB.wait('ready', 5000);
  const peerC = await connect(C.token); await peerC.wait('ready', 5000);
  const grpCid = crypto.randomUUID();
  const gUnB = a.waitFor((m) => m.type === 'signal:unconfirmed'
    && m.call_id === grpCid && m.to === B.id, 9000).catch(() => null);
  const gUnC = a.waitFor((m) => m.type === 'signal:unconfirmed'
    && m.call_id === grpCid && m.to === C.id, 9000).catch(() => null);
  const gRb = peerB.waitFor((m) => m.type === 'signal' && m.event === 'ring'
    && m.call_id === grpCid, 5000).catch(() => null);
  const gRc = peerC.waitFor((m) => m.type === 'signal' && m.event === 'ring'
    && m.call_id === grpCid, 5000).catch(() => null);
  a.send({ type: 'signal', conv, to: B.id, event: 'ring', call_id: grpCid });
  a.send({ type: 'signal', conv: conv2, to: C.id, event: 'ring', call_id: grpCid });
  const gGotB = await gRb;
  const gGotC = await gRc;
  if (gGotC) peerC.send({ type: 'signal', conv: conv2, to: A.id, event: 'ack', call_id: grpCid });
  const gUB = await gUnB;
  const gUC = await gUnC;
  gate('R23', 'একই কলে ২ পিয়ার → নজর `call_id:to` ধরে (B-only unconfirmed)',
    !!gGotB && !!gGotC && !!gUB && !gUC,
    'rings=' + (!!gGotB && !!gGotC) + ' un_B=' + !!gUB + ' un_C=' + !!gUC);
  peerB.close(); peerC.close();
  // R24 — Doze-অনুকরণ: ws-স্তরের PONG থামালেও **অ্যাপ-স্তরের `ping`** কি সকেটটি
  // বাঁচিয়ে রাখে? প্রোডাকশনে ঠিক এটাই ঘটছে — Dart ক্লায়েন্ট প্রতি ২০ সে.-এ,
  // অ্যাডমিন-ব্রাউজার (`admin/assets/rtc.js`-এর `startPing()`) প্রতি ১৫ সে.-এ
  // `{"type":"ping"}` পাঠায়; ফোন ব্যাকগ্রাউন্ডে জমে থাকলে ইভেন্ট-লুপ স্থগিত,
  // তাই পং আসে না কিন্তু অ্যাপ-পিং আসে। পুরোনো নীতিতে (~১৫ সে.) সকেট
  // `alive-timeout`-এ কেটে যেত (মাপা: ৪ মিনিটে ১৫ বার)। এখন ইনবাউন্ড ফ্রেমই
  // লাইভনেস, সুতরাং এই গেট নিজেই দুই ক্লায়েন্টের হার্টবিট-চুক্তি প্রমাণ করে।
  const beat = await connect(C.token);
  await beat.wait('ready', 5000);
  beat.noWsPong = true;                        // সার্ভারের PING-এ পং দেওয়া থামে
  const beatStart = Date.now();
  const beatIv = setInterval(() => beat.send({ type: 'ping', t: Date.now() }), 5000);
  const aliveAt40 = await new Promise((res) => {
    const done = (v) => { clearInterval(beatIv); res(v); };
    const timer = setTimeout(() => done(false), 60000);
    beat.on((m) => {
      if (m && m.type === 'presence' && Date.now() - beatStart >= 40000 &&
          (m.online || []).some((x) => x.user_id === C.id)) {
        clearTimeout(timer); done(true);
      }
    });
    beat.sock.on('close', () => { clearTimeout(timer); done(false); });
  });
  const beatSec = Math.round((Date.now() - beatStart) / 1000);
  gate('R24', 'পং-বিহীন + অ্যাপ-পিং → ~৪০ সে. পরেও প্রেজেন্সে (Doze-অনুকরণ)',
    aliveAt40, 'alive=' + aliveAt40 + ' elapsed=' + beatSec + 'সে.');
  try { beat.close(); } catch (_) { /* ইতিমধ্যে বন্ধ */ }



  // R25 — R-৯-এর তৃতীয় অর্ধ: **রিং-এর আগে প্রোব**। ঢিলে লাইভনেস-বাজেট
  // (R২৪) Doze-চার্ন থামায়, কিন্তু সেই ফাঁকে মরা সকেটে রিং ফেললে প্রেরক কেবল
  // ৬ সে. পর "নিশ্চিত হয়নি" পায় (R২২) — ব্রাউজার/ফোন দুটোই অপেক্ষা করে।
  // এখন: ক্যালির সকেটে সাড়া না-মিললে (noWsPong-ক্লায়েন্ট = টানেলের কালো-গর্তের
  // অনুকরণ) সকেট `pre-ring-dead`-এ নামে আর প্রেরক **তাড়াত** `undelivered` পায়।
  const dead = await connect(B.token);
  await dead.wait('ready', 5000);
  dead.noWsPong = true;                 // সাড়া দেয় না, অথচ TCP খোলা (কালো-গর্ত)
  const r25cid = crypto.randomUUID();
  const t25 = Date.now();
  const undelP = a.waitFor((m) => m.type === 'signal:undelivered' && m.call_id === r25cid, 9000)
    .catch(() => null);
  const unconfP25 = a.waitFor((m) => m.type === 'signal:unconfirmed' && m.call_id === r25cid, 9000)
    .catch(() => null);
  a.send({ type: 'signal', conv, to: B.id, event: 'ring', call_id: r25cid });
  const und25 = await undelP;
  const ms25 = und25 ? Date.now() - t25 : -1;   // এখানেই মাপা হয় (unconfirmed-ের ৯সে. অপেক্ষায় নয়)
  const un25 = await unconfP25;
  gate('R25', 'মরা সকেটে রিং → ~২ সে.-এর মধ্যে signal:undelivered (প্রোব কাজ করছে)',
    !!und25 && ms25 < 4000,
    und25 ? 'ms=' + ms25 + ' (নজরের ৬সে. আগেই)' : 'undelivered আসেনি; unconfirmed=' + !!un25);
  const hP25 = await new Promise((res) => {
    http.get(healthUrl, (r) => { let d = ''; r.on('data', (c2) => d += c2); r.on('end', () => res(JSON.parse(d))); }).on('error', () => res(null));
  });
  gate('R25b', '/health-এ প্রোব-নীতি দৃশ্যমান (রিয়েলটাইম-নীতি পরিবর্তন-প্রতিরোধী)',
    !!hP25 && hP25.probe_ring === true && hP25.probe_ms > 0,
    hP25 ? 'probe_ring=' + hP25.probe_ring + ' probe_ms=' + hP25.probe_ms : 'health নেই');
  try { dead.close(); } catch (_) { /* ইতিমধ্যে বন্ধ */ }

  // R26 — **ব্রাউজার-স্টাইল auth** (অ্যাডমিন প্যানেলের আসল পথ): ব্রাউজার
  // `new WebSocket()`-এ হেডার পাঠাতে পারে না, `rtc.js` প্রথম বার্তায়
  // `{type:'auth', token}` পাঠায়। আগে সার্ভার আপগ্রেড-মুহূর্তে টোকেন না-পেয়ে
  // `no-token`-এ সকেট মেরে দিত → প্যানেল প্রতি ~৪ সে. রি-কানেক্ট লুপে চলত আর
  // কলের সিগন্যাল বের হতো না (মাপা: নেটস্টেটে ফোনের সকেট ESTABLISHED, লগে
  // `DROP (unauth) reason=no-token`)। এখন প্রথম-বাস্তবায়িত ইন-ব্যান্ড auth চলে।
  const inBand = await connect(B.token, {}, { inBand: true });
  const t26 = Date.now();
  inBand.send({ type: 'auth', token: B.token });
  const ready26 = await inBand.wait('ready', 4000).catch(() => null);
  gate('R26', 'হেডারবিহীন সংযোগ + ইন-ব্যান্ড auth → `ready` (ব্রাউজার/প্যানেল পথ)',
    !!ready26 && ready26.user_id === B.id,
    ready26 ? 'ms=' + (Date.now() - t26) + ' convs=' + (ready26.conversations || []).length
            : 'ready আসেনি (প্যানেলের লাইভ কল ভাঙা)');
  inBand.close();

  // R27 — অননুমোদিত সকেট যেন **টিকে না থাকে**: ইন-ব্যান্ড auth না-পাঠালে
  // AUTH_MS (৫ সে.)-এর মধ্যে `AUTH_TIMEOUT` + সকেট-বন্ধ পেতে হবে (ডেডলাইন
  // সরিয়ে ফেললে এটি ফেল করত — তাই এটি প্রোব-পথের লিক-গার্ড)।
  const lazy = await connect('', {}, { inBand: true });
  const t27 = Date.now();
  // সার্ভার ড্রপ করে `destroy()`-এ (WS close-ফ্রেম নয়) → TCP `close`/`end`-ই দেখতে হয়
  // (R১৮-এর মতো)। `api.closed` শুধু close-ফ্রেমে বসে, তাই সেটি এখানে ফল-নেগেটিভ।
  const closedP27 = new Promise((res) => {
    const done = () => res(true);
    lazy.sock.on('close', done);
    lazy.sock.on('end', done);
    lazy.sock.on('error', done);
    setTimeout(() => res(false), 9000);
  });
  const to27 = await lazy.wait('error', 9000).catch(() => null);
  const closed27 = await closedP27;
  gate('R27', 'ইন-ব্যান্ড auth না-পাঠালে ~৫ সে.-এ AUTH_TIMEOUT + সকেট বন্ধ (লিক নেই)',
    !!to27 && to27.error === 'AUTH_TIMEOUT' && closed27,
    (to27 ? to27.error : 'এরর আসেনি') + ' closed=' + closed27 + ' ms=' + (Date.now() - t27));
  try { lazy.close(); } catch (_) { /* ইতিমধ্যে বন্ধ */ }

  // R28 — বার্তা-কন্ট্রোল লাইভে পৌঁছায়: সংশোধন/রি-কল → `message:edited` /
  // `message:deleted` নোটিশ (conv+seq বাদে কিছুই না), আর **নোটিশে কনটেন্ট নেই**
  // (N-৪/N-১৩: লেখা সবসময় `messages_pull.php`-এর সদস্যপদ-যাচাই পেরিয়ে আসে)।
  const r28cid = crypto.randomUUID();
  const sent28 = await rest('/api/messages_send.php',
    { conversation_id: conv, client_msg_id: r28cid, body: 'R২৮-এর আগের লেখা' }, A.token);
  const seq28 = sent28.json && sent28.json.seq;
  const r28b = await connect(B.token); await r28b.wait('ready', 5000);
  const newP28 = r28b.waitFor((m) => m.type === 'message:new' && m.seq === seq28 && m.conv === conv, 5000)
    .catch(() => null);
  await sleep(200);
  const editedP = r28b.waitFor((m) => m.type === 'message:edited' && m.seq === seq28 && m.conv === conv, 4000)
    .catch(() => null);
  const delP = r28b.waitFor((m) => m.type === 'message:deleted' && m.seq === seq28 && m.conv === conv, 6000)
    .catch(() => null);
  await rest('/api/messages_edit.php',
    { conversation_id: conv, seq: seq28, body: 'R২৮-এর পরের লেখা' }, A.token);
  const gotEd = await editedP;
  await rest('/api/messages_delete.php', { conversation_id: conv, seq: seq28 }, A.token);
  const gotDel = await delP;
  await newP28;
  const leak = !!((gotEd && (gotEd.body || gotEd.text)) || (gotDel && (gotDel.body || gotDel.text)));
  gate('R28', 'সংশোধন/রি-কল →.ws-নোটিশ আসে, নোটিশে কনটেন্ট নেই',
    !!seq28 && !!gotEd && !!gotDel && !leak,
    'seq=' + seq28 + ' edited=' + !!gotEd + ' deleted=' + !!gotDel + ' content_leak=' + leak);
  r28b.close();

  // R28b — **রিপ্লে-না-হওয়া গার্ড** (২০২৬-১১-০৪-এ ধরা লাইভ বাগ): Node কার্সর
  // `since_id` পাঠাত, PHP পড়ত `since_seq` → কার্সর অপ্রয়োগ, প্রতি ৪০০ মি.সে.-এ
  // প্রথম ২০০টি ইভেন্টই ফেরত → একই বার্তার নোটিশ অনবরত, ফোন অনবরত পুল।
  // মাপা (ফিক্সের আগে): `since_id=999999` → 200 ইভেন্ট; (পরে) → `[]`।
  const idleC = await connect(C.token); await idleC.wait('ready', 5000);
  let idleN = 0;
  const countIdle = (m) => { if (m && typeof m.type === 'string' && m.type.indexOf('message:') === 0) idleN++; };
  idleC.on(countIdle);
  await sleep(3000);
  gate('R28b', 'নীরব ৩ সে.-এ কোনো পুরোনো বার্তার রিপ্লে-নোটিশ নেই (কার্সর প্রয়োগ হচ্ছে)',
    idleN === 0, 'নোটিশ=' + idleN);
  idleC.close();

  // R29 / R29b — #৮৭-এর **ws-অর্ধ**: ডাক যখন HTTP-আউটবক্স (`call_signal_send.php`
  // → `call_signals`) দিয়ে আসে, তখনও ws-ডাকিনী সেটি পায় — আর ws-পথের
  // নজর-ব্যবস্থা (R২১/R২২) এই পাথেও চলতে হবে, নাহলে "পুলিং-ফোন থেকে ডাকা"
  // কালের ব্যর্থতা সম্পূর্ণ অদৃশ্য থাকত (লগও না, কাউন্টও না)।
  // দুটোই একই জানালায় মাপা হয় (নজরের মেয়াদ ACK_MS ≈ ৬ সে.), তাই অতিরিক্ত
  // সময় ~৭.৫ সে.; ডাকিনীর অ্যাক পেলে নজর রেহাই (R29), না-পেলে পুলিং-প্রেরকের
  // জন্য `rings_unconfirmed` বাড়ে (R29b)।
  const getH = () => new Promise((res) => {
    http.get(healthUrl, (r) => {
      let d = ''; r.on('data', (c6) => d += c6);
      r.on('end', () => { try { res(JSON.parse(d)); } catch (_) { res(null); } });
    }).on('error', () => res(null));
  });
  const num = (h, k) => (h && typeof h[k] === 'number' ? h[k] : -1);

  // ক্রম (BUSY-এর জন্য দুটো ডাক একসাথে খোলা যায় না):
  //   ১) A→B ডাক (HTTP-আউটবক্স) → B ফ্রেম পায় → **নজর আর্ম মাপা** → B অ্যাক করে
  //   ২) A সেই ডাকের `unconfirmed` পায় **না** (পুরো ACK-জানালা অপেক্ষা)
  //   ৩) এরপর C→A ডাক (C-র ws বন্ধ = পুলিং-প্রেরক) → A ফ্রেম পায় → অ্যাক হয় না
  //      → `rings_unconfirmed` বাড়ে (লগ+কাউন্ট; না-হলে ব্যর্থতা অদৃশ্য থাকত)
  const hPre29 = await getH();
  const pend0 = num(hPre29, 'rings_pending');
  const unc0 = num(hPre29, 'rings_unconfirmed');

  const b29 = await connect(B.token); await b29.wait('ready', 5000);
  const c29a = await rest('/api/call_create.php',
    { conversation_id: conv, callee_user_id: B.id }, A.token);
  const cid29 = c29a.json && c29a.json.call_id;
  const ringP29 = b29.waitFor((m) => m.type === 'signal' && m.event === 'ring'
    && m.call_id === cid29, 5000).catch(() => null);
  const send29 = await rest('/api/call_signal_send.php',
    { call_id: cid29, event: 'ring', to: B.id, extra: { mode: 'audio' } }, A.token);
  const got29 = await ringP29;
  const hMid29 = await getH();
  const pend1 = num(hMid29, 'rings_pending');
  // অ্যাক-করা ডাকের জন্য প্রেরক যেন `unconfirmed` **না** পায় — ওয়েট রেখে
  // আগেই অ্যাক পাঠানো হয় (নজরের মেয়াদ প্রায় ৬ সে.)
  const unconf29P = a.waitFor((m) => m.type === 'signal:unconfirmed'
    && m.call_id === cid29, 6500).catch(() => null);
  b29.send({ type: 'signal', conv, to: A.id, event: 'ack', call_id: cid29 });

  // ২য় ডাক: C→A (`conv2` = A↔C); C-র ws বন্ধ → প্রেরক পুলিং-ফোনে
  try { c.close(); } catch (_) { /* ইতিমধ্যে বন্ধ */ }
  await rest('/api/call_state.php', { call_id: cid29, state: 'canceled' }, A.token);
  const c29b = await rest('/api/call_create.php',
    { conversation_id: conv2, callee_user_id: A.id }, C.token);
  const cid29b = c29b.json && c29b.json.call_id;
  const ringP29b = a.waitFor((m) => m.type === 'signal' && m.event === 'ring'
    && m.call_id === cid29b, 6000).catch(() => null);
  const send29b = await rest('/api/call_signal_send.php',
    { call_id: cid29b, event: 'ring', to: A.id, extra: { mode: 'video' } }, C.token);
  const got29b = await ringP29b;
  const hMid2 = await getH();
  const pend2 = num(hMid2, 'rings_pending');

  const unconf29 = await unconf29P;           // ACK-জানালা শেষ (অ্যাক করা ডাক)
  await sleep(1600);                          // দ্বিতীয় ডাকের নজরও শেষ হোক
  const hPost29 = await getH();
  const pend3 = num(hPost29, 'rings_pending');
  const unc1 = num(hPost29, 'rings_unconfirmed');

  gate('R29', 'HTTP-আউটবক্সের ডাক ws-ডাকিনীতে পৌঁছায় (conv+mode) + নজর আর্ম; '
      + 'অ্যাক পেলে প্রেরক `unconfirmed` পায় না',
    !!cid29 && send29.status === 200 && !!got29 && got29.conv === conv
      && got29.mode === 'audio' && pend1 >= pend0 + 1 && !unconf29,
    'create=' + c29a.status + ' send=' + send29.status + ' frame=' + !!got29
      + ' mode=' + (got29 && got29.mode) + ' pending=' + pend0 + '→' + pend1
      + ' unconfirmed_এলো=' + !!unconf29);
  gate('R29b', 'পুলিং-প্রেরকের (ws-বিহীন) ডাক অ্যাক-বিহীন থাকলে '
      + '`rings_unconfirmed` বাড়ে + নজর ছাড়ে — অদৃশ্য ব্যর্থতার বদলে মাপা ছাপ',
    !!cid29b && send29b.status === 200 && !!got29b && got29b.conv === conv2
      && got29b.mode === 'video' && pend2 >= 1
      && unc1 >= unc0 + 1 && pend3 <= pend2 - 1,
    'create=' + c29b.status + ' send=' + send29b.status + ' frame=' + !!got29b
      + ' pending=' + pend1 + '→' + pend2 + '→' + pend3
      + ' unconfirmed=' + unc0 + '→' + unc1);

  await rest('/api/call_state.php', { call_id: cid29b, state: 'canceled' }, C.token);

  // R30 — **#৯৮: ws-রিলে যেন `mode` ফেলে না দেয়** (ফিল্ড-ফিডব্যাক ০৭/Nov
  // ১৫:২১: ভিডিও ডাক দিলে ওপাশের ফোনে **অডিও** স্ক্রিন রিং হতো; DB-তে
  // `call_sessions.mode=video`, অর্থাৎ হারাত ফ্রেমে)। আগে Node-র signal-
  // হ্যান্ডলারের `out` শুধু `type/conv/from/call_id/to/event/payload` রাখত —
  // `mode` (আর গ্রুপের `group`/`creator`) না-থেকে ক্যালির `CallSignal.parse`
  // `CallMode.audio` বসাত, তাই `CallHost` অডিও-স্ক্রিন খুলত (+83-এর রাউটিং
  // ঠিক থাকলেও ইনপুটই ভুল)। এখানে A(ws)→B(ws) `mode:'video'` রিং পাঠায়,
  // B-র পাওয়া ফ্রেমেই দাবি মাপা হয়।
  const b30 = await connect(B.token); await b30.wait('ready', 5000);
  const ringP30 = b30.waitFor((m) => m.type === 'signal' && m.event === 'ring'
    && m.call_id === 'ws-mode-30', 5000).catch(() => null);
  a.send({ type: 'signal', conv, to: B.id, event: 'ring',
    call_id: 'ws-mode-30', mode: 'video', group: 1, creator: A.id });
  const got30 = await ringP30;
  // `from` সার্ভার-অধিকার থাকবে — ক্লায়েন্ট-দেওয়া `from`/`conv` ও
  // অতিরিক্ত কী মার্জে ঢুকবে না (নেগেটিভ কন্ট্রোল: মার্জ মুছলে mode হারায়)
  a.send({ type: 'signal', conv, to: B.id, event: 'ring', call_id: 'ws-spoof-30',
    from: 'SPOOFER', mode: 'audio' });
  const got30b = await b30.waitFor((m) => m.type === 'signal'
    && m.call_id === 'ws-spoof-30', 5000).catch(() => null);
  gate('R30', 'ws→ws সিগন্যাল-রিলে `mode`+`group`+`creator` চাবি টিকে থাকে '
      + '(ভিডিও ডাক ভিডিও-স্ক্রিনে, গ্রুপ ডাক গ্রুপ-শাখায় রিং হওয়ার ইনপুট-শর্ত), '
      + 'অথচ `from` সার্ভার-অধিকার',
    !!got30 && got30.mode === 'video' && got30.group === 1
      && String(got30.creator) === String(A.id)
      && got30.from === A.id && got30.to === B.id
      && !!got30b && got30b.mode === 'audio' && got30b.from === A.id,
    'frame=' + !!got30 + ' mode=' + (got30 && got30.mode)
      + ' group=' + (got30 && got30.group) + ' creator=' + (got30 && got30.creator)
      + ' from=' + (got30 && got30.from) + (got30 && got30.from === A.id ? '(=A ✓)' : '(✗)')
      + ' | স্পুফ-ধরা=' + !!got30b + ' mode=' + (got30b && got30b.mode)
      + ' from=' + (got30b && got30b.from));
  b30.close();

  b29.close();

  const h2 = await new Promise((res) => {
    http.get(healthUrl, (r) => { let d = ''; r.on('data', (c2) => d += c2); r.on('end', () => res(JSON.parse(d))); }).on('error', () => res(null));
  });
  gate('R10', '/health-এ tail_id এগিয়েছে', !!h2 && h2.tail_id > 0, 'tail_id=' + (h2 && h2.tail_id) + ' sockets=' + (h2 && h2.sockets));

  a.close(); c.close();
  console.log('\n' + (fails === 0 ? 'ALL_GATES_PASS' : 'GATE_FAILURES=' + fails));
  setTimeout(() => process.exit(fails === 0 ? 0 : 1), 300);
})().catch((e) => { console.log('CHECK_ERROR', e.message); process.exit(2); });
