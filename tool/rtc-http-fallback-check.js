/**
 * tool/rtc-http-fallback-check.js — গেট (#১০০): শেয়ার্ড-হোস্টিংয়ে (ws নেই)
 * ব্রাউজার-কল কীভাবে চলে — `assets/rtc.js`-এর HTTP সিগন্যাল-ফলব্যাক।
 *
 * কেন: লাইভে Node ws নেই, আর আগের `sendSignal()`/শোনা দুটোই শুধু WebSocket-এ
 * ছিল → অ্যাডমিন ব্রাউজার থেকে কল রিং-ই করত না। এই গেট stub-পরিবেশে (ws বন্ধ)
 * প্রমাণ করে: (১) সিগন্যাল `call_signal_send.php`-এ যায়, ws-ফ্রেমের extra
 * (mode/payload) অটুট; (২) ws খোলা থাকলে ws-ই ব্যবহার হয়; (৩) `pollSignals()`
 * `call_signals_pull.php`-এর ফ্রেম `handleWsMessage()`-এ ঢালে ও কার্সর এগোয়;
 * (৪) প্রথম পুলে পুরোনো সিগন্যাল বাজে না; (৫) ws-পথ সাবফোল্ডার-নিরপেক্ষ।
 *
 * চালান: node tool/rtc-http-fallback-check.js
 * আউটপুট: শেষ লাইনে RTC_HTTP_FALLBACK_OK (ব্যর্থ হলে exit 1)
 */
'use strict';

const fs = require('fs');
const path = require('path');
const vm = require('vm');

// নেতিবাচক-নিয়ন্ত্রণের জন্য RTC_FILE=<আলাদা কপি> দেওয়া যায়
const RTC = process.env.RTC_FILE || path.join(__dirname, '..', 'server', 'admin', 'assets', 'rtc.js');
const src = fs.readFileSync(RTC, 'utf8');

let fails = 0;
function gate(name, cond, detail) {
  console.log((cond ? 'PASS ' : 'FAIL ') + name + (detail ? '  [' + detail + ']' : ''));
  if (!cond) fails++;
}

// ------------------------------------------------------------------ stub ----
const calls = [];        // fetch-রেকর্ড
let pullReply = { ok: true, max_id: 0, signals: [] };

function fakeFetch(url, opts) {
  calls.push({ url: String(url), opts: opts || {} });
  if (String(url).indexOf('call_signals_pull.php') !== -1) {
    return Promise.resolve({ json: () => Promise.resolve(pullReply) });
  }
  return Promise.resolve({ json: () => Promise.resolve({ ok: true, id: 1 }) });
}

function WS() { this.readyState = 3; }
WS.OPEN = 1;

const sandbox = {
  window: {
    location: { protocol: 'http:', hostname: '127.0.0.1', pathname: '/Jamiatussunnah_apps/admin/chat.php' },
    isSecureContext: true,
  },
  document: { getElementById: () => null },
  navigator: {},
  WebSocket: WS,
  Audio: function () { this.autoplay = false; },
  RTCPeerConnection: function () {},
  fetch: fakeFetch,
  setInterval: () => 1,
  clearInterval: () => {},
  setTimeout: setTimeout,
  clearTimeout: clearTimeout,
  console: console,
};
sandbox.window.WebSocket = WS;

vm.createContext(sandbox);
vm.runInContext(src, sandbox, { filename: 'rtc.js' });

const Mgr = sandbox.window.BrowserCallManager;
gate('RTC1 BrowserCallManager লোড হয়', typeof Mgr === 'function');

