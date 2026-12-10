#!/usr/bin/env node
/**
 * tool/realtime-server/server.js — LAN চ্যাট/কলের রিয়েলটাইম সার্ভার (P২)।
 *
 * কেন Node, আর কেন **শূন্য ডিপেন্ডেন্সি**:
 *  * XAMPP/Apache+PHP স্থায়ী কানেকশন ধরে রাখতে পারে না → একটা ছোট প্রসেস দরকার
 *    (এই পিসিতে Node v24.18.0 ইনস্টলড — মাপা)।
 *  * `ws` প্যাকেজ ইনস্টল করলে PC বদলানো/অফলাইনে আবার `npm install` লাগত;
 *    WebSocket হ্যান্ডশেক+ফ্রেম (RFC 6455) ~১০০ লাইনে নিয়ন্ত্রিত, তাই স্বয়ং সম্পূর্ণ।
 *  * **PHP-ই একমাত্র লেখক** (PLAN §৪.১): এটি MySQL ছোঁয় না, শুধু
 *    `realtime_tail.php` পড়ে ও `ws_auth.php` দিয়ে অনুমোদন নেয়।
 *  * বার্তার **ভেতরের কথা এখানে আসে না** — কেবল {conv, seq} নোটিফিকেশন।
 *
 * চলানোর নিয়ম (ডিবাগ):
 *   node tool/realtime-server/server.js --api-base http://127.0.0.1/Jamiatussunnah_apps
 * প্রোডাকশনের মতো চালু: `tool/install-realtime-service.ps1` (Windows টাস্ক)।
 */
'use strict';

const http = require('http');
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const { URL } = require('url');

// --------------------------------------------------------------- কনফিগ
const argv = process.argv.slice(2);
const opt = (flag, dflt) => {
  const i = argv.indexOf(flag);
  return i >= 0 && argv[i + 1] ? argv[i + 1] : dflt;
};

const PORT = parseInt(opt('--port', '8090'), 10);
const HOST = opt('--host', '0.0.0.0');            // LAN থেকে ফোন আসবে
const API_BASE = opt('--api-base', 'http://127.0.0.1/Jamiatussunnah_apps');
// কী-ফাইল: PHP `realtime_authorize()` যেখানে লেখে — **ওয়েবরুটের** uploads/
// (এই রিপো-রুটই ওয়েবরুট, তাই `api/../uploads` = এখানে)। সেটি `*.key`-এ 403।
const KEY_FILE = opt('--key-file',
  path.join(__dirname, '..', '..', 'uploads', 'realtime.key'));
const TAIL_MS = parseInt(opt('--tail-ms', '400'), 10);   // ≤~৪৫০ মি.সে. ল্যাটেন্সি
// আটকে-থাকা কল-সেশন সূপ (ফোন নেট হারালে `ringing` ঝুলে থাকে — `call_expire_stale()`
// লেজি, তাই এই টাইমার সেটি সার্ভার-ঘড়িতেই মেপে দেয়)। `realtime_sweep.php`
const SWEEP_MS = parseInt(opt('--sweep-ms', '120000'), 10);
// P২.৩ প্রেজেন্স-জানালা: মৃত সকেট কত তাড়াতাড়ি ধরা পড়ে।
// মাপা: সোজা ws-এ RST সঙ্গে সঙ্গেই ধরে ('close' ইভেন্ট, R১৬ ms≈০), কিন্তু
// **wss/Apache `mod_proxy_wstunnel`-এর ভেতর দিয়ে ক্লায়েন্টের RST/Fin উপরে
// দেরিতে পৌঁছায়** (মাপা: FIN-এ ~১২ সে.; RST-এ আরও বেশি) — তাই সেখানে একমাত্র
// সহারা পিং/পং টাইমআউট। জানালা ৫+১০ সে. = সর্বোচ্চ ~১৫ সে. (আগে ১৫+৩৫ = ৫০ সে.),
// ফোন কম্পটিভ: অফলাইন প্রেরককে `signal:undelivered`-ও তত দ্রুত ফেরত যায়।
const PING_MS = parseInt(opt('--ping-ms', '15000'), 10);
const ALIVE_MS = parseInt(opt('--alive-ms', '10000'), 10);
// লাইভনেস-বাজেট = ping-interval × miss (ডিফল্ট ১৫সে × ৪ = ~৬০সে.)।
// কেন ঢিলে: ২০২৬-১১-০৪-এ `DROP … reason=` লগ চালু করলে দেখা যায়
// ব্যাকগ্রাউন্ডে-থাকা ফোনের সকেট ~১৫সে. পরপর `alive-timeout`-এ কাটছিল (৪
// মিনিটে ১৫ বার) — Android Doze-এ Dart-র ইভেন্ট-লুপ স্থগিত থাকে, পং তখন
// আসে না, অথচ TCP সকেটটি বেঁচে থাকে। ঢিলে-বাজেটেও আসল বিচ্ছিন্নতা দ্রুত
// ধরে: TCP close/error সঙ্গে সঙ্গেই dropSocket চালায় (গেট R১৬ সোজা ws-তে
// মাপা ms≈২-৯)। Doze-ফোন ধরে রাখার শেষ সমাধান `CallGuardService` (P৫)।
const ALIVE_MISS = Math.max(1, parseInt(opt('--alive-miss', '4'), 10));
// R-৯-এর তৃতীয় অর্ধ (২০২৬-১১-০৪): ঢিলে লাইভনেস-বাজেট Doze-চার্ন থামায়, কিন্তু
// সেই সুযোগে **মরা সকেটে রিং ফেলতে পারে** (Apache টানেলে `ProxyTimeout`
// অকার্যকর — মাপা, টাস্ক R-৯)। প্রতিকার চার্ন-নীতি শক্ত করা নয়, **রিং-এর আগে
// ছোট বাউন্ডেড প্রোব**: রিং-মুহূর্তে পিং পাঠিয়ে `PROBE_MS`-এর মধ্যে সাড়া না-মিললে
// সেই সকেটে রিং দেওয়া হয় না, সকেট `pre-ring-dead`-এ নামানো হয়, আর প্রেরক
// `signal:undelivered` পায়। খরচ বাধ্যতামূলক নয়: সুস্থ ফোনে PING→PONG LAN-এ
// ১–৩ মি.সে. (dart:io ও ব্রাউজার নিজেই পং দেয়), তাই প্রতি-রিং-এ-একটি ছোট প্রোব।
// গেট R২৫ (প্রোব কাজ করছে) + R২৫b (নীতি /health-এ দৃশ্যমান)।
const PROBE_RING = opt('--probe-ring', '1') !== '0';
const PROBE_MS = parseInt(opt('--probe-ms', '1200'), 10);
const AUTH_MS = parseInt(opt('--auth-ms', '5000'), 10);
// V3 #৫৯ (পরের অর্ধ): inbound frame-এর স্লাইডিং-উইন্ডো লিমিট — ফ্লাড/লুপ
// আটকায়, মানুষকে ছুঁয়েও না। মানুষের স্বাভাবিক চাপ (বার্তা + typing ২সে.
// থ্রোটল + read + সিগন্যাল-অ্যাক) ৬০ সে.-এর ভেতর ১২০-এর অনেক নিচে থাকে;
// R৬-এর ৫-বার্স্ট আর গেটের সিগন্যাল-সিকোয়েন্সও নিরাপদ সীমার ভেতরে।
const MSGS_PER_MIN = parseInt(opt('--msg-per-min', '120'), 10);
// R-৯-এর দ্বিতীয় অর্ধ: রিং-অ্যাক। টানেল মরা সকেট ধরে রাখলে Node-কে "সকেট
// আছে" বোঝে, কিন্তু বার্তা অন্ধকারে হারায় — তাই ক্যালি অ্যাপ `event:'ack'`
// পাঠায়; না-এলে প্রেরককে ৬ সে.-এর মধ্যে `signal:unconfirmed` জানানো হয়
// (পুরোনো APK অ্যাক পাঠায় না → তখন এটি কেবল নরম নোটিশ, কল বন্ধ হয় না)।
const ACK_MS = parseInt(opt('--ack-ms', '6000'), 10);

