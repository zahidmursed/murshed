# 📡 Messaging (১-to-১ + গ্রুপ) + ফাইল ট্রান্সফার + Audio/Video Call — রিয়েলাইজ, মূল্যায়ন, চেক, ফিক্স ও পরবর্তী উন্নয়ন

> **তারিখ:** 2026-11-02 • **বেসলাইন:** `v2.1.1+47`, শাখা `master`, রেফারেন্স কমিট `cb76a0a`
> **স্ট্যাটাস (2026-11-02):** **P১ ✅ P২ ✅ P৩ ✅ F৪ ✅ P৪ ✅** — চ্যাট (১-to-১ + গ্রুপ) realtime WebSocket-এ (নোটিশ-বাস আর্কিটেকচার), অ্যাডমিন ইনবক্স (N-১৩ নীতিসহ), লগইন-থ্রোটল, আর **অ্যাপ↔অ্যাপ অডিও কল** (স্টেট-যন্ত্র + সিগন্যাল + রেকর্ড যাচাই; **দুই ফোনে অডিও-রোড ম্যানুয়াল — §১১.৭ চেকলিস্ট**)। গেট: `chat-smoke` ২১/২১, `realtime-check` ১২/১২ (নোটিশ **৫২–৪০৬ মি.সে.**), `throttle-check` ৯/৯, `admin-inbox-check` ১১/১১, `call-check` ১৫/১৫, স্টেট-মেশিন টেস্ট ১৬/১৬ • `flutter analyze` ০ • `flutter test` **৩২৩ পাস, ১ স্কিপ, ১ আগে-থেকে-আনা ফেল** (§১১.২)। বাকি: P০-র F1/F2/F6 (আপনার অনুমোদন) → P৩b ব্রাউজার-কল → P৬ ভিডিও → P৭ ফাইল (F১০ আগে) → P৯/P১০ গ্রুপ কল → P৫ ব্যাকগ্রাউন্ড রিং।
> **স্কোপ (ব্যবহারকারীর চূড়ান্ত সিদ্ধান্ত):**
> ১. **অ্যাপ↔অ্যাপ** (Flutter থেকে Flutter) — WhatsApp/ডায়ালার হ্যান্ডঅফ নয়, অ্যাপের ভেতরেই।
> ২. **ইউজারভিত্তিক** — `users` টেবিলের পরিচয় (admin ↔ শিক্ষক, শিক্ষক ↔ শিক্ষক)।
> ৩. **প্রথমে শুধু LAN Wi-Fi** — যেসব ফোন অফিসের Wi-Fi/PC-হটস্পটের ভেতরে আছে, **শুধু তাদের মধ্যেই** মাসেজ ও কল।
> ৪. **জোড়া:** অ্যাপ↔অ্যাপ **এবং** অ্যাডমিন(ব্রাউজার)↔অ্যাপ — চ্যাট, অডিও কল, **ভিডিও কল** সব জোড়াতেই (§৪.৬)।
> ৫. **গ্রুপ/কাস্টমাইজ গ্রুপ** — admin + শিক্ষক নিজের নাম-দেওয়া গ্রুপ খুলবে, গ্রুপে চ্যাট ও কল (§৪.৭)।
> ৬. **মাসেজে ফাইল ট্রান্সফার** — সার্ভার-স্টোরড + LAN-এ দ্রুত P2P, দুই পথই (§৪.৮)।
> **এই তিনের মানে: বাহ্যিক push (FCM), পাবলিক STUN/TURN, VPS, তৃতীয়-পক্ষের RTC বিলিং — কোনোটিই এই পর্যায়ের জন্য লাগবে না।**

---

## ০. এক নজরে

| প্রশ্ন | উত্তর (প্রমাণসহ) |
|---|---|
| মাসেজিং সিস্টেম কি এখন আছে? | ❌ **নেই** — `lib/`-এ কোনো chat/conversation/message-in-box কোড নেই |
| কল সিস্টেম কি এখন আছে? | ❌ **VoIP নেই** — আছে শুধু সিস্টেম **ডায়ালার** + WhatsApp ডিপ-লিংক (`lib/screens/teacher_call_screen.dart:46`, `:53`) |
| Realtime ট্রান্সপোর্ট? | ❌ নেই — `server/api/*` শুধু request/response PHP; `pubspec.yaml:8-28`-এ কোনো socket/websocket package নেই |
| Push/নোটিফিকেশন? | ❌ নেই — `firebase_messaging` নেই, Manifest-এ `POST_NOTIFICATIONS` নেই |
| ইউজার-পরিচয় (চ্যাটের ভিত্তি)? | ✅ **আছে এবং ভালো** — `users` (UUID, role `teacher`/`admin`), `auth_tokens` (token + `device_id` + `last_seen_at`) |
| Presence-এর বীজ? | ✅ `server/api/config.php:69` `touch_last_seen()` — টোকেন-লেভেল `last_seen_at` ইতিমধ্যে আপডেট হয়; LAN presence এরই উপর দাঁড়াবে |
| সিঙ্ক ইঞ্জিন? | ✅ rev-ভিত্তিক pull/push (`server/api/pull.php`, `push_*.php`) + local-first SQLite — চ্যাটের offline queue এই প্যাটার্নই অনুসরণ করবে |
| signaling সার্ভার চালানোর ক্ষমতা? | ✅ **PC-তে Node `v24.18.0` ইনস্টলড** — একই অফিস পিসিতে LAN-bound ws সার্ভার চালানো যাবে |
| HTTPS? | ⚠️ **আংশিক** — Apache `:443` শুনছে ও `mod_ssl` চালু, কিন্তু সার্টিফিকেট XAMPP ডিফল্ট **self-signed**; আর `mod_proxy_wstunnel` **লোডড নয়** (`httpd.conf`-এ শুধু `proxy` + `proxy_ajp`) |

> **নতুন প্রশ্নের উত্তর (২০২৬-১১-০২):** **অ্যাপ↔অ্যাপ** এবং **অ্যাডমিন(PC-ব্রাউজার)↔অ্যাপ** — **দুই জোড়াতেই চ্যাট, অডিও কল ও ভিডিও কল যাবে** (বিস্তার §৪.৬)। দুটি শর্ত: অ্যাডমিন প্যানেল `https://localhost/...` দিয়ে খুলতে হবে (নইলে ব্রাউজার মাইক/ক্যামেরাই দেয় না), আর ws-কে ৪৪৩-এর ভেতর `proxy_wstunnel` দিয়ে তুলতে হবে। **মিডিয়া সার্ভার দিয়ে যায় না** — সার্ভার শুধু signaling রিলে করে, তাই ফোন↔PC কলে PC-র CPU/ব্যান্ডউইথ চাপে পড়ে না।

**সবচেয়ে গুরুত্বপূর্ণ এক লাইনের সার:** ফিচার দুটো সবুজ-মাঠ; ভিত্তি (auth, sync, offline DB) প্রায় তৈরি; **সবচেয়ে বড় ঝুঁকি সার্ভার-টেকনোলজি নয় — cleartext HTTP-এর উপর চ্যাট বসানো**, আর **সবচেয়ে কঠিন কাজ background-এ incoming call ধরা**।

---

## ১. মূল্যায়ন — স্কোরকার্ড (০ = নেই, ৩ = প্রোডাকশন-রেডি)

| স্তর | এখন | LAN-স্কোপে লক্ষ্য | ফাঁক (সংক্ষেপ) |
|---|---|---|---|
| পরিচয় ও অনুমোদন | **২.৫** | ৩ | role আছে; admin ছায়া-লগইন নয় — token revoke UI যাচাই বাকি (R-৩) |
| Presence (কে LAN-এ অনলাইন) | **০.৫** | ২.৫ | `last_seen_at` কেবল sync-এ আপডেট হয়; ws-সংযোগ-ভিত্তিক presence নেই |
| মেসেজ স্টোরেজ | **০** | ৩ | `conversations`/`messages` টেবিল নেই (Dart SQLite ও MySQL দুই পাশেই) |
| ট্রান্সপোর্ট (realtime) | **০** | ২.৫ | ws সার্ভার নেই; Phase ১ polling- দিয়ে শুরু (কোনো নতুন সার্ভার ছাড়াই চলবে) |
| Chat UI | **০.৩** | ৩ | শুধু WhatsApp-নোটিশ ডায়ালগ (`widgets/whatsapp_notice_dialog.dart:192-202`) |
| ডেলিভারি গ্যারান্টি (dup/-order) | **০** | ৩ | `client_msg_id` dedupe + server-এ `seq`ordering — দুটোই নতুন |
| অডিও কল — **অ্যাপ খোলা** | **০** | ২.5 | `flutter_webrtc` নেই; mic permission নেই |
| অডিও কল — **অ্যাপ বন্ধ/ব্যাকগ্রাউন্ড** | **০** | ১.৫ (LAN-এ সীম্য) | foreground service + full-screen intent লাগবে; push নেই বলে এটাই কঠিনতম |
| অ্যাটাচমেন্ট/মিডিয়া | **০** (কথোপকথনে) | ২ | আপলোদ অবকাঠামো আছে (`uploads/`, magic-byte allow-list `_invite_lib.php:26-31`) — reuse-যোগ্য; **গর্ত: `sync_api.dart:235-255` পুরো ফাইল RAM-এ তোলে (F9)** |
| **গ্রুপ চ্যাট/কল** | **০** | ২.৫ | সদস্যতা/roles/history-সীমার কোনো টেবিল নেই — `conversation_members` নতুন (§৪.৭); mesh-ছাদ ৪ জন (§৪.৭ টেবিল) |
| নিরাপত্তা | **১** | ২.৫ | cleartext + `PASSWORD_STORAGE='plain'` — চ্যাটের **আগে** বন্ধ করতে হবে |

**মোট: প্রায় ০.৪/৩ — নতুন নির্মাণ, পুরোনো ফিচার ঠিক করা নয়।**

---

## ২. LAN-স্কোপের অর্থ — কী চলবে, কী চলবে না (বাড়তি ৬ মাসও এই সত্য বদলাবে না)

| পরিস্থিতি | মাসেজ | অডিও কল | কারণ |
|---|---|---|---|
| দুই ফোনই একই Wi-Fi/হটস্পটে, **দুই অ্যাপই খোলা** | ✅ রিয়েলটাইম | ✅ ~১-৩ সেকেন্ডে কানেক্ট | LAN host-candidate-ই যথেষ্ট; TURN লাগে না |
| এক পাশ অ্যাপ **ব্যাকগ্রাউন্ডে** | ⚠️ ৩-৩০ সেকেন্ড দেরি (battery optimization) | ⚠️ foreground service লাগবে | Android 12+ চাইনিজ ROM (Xiaomi/Oppo) socket কাটে |
| এক পাশ অ্যাপ **বন্ধ** | ❌ (FCM ছাড়া জাগানোর উপায় নেই) | ❌ কল-ইনভাইট শোনে না | LAN-এ push gateway নেই |
| এক পাশ **মোবাইল ডাটায়** (Wi-Fi বাইরে) | ❌ | ❌ | `serverUrl` LAN IP (`lib/models/sync_models.dart:57`) — বাইরে থেকে পৌঁছানো যায় না |
| **অফিস পিসি বন্ধ/Apache- ws বন্ধ** | ❌ সব থেমে যায় | ❌ | সিঙ্কও তো একই পিসিতে — এটি ইতিমধ্যে আজও সত্য |

> **UI-তে এই সীমা দেখানো বাধ্যতামূলক** (না দেখালে ব্যবহারকারী সেটাকে "বগ" ধরবে): অনলাইন-চিহ্নের টুলটিপে `শুধু অফিস নেটওয়ার্কে`, আর কল স্ক্রিনে ব্যান্ড-নাম।
> **সুসংবাদ:** স্কোপ LAN হওয়াতেই WebRTC-র সবচেয়ে ব্যয়বহিন অংশ (TURN relay, coturn বসানো, STUN ফেলওভার, RTC নিউমেরিক/কৃত্রিম বিলিং) পুরোপুরি বাদ যায়।

---

## ৩. ফিক্স — চ্যাট বসানোর **আগে** যে গর্ত বন্ধ করতে হবে

| # | গর্ত (প্রমাণ) | কেন চ্যাটে গুরুত্ব ১০× বেড়ে যায় | ফিক্স | পরিশ্রম |
|---|---|---|---|---|
| **F1** | **Cleartext HTTP** — `AndroidManifest.xml:34` `usesCleartextTraffic="true"` (লাইন ৬-এ `INTERNET`); `sync_models.dart:57` `http://192.168.100.119/...` | একই Wi-Fi-তে লগইন-টোকেন স্নিফ করলে **সব চ্যাট পড়া যাবে** (আজ শুধু ছবি/নম্বর চুরির ঝুঁকি ছিল) | Apache `:443` তো চালু — self-signed cert-কে **app-এ bundle করুন**: `android/app/src/main/res/xml/network_security_config.xml`-এ `<trust-anchors>` → ফাইলে CA উল্লেখ। ⚠️ `badCertificateCallback: (..) => true` **করে দেবেন না** — সেটি cleartext-এর চেয়েও খারাপ। ws একই ৪৪৩-এ `ProxyPassMatch ^/ws wss://127.0.0.1:8090` দিয়ে তোলেলে নতুন পোর্ট খোলা লাগে না (লাইন `LoadModule proxy_wstunnel_module` এখন বন্ধ — এক লাইন চালু) | ০.৫ দিন |
| **F2** | **`PASSWORD_STORAGE='plain'`** (`server/api/config.php:117`) + `users.password_plain` কলাম — `BUGS-2026-10-10.md` §2-এ চিহ্নিত | অফিস LAN-এ চ্যাট যোগ হলে backup/DB এক্সেস থাকা যে-কেউ সব বার্তা + পরিচয় পড়তে পারবে | flag → `'hash'`; পাসওয়ার্ড রিসেট-UI-তে "একবার দেখান" রাখুন; `pw_ensure_plain_column()`-এর বদলে migration-এ কলাম `NULL` করে রাখুন (ডেটা মুছে ফেলবেন না — সিদ্ধান্ত N-৩) | ০.৫ দিন |
| **F3** | **Token revoke/rotation অস্পষ্ট** — `auth_tokens`-এ মেয়াদ আছে (`config.php:14` `TOKEN_DAYS=60`) | ৬০ দিনের টোকেন ফাঁস = ৬০ দিন চ্যাট এক্সেস | `admin/users.php`-তে প্রতি-ডিভাইস সেশন-তালিকা + "এই ফোন থেকে লগআউট" বোতাম; `SECURITY-KEY-ROTATION.md`-এর নথি অনুযায়ী রোটেশন নীতি লেখা | ০.৫ দিন |
| **F4** ✅ | **API লগইনে brute-force থ্রোটল নেই** — ওয়েব প্যানেলে আছে (`admin/_guard.php`: "৫ ভুল → ৫ মিনিট"), `server/api/login.php`- grep-এ `attempt`/throttle পাওয়া যায়নি | LAN Wi-Fi-crack হলে ফোনের অ্যাপ দিয়েই guess চলবে | একই ৫/৫ মিনিট নীতি `login.php`-এ (IP+email-keyed ছোট টেবিল) | ০.২ দিন |
| **F5** | **কোনো রানটাইম পারমিশন অবকাঠামো নেই** — Manifest-এ শুধু `CAMERA`, `INTERNET`, media/storage | মাইক না দিয়ে কল চাইলে ক্র্যাশ/নীরব্য ব্যর্থতা | `permission_handler` যোগ; mic/notify-এর জন্য প্রথমে ব্যাখ্যা-ডায়ালগ, deny হলে "সেটিংসে খুলুন" deeplink | ০.৩ দিন |
| **F6** ✅(স্ক্রিপ্ট) | **ws সার্ভারকে কেউ তদারকি করে না** | PC রিবুট = চ্যাট/কল বন্ধ, কেউ বুঝতে পারবে না (আজ `open-lan-server.ps1` ম্যানুয়াল) | `tool/install-realtime-service.ps1` — NSSM বা `schtasks /onstart` দিয়ে Node-কে Windows service বানান + `ping.php`-সহ মিলিয়ে স্বয়ংক্রিয় স্বাস্থ্য-তদারকি (`sync_log`-এর মতো একটি `realtime_health` সারি) | ০.৪ দিন |
| **F7** | **MySQL `root`/খালি পাসওয়ার্ড** (`config.php:5-6`) | নতুন chat টেবিলও সেই একই ইনস্ট্যান্সে | LAN-ব্যবহারে ঝুঁকি কম, কিন্তু Node-কে **শুধু-পড়া** নতুন MySQL ইউজার দিন (অথবা নিচের স্থাপত্য অনুযায়ী Node-ই DB ছোঁয়াবে না — সেটিই সুপারিস) | ০.২ দিন |
| **F8** | ডিপ্লয়-দুই-সোর্স সমস্যা — `BUGS-2026-10-10.md` §4 (`deploy-server.ps1`-এর কপি-আর্টিফ্যাক্টে `.htaccess` ব্লক মিস) | নতুন `api/*.php` যোগ হলে সেই পেজ **403** খাবে, চ্যাট "নীরবে মরবে" | এক সোর্স থেকে `.htaccess` জেনারেট + `smoke-test.ps1`-এ "ডিপ্লয়ের পর প্রতিটি নতুন endpoint 200/401" টেস্ট (চেক T-৫) | ০.৩ দিন |
| **F9** ⏳ | **আপলোদ পুরো ফাইল মেমোরিতে তোলে** — `lib/services/sync_api.dart:235` `readAsBytes()` + `:251-255` `head+bytes+tail` spread (≈৩× ফাইল-সাইজ RAM; `BUGS-2026-10-10.md` §20-তেও চিহ্নিত) | **ফাইল ট্রান্সফার ফিচার এটি ছাড়া অচল**: ২০ MB পাঠাতে ৬০ MB+ হিট → লো-এন্ড ফোনে OOM ক্র্যাশ, UI freeze | নতুন `lib/utils/stream_multipart.dart`: `file.openRead()` স্ট্রিম + প্রি-ক্যালকুলেটেড `contentLength`; ডাউনলোদ `readStart`+`pipe`; থাম্বনেইল isolate-এ। পুরোনো `uploadFile`-কেও একই পথে মাইগ্রেশন (সিঙ্কও দ্রুত হবে) | ০.৫ দিন |

**ক্রম:** F1 → F4 → F2 → F5 → F6 (F1 সবচেয়ে আগে; নইলে F1-এর উপর সব চ্যাট-টেস্ট অর্থহীন)।

---

## ৪. স্থাপত্য (রিয়েলাইজ)

### ৪.১ সবচেয়ে বড় সিদ্ধান্ত — **একমাত্র লেখক (single writer)**

> **PHP/MySQL-ই একমাত্র লেখক। Node সার্ভার কিছু লিখবে না, শুধু শুনিয়ে দেবে।**

| অপশন | সুবিধা | অসুবিধা | সিদ্ধান্ত |
|---|---|---|---|
| A. Node সরাসরি MySQL-এ লেখে | একেবারে realtime | DB স্কিমা/মাইগ্রেশন/যাচাইয়ের **দ্বিতীয় সোর্স** তৈরি হয়; একই বার্তা দুই জায়গায় insert-এর race; F7-এর DB ক্রেডেনশিয়াল ঝামেলা | ❌ |
| B. **PHP লেখে → Node-কে loopback emit → Node বাকিদের বলে** | ইনডেক্স, যাচাই, CSRF, মাইগ্রেশন — সব এক জায়গায় (আজকের `$server/admin`/`$server/api` সত্য-উৎসের নিয়মের সঙ্গে মেলে) | ২০ লাইনের emit ছাড়া socket ভেঙে গেলে বার্তা আটকে যায় | ✅ **প্রধান** |
| C. Node `since_seq` টেইল-পোল (২ সেকেন্ড) | emit ব্যর্থ হলেও বার্তা পৌঁছায়; কোনো লিকাল ক্রেডেনশিয়াল লাগে না | গড় ১ সেকেন্ড দেরি | ✅ **সেফটি নেট** (B-এর সঙ্গে চলবে) |

**কাজের ধারা:** `messages_send.php` → ট্রানজেকশনে row + `seq` → `127.0.0.1:8090/emit` (header: `X-Realtime-Key`) → Node সেই conv-এর যুক্ত সকেটে `message` বroadcast। Node প্রতি ২ সেকেন্ডে `messages_pull.php?since_seq=` টেইল করে (মিস emit ধরার জন্য)। দুই পাশেই fail-safe; কোনো বার্তা হারায় না।

### ৪.২ ডেটা মডেল (MySQL — `server/schema.sql`-এ ব্লক, idempotent)

> নম্বরধারা `schema.sql`-এর বর্তমান শেষ বিভাগ **১১ (attendance)**-এর পরে চলে — তাই নতুন টেবিল ১২–১৬। সব `CREATE TABLE IF NOT EXISTS`, পুরোনো ইনস্টলে আবার চালালেও কিছু ভাঙে না (আজকের §৯/§১০ মাইগ্রেশনের নীতিই অনুসরণ)।

```sql
-- ১২. conversations — direct (১-to-১) ও group (কাস্টমাইজ গ্রুপ)
CREATE TABLE IF NOT EXISTS conversations (
  id            CHAR(36)  NOT NULL PRIMARY KEY,      -- uuid4()
  kind          ENUM('direct','group') NOT NULL DEFAULT 'direct',
  user_a        CHAR(36)  NULL,                      -- direct-এ বসে; group-এ NULL
  user_b        CHAR(36)  NULL,                      -- direct-এ বসে; group-এ NULL
  title         VARCHAR(120) NULL,                   -- group-এর নাম (কাস্টমাইজ)
  created_by    CHAR(36)   NULL,                     -- group-ownership (N-৮)
  created_at    DATETIME  NOT NULL DEFAULT CURRENT_TIMESTAMP,
  last_msg_seq  BIGINT    NOT NULL DEFAULT 0,        -- UI প্রিভিউ/সর্টিং
  UNIQUE KEY uq_conv_pair (user_a, user_b),          -- ✅ direct-ইনভ্যারিয়েন্ট: জোড়া প্রতি ১টাই conv
  KEY idx_conv_kind (kind, last_msg_seq),
  CONSTRAINT fk_conv_a FOREIGN KEY (user_a) REFERENCES users(id) ON DELETE CASCADE,
  CONSTRAINT fk_conv_b FOREIGN KEY (user_b) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
-- ⚠️ group-এ user_a/user_b NULL → MySQL-এ NULL ইউনিক-ভাঙে না, তাই
-- group-এর একক-সদস্যতা আলাদা টেবিলে (§৪.৭ conversation_members) বাধ্যতামূলক।

-- ১৩. messages — seq কথোপকথন-প্রতি একক ও ক্রমধারা (ঘড়ির ভুল বাদ)
CREATE TABLE IF NOT EXISTS messages (
  id             BIGINT      NOT NULL AUTO_INCREMENT PRIMARY KEY,
  conversation_id CHAR(36)   NOT NULL,
  seq            BIGINT      NOT NULL,               -- MAX(seq)+1 FOR UPDATE (ট্রানজেকশনে)
  author_user_id CHAR(36)    NOT NULL,
  client_msg_id  CHAR(36)    NOT NULL,               -- ✅ retry-dedupe: আবার পাঠালে ডুপ হয় না
  kind           ENUM('text','attachment','system') NOT NULL DEFAULT 'text',
  body           TEXT        NULL,                   -- htmlspecialchars আউটপুটে, DB-এ raw
  attachment_id  CHAR(36)    NULL,
  reply_to_seq   BIGINT      NULL,
  created_at     DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  edited_at      DATETIME    NULL,
  deleted_at     DATETIME    NULL,                   -- soft: অডিত থাকে, বডি মাস্ক (N-৪)
  UNIQUE KEY uq_msg_conv_seq (conversation_id, seq), -- ক্রমধারা অ-দ্বৈত
  UNIQUE KEY uq_msg_client (client_msg_id),          -- ইডেম্পোটেন্সি
  KEY idx_msg_conv_created (conversation_id, created_at),
  CONSTRAINT fk_msg_conv FOREIGN KEY (conversation_id) REFERENCES conversations(id) ON DELETE CASCADE,
  CONSTRAINT fk_msg_author FOREIGN KEY (author_user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ১৪. conversation_reads — প্রতি ইউজারের পড়া অবস্থান (প্রতি-মেসেজ receipt নয়)
CREATE TABLE IF NOT EXISTS conversation_reads (
  conversation_id CHAR(36) NOT NULL,
  user_id         CHAR(36) NOT NULL,
  read_seq        BIGINT   NOT NULL DEFAULT 0,
  updated_at      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (conversation_id, user_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ১৫. call_sessions — অডিও কলের জীবনচক্র (signaling ডেটা DB-তে যায় না)
CREATE TABLE IF NOT EXISTS call_sessions (
  id            CHAR(36)    NOT NULL PRIMARY KEY,
  conversation_id CHAR(36)  NOT NULL,
  caller_user_id CHAR(36)   NOT NULL,
  callee_user_id CHAR(36)   NOT NULL,
  mode          ENUM('audio') NOT NULL DEFAULT 'audio',  -- ভিডিও পরের পর্যায় (P-৭)
  state         ENUM('ringing','active','declined','missed','canceled','failed') NOT NULL,
  started_at    DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  connected_at  DATETIME    NULL,
  ended_at      DATETIME    NULL,
  duration_s    INT         NOT NULL DEFAULT 0,
  end_reason    VARCHAR(64) NULL,                      -- 'hangup'|'busy'|'timeout'|'no_media'
  KEY idx_call_conv (conversation_id, started_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ১৬. call_events — ডিবাগিং/ম্যাপ: কোন অবস্থা পরিবর্তন কখন (SDP/ICE নয়, শুধু state)
CREATE TABLE IF NOT EXISTS call_events (
  id         BIGINT AUTO_INCREMENT PRIMARY KEY,
  call_id    CHAR(36) NOT NULL,
  from_state VARCHAR(16) NOT NULL,
  to_state   VARCHAR(16) NOT NULL,
  at         DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_ev_call (call_id, at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
```

**ইনভ্যারিয়েন্ট (কোডে বাধ্যতামূলক যাচাই, শুধু ক্লায়েন্টে নয়):**
1. **লেখক অবশ্যই conv-ের সদস্য** — `messages_send.php`: `author_user_id = require_user()['id']` এবং সেই ইউজার `user_a|user_b`-তে আছে; নাহলে `403 NOT_MEMBER`।
2. **`seq` সার্ভার-এ আইকি** — ক্লায়েন্ট টাইমস্ট্যাম্পে কখনো সাজানো হয় না (clock skew)।
3. **`client_msg_id` ইউনিক** — retry = একই বার্তা একবারই।
4. **conv-জোড় ইউনিক** — জরুরি প্রেরক ও প্রাপকের মধ্যে `user_a<user_b` নর্মালাইজেশন; নাহলে দুই সমান্তরাল thread তৈরি হত (সবচেয়ে সাধারণ চ্যাট-বাগ)।
5. **Retention** — `messages` ডিফল্ট ১৮০ দিন (N-৫), প্রতি সপ্তাহে `tool/purge_chat.php --dry-run` দিয়ে দেখে তারপর।

**লোকাল SQLite (`lib/db/database_helper.dart`-এ v-next মাইগ্রেশন, idempotent `CREATE TABLE IF NOT EXISTS`):**
`chat_conversations`, `chat_messages` — কলামে `pending INTEGER` (sent নয়), `client_msg_id`, `server_seq` (0 = এখনো সার্ভার-নির্ধারিত)। প্রেরণ-অবস্থা: `pending → sending → sent(seq) | failed(ব্যর্থতার কারণ দেখাবে)`। আর্কাইটেকচারে এটি আজকের `photo_sync_state`/`cloud|local|synced` প্যাটার্নেরই অনুরূপ — নতুন ধারণা নয়।

### ৪.৩ LAN presence (স্কোপ অনুযায়ী সবচেয়ে গুরুত্বপূর্ণ নতুন ধারণা)

> **"অনলাইন" মানে এই নয় "সেই ব্যক্তি চ্যাট খুলে বসে আছে" — LAN-স্কোপে মানে এই ws সার্ভারে তার সকেট ভাইরাল আছে।**

`config.php:69` `touch_last_seen()` HTTP-ভিত্তিক presence দেয়, কিন্তু sync না করলে তা পুরোনো। **Presence-এর একমাত্র সত্য-উৎস = Node সার্ভারের সকেট-টেবিল**:
- `GET /presence` → `{online: [{user_id, device_id, since}], offline: [...]}` (৬০ সেকেন্ড ping/pong টাইমআউট)
- Dart `ChatProvider` সকেটে `presence` ইভেন্ট শোনে → চিহ্ন সবুজ/ধূসর।
- **যে ইউজার LAN-এ নেই তাকে কল/বার্তা-কনোজারি দেখানো** ("এই মুহূর্তে অফিস নেটওয়ার্কে নেই") — এটি স্কোপ-সীমার UI-রূপ, T-৭-এ টেস্ট।

### ৪.৪ Realtime সার্ভার (`tool/realtime-server/`)

| বিষয় | সিদ্ধান্ত |
|---|---|
| রানটাইম | Node `v24.18.0` (PC-তে ইনস্টলড — মাপা তথ্য) + `ws` package |
| Bind | `0.0.0.0:8090` (LAN); ফাইয়ারওয়েল-রুল `open-lan-server.ps1`-এর সঙ্গী |
| প্রমাণীকরণ | কানেক্টে `?token=` → Node লুপব্যাক `POST api/ws_auth.php` (PHP টোকেন যাচাই করে, `user_id`+`device_id` ফেরত দেয়) → **Node MySQL ছোঁয়ায় না** (F7 সমাধান স্বয়ংক্রিয়) |
| অনুমোদন | প্রতিটি subscribe/`send-ack`-এ Node conv-সদস্যপদ মানে না; PHP-তেই হয় — Node শুধু relay |
| ইভেন্ট | `message` `typing` `read` `presence` `call:invite` `call:accept` `call:reject` `call:hangup` `sdp:{offer,answer}` `ice:{candidate}` `call:busy` |
| Scaling | ২০-৩০ ফোন = এক প্রসেসে সহজ; `maxPayload: 64KB` (SDP/ICE-এর জন্য যথেষ্ট) |
| Fail-safe | ২ সেকেন্ডে `since_seq` টেইল (§৪.১ অপশন C) + `emit` retry ৩× |
| স্বাস্থ্য | `/health` → `{up_s, sockets, last_tail_at}`; চেক T-৩ |

### ৪.৫ নতুন/পরিবর্তিত ফাইল (তালিকা)

**ব্যাকএন্ড (সব `server/`-এ লিখুন — root-এর `/api/`, `/admin/` শুধু ডিপ্লয় আর্টিফ্যাক্ট, `.gitignore:80`):**
`server/api/{messages_send,messages_pull,conversations_open,conversations_list,messages_read,attachments_send,attachments_list,attachments_quota,download_attachment,call_create,call_state,group_call_create,group_call_join,ws_auth}.php`, `server/admin/{messages.php,chat_log.php,chat_files.php,groups.php}` (`_guard.php` bootstrap), `server/schema.sql` (উপরের ১২-২০ নম্বরিত ব্লক), `tool/realtime-server/{server.js,package.json}`, `tool/install-realtime-service.ps1`।

**অ্যাপ:** `lib/services/{realtime_client,chat_service,call_service,group_service,file_transfer_service}.dart`, `lib/providers/{chat_provider,call_provider}.dart`, `lib/models/{chat_models,call_models,attachment_models}.dart`, `lib/screens/{chat_list_screen,chat_thread_screen,call_screen,group_create_screen,group_members_screen}.dart`, `lib/widgets/{online_dot,incoming_call_overlay,attachment_bubble,file_picker_sheet,transfer_progress,group_call_tile}.dart`, `lib/utils/stream_multipart.dart` (**F9**), `lib/db/database_helper.dart` (v+1), `lib/main.dart:31-35` (provider যোগ), `pubspec.yaml` (`flutter_webrtc`, `permission_handler`, `web_socket_channel`, `audio_session`, `file_picker` ✅ ইতিমধ্যে `^12.3.0`), `AndroidManifest.xml` (F5)।

### ৪.৬ **চারটি সম্ভাব্য জোড়া** — কোনটা কতটা সহজ (ব্যবহারকারীর নতুন প্রশ্নের উত্তর)

| জোড়া | চ্যাট | অডিও কল | ভিডিও কল | কী লাগে |
|---|---|---|---|---|
| **অ্যাপ ↔ অ্যাপ** (ফোন ↔ ফোন) | ✅ P১/P২ | ✅ P৪ | ✅ P৬ | `flutter_webrtc` দুই পাশেই; একই LAN — TURN লাগে না |
| **অ্যাডমিন (ব্রাউজার) ↔ অ্যাপ** | ✅ P৩ (সবচেয়ে সহজ) | ✅ | ✅ | ব্রাউজারে নেটিভ WebRTC (`adapter.js` + `getUserMedia`) — **লাইব্রেরি ইন্সটল লাগে না**; আর একটি শর্ত: **সেকিউর কনটেক্সট** |
| অ্যাডমিন ↔ অ্যাডমিন (দুই ব্রাউজার) | ✅ | ✅ | ✅ | একই কথা |
| অ্যাপ ↔ অ্যাডমিন (মোবাইল ব্রাউজারে অ্যাডমিন) | ⚠️ চলবে | ⚠️ Android Chrome-এ চলে | ❌ প্রস্তাবিত নয় | PC-ব্রাউজারই অ্যাডমিন-ক্লায়েন্ট |