(async () => {
  if (typeof Mgr !== 'function') { finish(); return; }

  const m = new Mgr({
    apiBase: 'https://live.example/api',
    authToken: 'TOK',
    currentUserId: 'U1',
    currentUserName: 'Admin',
    iceServers: [],
  });
  m.ws = { readyState: 3 };   // ws বন্ধ
  m.wsIsOpen = () => false;

  // ১) ws বন্ধ → HTTP আউটবক্স, extra অটুট
  m.convId = 'C1';
  m.callId = 'K1';
  calls.length = 0;
  m.sendSignal({ event: 'offer', to: 'U2', payload: { sdp: 'SDP-X', type: 'offer' } });
  await new Promise((r) => setTimeout(r, 10));
  const send = calls.find((c) => c.url.indexOf('call_signal_send.php') !== -1);
  let body = {};
  try { body = JSON.parse(send.opts.body || '{}'); } catch (_) {}
  gate('RTC2 ws বন্ধ → call_signal_send.php',
    !!send, send ? send.url : 'কোনো fetch নেই');
  gate('RTC3 call_id/event/to ঠিক',
    body.call_id === 'K1' && body.event === 'offer' && body.to === 'U2',
    JSON.stringify(body).slice(0, 120));
  gate('RTC4 payload/mode extra-তে (ws-ফ্রেম-আকৃতি)',
    body.extra && body.extra.payload && body.extra.payload.sdp === 'SDP-X'
      && body.extra.type === undefined && body.extra.call_id === undefined,
    JSON.stringify(body.extra || {}).slice(0, 120));

  // ২) ws খোলা → ws-ই (HTTP নয়)
  calls.length = 0;
  let sentWs = null;
  m.wsIsOpen = () => true;
  m.sendWs = (frame) => { sentWs = frame; return true; };
  m.sendSignal({ event: 'ice', to: 'U2', payload: { candidate: 'cand' } });
  await new Promise((r) => setTimeout(r, 10));
  gate('RTC5 ws খোলা → ws-ফ্রেম, HTTP নয়',
    !!sentWs && sentWs.type === 'signal' && sentWs.event === 'ice' && calls.length === 0,
    sentWs ? sentWs.type + '/' + sentWs.event : 'ws-ফ্রেম নেই');

  // ৩) pollSignals — ফ্রেম handleWsMessage-এ, কার্সর এগোয়
  m.wsIsOpen = () => false;
  m.sigPrimed = true;
  m.sigAfter = 3;
  let handled = [];
  m.handleWsMessage = (s) => handled.push(s);
  pullReply = {
    ok: true, max_id: 9,
    signals: [
      { type: 'signal', event: 'ring', call_id: 'K1', conv: 'C1', from: 'U2', to: 'U1', mode: 'video' },
      { type: 'signal', event: 'offer', call_id: 'K1', conv: 'C1', from: 'U2', to: 'U1', payload: { sdp: 'S' } },
    ],
  };
  await m.pollSignals();
  gate('RTC6 pull-ফ্রেম handleWsMessage-এ যায়',
    handled.length === 2 && handled[0].event === 'ring' && handled[0].mode === 'video',
    'handled=' + handled.length);
  gate('RTC7 sigAfter = max_id', m.sigAfter === 9, 'sigAfter=' + m.sigAfter);

  // ৪) প্রথম পুলে পুরোনো সিগন্যাল বাজে না, শুধু কার্সর
  m.sigPrimed = false;
  m.sigAfter = 0;
  handled = [];
  await m.pollSignals();
  gate('RTC8 প্রথম পুলে পুরোনো ring বাজে না (prime-skip)',
    handled.length === 0 && m.sigAfter === 9, 'handled=' + handled.length + ' after=' + m.sigAfter);

  // ৫) ws-পথ সাবফোল্ডার-নিরপেক্ষ
  sandbox.window.location = { protocol: 'https:', hostname: 'jamiatussunnah.example', pathname: '/admin/chat.php' };
  const liveUrl = m.detectWsUrl();
  sandbox.window.location = { protocol: 'https:', hostname: '127.0.0.1', pathname: '/Jamiatussunnah_apps/admin/call.php' };
  const localUrl = m.detectWsUrl();
  gate('RTC9 লাইভ root-এ /ws/', liveUrl === 'wss://jamiatussunnah.example/ws/', liveUrl);
  gate('RTC10 লোকাল সাবফোল্ডার /Jamiatussunnah_apps/ws/',
    localUrl === 'wss://127.0.0.1/Jamiatussunnah_apps/ws/', localUrl);

  finish();
})();

function finish() {
  console.log(fails === 0 ? 'RTC_HTTP_FALLBACK_OK' : 'RTC_HTTP_FALLBACK_FAILURES=' + fails);
  process.exit(fails === 0 ? 0 : 1);
}