const log = (...a) => console.log(new Date().toISOString(), ...a);

let secret = '';
function readSecret() {
  try {
    const s = fs.readFileSync(KEY_FILE, 'utf8').trim();
    if (/^[0-9a-f]{16,128}$/i.test(s)) { secret = s.toLowerCase(); return true; }
  } catch (_) { /* PHP প্রথম কলে তৈরি করে দেবে — পরের টেইলে ধরা পড়বে */ }
  return false;
}
readSecret();

// ------------------------------------------- PHP-এর লুপব্যাক HTTP কল
function phpCall(pathname, { method = 'GET', query = null, token = null, body = null } = {}) {
  return new Promise((resolve, reject) => {
    const u = new URL(API_BASE + pathname);
    if (query) for (const [k, v] of Object.entries(query)) u.searchParams.set(k, v);
    const headers = { 'Accept': 'application/json' };
    if (token) headers['Authorization'] = 'Bearer ' + token;
    const payload = body ? JSON.stringify(body) : null;
    if (payload) {
      headers['Content-Type'] = 'application/json; charset=utf-8';
      headers['Content-Length'] = Buffer.byteLength(payload);
    }
    const req = http.request(
      { hostname: u.hostname, port: u.port || 80, path: u.pathname + u.search, method, headers },
      (res) => {
        let data = '';
        res.on('data', (c) => { data += c; if (data.length > 4e6) res.destroy(); });
        res.on('end', () => {
          let json = null;
          try { json = JSON.parse(data); } catch (_) { /* BAD_JSON */ }
          resolve({ status: res.statusCode, json });
        });
      });
    req.setTimeout(4000, () => req.destroy(new Error('php-timeout')));
    req.on('error', reject);
    if (payload) req.write(payload);
    req.end();
  });
}

// --------------------------------------------------- RFC 6455 ফ্রেম
const EMPTY_FRAME = Buffer.alloc(0);

function decodeFrame(buf) {
  // {opcode, payload, fin, consumed} | null (অপর্যাপ্ত)
  if (buf.length < 2) return null;
  const b0 = buf[0], b1 = buf[1];
  const fin = (b0 & 0x80) !== 0;
  const opcode = b0 & 0x0f;
  const masked = (b1 & 0x80) !== 0;
  let len = b1 & 0x7f;
  let off = 2;
  if (len === 126) {
    if (buf.length < off + 2) return null;
    len = buf.readUInt16BE(off); off += 2;
  } else if (len === 127) {
    if (buf.length < off + 8) return null;
    const big = buf.readBigUInt64BE(off);
    if (big > 1048576n) return { error: 'too-big' };
    len = Number(big); off += 8;
  }
  let maskKey = null;
  if (masked) {
    if (buf.length < off + 4) return null;
    maskKey = buf.subarray(off, off + 4); off += 4;
  }
  if (buf.length < off + len) return null;
  let payload = buf.subarray(off, off + len);
  if (masked) {
    const out = Buffer.allocUnsafe(len);
    for (let i = 0; i < len; i++) out[i] = payload[i] ^ maskKey[i & 3];
    payload = out;
  }
  return { fin, opcode, payload: Buffer.from(payload), consumed: off + len };
}

function encodeFrame(opcode, payload) {
  const len = payload.length;
  let header;
  if (len < 126) { header = Buffer.alloc(2); header[1] = len; }
  else if (len < 65536) { header = Buffer.alloc(4); header[1] = 126; header.writeUInt16BE(len, 2); }
  else { header = Buffer.alloc(10); header[1] = 127; header.writeBigUInt64BE(BigInt(len), 2); }
  header[0] = 0x80 | opcode;
  return Buffer.concat([header, payload]);
}

const OP = { TEXT: 1, CLOSE: 8, PING: 9, PONG: 10 };

/** পং-ওয়েটার খালাস — একটি পং একই সকেটের সব প্রোবের জন্য যথেষ্ট। */
function drainPongs(st) {
  const w = st.pongWaiters;
  if (!w || !w.length) return;
  st.pongWaiters = [];
  for (const fn of w) { try { fn(); } catch (_) { } }
}

/**
 * রিং-এর আগে ওপাশের সকেট সাড়া দেয় কি না — বাউন্ডেড প্রোব (R-৯, গেট R২৫)।
 * `true` = রিং দেওয়া যাবে; `false` = কালো-গর্ত, রিং ফেলতে হবে না।
 */
function probePeer(socket, st) {
  return new Promise((resolve) => {
    if (!PROBE_RING) return resolve(true);
    let done = false;
    const finish = (v) => { if (done) return; done = true; clearTimeout(timer); resolve(v); };
    st.pongWaiters = st.pongWaiters || [];
    st.pongWaiters.push(() => finish(true));
    try { socket.write(encodeFrame(OP.PING, EMPTY_FRAME)); } catch (_) { return finish(false); }
    const timer = setTimeout(() => finish(false), PROBE_MS);
  });
}