> **গুরুত্বপূর্ণ আর্কিটেকচার-সত্য:** অ্যাডমিন প্যানেল ব্রাউজার হলেও **কোনো নতুন ব্যাকএন্ড লাগে না** — Node signaling সার্ভার একই, সে ফোন-সকেট আর ব্রাউজার-সকেটের মাঝে SDP/ICE রিলে করে; **মিডিয়া (কণ্ঠ/ভিডিও) সার্ভার দিয়ে যায় না**, দুই এন্ডপয়েন্টের মধ্যে সরাসরি LAN-রাস্তায় বহে। ফলে PC-র CPU/ব্যান্ডউইথ কল-লোডে বাড়ে না, আর ব্রাউজার ও `flutter_webrtc` দুটোই libwebrtc — কোডেক-নিগোশিয়েশন প্রাকৃতিকভাবেই মসৃণ (opus অডিও; ভিডিও H.264/VP8 — T-১৪-এ লাইভ মিলিয়ে দেখতে হবে)।

**শর্ত ৩টি (অ্যাডমিন-দিকের কলের):**
1. **সেকিউর কনটেক্সট বাধ্যতামূলক** — ব্রাউজার `http://192.168.100.119/...` খুলে `getUserMedia` **কখনোই অনুমতি দেয় না** (নন-সিকিউর অরিজিন)। সমাধান: অ্যাডমিন প্যানেল PC-তে **`https://localhost/Jamiatussunnah_apps/admin/messages.php`** দিয়ে খুলুন — `localhost` সেকিউর-কনটেক্সট, self-signed cert-ও চলবে; অথবা ফাইয়ারওয়েল-বন্ধ রাখুন (`mkcert`/ট্রাস্টেড cert)। **এটি F1-কে "উচিত" নয়, "অপরিহার্য" করে দেয়।**
2. **`wss://` লাগবে** — https পেজ থেকে `ws://` ব্লক (mixed content) → N-২-এর বিকল্প **(b)** (`mod_proxy_wstunnel` চালু করে ৪৪৩-এ রিলে) এখন **বাধ্যতামূলক**।
3. **হার্ডওয়্যার** — PC-তে ওয়েবক্যাম + মাইক/হেডসেট থাকতে হবে (অডিওর জন্য মাইক-স্পিকার যথেষ্ট)। না থাকলে ভিডিও শুধু ফোন↔ফোন।

**অ্যাডমিন-প্যানেলের জন্য অতিরিক্ত ফাইল:** `server/admin/messages.php` (ইনবক্স), `server/admin/call.php` বা একই পেজে মোডাল, `server/admin/assets/rtc.js` (~১৫০ লাইন: `getUserMedia` → `RTCPeerConnection` → ws-এ `sdp`/`ice` বিনিময়), `_layout.php`-এ nav-এ `'messages.php' => 'বার্তা'` ও `'call.php' => 'কল'`।

### ৪.৭ গ্রুপ ও কাস্টমাইজ গ্রুপ (চ্যাট + কল)

> **স্বপ্নের ছোট-রূপ:** "শিক্ষক বোর্ড", "হিফয ক্লাস ৩", "জরুরি কমিটি" — admin নিজেই নাম দিয়ে সদস্য বেছে গ্রুপ খুলবে; শিক্ষকরাও খুলতে পারবে (N-৮)।

```sql
-- ১৭. conversation_members — গ্রুপের সদস্যতা (direct-এও ২ সারি, একক সত্য-উৎস)
CREATE TABLE IF NOT EXISTS conversation_members (
  conversation_id CHAR(36) NOT NULL,
  user_id         CHAR(36) NOT NULL,
  member_role     ENUM('owner','admin','member') NOT NULL DEFAULT 'member',
  joined_at       DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  left_at         DATETIME NULL,                     -- ✅ কে কখন পর্যন্ত দেখতে পাক (N-৯)
  muted_until     DATETIME NULL,
  last_notified_seq BIGINT NOT NULL DEFAULT 0,       -- নোটিফিকেশন-স্ক্রোল, read-এর থেকে আলাদা
  PRIMARY KEY (conversation_id, user_id),
  KEY idx_member_user (user_id, conversation_id),     -- "আমার সব গ্রুপ" ইনডেক্স-স্কানে
  CONSTRAINT fk_mem_conv FOREIGN KEY (conversation_id) REFERENCES conversations(id) ON DELETE CASCADE,
  CONSTRAINT fk_mem_user  FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ⚠️ ১৮/১৯ = বাতিল নকশা (২০২৬-১১-০৩) — বাস্তবায়ন হয়েছে এক-সারি + `call_participants`
--   মডেলে (`server/schema.sql` §১৮-ক, ডিজাইন `PLAN-GROUP-CALL-MESH.md` §১(ক), গেট **T-৩৫**)।
--   এই দুই টেবিল `server/schema.sql`-এ **নেই**, কিন্তু লাইভ DB-তে আগের নকশা মেনে
--   ২০২৬-১১-০৩ ১৫:৪৬-এ তৈরি হয়েছিল → দুটোই খালি ও কোডে অব্যবহৃত (grep-প্রমাণ)।
--   মোছার উপায়: `php tool/drop-legacy-group-tables.php` (`--dry-run` ডিফল্ট, ০-সারি যাচাইসহ)।
-- ১৮. group_calls — গ্রুপ-কলের রুম (১-to-১ call_sessions-এর সমান্তরাল, conv-ভিত্তিক)
CREATE TABLE IF NOT EXISTS group_calls (
  id              CHAR(36)   NOT NULL PRIMARY KEY,
  conversation_id CHAR(36)   NOT NULL,
  host_user_id    CHAR(36)   NOT NULL,
  media           ENUM('audio','video') NOT NULL DEFAULT 'audio',
  state           ENUM('ringing','active','ended','failed') NOT NULL,
  started_at      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  ended_at        DATETIME NULL,
  max_peers       TINYINT    NOT NULL DEFAULT 0,      -- ← mesh-সীমা লঙ্ঘন ধরার প্রমাণ
  KEY idx_gc_conv (conversation_id, started_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ১৯. group_call_participants — কে কখন যোগ/বের/hang
CREATE TABLE IF NOT EXISTS group_call_participants (
  call_id   CHAR(36) NOT NULL,
  user_id   CHAR(36) NOT NULL,
  joined_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  left_at   DATETIME NULL,
  reason    VARCHAR(40) NULL,
  PRIMARY KEY (call_id, user_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
```

**গ্রুপ-চ্যাটের ইনভ্যারিয়েন্ট:**
1. **সদস্যপদই অনুমতি** — সব endpoint (`messages_send/pull/read`) এখন `conversation_members` জয়েন করে যাচাই করে; removed member-এর fetch → `403 NOT_MEMBER`, আর ws subscribe-ও একইভাবে (Node-কে `ws_auth.php` প্রতি কানেক্টেconv-তালিকা দেয়)।
2. **one-way history (N-৯):** `left_at`-এর আগে লেখা বার্তা দেখাবে, পরেরটি না — কারণ মাদ্রাসায় "গোপনে গঠিত গ্রুপ" সমস্যা এড়াতে গ্রুপের অতীত রেকর্ড দরকার, কিন্তু বের হওয়ার পর নতুন কথার অধিকার নেই।
3. **ইনভাইট = admin/owner-এর হাত** — স্বয়ংক্রিয় লিংক-ইনভাইট `_invite_lib.php`-এর টোকেন-নকশাই reuse (মেয়াদ + ব্যবহার-সীমা), কোনো প্রকাশ্য(join-by-code) গ্রুপ নয় → অনাকাঙ্ক্ষিত সদস্য দরজা বন্ধ।

**গ্রুপ কল — mesh বনাম SFU (সবচেয়ে গুরুত্বপূর্ণ টেকনিক্যাল নির্বাচন):**

| পদ্ধতি | কী | LAN-এ কতজন পর্যন্ত টিকবে | খরচ/জটিলতা | সিদ্ধান্ত |
|---|---|---|---|---|
| **Mesh** (প্রতিজন সবার সাথে P2P) | অতিরিক্ত কিছুই বানাতে হয় না; প্রতি আপলোড ≈০.৩ Mbps (অডিও) / ≈০.৭-১ Mbps (ভিডিও) | **অডিও ৪ জন**, **ভিডিও ২-৩ জন** | প্রায় শূন্য | ✅ **P৯/P১০-এর শুরু** |
| **SFU** (mediasoup/LiveKit server, PC-তে চলে) | সার্ভার মিডিয়া রিলে করে; আপলোড ১টা, ডাউনলোড Nটা | ৮-১৫ জন (WiFi/AP ক্ষমতার উপর) | Node-এ আলাদা প্রসেস + Windows-এ compile ঝামেলা + ২-৩ দিন + PC-র CPU/নেটওয়্যার-লোড | ⏸ **N-১১ পর্যন্ত স্থগিত** |
| **তৃতীয়-পক্ষ RTC** (Agora/Zego) | রেডি SFU | যে-কতক | ইন্টারনেট লাগে (LAN-স্কোপ ভাঙে) + মিটার-বিলিং | ❌ এই প্রজেক্টে প্রস্তাবিত নয় |

> **প্রস্তাবিত গ্রুপ-কল নকশা (সস্তা ও স্থিতিশীল): "ভিডিও এক, অডিও সবাই"** — একজন হোস্ট (শিক্ষক/admin) ভিডিও+অডিও পাঠায়, বাকি সবাই অডিও-শুধু পাঠায়/শোনে। Mesh-এর আপলোড-চাপ ১টা ভিডিওতেই সীমাবদ্ধ থাকে → WiFi-তে ৬-৮ জনও দেখা সম্ভব; P১০-এ SFU ছাড়াই "ক্লাস রুম" ব্যবহারিক হয়।

### ৪.৮ ফাইল ট্রান্সফার (মাসেজে)

**মাপা বেসলাইন:** PHP `upload_max_filesize=256M`, `post_max_size=256M`, `max_execution_time=0`, `max_file_uploads=20` (এই পিসিতে) → **সার্ভার-আপলোদ সীমা আটকাবে না; আসল গর্ত অ্যাপের মেমোরি** — `lib/services/sync_api.dart:235-255` পুরো ফাইল `readAsBytes()`-এর পর `head+bytes+tail` spread-এ আবার কপি করে (≈৩× ফাইল-সাইজ RAM; `BUGS-2026-10-10.md` §20-তেও চিহ্নিত)। ২০ MB ফাইল = ৬০ MB+ হিট → লো-এন্ড ফোনে OOM ক্র্যাশ।

```sql
-- ২০. attachments — শেড-অ্যাফ মেটাডেটা; ফাইল uploads/chat/<sha256>/<name>
CREATE TABLE IF NOT EXISTS attachments (
  id            CHAR(36)     NOT NULL PRIMARY KEY,
  sha256        CHAR(64)     NOT NULL,               -- ✅ dedupe: একই ফাইল ৫ বার পাঠালে ১ কপি
  sender_user_id CHAR(36)    NOT NULL,
  mime          VARCHAR(120) NOT NULL,
  filename      VARCHAR(190) NOT NULL,               -- ASCII-নাম; বাংলা নাম ডিসপ্লে-কলামে
  display_name  VARCHAR(190) NULL,
  size_bytes    BIGINT       NOT NULL,
  storage_path  VARCHAR(255) NOT NULL,               -- realpath-যাচাই (path-traversal বন্ধ)
  width         INT NULL, height INT NULL, duration_s INT NULL,  -- থাম্বনেইল/প্রিভিউ
  virus_state   ENUM('unchecked','scanned','flagged') NOT NULL DEFAULT 'unchecked',
  created_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  deleted_at    DATETIME     NULL,
  UNIQUE KEY uq_attach_sha_sender (sha256, sender_user_id),
  KEY idx_attach_created (created_at)                -- retention পার্জ
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
```

**দুইটি পথ, দুইটি কাজ (দুটোই থাকবে):**

| পথ | কখন | সুবিধা | সীমাবদ্ধতা |
|---|---|---|---|
| **A. সার্ভার-স্টোরড** (`attachments_send.php` → `uploads/chat/`, তারপর ডাউনলোড লিংক) | ডিফল্ট; প্রাপক LAN-এ নাও থাকতে পারে | প্রাপক **অফলাইন থাকলেও** পরে খুলতে পারে; অ্যাডমিন-অডিট/ব্যাকআপে থাকে; প্রিভিউ-থাম্বনেইল | ডিস্ক খরচ (N-১২ কোটা); একবার আপলোদ + একবার ডাউনলোড |
| **B. P2P WebRTC DataChannel** (ফাইল সরাসরি ফোন→ফোন/PC, সার্ভার শুধু meta-রোলওভার) | দুজনেই LAN-এ অনলাইন, ফাইল বড় (≥১০ MB) | **সার্ভার/ডিস্ক ছোঁয় না**, WiFi-তে ৫-২০ MB/s; PC-তে ছবি/PDF খোলা-মাত্রেই | দুজনেই অনলাইন লাগে; রুমে থাকা ব্রাউজার-ট্যাব না খুললে আটকে যায় |

**নিয়ম (কোডে বাধ্যতামূলক):**
1. **ধরন allow-list + magic bytes** — `_invite_lib.php:26-31`-এর প্যাটার্ন: `image/jpeg,png`, `application/pdf`, `text/plain`, `application/msword|vnd.openxmlformats…`, audio/video মিম-টাইপ; **`.php/.exe/.apk/.sh/.html` গ্রহণযোগ্য নয়**; নামে `/`/`..` থাকলে reject; সার্ভার-নির্ধারিত ফাইল-নাম (hash) — `uploads/.htaccess`-এ `php_flag engine off` + `Content-Disposition: attachment` (download-only)।
2. **সাইজ-সীমা (N-১২):** P2P-এর বাইরে সার্ভার-আপলোদ **২৫ MB**, গ্রুপে **১০ MB**, মোট কোটা **১০ GB** (`uploads/chat/`) — কোটা ছুঁলে admin ইনবক্সে ব্যানার; প্রমাণ: আজ `server/uploads`=১.০ KB খালি, D: ডিস্কে **১৬২ GB** ফাঁকা (মাপা)।
3. **স্ট্রিমিং** (F9): আপলোদ `file.openRead()`-ভিত্তিক multipart + প্রি-ক্যালকুলেটেড `contentLength`; ডাউনলোড `readStart`+`pipe` দিয়ে ফাইলে — কোনো পাশেই পুরো ফাইল RAM-এ উঠবে না; থাম্বনেইল isolate-এ (`image` প্যাকেজ, UI freeze এড়ানো today-র 26/26 টেস্ট-নীতি)।
4. **যাচাই:** নামানোর পর sha256 মিলিয়ে না-খাওয়া পর্যন্ত ফাইল `.part` নামে থাকে, তারপর rename (আজকার `BUGS-2026-10-10.md` §17 tmp→verify→rename-এরই নীতি); ভুল হলে "আবার নামান"।
5. **রেট-লিমিট:** প্রতি ইউজার প্রতি মিনিটে ≤১০ আপলোদ (ডিস্ক-ভরাট/দুর্ব্যবহার ঠেকায়)।

**অতিরিক্ত ফাইল:** `server/api/{attachments_send,attachments_list,download_attachment,attachments_quota}.php`, `server/admin/chat_files.php` (সব শেয়ার্ড ফাইল + ডিস্ক-ব্যবহার), `lib/services/file_transfer_service.dart`, `lib/utils/stream_multipart.dart` (**F9**), `lib/widgets/{attachment_bubble,file_picker_sheet,transfer_progress}.dart`।

---

## ৫. রিয়েলাইজ — পর্বে পর্বে (প্রতিটি পর্যায় স্বতন্ত্রভাবে দরকারী)

| পর্যায় | কি | নতুন সার্ভার? | আনুমানিক | **কখন "সম্পন্ন"** |
|---|---|---|---|---|
| **P০** ভিত্তি-ফিক্স | F1 (HTTPS/wss-রাস্তা), F2, F4, F5, F6 | — | ২ দিন | F1: ফোন `https://192.168.100.119/.../ping.php` → ২০০, cleartext বন্ধ; F4: ৬ ভুল লগইনে `429` |
| **P১** চ্যাট — **polling, কোনো ws ছাড়াই** | DB টেবিল + ৩ PHP endpoint + Dart local-first queue + ২ স্ক্রিন | ❌ লাগে না | ৩ দিন | দুই ফোনে বার্তা যাতায়াত ≤৫ সেকেন্ডে; ফ্লাইট-মোডে পাঠানো বার্তা রিকানেক্টে **একবারই** যায় |
| **P২** রিয়েলটাইম | Node ws + presence + typing + read receipt | ✅ P০/P২ | ৩ দিন | ws-এ বার্তা ≤৫০০ মি.সে.; ws মারা → ২০ সেকেন্ডের ভেতর polling-এ ফিরে UI লেবেল "ধীরগতি" |
| **P৩** অ্যাডমিন ওয়েব-ইনবক্স | `admin/messages.php` + audit-log view | — | ২ দিন | CSRF-ছাড়া POST → ৪০০; সব আউটপুট escaped (T-৫) |
| **P৩b** **অ্যাডমিন ↔ ফোন কল (ব্রাউজার WebRTC)** | `admin/assets/rtc.js` + `admin/call.php`; অ্যাডমিন-কে একটি `user_id` ধরে কল | ✅ (P২ + F1/wss) | ২-৩ দিন | PC-র Chrome `https://localhost/.../admin/call.php` → ফোনে রিং → ২০ সে. দ্বিমুখী অডিও; তারপর ভিডিও চালু করে দুই পাশে ছবি দেখা যায় (T-১৩, T-১৪) |
| **P৪** **অডিও কল — অ্যাপ খোলা** | `flutter_webrtc` + SDP/ICE relay via ws + call screen | ✅ (P২ দরকার) | ৪ দিন | একই Wi-Fi-তে দুই ফোনে ২০ সেকেন্ড কথা বলা; setup p95 <৩ সে.; মাইক deny হলে ব্যাখ্যা-ডায়ালগ |
| **P৫** Background রিং | foreground service (mic type) + full-screen-intent + `flutter_callkit_incoming`-জাতীয় নটিফিকেশন | ✅ | ৫-৬ দিন | ফোন লক করা অবস্থায় কল → ৫ সেকেন্ডে রিং; ২৪ ঘণ্টায় ব্যাটারি >১৫% ক্ষয় নয় |
| **P৬** **ভিডিও কল** (অ্যাপ↔অ্যাপ + অ্যাডমিন↔অ্যাপ) | P৪/P৩b-এর উপর video track + PiE প্রিভিউ + ব্যাকগ্রাউন্ড-ব্লার নয় (LAN-এ দরকার নেই) | ✅ | ৩ দিন | LAN-এ ৪৮০p/৩০fps দ্বিমুখী; অন্য ফোনে ধরলেও অ্যাডমিন-ব্রাউজারের সাথে ভিডিও চলে (T-১৪) |
| **P৭** **ফাইল ট্রান্সফার (সার্ভার-স্টোরড)** | F9 স্ট্রিমড আপলোদ + `attachments` টেবিল + mime/magic-bytes allow-list + sha256 dedupe + থাম্বনেইল + কোটা | — | ৩ দিন | ১৫ MB PDF/ছবি ফোনে-ফোনে যায়, RAM-স্পাইক ≤৬০ MB; `.php`/`.exe` আপলোদ → `415`; ডুপ ফাইলে ডিস্কে ১ কপি; ডিস্ক-ভরাট হলে পরিষ্কার `QUOTA_FULL` বার্তা |
| **P৮** **গ্রুপ / কাস্টমাইজ গ্রুপ চ্যাট** | `kind='group'` + `conversation_members` + গ্রুপ-তৈরি/সদস্য-যোগ-উলটান UI (`left_at` হিস্ট্রি-সীমা) + unread/মিউট | ✅ (P২) | ৩ দিন | admin নাম দিয়ে ৫ জনের গ্রুপ খোলে; বের হওয়া সদস্যের fetch → `403`; পুরোনো বার্তা দেখে নতুনটি দেখে না; একই গ্রুপে দুই ফোনে বার্তা ≤৫০০ মি.সে. |
| **P৯** **গ্রুপ অডিও কল (mesh ≤৪)** | একটি peer-টু-peer গ্রিড; `group_calls` লগ; জয়েন/লিভ ইভেন্ট | ✅ | ৪ দিন | ৪ ফোনে ১০ মিনিট কথা — কেউ ড্রপ করে না, `max_peers` লগে প্রমাণ; ৫জন চাইলে UI আগেই "SFU দরকার" জানায় |
| **P১০** **গ্রুপ ভিডিও — "ভিডিও এক, অডিও সবাই"** | হোস্ট ভিডিও পাঠায়, বাকিরা শুধু দেখে/শোনে (mesh-চাপ ১ আপলোডে সীমাবদ্ধ) | ✅ | ৩ দিন | ৬ ফোন + অ্যাডমিন PC: হোস্টের ছবি সবাই দেখে, ২ জন মাইক চালু করে ব্যাহত হয় না; PC-তে CPU <৩০% (মাপা) |
| **P১১** **P2P দ্রুত ফাইল (WebRTC DataChannel)** | দুজনে অনলাইনে থাকলে বড় ফাইল সার্ভার-ডিস্ক ছাড়াই ফোন→ফোন/PC | ✅ | ২ দিন | ৫০ MB ভিডিও LAN-এ ≤২ মিনিটে পৌঁছায়, প্রাপকের ডিস্কে sha256 মিলে; সার্ভারে ফাইল জমে না |

> **P৭ কেন দেরি করবে না:** এটি P২-এর ঠিক পরেই বসাতে পারেন (অ্যাডমিন/শিক্ষকরা কাগজ-ছবি দরকারি জিনিস পাঠাবেন) — কল-নির্ভরতা শূন্য। আর **P১১ optional-but-lovely**: LAN-এ এত দ্রুত যে ছবি/PDF/ভিডিও হস্তান্তরে সার্ভার ডিস্ক বাঁচে।

> **ক্রমের যুক্তি:** P১ সার্ভার-নির্ভরতা ছাড়াই **আজকের XAMPP-এই** চলবে → ব্যবহারকারী ১ সপ্তাহের ভেতর ব্যবহার করে দেখবেন, P২/P৪-এর দরকার আছে কিনা সে সিদ্ধান্ত নেবেন। **P২ না করেই P৪/P৩b করবেন না** (signaling-এ ws ছাড়া কল-সেটআপ ৫-২০ সেকেন্ড হয়)। **P৩b = সবচেয়ে কম দামি কল-জয়**: কোনো APK-পরিবর্তন ছাড়াই শুধু অ্যাডমিন PC-র ব্রাউজারে কল-স্ক্রিন — তারপর P৪-তে ফোন↔ফোন, P৬-তে ভিডিও দুই জোড়াতেই।

---

## ৬. চেক — প্রতিটি ধাপের ভেরিফিকেশন গেট

**প্রতি কমিটে চলবে (আজকের বেসলাইন):** `flutter analyze` → ০ issue • `flutter test` → **৪৪/৪৪** (আজ ৪৪টি ফাইল) + নতুন চ্যাট/কল টেস্ট • `pwsh smoke-test.ps1` → ✅

