#!/usr/bin/env node
/**
 * tool/realtime-server/ws-touch-client.js — রিয়েলটাইম সার্ভারে **একটি খালি সকেট**
 * খুলে `ready` ফ্রেমটি আসা পর্যন্ত অপেক্ষা করে, তারপর বেরিয়ে আসে।
 *
 * কাজ: গেট `tool/presence-touch-check.php` প্রমাণ করে যে ws-কানেক্টে
 * `auth_tokens.last_seen_at` তাজা হয় (কোনো REST অনুরোধ ছাড়াই)। Node-র own
 * raw হ্যান্ডশেকই ব্যবহার করা হয়েছে যাতে undici/`WebSocket` API-র ভার্সন-ভেদে
 * গেট ভেঙে না যায় (এই প্রজেক্টের নীতি: শূন্য ডিপেন্ডেন্সি)।
 *
 *   node tool/realtime-server/ws-touch-client.js ws://127.0.0.1:8090/ <token>
 *   exit 0 = ready পেয়েছে, 1 = পায়নি/ব্যর্থ
 */
'use strict';
const net = require('net');
const tls = require('tls');
const crypto = require('crypto');
const fs = require('fs');

const url = process.argv[2] || 'ws://127.0.0.1:8090/';
const token = process.argv[3] || '';
if (!token) { console.log('NO_TOKEN'); process.exit(2); }

const u = new URL(url);
const secure = u.protocol === 'wss:';
const port = parseInt(u.port || (secure ? 443 : 80), 10);
const key = crypto.randomBytes(16).toString('base64');

function decode(buf) {                    // সার্ভার→ক্লায়েন্ট ফ্রেম (আনমাস্কড)
  if (buf.length < 2) return null;
  const len0 = buf[1] & 0x7f;
  let off = 2, len = len0;
  if (len0 === 126) { if (buf.length < 4) return null; len = buf.readUInt16BE(2); off = 4; }
  else if (len0 === 127) { if (buf.length < 10) return null; len = Number(buf.readBigUInt64BE(2)); off = 10; }
  if (buf.length < off + len) return null;
  return { op: buf[0] & 0x0f, payload: buf.subarray(off, off + len), consumed: off + len };
}

let sock;
const opts = { host: u.hostname, port };
if (secure) {
  const caFile = require('path').join(__dirname, '..', 'lan-tls', 'dakhila-lan-ca.crt');
  if (fs.existsSync(caFile)) opts.ca = fs.readFileSync(caFile);
  if (!/^\d+\.\d+\.\d+\.\d+$/.test(u.hostname)) opts.servername = u.hostname;
  sock = tls.connect(opts);
} else {
  sock = net.connect(opts);
}

let up = false, buf = Buffer.alloc(0);
const timer = setTimeout(() => { console.log('TIMEOUT'); process.exit(1); }, 12000);

sock.on('error', (e) => { clearTimeout(timer); console.log('ERROR ' + e.message); process.exit(1); });
sock.on(secure ? 'secureConnect' : 'connect', () => {
  sock.write(`GET ${u.pathname || '/'} HTTP/1.1\r\nHost: ${u.host}\r\n`
    + 'Upgrade: websocket\r\nConnection: Upgrade\r\n'
    + `Sec-WebSocket-Key: ${key}\r\nSec-WebSocket-Version: 13\r\n`
    + `Authorization: Bearer ${token}\r\n\r\n`);
});
sock.on('data', (chunk) => {
  buf = Buffer.concat([buf, chunk]);
  if (!up) {
    const i = buf.indexOf('\r\n\r\n');
    if (i < 0) return;
    const head = buf.subarray(0, i).toString();
    if (!/ 101/.test(head)) {
      clearTimeout(timer);
      console.log('NO_UPGRADE ' + head.split('\r\n')[0]);
      process.exit(1);
    }
    up = true; buf = buf.subarray(i + 4);
  }
  for (;;) {
    const f = decode(buf);
    if (!f) return;
    buf = buf.subarray(f.consumed);
    if (f.op === 1) {
      let obj = null;
      try { obj = JSON.parse(f.payload.toString('utf8')); } catch (_) { }
      if (obj && obj.type === 'ready') {
        clearTimeout(timer);
        console.log('READY ' + String(obj.user_id || '').slice(0, 8) + ' convs=' + (obj.conversations || []).length);
        try { sock.destroy(); } catch (_) { }
        process.exit(0);
      }
      if (obj && obj.type === 'error') {
        clearTimeout(timer);
        console.log('SERVER_ERROR ' + obj.error);
        try { sock.destroy(); } catch (_) { }
        process.exit(1);
      }
    }
  }
});