function send(sock, obj) {
  if (!sock.writable || !sock._open) return;
  try { sock.write(encodeFrame(OP.TEXT, Buffer.from(JSON.stringify(obj)))); }
  catch (e) { sock.destroy(); }
}

// ------------------------------------------------------ সকেট-রাজ্য
const sockets = new Map();       // sock → {token,user_id,role,convs:Set,alive,isAlive}
const pendingRings = new Map();  // "call_id:to" → {sock, to, conv, callId, timer}
const byUser = new Map();       // user_id → Set<sock>
let tailCursor = 0;              // messages.id কার্সর (গ্লোবাল)
let evtCursor = 0;               // message_events.id কার্সর (সংশোধন/রি-কল)
let sigCursor = 0;               // call_signals.id কার্সর (অ্যাডমিনের জোর-শেষ)
let ringsUnconfirmed = 0;        // পুলিং-প্রেরকের ডাক অ্যাক-বিহীন (গেট R29-এর মাপ)
let tailFails = 0;
const startedAt = Date.now();

/**
 * `auth_tokens.last_seen_at` তাজা করা — PHP-ই একমাত্র লেখক (§৪.১), তাই এটিও
 * PHP-কল। REST অনুরোধ এটি নিজেই করে; এখানে ধরা হয় **শুধু ws-সেশন** (ট্যাবে
 * বসে থাকা কিন্তু HTTP-কল না-করা ফোন) ও ডিসকানেক্টের সঠিক মুহূর্ত।
 */
function touch(st) {
  if (!st || !st.user_id || !st.tokenHint) return;
  phpCall('/api/ws_touch.php', { method: 'POST', token: st.tokenHint, body: {} })
    .catch(() => { /* ব্যর্থতা চুপ করে উপেক্ষা — presence তোলাই থাকে */ });
}

function joinConv(sock, conv) {
  const st = sockets.get(sock);
  if (!st || st.convs.has(conv)) return;
  st.convs.add(conv);
}

function broadcastToConv(conv, obj, exceptSock) {
  let n = 0;
  for (const [sock, st] of sockets) {
    if (sock === exceptSock) continue;
    if (st.convs.has(conv)) { send(sock, obj); n++; }
  }
  return n;
}

/**
 * কথোপকথনের সদস্যপদ PHP-তেই আছে — এই সকেটের টোকেন দিয়ে সেটি জিজ্ঞেস করে
 * সদস্য-সেট ফেরায় (মিল না খাওয়া/সদস্য না-থাকলে null)। ফলাফল সকেট-ক্যাশে
 * থাকে, তাই একটি কনেরশনে প্রতি conv-এ একবারই PHP-কল।
 *
 * কেন দরকার: কানেক্ট-সময় PHP যে `conversations[]` দিয়েছিল, তারপর **নতুন
 * কথোপকথন খুললে** সেটি কোনো সকেটের সাবস্ক্রিপশনেই থাকে না — ফলে পুরোনো
 * `signal` রিলে (শুধু সাবস্ক্রাইবারকে পাঠাত) রিং নীরবে ফেলে দিত। এটি সে-পথ
 * খোলে ও `to`-যাচাই করে।
 */
function verifyConv(sock, st, conv) {
  const hit = st.members.get(conv);
  if (hit) return Promise.resolve(hit);
  return phpCall('/api/ws_auth.php',
    { method: 'POST', token: st.tokenHint || '', body: { conversation_id: conv, origin: st.origin || '' } })
    .then((r) => {
      if (!r.json || r.json.ok !== true || r.json.allowed !== true) return null;
      const set = new Set(Array.isArray(r.json.members) ? r.json.members : []);
      if (!set.has(st.user_id)) return null;   // নিজের সদস্যপদ PHP-তে নেই → না
      st.members.set(conv, set);
      joinConv(sock, conv);                     // এই conv-এর ব্রডকাস্টও পাবে
      return set;
    });
}

/**
 * কল-সিগন্যাল রিলে — `to` থাকলে শুধু সেই ইউজারের সকেটে (PHP-যাচাই করা
 * সদস্য), না থাকলে পুরো কথোপকথনের সাবস্ক্রাইবারে। গ্রাহকের সকেট না-মিললে
 * প্রেরককে `signal:undelivered` দিয়ে জানিয়ে দেওয়া হয় — নীরবে হারায় না
 * (ফিল্ড-ফিডব্যাক: "কল দিলে অন্য মোবাইলে কোনো একশন হয় না")।
 */
async function relaySignal(sock, st, conv, to, out, members) {
  let n = 0;
  if (to) {
    if (!members.has(to)) return send(sock, { type: 'error', error: 'NOT_MEMBER', conv, to });
    const isRing = out.event === 'ring';
    for (const s of (byUser.get(to) || [])) {
      if (s === sock) continue;
      const rs = sockets.get(s);
      if (!rs) continue;
      if (isRing && !(await probePeer(s, rs))) {
        // কালো-গর্ত (R-৯): সকেট তালিকায় আছে, সাড়া দেয় না → রিং এখানে ফেললে
        // প্রেরক “কল হচ্ছে না” বলে অভিযোগ করবে। নামিয়ে দিয়ে প্রেরককে জানানো হয়।
        dropSocket(s, 'pre-ring-dead');
        continue;
      }
      joinConv(s, conv);      // ধরার পর যেন offer/answer/ICE-ও পায়
      send(s, out);
      n++;
    }
  } else {
    n = broadcastToConv(conv, out, sock);
  }
  if (!n && to) {
    send(sock, {
      type: 'signal:undelivered', conv, to,
      event: out.event, call_id: out.call_id,
    });
  } else if (n && to && out.event === 'ring') {
    // সকেট পাওয়া গেছে — এখন *নিশ্চিত* হওয়া পর্যন্ত দেখা হয় (R-৯)
    watchRing(sock, conv, to, String(out.call_id || ''));
  } else if (n && to && ['hangup', 'accept', 'cancel', 'decline'].includes(out.event)) {
    clearRing(String(out.call_id || ''), to);   // কল শেষ/ধরা — এই পিয়ারের নজর রেহাই
  }
  return n;
}

