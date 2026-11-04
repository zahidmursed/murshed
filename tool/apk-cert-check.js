#!/usr/bin/env node
/*
 * tool/apk-cert-check.js — APK Signing Block (v2/v3) থেকে সাইনিং সার্টিফিকেট
 * বের করে subject + SHA-256 ফিঙ্গারপ্রিন্ট ছাপে, **JDK ছাড়াই**।
 *
 * কেন: ফোনে পুরোনো অ্যাপের ওপর নতুন APK ইনস্টল হওয়ার একমাত্র শর্ত = দুটির
 * সাইনিং সার্টিফিকেট হুবহু এক। `apksigner`/`keytool` এই পিসি চালায় না (Android
 * Studio-র JBR-এ `lib/jvm.cfg` নেই — মাপা), তাই প্রমাণ APK-র ভেতর থেকেই।
 *
 *   node tool/apk-cert-check.js <apk> [apk ...]
 *
 * সব ফাইলের ফিঙ্গারপ্রিন্ট সমান → `APK_CERT_SAME_KEY=yes` (exit 0), নইলে exit 1।
 *
 * নকশা-সিদ্ধান্ত: v2/v3 pair-হেডারের size-ফিল্ড (4 বনাম 8 বাইট) AGP-version-ভেদে
 * বদলায় — প্রথম সংস্করণ সেটি ধরে চি-চি-লেজ parse করেছিল, ফলে কোনো-কিছুই মেলেনি।
 * এখন **সাইনিং-ব্লকের রেঞ্জের ভেতর DER সনাক্ত** (SEQUENCE `30 82 <len2>`, তারপর
 * `X509Certificate` প্যার্স-সফল) — scheme-নিরপেক্ষ, ভুল-প্রার্থী বাদ দেয় সহজেই।
 */
'use strict';
const fs = require('fs');
const crypto = require('crypto');
const { X509Certificate } = require('crypto');

const MAGIC = Buffer.from('APK Sig Block 42', 'ascii');
const IDS = [0x7109871a, 0xf05368c0, 0x1b93ad61];        // v2, v3, v3.1
const NAMES = { 0x7109871a: 'v2', 0xf05368c0: 'v3', 0x1b93ad61: 'v3.1' };

/** সাইনিং-ব্লকের রেঞ্জ: [size][pairs][size][magic] তারপর central directory */
function blockRange(buf) {
  let eocd = -1;
  for (let i = buf.length - 22; i > Math.max(0, buf.length - 66000); i--) {
    if (buf[i] === 0x50 && buf[i + 1] === 0x4b && buf[i + 2] === 0x05 && buf[i + 3] === 0x06) { eocd = i; break; }
  }
  if (eocd < 0) throw new Error('EOCD নেই (APK নয়?)');
  const cd = buf.readUInt32LE(eocd + 16);
  const mp = buf.lastIndexOf(MAGIC, cd + 4);
  if (mp < 0 || mp + MAGIC.length > cd + 4) throw new Error('APK Signing Block মেলেনি (v2/v3/v4)');
  const size = Number(buf.readBigUInt64LE(mp - 8));
  const start = Math.max(0, mp + 8 - size);
  const ids = IDS.filter((id) => {
    const pat = Buffer.alloc(4); pat.writeUInt32LE(id);
    const p = buf.indexOf(pat, start);
    return p >= 0 && p < mp;
  });
  return { start, end: mp, ids };
}

/** রেঞ্জের ভেতর DER সার্টিফিকেট: 0x30 0x82 <len2> … যা X509Certificate-ে প্যার্স হয় */
function certsIn(buf, from, to) {
  const found = [];
  for (let i = from; i + 4 <= to; i++) {
    if (buf[i] !== 0x30 || buf[i + 1] !== 0x82) continue;
    const total = 4 + buf.readUInt16BE(i + 2);
    if (total < 200 || i + total > to) continue;
    try {
      const der = buf.subarray(i, i + total);
      found.push({ der, cert: new X509Certificate(der), at: i });
      i += total - 1;
    } catch (_) { /* DER নয় — পরের বাইট থেকে চালিয়ে যান */ }
  }
  return found;
}

const files = process.argv.slice(2);
if (!files.length) { console.log('usage: node tool/apk-cert-check.js <apk> [apk ...]'); process.exit(2); }

const prints = [];
let bad = 0;
for (const f of files) {
  let buf;
  try { buf = fs.readFileSync(f); } catch (e) { console.log('READ_FAIL ' + f + ' ' + e.message); bad++; continue; }
  const rec = { file: f, bytes: buf.length, schemes: [], certs: 0 };
  try {
    const r = blockRange(buf);
    rec.schemes = r.ids.map((id) => NAMES[id]);
    const cs = certsIn(buf, r.start, r.end);
    rec.certs = cs.length;
    if (cs.length) {
      const c = cs[0].cert;
      rec.subject = c.subject.replace(/\n/g, ' ');
      rec.notAfter = c.validTo;
      rec.sha256 = crypto.createHash('sha256').update(cs[0].der).digest('hex').toUpperCase();
      prints.push(rec.sha256);
    }
  } catch (e) { rec.error = e.message; }
  if (!rec.sha256) bad++;
  console.log(JSON.stringify(rec));
}

const uniq = [...new Set(prints)];
console.log('checked=' + files.length + ' parsed=' + prints.length);
if (bad || uniq.length !== 1) {
  console.log('APK_CERT_SAME_KEY=' + (uniq.length === 1 ? 'yes' : 'no') +
    ' distinct=' + uniq.length + ' unparsed=' + bad);
  uniq.forEach((x) => console.log('  sha256 ' + x));
  process.exit(1);
}
console.log('APK_CERT_SAME_KEY=yes fingerprint_count=1');
console.log('  sha256(cert) ' + uniq[0]);