| গেট | পরীক্ষা | পাস মানদণ্ড |
|---|---|---|
| **T-১** ইউনিট | `seq` মনোটোনিক (২০০ concurrent send) | কোনো ফাঁক/ডুপ নেই; `uq_msg_conv_seq` ভায়োলেশন retry-তে ঠিকমতো হ্যান্ডেল হয় |
| T-২ ইউনিট | `client_msg_id` dedupe (একই বার্তা ৩ বার retry) | DB-তে ১ সারি; অ্যাপে ১ bubble |
| T-৩ ইন্টিগ্রেশন | `/health`, emit-ব্যর্থ → tail-poll ধরে | emit ব্লক করে ৫০ বার্তা → সব ২ সেকেন্ডের ভেতর পৌঁছায় |
| T-৪ ইন্টিগ্রেশন | socket mid-send বিচ্ছিন্ন ( airplane ) | অর্ধেক-পাঠানো বার্তা duplicate নয়; queue-তে 'ব্যর্থ' দেখায়; পুনরায় চাপালে একবারই যায় |
| **T-৫ সিকিউরিটি** | URL+লগণ চেকলিস্ট (নিচের টেবিল) | প্রতি endpoint-এ ২০০/৪০১/৪০৩ প্রত্যাশিত; `NOT_MEMBER` ধরা পড়ে |
| T-৬ সিকিউরিটি | XSS/CSV/SQL | `<img onerror>` বডি → admin ইনবক্সে escaped; `' OR 1=1` → 0 rows; prepared statement |
| T-৭ LAN-সীমা | ৩য় ফোন মোবাইল ডাটায় | কল/চ্যাট UI স্পষ্ট "অফিস নেটওয়ার্কে নেই" দেখায়, হ্যাং নয় |
| T-৮ কল | mDNS caveat (Android LAN ICE) | `.local` candidate resolve হয়ে RTP বহন হয় — **ডিভাইসে না মেলা পর্যন্ত এটি গবেষণা-খোলা (§৯)** |
| T-৯ কল/ব্যান্ডউইথ | ৫ ফোনে একসাথে চ্যাট + ১ কল | MySQL query <৫০ মি.সে. (EXPLAIN-এ ইনডেক্স-স্ক্যান); ws latency <২০০ মি.সে. |
| T-১০ ROM ম্যাট্রিক্স | Xiaomi/Oppo/Samsung, Android 13/14 | P৫-এ foreground service হতাত হয় না; POST_NOTIFICATIONS deny হলে কল স্ক্রিন ঠিকঠাক থাকে |
| T-১১ রিবুট | PC রিবুটের পর service চলবে | `schtasks`/NSSM-সেট-আপ; ws:৮০৯০ পুনরায় reachable; অ্যাপ অটো-রিকানেক্ট |
| **T-১৩ ব্রাউজার** | অ্যাডমিন কল: `http://<LAN-IP>/admin/call.php` বনাম `https://localhost/...` | http-তে `getUserMedia` ডেনাইড — UI-তে স্পষ্ট ব্যানার `HTTPS-এ খুলুন` (চুপ করে হ্যাং নয়); https-তে অনুমতির পর দ্বিমুখী স্ট্রিম চলে |
| **T-১৪ ইন্টারঅপ** | ফোন (`flutter_webrtc`) ↔ PC Chrome ভিডিও+অডিও | দুই দিকেই শব্দ/ছবি আসে; `getStats()`-এ ICE state `connected`/`completed`, LAN-এ packet loss <১% |
| T-১২ রিগ্রেশন | চ্যাট-ফিচার অফ করলে পুরো অ্যাপ আগের মতো | `sync` ২৬→৪৪ টেস্ট পাস; `build_trial_apk.bat` বিল্ড হয় (APK সাইজ নোট: `flutter_webrtc` ~৬-৮ MB) |
| **T-১৫ ফাইল** | mime/magic-byte স্পুফিং | `evil.php`-এর নাম বদলে `evil.jpg` → **গ্রহণযোগ্য নয়** (magic bytes মিলে না); আসল JPEG-এর নাম `evil.php.jpg` → সার্ভার-নির্ধারিত hash-নামে সেভ, `Content-Disposition: attachment` |
| T-১৬ ফাইল | বড় ফাইলে মেমোরি (F9-এর প্রমাণ) | ২০ MB আপলোদের সময় DevTools/RSS-স্ন্যাপশে অ্যাপ RAM <১২০ MB; UI ৬০ fps-এর নিচে না নামে; `.part` ফাইল rename হয় শুধু sha256 মিললে |
| T-১৭ ফাইল | কোটা/ডিস্ক-ভরাট | `uploads/chat/` কৃত্রিমভাবে ভরে ২১তম আপলোদ → `507/QUOTA_FULL` JSON, সার্ভারে **আধা-লেখা ফাইল থাকে না**, অ্যাপে পরিষ্কার বাংলা বার্তা; `admin/chat_files.php`-এ বার দেখায় |
| T-১৮ গ্রুপ | সদস্যতা-বদলের সিদ্ধতা | উলটানো সদস্যের টোকেন দিয়ে `messages_pull` → `403`; ws subscribe বাতিল হয় ≤২ সে.; `left_at`-এর পরের বার্তা তার UI-তে আসে না; owner নিজে বের হলে গ্রুপ এতিম হয় না (দ্বিতীয় owner-কে উত্তরাধিকার) |
| T-১৯ গ্রুপ কল | mesh-ছাদ প্রমাণ | ৪ জনে ১০ মিনিট অডিও — অ-বিচ্ছিন্ন; ৫ম যোগ করতে গেলে UI আগেই সতর্ক করে; `getStats()`/লগে `max_peers` রেকর্ড; **AP-আইসোলেশন** থাকা রাউটারে LAN-এর সব ফোন পরস্পরকে দেখে কিনা (না দেখলে P2P সব A↔A PC-র মাধ্যমে ফলব্যাক) |
| **T-২০ ডিপ্লয়-সাম্য** | প্রতিটি PHP-সম্পাদনার পর `diff -rq api server/api` ও `diff -rq admin server/admin` (chat-ফাইল) | **খালি আউটপুট** = ওয়েবরুট চলছে সঠিক কোড দিয়ে। সম্পাদনা `server/`-এ, Apache চলছে রুটের `api/`/`admin/` কপি দিয়ে — সাম্য ভাঙলে গেট "ফেল" করে অথচ কোড ঠিক (২০২৬-১১-০২-এ তিনটি R-গেট এতেই ভেঙেছিল) |
| **T-২১ রিং-রিগ্রেশন** | `node tool/realtime-check.js` (R১১/R১৩/R১৪/R১৫/R১৬) + `flutter test test/call_host_test.dart` | **১৭/১৭** (ws ও wss দুই ট্রান্সপোর্টে) **+ ৪/৪** — বিশেষত R১৩: কানেক্টের *পরে* খোলা কথোপকথনে (সাবস্ক্রাইবার ০) ring পৌঁছায়, R১৫: গন্তব্য অফলাইনে হলে প্রেরক নোটিশ পায় (জানালা-টিউনিং: T-২৭), আর CallScreen না-খোলা অবস্থাতেই CallService `incomingRinging`-তে পৌঁছায় |
| **T-২২ অ্যালার্ট** | `flutter test test/chat_alert_test.dart` (মক MethodChannel) | নিজের/`system`/মোছা/**খোলা কথোপকথন**—এ অ্যালার্ট নেই; ২ সে.-বার্স্ট একটি ব্যানারে মিশে গুনে দেখায়; Dart↔Kotlin কল-নাম ও আর্গুমেন্ট মিলে যায় (`notifyMessage`/`notifPermission`/`requestNotifPermission`/`vibrate`); নোটিফিকেশন ব্যর্থ হলে ভাইব্রেশন ফলব্যাক চলে |
| **T-২৩ কল-গুণমান** | `flutter test test/call_quality_test.dart` + কল স্ক্রিনের লাইন | `getStats()` রো → RTT/জিটার/বাফার/প্যাকেট-হারানো (সেকেন্ড→মিলিসেকেন্ড, audio-only, মিসিং-ফিল্ডে ক্র্যাশ নয়); **ডিভাইসে মাপা**: RTT <৩০ms LAN, `slow` থ্রেশহোল্ড (RTT>১৮০ / বাফার>২০০ / জিটার>৬০) দেখলে কারণ-পরামর্শ বের হয় |
| **T-২৪ ফাইল (P৭)** | `tool/file-check.php` (A1–A26 = ২৯ লাইন, `FILE_GATES_PASS`) + `flutter test test/file_transfer_test.dart` (২০) | চাঙ্ক-সাইজ/ইনডেক্স/`X-Chunk-Sha256` যাচাই; ম্যাজিক-বাইট স্পুফিং বাতিল **এবং** আধা-লেখা ডির সঙ্গে সঙ্গে মুছে যায়; রিজিউমে সার্ভার `uploaded[]` দেয়; সফল commit → `file_send` → pull → `client_msg_id` ডিডিউপ; ডাউনলোড ২০৬ Range / ৪১৬; অ-সদস্য ৪০৩, `left_at`-পর ৪০৩, সরাসরি `uploads/` URL ব্লকড; কোটা ৫০৭; ২৫ ঘ.-পুরোনো `uploading` পরের init-ে পরিস্কার; গেট নিজের সারি মোছে, আসল ডেটা অক্ষত |
| **T-২৫ ছোট APK (ABI)** | `tool/apk-abi-check.php` (B1–B14, `APK_ABI_GATES_PASS`) + `flutter test test/app_update_test.dart` | ফোনের ABI (`?abi=` বা `X-Device-Abi`) দেখে ভ্যারিয়েন্ট বাঁচে — arm64 **৩৭.২ MB** / armv7 **২৯.৯ MB** (universal ১০৪.৩ MB-এর বদলে); ভ্যারিয়েন্ট না-থাকলে ৪০৪ নয়, ডিফল্টে ফেরে; অবৈধ/ট্রাইভার্সাল abi (`../../server/api/config`, `x86_64/../arm64-v8a`) → ডিফল্ট, কনফিগ লিক নয়; `download_path`-এ abi বহন করে; sha256 ক্যাশ ফাইল-নাম-কি (ভ্যারিয়েন্ট-মিশ্রণে `SHA_MISMATCH` আটকায়) |
| **T-২৬ ব্যাকগ্রাউন্ড রিং (P৫)** | `tool/background-ring-check.php` (R1–R7, `BACKGROUND_RING_GATES_PASS`) + `flutter test test/call_ring_policy_test.dart` (১১) + `test/call_host_background_test.dart` (৬) | সার্ভার-পক্ষে: `ringing`→callee accept→`active` (`connected_at`), `ended`-এ `duration_s` সার্ভার-ঘড়িতে (০ নয়), ৪৫ সে.+ পুরোনো ringing স্বয়ংক্রিয় `missed/ring_timeout`, চূড়ান্ত-পরে লেখা → ৪০৯ `ENDED`। অ্যাপ-পক্ষে: সামনে `CallScreen`, পেছনে `ringNotify` (full-screen intent) + `guardStart`, শেষে `ringCancel`+`guardStop`; `keepAliveInBackground` (`callKeepAlive`, ডিফল্ট চালু), আর service শুধু লগ-ইন অবস্থায়। **ম্যানুয়াল বাকি:** T-১০ রোম-ম্যাট্রিক্স — স্ক্রিন অফ/অন্য অ্যাপে রিং; সোয়াইপ-মারা অ্যাপে FCM নেই বলে কিছু পৌঁছাবে না |
| **T-২৭ প্রেজেন্স-জানালা** | `node tool/realtime-check.js` R১৬ (ws ও wss দুইয়ে) + `tool/restart-realtime.ps1` | মাপা (সঠিক গেটে): **সোজা ws-এ RST→presence = ২ মি.সে.** (ping/alive-এর দরকারই হয় না)। **wss/Apache `mod_proxy_wstunnel`-এ মরা ডাউনস্ট্রিম সকেট ~৩০০ সে. (ডিফল্ট `Timeout`, কনফিগে `ProxyTimeout` নেই) পর্যন্ত `/health`-এ গুনে ওঠে** — গেটের ১৫০ সে.-এর জানালায়ও পড়েনি; পরে ৪→২→১-এ নামা দেখা গেছে। ফল: টানেল-ধরে ফোন হঠাৎ নিখোঁজ হলে প্রেজেন্স মিনিট-খানেক ধুলো থাকে, আর `relaySignal` সকেট *পায়* বলে রিং কালো-ছিদ্রে লুকিয়ে যেতে পারে (নোটিশ আসে না) → **R-৯ (নতুন ঝুঁকি): `ProxyTimeout 20` + রিং-অ্যাক/রি-রাউট**। টিউনিং যেকারণে দরকারি: `PING_MS 20000→5000`, `ALIVE_MS 60000→10000` (সর্বোচ্চ ~১৫ সে.), কারণ Node-র নিজস্ব পিং-পং-টাইমারই একমাত্র সহারা যেটি *হ্যাং* সকেট ধরে |
| **T-২৭a গেট-স্বাস্থ্য (দুটি বগ, গেটেই)** | একই R১৬ লাইন, আগের রানের সঙ্গে তুলনা | (১) `waitFor` **ব্যাকলগ খাতা** দেখত → RST-এর *আগে* এসে যাওয়া presence ফ্রেমে C-ই ছিল না, তাই `ms=0` **মিথ্যা-পাস** দিত; R১৬-এর জন্য নতুন `waitNew()` (শুধু নতুন ফ্রেম) + "ধরার-আগে-C-অনলাইন" ছাপা হয়। (২) **গেটের নিজস ws ক্লায়েন্ট সার্ভারের PING-এ PONG দিত না** → `PING_MS=৫০০০`-এর পর সার্ভার গেট-সকেটগুলোকেই ~১৫ সে.-এ 'মৃত' ধরে presence থেকে নামাচ্ছিল (R৯/R১১/R১৬ উল্টো ফলে যেত)। RFC 6455 মেনে পং যোগ করা হয়েছে; **প্রোডাকশনে ঝুঁকি নেই** — dart:io-র `websocket_impl.dart:1524-1525` ইনবাউন্ড PING-এ স্বয়ংক্রিয় PONG পাঠায় (কোডে মেলানো)। (৩) R১৬-এর সীমা এখন ট্রান্সপোর্ট-সাপেক্ষ (ws ৪৫ সে. / টানেল ১৫০ সে.) + ব্যর্থ হলে `/health` সকেট-গণনা ছাপে, তাই "কে দোষী" স্পষ্ট |
| **T-২৮ ডুপ-হ্যাংআপ** | `flutter test test/call_state_machine_test.dart` (১৬) | দুই পাশ একই সাথে বোতাম চাপলে **আগে পৌঁছানো কারণটাই রেকর্ডে থাকে**: `end()` ডুপ-কলে `accepted:false` দেয় (স্টেট বদলায় না) **এবং সংরক্ষিত `endReason`-টিই ফেরত দেয়** — আগে `null` দিত, তাই এই পরীক্ষাই ফেল করেছিল (ধাপ ৫-এর ফুল-সুইট রানে ধরা)। `CallService.hangup()` `ended`-অবস্থায় আগেই ফিরে যায়, তাই সার্ভারে দ্বিতীয় লেখা যায় না; সার্ভারপক্ষেও একই নিশ্চয়তা (R৬ → ৪০৯ `ENDED`) |
| **T-২৯ ws-অনুমোদন (V৩ #৫৯)** | `php tool/ws-origin-check.php` (O1–O13 + L1–L5, `WS_ORIGIN_GATES_PASS`) + realtime **R১৮/R১৯/R২০** | `ws_auth.php` এখন Origin যাচাই করে — **খালি Origin = নেটিভ অ্যাপ, অনুমোদিত** (Flutter হ্যান্ডশেকে Origin পাঠায় না), ব্রাউজার দিলে `localhost`/`*.local`/**প্রাইভেট IP** (10/8, 172.16/12, 192.168/16, 127/8, 169.254/16, ::1) বা এই সার্ভারের নিজের হোস্ট; পাবলিক ডোমেইন/IP → **৪০৩ `BAD_ORIGIN`**। `WS_EXTRA_ORIGINS` দিয়ে LAN-এর বাইরের হোস্ট যোগ করা যায়। Node-তে স্লাইডিং-উইন্ডো **১২০ inbound ফ্রেম/মিনিট** (`--msg-per-min`) → ছাড়লে `RATE_LIMITED` + সকেট বন্ধ (R১৮: ২০০ ফ্রেমে ১২০-এ আটকায়)। R১৯ প্রমাণ করে Origin **টানেল-সহ** PHP-তে পৌঁছায়, R২০ প্রমাণ করে নিজের হোস্টের Origin-এ ব্রাউজার (P৩b) ভাঙে না |
| **T-৩০ ফাইল-জীবনচক্র + অ্যাডমিন (T-১৭/F১১)** | file-check **A26a/A26b/A26c** + admin-inbox **A10–A14** | **A26a**: বার্তা-নেই `ready` (২ঘ পুরোনো) সারি + ডিস্ক-কপি *লাইভ* `file_init.php`-এর আমর্টাইজড পার্জে যায় (`file_purge_orphans`), বার্তা-যুক্ত ফাইল অক্ষত। **A26b**: `admin/users.php` ইউজার মোছার আগে `file_purge_user_files()` — FK CASCADE সারি নেয় কিন্তু **ডিস্ক-কপি রাখত**, এখন দুটোই যায়। **A26c**: `file_missing_blobs()` = "রো আছে, blob নেই" ধরে **শুধু সেই সারিই** `failed` করে (`$only` প্যারামিটার — গেট আসল ডেটা ছুঁয়ে না)। **A13/A14**: নতুন `admin/chat_files.php` — মোট ডেটা/কিন্ড-ভিত্তিক কার্ড, প্রতি-ইউজার কোটা-বার (৫০০MB), অর্বান/আধা-আপলোদ/ভাঙা-ফাইল গণনা + 🧹পরিস্কার / ⚠️চিহ্নিতকরণ (CSRF); শিক্ষক দেখে না। **A10–A12**: সার্ভার-সাইড খোঁজ (ধাপ ৩c) — গ্রুপের লেখা/ফাইলের নাম মিলায়, **১-to-১-এর লেখা কুয়েরিতে তোলেই না (N-১৩ খোঁজেও)**, মেটাডেটায় (সদস্যের নাম/শিরোনাম) চলে; `EXISTS`-সাবকুয়েরি তাই সদস্য-গণনা ভুল হয় না |
| **T-৩১ রিং-অ্যাক (R-৯-এর প্রোটোকল-অর্ধ)** | realtime **R২১/R২২** (ws **ও** wss-এ সবুজ) | ক্যালি-অ্যাপ রিং পেলে `event:'ack'` পাঠায় → Node প্রেরকের নজরের টাইমার বাতিল করে (R২১: ring+ack পাস, `unconfirmed` আসে না); **৬ সে.-এ অ্যাক না-এলে** প্রেরক `signal:unconfirmed` পায় (R২২: wss-তে **৬,০০৪ মি.সে.**) — মানে Apache টানেল মরা সকেট ধরে রাখলেও "ডাক অন্ধকারে হারানো" এখন **প্রাকৃতিকভাবে ৬ সে.-এর ভেতর প্রেরকে জানা যায়**, `signal:undelivered`-এর (কোনো সকেটই নেই) পাশে নতুন স্তর। পুরোনো APK অ্যাক পাঠায় না → তাদের কাছে এটি কেবল **নরম নোটিশ** (`CallService.deliveryNotice`), কল থামে না; আক-চলানো ভার্সনে `ringAcked=true`। ব্যাকওয়ার্ড-কম্প্যাটিবল: অজানা ws `type` Dart-এর switch-ে নীরবে উপেক্ষিত (কোডে মেলানো); UI: `call_screen.dart:_statusFor`-এ “ওপাশের ফোনে পৌঁছেছে ✓” কিংবা নরম `deliveryNotice` দেখায় |
| **T-৩২ ব্রাউজার ↔ অ্যাপ কল (P৩b)** | `php tool/browser-call-check.php` (**B1–B10**, `BROWSER_CALL_GATES_PASS`) | অ্যাডমিন টোকেন→`ws_auth`, direct conv খোলা, ব্রাউজার→শিক্ষক `call_create` (`ringing`+`call_events`), শিক্ষক accept→`active` (`connected_at`), ব্রাউজার hangup→`ended` (`duration_s`), **দ্বিমুখী কলিং**, `admin/call.php` ↔ `server/admin/call.php` সাম্য, `assets/rtc.js`-এ `BrowserCallManager`+stats, শেষে সাময়িক ডেটা মোছা (users/calls অক্ষত)। **অ-যাচাই:** ক্রোমে আসল দ্বিমুখী অডিও — PC-তে CA trust এখনও নেই (`tool/install-lan-ca.ps1 -Verify` মাপা) |
| **T-৩৩ ভিডিও ১-to-১ (P৬)** | `php tool/video-call-check.php` (**V1–V8**, `ALL_VIDEO_GATES_PASS`) + `test/video_call_test.dart` | `call_create.php mode='video'` → DB-তে `mode='video'`; active→ended চক্র; `mode='audio'`/অনুপস্থিত/অবৈধ → `audio` (রিগ্রেশন); rtc.js-তে `placeVideoCall` + ভিডিও-কনস্ট্রেইন্ট; `admin/` ↔ `server/admin/` rtc.js হুবহু মিল; ক্লিনআপে আসল `call_sessions` অক্ষত। `call_sessions.mode ENUM('audio','video')` স্কিমা+লাইভ DB দুইয়েই মাপা; `VideoCallScreen` কল-স্ক্রিন থেকে নেভিগেটেড |
| **T-৩৪ কল-কোয়ালিটি পর্যবেক্ষণ (ধাপ ৮-অর্ধ)** | `php tool/call-check.php` (**১৯ লাইন**, নতুন **K17**) | `call_sessions.avg_rtt_ms/max_jitter_ms/packet_loss` (INT NULL, additive; `schema.sql:512-514` + লাইভ `SHOW COLUMNS`-এ মাপা) — Dart কল শেষে পাঠায় (`call_service.dart`), `admin/messages.php` রিয়েলটাইম-কার্ডের পাশে `AVG(NULLIF(avg_rtt_ms,0))`/জিটার/`SUM(packet_loss)` দেখায়; K17 লাইভ POST→সারি-মিল প্রমাণ করে। *(সারি রানের সময় mesh (P৯) নেই ছিল — গ্রুপ-পক্ষ T-৩৫-এ দেখানো)* |
| **T-৩৫ গ্রুপ কল mesh ≤৪ (P৯, স্লাইস ১–৪)** | `php tool/mesh-migrate.php` (`--dry-run`→`--apply`→`--verify`) + `php tool/group-call-check.php` (**G1–G17**, `GROUP_CALL_GATES_PASS`) + `node tool/realtime-check.js` (**R২৩**) + `flutter test test/group_call_machine_test.dart` (**১৫**) | **ডেটা:** `call_participants` (PK `call_id+user_id`, role/state/joined-left/end_reason, FK×2 CASCADE) ও `callee_user_id → NULL` — ব্যাকআপ `_db_backup/pre-mesh-20261103-132126.sql` (১৭,৫৮৭ বাইট/৫৪ সারি) **লেখা-আগে**, মাইগ্রেশনের মুহূর্তে বিদ্যমান ১৯টি সেশন ১৯→১৯ অক্ষত, দ্বিতীয় `--apply` = পরিবর্তন নেই (ইডেম্পোটেন্ট), `--verify` → `MESH_SCHEMA_OK`। **API:** `call_create.php` গ্রুপ-শাখা (`callee_user_ids[]`, পুরোনো `callee_user_id` ফর্মও চলে) → `peers=4`; ৫ম → **409 `CALL_FULL`**, অ-সদস্য → 403 `NOT_IN_CONV`, নতুন `call_peer.php` (নিজের সারিই শুধু; বাইরের → 403 `NOT_PARTICIPANT`; ১-to-১ → 400 `NOT_GROUP`); `call_open_session`/`call_expire_stale` এখন participant-ও দেখে → G10 `CALLEE_BUSY` participant-ধরে, G15 টাইমআউটে সেশন+সবার সারি `missed`, G15b দেরি-accept 400, G16 চূড়ান্ত-পরে 409, G13b creator-ছেড়া = সবাই `left` + সেশন `ended`, G17 গেটের নিজস্ব সারি CASCADE-তে মোছা (আসল হিসাব before=after; চূড়ান্ত রান ২০২৬-১১-০৩ ২০:০৫: users 7 / conv 5 / msg 69 / calls 20 / participants 0 / এতিম 0)। **সিগন্যাল:** Node-র রিং-নজরের কী কম্পোজিট `call_id + ':' + to` → R২৩ (২ পিয়ারের মধ্যে নীরবটিরই শুধু `signal:unconfirmed`) — **ws ২৩/২৩ ও wss ২২/২৩** (wss-তে শুধু R১৬ বাকি = `ProxyTimeout` রান-বাকি, R-৯)। **রাজ্য:** `CallPeer`/`PeerState` + `startGroup/receiveGroupIncoming/selfJoined/peerEvent/groupTick/resolveSessionState` — সার্ভার-নিয়মের প্রতিরূপ (active-পরে বাকি রিং থাকলে সেশন `ringing`-এ ফেরে না = G6)। **রিগ্রেশন:** `call-check` ১৯/১৯ (K4-এর নতুন চুক্তি: গ্রুপে `GROUP_CALL_LATER` আসে না), `background-ring` R1–R7। **অ-মাপা (স্লাইস ৫, ৩+ ফোন):** `_pcs` মিনিয়াশ/অডিও-মিক্স, `group_call_screen.dart`, থ্রেড-হেডার গ্রুপ-বোতাম, T-১৯ AP-isolation |
| **T-৩৬ OTA-সামঞ্জস্য গেট (B15/B16) — লাল ধরা → +69 প্রমোশনে সবুজ** | `php tool/apk-abi-check.php` (**B1–B16**; B15/B16 নতুন) | **কী ধরে:** `build_release_apk.bat` চারটি নামেই (latest + arm64 + armv7, `updates/` ও `server/updates/` দুই জায়গায়) কপি করে, কিন্তু **`build_trial_apk.bat` শুধু `latest.apk` বদলায়** (লাইন ৭৫–৭৬)। একবার ট্রায়াল চালালে → ABI-নামের ফাইল পুরোনো থাকে, `apk_pick()` ABI-ফাইলই প্রাধান্য দেয়, তাই **`X-Device-Abi`-সহ ফোন পুরোনো বিল্ডই পায়**, অথচ ABI হেডার-বিহীন ক্লায়েন্ট **মেয়াদ-সহ ট্রায়াল** APK "সাধারণ আপডেট" নামে পায়। **মাপা (২০২৬-১১-০৩ রাত): B15 FAIL** — `latest.apk` build **৬৮**, `arm64-v8a` ও `armeabi-v7a` = **৬৬**; **B16 FAIL** — `updates/…-latest.apk`-এর sha256 (`7e78987e0e15bd8464102303d12b38eb`) **হুবহু** `build/app/outputs/flutter-apk/trial-60-days/…-arm64-v8a.apk`-এর সঙ্গে মিলেছে (প্রমাণ: ২০:২৩-এর বিল্ডটি `build_trial_apk.bat`-এর)। **সবুজ হয়েছে (২০২৬-১১-০৩ ২১:৩৩–২১:৪৫):** `build_release_apk.bat` → **2.1.2+69**, split-per-ABI, `--dart-define` নেই = **মেয়াদ-বিহীন**। ⚠️ **পথে একটি আসল বাগ ধরা পড়েছে:** Git Bash থেকে `cmd //c build_release_apk.bat` চালানোর সময় `chcp 65001`-এর পর cmd ব্যাচ-ফাইলের ভুল বাইট-অফসেট থেকে পড়া শুরু করে → `echo`/`copy` লাইন ভেঙে `'ho.'`, `'/Y'`, `'destination.'` এরর দেয় এবং **`:copy_apk` সাব-রুটিনটাই চলেনি** (বিল্ড কিন্তু সম্পূর্ণ সফল)। বাকি প্রমোশন হাতে করা হয়েছে: `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` → `latest.apk` + `-arm64-v8a.apk`, `app-armeabi-v7a-release.apk` → `-armeabi-v7a.apk` (`updates/` ও `server/updates/` দুইয়েই, **sha256 মিলিয়ে**), দুটি `.apk_hash.json` মোছা। **নতুন প্রমাণপত্র:** `updates/.apk_provenance.json` (`trial_days=0`, `build_number=69`) — `tool/build-apk.ps1` এখন এটি নিজে থেকেই লেখে, আর **B16 প্রমাণপত্র প্রথমে পড়ে** (না-থাকলে sha-তুলনায় ফিরে যায়; প্রমাণপত্র ও লাইভ build নম্বর অমিল হলেও B16 ফেল করে)। **নিয়ম (নতুন):** `.bat` **ডাবল-ক্লিকে** চালান (UTF-8 কনসোলে এটি ঠিক কাজ করে — ১৩:১৫ ও ২০:২৩-এর রান প্রমাণ); এজেন্ট/SCM-পথ = `powershell -NoProfile -ExecutionPolicy Bypass -File tool/build-apk.ps1`। **যাচাই:** `version.php` তিন পথেই build=**69** (arm64 ৩৭,২৯১,৩২৫ / armv7 ২৯,৯৪৯,৩৩১ / ডিফল্ট=arm64), `download_apk.php?abi=arm64-v8a` = ৩৭,২৯১,৩২৫ বাইট, `apk-abi-check` **B1–B16 সবুজ**, `flutter analyze` ০, `flutter test` ৪৪৪ পাস/২ স্কিপ |
| **T-৩৭ mesh স্লাইস ৫ (মিডিয়া+UI) — কোড ✅, অডিও অ-মাপা** | `flutter test test/group_call_service_test.dart` (**১৭**) + `test/group_call_screen_test.dart` (**৬**) + `flutter analyze` **০** + ফুল-স্যুট **৪৬৭ পাস / ২ স্কিপ / ০ ফেল** | **নতুন:** `rtc_peer_engine.dart` (অ্যাবস্ট্রাক্ট + প্লাগিন-ইম্প; LAN-only ICE, Opus ৪০kbps, কনস্ট্রেইন্ট ১-to-১-এর `_mediaConstraints()`-এর সঙ্গে শেয়ার), `call_peer_link.dart` (প্রতি-পিয়ার SDP/ICE ক্রম, মুলতুবি→ফ্লাশ), `group_call_screen.dart` (টাইল + প্রতি-ব্যক্তির অবস্থা), `CallService.startGroup/acceptGroup/declineGroup/leaveGroup/_handleGroupSignal/_linkFor/sampleGroupQuality`, থ্রেড-হেডারে `Icons.groups` → ডাকার-আগে-বাছনি শিট (সর্বোচ্চ ৩ আমন্ত্রিত), `CallHost`-এ গ্রুপ-রিং রুটিং + নোটিফিকেশন-শিরোনাম। **নিয়ম:** যে পরে যোগ দেয় সেই `offer` করে (ডাকিনী `accept`-এর পর `roster` পাঠায়) → সরাসরি P2P, ডাকিনী মাধ্যম নয়; DB-তে নিজের সারি `call_peer.php` (active/declined/left) — **`call_state.php` নয়** (গেট G13b/G15-এর ক্লায়েন্ট-প্রতিরূপ)। **টেস্ট চারটি আসল বগ ধরে ফিক্স করেছে:** (১) একই স্ক্রিনে দুটি FAB → **Hero ট্যাগ সংঘাত** (নেভিগেশনে অ্যাসার্শন; `heroTag` বসানো), (২) ব্যস্ত অবস্থায় উপেক্ষিত ডাক `creatorId` মুছে দিত (পরবর্তী সিগন্যাল ভুল পাশে যেত), (৩) `bye` শুধু খোলা লিংকে যাচ্ছিল (লিংক-বিহীন পিয়ারের টাইল স্থির), (৪) স্ক্রিন service-listener ছাড়া ১ সে. টাইমারের অপেক্ষায় বসত। **এই ল্যাবে মাপা যায় না (সৎভাবে):** ৩ জনে আসল অডিও-মিক্স/প্রতিধ্বনি/CPU, ভিডিও টাইল (`bindPeerRenderer` বাঁধা; UI অডিও-প্রধান — §৭-এর সিদ্ধান্ত), T-১৯ AP-isolation। **সীমা:** কল চলতে থাকলে পরে কাউকে ডাকা যায় না — mid-call join **P১০** (সার্ভারে ইভেন্ট/এন্ডপয়েন্ট লাগে), তাই বাছনি আগেই |
| **T-৩৮ অ্যাপ-নিবন্ধন + ইউজারনেম লগইন (মাইগ্রেশন ও মিরর ফিক্স)** | `php tool/registration-check.php` (**G0–G10**, `REGISTRATION_GATES_PASS`) | **লক্ষণ:** ফোনে "অ্যাকাউন্ট খুলুন" ৫০০/৪০৪, আর অ্যাডমিন প্যানেলের নিবন্ধন-পাতা খালি। **দুটি নীরব কারণ একসাথে:** (১) `server/api/register.php` + `login.php`-এর ইউজারনেম-পথ লেখা হয়েছিল কিন্তু **রুটের `api/` কপিতে মিরর হয়নি** (Apache রুট থেকে চলে) ও **লাইভ DB-তে মাইগ্রেশন চালানো হয়নি** (`users.username`, `registration_requests`, `registration_attempts`); (২) এই ফিচারের কোনো গেটই ছিল না, তাই গেট-চেইন সবুজ থাকার সময়ও কিছু বোঝা যায়নি। **ফিক্স:** `_db_backup/pre-username-20261104-033255.sql` (৭ সারি) → idempotent মাইগ্রেশন প্রয়োগ (`information_schema` + `PREPARE`) → মিরর (`diff -rq api server/api` খালি) → নতুন গেট। **মাপা:** আবেদন→`pending`, ডুপ→400 `PENDING`, ছোট username/পাসওয়ার্ড→400, hash=**argon2id** (প্লেইন কোথাও নেই), অনুমোদনের পর **ইমেইল ও ইউজারনেম দুইভাবেই ২০০**, একই ইউজার-আইডি, ভুল পাসওয়ার্ড ৪০১, একই IP-তে ১০টির পরে **429 `RATE_LIMIT`**, শেষে সাময়িক সব মোছা (users 7→7) |
| **T-৩৯ আটকে-থাকা কল-সূপ + রিয়েলটাইম সুপারভাইজর (রাতের ডাউনটাইম ফিক্স)** | `php tool/realtime-sweep-check.php` (**S1–S4**, `SWEEP_GATES_PASS`) + kill-recovery রান (node-কে মারা → ৯ সে.-এ `/health` আবার হ্যাঁ, `up_s=6`) | **লক্ষণ (আজ সকাল):** `admin/messages.php`-এর কার্ড **"রিয়েল টাইম সার্ভার বন্ধ"**, অথচ MySQL/Apache ঠিক। লগ: `TAIL_FAIL http 500 DB_ERROR`-এর পর কোনো লাইন নেই, কোনো স্ট্যাক-ট্রেস নেই — অর্থাৎ detached প্রসেসটি নীরবে মরেছে। **তিনটি ফিক্স:** (১) `server/api/realtime_sweep.php` (শেয়ার্ড-কী + লুপব্যাক, শুধু কাউন্ট ফেরত দেয়) → `_call_lib.php:call_expire_all_stale()` (পুরোনো লেজি সূপকেই প্রতি-ইউজার রাউন্ডে ব্যবহার করে, ডুপ্লিকেট SQL নয়) — **মাপা: ১১ ঘ ৩৭ মি পুরোনো `ringing` সারি `missed/ring_timeout` হয়েছে, লাইভ ringing 1→0**, গ্রুপের খোলা participant সারিও বন্ধ; (২) Node-তে সেই সূপের টাইমার (`--sweep-ms` ডিফল্ট ২মি; চালু হওয়ামাত্র একবার) + `/health`-এ `sweep_ok/sweep_fails/faults` + `uncaughtException`/`unhandledRejection` গার্ড (একটি অস্থায়ী DB/নেট হোঁচটে পুরো রিয়েলটাইম আর মরবে না); (৩) **সুপারভাইজর** `tool/realtime-loop.ps1` (node মরলে ৩ সে. পর আবার তোলে, ক্র্যাশ-লুপ হলে ৬০ সে. পর্যন্ত ব্যাকঅফ, আগের সাইকেলের লগ `.prev.log`-এ রাখে; থামাতে `tool/.realtime.stop`) — `restart-realtime.ps1` এখন এটিই detachedভাবে চালায়। **পাশাপাশি ধরা পড়া আরও দুটি:** `install-realtime-service.ps1`-এর `@()`-অ্যারে থেকে **১৭-লাইনের ভাঙা `realtime-service.cmd`** তৈরি হচ্ছিল → টাস্ক `Last Result 255` (রিবুট-প্রতিরোধীতা কাগজেই ছিল); এখন একক-স্ট্রিং + লাইন-গণনা যাচাই, এবং wrapper লুপকে ডাকে। আর সব `.bat/.ps1`-এর লাইন-এন্ডিং অডিট করে **`.gitattributes`** (`*.bat/*.cmd/*.ps1 eol=crlf`) যোগ — যেগুলো LF-only ছিল (enable-proxy-timeout, install-lan-ca, install-realtime-service, setup-single-project-server) সেগুলোও CRLF |
| **T-৪০ পেন্ডিং অ্যাডমিন-স্ক্রিপ্ট রান + টানেল/হার্টবিট মাপা (ফোনের সকেট-চার্ন ফিক্স)** | `install-realtime-service -Verify` (টাস্ক `Last Result 0`), `install-lan-ca.ps1 -Verify` (`TRUSTED`), `node tool/realtime-check.js` — **ws 23/23 (R১৬ ms=৯)**, **wss 22/23 (শুধু R১৬)**, `drop-legacy-group-tables.php --apply` (`MESH_LEGACY_DROPPED_OK`), `mesh-migrate --verify` + `group-call-check` + `realtime-sweep-check` সবুজ | (১) **টাস্ক-সার্ভিস প্রথমবার সফল**: পুরোনো ১৮-লাইন ভাঙা wrapper-এর জায়গায় ৫-লাইন ASCII + সুপারভাইজর-কল; `schtasks /Run` দ্বিতীয় সুপারভাইজর তুলছিল বলে `realtime-loop.ps1`-এ **সিঙ্গল-ইনস্ট্যান্স গার্ড** (মিউটেক্স + `:8090` লিসেনার দেখলে দ্বিতীয়টি সঙ্গে সঙ্গে বেরিয়ে যায়) — মাপা: সুপারভাইজর ১টি, node ১টি, টাস্ক রেজাল্ট ০। (২) **LAN CA ইতিমধ্যে ট্রাস্টেড** (`-Verify`: `TRUSTED on this PC`, থাম্বপ্রিন্ট 00D2F60A…, মেয়াদ ২০৩৬) → P৩b-র ব্লকার আর নেই। (৩) **`ProxyTimeout 20` প্রয়োগকৃত কিন্তু টানেলে অকার্যকর** (R-৯ দেখুন); এই রানে স্ক্রিপ্টের নিজের `httpd -t` মিথ্যা-নেগেটিভও ঠিক (stderr→NativeCommandError, rc=-1) এবং `Set-Content -Encoding UTF8`-র **BOM** এড়ানো। (৪) **নতুন ধরা বাগ ও ফিক্স:** `DROP … reason=` লগ চালু করতেই দেখা যায় **wss-টানেলে চলমান ফোনের সকেট ~১৫–২০ সে. পরপর `alive-timeout`-এ কাটছিল** (৪ মিনিটে ১৫ বার; একটি দেরি-পংই যথেষ্ট) → ফোন বারবার রি-কানেক্ট, সেই ফাঁকে রিং হারায়। এখন **দুই পরপর মিস** সহ্য (`--alive-miss`, ডিফল্ট ২; `/health`-এ `alive_miss:2`) → মাপা: ১৫০ সে.-এ **০ ড্রপ**, ফোন একই সেশনে; সোজা ws-এ মরা সকেট `ms=৯`-এই ধরা পড়ে। (৫) ডেড-স্কিমা `group_calls`+`group_call_participants` (০ সারি) `--apply`-তে মোছা, আগে DDL ব্যাকআপ `_db_backup/legacy-group-DDL-20261104-044151.sql`; `call_sessions` 27 অক্ষত |
| **T-৪১ অ্যাপ-স্তরের হার্টবিটের চুক্তি (গেট R২৪)** | `node tool/realtime-check.js` — **24 লাইন, `ALL_GATES_PASS`**, `R24 PASS … alive=true elapsed=48সে.` | **কেন:** ফোন/ব্রাউজার ব্যাকগ্রাউন্ডে চললে সার্ভারের ws-স্তরের PING-এর PONG ফেরত না-ও আসতে পারে; সার্ভার তখন সকেটকে `alive-timeout` ধরে নামায়, আর সেই রি-কানেকশন-ফাঁকে রিং হারায়। সমাধানের চুক্তি = **ইনবাউন্ড ফ্রেম নিজেই লাইভনেস**: Dart ক্লায়েন্ট এখন `ready`-এর পর প্রতি ২০ সে.-এ `{"type":"ping"}` পাঠায় (`ws_message_source.dart`-এর `_beat`), আর অ্যাডমিন-ব্রাউজার এটি **আগে থেকেই করত** (`admin/assets/rtc.js:131` `startPing()`, ১৫ সে.) — অর্থাৎ ব্রাউজার-পক্ষে নতুন কিছু বসানোর দরকার হয়নি, শুধু Dart-অর্ধ মিস ছিল। **গেটটি কী প্রমাণ করে:** `noWsPong`-এর মাধ্যমে গেট-ক্লায়েন্ট ws-PONG দেওয়া বন্ধ করে অ্যাপ-পিং পাঠাতে থাকে → ৪০ সে. পরেও প্রেজেন্সে টিকে থাকে (মাপা ৪৮ সে.)। **নেগেটিভ কন্ট্রোল (জরুরি, যাতে গেট ফাঁকা না হয়):** কঠিন নীতিতেও (`--ping-ms 5000 --alive-miss 1`, আলাদা ইনস্ট্যান্স :8099-এ) R২৪ পাস করে — মানে এই রো প্রটিউনিং নয়, **চুক্তি** ম্যাপে; ঢিলে-বাজেটের দরকার প্রমাণিত হয়েছে আলাদাভাবে: লগে `reason=alive-timeout` **১৫ বার / ৪ মিনিট** (ফোন জমে থাকলে কোনো ফ্রেমই আসে না — তখন বাঁচায় দীর্ঘ বাজেট ~৬০ সে. + P৫ ফোরগ্রাউন্ড-গার্ড)। **How to apply:** লাইভনেস-নীতি বদলালে R২৪ + `grep -c "reason=alive-timeout" tool/.realtime.log` দুটোই দেখুন; একটির একটিই প্রমাণ নয়। |
| **T-৪২ 📎 ফাইল-ভিউ ম্যাট্রিক্স + FileProvider-রুট গেট (ফাইল খোলা বাগ ধরা)** | `php tool/file-view-check.php` (**V0–V6, ২৫ লাইন**, `FILE_VIEW_GATES_PASS`) + `php tool/fileprovider-paths-check.php` (**F1–F6**, `FILEPROVIDER_PATHS_PASS`) + `php tool/file-check.php` (`FILE_GATES_PASS`, রিগ্রেশন-নিরপেক্ষ) | **নতুন বাগ (ফোনে-ই ভাবত): `android/app/src/main/res/xml/file_paths.xml`-এ `chat_files/` রুট ঘোষিত ছিল না** — `chat_provider._chatFilesDir()` ফাইল নামায় `Android/data/<pkg>/files/chat_files/<id>/<name>`-এ, আর সেটিই `GallerySaver.viewFile`-এ যায়; FileProvider সেই পাথ চিনতে না পেরে `IllegalArgumentException: Failed to find configured root that contains …` তুলত → Kotlin `VIEW_FAILED` → Dart `false` → UI "ফাইলটি খোলা যায়নি"। **ডাউনলোড/SHA/DB ঠিক থাকলেও ইমেজ/PDF/ডক/শীট কোনোটিই খুলত না** (+35-এ রুট-ন্যূনতম করার পর থেকে; ফাইল-ফিচার +62-এ এসেছে — অর্থাৎ প্রথম দিন থেকে ভাঙা)। ঠিক করা: external-files-path + files-path **দুইতেই** `chat_files/` (ডির-বাছাই `getExternalStorageDirectory() ?? documents`, তাই দুটোই দরকার)। **সার্ভার-পক্ষ (V-গেট) সবুজ:** আসল বাইটের ছয় ফরম্যাট (GD-জেনারেটেড PNG/JPEG, হাতে-গড়া বৈধ PDF xref-সহ, ZipArchive-গড়া DOCX/XLSX, UTF-8 TXT) init→chunk→commit→send→get পুরো পথ চলে; নামানো বাইট sha256-এ হুবহু মিলে; **docx/xlsx OOXML মাইমেই ফেরে** (Android-এর `ACTION_VIEW` mime-নির্ভর, ভুল হলে ভিউয়ার খোঁজা যেত না); Range ২০৬ + বাইরে গেলে ৪১৬; সদস্য-নয় ৪০৩; `uploads/` সরাসরি URL ৪০৩; স্পুফ (PNG→`application/pdf`) ৪১৫ `BAD_FORMAT`, `.exe` ৪১৫ `BLOCKED_EXT`, লেখার নামে `<?php` ৪১৫; শেষে সাময়িক DB+ডিস্ক ০, আসল হিসাব before=after। **দুটি নতুন তথ্য:** (ক) `text/*` ডাউনলোডে Apache `charset=UTF-8` যোগ করে → `text/plain;charset=UTF-8` (মাইম-তুলনা `;`-এর আগে করতে হয়), (খ) ৯৮-বাইট ফিক্সচারে `bytes=0-99` পুরো ফাইলকেই ঢেকে দেয় → সার্ভার ২০০ দেয় (২০৬ নয়), তাইঅর্ধ-ফাইল Range চায়। **গেট নিজেই ভেঙে দেখানো:** F6 `--selftest` (chat_files আঁটালে F3 ফেল) + V-গেট প্রথম তিন দফা ফেল করেছিল (commit-র `state` `attachment.state`-এ, charset, ছোট-Range) — ফাঁকা-পাস নয়। **ফোন-দিক এখনো অ-দেখা:** Fix শুধু বিল্ডে (+73) যাবে, +72-এ আছে ভাঙা রুট-ঘোষণা — `build_release_apk.bat` একবার |
| **T-৪৩ অ্যাডমিন «যোগাযোগ কেন্দ্র» — লাইভ JSON API + শেয়ার্ড ডিজাইন লেয়ার (কল+চ্যাট ডায়নামিক)** | `php tool/admin-inbox-check.php` (**A1–A22**, `ALL_GATES_PASS`) + `php tool/browser-call-check.php` (**B1–B16**, `BROWSER_CALL_GATES_PASS`) + `php tool/call-check.php` (`ALL_GATES_PASS`, call_sessions 37→37) | **চাওয়া:** অ্যাডমিনের কল+চ্যাট প্যানেল যাতে নিজে থেকে হালনাগাদ হয়, দেখতে সুন্দর হয়, আরও উন্নত কিন্তু ব্যবহারে সহজ হয়। **বানানো:** `admin/comm_ajax.php` = অ্যাডমিন-সেশন-গার্ডেড **শুধু-পড়া** JSON (`overview`/`people`/`calls`/`conversations`/`thread`); `assets/comm.css` = দুই পাতার শেয়ার্ড কম্পোনেন্ট (স্ট্যাটাস পিল, প্রেজেন্স-ডট পালস, কল-হিরো ফেজ-অনুযায়ী রিং, কোয়ালিটি-মিটার, টোস্ট, স্কেলিটন, `prefers-reduced-motion`); `assets/comm_live.js` (কল-পাতা) ও `assets/messages_admin.js` (বার্তা-পাতা) = রিফ্রেশ-ছন্দ (রিয়েলটাইম ১৫স / প্রেজেন্স ৬স / কল ১০স / থ্রেড ৫স), `after=<seq>` ডেল্টা-পল, ফিল্টার-চিপ, কি-বোর্ড শর্টকাট (Enter = কল, Esc = কাটা)। **N-১৩ অক্ষুণ্ণ:** ১-to-১ থ্রেডে API-তেও `NULL AS body` → `privacy=metadata_only`; **নেগেটিভ কন্ট্রোল (মাপা):** সেশন ছাড়া `comm_ajax.php?action=thread` → **401**, `chat_files.php?format=json` → **302** (কোনো ডেটা ফেরত নেই), অজানা অ্যাকশন → **404**। **অন্যান্য উন্নতি:** ব্লকিং `alert()`-এর বদলে স্বয়ং-মিলিয়ে-যাওয়া টোস্ট; থ্রেডের ভেতরেই খোঁজ; `?fragment=list`; CSV এক্সপোর্টে ফর্মুলা-ইনজেকশন গার্ড; `chat_files.php`-এ কোটা-বার, স্টেট/ধরন/প্রেরক ফিল্টার, পেজিনেশন ও «ডিস্কে নেই»→`failed`। **ফাঁকা-পাস নয় — গেট নিজে ভেঙে দেখানো:** প্রথম দৌড়ে A8/A10/A11 ফেল করেছিল, কারণ সাইডবারে দেখা **গ্রুপের** এস্কেপ-করা লেখাকে ১-to-১ লিক ধরা হচ্ছিল এবং খোঁজের পাতায় নিজের-টাইপ-করা টেক্সট মিলছিল; A8-কে direct-পে-লোডের (`alert(1)`) উপর ও A11-কে `id="convList"…msg-listfoot` ফলাফল-অংশে সীমাবদ্ধ করে সমাধান। তেমনি `bangla-text-check` ফল-পজিটিভ দিচ্ছিল `read-only`/`metadata_only`-র মতো বৈধ কোড-নামে — আর্টিফ্যাক্ট নিয়মে বাম-পাশের lookbehind যোগ করা হয়েছে। **দুই কপির সতর্কতা (How to apply):** Apache **রুটের `admin/`** সার্ভ করে (গিটে untracked), ট্র্যাকড সোর্স `server/admin/` — সম্পাদনা দুইদিকেই মেলানো যায়, শেষে `diff -rq server/admin admin` দেখতে হয়; বাকি যা থাকে সেটি ব্যবহারকারীর নিজের drift (`_guard.php`, `_layout.php`, `attendance.php`, `student.php`, `style.css`)। **অ-যাচাই:** ক্রোম↔ফোনের আসল অডিও (ফোন, মাইক-পারমিশন ও লগইন দরকার)। |
| **T-৪৪ শিক্ষক-তালিকা প্যানেল — লাইভ ফিল্টার/ফ্র্যাগমেন্ট + নতুন গেট TP1–TP8** | `php tool/teachers-panel-check.php` (**TP1–TP8**, `TEACHERS_PANEL_GATES_PASS`, কোনো ডেটা-লেখা নেই) | সমান্তরাল সেশনের অকমিট কাজ (১৩:৩১–১৩:৩৪) যাচাই করে কমিট `2090590`: `?fragment=rows` (রিলোড-বিহীন তালিকা + `<!--META:``), `?fragment=phones` (শুধু নম্বর), CSV/Excel এক্সপোর্ট, ডেটা-মান চিপ। **মাপা:** শিক্ষক ২০৯ = CSV-র সারি = META-র `total`; ফোন-তালিকা ২০৬ লাইন, সব `^\d{6,15}$`; `q=' OR 1=1-- ` → total **০** (পরামিতি বাউন্ডেড, ছাঁকনি শিথিল হয় না), `class=<img onerror>` রিফ্লেক্ট হয় না; TP2/TP3 — শিক্ষক ও সেশন-বিহীন কোনো শিক্ষকের নাম পায় না। **নেগেটিভ কন্ট্রোল TP4b:** একই পাতার ফুল রেসপন্সে `<html` আছে, ফ্র্যাগমেন্টে নেই → `full_shell=false` দাবিটি ফাঁকা নয়। |
| **T-৪৫ R-৯-এর তৃতীয় অর্ধ: রিং-এর আগে লাইভনেস প্রোব (গেট R২৫/R২৫b)** | `node tool/realtime-check.js` — **26 লাইন `ALL_GATES_PASS`**, `R25 PASS … ms=1215`, `R25b PASS probe_ring=true probe_ms=1200`; সার্ভার-লগ `DROP … reason=pre-ring-dead` | **সমস্যা (মাপা দুবার):** ঢিলে লাইভনেস-বাজেট (T-৪১: `--ping-ms 15000 --alive-miss 4` ≈ ৬০ সে.) Doze-চার্ন থামায়, কিন্তু সেই ফাঁকে **মরা সকেটে রিং ফেললে** প্রেরক কেবল ৬ সে. পর `signal:unconfirmed` পায় (R২২) — ব্যবহারকারীর "কল দিলে ওপাশে কিছুই হয় না" অভিযোগের একই লক্ষণ, আর `ProxyTimeout` টানেলে অকার্যকর (T-৪০)। **প্রতিকার (চার্ন-নীতি শক্ত করা নয়):** শুধু `event:'ring'`-এর আগে প্রতি-গন্তব্যে একটি বাউন্ডেড PING→PONG প্রোব (`--probe-ms 1200`, বন্ধ করা যায় `--probe-ring 0`); সাড়া না-মিললে সকেট `pre-ring-dead`-এ নামে, রিং সেখানে ফেলা হয় না, প্রেরক সঙ্গে সঙ্গে `signal:undelivered` পায়। **মাপা:** অ-দেখানো গেটেও পূর্বের সব রো (R১৫/অফলাইন, R২১/অ্যাক, R২২/নজর, R২৩/মেশ, R২৪/Doze-হার্টবিট, R১৬ ms=৩) সবুজ — অর্থাৎ প্রোব চার্ন ফিরিয়ে আনে না; ডার্ট-হ্যান্ডলারে `st.lastInbound` + PONG-ওয়েটার ড্রেইন যোগ (ইনবাউন্ড ফ্রেম = লাইভনেস, R২৪-এর চুক্তির সঙ্গে মিল)। **নেগেটিভ কন্ট্রোল:** `--probe-ring 0`-এর দ্বিতীয় ইনস্ট্যান্সে (:8099) R২৫ **ফেল** করে (undelivered আসে না, শুধু ৬সে.-এর `unconfirmed`) — গেট ফাঁকা-পাস নয়। **অ-যাচাই:** আসল ফোনের wss-টানেলে প্রোবের সময় (ফোন-নিজস Doze আচরণ)। |
| **T-৪৬ +73 প্রমোশন — বিল্ড-স্তরে FileProvider প্রমাণ (গেট P0–P4)** | `php tool/apk-fileprovider-check.php` (**P0–P4**, `APK_FILEPROVIDER_GATES_PASS`) + `--selftest` (`SELFTEST_PROVES_GATE_BITTIES`) + `apk-abi-check` **B1–B16** সবুজ build=73 | **কেন নতুন গেট:** `file_paths.xml`-এর সোর্স-চেক (T-৪২/`fileprovider-paths-check`) **বিল্ড** দেখে না — রিলিজ বিল্ডে AGP রিসোর্স শ্রিংক করে `res/xml/file_paths.xml`-এর নাম বদলে `res/8K.xml` করে দেয়, ফলে "সোর্সে ফিক্স আছে, ফোনে নেই" (+72) ধরা পড়েনি। গেট আসল APK-র ZipArchive এন্ট্রি দেখে (`chat_files` count=3, external+internal দুই রুট, একই এন্ট্রিতে পুরোনো `Export` রুট, mtime-নিরপেক্ষ), Manifest-এর authority **UTF-16 স্ট্রিং-পুল** থেকে খুঁজে বের করে (আগে `strpos`-এ ৪টি P4 লাল ছিল — গেটের নিজের ভুল, ঠিক করা)। `aapt dump xmltree … res/8K.xml`- ম্যানুয়াল প্রমাণ: `external_chat_files`/`internal_chat_files` = `chat_files/`। **নেগেটিভ কন্ট্রোল:** `--selftest`-এর chat_files-বিহীন ফিক্সচার S1-এ ফেল করে। **OTA:** `2.1.2+73`, provenance trial_days=0, `version.php` live: build_number=73 + নতুন রিলিজ-নোট। **বাকি:** ফোনে 📎 খোলা দেখা (চেকলিস্ট `CHECKLIST-PHONE-ADMIN.md`)। |
| **T-৪৭ অ্যাডমিন প্যানেলের লাইভ কল ভাঙার আসল কারণ: আপগ্রেড-মুহূর্তের টোকেন-ড্রপ (গেট R২৬/R২৭)** | `node tool/realtime-check.js` — **29 লাইন `ALL_GATES_PASS`**: `R26 PASS … ms=50 convs=1`, `R27 PASS … AUTH_TIMEOUT closed=true ms=1002`, সঙ্গে R২৫ (প্রোব, ms=1202) ও R২৪ (Doze-হার্টবিট) সবুজ | **ব্যবহারকারীর পর্যবেক্ষণ:** netstat-এ `192.168.119:8090 ↔ 192.168.100.221 ESTABLISHED` অথচ প্যানেল নীরব; অনুমান করা হয় "মোবাইল কানেক্ট করেছে কিন্তু auth হয়নি"। **মাপা সত্যি ভিন্ন:** `/health`-এ `users=1` মানেই একজন **প্রমাণিত** ইউজার — লগে `AUTH_OK 4bdd61fc convs=5` (শিক্ষক murshed, `app=2.1.2`, `last_seen_at` এর বয়স ১ সে.), অর্থাৎ ফোনের `Authorization: Bearer` পথ চলছে। **যে সকেটটি আসলে মরছিল:** অ্যাডমিন **ব্রাউজার** — লগে প্রতি ~৪ সে. `DROP (unauth) reason=no-token` জোড়া (`no-token` + `close`), কারণ Node আপগ্রেড-মুহূর্তে টোকেন না-পেলেই সকেট ফেলত, অথচ ব্রাউজার `new WebSocket()`-এ হেডার **পাঠাতে পারেই না**; `rtc.js:99` প্রথম বার্তায় `{type:'auth', token}` পাঠায় (সার্ভার সেই ইন-ব্যান্ড পথ `AUTH_OK_MSG`-সহ সমর্থন করত, কিন্তু বার্তা পৌঁছানোর আগেই সকেট মরে যেত)। **ফিক্স (`server.js`):** টোকেন-বিহীন আপগ্রেডে ড্রপের বদলে `WAIT_AUTH` + বিদ্যমান `AUTH_MS` (৫ সে.) ডেডলাইনের ভেতরে ইন-ব্যান্ড auth; না-এলে `auth-timeout` (লগে মাপা: `WAIT_AUTH ms=5000` → ৫.০ সে. পর `DROP (unauth) reason=auth-timeout`) — সুতরাং অননুমোদিত সকেট টিকে থাকে না, আর প্যানেল ৪-সেকেন্ড রি-কানেক্ট লুপ থেকে বের হয়। **গেটের নিজের ভুলও ধরা পড়েছে (ফাঁকা-পাস নয়):** R২৭ প্রথমে `closed=false` দেখিয়েছিল কারণ `api.closed` শুধু WS close-ফ্রেমে বসে, আর `dropSocket()` তো `socket.destroy()` (লাইন ৫৬১) — TCP `close`/`end` শোনাই লাগত (R১৮-এর প্যাটার্ন); ঠিক করার পর ১০০২ মি.সে.-এ পাস। **নেগেটিভ কন্ট্রোল:** ফিক্সের আগে একই গেট `NO_TOKEN`-এ ফেল করত (মাপা: ০৯:১৪–০৯:১৫-এর লগ-ঝড়), আর `--probe-ring 0`-এ R২৫ ফেল (:8099)। **টোকেন-URL ফলব্যাক প্রসঙ্গে মাপা:** `Jamiatussunnah_apps-access.log`-এ `token=` হিট **০** (এখনো লিক দেখেনি), PC-র মূল ১৫.২ GB `access.log`-এ ৩৮৩০টি `token=` লাইন আছে কিন্তু আমাদের টোকেন-প্রিফিক্স (`TESTCHAT`) মেলেনি — তাই সেটি এই পরিবর্তনের দোষ বলা যায় না; তবু **প্রস্তাব:** ফোনের পথ হেডার-ভিত্তিকই থাক, ব্রাউজারের জন্য ইন-ব্যান্ড auth-ই যথেষ্ট, কোয়েরি-প্যারাম ফলব্যাক বাদ দিলে লগ-লিকের আশঙ্কাটাই যায়। **অ-যাচাই:** ব্রাউজারে চোখে-দেখা কল-সিগন্যাল (ট্যাব খুলে দেখা) ও ফোনের সঙ্গে আসল অডিও। |
| **T-৪৮ বার্তা-কন্ট্রোল — সংশোধন · রি-কল · নিজের-ফোনে লুকানো · উত্তর/কপি/ফরোয়ার্ড (গেট ME1–ME14, A23–A25, R২৮/R২৮b)** | `php tool/message-controls-migrate.php --verify` (`MESSAGE_CONTROLS_SCHEMA_OK`) + `php tool/message-controls-check.php` (**ME1–ME14**, `MESSAGE_CONTROLS_GATES_PASS`) + `admin-inbox-check` **A1–A25** + `node tool/realtime-check.js` (R২৮/R২৮b) + `flutter analyze` 0 · `flutter test` (নতুন ৬টিসহ) | **চাওয়া:** "কল+ম্যাসেস কন্ট্রোল সিস্টেম — এডিট, ডিলেট, ক্যানসেল ইত্যাদি আছে?" মাপা অবস্থা: **কলে প্রায় সব ছিল** (decline/hangup/cancel "ডাক বাতিল"/leave/busy/অটো-মিসড), **বার্তায় কিছুই ছিল না** — `edited_at`/`deleted_at`/`reply_to_seq` কলাম ও বহন প্রস্তুত ছিল, কিন্তু কোনো এন্ডপয়েন্ট সেগুলো লিখত না (`UPDATE messages` গ্রেপে ০ ফল), আর `clearAll()`-এর কলারও ছিল না। **বানানো:** `messages_edit.php` (নিজের+জানালা ৩০০সে.+শুধু text), `messages_delete.php` (`everyone` = রি-কল ১২০সে.; `mine` = **প্রতি-বার্তা হাইড**), নতুন টেবিল `message_events` (নোটিফিকেশন-আউটবক্স) + `message_hides`; পুলে `edited` ফ্ল্যাগ + **লক্ষ্য-পুনরানয়ন** `?conversation_id=&seqs=` (ইন-প্লেস UPDATE-তে seq বাড়ে না, তাই কার্সর-পুল সেগুলো আনত না); `conversations_list.php` প্রিভিউতেও হাইড বাদ। রিয়েলটাইমে `message:edited`/`message:deleted` (conv+seq বাদে কিছুই না — N-৪ অটুট, মাপা `content_leak=false`)। **অ্যাপ:** SQLite **v24→v25** (`edited`, `hidden_at`; কেবল ADD COLUMN — রক্ষক-টেস্টের পিন 24→25 সহ), লং-প্রেস শিট (কপি · উত্তর · এগিয়ে দিন · সংশোধন · সবার-থেকে ফিরিয়ে নিন · শুধু এই ফোনে লুকান · কিউ-বাতিল), বাবলে ✏️ "সংশোধিত"। **গেটের ধরা ত্রুটি (ফাঁকা-পাস নয়):** `chat_log_message_event()`-এ `bind_param('siss', …)` → **৫ ভেরিয়েবলে ৪ টাইপ** → সতর্কতা + `execute()` ব্যর্থ → আউটবক্সে ০ সারি (ME12 লাল); ঠিক করার পর ৩/৩। আরও: `?seqs=` নন-সদস্যে খালি (ME13), অন্যের বার্তা 403 (ME3/ME9), জানালা-পারে 400 (ME5/ME10), মোছার পর এডিট 400 (ME6), `mode=mine`-এ **আগের/পরের বার্তা টিকে থাকে** (ME11 — প্রথম খসরার `visible_from_seq`-এগানো পুরো ইতিহাস লুকিয়ে দিত, তাই প্রতি-সারি হাইড টেবিলে যাওয়া), N-১৩ এডিটের পরও অক্ষুণ্ণ (A25)। **নেগেটিভ কন্ট্রোল:** `saveMessages`-এর hidden-সংরক্ষণ বাদ দিলে নতুন টেস্টই ফেলে (`Expected: ['a'] Actual: ['a','b']`) — মাপা, তারপর রিস্টোর। **ফোন-যাচাই বাকি:** +74 বিল্ডে ওঠার আগে UI-তে কিছুই দেখা যাবে না (সার্ভার/প্যানেল এখনই চলছে)। |
| **T-৪৯ কল-কন্ট্রোল — অ্যাডমিন «জোর করে শেষ» + টেইল-কার্সরের লুকানো খরচ (গেট B17/B18, R২৮b)** | `php tool/browser-call-check.php` (**B1–B18**, `BROWSER_CALL_GATES_PASS`) + `node tool/realtime-check.js` (`R28b PASS নোটিশ=0`) | **B17:** `call_force_end()` (`_call_lib.php`-এ একটাই বাস্তবায়ন — পাতা/গেট/ভবিষ্যৎ API) → `active→ended`/`ringing→canceled` + `end_reason='admin_end'` + participants `left` (`left_at` কলাম, `ended_at` নয় — এতেই প্রথম দৌড়ে গেট লাল ছিল: `Unknown column`) + `call_events` অডিট + প্রতি-অংশগ্রহণকারীর জন্য `call_signals` সারি (আবেদনকারী বাদ) → **B18:** `realtime_tail.php` সেটি `signals[]`-তে দেয়, Node `type:'signal', event:'hangup'` ছাড়ে → ফোনের স্ক্রিন সঙ্গে সঙ্গে ভাঙে (ডেটা-রেকর্ডই একমাত্র ফল নয়)। প্যানেলে 🛑 বোতাম (`csrf_verify()` + `csrf_field()`, confirm ডায়ালগ)। **দ্বিতীয় আবিষ্কার (আগে থেকেই চলছিল, এই রাউন্ডে মাপা):** Node টেইল পাঠাত `since_id=`, PHP পড়ত `since_seq=` → **কার্সর কখনো প্রয়োগ হতো না** → প্রতি ৪০০ মি.সে.-এ প্রথম ২০০টি ইভেন্ট রিপ্লে, অর্থাৎ প্রতিটি ফোন/ট্যাব অনবরত অপ্রয়োজনীয় `message:new` ও পুল করছিল। মাপা: `since_id=999999` → 200 ইভেন্ট বনাম `since_seq=999999` → `[]`। ঠিক: PHP দুই নামই স্বীকার করে + Node ঠিক নাম পাঠায়; নতুন গেট **R২৮b** (নীরব ৩ সে.-এ ০ নোটিশ) যাতে ফিরে না আসে। **How to apply:** কার্সর-ভিত্তিক টানেল যোগ করলে সবসময় **দুই প্রান্তের প্যারাম-নাম মেলালে** `curl`-এ প্রমাণ করুন (200+খালি অ্যারে), শুধু "নোটিশ আসছে" দেখলে রিপ্লে ধরা পড়ে না। |
| **T-৫০ গেট-চেইন + লেখার গেট দৃঢ়করণ (এক-রানে ৮ → **১৪ স্যুট**, ৩৪টি লিপি-স্লিপ)** — ০৫/Nov ১৭:৩০-এ ws-origin · realtime-sweep · file-check · teachers-panel · group-call · registration যুক্ত, সবার মাপা-সবুজ এক কমান্ডে | `bash tool/gate-chain.sh` → **GATE_CHAIN_ALL_GREEN** (bangla-text · realtime R0–R28b · browser-call B1–B18 · message-controls ME1–ME14 · admin-inbox A1–A25 · call-check K0–K17 · chat-smoke · শেষে `test_users_বাকি = 0`) | **কেন চেইন-স্ক্রিপ্ট:** গেটগুলো আলাদাভাবে সবুজ হলেও চলেনি — প্রতিটি স্যুট শেষে নিজের টেস্ট-ইউজার মোছে (CASCADE), তাই `chat-smoke`-এর আগে ইউজার **আবার** বানাতে হয়; আর `--dump-tokens` বাদ পড়লে `tool/.chat-tokens.json`-এ **পূর্ব-রানের মরা টোকেন** থাকে → `realtime-check` শুধু `CHECK_ERROR timeout ready` দিত, কারণ কোথায় ভাঙছে তা অদৃশ্য। **স্থায়ী প্রতিকার:** নতুন গেট **R0** (WS-এর আগে REST 200 না-মিললে স্পষ্ট নির্দেশনাসহ ফেল; নেগেটিভ কন্ট্রোল মাপা: পুরোনো টোকেনে `R0 FAIL … HTTP 401 — পুরোনো টোকেন: … --dump-tokens`) + `mkusers()` তিন কমান্ডই একসাথে। **ME গেটের নিজের ভুল (মিথ্যা-লাল):** ME12/ME14 `message_events`-এর **গ্লোবাল** গণনা ধরেছিল `$evtLeft === 0` — একই DB-তে realtime-check/admin-inbox নিজের ৩–৪টি সারি রেখে গেলে সেটি সবুজ হতেই পারত না (মাপা: `events_বাকি=2`); এখন দাবি **শুধু এই রানের কথোপকথনের সারি ০**, টেইল-কার্সরও এই রানের `MIN(message_events.id)-1` থেকে ( `since_evt=0` হলে পুরোনো ২০০টি আসত, আমাদের ৩টি জানালার বাইরে যেত)। **লেখার গেটের তিনটি ফাঁক (একই রাউন্ডে বন্ধ):** (ক) ডিফল্ট মোড `git diff --name-only HEAD` চলাত — **নতুন (untracked) ফাইল দেখাত না**, তাই `messages_edit.php`/`message-controls-check.php`-এ ঢাকা দেৱনাগরী অক্ষর গেট এড়িয়ে গিয়েছিল; এখন `git status --porcelain`-এর `??` লাইনও স্ক্যান হয়। (খ) সেই কমান্ডে `2>/dev/null` লেখা ছিল — Windows-এ `shell_exec` cmd.exe চালায়, তাই সেটি **খালি আউটপুট + `The system cannot find the path specified`** দিত, অর্থাৎ গেট চুপচাপ CLEAN দেখাত (আগের পাঠ: গেট কিছু না-পড়লে পাস নয়)। (গ) MISHLAT নিয়ম হাইফেন-যুক্ত মিশ্রণ দেখত না; `[-_]?` যোগ করা হয়, **বাঁ-পাশে বাংলা সংখ্যা বাদ** (না-হলে `P৮-P১১`-এর মতো ফেজ-রেঞ্জ ১০টি ফল-পজিটিভ; মাপা: ৩১০ ট্র্যাকড ফাইলে অতিরিক্ত ফল ০), আর `lib/utils/translit/`-এ দেৱনাগরী ইচ্ছাকৃত ডোমেইন-উদাহরণ বলে LIPPI ছাড়পত্র। **ফল:** দেৱনাগরী/চক্রপাণি/CJK/সিরিলিক/আর্মেনীয়/কোরীয় অক্ষরের **৩৪টি স্লিপ** ঠিকানা (কমেন্ট+ডক: দেৱনাগরী-বানানে "cursor" শব্দটি, চক্রপাণি-জোড়া"নিজের ছাড়া"-র জায়গায়, সিউরিলিক-বানান "বান্ডল" ও কোরীয়-বানান "চেইন"), আরওটাইপিং-গড় বানান (grep/মাপা/ঠিক করার শব্দে ইংরেজি অক্ষর ও বানান-ভুল)। **নতুন জ্ঞাত-সীমা (কমিটে লেখা):** প্যানেলের আরও টাইপিং-গড় বানান (`গrep-এ`, `Mাপা`, `ঠিকার পর`)। **নতুন জ্ঞাত-সীমা (কমিটে লেখা):** প্যানেলের লাইভ লেয়ার শুধু **নতুন seq** যোগ করে (`after=<seq>` ডেল্টা) — ইন-প্লেস এডিট/রি-কল খোলা থ্রেডে বসে না (রিলোডে বসে); সেটি A23–A25 প্রমাণের আওতায় নয়, ফলে ট্যাগ **দেখানোর** নীতিই শুধু মাপা। **ডেপ্লয়-ড্রিফট (এই রাউন্ডে মাপা, আমার নয়):** সার্ভড কপি আর ট্র্যাকড সোর্স ৮ ফাইলে অমিল — `api/call_create.php` (সার্ভড-ই-নতুন: force-cancel যোগ হয়েছে, ট্র্যাকড সোর্সে নেই), `admin/users.php` (সার্ভড ৬৬ KB বনাম সোর্স ২০ KB), `admin/assets/rtc.js` (৩৫ KB বনাম ২৯ KB), `admin/call_clean.php` (সার্ভড-মাত্র), `server/admin/registrations.php` (সোর্স-মাত্র → লাইভে ৪০৪) — **`server/`→`admin|api` অন্ধবিশ্বাসে মিরর করলে এই কাজগুলো মুছে যাবে**, তাই মিররের আগে প্রতিবার `diff -rq`। |
| **T-৫১ সিঙ্ক-ডায়াগনস্টিক: এক কারণ = এক সমস্যা (কমিট 896b0e1) + বিল্ড-নম্বর বনাম কোড-সময়** | `flutter test test/sync_diagnostics_test.dart` → **২৮ পাস** (নতুন ৫টি কেসসহ) · `flutter analyze` ০ · `flutter test` **৪৭৮ পাস / ২ স্কিপ / ০ ফেল** · `php tool/bangla-text-check.php` পরিবর্তিত ৪ ফাইলে CLEAN | **লক্ষণ (ফোনের স্ক্রিনশট ২০২৬-১১-০৪ রাত):** '২ টি সমস্যা' — 'সার্ভারে পৌঁছানো: সার্ভার-কম্পিউটার বন্ধ, বা IP বদলে গেছে' + 'সার্ভারের উত্তর: সার্ভার সাড়া দিচ্ছে না'। **মাপা প্রমাণ যে সার্ভার দোষী নয়:** অ্যাক্সেস-লগে ফোন ২১:৪০:৪৯-এ `ping.php` 200 পেয়েছে (স্ক্রিনশটের ১১ মিনিট আগে), Apache PID 20920 ১০:১৪ থেকে অবিচল, `0.0.0.0:80/443` LISTENING, রুল `XAMPP Apache HTTP 80` = Allow/Private (সক্রিয় প্রোফাইল Private), `ping.php` LAN IP-তে **২৩ মি.সে.**, PC→ফোন ARP+ICMP ১ মি.সে.; তারপর ২১:৪০:৪৯-এর পর ফোন থেকে **একটিও রিকোয়েস্ট আসেনি** → ব্যর্থতা ফোন↔LAN পথের (স্ট্যাটাস বারে ৪G+ওয়াইফাই দুটোই)। **কারণ (কোডে):** TCP প্রোব ও HTTP ping দুটোই `DiagId.serverPing` — এক কারণ দুবার গণনা, আর 'IP বদলে গেছে' বার্তা সর্বদা-প্রযোজ্য নয়। **ঠিক:** নতুন `DiagId.serverHttp` + চার-অবস্থা ম্যাপ (TCP✗ HTTP✓ = পাস, কারণ ফায়ারওয়াল পোর্ট-প্রোব আটকাতে পারে; TCP✓ HTTP✗ = 'Apache/PHP সাড়া দিচ্ছে না — XAMPP দেখুন'; TCP✗ HTTP✗ = একটাই সমস্যা) + `onMobileData()` (`rmnet*`/`ccmni*`/`pdp*`/`mobile*`/`wwan*`/`gbr*`) — মোবাইল ডেটা চালু থাকলে বার্তা সেই কারণটিই বলে ও বোতাম দেয় না। **নেগেটিভ কন্ট্রোল:** শর্ত পুরোনো আকারে ফেরালে নতুন 'একটাই সমস্যা' টেস্ট ফেলে (লাইন ২৪৮), তারপর রিস্টোর — গেট ফাঁকা-পাস নয়। **দ্বিতীয় শিক্ষা (বিল্ড-নম্বর প্রতারণা):** OTA-তে `build_number` বেশি হলেই ফিচার ফোনে গেছে বলা যায় না — **+74 (বিল্ড ১৫:২৩) আমার Dart কাজের (২০:০৫–২০:৫৭) আগের বিল্ড**, তাই তাতে বার্তা-কন্ট্রোল নেই (মার্কার ০); **+75 (০৯:২৪)**-এ আছে (`hidden_at`=৭, 'সংশোধন করুন'/'সবার কাছ থেকে ফিরিয়ে নিন'/'পাঠানো বাতিল করুন'/'মোবাইল ডেটাও চালু'/'serverHttp' UTF-16/UTF-8 মার্কারে মাপা)। **মার্কার খোঁজার নিয়ম:** ASCII লিটারেল UTF-8-এ, **বাংলা UI-স্ট্রিং UTF-16LE-তে** থাকে — `grep -a` দিয়ে ০ এলে সেটি অনুপস্থিতির প্রমাণ নয়; আর মার্কার হিসেবে কমেন্টের লেখা নয়, আসল `Text('…')` লিটারেল নিতে হয়। **প্রমাণ-ক্রম:** `.apk_provenance.json`-এর `built_at` + ফাইলের mtime + মার্কার-গণনা, `version.php`-এর নম্বর নয়।
| **T-৫২ কলে ভুল-প্রতিপক্ষ: `chat_members()`-তে `is_me` যোগ (গেট K18–K20) — সার্ভার-মূল + অ্যাপ-ডিফেন্স (+77)** | `php tool/call-check.php` (**K0–K20**) → ALL_GATES_PASS · `bash tool/gate-chain.sh` → GATE_CHAIN_ALL_GREEN · `flutter analyze` ০ · `flutter test` **৪৯৪ পাস / ২ স্কিপ / ০ ফেল** · OTA +77: `aapt versionCode='2077'`, sha256 `6de69454…` চার কপিতে মিল, `APK_CERT_SAME_KEY=yes`, `apk-abi-check` B1–B16 | **লক্ষণ (ফোন, মেপা):** ০৪/Nov ২০ বার + ০৫/Nov ২ বার `call_create.php` 403 (IP 192.168.100.221), অথচ সেই সময়ে `messages_send.php`-এ ফোনের 403 **০** — অর্থাৎ নেটওয়ার্ক নয়, প্রতিপক্ষ-নির্বাচন। **কারণ:** `chat_members()` আউটপুটে `is_me` ফিল্ড ছিল না (`_chat_lib.php`: id/name/role/m_role), অথচ Dart পড়ে `isMe: m['is_me'] == true` এবং `call_screen.dart` বাছত `peers.firstWhere((p) => !p.isMe)` → ক্রমের প্রথম সারি (=owner, প্রায়ই নিজেই) প্রতিপক্ষ ধরা → `call_create.php` 403 `NOT_IN_CONV`। intermittency: `conversations_list.php:79` `is_me` দিত, `conversations_open.php`/`group_create.php` দিত না। **ডেটা-প্রমাণ:** ২৪টি (direct conv × সদস্য) জোড়ার ১২টিতে প্রথম-সারি-অনুমান ভুল, এবং ১২টিতেই ভুল-বেছা = কলকারী নিজে। **ঠিক:** `chat_members($convId, ?string $meId)` → `is_me => ($r['id'] === $meId)`, চার এন্ডপয়েন্টে পাস (**APK-মুক্ত**, পুরোনো ফোনেও চলবে) + অ্যাপে `calleeFor(meId)` (+77) + দুটি বার্তার বানান/স্পষ্টতা। **নেগেটিভ কন্ট্রোল (লাল→সবুজ):** আগে K18 `is_me_সত্য=0`, **K20 `picked=3415f0cd (আমি=3415f0cd) HTTP 403 NOT_IN_CONV`**; পরে K18 `[06dc:true, c45f:false]`, K20 `picked=c45fd3a1 ≠ আমি, HTTP 200`। অ্যাপ-টেস্টও ভেঙে দেখানো (`meId`-চেক বাদে ২টি ফেল)। **সাইজ-সতর্কতা:** +77-এর arm64 APK/`libapp.so` সাইজে +76-এর হুবহু সমান — প্রমাণ শুধু sha256+versionCode+মার্কার (০→১)। |
| **T-৫৩ প্যানেলের লাইভ থ্রেডে ইন-প্লেস বদল (গেট A26–A29) + বাবলে উদ্ধৃতি-লাইন (#৭২) + প্যানেল-টেবিল অডিট** | `php tool/admin-inbox-check.php` (**A1–A29**) → ALL_GATES_PASS · `flutter test test/reply_quote_test.dart` ৬ পাস · `flutter analyze` ০ · `flutter test` **৫০০ পাস / ২ স্কিপ / ০ ফেল** · `node --check messages_admin.js` · `php -l comm_ajax.php` | **#৭১ কারণ:** `thread` কেবল `seq > after` ফেরাত, এডিট/রি-কলে `seq` বাড়ে না → ট্যাগ/লেখা রিলোডেই বদলাত। **ঠিক:** `since_evt=<message_events.id>` → `max_evt` + `changes[]` (type + সারির চিহ্ন; লেখার স্ন্যাপশট **কেবল গ্রুপে** — direct-এ `body` কী-ই থাকে না, N-১৩ ডেল্টাতেও অক্ষুণ্ণ); প্রথম কলে `since_evt` না-থাকলে শুধু কার্সর সেট (`MAX(id)`), যাতে ২০০ পুরোনো সারি না-আসে; JS-এ `EVT` + `applyChanges()` (ট্যাগ, muted লেখা, `data-*` সংশোধন, পরে `applyFilter()`)। **লাল→সবুজ মাপা:** আগে A26 `changes=0 max_evt=0`, A29 `since_evt=false`; পরে A26 `changes=2 messages=0 max_evt=87`, A27 `changes=1 deleted=true` (সফট-সারি অক্ষত), A28 `changes=1 leak=false`। **#৭২:** `replyPreviewOf` (বিশুদ্ধ) + `_bySeq`/`_replyQuote` — উদ্ধৃতির চার অবস্থা (স্বাভাবিক / ফাইল / ঢাকা-বার্তা / না-পেলে seq-সহ বাক্য); DB/সার্ভার-পরিবর্তন নেই; ফোনে দেখাতে **+78** লাগবে। **নথি-অডিট (কমিট b09d47c):** প্যানেল-টেবিলের প্রতিটি উদ্ধৃত লেখা `grep`-মেপা — «কলিং…» কোডেই ছিল না (আসল «রিং হচ্ছে…»), জোর-শেষ বোতাম + কনফার্ম, `REFRESH` ১৫/৬/১০/৫ সে., messages ৮ সে., শিক্ষক-চিপের আসল লেখা। **গেটের-উপকারি সতর্কতা:** এমোজি-সার্চে `grep -rl` এই পিসিতে খালি ফেরায় (ফাইল-পড়া-ই শেষ সত্য)। **সীমা-নিয়ম (কমিট 88fe063):** `nurehera.com/` অন্য প্রোজেক্ট → `.gitignore`-এ `/nurehera.com/` + `tool/.msg-*.txt` (জাংশন অক্ষত, শুধু Git উপেক্ষা করে)। |
| **T-৫৪ পুল-কার্সর: প্রতি-কথোপকথনের `seq` বনাম গ্লোবাল `messages.id` (গেট C1–C6) — থ্রেডে বার্তা হারানো (#৮০, +79)** | `php tool/pull-cursor-check.php` (**C1–C6**) → `PULL_CURSOR_GATES_PASS` · `bash tool/gate-chain.sh` → `GATE_CHAIN_ALL_GREEN` (৮ স্যুট, প্রকৃত `CHAIN_EXIT=0`) · `flutter analyze` ০ issue · `flutter test` **৫০২ পাস / ১ স্কিপ / ০ ফেল** (`chat_dao_test` ৩০-এ নতুন id-কার্সর কেস) · OTA +79: `aapt versionCode='2079'` (arm64) / `1079` (v7a), sha256 `e8f4ace8…` চার জায়গায় মিল (`updates/latest` = `updates/-arm64` = বিল্ড-আউটপুট = LAN-ডাউনলোডের বাইট), `APK_CERT_SAME_KEY=yes` (`8591E443…`), B1–B16 সবুজ, লাইভ `version.php` = code 2079 + নতুন রিলিজ-নোট-লাইন (http ও `https://192.168.100.119` দুটোতেই) | **লক্ষণ (ফোন, ০৫/Nov ১৩:০৫ রিপোর্ট):** নোটিফিকেশন ও তালিকার প্রিভিউতে নতুন বার্তা আছে, থ্রেড খুললে নেই। **কারণ:** `messages_pull.php` `m.seq > since_seq` মেলাত, অথচ `seq` প্রতিটি কথোপকথনের নিজস্ব কাউন্টার — নতুন/ছোট-seq কথোপকথনের বার্তা পুরোনো কার্সরের নিচে থাকত, আর নোটিফিকেশন আউটবক্স আলাদা গ্লোবাল id-কার্সর চালাত, তাই সেখানে সেগুলো দেখা যেত। **ঠিক:** `after_id` = `messages.id`-এর গ্লোবাল মনোটোনিক কার্সর (পাঠালে জয়ী; না-পাঠালে আগের `since_seq` → **পুরোনো APK-তেও ভাঙে না**), রেসপন্সে `max_id`; অ্যাপে `chat_state.since_id` আলাদা সারি + `setCursorId()` শুধু এগোয়; পুরোনো ইনস্টলে সারি নেই → `cursorId()` ০, প্রথম পুলে (LIMIT 500) কার্সর বসে যায়, তাই স্কিমা-মাইগ্রেশন লাগে না। **লাল→সবুজ মাপা:** C2 `since_seq=4 → গ্রুপ-সারি ০` (বাগটি ডকুমেন্ট); C3 আগে `max_id=-1 rows=7 গ্রুপ=3` (কার্সর এগোত না) → পরে `max_id 1178→1181, rows=3 গ্রুপ=3`; C4 দ্বিতীয় পুল ০ সারি (আইডেমপোটেন্ট); C5 নন-সদস্যে লিক=`false` (N-9 `visible_from_seq`, N-13 অক্ষুণ্ণ); C6 targeted `seqs=`-এ `deleted:true` এখনও ফেরে। **সাইজ-সতর্কতা:** +79-এর arm64 `libapp.so` = ১০,৪৮৬,৬৬৪ বাইট — +76/+77/+78-এর হুবহু সমান, তাই প্রমাণ শুধু versionCode + sha256 + মার্কার: `after_id` ১, `since_id` ২, `max_id` ১, `cursorId`/`setCursorId` ১–১, নেগেটিভ কন্ট্রোল `zz_after_id_zz` ০, আর `ce52388^`-এর সোর্সে একই ফাইলে ০ → ৩। **গেট-ড্রপআউট (প্রকাশ্য):** প্রথম চেইন-রানে (১৪:০৫) `message-controls` লাল ছিল, কিন্তু `run()` কেবল শেষ টিকিট ছাপত — কোন ME গেট তা ধরা যায়নি; আলাদা এক রান + ক্রম নকল করে দুই রান + দ্বিতীয় পূর্ণ-চেইন সবুজ, সার্ভার-লগ ও `/health`-এ `tail_fails=0` → ME12-এর টেইল-রেস বলে সন্দেহ, **পুনরাবৃত্তি অপ্রমাণিত**। এখন লাল স্যুটের পুরো আউটপুট `tool/.gate-fail-<label>.log`-এ (Git-উপেক্ষিত) পড়ে, যাতে পরের লালে গেট-নম্বর মিলে। **OTA-লেখা:** `server/api/version.php`-র `release_notes`-এ প্রথম লাইন (`api/`-তে মিরর, `php -l` সবুজ)। |
| **T-৫৫ গ্রুপ-কলের অডিও: যোগ-দানের দৃশ্য কারণ + স্পিকার-ডিফল্ট (গেট B19) (#৮১, +80)** | `php tool/browser-call-check.php` (**B1–B19**) → `BROWSER_CALL_GATES_PASS` · `bash tool/gate-chain.sh` → `GATE_CHAIN_ALL_GREEN` (৮ স্যুট, `CHAIN_EXIT=0`) · `flutter analyze` ০ issue · `flutter test` **৫১০ পাস / ২ স্কিপ / ০ ফেল** (নতুন `group_call_join_test` ৮ + `group_call_screen_test` ৭-এ ১টি নতুন কেস) · `php -l` ×৩ + `node --check comm_live.js` · মিরর `diff -q` পরিষ্কার | **মাপা (ফিল্ড, ০৫/Nov ১৩:০৪–১৩:০৯):** `call_sessions` `5949c22f group audio` → `missed`, `dur=0s`, `reason=ring_timeout`, `connected_at=NULL`; Mushfik ও Ataur Rahman দুজনেই `invited`; ওই জানালায় অ্যাক্সেস-লগে **মোট ৩টি** রিকোয়েস্ট, সবই ডাকিনীর IP থেকে — আমন্ত্রিতদের থেকে `call_peer.php`-ই আসেনি। অর্থাৎ **মিডিয়া-পথ তৈরি হয়নি**; এনকোডার/স্পিকার দোষী না-ও হতে পারে (সেটি অনুমান, এই রানে প্রমাণিত নয়)। **কোড-ত্রুটি দুটি (ধরা, ঠিক):** (১) `acceptGroup()` পারমিশন/মিডিয়া ব্যর্থ হলে `declineGroup()` ডাকত → স্ক্রিন পপ + কারণ অদৃশ্য + প্যানেলে শুধু «অস্বীকার»; (২) গ্রুপ-পথে (`startGroup`/`acceptGroup`) `Helper.setSpeakerphoneOn` কখনোই ডাকা হতো না, `speakerOn`-এর ডিফল্ট `false` = ইয়ারপিস → ৩–৪ ফোনের কল প্রায় শোনা যায় না। **ঠিক:** রিং-ই থাকে + `lastError` ব্যানার/স্ন্যাকবার + শিরোনামে «আবার চেষ্টা করুন», নতুন `joinBlocked` (`permission_denied`/`media_error`) যা `call_peer.php`-এর `end_reason`-এ যায় (কলাম আগে থেকেই আছে — মাইগ্রেশন নেই); গ্রুপে **স্পিকার ডিফল্ট চালু**, টগল করলে ব্যবহারকারীর ইচ্ছে ঐ কলে অক্ষুণ্ণ, কল শেষে রিসেট (১-to-১-এর ইয়ারপিস-ডিফল্ট অপরিবর্তিত); প্যানেলে `peer_states` = `নাম:state/কারণ` **সবার** (declined/missed-ও) — `comm_ajax.php` + `call.php` + `comm_live.js`। **নেগেটিভ কন্ট্রোল (লাল→সবুজ) মাপা:** B19 পুরোনো `call_peer.php`/`comm_ajax.php`-তে `api_reason=NULL panel=—` → **FAIL**, ঠিক করার পর `panel=টেস্ট ফোন শিক্ষক:declined/permission_denied · …` → PASS; Dart-পক্ষে পুরোনো `acceptGroup`+স্পিকার-লাইন-বিহীন অবস্থায় **৪টি কেস ফেলে** (`Expected: incomingRinging Actual: ended`; `Expected: 'permission_denied' Actual: null`), ফিরিয়ে ৫১/৫১। **নিজের ভুলে ধরা হার্নেস-শর্ত:** `Helper`-এর EventChannel binding-ছাড়া VM-তে আনক্যাচড-এরর দেয় (পিওর-ডার্ট `group_call_service_test.dart` ফেল করেছিল) → `_setSpeakerRoute()` ফেক-ইঞ্জিন থাকলে প্লাগিন ছোঁয় না (`_ensureGroupLocalStream`-এর নিয়মই)। **সীমা:** আসল অডিও এখনো ৩ ফোনে অ-যাচাই (#৫৫/#৮১-এর ডিভাইস-অর্ধ); ১-to-১-এর স্পিকার-ডিফল্ট ইচ্ছাকৃত ইয়ারপিস। |
| **T-৫৬ ডেপ্লয়-ড্রিফট মেলানো (#৭৩, আংশিক): ৪ ফাইল প্রোডাকশন→সোর্স + ২ শুধু-সার্ভড ফাইল ট্র্যাক** | `diff -rq server/admin admin` / `diff -rq server/api api` (রানের আগে ও পরে মাপা) · `php -l` ×৫ · `php tool/browser-call-check.php` **B8/B15/B16/B19 সবুজ** (B15/B16 = পাতা আসল রেন্ডার: ০ PHP issue, ৫১,৪২৭ ও ৩১,৯৩১ বাইট) · `php tool/admin-inbox-check.php` → `ALL_GATES_PASS` · `php tool/teachers-panel-check.php` → `TEACHERS_PANEL_GATES_PASS` · **লাইভে কিছুই বদলায়নি** — Apache রুটের `admin/` সার্ভ করে, সেটিই উৎস হিসেবে নেওয়া | **কেন এখনো বিপজ্জনক:** রুটের `api/`+`admin/` Git-ইগনোরড, ট্র্যাকড সোর্স `server/` — git থেকে রিডিপ্লয় করলে **প্রোডাকশনে আছে এমন ফাইল মুছে যায়**। মাপা: `admin/call_clean.php` (৬৯ লাইন) ও `admin/teacher_sticker_report.php` (৮৬) সোর্সে ছিলই না, অথচ `server/admin/call.php:693` `fetch('call_clean.php')` ডাকে (অর্থাৎ ভাঙা রেফারেন্স) ও `admin/attendance.php` স্টিকার-পাতার লিঙ্ক দেয়। **মেলানোর দিক (প্রোডাকশন→সোর্স, লাইভ-রাইটার কিছু করে না):** `_guard.php` (১৪ লাইন — সোর্সে «বড়» লেখায় U+09A1 ড, সার্ভডে U+09DC ড়; লেখার গেট দুটোই পরিষ্কার বলে এটি ধরে না, কারণ দুটোই বাংলা লিপিতে) · `attendance.php` (৫ = স্টিকার টুলবার) · `student.php` (৪ = প্রতিযোগী-রেস গার্ডের ব্যাখ্যা-কমেন্ট) · `style.css` (৮ = ডক-আপলোড ফর্ম স্টাইল)। **পরবর্তী রানে (১৭:১৫) বাকি তিনটিও মেলানো হয়েছে** — `assets/rtc.js` (সার্ভড ৯১২ / সোর্স ৮১৭; সোর্সের ৯টি `isSecureContext`/`localVideo`/`addTrack` লাইন সার্ভডেও আছে, তাতে ধরা যাচ্ছিল ফরম্যাটিং-তফাত, হারানো ফিচার নয়), `users.php` (১৪৮০ / ৩৪৪ — সার্ভডে search ০→১০ ও modal ০→৪০, রিভোক/ডিভাইস-লিস্ট দুইয়েই সমান), `api/call_create.php` (১৮৯ / ১৬৭; সোর্স-অনন্য লাইন **০**) → `diff -rq server/api api` নিঃশেষ। **শেষ অংশটিও সম্পন্ন (১৭:৫৫):** ব্যবহারকারীর হ্যাঁ-তে `admin/registrations.php` (৫৬ লাইন, আগে লাইভে **404**) + `_layout.php`-র মেনু-এন্ট্রি লাইভে বসানো হয়েছে; লগইন-বিহীন GET → **302 → login.php**, অ্যাডমিন-সেশনে (প্রসেস-বিচ্ছিন্ন হারনেস) রেন্ডার **২,৫৯৫ বাইট, ০ PHP-issue**, শিরোনাম+খালি-তালিকা+মেনু মিলেছে → নতুন গেট **G11/G12** (`registration-check` এখন G0–G12); নেগেটিভ কন্ট্রোল মাপা: ফাইল লুকিয়ে রাখলে `http=404` + `harness: page not found` → দুটোই FAIL। এখন **দুই দিকেই** `diff -rq` নিঃশেষ। **How to apply:** মিররের আগে সবসময় (১) `diff -rq`, (২) কোন দিকে কপি হচ্ছে, (৩) ওই পাথ Git-ট্র্যাকড ডার্টি নাকি পরিষ্কার — ডার্টি হলে (এই রাউন্টে `server/admin/{_teacher_row,_teachers_query,students,teachers,teachers_export}` সমান্তরাল সেশনের কাজ) **কোনো কপি নয়**; `diff --strip-trailing-cr` ব্যবহার না করলে CRLF-শব্দে ১৪ লাইন "পার্থক্য" দেখায় যা আসলে অক্ষরের তফাত। |
| **T-৫৭ ইনকামিং কলের রিংটোন + সিগন্যাল-পোলিং ফলব্যাক (গেট K21/K22) (#৮২/#৮৩, +81)** | `php tool/call-check.php` (**K0–K22**) → `ALL_GATES_PASS` · `bash tool/gate-chain.sh` → `GATE_CHAIN_ALL_GREEN` (**১৪ স্যুট**, `CHAIN_EXIT=0`) · `flutter analyze` ০ issue · `flutter test` **৫২৩ পাস / ১ স্কিপ / ০ ফেল** (নতুন `call_signal_polling_test` ৫ · `call_ring_policy_test` ১১→১৪ · `call_host_test` ৪→৬) · OTA +81 (২০:০৯): `aapt versionCode=2081/1081/4081`, sha256 arm64+latest `7f7196ee…` / v7a `2a36bda8…` / x86_64 `7a9a6ab9…` — `server/updates/` = রুট `updates/` = HTTP `download_apk.php?abi=arm64-v8a` = HTTPS-LAN `?abi=armeabi-v7a` (বাইট-মিল), `APK_CERT_SAME_KEY=yes` `8591E443…`, B1–B16 সবুজ, লাইভ `version.php` = build 81 / code 2081 + দুইটি নতুন রিলিজ-নোট-লাইন (http ও `https://192.168.100.119` দুটোতেই) · **মার্কার:** বিল্ড-আগের বেসলাইনে `libapp.so`-এ `call_signals_pull.php` **০** ও `classes.dex`-এ `ringStart` **০** (`ringStop` ১) → +81-এ **১** ও **৩** (`setLooping` ১); বাইট-সংখ্যা +80-এর হুবহু সমান, তাই প্রমাণ versionCode+sha+মার্কার | **লক্ষণ ১ (ফোন):** «কল দিলে অপর প্রান্তে কি রিংটোন বাজবে?» — মেপে দেখা যায় **না**, অন্তত অ্যাপ সামনে খোলা থাকলে: নীতি `CallRingPolicy` আগে «টোন নয়, নোটিফিকেশন» বলত, চ্যানেল তখন চুপ → রিং-স্ক্রিন আসত, শব্দ আসত না। **ঠিক:** নেটিভ `ringStart`/`ringStop` (`MainActivity.kt`) — `RingtoneManager`-এর `TYPE_RINGTONE`, `AudioAttributes` usage `NOTIFICATION_RINGTONE` + contentType `SONIFICATION`, API ২৮+ `isLooping=true`/নিচে ৩.২ সে. পরপর `Handler` পুনরাবৃত্তি, ভাইব্রেশন `0,400,250,400,250,400` লুপ, **৪৫ সে.-এ নিজ-থামা** (সার্ভারের রিং-টাইমআউটের সমান; Dart-প্রসেস মরে গেলেও চিরকাল না-বাজে), `onDestroy`-তেও থামে। পিছনের/লক-স্ক্রিনের নোটিফিকেশন-পথের সঙ্গে **দ্বৈত শব্দ** এড়াতে টোন চলবে কেবল `lifecycle == resumed` হলে (`call_ring_policy.dart`)। **লক্ষণ ২ (ফোন):** «কাটলে/বাতিল করলে ওপাশও কাটবে?» — ওপাশে ws-সংযোগ থাকলে হ্যাঁ; নেই থাকলে **না**, কারণ `hangup`/`cancel` শুধু ws-তেই যেত (মাপা: `lib/`-এ `realtime_tail`-এর কোনো কল নেই — পুল-ফলব্যাক কেবল `messages_pull.php` তোলে)। **ঠিক:** নতুন রিড-অনলি এন্ডপয়েন্ট `api/call_signals_pull.php` (Bearer, নিজের সারি, ৬০ সে. জানালা, `LIMIT 50`, ws-ফ্রেমের আকৃতি, কার্সর `max_id`) + অ্যাপে `CallService.startSignalPolling()` (৫ সে.; কার্সর শুধু সফল রানে এগোয়), যা `CallHost` কলে-থাকা অবস্থায় চালু/থামায়। **নেগেটিভ কন্ট্রোল (লাল→সবুজ) মাপা:** K21 — এন্ডপয়েন্ট ফাইল লুকিয়ে রাখলে `noauth=404` + `max_id=-1 row_kept=0` → K21/K22 দুটোই FAIL, ফেরাতে PASS; R18 — বিউন্ড ১ মি.সে. করে স্ক্রিপ্ট-কপি চালালে `closed=false close_ms=-1` FAIL (কপি মুছে ফেলা)। **নিজের ভুলে ধরা:** (১) চেকলিস্টে প্রথমে লিখেছিলাম স্ক্রিনে «পোলিং চলছে» লেখা দেখা যাবে — `grep`-এ `signalPolling` কেবল getter, কোনো UI-তে নেই → ধাপ ৭ থেকে সরিয়ে **অ-যাচাই** হিসেবে লেখা; (২) একটি Edit লাইনের নতুন-লাইন মুছে ধাপ ১ ও ২ জুড়ে দিয়েছিল, ধরে ফেরানো; (৩) নতুন লেখায় দুটি বানান-ভুল («ডাকটাতো», ল্যাতিন «bounded») গেট-আগেই ধরে ঠিক করা। **গেট-ফ্লেক (প্রকাশ্য):** +81-পর চেইনে `realtime-check` **R18** লাল (`limit=120 closed=false`) — আলাদা দুই রানে সবুজ; কারণ হার্নেসের স্থির ৪০০ মি.সে. অপেক্ষা (সার্ভার-টাইমার ১৫০ মি.সে., মাপা দেরি ১৮০ মি.সে.), এখন ৩ সে. পর্যন্ত মাপে ও `close_ms` ছাপে। **সীমা:** শব্দ/কম্পন/৪৫ সে.-থামা, আর ws-বিচ্ছিন্ন অবস্থায় ওপাশের স্ক্রিন-বন্ধ — **দুটোই ফোনে অ-যাচাই** (চেকলিস্ট ৫-এর ধাপ ৬ ও ৭)। পোলিং চলা-অবস্থা দেখানোর UI নেই; না-হলে সার্ভারপক্ষে `access.log`-এ `call_signals_pull.php` মেপে কারণ বলা যাবে। এন্ডপয়েন্ট `call_signals` পড়ে কিন্তু মোছে না (K22) — পরিষ্কার আগের সুইপ/মেয়াদেরই কাজ। |
| **T-৫৮ «রিয়েলটাইম বন্ধ» — লগইন-মাত্র ট্রিগারের অটোস্টার্ট-ব্যর্থতা + টাস্ক শক্ত করা (০৭/Nov)** | `powershell -NoProfile -ExecutionPolicy Bypass -File tool/install-realtime-service.ps1 -Verify` (এখন ট্রিগার+সেটিং+`lastResult`+HEALTH একসাথে ছাপে) · কোল্ড-স্টার্ট প্রমাণ: সুপারভাইজার+node মেরে `Get-NetTCPConnection -LocalPort 8090 -State Listen` = **০**, তারপর **শুধু** `schtasks /Run` → **২ সেকেন্ডে** `/health ok`, লগে `LISTENING 0.0.0.0:8090` + `AUTH_OK_MSG … convs=5`, শেষে node **১** / সুপারভাইজার **১** / লিসেনার **১**, `lastResult=0x00041301` (= «চলছে») · `bash tool/gate-chain.sh` → `GATE_CHAIN_ALL_GREEN` (১৪ স্যুট, সার্ভার-রিস্টার্টের পর) | **ব্যবহারকারীর লক্ষণ:** অ্যাডমিন «যোগাযোগ কেন্দ্র»/কল-পাতায় «রিয়েলটাইম বন্ধ (অ্যাপ পোলিংয়ে চলবে)»। **এটি সঠিক সংকেত** — `comm_ajax.php`-র `overview` `/health` ট্রাই করে, `comm_live.js:112` ফল ছাপে; প্যানেল নিজের দোষ নয়। **মাপা শৃঙ্খল:** (১) ৮০৯০-এ লিসেনার ০, node প্রসেস নেই; (২) `.realtime.log`-এর শেষ লাইন ০৫/Nov **২১:২২** `TAIL_FAIL network: connect ECONNREFUSED 127.0.0.1:80` = সেই মুহূর্তে **Apache নেমেছিল**, সঙ্গে node-ও থেমেছে; (৩) পিসি ১৪/Oct থেকে রিবুট হয়নি (`LastBootUpTime` মাপা) → রিবুট-মৃত্যু নয়; (৪) অটোস্টার্টের একমাত্র ট্রিগার **At logon**, আজ ০৮:57:57-এ সেই রান `LastResult=0xC000013A` (STATUS_CONTROL_C_EXIT = কনসোল-বাতিল) দিয়ে তাৎক্ষণিক শেষ — সুপারভাইজারের লুপে পৌঁছায়নি (প্রমাণ: লগ ঘূর্ণন হয়নি, `.realtime.prev.log` ০৪/Nov-এ স্থির, `.realtime.stop`-ও নেই), আর `RestartCount=0` বলে কেউ আবার চেষ্টা করেনি। **সিদ্ধান্ত:** «লগইনে চলে» = অটোস্টার্ট নয়। **প্রয়োগ (ব্যবহারকারীর হ্যাঁ-তে, UACসহ এক উইন্ডোতে):** ইনস্টলার এখন টাস্কে বসায় **BootTrigger + LogonTrigger**, `StartWhenAvailable=True`, `RestartCount=2 / PT1M`, `DisallowStartIfOnBatteries=False`, `StopIfGoingOnBatteries=False`, `ExecutionTimeLimit=PT0S` (ডিফল্ট **PT72H** দীর্ঘ-চলমান সুপারভাইজারকে ৩ দিন পর জেঁটে মারত), `MultipleInstances=IgnoreNew` + সুপারভাইজারের নিজস্ব মিউটেক্স/পোর্ট-গার্ড (ডাবল-স্টার্টেও node ১); ফায়ারওয়াল রুল আগে মুছে আবার বসানো হয় (নামে ডুপ্লিকেট জমত)। **How to apply:** (১) প্যানেল «রিয়েলটাইম বন্ধ» বললে তিন কমান্ডে মাপুন — `/health`, লিসেনার-গণনা, `-Verify` (`lastResult` অ-শূন্য হলে টাস্ক শুরুতেই মরেছে); (২) **কোনো গেট/প্যানেল-বার্তা «সার্ভিস বন্ধ» বললে সেটি সংকেত হিসেবে বিশ্বাস করুন, প্রথমে প্রসেস/পোর্ট মাপুন** — অনুমান (টাইমআউট/কনফিগ/নেটওয়ার্ক) আগে নয়; (৩) অ্যাপ-পক্ষে ডিগ্রেডেশন প্রমাণিত: ws না-থাকলে ৪ সে. পুলিং + #৮৩ সিগন্যাল-পোলিং, তাই কল-কাটা/বাতিল তবু পৌঁছায় — হারান শুধু তাৎক্ষণিকতা ও লাইভ প্রেজেন্স। **অ-যাচাই:** রিবুট-পর BootTrigger সত্যিই চালায় কি না (রিবুট ছাড়া মাপা যায় না; `StartWhenAvailable` ও `RestartCount` আলাদা করে যাচাই করা হয়নি) — পরের রিবুটে `-Verify`-তে `lastRun`/`lastResult` দেখলে নিশ্চিত হবে। |
| **T-৫৯ কল-সিগন্যালের HTTP পথ: পুলিং-ফোন থেকে ডাক/SDP পাঠানো ও বেকার অবস্থায় ডাক শোনা (গেট K23/K24) (#৮৬/#৮৭/#৮৯, +82 বাকি)** | `php tool/call-check.php` → **K0–K24** সবুজ (K23 `ring=200 offer=200 mode=video sdp=মিলেছে bad_event=400 outsider=403 self=400`; K24 `late=409/SIGNAL_CLOSED tail_rows=2 tail_mode=video`) · `php tool/admin-inbox-check.php` → `ALL_GATES_PASS` (**A21** সংশোধিত + **A21b** নতুন; নেগেটিভ কন্ট্রোল মাপা: ক্ল্যাম্প মুছলে `page=2` বনাম প্রত্যাশিত `1` → FAIL) · `bash tool/gate-chain.sh` → `GATE_CHAIN_ALL_GREEN` **১৪ স্যুট**, `CHAIN_EXIT=0` (১১:৫৩) · `flutter analyze` ০ · `flutter test` **৫৩৯ পাস / ২ স্কিপ** (নতুন ১৩টি `signal_outbox_test.dart` + ৩টি ধাপ-৩ কেস) · **নেগেটিভ কন্ট্রোল দুইবার মাপা:** (অ্যাপ) `PollingMessageSource.send()` ফাঁকা ফেরত → ওয়্যারিং-টেস্ট ফেলে; (ওয়্যারিং) `CallHost`-এ পুরোনো `isInCall && polling` শর্ত → `Expected: true Actual: false` · DB: `call_signals.payload` মাইগ্রেশন `--apply` → `SIGNAL_PAYLOAD_SCHEMA_OK`, DDL ব্যাকআপ `_db_backup/call_signals-DDL-20261107-050503.sql`, মাইগ্রেশন-ক্রমে ০ সারি অক্ষত · মিরর `diff -rq server/api api` নিঃশেষ, node রিস্টার্টসহ | **লক্ষণ (ফিল্ড, ০৭/Nov সকাল):** (১) «কল দিলে অপর মোবাইলে ঢোকে না» — `murshed→Nabil` ৫টি সেশন `missed/ring_timeout`/`canceled/force_cancel_never_connected`, `connected_at=NULL`; (২) উল্টোটা চলে: ব্রাউজার→ফোন কল `94aacf2f` কানেক্টড ১৫ সে. **remote_hangup**। **কারণ (তিন স্তরে, কোড+লগ-প্রমাণিত):** (ক) অ্যাপের পুলিং-ফলব্যাকের `MessageSource.send()` **ফাঁকা** (`chat_service.dart:42,89`) — ws-বিচ্ছিন্ন ফোনের `ring`/`offer`/`answer`/`ice`/`hangup` ডিভাইসের ভেতরেই নষ্ট; অথচ সেশন REST-তে খোলে, তাই DB-তে রো আছে আর ওপাশ চুপ। (খ) `call_signals` আউটবক্সে **শুধু `call_force_end()`** (অ্যাডমিন «জোর করে শেষ») লিখত — মাপা: টেবিল ০ সারি/`AUTO_INCREMENT=44` (বাকি সব গেট-সারি, ক্যাসকেডে মোছা), তাই #৮৩-এর পুলিং ডাক আনতে পারত না। (গ) #৮৩-এর টান চালু হতো কেবল `isInCall()`-এ → **ডাক শুনতে যাওয়া ফোন কলে নেই, তাই টানে না**। **প্রমাণ যে ওই ফোন সত্যিই ws-বিহীন ছিল:** অ্যাক্সেস-লগে 192.168.100.242 (UA `Dart/3.13 (dart:io)`) প্রতি ৪ সে. `messages_pull.php` + প্রতি ৫ সে. `call_signals_pull.php` (সেটি তো কল-অবস্থাতেই চলে), অথচ সেই জানালায় `.realtime.log`-এ তার `AUTH_OK` নেই — লাইভ সকেট দুইটি: `ac296e24` (Zahid Murshed=admin, ব্রাউজার) ও `4ebc2ea1` (Nabil)। **সিদ্ধান্ত:** সিগন্যালের একমাত্র বহনকারী ws রাখা মানে নেট-দুর্বল ফোনে কল-ব্যবস্থার অর্ধেকই অচল; তাই সিগন্যাল আউটবক্সে লেখা + দুই প্রান্তেই পুলিং-যোগ্য করা। **ডিজাইন (এক-চোখে):** `api/call_signal_send.php` → `call_signals(call_id, conv, to, event, actor, payload)`; `payload`-তে **ফ্রেমের বাকি চাবি** JSON (`{"mode":"video"}` / `{"payload":{"sdp":…}}`), `from`/`conv` সার্ভার-নির্ধারিত (ক্লায়েন্ট-মান ছদ্মবেশের উপকরণ নয়); টেইল ও পুল **একই ফ্রেম** সাজায় (দুই জায়গায় ফ্রেম সাজানো = একটা ভুলে থাকে — এই প্রজেক্টের বারবার-proof করা পাঠ), Node সেটি পাথ-থ্রু করে; টেইলে পুরোনো কী রাখা বলে **B18 অক্ষত**। অ্যাপে `SignalOutbox`: single-flight ক্রম (offer→answer→ice উল্টো হলে পিয়ার ভাঙে), `sent`, `retry`, `dropped` — এই তিন-মান ফল (৪xx রিট্রাই-নিস্প্রয় → সরিয়ে ফেলা, না-হলে একটা ভুল সারি পুরো কিউ আটকে রাখত), TTL `ice` ১০ সে./অন্য ৩০ সে., ৪০-লাইন ক্যাপে আগে `ice` সরে (`ring`/`hangup`/`cancel`/`decline` সর্বশেষ), ইনজেক্টেড ঘড়ি। বেকার টান: সামনে ৬ সে., পেছনে ১৫ সে., কলে ৫ সে., ws-ঠিক থাকলে **শূন্য** রিকোয়েস্ট। **নিজের ভুলে ধরা (গেট-নির্ভরতার তিনটি নতুন ফাঁক):** (১) গেট ফ্যাটাল-এররে মাঝপথে থামলে **ক্লিনআপ চলে না** → পরের রানে সব টোকেন `401` (বিষাক্ত অবস্থা; ম্যানুয়াল ডিলিটের পর সবুজ); (২) টেইল `LIMIT`-এর ভেতর পুরোনো সারি নতুন সারি ঢেকে দেয় → কার্সর এই-রানের-আগের `MAX(id)` থেকে নিতে হয় (আগে `tail_rows=0` মিথ্যা-লাল); (৩) `ringing`→`ended` সরাসরি বৈধ নয় (K4-র রূপান্তর-নিয়ম) → আগে `active` না-করলে 409-ই আসত না; তার উপরি A21-এর `per=5` দাবি **গেটের নিজের ভুল** (পাতা `[20,50,100]` হোয়াইটলিস্ট মানে)। **সীমা/অ-যাচাই:** +82 বিল্ড না-নামা পর্যন্ত ফোনে আচরণ পুরোনো (যে-কোনো-ও-প্রান্তে); স্ক্রিন-অফে ডাক ঢুকতে গড়ে ~৭–৮ সে. লাগতে পারে; **ফোনের ws কেন বারবার `reason=error`-এ পড়ে সেটির মূল কারণ এখনো অ-মাপা** (রিং-ডেলিভারির আসল ব্যথা); `call_signals` পরিষ্কার পুরোনো সুইপ/মেয়াদেরই কাজ — এন্ডপয়েন্ট পড়ে কিন্তু মোছে না (K22)। |
| **T-৬০ কল-গুণমানের মাপ সার্ভারে (গেট K25/K26) + HTTP-সিগন্যালের নজর-দৃশ্যতা (গেট R29/R29b) (#৯০/#৯১, +82)** | `php tool/call-check.php` → **K0–K26** সবুজ (K25 `HTTP=200 deduped=true stats=true rtt/jit/loss=180/24/7 events=2→2`; K26 `partial=180/31/7 ended=200→rtt500 same_state_after_final=200/false other_state=409/ENDED`) · নেগেটিভ কন্ট্রোল (সার্ভড কপিতে): স্ট্যাটস-লেখার লাইন মুছলে `stats=NULL rtt=-/-/-` → K25/K26 **দুটোই FAIL**, `server/api` থেকে মিররের পর আবার PASS · `node tool/realtime-check.js` → **৩৪ লাইন `ALL_GATES_PASS`** (R29 `pending=0→1 unconfirmed_এলো=false`; R29b `pending=1→1→0 unconfirmed=3→4`) · নেগেটিভ কন্ট্রোল: আর্মিং-বিহীন কপি :8099-তে চালিয়ে পুরো স্যুট → R29/R29b **FAIL**, বাকি **৩১টি PASS** (ডেলিভারি `frame=true` থেকে গেছে — গেট নির্দিষ্টভাবে নজর-অর্ধটিই মাপে) · `flutter analyze` ০ · `flutter test` **৫৪৬ পাস / ২ স্কিপ / ০ ফেল** (নতুন `test/call_quality_report_test.dart` ৭টি; নেগেটিভ কন্ট্রোল দুইবার: `_pushQuality()` কল মুছলে ২টি ফেল, `_reportState`-এর `??=` তিন লাইন মুছলে ৩টি ফেল) · `bash tool/gate-chain.sh` → `GATE_CHAIN_ALL_GREEN`, `CHAIN_EXIT=0` (১৪ স্যুট, ১২:৩৬) | **কারণ (মাপা):** `call_sessions.avg_rtt_ms` **৯৮/৯৮ NULL** — (১) `sampleQuality()` কখনো POST করত না, একমাত্র লেখা-পথ ছিল `hangup()`-এর ট্যাপ; (২) `call_state.php`-এর dedupe শাখা (`$from === $to`) স্ট্যাটস উপেক্ষা করে একবারে ফেরত দিত, তাই অবস্থা-অপরিবর্তিত মাপ-পোস্ট কিছুই লিখত না। **ঠিক:** `_call_lib.php`-এ নতুন `call_stats_write()` (চূড়ান্ত অবস্থায় লেখে না, `COALESCE` দিয়ে অংশ-মান রাখে, `call_events`-এ সারি যোগ করে না) এবং তিনটি লেখা-পথ — dedupe, প্রতিযোগিতায় `affected_rows=0`, ও চূড়ান্ত-নয় এমন রূপান্তর। অ্যাপে `_pushQuality()` (৫ সেকেন্ড থ্রোটল, ইনজেক্ট-যোগ্য ঘড়ি, কেবল `phase == active`) + `_reportState()` এখন **প্রতিটি** অবস্থা-লেখায় বর্তমান মাপ সংযুক্ত করে। **ছন্দ কেন ৫ সে.:** নমুনা-টাইমার ২ সে., প্রতি-নমুনায় পোস্ট করলে এক ঘণ্টার কলে ১৮০০ রিকোয়েস্ট; ৫ সে. মানে ~১২/মিনিট, প্যানেলের রিফ্রেশ-ছন্দের (৬/১৫ সে.) মধ্যে থাকে। **R29-এর দরকার:** আউটবক্সে-লেখা ডাক টেইল-রিলে দিয়ে ws-ডাকিনীর কাছে পৌঁছাত, কিন্তু `watchRing()` কেবল ws-রিলে পাথেই ডাকত — ফলে পুলিং-প্রেরকের ডাক অ্যাক-বিহীন হলে কোনো ছাপই থাকত না; এখন টেইল-রিলেও নজর আর্ম/রেহাই করে, প্রেরকের সকেট না-থাকলে লগে `caller=polling` এবং `/health`-এ দুটি নতুন কাউন্টার (`rings_pending`, `rings_unconfirmed`)। **নিজের গেট-ডিজাইনে ধরা দুটি ভুল (প্রথম দৌড়ে লাল):** (১) দুটি ডাক একসাথে খোলা যায় না (CALLEE_BUSY) → `send29b=400`, সমাধান: ক্রমগত চালানো (প্রথমটি বাতিল করে দ্বিতীয়টি) ও প্রেরক-পরিবর্তন (A↔C কথোপকথনে C); (২) `pend2 >= pend1+1` ভুল হিসাব — pend1-তে নিজের আর্ম-টিই গণা হয়েছিল, ঠিক `pend2 >= 1`। **সীমা:** জমা হয় **সর্বশেষ পাঠানো নমুনা** (প্রতি-পিয়ারের আলাদা সারি নেই; গ্রুপে সবচেয়ে খারাপ পাশটি), +82 ফোনে নামার আগে পুরোনো আচরণই চলবে, আর প্যানেলের মিটার ভরা চোখে-দেখা এখনো বাকি (চেকলিস্ট বিভাগ ৫-এর ধাপ ৯)। |
| **T-৬১ ৪০০-নয়েজ ফিক্স (গেট K27) + `failed`-এ কারণ (গেট K28) + ভিডিও দেখানোর দুই অর্ধ (#৯৩/#৯৪/#৯৫, +83 লাইভ)** | `php tool/call-check.php` → **K0–K28** সবুজ (K27 `missed=200 canceled=200 ended=200/ended ringing+ended=400/BAD_TRANSITION`; K28 `reason=ice_failed re-post=ice_failed long_len=40`) · **নেগেটিভ কন্ট্রোল মাপা:** সার্ভড `api/_call_lib.php`-এ `ringing`-এর তালিকায় `ended` বসিয়ে দিলে K27 **FAIL** (`ringing+ended=200/-`), ফেরত আনলে PASS — অর্থাৎ গেট সত্যিই রূপান্তর-নিয়ম মাপে · `flutter test` **৫৬৪ পাস / ২ স্কিপ / ০ ফেল** (নতুন: `remote_video_route_test` ৭, `call_state_machine_test`-এ `endStateForReport` ৬, `call_ring_policy_test`-এ ক্যামেরা-রিট্রাই ৩, `call_host_test`-এ ভিডিও-রাউটিং ২) · **নেগেটিভ কন্ট্রোল তিন পক্ষে মাপা:** রাউটার থেকে ভিডিও-বাছনি মুছলে ২টি টেস্ট ফেল, `endStateForReport()`-এর তিন লাইন `ended` করলে ৪টি ফেল, `CallHost`-এর ভিডিও-শাখা মুছলে নতুন কেস ফেল — প্রতিবার ফিরিয়ে সবুজ · `flutter analyze` ০ · `bash tool/gate-chain.sh` → ১৪/১৪ `GATE_CHAIN_ALL_GREEN`, `CHAIN_EXIT=0` (১৩:৪৯) | **কারণ-১ (নয়েজ):** `CALL_TRANSITIONS`-এ `ringing → ended` নেই, অথচ অ্যাপ **সব** শেষ-পথে `ended` পাঠাত → ধরা-না-হওয়া কলে 400 (মাপা ০৭/Nov: ফোনের IP থেকে `call_state.php`-এ ২৫ বার; ০৪/Nov ৫, ০৫/Nov ১৭ — অর্থাৎ #৯০-এর আগে-থাকা, নতুন নয়)। ঠিক: `CallMachine.endStateForReport()` (আছে `connectedAt` → `ended`; না-থাকলে `outgoing` অনুযায়ী `canceled`/`missed`), `outgoing` এখন `_begin`-ই রাজ্য থেকে ঠিক করে; `hangup()` ও ইনকামিং `hangup`-শাখা সেটিই পাঠায়। **কারণ-২ (ভিডিও দেখায় না — দুই অর্ধ, দুই ফাইল):** (ক) `CallHost._showCallScreen` `mode` দেখতই না → **ভিডিও ডাক ধরলেও ক্যালি অডিও-স্ক্রিনে** পড়ত, যেখানে কোনো `RTCVideoView` নেই; এখন গ্রুপ/ভিডিও/অডিও তিন-শাখা। (খ) Android/iOS-এর unified-plan **`onAddStream` ফায়ার করে না**, রিমোট মিডিয়া আসে `onTrack`-এ (অডিও আগে, ভিডিও পরে, কখনো আলাদা স্ট্রিমে) — আগের কোড রেন্ডারার বাঁধত কেবল `onAddStream`-এ, তাই **অডিও শোনা যেত, ছবি কালো**। এখন দুই পাথেই (`CallService._attachRemote` + `WebRtcPeerEngine._attach`) স্ট্রিম ম্যাপে যোগ করে `RemoteStreamRouter` **ভিডিও-সহ স্ট্রিমটি** বেছে নিয়ে বাঁধে; একই নিয়ম গ্রুপ-টাইলের `bindRenderer`-ও (নাহলে «কথা চলছে» টাইল-স্ট্যাটাসও ধরা পড়ত না)। **কারণ-৩ (ভিডিও `failed`):** `call_events`-এর ক্রম মেপে প্রমাণ — ৩টি ব্যর্থ ভিডিওতেই `create → ringing`-এর **১ সে.-এর মধ্যে** `ringing → failed` লেখে **ডাকিনী** (ক্যালি কিছুই করেনি) → ব্যর্থতা ICE-তে নয়, ডাকিনীর `getUserMedia` (ভিডিও)-তে; সেই তিনটির দুটি আগের কল শেষ হওয়ার **২ সে. ও ৫ সে.** পরে শুরু, আর ১২ সে. বিরতির পরের ডাকটি **৩৮ সে.** চলেছিল — অর্থাৎ ক্যামেরা-রিলিজ প্রতিযোগিতা। প্রতিকার তিনটি: `_teardown`/`_teardownGroup`-এ **ট্র্যাক আলাদা করে `stop()`** (`MediaStream.dispose()` Android-এ ক্যামেরা ছাড়ে না), ভিডিও `getUserMedia` ব্যর্থ হলে ১.২ সে. পর **একবার** পুনরায়-চেষ্টা (`CallRingPolicy.shouldRetryCameraOpen`), আর `accept()`-এর মিডিয়া-ব্লকে try/catch (আগে এক্সপ্লেশন বাইরে যেত → স্ক্রিন «রিং হচ্ছে…»-এ আটকে যেত) + ডাকিনীকে `hangup` signal, যাতে ওপাশ ৪৫ সে. না-বসে। **প্যানেল-দৃশ্য প্রতিকার:** `_fail(cause:)` এখন `end_reason`-এ `ice_failed` / `media_init_failed` / `callee_media_failed:<ধরন>` / `sdp_failed:<ধরন>` লেখে (সার্ভার ৪০ অক্ষরে কাটে — K28-তে মাপা), তাই পরের ব্যর্থতার কারণ DB/প্যানেল থেকেই জানা যাবে। **নিজের ভুল যেটি ধরা পড়ল:** ভিডিও-রাউটিং টেস্টে `find.text('📹 ভিডিও কল incoming')` `findsOneWidget` ধরেছিলাম — সেই স্ক্রিনে লেখাটি **দুই জায়গায়** আসে (হেডার + কালো প্লেসহোল্ডার), তাই `findsWidgets`; দাবি আসলে স্ক্রিন-ধরনের, সেটি আগেই মেপেছি। **সীমা:** দুটি ফিক্সই কোডে-ও-টেস্টে প্রমাণিত, **OTA +83 লাইভ (২০২৬-১১-০৭ ১৩:৫৯, বিল্ড-মার্কার দুই ABI-তে মাপা), তবু ফোনে ছবি দেখা + `end_reason`-এ কারণ ধরা এখনো অ-যাচাই** (ফোন-যাচাই = চেকলিস্টের ধাপ ১১; ফোনগুলো এখনো +82-এ নামানো)। ৬২ সে. বিরতি থাকা ব্যর্থটি প্রতিযোগিতায় ব্যাখ্যা হয় না — সেটিই কারণ-রিপোর্ট ধরবে। |
| **T-৬২ লগ-হাইজিন: অ-ঘোরানো Apache অ্যাক্সেস-লগ ১৫ GB → দৈনিক rotatelogs + ৭-দিনের প্রুনিং** | `powershell -File tool/clean-apache-logs.ps1` (থামবে→মুছবে→কনফিগ→`httpd -t`→চালু→যাচাই→টাস্ক) → `CONFIGTEST Syntax OK`, `STATUS Running`, `VERIFY 200` (version.php bytes=2732, admin/login.php bytes=1656), `TASK created: JamiatussunnahApacheLogPrune → True`; তারপর curl-মাপা `https 200` + `ssl-access-2026-11-07.log` তৈরি (129→বাড়ছে) এবং `Jamiatussunnah_apps-access-2026-11-07.log` 91,426→123,136 বাইট · `tool/prune-apache-logs.ps1 -LogDir <নকল>` → পুরোনো `access-2026-09-01.log` DELETED, গত-দিনের `access-2026-11-06.log` KEPT, তারিখ-বিহীন `access.log` অ-স্পর্শ (`scanned=2 freed=3`) · `tool/ota-download-log.ps1` এখন ঘোরানো ফাইল নিজে থেকেই বেছে নেয় (অ-মিলানো প্যাটার্নে `HITS=0` অথচ `DATE_LINES=775` → ফাঁকা-ইনপুট নয়) | **কারণ (মাপা):** লগ কখনোই ঘোরানো হতো না — `apache/logs/access.log` **15,204,736,878** বাইট, `Jamiatussunnah_apps-access.log` **450,494,210** বাইট; জেনারেটর তিনটি (`httpd.conf:342` combined, `httpd-vhosts.conf:22` combined, আর **`httpd-ssl.conf:141`-এর TransferLog**—443 মানে ফোনের HTTPS ট্র্যাফিক), নমুনায় ৯৯৪টি `realtime_tail`/৯ মিনিট (~৪০ MB/দিন/লগ)। এই ফাঁদ দুটি আগে মাপকে বিভ্রান্ত করেছে: (১) `grep` লগে **"Device or resource busy"** দেয়, (২) গ্লোবাল ফাইলে একাধিক প্রসেসের একই-অফসেট লেখায় লাইন তারিখক্রমে নয় (শেষ ৩০০,০০০ লাইনে ০৪/Nov ৮১,২৪৫টি বনাম ০৭/Nov ৪টি) — তাই «০ হিট» কিছু প্রমাণ করত না। **সীমা ও পার্শ্ব-ক্রিয়া (প্রকাশ্য):** Apache থামার সময় সাইট থেমেছিল **১ মিনিট ৪৭ সে.** (থামানো ১৪:৪২:২৩ → আবার চালু ১৪:৪৪:১০, `error.log`-এর AH00455 লাইন মাপা) — প্রথম রান `httpd -t` PowerShell-স্ট্রিম-ক্যাপচারে আটকে গিয়েছিল বলে সার্ভিস হাতে চালু করতে হয়; cmd-রিডাইরেকশনে ঠিক করার পর দ্বিতীয় রান মাত্র **৩ সেকেন্ড** (১৪:৪৭:০০→১৪:৪৭:০৩), রিস্টার্টে ফোনের ws পড়ে `/health` `sockets 3→0` এবং ১৪:৪৭–১৪:৫০ কোনো ফোন-অনুরোধ নেই (অ্যাপ ইনস্টলের পর বন্ধ — খুললেই ফিরবে); PowerShell-এর `Invoke-WebRequest` https-এ ব্যর্থ হয়েছে (TLS-অনুষ্ঠান) তাই https যাচাই curl-এ; `error.log` (৩৩১ KB) ও `ssl_request.log` (৬২ KB) মোছা হয়নি; মোছা-আগের ১৪:২২-এর OTA-ডাউনলোড লাইনগুলো এখন লগে নেই — সংখ্যার প্রমাণ শুধু এই নথিতে। |

**T-৫ URL+লগণ চেকলিস্ট (আপনার অভ্যস্ত ফরম্যাটে, সব `https://192.168.100.119/Jamiatussunnah_apps/`-এর নিচে):**

| URL | লক্ষণ (পাস) |
|---|---|
| `api/ping.php` | ২০০ `{"ok":true}` |
| `api/conversations_open.php` (token ছাড়া) | **৪০১** — খালি ২০০ নয় |
| `api/messages_send.php` (non-member conv) | **৪০৩ `NOT_MEMBER`** |
| `api/messages_send.php` (body >৪০০০ অক্ষর) | ৪০০ `TOO_LONG` (UI-তে "বার্তা বড়") |
| `api/messages_pull.php?since_seq=0` | ২০০ + `[{seq, author, body}]` ক্রমে; নিজের বার্তাও আসে |
| `api/call_create.php` (callee offline) | ২০০ `{ok:false, reason:'offline'}` — হ্যাং/৫০০ নয় |
| `admin/messages.php` (GET POST ছাড়া) | ২০০, সব বার্তা escaped; CSRF ছাড়া POST → ৪০৩ |
| `:8090/health` | ২০০ `{up_s, sockets, last_tail_at}` |

---

## ৭. ঝুঁকি ও প্রতিকার

| # | ঝুঁকি | সম্ভাবনা/আঘাত | প্রতিকার |
|---|---|---|---|
| R-১ | Cleartext-এ বসলে **টোকেন-স্নিফ = সব চ্যাট** | উচ্চ/উচ্চ | F1 আগে; P১ থেকেই HTTPS-only |
| R-২ | **P৫ background রিং** চাইনিজ ROM-এ মরে যায় | উচ্চ/মধ্যম | P৫ ঐচ্ছিক ঘোষণা করে আগে থেকে; worst case "শুধু অ্যাপ খোলা থাকলে কল" — P৪-ই শিপ হয় |
| R-৩ | ws সার্ভার PC-র উপর নির্ভর; PC বন্ধ = সব বন্ধ | নিশ্চিত/মধ্যম | F6 service + Settings-এ "রিয়ালটাইম: চালু/বন্ধ" স্ট্যাটাস + admin ড্যাশবোর্ডে KPI |
| R-৪ | LAN IP বদলালে (১৯২.168.100.119 → অন্য) সব ভাঙে | উচ্চ/মধ্যম | `serverHistory` আছেই; `Settings → সার্ভার স্ক্যান`-এ UDP-broadcast দিয়ে PC শনাক্ত করা (P২-এর ছোট সাব-টাস্ক) |
| R-৫ | self-signed cert বদলালে অ্যাপ trust হারায় | মধ্যম/মধ্যম | cert `serial` লগ + "সার্টিফিকেট হালনাগাদ করুন" স্ক্রিন; `keytool` রানবুক `SETUP-XAMPP.md`-এ |
| R-৬ | গ্রুপ কল mesh-এ ৪+ জনে অডিও ভাঙে | P৭-এ নিশ্চিত | P৭-এর আগে SFU (mediasoup) বা "শুধু-শোনে" মোড — সিদ্ধান্ত N-৭ |
| R-৭ | নতুন surface: **chats-এ ভেতরে ভাইরাল/ছবি** → `uploads/` overflow | মধ্যম | `_invite_lib.php:26-31`-এর mime allow-list + সাইজ সীমা reuse; `.htaccess`-এ `php_flag engine off` |
| R-৮ | PHP **৭.৪.৩৩** — `enum`/`readonly`/`match` নেই | নিশ্চিত (নির্ধারক) | নতুন সব PHP ৭.৪-কম্প্যাটিবল; CI-তে `php -l` প্রতিটি ফাইলে |
| R-৯ | `flutter_webrtc` APK সাইজ/বিল্ড ভাঙন | মধ্যম/নিম্ন | `abiFilters` (arm64) রাখুন; `BUILD_APK.md`-এর নিয়ম — বিল্ড নম্বর +1 না হলে আপডেট ইনস্টল ব্যর্থ |
| R-10 | ৬০-দিন টোকেন নিয়ে চ্যাট = দীর্ঘ এক্সেস-উইন্ডো | মধ্যম | F3 + চ্যাট লগইন-পরে ৩০ দিনে সংক্ষেপ (N-৬) |
| R-১১ | **অ্যাডমিন ব্রাউজার `http://192.168.x.x` থেকে কল করতে গেলে** মাইক/ক্যামেরা নীরবে ব্লক হয় (নন-সিকিউর অরিজিন) | উচ্চ/মধ্যম | `rtc.js`-এ শুরুতেই `isSecureContext` যাচাই → ব্যানার: `https://localhost/Jamiatussunnah_apps/admin/call.php` খুলুন; রানবুক `SETUP-XAMPP.md`-এ (T-১৩) |
| R-১২ | PC-তে ওয়েবক্যাম/হেডসেট নেই → অ্যাডমিন-ভিডিও চলবে না (অডিও-ও দুই পাশে মাইক-স্পিকার দরকার) | অজানা/মধ্যম | P৩b-এর আগে PC-তে `chrome://media-info` বা সহজ টেস্ট-পেজ দিয়ে ক্যামেরা-মাই দেখে নেওয়া |
| R-১৩ | **ফাইল = নতুন ম্যালওয়্যার/লিক ভেক্টর**: সার্ভারে PHP-চলানো ফাইল, বা ছবির ছায়ায় `.html`/`.svg` XSS | মধ্যম/উচ্চ | §৪.৮ নিয়ম ১ (allow-list + magic bytes + সার্ভার-নির্ধারিত নাম) + `php_flag engine off` + সব ডাউনলোড `Content-Disposition: attachment` + `X-Content-Type-Options: nosniff`; ভাইরাস-স্ক্যান না করলে `virus_state='unchecked'` UI-তে দেখান |
| R-১৪ | **ডিস্ক শেষ** — `uploads/chat/` অবাধে বেড়ে PC-র ১৬২ GB খেয়ে ফেললে **সিঙ্কও মরে** (আজ `server/uploads` = ১.০ KB, মাপা) | উচ্চ/উচ্চ (কোটা না থাকলে) | কোটা + retention পার্জ (N-১২), `admin/chat_files.php`-এ ডিস্ক-বার, `backup.php`-এর সঙ্গে স্টোর-সাইজ KPI, ৮০%-এ admin-এ সতর্কবার্তা |
| R-১৫ | **গ্রুপ গোপনীয়তা** — বের হওয়া/উলটানো সদস্য পুরোনো বার্তা পড়তে পারে; নতুন যোগ দেওয়া সদস্য অতীত দেখতে পাবে? | উচ্চ/মধ্যম | N-৯-এ স্পষ্ট নীতি (`left_at`/`joined_at`-সীমা) + `admin/chat_log.php`-য় কে কখন কী দেখেছে লগ |
| R-১৬ | **গ্রুপ mesh-এ WiFi/AP ক্ষমতার ছাদ** — ৫+ জনে অডিও ভাঙে, AP-ই সব স্ট্রিম আটকায় (mesh-এ প্রতি জনের আপলোড N গুণ) | P৯/P১০-এ নিশ্চিত | "ভিডিও এক, অডিও সবাই" (§৪.৭) + mesh-সীমা কঠোর (৪) + SFU-সিদ্ধান্ত N-১১; AP-কে QoS/৫ GHz-এ সরানোর নোট |

---

## ৮. সিদ্ধান্ত যা আপনার চাই (কোড লেখার আগে)

| # | সিদ্ধান্ত | বিকল্প | সুপারিস |
|---|---|---|---|
| N-১ | HTTPS এখনই, নাকি P১ cleartext-এ শুরু করে পরে | (a) F1 আগে (b) P১ cleartext-এ ১ দিন, তারপর F1 | **(a) — এখন একমাত্র পথ**: অ্যাডমিন-ব্রাউজারে অডিও/ভিডিও কল চাইলে HTTPS **অপরিহার্য** (ব্রাউজার নন-সিকিউর অরিজিনে `getUserMedia` দেয় না), আর ws-কেও `wss` লাগবে (N-২) |
| N-২ | ws-রাস্তা: সরাসরি `:8090` পোর্ট, নাকি ৪৪৩-এ `proxy_wstunnel` | (a) পোর্ট (b) reverse proxy | **(b) — সিদ্ধান্ত নয়, এখন বাধ্যতামূলক**: https-অ্যাডমিন পেজ থেকে `ws://` মিক্সড-কনটেন্টে ব্লক হয়, তাই `wss://…/ws` → `127.0.0.1:8090` রিলে লাগবে (`LoadModule proxy_wstunnel_module` এখন বন্ধ — মাপা)। ফোনও একই রাস্তা ধরলে নতুন পোর্ট ফায়ারওয়েলে খোলার দরকার নেই |
| N-৩ | `password_plain` কলাম মুছে ফেলা, নাকি NULL করে রাখা | (a) NULL (b) DROP | **(a)** — পুরোনো অ্যাডমিন-UI যা কলাম ছোঁয় তা ভাঙবে না |
| N-৪ | মোছে ফেলা বার্তা admin অডিটে থাকবে? | (a) soft-delete + mask (b) হার্ড-delete | **(a)** — মাদ্রাসার অফিস-রেকর্ডে "কে কী বলেছিল" জিজ্ঞাসার উত্তর থাকে |
| N-৫ | Retention | ৯০/১৮০/৩৬৫ দিন | **১৮০ দিন**, প্রতি-মাদ্রাসা ফাইলে কনফিগ-যোগ্য (`PLAN-MULTI-MADRASA.md` §3.1-এর নীতি) |
| N-৬ | চ্যাটের টোকেন মেয়াদ | ৬০ দিন (আজ) / ৩০ / ৭ | **৩০ দিন** + প্রতি-ডিভাইস revoke (F3) |
| N-৭ | ভিডিও ও গ্রুপ এই LAN-পর্যায়ে করব? | (a) শুধু অডিও (b) অডিও+ভিডিও (c) +গ্রুপ | **(c) — ব্যবহারকারী ২০২৬-১১-০২-এ গ্রুপ + ভিডিও + ফাইল চেয়েছেন** → P৬/P৮-P১১ স্কোপে; শুধু **SFU ছাড়া mesh-সীমা** মেনে নেওয়া (R-১৬) |
| N-১৩ | অ্যাডমিন ইনবক্স কি শিক্ষকদের ১-to-১ বার্তা দেখাবে? | (a) সব (b) গ্রুপ-কনটেন্ট + ১-to-১ কেবল মেটাডেটা (c) per-conv `auditable` (d) সবই লুকানো | **(b) — ২০২৬-১১-০২ সিদ্ধান্ত, কোডে প্রয়োগ**। direct কথোপকথনের `body` **কুয়েরিতেই আনা হয় না** (`CASE WHEN kind=\'group\'` / `NULL AS body`), পাতায় "••• ব্যক্তিগত বার্তা" + নোটিস ব্যানার; প্রেরক-নাম/সময়/seq/মোছা-চিহ্ন থাকে। গেট A8/A8b/A9: মার্কার থ্রেড ও তালিকা কোথাও মেলেনি |
| N-৮ | গ্রুপ কে খুলতে পারবে? | (a) শুধু admin (b) admin + শিক্ষক (c) সবাই link-join | **(b)** — শিক্ষক নিজ ক্লাস/বিষয়ের গ্রুপ খুলতে পারেন; join-by-code নয় (অনাকাঙ্ক্ষিত সদস্য ঠেকাতে ইনভাইট-টোকেন মেয়াদ+সীমা, `_invite_lib.php` নকশা) |
| N-৯ | গ্রুপের হিস্ট্রি দৃশ্যতা | (a) নতুন সদস্য সব পাবে (b) যোগ দেওয়ার পর থেকে (c) owner-ই প্রতি-গ্রুপ ঠিক করবে | **(c), ডিফল্ট (b)** — "অফিস-রেকর্ড" গ্রুপে (a), "শিক্ষক বোর্ডে" (b); `conversation_members.joined_at`/`left_at` এটাই ট্র্যাক করে |
| N-১০ | গ্রুপে কেউ বের/উলটানো হলে তার পাঠানো বার্তা | (a) থাকে (b) ম্যাস্ক হয় | **(a)** — মাদ্রাসার অফিস-রেকর্ড অটুট থাকে; `deleted_at` নীতির (N-৪) সঙ্গে সামঞ্জস্য |
| N-১১ | গ্রুপ কলের সীমা এই ধাপে | (a) mesh ৪ (b) mesh ৪ + "ভিডিও এক, অডিও সবাই" ৮ (c) SFU (mediasoup) এখনই | **(b)** — (c) Node-এ আলাদা প্রসেস + PC-র CPU/জটিলতা; ৮+ জন প্রয়োজন হলে তখন আলাদা সিদ্ধান্ত |
| N-১২ | ফাইল-সাইজ/ধরন/কোটা | (a) ১০ MB সব জায়গায় (b) direct ২৫ MB, group ১০ MB, মোট কোটা ১০ GB (c) অসীম | **(b)** — PHP সীমা (২৫৬M) আটকাবে না, তাই **আমাদের নিজের সীমাই একমাত্র সীমা**; retention ১৮০ দিন (N-৫) + `admin/chat_files.php`-এ ডিস্ক-বার |

---

## ৯. যা মাপা হয়েছে, আর যা এখনো অ-যাচাই

**মাপা (এই পিসিতে প্রকৃত কমান্ড/ফাইল-রিড):** Node `v24.18.0` • PHP `7.4.33` • Flutter `3.47.5` / Dart `3.13.4` • PHP `upload_max_filesize=256M`, `post_max_size=256M`, `memory_limit=512M`, `max_execution_time=0`, `max_file_uploads=20` • Apache `:80`/`:443`/`:3306` LISTENING, `mod_ssl` চালু, `mod_proxy_wstunnel` **বন্ধ** • `server/uploads` = **১.০ KB** (প্রায় খালি), D: ডিস্কে **১৬২ GB ফাঁকা** • `test/`-এ ৪৪টি ফাইল • `pubspec.yaml:8-28`-এ socket/webrtc/firebase **নেই** (`file_picker ^12.3.0`, `crypto ^3.0.7`, `archive` **আছে** → ফাইল-ট্রান্সফারে নতুন প্যাকেজ প্রায় লাগে না) • Manifest-এ mic/notification permission **নেই** • `lib/`-এর সব "message" ম্যাচ কেবল sync-result বার্তা (chat নয়) • `file_sha256` ডেডাপ-স্তম্ভ ইতিমধ্যে আছে (`database_helper.dart:598,622,641,676`) • বিদ্যমান আপলোদ-ক্যাপ: `push_doc.php:38` ১০ MB, `push_teacher_doc.php:36` ১০/৫ MB

**অ-যাচাই (কোড লেখার আগে ৩০ মিনিটে মেপে নিতে হবে):**
1. **T-৮ mDNS** — Android LAN-এ WebRTC candidate `.local` নামে আসে; নাটাইভ resolve হয় কিনা দুই ফোনে প্রমাণ করতে হবে (P৪-এর gate)।
2. **`ws_auth.php` লেটেন্সি** — কানেক্টপ্রতি ১ HTTP round-trip; ws-এর উপর `wss` proxy হ্যান্ডশেক PC-র Apache-তে চলবে কিনা।
3. **ROM ব্যাকগ্রাউন্ড পলিসি** — অফিসের আসল ফোন-মডেল তালিকা (`sync_log.device_manufacturer`-তে এখনো ডেটা জমছে, কমিট `6f60abd`/`cb76a0a`) — **P৫ শুরু করার আগে এই তালিকা দিয়েই T-১০ ম্যাট্রিক্স ঠিক করতে হবে**।
4. **Wi-Fi multicast/broadcast** — R-৪-এর auto-discovery AP-আইসোলেশন থাকা router-ে চলবে কিনা।
5. **token revoke UI** — `admin/users.php`-তে এখন কী আছে পড়ে দেখা (F৩-এর স্কপ ঠিক করতে)।
6. **AP-আইসোলেশন** — অফিসের রাউটার/হটস্পট কি ফোন↔ফোন সরাসরি_traffic দিতে দেয়? (P2P mesh ও P১১ DataChannel দুটোরই শর্ত; না দিলে সব রিলে অ্যাডমিন PC দিয়ে)। ৫ মি.সে.-র স্ক্রিপ্ট-টেস্টেই মেপে নেওয়া যায়।
7. **mesh-আসল ছাদ** — ৪ জনে অডিও, ৬ জনে "ভিডিও এক, অডিও সবাই" — আসল ফোনে আসল রাউটারে মাপা (T-১৯)। N-১১-এর `(b)` এই মাপের উপরই দাঁড়ায়।
8. **DataChannel থ্রুপুট** — LAN-এ ৫০ MB ফাইল সত্যিই ≤২ মিনিটে যায় কিনা (P১১-এর আগে ১০ লাইনের টেস্ট)।

---

## ১০. আগামী ৫ দিনে যা করা যায় (প্রস্তাবিত শুরু)

1. **দিন ১:** F1 (HTTPS + `network_security_config`-এ bundled cert) + `smoke-test.ps1`-এ "https ping 200" টেস্ট → `flutter analyze`/`flutter test` ৪৪/৪৪ পাস।
2. **দিন ২:** F4 লগইন-থ্রোটল + F3 প্রত্যাখ্যান; `schema.sql`-এ ৬টি নতুন টেবিল + `deploy-server.ps1` দিয়ে ডিপ্লয় + `php -l` সব নতুন ফাইলে।
3. **দিন ৩:** P১ ব্যাকএন্ড — `conversations_open.php`, `messages_send.php`, `messages_pull.php` (curl দিয়েই T-১,T-২,T-৫ চেক)।
4. **দিন ৪:** P১ Dart — `chat_service.dart` (polling `MessageSource`) + SQLite v+1 + দুইটি স্ক্রিন।
5. **দিন ৫:** দুই ফোনে ম্যানুয়াল রাউন্ড + `PLAN`-এ "সম্পন্ন" ঘোষণার আগে P২-এর সিদ্ধান্ত নিতে **আপনাকে দেখানো** যে polling-চ্যাট ব্যবহার করে কেমন লাগছে।
6. **দিন ৬-৭ (সমান্তরাল, ঝুঁকিমুক্ত):** F9 `stream_multipart.dart` — এটি আলাদা PR-এই পুরোনো সিঙ্ক-আপলোদকেও দ্রুত ও মেমোরি-নিরাপদ করে, চ্যাট-ফিচারের উপর নির্ভরশীল নয়।

> **স্কোপ-প্রমাণ টিকানো:** এই ফাইলের §০-এর ৬টি স্কোপ-আইটেম → §৪.৬ (জোড়া), §৪.৭ (গ্রুপ + গ্রুপ কল), §৪.৮ (ফাইল), §৫ P০-P১১ (বিল্ড ক্রম), §৬ T-১–T-১৯ (চেক), §৮ N-১–N-১২ (আপনার সিদ্ধান্ত)।

---

## ১১. P১ যা তৈরি হলো, আর কোড-চলাকালীন যা ধরা পড়লো (২০২৬-১১-০২)

### ১১.১ তৈরি-হওয়া (সব `server/`-এ লেখা, ওয়েবরুটে সাম্য-যাচাইকৃত)

| স্তর | ফাইল | কী |
|---|---|---|
| MySQL | `server/schema.sql` ১২–১৫ | `conversations` (direct/group), `conversation_members` (`visible_from_seq`, `left_at`), `messages` (`seq`, `client_msg_id` ইউনিক), `conversation_reads` — **idempotent, শুধু additive** |
| PHP | `server/api/_chat_lib.php` | সদস্যপদ-যাচাই (`chat_membership` → `403 NOT_MEMBER`), `chat_next_seq` (`SELECT … FOR UPDATE`), জোড়া-নরমালাইজেশন, presence, সিস্টেম-বার্তা |
| PHP | `server/api/{conversations_open,conversations_list,messages_send,messages_pull,messages_read,group_create,group_members,chat_users}.php` | ৮টি টোকেন-গার্ডেড এন্ডপয়েন্ট |
| SQLite | `lib/db/database_helper.dart` **v21 → v22** | `chat_conversations`, `chat_messages` (`pending`/`server_seq`/`send_error`), `chat_peers`, `chat_state` + ২ ইনডেক্স; `_upgradeToV22` কেবল যোগ করে |
| Dart | `lib/db/chat_dao.dart`, `lib/models/chat_models.dart`, `lib/services/chat_service.dart`, `lib/providers/chat_provider.dart` | অফলাইন-ফার্স্ট কিউ + `MessageSource` অ্যাবস্ট্রাকশন (`PollingMessageSource`, পরে `WsSource`) |
| Dart UI | `lib/screens/{chat_list_screen,chat_thread_screen}.dart`, `lib/widgets/{online_dot,contact_picker_sheet}.dart` | তালিকা/গ্রুপ-তৈরি/সদস্য-যোগ, বার্তা-বাবল + "আবার পাঠান"; নেভিগেশন: ListScreen → ⋮ → **"বার্তা ও কল (অফিস নেটওয়ার্ক)"** |
| টুল | `tool/chat-test-users.php`, `tool/chat-smoke.php` | গেট-সি চালাতে: `php tool/chat-test-users.php` → `extra` → `php tool/chat-smoke.php` → `--cleanup` |

### ১১.২ চেক-ফলাফল (আসল মাপ, অনুমান নয়)

* **P১ `tool/chat-smoke.php` → ২১/২১ পাস**: 401 NO_TOKEN, 403 NOT_MEMBER, 400 EMPTY_BODY/TOO_LONG/ARGS, seq মনোটোনিক, `client_msg_id` dedupe (DB-তে ১ সারি), non-member পুল = ০, N-৯ দৃশ্যতা (যোগ-আগের বার্তা দেখায় না), owner-উত্তরাধিকার, তালিকার প্রিভিউ/unread।
* **P২ `node tool/realtime-check.js` → ১২/১২ পাস**: auth+ready, presence যোগ/বিয়োগ, **বার্তা-নোটিশ ৫২–৪০৬ মি.সে.** (৫ নমুনা; পোলিং ৪০০০ মি.সে.), typing রিলে, `NOT_MEMBER`, tail কার্সর, `/health`, **R১১ কল-সিগন্যাল A→B (`to` বজায়)** ও **R১২ নন-সদস্য C সিগন্যাল পায় না**।
* **F৪ `tool/throttle-check.php` → ৯/৯ পাস**: ৫ ভুল → ৪০১, ৬ষ্ঠ → **429 LOCKED**, ভিন্ন অ্যাকাউন্ট একই IP-তে লক হয় না, হিসাব মুছলে আবার ৪০১।
* **P৩ `tool/admin-inbox-check.php` → ১১/১১ পাস**: teacher ইনবক্স দেখে না, admin-এ গ্রুপ-বার্তা **এস্কেপড** (raw `<img onerror>` নেই — XSS বন্ধ), CSRF-বিহীন POST → 400, এতিম-পার্জ (F11) → ০, **N-১৩: ১-to-১ বার্তার মার্কার থ্রেড ও তালিকা—কোথাও মেলেনি**, প্রেরক/সময় (মেটাডেটা) আছে।
* **P৪ `tool/call-check.php` → ১৫/১৫ পাস**: 401/403 NOT_MEMBER/গ্রুপ-কল 400/রূপান্তর-মানচিত্র (400 BAD_TRANSITION)/চূড়ান্ত-পরে 409/ডুপ-ইভেন্ট dedupe/ALREADY_CALLING ও CALLEE_BUSY 409/রিং-টাইমআউট স্বয়ংক্রিয় `missed`/`duration_s` সার্ভার-ঘড়িতে (২ সে.)/`call_events` অডিট/F12 ক্যাসকেড-ক্লিনআপ। **স্টেট-যন্ত্র: `test/call_state_machine_test.dart` ১৬/১৬**।
* `flutter analyze` → **০ issue** • `flutter test` → **৩২৩ পাস, ১ স্কিপ, ১ ফেল** (সেই ১টি **আগে-থেকে-আনা**, §১১.৩ R-৭; স্কিপটি বিদ্যমান) • `php -l` → চ্যাট/কলের ১৫টি PHP ফাইল + অ্যাডমিন পাতা + ৪টি টুল—সব পরিষ্কার • ওয়েবরুট-সাম্য: `server/api/*` ↔ `api/*`, `server/admin/*` ↔ `admin/*` **হুবহু মিল** • পরীক্ষার ডেটা **শূন্যে ফেরত** (`test_users_left=0 conversations=0 orphans=0 messages=0 login_attempts=0 call_sessions=0 call_events=0`), আসল ডেটা অক্ষত (users ৭ / students ৪২৩৮ / teachers ২০৯ / attendance ১৮৭)।
* নতুন ধরা-পড়া (টেস্ট-কাঠামো): `markTestSkipped()` কল করার পরেও টেস্ট-বডি **চলতে থাকে** — তাই সার্ভার/ফাইল না-থাকলে `return` দিতে হয়; না দিলে "স্কিপ" হওয়ার জায়গায় ফেল করে (এই সংস্করণে ঠিক করা)।

### ১১.৩ কোড লিখতে গিয়ে যে ৭টি জিনিস ধরা পড়লো

| # | ফলাফল | অবস্থা |
|---|---|---|
| R-১ | `chat_open_direct`-এ `bind_param` প্লেসহোল্ডার ৫ বনাম ৪ → প্রতি direct-চ্যাট খোলায় এক্সসেপশন | ✅ ঠিক করা (গেটে ফেল করে ধরেছিল) |
| R-২ | `visible_from_seq` ফিল্টার `>=` ছিল → নতুন সদস্য **যোগ-আগের** শেষ বার্তাও দেখত (N-৯ লঙ্ঘন) | ✅ strict `>` করা; গেট T8.3 এখন এটাই মাপে |
| R-৩ | `messages_read.php` রিকোয়েস্ট-মান ফেরত দিচ্ছিল, স্টোর-মান নয় (`GREATEST` ঠিক ছিল, রেসপন্স বিভ্রান্তিকর) | ✅ স্টোর-মান পড়া হয় |
| R-৪ | **F10:** `api/.htaccess` ওয়েব-কনটেক্সটে `upload_max_filesize 12M` — আগের §৪.৮-এর "২৫৬M" মাপটি **CLI php.ini-র** ছিল। N-১২-এর direct ২৫ MB তাই **আজ অসম্ভব** | ⚠️ P৭-এর আগে সিদ্ধান্ত: `.htaccess`-এ override বা endpoint-ভিত্তিক ফোল্ডার-লিমিট |
| R-৫ | **F11:** `users` ডিলিটে **group** conversation এতিম থাকে (`user_a/user_b` NULL, `created_by` SET NULL) — members/messages চলে যায়, conv-সারি থেকে যায় | ⚠️ অ্যাডমিন-প্যানেল "ইউজার মুছুন"-এর সঙ্গে orphan-purge দরকার (P৩-তে); টুলে সাময়িক purge বসানো হয়েছে |
| R-৬ | `INSERT … ON CONFLICT DO UPDATE` (UPSERT) SQLite **3.24+** লাগে; Android 9-এ 3.19 | ✅ DAO থেকে সরানো হয়েছে (`INSERT OR REPLACE` + পড়া-তারপর-লেখা) |
| R-৭ | **আগে-থেকে-আনা ফেল:** `test/app_update_test.dart` "ডিফল্ট সার্ভার-URL" প্রত্যাশা `…/dakhila_camera`, কিন্তু working tree-এর অ-কমিট করা পরিবর্তনে কোডে `…/Jamiatussunnah_apps` | ❗ **আমার নয়** (`git show HEAD:lib/models/sync_models.dart` = পুরোনো নাম) — আপনার ইন-ফ্লাইট কাজ; ছোঁয়া হয়নি |

### ১১.৪ এখন বাকি (P১ → P২ যাচ্ছে তো)

1. **P০ — F৪ ✅ বসে গেছে** (লগইন-থ্রোটল, ৯/৯ গেট) আর **F৬-এর ইনস্টলার স্ক্রিপ্ট লেখা** (`tool/install-realtime-service.ps1`, চালাইনি)। **বাকি দুটি আপনার সিদ্ধান্ত/অনুমোদন চেয়ে থামানো:** F1 HTTPS/wss (Apache `httpd-ssl` + `mod_proxy_wstunnel` + রিস্টার্ট — এই পিসিতে আরও ২০+ মাদ্রাসা সাইট চলছে) ও F2 `PASSWORD_STORAGE='plain'` বন্ধ করা (অ্যাডমিন-প্যানেলের "পাসওয়ার্ড দেখানো" আচরণ বদলায়)।
2. **P২** — `tool/realtime-server/server.js` + `WsSource` (একই UI-তে), typing/read receipt realtime, প্রকৃত presence।
3. **P৩** — `admin/messages.php` ইনবক্স (`_guard.php` + htmlspecialchars — চ্যাট-বডি raw থাকে, গেট T6-এ প্রমাণিত) + F11 orphan-purge।
4. **P৭** — ফাইল ট্রান্সফার: **R-৪ (.htaccess 12M) সমাধান ছাড়া শুরু করা যাবে না**।
5. বিল্ড: এই পরিবর্তনগুলো APK-তে যেতে `tool/build-apk.ps1` (বিল্ড-নম্বর +1 নিজে বাড়ায়) — সরাসরি `flutter build apk` ব্যবহার করবেন না (`BUILD_APK.md`)।



| অংশ | ফাইল | নীতি |
### ১১.৫ P২ — realtime WebSocket (তৈরি, মাপা ল্যাটেনসিসহ)

|---|---|---|
| সার্ভার | `tool/realtime-server/server.js` | **শূন্য-ডিপেন্ডেন্সি** (RFC 6455 হ্যান্ডশেক/ফ্রেম নিজেই) — `npm install` ছাড়াই PC বদলানো/অফলাইনে চলে। ws `0.0.0.0:8090` (LAN) + একই পোর্টে `GET /health` |
| অনুমোদন | `server/api/ws_auth.php` | Node **কিছুই অনুমান করে না** — কানেক্টে ও সাবস্ক্রাইবে PHP-তে জিজ্ঞেস করে (টোকেন হেডারে, URL-এ নয় — access-log লিক এড়ানো)। `NOT_MEMBER` গেটে প্রমাণিত |
| ডেটা | `server/api/realtime_tail.php` | **নোটিফিকেশন-বাস**: `{conv, seq, author, kind}` — **বার্তার body নেই**। Node টেইল-পোল করে (৪০০ মি.সে.), PHP-ই একমাত্র লেখক (§৪.১) |
| কী | `uploads/realtime.key` + `uploads/.htaccess`-এ `*.key` 403 | endpoint লুপব্যাক-only + কী-যাচাই; কী ফাইল PHP নিজেই তৈরি করে (গাং-চিকেন ভাঙতে Node প্রথম কলটি key-ছাড়াই করে) |
| অ্যাপ | `lib/services/ws_message_source.dart` | `dart:io WebSocket` (নতুন প্যাকেজ নেই); backoff ১/২/৫/১০/২০ সেকেন্ড, তারপর **auto-fallback পোলিং** + UI ব্যাজ "রিয়েলটাইম / ধীরগতি" |
| সিস্টেম-তদারকি (F6) | `tool/install-realtime-service.ps1` | Task Scheduler + ফায়ারওয়েল (শুধু `192.168.100.0/24`, `192.168.137.0/24`) + `/health` যাচাই — **লিখেছি, চালাইনি** (F6: সিস্টেম-পরিবর্তন, আপনার অনুমোদন) |

**গেট (রিয়েল সার্ভারের বিরুদ্ধে, `node tool/realtime-check.js`):** R1 health • R2/R3 auth+ready (user_id + conversation-তালিকা) • R4 presence-স্ন্যাপশট • R5 REST-এ conv খোলা • **R6 ৫ বার্তার ল্যাটেনসি ৬৬–২৯৩ মি.সে.** (পোলিং ৪০০০ মি.সে.) • R7 typing রিলে • R8 C-র subscribe → `NOT_MEMBER` • R9 ডিসকানেক্টে presence কমে • R10 tail কার্সর এগোয়। Dart ক্লায়েন্টের বিরুদ্ধেও একটি লাইভ টেস্ট `test/chat_realtime_test.dart`-এ (সার্ভার বন্ধ থাকলে skip)।

**P২-তে যা ধরা পড়লো:** (১) `realtime.key`-র পাথ দ্বিধা — PHP লেখে **ওয়েবরুটের** `uploads/`-এ (রিপো-রুটই ওয়েবরুট), Node ভুলে `server/uploads/` খুঁজছিল → ঠিক; (২) কী-ফাইল না-থাকলে Node-এর টেইল লুপ একেবারেই থেমে যেত (PHP-ই ফাইল বানায়) → key-ছাড়া প্রথম কল বসানো; (৩) চেক-স্ক্রিপ্টে presence race (A-র নিজের স্ন্যাপশট আগে আসে) — গেটের ভুল, সার্ভারের না; (৪) `urlForServer('not a url')` ভুল-হোস্ট দিচ্ছিল → হোস্ট ভ্যালিডেশন যোগ (খালি → provider পোলিংয়ে ফেরে)।

**কলের (P৪) জন্য প্রস্তুত:** সার্ভারে ইতিমধ্যে `signal` রিলে (`{type:'signal', conv, call_id, to, event, payload}`) আছে — SDP/ICE/RIN বাতিল রিলে করতে সার্ভারে নতুন কিছু যোগ করতে হবে না, শুধু অ্যাপ+অ্যাডমিন-পেজ।





### ১১.৬ P৩ — অ্যাডমিন ইনবক্স / অডিট (তৈরি, গেট-যাচাই)

| অংশ | ফাইল | নীতি |
|---|---|---|
| পাতা | `server/admin/messages.php` | `require_admin_panel()` (শুধু **admin** role) · সব আউটপুট `h()` · POST-এ `csrf_verify()` · nav-এ `'messages.php' => 'বার্তা লগ'` |
| কী দেখায় | — | তালিকা (ধরন/শিরোনাম/সদস্য/প্রিভিউ/seq) · থ্রেড দৃশ্য (seq, প্রেরক, kind, মোছা-চিহ্ন, `left_at`) · **রিয়েলটাইম সার্ভারের স্ট্যাটাস** (`:8090/health` থেকে সকেট/ইউজার/আপটাইম — F6 দৃশ্যমানতা) |
| অ্যাকশন | — | **এতিম পার্জ (F11)** — সদস্য-নেই conversation মুছে ফেলা; **রিটেনশন পার্জ (N-৫)** — ১৮০ দিন+ বার্তা (দিন-ইনপুট ৩০–৩৬৫০)। দুটোই CSRF-সহ, confirm-সহ |
| গেট | `tool/admin-inbox-check.php` | — **৬/৬ পাস**: A1 conv খোলা · A2 এতিম তৈরি · **A3 teacher ইনবক্স/বার্তা দেখে না** · **A5 বার্তা এস্কেপড (`&lt;img … onerror`), raw `<img>` নেই — XSS বন্ধ** · A6 CSRF-বিহীন POST → 400 · A7 এতিম-পার্জ → ০ এতিম। শেষে `CLEANUP users=7 conversations=0 messages=0` (আসল ডেটা অক্ষত) |

**F11 এখন বন্ধ** (পার্জ-বোতাম + গেট) — তবে স্বয়ংক্রিয় নয়; `users.php`-ইউজার-ডিলিটের সঙ্গে যুক্ত করা P৩b-তে (অথবা প্রতি-দিনের ক্রন)।
**গোপনীয়তা-নীতি (N-১৩ ✅ প্রয়োগ):** অ্যাডমিন ইনবক্স **গ্রুপের বার্তার কনটেন্ট** দেখায়, **১-to-১-এর কেবল মেটাডেটা** (প্রেরক/সময়/seq/মোছা-চিহ্ন) — direct বার্তার `body` কুয়েরিতেই আনা হয় না, তাই পাতা/লগ/স্ক্রিনশটেও ব্যক্তিগত কথা পড়ে না।


### ১১.৭ P৪ — অ্যাপ↔অ্যাপ অডিও কল (তৈরি; স্টেট ও সিগন্যাল মাপা, অডিও-লপ এখনো অ-যাচাই)

| অংশ | ফাইল | নীতি / যা মাপা হলো |
|---|---|---|
| স্টেট-যন্ত্র | `lib/models/call_models.dart` | খাঁটি Dart (`flutter_webrtc`-নিরপেক্ষ) — ৫ ফেজ, ৭ এন্ড-রন; দেরি-আসা/ডুপ/ক্রম-বহির্ভূত সিগন্যাল উপেক্ষা + `ignoredSignals` কাউন্ট। **টেস্ট: ১৬/১৬ পাস** (`test/call_state_machine_test.dart`) |
| মিডিয়া+সিগন্যাল | `lib/services/call_service.dart` | `flutter_webrtc 1.6.3` + `permission_handler 13.0.2` (`pubspec.yaml:29-30`)। **LAN-only ICE: `iceServers: []`** (STUN/TURN নেই — স্কোপ §২)। offer/answer/ice/ring/accept/busy/hangup ws- দিয়ে, রেকর্ড PHP- দিয়ে |
| ব্যাকএন্ড | `server/api/{call_create,call_state}.php`, `server/api/_call_lib.php` | রূপান্তর-মানচিত্র সার্ভার-সাইড (`ringing → active/declined/missed/canceled/failed`, `active → ended/failed`); `duration_s` সার্ভার-ঘড়িতে; **রিং-টাইমআউট ৪৫ সে. ও সর্বোচ্চ ১ ঘণ্টা স্বয়ংক্রিয় এক্সপায়ার** (ক্র্যাশ-করা `active` যেন ইউজারকে স্থায়ী BUSY না করে)। **গেট ১৫/১৫ পাস** (`tool/call-check.php`) |
| সিগন্যাল রিলে | `tool/realtime-server/server.js` | Node সিগন্যাল **বোঝে না** — শুধু conv-সদস্যদের পাশে পৌঁছে দেয়; **গেট R১১ (A→B পৌঁছালো, `to` বজায়) ও R১২ (নন-সদস্য C পেলো না)** পাস |
| Permission | `lib/utils/permission_helper.dart`, `AndroidManifest.xml:13-21` | F৫ বন্ধ: `RECORD_AUDIO` + `MODIFY_AUDIO_SETTINGS` + `WAKE_LOCK` + `BLUETOOTH_CONNECT`; মাইক না দিলে নীরব ক্র্যাশের বদলে বাংলা ব্যাখ্যা + সেটিংস-লিংক |
| UI | `lib/screens/call_screen.dart`, chat_thread-এ কল বোতাম, ChatListScreen-এ ইনকামিং-রিং লিসনার | গ্রুপে বোতাম নিষ্ক্রিয় + কারণ ("P৯/P১০"); রিয়েলটাইম বন্ধ থাকলে স্ন্যাকবারে চালানোর কমান্ড দেখায় |

**F১২ (নতুন গর্ত, ধরা পড়ার সাথে সাথেই বন্ধ):** `call_events`-এ `call_id`-র FK ছিল না → `users`/`call_sessions` মোছা হলে ইভেন্ট এতিম জমত (F১১-এরই পুনরাবৃত্তি)। `ALTER TABLE … ADD CONSTRAINT fk_ev_call … ON DELETE CASCADE` প্রয়োগ + `schema.sql`-এ যুক্ত; গেট K১৩-এ প্রমাণ (ক্লিনআপে `call_rows=0 orphans=0`)।

**⚠️ যা এখনো যাচাই হয়নি (সৎভাবে খোলা):** আসল **অডিও রোড** (দুই ফোনে একে অপরকে শোনা, ইকো, হেডসেট-সুইচ) — এই পিসিতে ফোন/মাইক-স্পিকার জোড়া নেই, তাই টেস্ট করা যায়নি। LAN-এ mDNS-candidate সত্যিই resolve হয় কি না সেটিও (T-৮) সেই ম্যানুয়াল রাউন্ডেই মেপে দেখতে হবে। ম্যানুয়াল চেকলিস্ট:

1. PC: `node tool/realtime-server/server.js --api-base http://127.0.0.1/Jamiatussunnah_apps`
2. দুই ফোনে **দুই ভিন্ন শিক্ষক-অ্যাকাউন্টে** লগইন (একই Wi-Fi), Settings → সংযোগ পরীক্ষা ✅
3. ফোন-A: ListScreen → ⋮ → বার্তা ও কল → ১-to-১ → শিক্ষক বেছে → থ্রেড → 📞
4. ফোন-B: রিং-স্ক্রিন আসে? → **ধরুন** → ২০ সেকেন্ড কথা বলুন (ইকো/ভলিউম দেখুন) → হ্যাংআপ
5. `SELECT state, duration_s, end_reason FROM call_sessions ORDER BY started_at DESC LIMIT 3;` → `ended`, `duration_s ≥ ২০`
6. ব্যস্ত-পরীক্ষা: B কলে থাকতে A আরেকজনকে ডাকলে `CALLEE_BUSY`/`ALREADY_CALLING`
7. অডিও না এলে: `adb logcat -s webrtc` + `machine.ignoredSignals` (স্ক্রিনে দেখায়) → সম্ভাব্য কারণ AP-আইসোলেশন (§৯ আইটেম ৬)

**P৪-এর পরে কী:** P৩b (অ্যাডমিন-ব্রাউজার↔ফোন কল — ব্রাউজার `getUserMedia`/`RTCPeerConnection` ~১৫০ লাইন `rtc.js`, F1 HTTPS লাগবে), P৬ ভিডিও, P৯/P১০ গ্রুপ কল, P৫ ব্যাকগ্রাউন্ড রিং, P৭ ফাইল (F১০ আগে)।

### ১১.৮ P৪-সংস্কার — "কল দিলে অন্য মোবাইলে কোনো একশন হয় না" (নিদান + ফিক্স, ২০২৬-১১-০২ সন্ধ্যা)

**লক্ষণ (দুই ফোনে ফিল্ড-টেস্ট):** বার্তা চলছে; 📞 চাপলে কলার-পাশে "ডাকা হচ্ছে…" ঝুলে থাকে, ওপাশের ফোনে **কোনো রিং-স্ক্রিনই ওঠে না**।

**মাপা প্রমাণ (ফিক্সের আগে):**

| উৎস | যা মিললো |
|---|---|
| `call_sessions` (৬ সারি) | `ringing`→**মিসড/`ring_timeout`** ৪টি, একটি `ringing` আটকে, একটি `canceled` — অর্থাৎ `call_create.php` সবসময় সফল (REST `:80` চলে), কিন্তু কোনো `accept` নেই → ক্যালির UI-ই সিগন্যাল পায়নি |
| রিয়েলটাইম লগ | `AUTH_OK 075d3a50 convs=1` বনাম `convs=2`, `sockets=2` — দুই ফোনের **সাবস্ক্রাইব-সেট আলাদা**; পরে খোলা কথোপকথন কারও সকেটেই ছিল না |

**চারটি মূল কারণ (সবই গাঁথনিক, কোনোটিই "মাইক/নেটওয়ার্ক" নয়):**

1. **ওয়ারিং স্ক্রিনের ভেতরে আটকা** — `chat.addSignalHandler(calls.handleSignal)` + `attachSource` + `meId` শুধু `CallScreen._bootstrap()`-এ বাঁধা ছিল। ক্যালির CallScreen খোলা না-পর্যন্ত `ring` **কেউ শুনতই না** → ফেজ কখনো `incomingRinging` হতো না।
2. **নতুন কথোপকথনে সাবস্ক্রাইবার শূন্য** — Node-এর signal রিলে `if (st.convs.has(conv))`-এর ভেতরে ছিল, আর `st.convs` পূরণ হয় **কানেক্ট-সময়** `ws_auth.php`-এর `conversations[]` থেকে। কথোপকথন কানেক্টের পর খুললে (ফোনের বাস্তব ক্রম এটাই) রিলে নীরবে ড্রপ হতো; `to` ফিল্ডও সম্পূর্ণ উপেক্ষিত।
3. **রিং getUserMedia-র পেছনে** — `place()`-এ প্রথমে `await _initPeer()` (মাইক খোলা), তারপর `ring`। মাইক দেরি/ব্যর্থ হলে ক্যালি বঞ্চিত, আর চারপাশে `try/catch` না থাকায় ব্যর্থতা **নীরবে** ঝুলে থাকত।
4. **রিং UI এক পাতায় বন্দী** — রিং-স্ক্রিন শুধু `ChatListScreen`-এর লিসনার থেকে উঠত; থ্রেড/সেটিংস/অন্য পাতায় বসে থাকলে কিছুই দেখাত না।

**ফিক্স (ফাইল-ধরে):**

| অংশ | ফাইল | যা বদলালো |
|---|---|---|
| অ্যাপ-স্তর ওয়ারিং | `lib/widgets/call_host.dart` (নতুন), `lib/main.dart` | `CallHost` MultiProvider-এর নিচে MaterialApp-এর ওপরে — `handleSignal` হ্যান্ডলার, ট্রান্সপোর্ট-পরিবর্তনে পুনরায় `attachSource` (identical-চেক), `meId` বসায়, আর `rootNavigatorKey` দিয়ে **যেকোনো পাতার ওপরে** CallScreen তোলে। `CallScreen` এখন শুধু উপস্থাপনা (দ্বৈত-হ্যান্ডলার এড়াতে তার নিজের `addSignalHandler` সরানো হয়েছে; `ChatListScreen`-এর রিং-লিসনারও সরানো — দুই জায়গা থেকে একই রুট উঠত) |
| সিগন্যাল রাউটিং | `tool/realtime-server/server.js` | নতুন `verifyConv()` (প্রেরকের সদস্যপদ **PHP-তেই** জিজ্ঞেস করে, সকেট-ক্যাশে রাখে, auto-join করে) ও `relaySignal()` (`to` থাকলে শুধু সেই ইউজারের সব সকেটে, `to`-র সদস্যপদ PHP-তে যাচাই; না-পেলে প্রেরককে **`signal:undelivered`**)। `ws_auth.php`-তে `conversation_id` দিলে এখন `members[]`-ও ফেরে (সদস্য-সিদ্ধান্ত PHP-তেই, §৪.১) |
| রিং-আগে + ত্রুটি-বার্তা | `lib/services/call_service.dart` | `place()`: `ring` **প্রথমে**, তারপর `_initPeer()`/`_makeOffer()` `try/catch`-এ → ব্যর্থতায় বাংলা `lastError`, ওপাশে `cancel`, রেকর্ডে `failed`। `offer`/`answer` এখন `_applyRemote()`-এর মধ্য দিয়ে (rimote SDP বসানোর আগে-আসা ICE প্রার্থী `_pendingIce`-তে ধরে পরে ফ্লাশ — WebRTC রিমোট SDP ছাড়া `addCandidate` নেয় না, আর ক্যালির মাইক-অনুমতির আগে `getUserMedia` ডাকা হয় না)। `undelivered` সিগন্যাল → "কল পৌঁছায়নি" বার্তা (রিং টাইমআউটই থামায়) |
| ক্লায়েন্ট-ছাঁকনি | `lib/services/ws_message_source.dart` | `myUserId` এখনো খালি হলে `to`-ছাঁকনি প্রয়োগ হয় না (হারানোর বদলে ডুপ-প্রসেস নিরাপদ — CallMachine ডুপ-ইনভাইট সামলায়), আর `signal:undelivered` ফ্রেমটিকে `event: undelivered` সিগন্যাল হিসেবে ঢালা হয় |

**চেক (সবুজ, মাপা):**

* `node tool/realtime-check.js` → **১৫/১৫ পাস**। নতুন তিনটি গেট ঠিক এই বাগটি মাপে: **R১৩** কানেক্টের *পরে* খোলা কথোপকথনে (সাবস্ক্রাইবার ০) ring পৌঁছায় · **R১৪** নন-সদস্য প্রেরক → `NOT_MEMBER` (আগে নীরবে ড্রপ) · **R১৫** গন্তব্যের সকেট নেই → প্রেরক `signal:undelivered` পায়।
* `flutter test` → **৩২৭ পাস, ১ স্কিপ, ১ ফেল** (সেই ১টি আগে-থেকে-আনা `app_update_test`, §১১.৩)। নতুন `test/call_host_test.dart` **৪/৪** — অ্যাপ-স্তরের ওয়ারিং প্রমাণ: **কোনো CallScreen খোলা নয়** অবস্থায় `ring` → `incomingRinging` + রিং UI (পুরোনো কোডে এটি অর্থাৎ ব্যর্থ হতো), নিজের রিলে-করা সিগন্যাল উপেক্ষা, `undelivered`-এ বাংলা বার্তা, ব্যস্ত থাকলে দ্বিতীয় ডাক busy।
* `flutter analyze` → **০ issue** · `php -l server/api/ws_auth.php` → পরিষ্কার · ডেটা: টেস্ট-ইউজার মোছা হয়েছে (`test_users_left=0 orphans=0`), ফিল্ড-টেস্টের আসল ২ কথোপকথন/২০ বার্তা/৭ কল-রেকর্ড **অক্ষত** (users ৭ / students ৪২৩৮)।

**⚠️ ধরা পড়লো — ওয়েবরুট-সাম্য ভাঙছিল:** সম্পাদনা `server/api/`-এ হয়, কিন্তু Apache চলছে রুটের `api/`-কপি দিয়ে। গেট প্রথমে ৩টি ফেল করছিল কারণ `api/ws_auth.php`-তে `members[]`-ই ছিল না। `diff -rq api server/api` → এখন **হুবহু মিল**; প্রতিটি PHP-সম্পাদনার পর এই সাম্য-যাচাই বাধ্যতামূলক (§৬-এ চেক-আইটেম হিসেবে যুক্ত)।

**এখনো অ-যাচাই (সৎভাবে):** দুই ফোনে আসল **অডিও শোনা** — §১১.৭-এর ম্যানুয়াল চেকলিস্ট ধাপ ৪-ই বাকি (+54 APK-তে)। আর সীমাটাও একই: **ফোনের অ্যাপ বন্ধ/ব্যাকগ্রাউন্ডে হলে রিং শোনা যায় না** (FCM নেই — স্কোপ সিদ্ধান্ত; P৫ ব্যাকগ্রাউন্ড রিং)।

### ১১.৯ P২-সংস্কার + P৪-সংস্কার ২ — বার্তার লাইভ অ্যালার্ট, অটো-স্ক্রল, আর কলের "স্লো/শব্দ" (২০২৬-১১-০২ রাত)

ব্যবহারকারীর দুটি চাওয়া: **(১)** "ম্যাসেস এ্যালার্ট সিস্টেম: লাইভ এলার্ট হবে। এবং লাইভ স্ক্রিনে থাকলে অটো স্ক্রলিং হয়ে ইনকামিং ম্যাসেস শো করবে" · **(২)** "কল সিস্টেম: কথা দেরিতে আদান-প্রদান হয়। স্লো। এবং শব্দ হয়।"

#### ১১.৯.১ বার্তার লাইভ অ্যালার্ট (তিন স্তর, শূন্য নতুন প্লাগিন)

| স্তর | ফাইল | আচরণ |
|---|---|---|
| নেটিভ হেড-আপ নোটিফিকেশন | `MainActivity.kt` (`notifyMessage`/`notifPermission`/`requestNotifPermission`/`vibrate`), `AndroidManifest.xml` (`POST_NOTIFICATIONS`, `VIBRATE`), `lib/utils/alert_helper.dart` | চ্যানেল `dakhila_camera_messages` — **IMPORTANCE_HIGH** (না হলে টোস্ট-সাইলেন্ট), সিস্টেম-নোটিফিকেশন সুর + ভাইব্রেশন প্যাটার্ন, `setOnlyAlertOnce` (বার্স্টে শব্দ একবারই), একই `conv` আইডি = আপডেট (স্ট্যাক ভরে যায় না), ট্যাপে অ্যাপ খোলে |
| ইন-অ্যাপ লাইভ ব্যানার | `lib/widgets/message_alert_banner.dart` + `main.dart`-এ `MaterialApp.builder` | সব রুটের **ওপরে** ৬ সেকেন্ডের ব্যানার (শিরোনাম + প্রিভিউ + "খুলুন"); নোটিফিকেশন বন্ধ/অ-অনুমতির ফোনেও অ্যালার্ট চোখে পড়ে |
| সিদ্ধান্ত-স্তর | `ChatProvider.raiseAlerts()` (`lib/models/chat_models.dart`-এ `ChatAlert`) | **বাদ**：নিজের বার্তা, `system`, মোছা, অপেক্ষমাণ(pending), আর **যে কথোপকথন এখন স্ক্রিনে খোলা**; ২ সেকেন্ডের জানালার ভেতর একই conv-এর বার্তা একটি অ্যালার্টে মিশে "2টি নতুন বার্তা" দেখায়; নোটিফিকেশন ব্যর্থ হলে **ভাইব্রেশন ফলব্যাক** |

Android 13+ (API 33)-এ `POST_NOTIFICATIONS` রানটাইম-পারমিশন লাগে — বার্তা-পাতায় ঢুকলে **একবারই** চায় (`ensureAlertPermission` + `chatAlertAsked` ফ্ল্যাগ, pin-নাগ নয়)।

**অটো-স্ক্রল** (`chat_thread_screen.dart`): নিচে থাকলে নতুন বার্তায় ২৬০ms অ্যানিমেশনে শেষে নেমে যায়; ব্যবহারকারী **ওপরে উঠে পড়ছেন** জোর করে টানা হয় না (পড়া ভাঙে) — তার বদলে "Nটি নতুন ↓" পিল, চাপলেই শেষে যায়।

#### ১১.৯.২ কলের অডিও: "স্লো/শব্দ"-এর ধারণা-ভেদ ও যা বসানো হলো

**"শব্দ"-এর সবচেয়ে সম্ভাব্য উৎস (এই সেটআপে):** `speakerOn = true` **ডিফল্ট** ছিল — দুই ফোন একই ঘরে স্পিকারে থাকলে প্রতিধ্বনি (howl) হয়, আর WebRTC-র AEC সেটি দমিয়ে দিতে গিয়ে কথা টুকরো-টুকরো করে। এখন **ডিফল্ট ইয়ারপিস**, স্পিকার বোতাম থেকে চালু-বন্ধ।

**"দেরি" কমানোর লেভার (`call_service.dart`):**
* `getUserMedia`-তে অডিও কী **স্পষ্টভাবে** ম্যাপ আকারে — প্লাগিন `audio: true` হলে নিজেদের ডিফল্ট বসায়, Map দিলে **আমাদেরটাই চলে**, তাই `echoCancellation`/`noiseSuppression`/`autoGainControl` + পুরোনো `goog*` ভ্যারিয়েন্ট + `highPerformanceMode` (Android-এ কম-লেটেন্সি অডিও পাথ) + `channelCount: 1` একসাথে দেওয়া।
* Opus বিটরেট ছাদ **৪০ kbps** ও প্রায়োরিটি high (`_tuneSenders()`, `sender.setParameters`) — ছোট প্যাকেট = কম কিউ-দেয়ার-ডিলাই; ব্যর্থ হলে কল ডিফল্ট রেটেই চলে।

**অনুমান বন্ধ — মাপা:** নতুন `CallQuality.fromStats()` (`lib/models/call_models.dart`) `pc.getStats()` থেকে **RTT / জিটার / জিটার-বাফারের গড় দেরি / প্যাকেট-হারানো** বের করে; কল স্ক্রিন প্রতি ২ সেকেন্ডে নমুনা নিয়ে দেখায় — যেমন `বিলম্ব ~24ms · বাফার 120ms · জিটার 6ms`, আর অর্থ-পরামর্শ (RTT বেশি → নেটওয়ার্ক; বাফার বেশি → ওয়াইফাই অস্থিরতা; RTT কম অথচ শব্দ → স্পিকার/প্রতিধ্বনি)। **⚠️ এই সংখ্যাগুলো দুই ফোনেই মাপতে হবে — এই পিসিতে ফোনের ICE-স্ট্যাটস পাওয়া যায় না, তাই এখনো অ-যাচাই।**

#### ১১.৯.৩ চেক (মাপা)

* `flutter analyze` → **০ issue** · `flutter test` → **৩৪৪ পাস / ২ স্কিপ / ১ আগে-থেকে-আনা ফেল** (`app_update_test`, §১১.৩)
* নতুন `test/call_quality_test.dart` **৮/৮** (সেকেন্ড→মিলিসেকন্ড, audio-only রো, স্ট্রিং/মিসিং ফিল্ডে ক্র্যাশ নয়, `emitted=0`-এ ভাগ-সুরক্ষা, `slow` থ্রেশহোল্ড, বাংলা লেবেল)
* নতুন `test/chat_alert_test.dart` **৮/৮** — মক MethodChannel দিয়ে **Dart↔Kotlin চুক্তি**ও প্রমাণ (`notifyMessage`-র `id/title/body`, `notifPermission`→`requestNotifPermission` একবারই, নোটিফিকেশন ব্যর্থ হলে `vibrate`), সঙ্গে খোলা-থ্রেড-স্কিপ, বার্স্ট-মার্জ, নিজের/সিস্টেম/মোছা বার্তা-স্কিপ
* Kotlin-compile: প্রথম রানে **৩টি ভুল** (`nm.areNotificationsEnabled` → `areNotificationsEnabled()` কল, Kotlin প্রপার্টি-সিনট্যাক্স নেয় না) — `build_universal_apk.bat` ব্যর্থ, `pubspec` ৫৭ দগ্ধ; ঠিক করার পর **`2.1.1+58` universal সফল** (`aapt versionCode='58'`, ১০৪.১ MB, `updates/dakhila-camera-latest.apk` ২০:১৬)। APK-তে `POST_NOTIFICATIONS` + `VIBRATE` ম্যানিফেস্টে মাপা (badging-এ দেখা যায়)।

#### ১১.৯.৪ ফোনে যা দেখার আছে (ম্যানুয়াল)

1. নতুন APK ইনস্টলের পর **বার্তা** পাতায় ঢুকলে "নোটিফিকেশনের অনুমতি" ডায়ালগ আসে কি না → দিন (Android 13+)
2. ফোন-A থ্রেডে বসে থাকে, ফোন-B পাঠায় → A-তে **স্ক্রিন খোলা থ্রেডেই নতুন বার্তা দেখা যায়, লিস্টে যায় ব্যানার + শব্দ**
3. A যে-কোনো পাতায় (রিপোর্ট/সেটিংস) থাকলে B-র বার্তায় উপরে **লাল-ছন্দ ব্যানার** + সিস্টেম-সুর
4. কল → স্ক্রিনে `বিলম্ব/বাফার/জিটার` লাইন: **RTT কম অথচ শব্দ হলে** "স্পিকার বন্ধ" চাপুন (ডিফল্ট এখন ইয়ারপিসই), **RTT/বাফার বেশি হলে** রাউটারের কাছে নিন
5. দুই ফোন পাশাপাশি রেখে ২০ সেকেন্ড কথা বলে `call_sessions.duration_s` + `end_reason='hangup'` মিলিয়ে দেখুন

**P৫ (ব্যাকগ্রাউন্ড রিং)-এর সীমা অটুট:** অ্যাপ সম্পূর্ণ বন্ধ থাকলে ws-সকেট নেই — নোটিফিকেশন/রিং তখনও আসবে না (push সার্ভিস LAN-স্কোপের বাইরে, §২)।


### ১১.১০ F১ — HTTPS + `wss://` টানেল লাইভ (Apache রিস্টার্টসহ, ২০২৬-১১-০২ রাত ২১:৪০)

**সিদ্ধান্ত D-১ অনুমোদিত** (ব্যবহারকারী `tool\enable-wss.bat` এলিভেটেড চালিয়েছেন)।

| অংশ | ফাইল | যা বসলো |
|---|---|---|
| সার্টিফিকেট | `tool/lan-tls/` (কী Git-ignored, `.htaccess` → `Require all denied`) | LAN CA (১০ বছর) + সার্ভার সার্টিফিকেট **SAN সহ**: `IP:127.0.0.1, IP:192.168.100.119, DNS:localhost, DNS:DESKTOP-B5Q1TOQ, DNS:dakhila.local`, মেয়াদ ২০২৯-০১-৩০ (Android-এর ৮২৫-দিনের নিয়মের ভেতর)। Apache-র কপিতে `ssl.crt/dakhila-lan-{server,fullchain,ca}.crt` + `ssl.key/dakhila-lan-server.key` (fullchain = server+CA → ক্লায়েন্ট ২টি সার্টিফিকেট পায়) |
| Apache | `httpd.conf:154,158` · `extra/httpd-ssl.conf:124-130,149,159` | `mod_proxy_http` + `mod_proxy_wstunnel` অন; `ServerName 192.168.100.119:443`; নতুন cert; **`ProxyPass /Jamiatussunnah_apps/ws/ → ws://127.0.0.1:8090/`** (টানেল) |
| ইনস্টলার | `tool/enable-wss.bat` (CRLF+ASCII, সেল্ফ-এলিভেটিং) + `tool/enable-wss.ps1` (ASCII) | প্রি-ফ্লাইট: `IsInRole(Administrator)` + **সত্যিকারের write-probe** → না-পারলে exit 4 (কিছু না ছুঁয়ে); টাইমস্ট্যাম্প ব্যাকআপ; `httpd -t` ফেল করলে **ব্যাকআপ রিস্টোর + রিস্টার্ট নয়**; idempotent (দ্বিতীয় রান "no change" বলে শুধু রিস্টার্ট করে) |
| অ্যাপ (CA পিন) | `assets/certs/dakhila-lan-ca.crt` + `pubspec.yaml:47`, `lib/utils/lan_tls.dart`, `sync_api.dart:_client`, `ws_message_source.dart` | Dart-র `SecurityContext(withTrustedRoots: true)` + `setTrustedCertificatesBytes(CA)` — **`badCertificateCallback` ডিফল্ট রাখিনি** (সেটি F1-র উদ্দেশ্যই নষ্ট করত)। `urlForServer`: `http://…` → `ws://host:8090/` (পুরোনো ইনস্টল অক্ষত), `https://…` → `wss://host/<base>/ws/` (বিকল্প পোর্ট বহন করে, ৪৪৩ লেখে না)। WebSocket-এ context যায় `customClient: HttpClient(context:…)` দিয়ে (Dart-র `connect()`-এ সরাসরি `context` প্যারামিটার নেই — মাপা) |

**লাইভ চেক (মাপা, রিস্টার্টের পরপরই):**

* পরিবেশিত সার্টিফিকেট এখন `subject=CN=dakhila-lan`, `issuer=CN=Dakhila LAN CA`, `notAfter=Jan 30 2029` (আগে XAMPP-স্টক `CN=localhost`, **notAfter=2019-11-08 — মেয়াদোত্তীর্ণ**), সার্ভ করা চেইনে **২টি সার্টিফিকেট**
* `openssl s_client -CAfile tool/lan-tls/dakhila-lan-ca.crt` → **Verification: OK (code 0)**
* REST over TLS, পিন করা CA দিয়ে (Node/BoringSSL — Dart-রই মতো ভেরিফিকেশন): `https://127.0.0.1/…/api/ping.php` → **200**, `https://192.168.100.119/…/api/ping.php` → **200**
* **টানেল গেট:** `WS_URL=wss://127.0.0.1/Jamiatussunnah_apps/ws/ node tool/realtime-check.js` → **১৫/১৫ ALL_GATES_PASS**, বার্তা-নোটিশ ল্যাটেনসি **৬৫–১৬৬ মি.সে.** (TLS-এর ভেতরেও, আগের ৫২–৪০৬-এর চেয়ে খারাপ নয়)
* **ফলব্যাক অক্ষত:** `http://192.168.100.119/…/api/ping.php` → 200 · plain-ws-এ আলাদা রান → **১৫/১৫** · Node `/health` সবুজ
* টেস্ট ডেটা মোছে ফেলেছে: `test_users_left=0 orphans=0`; ব্যবহারকারীর আসল ফিল্ড-ডেটা অক্ষত (users ৭ / conversations ২ / messages ২৪ / call_sessions ১১)

**দুটি রান-ফেল যা সমাধান করেছি (মূল্যবান, নথিবদ্ধ):** (১) পুরোনো `.bat`-এর `net session` চেক **non-elevated শেলেও "অ্যাডমিন" বলে** দিয়েছিল → লেখা Access denied; এখন টোকেন-কোয়েরি + write-probe। (২) `httpd.exe -t` তার `Syntax OK` বার্তা **stderr**-এ ছাপে, `$ErrorActionPreference='Stop'` সেটিকে NativeCommandError বানিয়ে **কনফিগ ঠিক থাকতে থাকা অবস্থাতেই** স্ক্রিপ্ট মেরে ফেলেছিল (রিস্টার্ট হয়নি) → ওই কলটুকু `Continue`-মোডে, প্রকৃত `$LASTEXITCODE` নিয়ে।

**⚠️ টুলিং-ফাঁক (ভুল রিপোর্ট এড়াতে):** এই Git-Bash-এর `curl` **Schannel (Windows TLS)** ব্যবহার করে — `--cacert tool/lan-tls/dakhila-lan-ca.crt` দিলেও **rc=60** দেয়, অথচ একই চেইন openssl/Node-তে **OK**। অর্থাৎ LAN-ভেরিফিকেশনে curl-এ `--cacert`-ই ভরসা নয়; **openssl s_client / Node tls / অ্যাপের নিজের context**-ই প্রমাণ।

**এখনো বাকি (F১-এর ভেতরেই):** (ক) **ফোনে** Settings → সার্ভার ঠিকানা `https://192.168.100.119/Jamiatussunnah_apps` দিয়ে wss প্রমাণ (+59 APK-এ)। (খ) **P৩b**-র আগে PC ব্রাউজারের trusts: Chrome Windows trust store ব্যবহার করে, তাই CA-টি `Trusted Root Certification Authorities`-এ ইনস্টল করতে হবে (`certutil -addstore -f Root …`, এলিভেটেড) — অথবা অ্যাডমিন প্যানেল `https://localhost/…` দিয়ে খোলা (SAN-এ `DNS:localhost` আছে)। (গ) cleartext এখনো **অনুমোদিত** (`usesCleartextTraffic=true`) — TLS বাধ্যতামূলক করা (http→https রিডাইরেক্ট + অ্যাপে http ব্লক) পরের ধাপ, কারণ তখন পুরোনো ইনস্টলগুলো ছাড়াই ছাড়পত্র দিতে হবে।




### ১১.১১ F২ + F৩ — পাসওয়ার্ড argon2id (প্লেইন-তুলনার ফাঁক বন্ধ) ও ফোন-ধরে সেশন-রিভোক (২০২৬-১১-০২ রাত ২২:০০)

ব্যবহারকারী "পরের ধাপ শুরু কর" → V৪ রোডম্যাপের **ধাপ ১**-এর বাকি অংশ (F২ → F৩) করা হয়েছে (F১ আগের রাতেই লাইভ, §১১.১০)।

#### ১১.১১.১ F২ — যা বদলালো

| বিষয় | আগে | এখন |
|---|---|---|
| লগইন যাচাই (`pw_check`) | **প্লেইন কপি থাকলে সেটিই** `hash_equals`- দিয়ে মেলানো হতো, হ্যাশ কখনো যাচাইই হতো না | **সবসময় হ্যাশ** (`password_verify`); হ্যাশ খালি হলে (আগেকার ইনস্টল) শুধু তখনই প্লেইন দিয়ে মিলিয়ে সঙ্গে সঙ্গে হ্যাশ বসানো হয় |
| অ্যালোরিদম | `PASSWORD_DEFAULT` (bcrypt) | **argon2id** `memory_cost=65536, time_cost=4, threads=2` (~৯০ মি.সে./লগইন — মাপা), libsodium না-থাকলে স্বয়ংক্রিয় bcrypt ফলব্যাক |
| সংরক্ষণ-নীতি | `PASSWORD_STORAGE='plain'` | `'hash'` — নতুন পাসওয়ার্ড/রিসেটে প্লেইন কপি লেখা হয় না |
| স্বয়ংক্রিয় আপগ্রেড | নেই | লগইনের সময় `pw_needs_upgrade()` হ্যাশ বদলে দেয় (ইউজার কিছু না-করেই মাইগ্রেশন) |
| অ্যাডমিন "একই পাসওয়ার্ড" ধরা | প্লেইন কপি তুলনা (ফেলে যায়) | `pw_check()` দিয়ে — প্লেইন কপি না-থাকলেও কাজ করে |
| ডিভাইস-ধরে রিভোক (F৩) | `revoke_user_tokens()` শুধু পাসওয়ার্ড/ভূমিকা বদলে স্বয়ংক্রিয়; তালিকায় শুধু সংখ্যা | `users.php`-এ প্রতি ইউজারের **ফোন-তালিকা** (মডেল/Android/অ্যাপ-সংস্করণ/শেষ দেখা/মেয়াদ) + **"এই ফোন বাতিল"** + **"সব বাতিল"** (CSRF+confirm); `active_tokens` এখন **মেয়াদ-আওয়া** সারি গণে |

**মাইগ্রেশন (টুলসহ, সবুজ):** `tool/password-migrate-argon2.php` — ডিফল্ট **অডিট** (কিছু লেখে না), `--apply`, `--verify`, `--scrub`; প্রতিটি লেখার আগে `_db_backup/users-pre-{apply,scrub}-<stamp>.sql` ব্যাকআপ (প্লেইন কপি থাকে বলে রোলব্যাক-দরজা; রুটের `.htaccess` `.sql`-এ ৪০৩ — মাপা)।
**অডিটে একটি আসল গর্ত ধরা পড়লো:** admin সারিতে `password_hash` (bcrypt) তার নিজের `password_plain`-এর সঙ্গে **মেলেনি** — অর্থাৎ প্লেইন-তুলনা বন্ধ করলে **আপনার অ্যাডমিন লগইন ভেঙে যেত**। কারণ: কখনো এক ফিল্ড বদলানো হয়েছে অন্যটি না-বদলে। `--apply` প্লেইন কপি থেকে argon2id হ্যাশ বসিয়ে সেটিও ঠিক করেছে (আপনার পাসওয়ার্ড **আসল মানই আছে**, কিছু বদলায়নি)।

**গেট:** `tool/password-live-check.php` → G1–G6 **সবুজ** (আসল Apache/HTTP-এ: CA-ভেরিফাইড HTTPS 200, **৭/৭ ইউজার লগইন** argon2id-হ্যাশে, ভুল পাসওয়ার্ড ৪০১, অ্যাডমিন ফর্ম-লগইন 302→index, `DB: $argon2id$v=19$m=65536`)। `tool/token-revoke-check.php` → K1–K7 **সবুজ** (দুই ডিভাইসের লগইন → `revoke_token` ঠিক **একটি** সারি মোছে → মোছা টোকেন **401**, অন্যটি **200** → `revoke_all` সব মোছে → **CSRF-বিহীন POST 400** → সাময়িক ডেটা মোছে আসল হিসাব অক্ষত)। বাকি গেটও সবুজ: `chat-smoke` 21/21, `throttle-check` 9/9, `admin-inbox-check` 11/11, `realtime-check` 15/15, `call-check` **১৭/১৭**।

#### ১১.১১.২ এই ধাপে দুটি আলাদা শিক্ষা (নথিবদ্ধ করা জরুরি)

1. **গেটের ক্লিনআপ-অপ-অর্ডার:** `chat-smoke`/`admin-inbox-check` শেষে টেস্ট-ইউজার মুছে ফেলে, তাই সেগুলোর **পরে** `realtime-check` চললে টোকেন মরে `timeout ready` পড়ে। ক্রম: `chat-test-users` → `--dump-tokens` → `realtime-check` → বাকি গেট → `--cleanup`।
2. **`call-check`-এর K13 "সব সারণি ০" দাবি আর বৈধ নয়** — এখন ডেটাবেসে দুই ফোনের **আসল** কথোপকথন/কল আছে। গেটটি নতুন করে লেখা হয়েছে: দাবি "**এই রানের** টেস্ট-সারি CASCADE-তে গেছে + এতিম ০ + আসল `call_sessions=11→11`, `conversations=2` অক্ষত" (নতুন K0–K16, আগের ১৫টি দাবির সঙ্গে max-duration-এক্সপায়ার যোগ)।
3. ⚠️ **কমিট-হীন ঝুঁকি বাস্তবে ধরা পড়লো:** টুল-ফাইলগুলো Git-ট্র্যাকড নয়, তাই একটি ভুল লাইন-স্প্লাইসে `tool/call-check.php`-এর K1–K12 লুপ্ত হয়েছিল — **কোনো git রোলব্যাক ছিল না**, পুরো গেট আবার লিখতে হয়েছে। রোডম্যাপের ধাপ ০-এর "৫টি coherent কমিট" এখন আর ঐচ্ছিক নয়।

#### ১১.১১.৩ এখন আপনার দুটি সিদ্ধান্ত বাকি

* **`--scrub` চালাবেন?** এখনো ৭টি সারিতে `password_plain` ভরা আছে (নতুন লেখা বন্ধ হয়েছে, পুরোনো আছে)। চালালে: অ্যাডমিন প্যানেলের "পাসওয়ার্ড" কলাম সব জায়গায় "লুকানো (হ্যাশ)" দেখাবে — **শিক্ষককে পাসওয়ার্ড দেখিয়ে বলা যাবে না**, বদলে রিসেট বোতাম। আগেই ব্যাকআপ (`users-pre-scrub-*.sql`) নেওয়া হবে, তাই ফেরানো যাবে।
* **কমিট?** বর্তমানে **১৬০টি পাথ ডার্টি**, HEAD এখনো `cb76a0a`। প্রস্তাবিত ক্রম: `feat(chat)`, `feat(realtime)`, `feat(admin-inbox)`, `feat(call)`, `feat(alerts)`, `feat(security: f1 f2 f3)`।


### ১১.১২ ধাপ ২–৩ — Presence/হার্টবিট, ব্যাকঅফসহ রিট্রাই, রিড-রসিদ (২০২৬-১১-০৩ ভোর)

#### ১১.১২.১ ধাপ ২ — presence সত্যি করা (V3-এর R১৬ দাবি)

| অংশ | ফাইল | পরিবর্তন (আগে → এখন) |
|---|---|---|
| হার্টবিট টিউনিং | `tool/realtime-server/server.js:41-42` | ping ২০ সে./alive ৬০ সে. (**সর্বোচ্চ ~৮০ সে.** পর্যন্ত মৃত সকেট "অনলাইন" দেখাত) → **ping ১৫ সে./alive ৩৫ সে. (~৫০ সে.)**; নীতি `/health`-এ দৃশ্যমান (`ping_ms`, `alive_ms`) |
| `last_seen_at` | `server/api/ws_touch.php` (নতুন) + `server.js` `touch()` | আগে **শুধু REST অনুরোধে** স্পর্শ হতো (`config.php:101`) → ট্যাবে বসে থাকা কিন্তু HTTP-কল না-করা ফোন "অফলাইন" দেখাত। এখন **ws auth / প্রতি ৬০ সে. / ডিসকানেক্টে** স্পর্শ হয় (টোকেন-নিজস্ব, কোনো ডেটা ফেরত নেই; টোকেন ছাড়া → **401 `NO_TOKEN`**) |
| রিট্রাই-জitter | `lib/services/ws_message_source.dart` | ১/২/৫/১০/২০ সে. ধাপে ±১৫% ছিটকে + ৩০ সে. ক্যাপ (একই AP-র অনেক ফোন একসঙ্গে রিট্রাই করলে "থান্ডার্ডার" কমে) |
| রিকভারি | একই ফাইল | `ready` ফ্রেমে আগে কিছুই হতো না → এখন সঙ্গে এক `tick` (বন্ধ থাকা অবস্থার বার্তা ফাঁক না থাকে) |

**গেট (নতুন, মাপা):** `realtime-check` **R১৬** (RST-ডিসকানেক্ট → presence-তালিকা থেকে ওঠে; এই পিসিতে `ms=1`, অর্থাট বাস্তবসম্মত খারাপ-কেসেও ৫০ সে.-এর ভেতর) ও **R১৭** (`/health`-এ নীতি দেখা যাচ্ছে) — মিলিয়ে **১৭/১৭**, দুই ট্রান্সপোর্টেই (`ws://:8090` ও `wss://…/Jamiatussunnah_apps/ws/`) সবুজ। নতুন `tool/presence-touch-check.php` **P১–P৬ পাস**: সাময়িক টোকেনের `last_seen_at` ৩০ মিনিট পিছিয়ে দিয়ে ws-হ্যান্ডশেক → **১ সেকেন্ডের ভেতর তাজা**। ⚠️ গেটের প্রথম সংস্করণে বয়স মাপা হতো PHP-র `time()` দিয়ে — PHP/DB টাইমজোন আলাদা হওয়ায় **−২১৫৯৯ সে.** (অর্থাৎ যেকোনো মান পাস করাত) বেরিয়েছে; `TIMESTAMPDIFF(SECOND, last_seen_at, NOW())` + `age ≥ 0` শর্ত বসিয়ে গেট শক্ত করা হয়েছে (নিজের গেটও যাচাই দরকার, এই রাউন্ডের শিক্ষা)।

#### ১১.১২.২ ধাপ ৩a — অফলাইন-কিউ ব্যাকঅফ (SQLite v22 → **v23**)

* **নতুন কলাম** (কেবলই যোগ, আপডেট-সেফটি চুক্তি অটুট): `chat_messages.attempts`, `chat_messages.next_retry_at` + ইনডেক্স `idx_chat_msg_retry(pending, next_retry_at)`; টেস্ট-পিন সব ২২ → ২৩ (`multi_madrasa`, `phase3_tuning`, `teacher_db`, `teacher_photo`, `upgrade_photo_safety`)।
* **নীতি:** ব্যর্থতায় `attempts+1` ও `next_retry_at = এখন + backoff(attempts)`, ব্যাকঅফ **১ → ৫ → ১৫ → ৬০ → ৩০০ সেকেন্ড**; **১০ চেষ্টায়** কিউ সারিটি আর স্বয়ংক্রিয়ভাবে যায় না (`pendingQueue` `attempts < maxAttempts` ফিল্টার করে), UI-তে দীর্ঘ বাংলা কারণ + **"আবার পাঠান"** — চাপলে `retryNow()` ব্যাকঅফ ভেঙে `attempts = 0` করে সঙ্গে সঙ্গে চেষ্টা করে। `markSent` হিসাব পরিষ্কার করে।
* কেন দরকার ছিল: আগে **প্রতি টিকে (৪ সে.)/প্রতি ws-নোটিশে** সব pending বার্তা বারবার পাঠানোর চেষ্টা হতো — দুর্বল নেটওয়ার্কে ব্যাটারি/ডেটা খরচ ও REST লাইন আরও ধীর ("বার্তা ধীরগতি" ফিল্ড-ফিডব্যাকের এক অংশ)।
* **টেস্ট:** `chat_dao_test.dart`-এ ৫টি নতুন (ব্যাকঅফে কিউ বাদ, সময় হলে ফেরত, maxAttempts-এ থামা + `retryNow`, markSent রিসেট, `backoffFor` ক্রমবর্ধমান/ক্যাপ) — ফাইলে **১৮/১৮**।

#### ১১.১২.৩ ধাপ ৩b — "দেখা হয়েছে ✓✓" (রিড-রসিদ)

* `conversations_list.php`: কোরিলেটেড সাবকুয়েরিতে **`peer_read`** (আমার বাদে বাকিদের সর্বোচ্চ `read_seq`) — নতুন আলাদা কল নেই, তাই একই পুলেই আসে।
* ট্রান্সপোর্টে নতুন `onRead` হুক: ws-এর `read` নোটিশ আগে বার্তা-পুল ট্রিগার করত (অর্থহীন, কনটেন্ট তো বদলায়নি) → এখন **তালিকা রিফ্রেশ** চালায়; Dart-এ `ChatConversation.peerReadSeq` + লোকাল কলাম `peer_read` (অফলাইনেও রসিদ থাকে)।
* UI: ১-to-১-এ নিজের বার্তার পাশে ✓ (পাঠানো) / **✓✓ নীল** (ওপাশ পড়েছে)। **গ্রুপে দেখানো হয় না** — সেখানে `MAX(read_seq)` মানে "কেউ একজন পড়েছে", যা ভুল বার্তা দিত।
* টেস্ট: রসিদ রাউন্ড-ট্রিপ + সার্ভার-রো ম্যাপিং (২টি)।

#### ১১.১২.৪ যাচাই (এই রাউন্ডের সব মাপা)

`flutter analyze` **০ issue** · `flutter test` **৩৫৫ পাস / ১ স্কিপ / ১ আগে-থেকে-আনা ফেল** (`app_update_test`) · realtime-check **১৭/১৭ ws** ও **১৭/১৭ wss** · presence-touch **৬/৬** · chat-smoke **২১/২১** · call-check **১৭/১৭** · throttle **৯/৯** · admin-inbox **১১/১১** · password-live **৬/৬** · token-revoke **৮/৮** · ফোনের জন্য **`+61` universal** (`build_universal_apk.bat`)। ডেটা-হাইজিন: টেস্ট-ইউজার/টোকেন/সাময়িক অ্যাকাউন্ট সব মোছা — আসল হিসাব অক্ষত (users ৭, conversations ২, call_sessions ১১)।

#### ১১.১২.৫ ধাপ ৩-এর বাকি অংশ (ইচ্ছাই পেছনে ফেলা)

**লোকাল সার্চ** (`LIKE`-ভিত্তিক থ্রেড-সার্চ + MySQL-এ `idx_msg_conv_created` দিয়ে কথোপকথন-ভেতর সার্চ; FTS5 নয়) — বৈশিষ্ট্য-যোগ, ঝুঁকি ছাড়া, তাই ফাইল-ট্রান্সফারের (F৯/F১০/P৭) পরে ঠেলে দেওয়া হয়েছে; রোডম্যাপে **ধাপ ৩c** হিসেবে খোলা। **Git-কমিট এখনো করা হয়নি** (ব্যবহারকারীর নির্দেশ: আপাতত লোকাল সার্ভারেই কাজ) — ১৬০+ পাথ ডার্টি থাকার ঝুঁকি (§১১.১১.২) বজায় আছে।


### সংযুক্তি — এই ফাইলের প্রতিটি দাবির উৎস

`teacher_call_screen.dart:46,53` • `whatsapp_template_service.dart:5-11` • `whatsapp_notice_dialog.dart:192-202` • `pubspec.yaml:8-28` • `AndroidManifest.xml:6,34` • `sync_models.dart:57` • `config.php:5-6,14,69,117` • `login.php:2,41-58` • `schema.sql` (`users`/`auth_tokens`/`sync_log`) • `admin/_guard.php:1-14` • `_invite_lib.php:26-31` • `BUGS-2026-10-10.md` §2,§4 • `PLAN-ATTENDANCE.md` §0 (source-of-truth নিয়ম) • `BUILD_APK.md` (বিল্ড-নম্বর নিয়ম) • `tool/{deploy-server.ps1,open-lan-server.ps1,enable-pc-hotspot.ps1}`, `smoke-test.ps1` • Apache `httpd.conf:145-146,178,546`, `httpd-ssl.conf:144`