/**
 * রিং-নজর — **গ্রুপ-নিরাপদ কী**: `call_id + ':' + to`। একই কলে ৩ জনকে ডাকলে
 * প্রত্যেকের অ্যাক আলাদাভাবে দেখা হয় — একজন অ্যাক না-দিলেও বাকিদের নজর ভাঙে না
 * (P৯ মেশে এটিই শর্ত; `call_id`-একায় কী রাখলে তিনজনের নজর মিশে যেত)।
 * `ACK_MS`-এর ভেতর `event:'ack'` না-এলে প্রেরককে `signal:unconfirmed` —
 * "সকেট ছিল, নিশ্চিতকরণ ফেরেনি" (wss টানেলের কালো-গর্তের লক্ষণ; পুরোনো APK-তে
 * অ্যাক-কোড নেই, তাই এটি কল থামায় না, শুধু জানায়)।
 */
function ringKey(callId, to) { return String(callId) + ':' + String(to); }

function watchRing(sock, conv, to, callId) {
  if (!callId || !to) return;
  const key = ringKey(callId, to);
  clearRingKey(key);
  const timer = setTimeout(() => {
    const w = pendingRings.get(key);
    pendingRings.delete(key);
    if (!w) return;
    // `sock` খালি মানে প্রেরক **পুলিং-ফোনে** (সিগন্যাল HTTP-আউটবক্স দিয়ে এসেছে,
    // #৮৭) — তার কাছে কিছু পাঠানোর পথ নেই, তবু নজর রাখা হয়: লগে ও `/health`-এ
    // `rings_unconfirmed` ছাপ বসে, তাই "ডাক অদৃশ্য হয়ে গেছে" মাপা-অবস্থায় আলাদা
    // করা যায় (গেট R29)। পরে অ্যাক এলে নজর তবু রেহাই পায়।
    if (w.sock) {
      send(w.sock, { type: 'signal:unconfirmed', conv: w.conv, to: w.to, call_id: callId });
    }
    log('RING_UNCONFIRMED', String(w.to).slice(0, 8), 'call=' + String(callId).slice(0, 8)
      + ' after_ms=' + ACK_MS + (w.sock ? '' : ' caller=polling'));
    if (!w.sock) ringsUnconfirmed++;
  }, ACK_MS);
  pendingRings.set(key, { sock: sock, to: to, conv: conv, callId: String(callId), timer: timer });
}

function clearRingKey(key) {
  const w = pendingRings.get(key);
  if (!w) return;
  clearTimeout(w.timer);
  pendingRings.delete(key);
}

/** নজর মুছা — `to` দিলে শুধু সেই পিয়ারের, না দিলে ঐ কলের সব নজর। */
function clearRing(callId, to) {
  if (to) { clearRingKey(ringKey(callId, to)); return; }
  for (const [k, w] of pendingRings) {
    if (w.callId === String(callId)) clearRingKey(k);
  }
}

/** ক্যালি থেকে অ্যাক এলে: নজর শেষ + প্রেরককে ইতিমধ্যেই সিগন্যাল হিসেবে রিলে করা হয়েছে। */
function resolveRing(callId, userId) {
  const key = ringKey(callId, userId);
  if (!pendingRings.has(key)) return false;
  clearRingKey(key);
  log('RING_ACKED', String(userId).slice(0, 8), 'call=' + String(callId).slice(0, 8));
  return true;
}

function presenceSnapshot() {  const seen = new Map(); // user_id → since
  for (const [, st] of sockets) {
    if (!st.user_id) continue;
    if (!seen.has(st.user_id)) seen.set(st.user_id, st.since);
  }
  return [...seen.entries()].map(([id, since]) => ({ user_id: id, since }));
}

function publishPresence() {
  const snap = presenceSnapshot();
  for (const [sock] of sockets) send(sock, { type: 'presence', online: snap });
}

// --------------------------------------------- টেইল (PHP → নোটিফিকেশন)
async function tailOnce() {
  if (!secret) readSecret();
  // কী এখনো নেই → তবু একটি কল: PHP-র realtime_authorize() নিজেই
  // `uploads/realtime.key` তৈরি করে ফেলে, পরের টেইলে তা ধরা পড়ে।
  let res;
  try {
    res = await phpCall('/api/realtime_tail.php', {
      // ⚠️ প্যারাম-এর নাম `since_seq` (PHP এটিই পড়ে) — আগে `since_id` যাওয়ায়
      // কার্সর প্রয়োগ হতো না, প্রতি টেইলেই প্রথম ২০০ ইভেন্ট রিপ্লে হতো (মাপা)।
      query: { since_seq: String(tailCursor), since_evt: String(evtCursor),
        since_sig: String(sigCursor), key: secret },
    });
  } catch (e) {
    noteTailFailure('network: ' + e.message);
    return;
  }
  if (!res.json || res.json.ok !== true) {
    noteTailFailure('http ' + res.status + ' ' + (res.json && res.json.error));
    return;
  }
  tailFails = 0;
  const evs = res.json.events || [];
  for (const ev of evs) {
    tailCursor = Math.max(tailCursor, ev.id);
    broadcastToConv(ev.conv, {
      type: 'message:new', conv: ev.conv, seq: ev.seq,
      author: ev.author, kind: ev.kind, deleted: !!ev.deleted,
    });
  }
  if (evs.length >= 200) setImmediate(tailOnce); // বড় ব্যাচে দেরি করবে না

  // সংশোধন/রি-কল → `message:edited` / `message:deleted` (conv+seq বাদে কিছুই না)।
  // ইন-প্লেস UPDATE-তে নতুন messages.id বাড়ে না, তাই এদের আলাদা কার্সর লাগে —
  // না হলে ওপাশের ফোন পরিবর্তনটা পরবর্তী পূর্ণ-সিঙ্ক/অ্যাপ-রিলোড পর্যন্ত না-জানতেই
  // থাকত (মোছা বার্তা ফোনে থেকে যাওয়া)। ক্লায়েন্ট নোটিশ পেলে লক্ষ্য-পুল
  // (`messages_pull.php?conversation_id=…&seqs=…`) নেয় — কনটেন্ট তখনও PHP-র
  // সদস্যপদ-যাচাই পেরিয়ে আসে (N-৪/N-১৩ অটুট)।
  const chs = res.json.changes || [];
  for (const ch of chs) {
    evtCursor = Math.max(evtCursor, ch.id);
    broadcastToConv(ch.conv, {
      type: ch.type === 'deleted' ? 'message:deleted' : 'message:edited',
      conv: ch.conv, seq: ch.seq, event_id: ch.id,
    });
  }
  if (chs.length >= 200) setImmediate(tailOnce);

  // সার্ভার-পাঠানো কল-সিগন্যাল (অ্যাডমিনের «জোর করে শেষ»): গন্তব্যের সব
  // সকেটে `signal` হিসেবে ছাড়া হয় — ফোন/ব্রাউজার নিজের `hangup` শাখাতেই
  // স্ক্রিন ভেঙে ফেলে, নতুন প্রোটোকল শিখতে হয় না। `verifyConv`-এর সদস্যপদ
  // চেক এখানে লাগে না: সারিটি PHP-ই তৈরি করেছে (যে কেবল admin পারে)।
  const sigs = res.json.signals || [];
  for (const s of sigs) {
    sigCursor = Math.max(sigCursor, s.id);
    const list = byUser.get(s.to) || new Set();
    // ফ্রেম PHP-ই সাজায় (`realtime_tail.php`): অ্যাডমিনের force-end-এর
    // সারিতে শুধু `event`, আর `call_signal_send.php`-এর সারিতে `mode`/
    // `payload` (SDP/ICE)ও থাকে — পুল-করী ফোনের ফ্রেমের সঙ্গে হুবহু এক।
    const frame = Object.assign({}, s.frame || {}, { to: null });
    for (const sk of list) send(sk, frame);
    // **#৮৭-এর ws-অর্ধ (গেট R29):** আউটবক্সে-লেখা ডাকও এখানে ws-ডাকিনীর কাছে
    // পৌঁছায়, তাই ws-পথের নজর/রেহাই এই পাথেও চলতে হবে — নাহলে "পুলিং-ফোন থেকে
    // ডাকা" কালে অ্যাক-বিহীন ব্যর্থতা সম্পূর্ণ অদৃশ্য থাকত।
    const callId = String(s.call || frame.call_id || '');
    if (s.event === 'ring' && callId && s.to) {
      // প্রেরকের নোটিফিকেশন-সকেট: ws-থাকলে সেই (পুরোনো R21/R22-এর মতো
      // `signal:unconfirmed` পায়), পুলিং-হলে `null` → লগ+`/health`-কাউন্টই প্রমাণ
      const callerSock = (byUser.get(s.from) || new Set()).values().next().value || null;
      watchRing(callerSock, s.conv, s.to, callId);
    } else if (callId) {
      // অ্যাক/ধরা/কাটা/অস্বীকার **ডাকিনীর পক্ষ থেকে** এলে তার নজর রেহাই —
      // নজরের কী `call_id:ডাকিনী`, তাই এখানে `s.from` (আঁটাকারী), `s.to` নয়
      if (s.event === 'ack') resolveRing(callId, s.from);
      else if (['hangup', 'accept', 'cancel', 'decline'].includes(s.event)) {
        clearRing(callId, s.from);
      }
    }
  }
  if (sigs.length >= 200) setImmediate(tailOnce);
}

function noteTailFailure(why) {
  tailFails++;
  if (tailFails === 1 || tailFails % 20 === 0) log('TAIL_FAIL', why);
  if (!secret && tailFails % 25 === 0) readSecret();
}

// ------------------------------------------------------- কল-সূপ (P৯-সহ)
let sweepOk = 0;
let sweepFails = 0;
let sweepLast = '';
let faults = 0;

/**
 * `realtime_sweep.php` ডাকে — আটকে-থাকা `ringing`/`active` সেশন শেষ করে।
 * ব্যর্থ হলে কল-ফিচার নড়ে না (সার্ভার তবু রিলে করে), শুধু লগ ও কাউন্ট বাড়ে,
 * কারণ এটি সুবিধা (লগ-সততা), ডেলিভারি-পথ নয়।
 */
async function sweepOnce() {
  if (!secret) { if (!readSecret()) return; }
  const res = await phpCall('/api/realtime_sweep.php', { query: { key: secret } });
  if (!res.json || res.json.ok !== true) {
    sweepFails++;
    if (sweepFails === 1 || sweepFails % 10 === 0) {
      log('SWEEP_FAIL', 'http=' + res.status, JSON.stringify(res.json || {}).slice(0, 120));
    }
    return;
  }
  sweepOk++;
  sweepLast = new Date().toISOString();
  const j = res.json;
  if (j.ringing_before !== j.ringing_after || j.active_before !== j.active_after) {
    log('SWEEP', 'ringing ' + j.ringing_before + '→' + j.ringing_after,
      'active ' + j.active_before + '→' + j.active_after, 'users=' + j.users);
  }
}

// --------------------------------------------------------- HTTP (/health)
const server = http.createServer((req, res) => {
  const u = (req.url || '').split('?')[0];
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  if (u === '/health') {
    res.end(JSON.stringify({
      ok: true,
      up_s: Math.round((Date.now() - startedAt) / 1000),
      sockets: sockets.size,
      users: byUser.size,
      tail_id: tailCursor,
      evt_id: evtCursor,                       // সংশোধন/রি-কল কার্সর (গেট R২৮)
      tail_fails: tailFails,
      has_key: !!secret,
      ping_ms: PING_MS, alive_ms: ALIVE_MS, alive_miss: ALIVE_MISS,   // প্রেসেন্স-নীতি দৃশ্যমান
      probe_ring: PROBE_RING, probe_ms: PROBE_MS,   // R-৯ রিং-প্রোব (গেট R২৫/R২৫b)
      sig_id: sigCursor,                         // সার্ভার-পাঠানো কল-সিগন্যাল কার্সর
      rings_pending: pendingRings.size,          // নজরে-থাকা ডাক (ws ও HTTP দুই পথ)
      rings_unconfirmed: ringsUnconfirmed,       // পুলিং-প্রেরকের ডাক অ্যাক ছাড়া (R29)
      sweep_ok: sweepOk, sweep_fails: sweepFails, sweep_last: sweepLast,
      faults,                              // uncaught/unhandled — মারা যায়নি, লগ হয়েছে
      api_base: API_BASE,
    }));
    return;
  }
  res.statusCode = 404;
  res.end(JSON.stringify({ ok: false, error: 'NOT_FOUND' }));
});

// --------------------------------------------------- WebSocket আপগ্রেড
server.on('upgrade', (req, socket) => {
  const key = req.headers['sec-websocket-key'];
  if (!key) { socket.destroy(); return; }
  const accept = crypto.createHash('sha1')
    .update(key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64');
  socket.write('HTTP/1.1 101 Switching Protocols\r\n'
    + 'Upgrade: websocket\r\nConnection: Upgrade\r\n'
    + `Sec-WebSocket-Accept: ${accept}\r\n\r\n`);

  // ── টোকেন: header → URL query param (fallback) ────────────────────────────
  // Flutter `dart:io` WebSocket.connect() কিছু Android version-এ `Authorization`
  // header পাঠায় না (HttpClient upgrade request-এ header strip হয়)। তাই
  // `ws://host:8090/?token=xxx` URL query param-কেও fallback হিসেবে গ্রহণ করা হয়।
  // মান একই token — নিরাপত্তা পরিবর্তন হয়নি (LAN-only, HTTP not HTTPS)।
  let token = (req.headers.authorization || '').replace(/^Bearer\s+/i, '').trim();
  if (!token) {
    try {
      const reqUrl = new URL(req.url || '/', 'http://localhost');
      token = (reqUrl.searchParams.get('token') || '').trim();
    } catch (_) { /* URL parse fail — token খালিই থাকবে */ }
  }
  // ব্রাউজার কানেক্টে `Origin` থাকে (Flutter পাঠায় না) — অনুমোদনের সিদ্ধান্ত
  // PHP-তেই, তাই এটি শুধু *বহন* করে দেওয়া হয় (V3 #৫৯)
  const origin = String(req.headers.origin || '');
  socket._open = true;
  socket._buf = EMPTY_FRAME;
  socket._frag = [];
  const st = { user_id: null, role: null, convs: new Set(), members: new Map(),
               alive: true, since: Date.now(), isAlive: true, misses: 0, tokenHint: token,
               lastInbound: Date.now(), pongWaiters: [],
               origin: origin, recent: [] };
  sockets.set(socket, st);
  socket.on('close', () => dropSocket(socket, 'close'));
  socket.on('error', () => dropSocket(socket, 'error'));
  socket.on('data', (chunk) => onData(socket, chunk));

  // অনুমোদন PHP-তেই (auth_tokens এক সত্য-উৎস); নির্দিষ্ট সময়ের বেশি হলে বন্ধ।
  // এই ডেডলাইন দুই পথেই প্রযোজ্য: হেডার/কোয়েরি-টোকেন (ফোন) এবং ইন-ব্যান্ড
  // `{type:'auth'}` (ব্রাউজার)। auth সফলে হলে `st.user_id` বসে → টাইমার নিষ্ক্রিয়।
  const timeout = setTimeout(() => {
    if (!st.user_id) { send(socket, { type: 'error', error: 'AUTH_TIMEOUT' }); dropSocket(socket, 'auth-timeout'); }
  }, AUTH_MS);

  if (!token) {
    // ব্রাউজার `new WebSocket()`-এ হেডার পাঠাতে **পারে না**; `rtc.js` প্রথম
    // বার্তায় `{type:'auth', token}` পাঠায়। আগে এখানেই `no-token`-এ ড্রপ হত,
    // তাই সেই বার্তা পৌঁছানোর আগেই সকেট মরত → অ্যাডমিন প্যানেল প্রতি ~৪ সে.-এ
    // রি-কানেক্ট লুপে চলত (মাপা: লগে `DROP (unauth) reason=no-token` ৪ সে.
    // পরপর, আর netstat-এ ফোনের সকেট ESTABLISHED অথচ প্যানেল নীরব)।
    // এখন: AUTH_MS (৫ সে.) মধ্যে ইন-ব্যান্ড auth না-এলে `auth-timeout`-এ বন্ধ —
    // অননুমোদিত সকেট টিকে থাকে না। গেট R২৬।
    log('WAIT_AUTH', '(unauth)', 'ms=' + AUTH_MS, 'sockets=' + sockets.size);
  } else {
  phpCall('/api/ws_auth.php', { method: 'POST', token, body: { origin: st.origin || '' } })
    .then((r) => {
      clearTimeout(timeout);
      if (!r.json || r.json.ok !== true || !r.json.user_id) {
        send(socket, { type: 'error', error: (r.json && r.json.error) || 'BAD_TOKEN' });
        dropSocket(socket, 'auth-rejected');
        return;
      }
      st.user_id = r.json.user_id;
      st.role = r.json.role || 'teacher';
      for (const c of (r.json.conversations || [])) st.convs.add(c);
      if (!byUser.has(st.user_id)) byUser.set(st.user_id, new Set());
      byUser.get(st.user_id).add(socket);
      socket._open = true;
      touch(st);                       // ws-দখলও "সদ্য সক্রিয়" গণনা হয়
      send(socket, {
        type: 'ready', user_id: st.user_id, role: st.role,
        conversations: [...st.convs], server_time: Date.now(),
      });
      // পুনঃসংযোগে হারানো রিং ফেরানো (ws_auth.php-এর `pending_rings`)।
      // সকেট Doze/নেট-হাতবদলে কাটার ফাঁকে আসা `ring` আগে চিরতরে হারাত —
      // এখন ফোন/প্যানেল আবার সংযুক্ত হলে ২০-সে. জানালার রিংটাই পায়।
      // সার্ভার-পাশ সীমা: শুধু `ring`, শুধু ringing/active সেশন (ওপরে ws_auth)।
      for (const frame of (r.json.pending_rings || [])) {
        try { send(socket, frame); } catch (_) {}
      }
      publishPresence();
      log('AUTH_OK', st.user_id.slice(0, 8), 'convs=' + st.convs.size,
        'sockets=' + sockets.size);
    })
    .catch((e) => {
      clearTimeout(timeout);
      send(socket, { type: 'error', error: 'AUTH_UNAVAILABLE' });
      log('AUTH_ERR', e.message);
      dropSocket(socket, 'auth-unavailable');
    });
  }
});

function dropSocket(socket, reason) {
  const st = sockets.get(socket);
  sockets.delete(socket);
  socket._open = false;
  // ⚠️ মাপা প্রয়োজন (২০২৬-১১-০৪): R১৬/wss-টানেলে কখন সকেট ছাড়া হয়েছে তা
  // লগ না-থাকলে গেটের "presence কেন নামেনি" ব্যর্থতা ডিবাগ করা যায় না।
  // প্রতিটি ড্রপ এখন এক লাইনে: কে, কেন, কয়টি সকেট বাকি।
  log('DROP', st && st.user_id ? String(st.user_id).slice(0, 8) : '(unauth)',
    'reason=' + (reason || 'explicit'), 'sockets=' + sockets.size);
  // প্রেরকের সকেট মরলে তার নজরও বাতিল (মৃত সকেটে লিখব না)
  for (const [cid, w] of pendingRings) {
    if (w.sock === socket) clearRingKey(cid);
  }
  if (st && st.user_id) {
    touch(st);                         // শেষ সক্রিয়তা = এই মুহূর্ত
    const set = byUser.get(st.user_id);
    if (set) { set.delete(socket); if (!set.size) byUser.delete(st.user_id); }
    publishPresence();
  }
  try { socket.destroy(); } catch (_) { /* already gone */ }
}

function onData(socket, chunk) {
  const st = sockets.get(socket);
  if (!st) return;
  socket._buf = Buffer.concat([socket._buf, chunk]);
  if (socket._buf.length > 2 * 1024 * 1024) { dropSocket(socket, 'buffer-oversize'); return; }
  for (;;) {
    const f = decodeFrame(socket._buf);
    if (!f) return;
    if (f.error) { dropSocket(socket, 'bad-frame'); return; }
    socket._buf = socket._buf.subarray(f.consumed);
    if (f.opcode === OP.CLOSE) {
      try { socket.write(encodeFrame(OP.CLOSE, EMPTY_FRAME)); } catch (_) { }
      dropSocket(socket, 'client-close'); return;
    }
    if (f.opcode === OP.PING) { socket.write(encodeFrame(OP.PONG, f.payload)); continue; }
    if (f.opcode === OP.PONG) { st.isAlive = true; st.lastInbound = Date.now(); drainPongs(st); continue; }
    if (f.opcode === OP.TEXT) {
      let text = f.payload.toString('utf8');
      if (!f.fin) { socket._frag.push(text); continue; }
      if (socket._frag.length) { text = socket._frag.join('') + text; socket._frag = []; }
      onMessage(socket, st, text);
    }
  }
}

/** ৬০ সে.-এর স্লাইডিং উইন্ডোয় inbound ফ্রেম-গণনা; সীমা ছুঁলে `true`। */
function overRate(st) {
  const now = Date.now();
  if (!st.recent) st.recent = [];
  st.recent.push(now);
  // উইন্ডোর বাইরেরগুলো ফেলে দেওয়া — লিস্ট কখনো অসীমে বাড়বে না
  const cutoff = now - 60000;
  while (st.recent.length && st.recent[0] <= cutoff) st.recent.shift();
  if (st.recent.length > 1000) st.recent.splice(0, st.recent.length - 1000);
  return st.recent.length > MSGS_PER_MIN;
}

function onMessage(socket, st, text) {
  let m;
  try { m = JSON.parse(text); } catch (_) { return send(socket, { type: 'error', error: 'BAD_JSON' }); }
  st.isAlive = true;
  st.lastInbound = Date.now();

  // ফ্লাড-লিমিট (V3 #৫৯): ৬০ সে. স্লাইডিং উইন্ডোয় `MSGS_PER_MIN`-এর বেশি
  // inbound ফ্রেম = প্রোগ্রাম-স্তরে অস্বাভাবিক → বাংলা-বার্তাসহ সকেট বন্ধ।
  if (st.throttled) return;                  // ইতিমধ্যে বন্ধ-পথে, আর কিছু করি না
  if (overRate(st)) {
    st.throttled = true;
    send(socket, { type: 'error', error: 'RATE_LIMITED', limit_per_min: MSGS_PER_MIN });
    log('RATE_LIMITED', String(st.user_id || '?').slice(0, 8), 'per_min=' + MSGS_PER_MIN);
    setTimeout(() => dropSocket(socket, 'rate-limit'), 150);   // এরর-ফ্রেমটি আগে পৌঁছাক
    return;
  }

  const type = m.type;

  // ── Post-connect auth: ব্রাউজার/পুরনো APK যদি header-এ token না পাঠায় ──
  // Flutter `dart:io` কিছু Android build-এ upgrade header strip করে।
  // তাই connect-এর পর `{type:'auth', token:'...'}` পাঠিয়েও auth করা যাবে।
  // শুধুমাত্র এখনো unauthenticated socket-এর জন্য।
  if (type === 'auth') {
    if (st.user_id) return;  // ইতিমধ্যে authenticated — উপেক্ষা
    const msgToken = String(m.token || '').trim();
    if (!msgToken) return send(socket, { type: 'error', error: 'NO_TOKEN' });
    st.tokenHint = msgToken;
    phpCall('/api/ws_auth.php', { method: 'POST', token: msgToken, body: { origin: st.origin || '' } })
      .then((r) => {
        if (!r.json || r.json.ok !== true || !r.json.user_id) {
          send(socket, { type: 'error', error: (r.json && r.json.error) || 'BAD_TOKEN' });
          dropSocket(socket, 'auth-rejected-msg');
          return;
        }
        st.user_id = r.json.user_id;
        st.role    = r.json.role || 'teacher';
        for (const c of (r.json.conversations || [])) st.convs.add(c);
        if (!byUser.has(st.user_id)) byUser.set(st.user_id, new Set());
        byUser.get(st.user_id).add(socket);
        socket._open = true;
        touch(st);
        send(socket, {
          type: 'ready', user_id: st.user_id, role: st.role,
          conversations: [...st.convs], server_time: Date.now(),
        });
        publishPresence();
        log('AUTH_OK_MSG', st.user_id.slice(0, 8), 'convs=' + st.convs.size, 'sockets=' + sockets.size);
      })
      .catch((e) => {
        send(socket, { type: 'error', error: 'AUTH_UNAVAILABLE' });
        log('AUTH_ERR_MSG', e.message);
        dropSocket(socket, 'auth-unavailable-msg');
      });
    return;
  }

  if (type === 'subscribe') {
    const conv = String(m.conv || '');
    if (!conv) return;
    // membership-সিদ্ধান্ত PHP-তেই (Node অনুমান করে না)
    phpCall('/api/ws_auth.php', { method: 'POST', token: st.tokenHint || '', body: { conversation_id: conv, origin: st.origin || '' } })
      .then((r) => {
        if (r.json && r.json.ok === true && r.json.allowed === true) {
          joinConv(socket, conv);
          send(socket, { type: 'subscribed', conv });
        } else {
          send(socket, { type: 'error', error: 'NOT_MEMBER', conv });
        }
      })
      .catch(() => send(socket, { type: 'error', error: 'AUTH_UNAVAILABLE', conv }));
    return;
  }

  if (type === 'typing') {
    const conv = String(m.conv || '');
    if (conv && st.convs.has(conv)) {
      broadcastToConv(conv, { type: 'typing', conv, from: st.user_id }, socket);
    }
    return;
  }

  if (type === 'read') {
    const conv = String(m.conv || '');
    if (conv && st.convs.has(conv)) {
      broadcastToConv(conv, { type: 'read', conv, by: st.user_id, seq: m.seq || 0 }, socket);
    }
    return;
  }

  // P৪/পরে: কল-সিগন্যালিং (offer/answer/ICE/ring/accept/reject/hangup)
  // — Node কিছুই সংরক্ষণ করে না, শুধু PHP-যাচাই করা সদস্যদের মধ্যে পাঠায়।
  if (type === 'signal') {
    const conv = String(m.conv || '');
    if (!conv || !st.user_id) return;
    const to = m.to ? String(m.to) : '';
    // ক্যালি-অ্যাপের নিশ্চিতকরণ — নজরের টাইমার বাতিল (রিলে নিচেই হবে)
    if (m.event === 'ack') resolveRing(String(m.call_id || ''), st.user_id);
    const out = {
      type: 'signal', conv, from: st.user_id,
      call_id: m.call_id || null, to: to || null,
      event: m.event || null,
      payload: m.payload === undefined ? null : m.payload,
    };
    // #৯৮ — **বাকি স্কেলার চাবিও এগিয়ে দাও:** আগের হোয়াইটলিস্টে `mode`
    // (ভিডিও-ডাক) আর `group`/`creator` (গ্রুপ-ডাক) **ফেলে যেত**, ফলে ws-
    // সংযুক্ত ফোনে ভিডিও ডাক **অডিও স্ক্রিনে** রিং হতো (মাপা ০৭/Nov ১৫:২১:
    // `call_sessions.mode=video`, ক্যালির স্ক্রিন অডিও)। পুল-পথ
    // (`realtime_tail.php`) payload-এর অতিরিক্ত চাবি মার্জ করে হুবহু ফ্রেম
    // দেয় — এখন ws-ও দেয়, যাতে নতুন চাবি ভবিষ্যতে আবার নীরবে না-হারায।
    // সার্ভার-অধিকার চারটি (`type`/`conv`/`from`/`to`) ক্লায়েন্ট-দেওয়া মান
    // বদলাবে না; বস্তু/অ্যারে ও ৬৪+ অক্ষরের স্ট্রিং এগানো হয় না (বাল্ক
    // রিলে-অ্যাম্প্লিফিকেশন আটকাতে — ভারী জিনিসের ঠিকানা `payload`)।
    for (const k of Object.keys(m)) {
      if (k === 'type' || k === 'conv' || k === 'from' || k === 'to') continue;
      if (Object.prototype.hasOwnProperty.call(out, k)) continue;
      const v = m[k];
      const t = typeof v;
      if (t !== 'string' && t !== 'number' && t !== 'boolean') continue;
      if (t === 'string' && v.length > 64) continue;
      out[k] = v;
    }
    verifyConv(socket, st, conv)
      .then((members) => {
        if (!members) return send(socket, { type: 'error', error: 'NOT_MEMBER', conv });
        relaySignal(socket, st, conv, to, out, members)
          .catch(() => send(socket, { type: 'error', error: 'RELAY_FAILED', conv }));
      })
      .catch(() => send(socket, { type: 'error', error: 'AUTH_UNAVAILABLE', conv }));
    return;
  }

  if (type === 'ping') return send(socket, { type: 'pong', t: m.t });
}

// ---------------------------------------------------- টাইমার
setInterval(() => { tailOnce().catch(() => { }); }, TAIL_MS);
setInterval(() => {
  for (const [sock, st] of sockets) {
    if (!st.isAlive) {
      st.misses = (st.misses || 0) + 1;
      if (st.misses >= ALIVE_MISS) { dropSocket(sock, 'alive-timeout'); continue; }
    } else {
      st.misses = 0;
    }
    st.isAlive = false;
    try { sock.write(encodeFrame(OP.PING, EMPTY_FRAME)); } catch (_) { dropSocket(sock, 'ping-write-failed'); }
  }
}, PING_MS);
setInterval(publishPresence, ALIVE_MS);
// P২.৩: সক্রিয় সকেটগুলোর last_seen ৬০ সে. পরপর তাজা (REST-কল না-করলেও)
setInterval(() => { for (const [, st] of sockets) touch(st); }, 60000);

server.listen(PORT, HOST, () => {
  log('LISTENING', HOST + ':' + PORT, 'api=' + API_BASE, 'tail=' + TAIL_MS + 'ms',
    'sweep=' + SWEEP_MS + 'ms',
    'key=' + (secret ? 'yes' : 'no (PHP প্রথম কলে বানাবে)'));
  // চালু হওয়ামাত্র একবার সূপ: আগের প্রসেস মরে গেলে ঝুলে-থাকা ringing সারিগুলো
  // এখনই `missed` হয় (অ্যাডমিন-কার্ড ও "ব্যস্ত" স্ট্যাটাস দুটোই তখন সত্যি হয়)
  setTimeout(() => { sweepOnce().catch(() => { }); }, 1500);
});
setInterval(() => { sweepOnce().catch(() => { }); }, SWEEP_MS);

// ⚠️ মাপা ২০২৬-১১-০৪ সকাল: রাতের বেলা সার্ভার প্রসেস নীরবে উঠে গেছে
// (`TAIL_FAIL http 500 DB_ERROR`-এর পর কোনো লাইন নেই, কোনো stack trace-ও না) —
// ফলে অ্যাডমিন পাতা "রিয়েলটাইম সার্ভার বন্ধ" দেখায় আর ফোনে কোনো পুশ যায় না।
// একটি দুর্ঘটনায় পুরো রিয়েলটাইম মরে যাওয়া অস্বীকার: লগ করো, চলতে থাকো।
process.on('uncaughtException', (e) => {
  faults++;
  log('FAULT_uncaught', (e && e.stack ? String(e.stack).split('\n')[0] : String(e)).slice(0, 300));
});
process.on('unhandledRejection', (e) => {
  faults++;
  log('FAULT_rejection', String((e && e.message) || e).slice(0, 300));
});

process.on('SIGINT', () => { log('STOPPING'); process.exit(0); });
