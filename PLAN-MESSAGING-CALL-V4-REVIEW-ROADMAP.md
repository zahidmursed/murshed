# 📡 বার্তা + ফাইল + অডিও/ভিডিও কল — v4 মূল্যায়ন ও পরবর্তী কাজের পরিকল্পনা

> **তারিখ:** ২০২৬-১১-০২ রাত · **আসল বেসলাইন:** `v2.1.1+58` (V3 ডকুমেন্টে লেখা `+47` এখন পুরোনো), HEAD `cb76a0a`
> **এই ফাইলের কাজ:** `PLAN-MESSAGING-CALL-V3-ENHANCED.md`-এর প্রতিটি দাবি **কোড/মাপ ফল দিয়ে যাচাই** → সংশোধিত স্কোরকার্ড → বাকি কাজের ক্রম (gatesসহ)
> **V3-এর মূল নকশা-নীতি যেগুলো অটুট:** LAN-superpower (STUN/TURN/FCM নেই) · ফাইল আগে, ভিডিও পরে · ব্যাকগ্রাউন্ড রিং ছাড়া কল অর্ধেক

---

## ০. এক নজরে

V3 ডকুমেন্টটি **দিক নিরূপণে ঠিক**, কিন্তু তিনটি জিনিস ইতিমধ্যেই হয়ে গেছে (তাই V3-এর "এখনো বাকি" তালিকা থেকে বাদ) এবং চারটি দাবি **কোডের সঙ্গে মেলে না** (নিচে §১)।

| V3 যা চেয়েছিল | এখনকার আসল অবস্থা |
|---|---|
| Presence দুর্বল | ✅ ws-ভিত্তিক presence আছে (`presence` ফ্রেম), তবে **ডিসকানেকট শনাক্তকরণ সর্বোচ্চ ~৮০ সে.** (`server.js:41-43` ping ২০ সে. / alive ৬০ সে.) → V3-এর R১৬ (৩৫ সে.) পাশ করবে না, টিউনিং লাগবে |
| "Alert + scroll বাকি" | ✅ **এই রাতেই হয়েছে** — নেটিভ হেড-আপ (HIGH, সুর+ভাইব্রেশন) + ইন-অ্যাপ ব্যানার + বার্স্ট-মার্জ + অটো-স্ক্রল/`Nটি নতুন ↓` পিল (`chat_alert_test.dart` ৮/৮) |
| "Call echo/opus/stats বাকি" | ✅ **হয়েছে** — ডিফল্ট ইয়ারপিস, AEC/NS/AGC + `highPerformanceMode`, Opus ৪০ kbps (`call_service.dart:_audioMaxBitrate`), `CallQuality.fromStats()` → স্ক্রিনে বিলম্ব/বাফার/জিটার/হারানো (৮/৮ টেস্ট) |
| "রিং পৌঁছায় না" সমস্যা | ✅ সমাধান (`CallHost` অ্যাপ-স্তরে, Node-এ `verifyConv`/`to`-রাউটিং, `signal:undelivered`) — realtime-check **১৫/১৫** |

**যাচাই-এর হিসাব (আজকের মাপা):** `flutter analyze` ০ · `flutter test` **৩৪৪ পাস / ২ স্কিপ / ১ আগে-থেকে-আনা ফেল** · `chat-smoke` ২১/২১ · `realtime-check` ১৫/১৫ · `throttle-check` ৯/৯ · `admin-inbox-check` ১১/১১ · `call-check` ১৫/১৫ · APK `+58` universal **১০৪.১ MB**, `aapt versionCode='58'`, `POST_NOTIFICATIONS`+`VIBRATE` ম্যানিফেস্টে মাপা।

---

## ১. V3-এর দাবি-যাচাই (প্রমাণসহ)

| # | V3-এর দাবি | রায় | প্রমাণ (ফাইল:লাইন / মাপ) |
|---|---|---|---|
| ১ | `PASSWORD_STORAGE='plain'` — P0 ব্লকার | **সত্য** | `server/api/config.php:157` (`const PASSWORD_STORAGE = 'plain'`), `:187` `password_plain` কলাম অটো-যোগ, `:199-215` হ্যাশ+প্লেইন দুটোই লেখে |
| ২ | argon2id-এ যাওয়া যাবে | **সত্য (মাপা)** | এই PHP ৭.৪.৩৩-এ `password_hash(PASSWORD_ARGON2ID)` **চলে** ও `password_verify=yes`; `PASSWORD_ARGON2ID`/`ARGON2I` defined। (সতর্কতা: `extension_loaded('sodium')` না — তবু হ্যাশ তৈরি হয়েছে, রান-টাইম টেস্টই সত্য) |
| ৩ | "Token revoke UI নেই" | **আংশিক** | `admin/users.php:59-62` `revoke_user_tokens()` **আছে** — পাসওয়ার্ড/ভূমিকা বদলালে স্বয়ংক্রিয় (`:110`, `:123`), তালিকায় `active_tokens`ও (`:146`)। **নেই**: ডিভাইস-ধরে (device_id) বাতিলের বোতাম/তালিকা = F3 |
| ৪ | "messages-এ pagination index নেই" | **মিথ্যা** | `server/schema.sql:418-421` — `uq_msg_conv_seq(conversation_id,seq)`, `idx_msg_conv_created`, `idx_msg_author` + `idx_conv_kind`। সার্চ (FTS) সত্যিই নেই: কোনো `FULLTEXT`/`MATCH` নেই, Dart-এ FTS5 টেবিল নেই, সার্চ UI নেই |
| ৫ | "delivery receipt আছে" (§১) | **মিথ্যা** | কোডে কোথাও `delivered` নেই (grep: ০ হিট)। আছে শুধু **read** (`conversation_reads`, `messages_read.php`, `chat_models.dart:235/256` `read_seq`) — আর তাও **UI-তে প্রেরককে দেখানো হয় না** (grep: `দেখা হয়েছে` ০) |
| ৬ | "outbox retry exponential নয়" | **সত্য** | `lib/services/chat_service.dart:247-262` — প্রতি টিকে `pendingQueue().take(max)` FIFO, ব্যর্থ হলে `markFailed` একটাই কারণ-লিখা; **attempt কাউন্টার/বিক্লেট-টাইমার/সর্বোচ্চ চেষ্টা নেই** |
| ৭ | F9: পুরো ফাইল RAM-এ | **সত্য** | `lib/services/sync_api.dart:251` `final bytes = await file.readAsBytes();` → তারপর এক `Uint8List`-এ multipart জোড়া |
| ৮ | ওয়েব-আপলোদ সীমা ১২M | **সত্য** | `api/.htaccess:12-14` `upload_max_filesize 12M`, `post_max_size 14M`, `max_execution_time 60` → V3-এর ১ MB চাঙ্ক প্ল্যান এই সীমার নিচেই থাকে ✔ |
| ৯ | Presence হার্টবিট ডিটেকশন দুর্বল | **সত্য (সংখ্যাসহ)** | `tool/realtime-server/server.js:41-42` `PING_MS=20000`, `ALIVE_MS=60000` → মৃত সকেট পড়তে সর্বোচ্চ ~৮০ সে.; `last_seen_at` স্পর্শ করে **শুধু REST অনুরোধে** (`config.php:101`), ws কানেক্ট/ডিসকানেক্টে নয় |
| ১০ | Token ২৪ ঘণ্টা + refresh ৭ দিন | **সত্য যে নেই, কিন্তু সিদ্ধান্ত-সাপেক্ষ** | `config.php:26 TOKEN_DAYS = 60`, `login.php:51-65` একটাই লম্বা টোকেন, রিফ্রেশ পথ নেই → ২৪ ঘণ্টা করলে **শিক্ষকদের ফোনে প্রতিদিন লগইন** UX-ধাক্কা (ছাত্র/অভিভাবক ফ্লো নয়, `users`-এর admin/শিক্ষক) |
| ১১ | প্রস্তাবিত স্কিমা রিনেম (`type`, `avatar_url`, `messages.id BIGINT AUTO`, `sender_id`, `message_status`) | **প্রত্যাখ্যান (কারণসহ)** | চলমান স্কিমা `kind` / `author_user_id` / `seq`-ভিত্তিক এবং **লাইভ DB-তে প্রয়োগকৃত** (§৪.২ মাপা)। রিনেম = মাইগ্রেশন-ঝুঁকি, সুবিধা শূন্য; `message_status` প্রতি-বার্তা-প্রতি-সদস্য সারি (রাইট-এমপ্লিফিকেশন) — আমাদের `conversation_reads` (১ সারি/সদস্য) সস্তায় একই কাজ দেয়; `avatar_url` এই স্কোপে দরকার নেই |
| ১২ | SFU (Janus/medysoup/werift) এখনই | **পরে (সিদ্ধান্ত চেয়ে)** | আমাদের Node সার্ভার **শূন্য-ডিপেন্ডেন্সি** নীতিতে বানানো (`npm install` ছাড়া, PC বদলেও চলবে)। SFU মানে নতুন প্রসেস+ডিপেন্ডেন্সি। V3-এর নিজের নীতিই: "Phase 1 → ৪ জন mesh"; সিদ্ধান্ত N-৬/§৪.৭-তেই আছে ("ভিডিও এক, অডিও সবাই") |
| ১৩ | "Background: FCM নেই → LAN UDP wakeup লাগবে" | **আংশিক** | UDP wake-up LAN-এ চলবে (WOL/broadcast), **কিন্তু** Huawei/Redmi-র Doze + MIUI autostart-kill UDP-তেও মরে। প্রাথমিক সমাধান = **foreground service + full-screen intent** (V3-এর নিজের §৩.৫ পয়েন্ট ১), UDP পরে ঐচ্ছিক |

**সংশোধন প্রয়োজন এমন আরও একটি সংখ্যা:** V3 "Overall 1.8/3" বলেছে; নিচের মাপা টেবিলে **2.06/3** (যাচাইকৃত আইটেম গড়ে) — V3 যা "বাকি" ধরেছিল তার কয়েকটি (`alert`, `auto-scroll`, `ring delivery`, `earpiece`, `stats`) এই রাতেই বন্ধ হয়েছে।

---

## ২. সংশোধিত স্কোরকার্ড (মাপা, ০ = নেই · ৩ = প্রোডাকশন-রেডি)

| স্তর | V3 বললো | এখন (মাপা) | গ্যাপ (যা বাকি) |
|---|---|---|---|
| পরিচয়/অনুমোদন | 2.5 | **2.4** | `PASSWORD_STORAGE='plain'` (F2) · ডিভাইস-ধরে revoke (F3) |
| Presence | 1.5 | **1.8** | ws connect/disconnect `last_seen` touch · ping/alive টিউনিং (→ ≤৪৫ সে.) · `R১৬` গেট |
| বার্তা সংরক্ষণ | 2.5 | **2.6** | সার্চ (MySQL `LIKE`+index → FTS5) · সফট-ডিলিট GC স্বয়ংক্রিয় (পার্জ এখন বোতাম) |
| ট্রান্সপোর্ট | 2.0 | **2.2** | `wss://` + `mod_proxy_wstunnel` (F1) · backoff-এ jitter (এখন ১/২/৫/১০/২০s ধাপ) · reconnect-এ_missed_নোটিশ রিকভারি (পুল cursor সাম্ভালছে, তবু) |
| চ্যাট UI | 2.5 | **2.9** | অ্যালার্ট+অটো-স্ক্রল **হয়ে গেছে** · বাকি: রিপ্লাই/থ্রেড, উল্লেখ (@), read-receipt প্রদর্শন |
| ডেলিভারি গ্যারান্টি | 2.5 | **2.4** | এক্সপোনেনশিয়াল রিট্রাই + max-attempts + ব্যাকগ্রাউন্ড বিক্লেট · delivered/seen রসিদ |
| অডিও কল (ফোরগ্রাউন্ড) | 2.5 | **2.6** | রাতে ইয়ারপিস/কনস্ট্রেইন্ট/৪০k/stats বসেছে; **দুই ফোনে অডিও-রোড + সংখ্যা এখনো অ-মাপা** |
| অডিও কল (ব্যাকগ্রাউন্ড) | 0.5 | **0.5** | foreground service + full-screen intent + battery guide (P৫) — সবচেয়ে বড় ফাঁক |
| ফাইল সংযুক্তি | 1.0 | **1.0** | F9 স্ট্রিম · F10 সীমা সিদ্ধান্ত · চাঙ্কড/রিজুম্যাবল আপলোদ · P৭ UI |
| গ্রুপ | 1.5 | **1.5** | গ্রুপ চ্যাট+মেম্বার চলছে; গ্রুপ **কল** নেই (mesh ≤৪ UI-তে নিষ্ক্রিয়, কারণ দেখায়) |
| নিরাপত্তা (ট্রান্সপোর্ট) | 1.0 | **1.2** | HTTP cleartext + `usesCleartextTraffic=true` · `wss` · হেডার- Origin যাচাই · `uploads/*.key` (আছে) · rate-limit on `ws_auth` |
| অবজার্ভেবিলিটি | 0 | **1.2** | কল স্ক্রিনে লাইভ RTT/বাফার/জিটার; **DB-তে রেকর্ড হয় না** (`call_sessions`-এ `avg_rtt` কলাম নেই), admin-ড্যাশবোর্ড নেই |
| **গড়** | 1.8 | **2.06** | — |

**LAN-প্রোডাকশন রেডি ≈ ৭৮%, ইন্টারনেট-রেডি ≈ ৩০%** (F1/F2/P৫ বন্ধ না হওয়া পর্যন্ত এই দুই সংখ্যা বেশি বাড়বে না)।

---

## ৩. আপনার সিদ্ধান্ত লাগবে এমন ৬টি জিনিস (কাজ শুরু করার আগে)

| ID | সিদ্ধান্ত | আমার সুপারিশ | না করলে কী হবে |
|---|---|---|---|
| **D-১** | Apache রিস্টার্ট + `mod_proxy_wstunnel` ON + `wss://` (F1) | **হ্যাঁ, কাজের শেষে একবার** (সন্ধ্যায়, যখন ফোন টেস্ট চলবে না) — এই পিসিতে আরও ২০+ মাদ্রাসা সাইট চলছে, তাই রিস্টার্ট = সিস্টেম-পরিবর্তন, আপনার হাতে | LAN-এও ARP-spoof দিয়ে বার্তা/টোকেন শোনা যায়; অ্যাপ `ws://` চালাতেই হবে |
| **D-২** | পাসওয়ার্ড `plain` → হ্যাশ (F2) | **argon2id** (মাপা: এই PHP-তে চলে); মাইগ্রেশন: লগইনের সময়ে প্লেইন থেকে রি-হ্যাশ (dry-run + যাচাই), তারপর `password_plain` ড্রপ | ফোনে টাইপ-করা পাসওয়ার্ড লুকে গেলে সব শিক্ষকের অ্যাকাউন্ট বিপদ |
| **D-৩** | টোকেন মেয়াদ | **৬০ দিন রাখুন + রিভোক বোতাম** (F3)। ২৪ ঘণ্টা + refresh-token চাইলে নতুন `refresh.php` + অ্যাপে ৪০১-হ্যান্ডলিং লাগবে (~১ দিন অতিরিক্ত কাজ, রোজ লগইন ঝামেলা) | ২৪ ঘণ্টা করলে প্রতিদিন লগইন; না করলে চুরি-হলে টোকেন ৬০ দিন চলবে |
| **D-৪** | ফাইল সীমা | ছবি ১০ MB / ভিডিও ৫০ MB / ডকুমেন্ট ২০ MB, **প্রতি ইউজার ৫০০ MB কোটা**; ১ MB চাঙ্ক (`.htaccess`-এর ১২M-এর নিচে থাকে) | সীমা না ধরলে PC-র ডিস্ক/আপলোদ টাইমআউট (৬০ সে.) |
| **D-৫** | গ্রুপ কল | **Phase-1: mesh ৪ জন** (SFU নয়) — V3-ও একই বলেছে; সিদ্ধান্ত শুধু "৪-এর উপরে কী" বার্তা দেখানোর | SFU মানে নতুন প্রসেস + `npm install` + PC বদলালে সেটআপ ভাঙে |
| **D-৬** | সাপোর্ট-টুল | `flutter_local_notifications`/`audioplayers`/`flutter_callkeep` **যোগ করব না** — নেটিভ MethodChannel/foreground service-ই এই প্রজেক্টের প্রথা (মাপা: SDK-37 প্লাগিন-ভাঙন) | নতুন প্লাগিন = বিল্ড ভাঙার ঝুঁকি ফিরে আসে |

---

## ৪. v4 পরিকল্পনা — ক্রমানুসে (প্রতিটি ধাপ স্বতন্ত্রভাবে দরকারী, গেটসহ)

### ধাপ ০ — ম্যানুয়াল যাচাই + কোড-সংগ্রহ (আধা দিন) ⬅ **আজকের সবশেষ কাজের ধার**
1. +58 ইনস্টল করে দুই ফোনে: (ক) নোটিফিকেশন-ডায়ালগ, (খ) থ্রেড-খোলা থাকলে অটো-স্ক্রল, (গ) অন্য পাতায় ব্যানার+শব্দ, (ঘ) কলের **বিলম্ব/বাফার/জিটার সংখ্যা** আর ইয়ারপিসে শোনা যায় কি না, (ঙ) প্রতিপক্ষের অ্যাপ বন্ধ রাখলে "কল পৌঁছায়নি"।
2. তারপর **কমিট** (বড় ঝুঁকি কমানো): বর্তমান `git status`-এ **১৪৫টি পরিবর্তিত/আনট্র্যাকড পাথ, HEAD এখনো `cb76a0a`** — পুরো P১–P৪+অ্যালার্ট কোনো কমিটে নেই। প্রস্তাবিত ৫টি কমিট: `feat(chat)`, `feat(realtime)`, `feat(admin-inbox)`, `feat(call)`, `feat(alerts)`। *(আপনি "কমিট করো" না বলা পর্যন্ত আমি কিছু কমিট করব না।)*
   **গেট:** §১১.৯.৪ চেকলিস্ট + `git log --oneline | head -5`

### ধাপ ১ — P০ নিরাপত্তা (১.৫ দিন) · F2 → F3 → F1 (ক্রম ঐচ্ছিক নয়: আগে লেখা, পরে ট্রান্সপোর্ট)

> **২০২৬-১১-০২ রাত ২১:৪০ — F1 ✅ লাইভ** (D-১ অনুমোদনে ব্যবহারকারী `tool\enable-wss.bat` চালিয়েছেন): HTTPS + `mod_proxy_wstunnel` টানেল, LAN CA + SAN সার্টিফিকেট, অ্যাপে CA-পিন (`assets/certs/…` + `LanTls`), `wss://127.0.0.1/Jamiatussunnah_apps/ws/`-এ realtime-check **১৫/১৫** (নোটিশ ৬৫–১৬৬ms), plain-ws/`http://` ফলব্যাক **১৫/১৫ / 200** অক্ষত। বিস্তারিত + দুটি রান-ফেল (UAC চেক, `httpd -t` stderr) ও **curl=Schannel ফাঁক**: `PLAN-MESSAGING-CALL.md` §১১.১০। **F1-এর বাকি:** ফোনে `https://…` ঠিকানা দিয়ে wss প্রমাণ, P৩b-র আগে PC-তে CA trust (`certutil -addstore -f Root`, অথবা `https://localhost` — SAN-এ `DNS:localhost` আছে), আর cleartext বাধ্যতামূলক না করা (এখনো `usesCleartextTraffic=true`)।
> **২০২৬-১১-০২ রাত ২২:০০ — F২ ও F৩ ✅ (ধাপ ১ প্রায় শেষ):** লগইন এখন **সবসময় হ্যাশ-ভিত্তিক** — আগে প্লেইন কপি থাকলে সেটিই `hash_equals`- দিয়ে মেলানো হতো, হ্যাশ কখনো যাচাইই হতো না। অডিটে একটি **আসল গর্ত** ধরা পড়ে: admin-সারির bcrypt হ্যাশ তার নিজের প্লেইন কপির সঙ্গে মেলে না — প্লেইন-অথ বন্ধ করলে **আপনার লগইন ভেঙে যেত**; `--apply` প্লেইন কপি থেকে argon2id হ্যাশ বসিয়ে ঠিক করেছে (পাসওয়ার্ডের মান অপরিবর্তিত)। অ্যালোরিদম **argon2id** (m=65536,t=4,threads=2 — ~৯০ms, মাপা), libsodium না-থাকলে bcrypt ফলব্যাক, লগইনে স্বয়ংক্রিয় রি-হ্যাশ, নতুন সংরক্ষণে প্লেইন কপি নেই। **F৩:** `admin/users.php`-এ ফোন-তালিকা (মডেল/Android/অ্যাপ-সংস্করণ/শেষ-দেখা/মেয়াদ) + "এই ফোন বাতিল" + "সব বাতিল" (CSRF+confirm), `active_tokens` এখন মেয়াদ-আওয়া গণে। **গেট:** `tool/password-live-check.php` G1–G6 সবুজ (CA-ভেরিফাইড HTTPS 200, ৭/৭ লগইন, ভুল পাসওয়ার্ড 401, অ্যাডমিন ফর্ম 302→index, `\$argon2id$v=19$m=65536`), `tool/token-revoke-check.php` K1–K7 সবুজ (একটি ফোন বাতিল → সেটির টোকেন 401, অন্যটি 200; CSRF-বিহীন POST 400), `call-check` নতুন **K0–K16** সবুজ, chat-smoke 21/21, throttle 9/9, admin-inbox 11/11, realtime 15/15। **বাকি:** (১) `--scrub` = প্লেইন কপি নিঃশেষ (সিদ্ধান্ত প্রয়োজন; ব্যাকআপ `users-pre-scrub-*.sql` নেওয়া হবে), (২) **কমিট** — ১৬০ পাথ ডার্টি, HEAD `cb76a0a`; এই ধাপেই একটি **অ-ট্র্যাকড** টুল ফাইলে ভুল লাইন-স্প্লাইসে `call-check`-এর K1–K12 হারায়, git রোলব্যাক ছিল না → গেট নতুন করে লেখা হয়। বিস্তারিত: `PLAN-MESSAGING-CALL.md` §১১.১১।
* **F2 হ্যাশ:** `config.php`-এ `PASSWORD_ALGO` কনফিগ (`argon2id`, ব্যাকআপে bcrypt), লগইনের সময় প্লেইন-থেকে রি-হ্যাশ (`password_needs_rehash`), SQL ড্রাই-রানে গণনা ("`password_plain IS NOT NULL` = কত"), তারপর কলাম ড্রপ। **গেট:** `tool/password-migration-check.php` — ৭ ইউজারের সবাই লগইন করে, প্লেইন স্তম্ভ NULL, পুরোনো পাসওয়ার্ডে টোকেন আসে।
* **F3 ডিভাইস-ধরে revoke:** `admin/users.php`-এ "এই ফোনের টোকেন বাতিল" (`device_id` তালিকা + CSRF বোতাম); তালিকায় `last_seen_at`/`sync_log`-এর ফোন-মডেল (কমিট `6f60abd`-এর লগইন-তথ্য)। **গেট:** `tool/token-revoke-check.php` — রিভোকের পর ওই টোকেন `pull.php` → **৪০১**।
* **F1 wss:** `httpd.conf`-এ `LoadModule proxy_wstunnel_module` + `ProxyPass /Jamiatussunnah_apps/ws → ws://127.0.0.1:8090`, cert mkcert/self-signed → দুই ফোনে CA ইনস্টল, `urlForServer(secure: true)` → `wss://…:443/...`। **আপনার অনুমোদিত Apache রিস্টার্ট লাগবে (D-১)।** **গেট:** `realtime-check` wss-মোডে ১৫/১৫ + অ্যাপে "রিয়েলটাইম" ব্যাজ।
* ws হার্ডেনিং: `ws_auth.php`-এ Origin/রেট-লিমিট (৬০ সিগন্যাল/মিনিট/ইউজার `_throttle_lib` দিয়ে)। **গেট:** R১৮ — ৭০টি signal POST → `RATE_LIMITED`।

### ধাপ ২ — P২.৩ Presence/Transport (০.৫ দিন)

> **২০২৬-১১-০৩ ভোর — ধাপ ২ ✅ এবং ধাপ ৩ (ক ও খ) ✅:** ping ১৫ / alive ৩৫ সে. (মৃত সকেট ধরা ~৮০ → ~৫০ সে.), `api/ws_touch.php` দিয়ে ws-auth/৬০ সে./ডিসকানেক্টে `last_seen_at` তাজা, রিট্রাই-ব্যাকঅফে jitter, `ready`-তে সঙ্গে সঙ্গে টিক → গেট **R১৬/R১৭ সহ ১৭/১৭, ws ও wss দুই ট্রান্সপোর্টেই**; নতুন `tool/presence-touch-check.php` **৬/৬** (ws-কানেক্টে ১ সেকেন্ডে তাজা; গেটের নিজের টাইমজোন-বগ আগে ধরা পড়েছিল)। রিট্রাই: SQLite **v23** (`attempts`, `next_retry_at`), ব্যাকঅফ ১→৫→১৫→৬০→৩০০ সে., ১০ চেষ্টায় স্বয়ংক্রিয় চেষ্টা থামে + "আবার পাঠান" রিসেট (`chat_dao_test` ১৮/১৮)। রিড-রসিদ: `peer_read` + `onRead` → রিফ্রেশ + ✓/✓✓ (শুধু ১-to-১)। **বাকি: ধাপ ৩c লোকাল সার্চ — ✅ পরে সম্পন্ন (`chat_dao.searchMessages`: `body LIKE ? OR attachment_name LIKE ?` + `ESCAPE`, ইনডেক্স-ভিত্তিক কথোপকথন-ভেতর কুয়েরি; থ্রেড-শীর্ষে সার্চ-বার)।** বিস্তারিত `PLAN-MESSAGING-CALL.md` §১১.১২। APK `+61` universal (১০৪.১ MB, `aapt versionCode='61'`)। **পরবর্তী টিউনিং + সংশোধন (ধাপ ৫-এর যাচাইকালে):** ১৫+৩৫ সে. জানালায় wss-রানে R১৬ ফেল করছিল — কিন্তু সেই "ফেল" আর পরের "পাস" **দুটোই গেটের নিজস ভুলের ছায়ায় ছিল**: (ক) R১৬ `waitFor` ব্যাকলগ-খাতা দেখত, তাই পুরোনো presence ফ্রেমে C-ই না-থাকলে `ms=0` মিথ্যা-পাস; (খ) গেটের ws ক্লায়েন্ট সার্ভারের PING-এ PONG দিত না → `PING_MS=৫০০০`-এর পর সার্ভার গেট-সকেটগুলোকেই ~১৫ সে.-এ 'মৃত' ধরে নামাচ্ছিল (dart:io/ব্রাউজার নিজেই পং দেয়, তাই প্রোডাকশনে প্রভাব নেই)। দুটোই ঠিক করার পর **মাপা: সোজা ws-এ RST→presence = ২ মি.সে.**; আর টানেলে আসল ব্যাপার উলটো দিকের — **Apache মরা ডাউনস্ট্রিম সকেট ~৩০০ সে. (ডিফল্ট `Timeout`; `ProxyTimeout` কনফিগে নেই) পর্যন্ত ধরে রাখে**, ১৫০ সে.-তেও ছাড়ে না → এটি এখন **R-৯**। `PING_MS=5000`/`ALIVE_MS=10000` বজায় (হ্যাং-সকেট + REST-প্রেজেন্সের জন্য দরকার)। রিস্টার্টের নিরাপদ পথ: `tool/restart-realtime.ps1` (**`-ExecutionPolicy Bypass` লাগবে** — Windows ডিফল্ট পলিসিতে .ps1 লোডই হয় না; ASCII-only; ডিটাচড প্রসেস লগ-পাইপ খোলা রাখে বলে আউটপুট ফাইলে রিডাইরেক্ট করে চালাতে হয়)।
* `server.js`: `--ping-ms 15000 --alive-ms 35000`, প্রতিটি auth/subscribe-এ **`last_seen_at` touch** (`ws_touch.php`), presence-snapshot ইভেন্ট-ড্রিভেন (`online/offline` cause সহ)।
* Dart backoff-এ jitter (`1s→30s` ক্যাপ + র‍্যান্ডম ±৩০%), রিকানেকশনের পর `tick()` + `refresh()` একসাথে (missed notification ভরপূরণ)।
   **গেট:** নতুন **R১৬** — সকেট বন্ধের ≤৪৫ সে.-এর ভেতর presence-তালিকা থেকে ওঠে; `realtime-check` **১৭/১৭**।

### ধাপ ৩ — বার্তা নির্ভরতা (০.৭৫ দিন)
* **রিট্রাই:** `chat_messages`-এ `attempts INT` + `next_retry_at`(মাইগ্রেশন v২৩, additive); এক্সপোনেনশিয়াল ১/৫/১৫/৬০ সে., ১০ বার → স্থায়ী "পাঠানো হয়নি — আবার চেষ্টা" ব্যাজ; auth-ব্যর্থ হলে কিউ থামে (আগেও থামে, এখন টাইমার-সহ)।
* **রসিদ:** `messages_read.php`-এর রেসপন্সে **peer-এর read_seq** (একটি কুয়েরি) → থ্রেডে শেষ বার্তার পাশে "পড়া হয়েছে ✓✓"। `delivered` স্কোপের বাইরে রাখা (ws-স্ন্যাপশট = "অনলাইন দেখা হয়েছে" যথেষ্ট, LAN-স্কোপ)।
* **সার্চ:** প্রথমে সস্তা — Dart-এ `LIKE`-ভিত্তিক থ্রেড-সার্চ (লোকাল SQLite) + MySQL-এ `idx_msg_conv_created` দিয়ে কথোপকথন-ভেতর সার্চ; FTS5 শুধু বার্তা-সংখ্যা ৫০০+ হলে।
   **গেট (যা বাস্তবে প্রমাণ করে):** রিট্রাই-ব্যাকঅফ ও রসিদ = **Dart-টেস্টে** (`chat_dao_test` ১৮/১৮ + provider টেস্ট; এগুলো পুরোপুরি ক্লায়েন্ট-সাইড, তাই লাইভ HTTP গেটের বিষয় নয়), রসিদের সার্ভার-পক্ষ `chat-smoke`-এর `T2.5` লাইনে, আর **সার্চ এখন লাইভ গেটে** — `admin-inbox-check` **A10–A12** (গ্রুপ-লেখা মিলে, ১-to-১-লেখা কুয়েরিতেই ওঠে না, মেটাডেটায় মিলে)। `chat-smoke`-এর লাইন-সংখ্যা ২১ (এই ঘরের "২৫/২৫" দাবিটি লেখা হয়নি — নথি-সংশোধন ২০২৬-১১-০৩)।

### ধাপ ৪ — F৯ + F১০ + P৭ ফাইল (৩ দিন) ⬅ **ব্যবহারকারীর প্রাথমিকতা: "ফাইল আগে, ভিডিও পরে"**

> ✅ **২০২৬-১১-০৩ সম্পন্ন** (লোকাল সার্ভারে; গিট-কমিট এখনো বাকি — D-২)।
> যা **বদলে** গেছে পরিকল্পনা থেকে:
>  * `lib/utils/stream_multipart.dart` **লিখিত হয়নি** — multipart-এর বদলে
>    **raw PUT টুকরো** (`file_chunk.php?id=&index=`)। কারণ `api/.htaccess`-এর
>    `upload_max_filesize 12M`/`post_max_size 14M` multipart POST-কেই আটকায়,
>    raw বডি সেই সীমার বাইরে; আর প্রতি টুকরো আলাদা রিট্রাই-যোগ্য হওয়ায়
>    `sync_api._postFormFile`-এর পরিবর্তনের দরকারই লাগেনি।
>    স্ট্রিমিং-প্রমাণ: অ্যাপ `RandomAccessFile.setPosition/read` দিয়ে ১MB করে
>    পড়ে (`file_transfer_test.dart`: টুকরোর দৈর্ঘ্য+হ্যাশ যাচাই)।
>  * গেট ১২-এর বদলে ২৭টি লাইন: `tool/file-check.php` A1–A26 (A10a/A10b/A11bসহ)
>    (সদস্যপদ/ওভারসাইজ/
>    ব্লকড-এক্সটেনশন/টুকরোর আসল সাইজ/ইনডেক্স-সীমা/ম্যাজিক-স্পুফ→`failed`+
>    ডিস্ক-মোছা/resume-তালিকা/ছুটো-টুকরোর `missing[]`/ভুল `X-Chunk-Sha256`/
>    declared-sha না মিললে blob নেই/successful commit+digest/বার্তা+pull/dedupe/
>    পূর্ণ-ডাউনলোড/Range ২০৬/Range ৪১৬/outsider ৪০৩/`uploads/` সরাসরি URL
>    ৪০৩-৪০৪/কোটা ৫০৭/২৪ঘণ্টা-স্টেল purge/`left_at` ৪০৩/সব-মোছা-আসল-অক্ষত)।
>  * লোকাল DB **v24**: `chat_messages.attachment_json` + `attachment_name`
>    (নাম আলাদা কলাম — সার্চ যেন MIME/id-তে না ছোটে); সার্ভারে `attachments`
>    টেবিল + `messages.attachment_id` FK (ON DELETE SET NULL) ইডেম্পোটেন্ট।
>  * P৭ UI: 📎 → `FilePicker` → প্রগ্রেস-সহ বাবল → ট্যাপে ডাউনলোড(sha256 মিলিয়ে)
>    → `GallerySaver.viewFile` (নেটিভ, প্লাগিন ছাড়া)।
>  * অ্যাডমিন অডিট: `admin/messages.php` শুধু **গ্রুপে** ফাইলের নাম/সাইজ/MIME
>    দেখায় — N-১৩ (১-to-১ বডি কুয়েরিতেই নেই) অটুট, গেট A8/A8b/A9b PASS।
>  * যা **এখনো মাপা নয়**: V3-এর T-১৬ (৬০MB আপলোদে DevTools-স্ন্যাপে
>    RAM <১২০MB) — ল্যাবের ফোনে ম্যানুয়াল মাপ; LAN P2P ফাস্ট-পাথ P১১-এই ঠিক
>    আছে, F১১-এর অটো-পার্জ শুধু `uploading`-এ সীমিত (ready/মোছা-বার্তার ফাইল
>    এখনো ডিস্ক থেকে যায়)।
>  * লাইভ: `file-check` **২৯ লাইন সবুজ** (A1–A26 + সাব-লাইন), `realtime-check` ১৭/১৭ (ws **ও** wss),
>    `chat-smoke` ২১/২১, `call-check` ১৭/১৭, `presence` ৬/৬, `throttle` ৯/৯,
>    `admin-inbox` ১১/১১, `token-revoke` ৮/৮ · `flutter analyze` ০ ·
>    `flutter test` **৪০৭ পাস / ২ স্কিপ / ০ ফেল** (ধাপ ৫-এর রান; আগের
>    `app_update_test`-এর ১ ফেল রেনেমের সঙ্গেই মটে গেছে — ডিফল্ট URL এখন
>    `…/Jamiatussunnah_apps`)।

* **F৯:** `lib/utils/stream_multipart.dart` — `File.openRead()` স্ট্রিম, ৬৪ KB পার্ট, ক্রম-লিপিবদ্ধ হেডার; `sync_api._postFormFile`-এর জায়গা নেয়। **গেট:** ৬০ MB ফাইলে DevTools-স্ন্যাপে RAM < ১২০ MB (V3-এর T-১৬)।
* **F১০:** আপলোদ-সীমা সিদ্ধান্ত (D-৪) + চাঙ্কিং: `/api/file_init.php` → `file_id`, `chunk` (১ MB) ×N → `file_commit.php` (sha256 মিলিয়ে merge, magic-byte + mime যাচাই, `.part` শুধু সফল মার্জে rename)। `.htaccess`-এর ১২M-এর নিচে থাকে বলে Apache ছাড়াই চলবে।
* **P৭ UI:** থ্রেডে 📎 → ছবি/PDF/ভিডিও বেছে → প্রগ্রেস (০–১০০%) → বাবল (thumbnail/ডাউনলোড) → ট্যাপে `Range:` সাপোর্টেড ডাউনলোড; কোটা শেষে বাংলা বার্তা।
* V3-এর **LAN P2P ফাস্ট-পাথ** (`HttpServer` অ্যাপের ভেতরে, একই /২৪ সাবনেট) **P১১-এ ঠেলে দেওয়া**: আগে সার্ভার-স্টোরড পাথ স্থির করা (একই URL দুই পাশেই চায়, আর P2P-তে ফায়ারওয়েল/Doze সমস্যা)।
   **গেট:** নতুন `tool/file-check.php` ১২/১২ (চাঙ্ক ক্র্যাশ-রিকভারি, mime স্পুফিং বাতিল, কোটা, Range, duplicate sha256 skip)।

### ধাপ ৫ — P৫ ব্যাকগ্রাউন্ড রিং (২ দিন) — "কল আসে না" অভিযোগের আসল উৎস

> 🟡 **২০২৬-১১-০৩ কোড-সম্পন্ন + সব গেট সবুজ; ফোনে ম্যানুয়াল যাচাই বাকি**। যা বদলালো:
>  * `microphone` FGS টাইপ **বাদ** — রিং-অবস্থায় মাইক খোলা হয় না, তাই
>    `phoneCall|specialUse` দুটোই যথেষ্ট (সবুজ মাইক-ইন্ডিকেটরও জ্বলে না)।
>  * **নেটিভ ws ক্লায়েন্ট লেখা হয়নি** (V4-এর "service থেকে ইভেন্ট" ধারণা) —
>    service শুধু **প্রসেস বাঁচায়**, ws ও সিগন্যাল-লজিক Dart-এই থাকে। কারণ:
>    duplicated protocol = দুই জায়গায় ভুল-শোধানোর ঝুঁকি, আর Doze-এ
>    বাঁচানো প্রসেসে Dart টাইমার/ws চলতে থাকে (মাপা: `sockets` ২→০ হওয়া
>    প্রসেস-মরার ফল, সকেট-ক্লোজের নয়)।
>  * সিদ্ধান্তের টেবিল আলাদা ফাইলে: `lib/services/call_ring_policy.dart`
>    (১৩ টেস্ট) + ওয়্যারিং টেস্ট `test/call_host_background_test.dart` (৬) —
>    সামনে = `CallScreen`, পেছনে = `ringNotify` (full-screen intent) +
>    `guardStart(call)`, শেষ = `ringCancel` + `guardStop`।
>  * নেটিভ: `CallGuardService.kt` (foreground, মোড `call`/`keepalive`,
>    `ServiceCompat.startForeground` + টাইপ, ফলব্যাকসহ) + `MainActivity.kt`
>    চ্যানেল `guardStart|guardStop|guardStatus|ringNotify|ringCancel|
>    requestIgnoreBattery|openAutostartSettings` (প্লাগিন ছাড়া, D-৬ অনুসারে)।
>  * UI: চ্যাট-তালিকায় 🔔 আইকন → `BackgroundCallSheet` — **মাপা স্ট্যাটাস**
>    (service চলছে? নোটিফিকেশন চালু? ফুল-স্ক্রিন ইন্টেন্ট অনুমতি? ব্যাটারি
>    এক্সেম্পশন? ROM) + টগল (`callKeepAlive`, ডিফল্ট **চালু**) +
>    হুয়াওয়ে/MIUI/ColorOS/vivo/Samsung ম্যানুয়াল পথ।
>  * সার্ভার-পক্ষ গেট: `tool/background-ring-check.php` **R1–R৭ সবুজ**
>    (ringing→active→ended, `duration_s` সার্ভার-ঘড়িতে, ৪৫ সে.+ পুরোনো
>    ringing স্বয়ংক্রিয় `missed/ring_timeout`, চূড়ান্ত-পরে 409 ENDED)।
>  * ⚠️ **সীমা, স্পষ্ট**: অ্যাপ recents থেকে **সোয়াইপ-মারা** হলে এই LAN-
>    সংস্করণে কিছুই পৌঁছাবে না (FCM নেই — সিদ্ধান্ত)। যা কাজ করবে: স্ক্রিন অফ /
>    অন্য অ্যাপে থাকা অবস্থায় রিং + লক-স্ক্রিন UI। মূল যাচাই এখনও ম্যানুয়াল:
>    T-১০ রোম-ম্যাট্রিক্স (Huawei DUB-LX1 আলাদা করে), ৬০ সে.-এর ভেতর রিং UI।
>
> **একই ধাপে নাম-রেনেম (ব্যবহারকারীর নির্দেশ):** লঞ্চার লেবেল/অ্যাপ টাইটেল
> **`Jamiatussunnah Apps`**, Dart প্যাকেজ `jamiatussunnah_apps` (৫৬ ফাইল),
> MethodChannel `jamiatussunnah_apps/gallery`, নোটিফিকেশন চ্যানেল
> `jamiatussunnah_apps_messages` + `..._call`/`..._keepalive`, আর্টিফ্যাক্ট
> `jamiatussunnah-apps-latest*.apk`, অ্যাডমিন প্যানেলের ব্র্যান্ডিং।
> **অক্ষত রাখা:** `applicationId` (`com.madrasa.dakhilacamera` — বদলালে
> ইনস্টল-আপডেট ভাঙত), গ্যালারি/ডক ফোল্ডার `DakhilaCamera`, Keystore alias
> `dakhila_secure_prefs`, MySQL DB-নাম `dakhila_camera` (চারটই ডেটা/পরিচয়-বাহী)।
>
> **APK সাইজ (নির্দেশ: "ছোট সাইজেরটা"):** ডিফল্ট বিল্ড এখন
> `build_release_apk.bat` = split-per-ABI — **arm64 ৩৭.২MB / armv7 ২৯.৯MB**
> (universal ১০৪.৩MB-এর বদলে)। সার্ভার `server/api/_apk_abi.php` দিয়ে ফোনের
> ABI দেখে ভ্যারিয়েন্ট বাঁচে (`?abi=` বা `X-Device-Abi`), না-পেলে ডিফল্ট;
> `sha256` ক্যাশ এখন ফাইল-নাম অনুযায়ী ক্যাশ (ভ্যারিয়েন্ট-মিশ্রণে `SHA_MISMATCH` আটকায়)।
> গেট: `tool/apk-abi-check.php` **B1–B১৪ সবুজ**।
>
> **চূড়ান্ত যাচাই-হিসাব (২০২৬-১১-০৩ দুপুর, এই ধাপের রান):** `flutter analyze` ০ ·
> `flutter test` **৪০৭ পাস / ২ স্কিপ / ০ ফেল** · realtime **১৭/১৭ (ws)**; wss-তে
> **R১৬-ই একমাত্র ফেল** (কারণ মাপা — Apache ৩০০ সে. ধরে, R-৯) · chat-smoke ২১ ·
> call-check ১৭ · **file-check A1–A26 সবুজ** · **apk-abi B1–B১৪ সবুজ** ·
> **background-ring R1–R7 সবুজ** · presence ৬ · throttle ৯ · inbox ১১ · password ৬ ·
> revoke ৮ · মিরর `diff -rq api server/api` পরিষ্কার (আপনার `admin/` ড্রিফট অক্ষত)।
> **ধরা পড়া দুটি বগ — দুটোই এই ধাপে ঠিক:** (১) `CallMachine.end()` ডুপ-হ্যাংআপে
> `endReason` ফেরত দিত না (null) → `test/call_state_machine_test.dart` ফেল; এখন
> **সংরক্ষিত কারণটিই ফেরত**, `accepted:false` থাকায় `CallService.hangup()`-এর
> `ended`-গার্ড দ্বিতীয় লেখা আটকায় (১৬/১৬)। (২) realtime-গেটের নিজস ক্লায়েন্ট
> PING-এ PONG দিত না + R১৬ ব্যাকলগ ফ্রেমে `ms=0` মিথ্যা-পাস দিত — দুটোই ঠিক
> (`waitNew()`), ফলে প্রেজেন্স-মাপ এখন সত্যি (ws ২ মি.সে.)। **কমিট এখনো বন্ধ (D-২)।**

* নেটিভ Kotlin: foreground service (`android:foregroundServiceType="phoneCall|microphone"` + Android 14-এর `FOREGROUND_SERVICE_PHONE_CALL`/`MICROPHONE` পারমিশন), **full-screen intent** (লক-স্ক্রিনে রিং UI), ws keep-alive, `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` ব্যাখ্যাসহ প্রম্পট, হুয়াওয়ে/রিডমি অটোস্টার্ট-গাইড।
* Dart: অ্যাপ-বন্ধেও CallHost-এর জায়গায় service থেকে ইভেন্ট (`EventChannel`-এর বদলে MethodChannel-invoke — প্লাগিন ছাড়া, D-৬)।
   **গেট (ম্যানুয়াল, T-১০ রোম-ম্যাট্রিক্সসহ):** অ্যাপ সম্পূর্ণ বন্ধ → ৬০ সে.-এর ভেতর রিং UI; Huawei DUB-LX1 আলাদা করে (সবচেয়ে কড়া Doze)। অটো-টেস্ট: `tool/background-ring-check.php` — `call_sessions`-এ `ringing` → callee-এক্সেপ্ট রেকর্ড হয় কি না।

### ধাপ ৫b — R-৯: টানেলে রিং-ডেলিভারির প্রমাণ (০.৫ দিন)

> 🟢 **২০২৬-১১-০৩ বিকেল — (ii) সম্পন্ন ও মাপা; (i)-এর টুল তৈরি, রান আপনার বাকি।**
>  * **(ii) রিং-অ্যাক (কোড):** `tool/realtime-server/server.js`-এ `watchRing()`
>    (`ACK_MS=৬০০০`, ক্যালি-সকেট/প্রেরক-সকেট মরলে টাইমার বাতিল), Dart-এ
>    `call_service.dart` রিং-এ `event:'ack'` পাঠায় + `ringAcked` /
>    `deliveryNotice` ফিল্ড, `ws_message_source.dart`-এ `signal:unconfirmed`
>    হ্যান্ডল। **ব্যাকওয়ার্ড-কম্প্যাটিবল**: পুরোনো APK অ্যাক পাঠায় না → তাদের
>    ক্ষেত্রে এটি কেবল *নরম* নোটিশ, কল থামে না; আর Dart switch অজানা `type`
>    নীরবে উপেক্ষা করে (কোডে মেলানো)।
>    **গেট:** **R২১** (অ্যাক এলে `unconfirmed` আসে না) + **R২২** (না-এলে
>    ৬,০০৪ মি.সে.-এ নোটিশ) — **ws ও wss দুই ট্রান্সপোর্টেই সবুজ**।
>  * **(i) `ProxyTimeout 20` (টুল):** `tool/enable-proxy-timeout.ps1` +
>    `tool/enable-proxy-timeout.bat` (ASCII-only; রাইট-প্রোব → ব্যাকআপ
>    `tool/.proxy-timeout-backups/` → পুনরায়-চালানো-নিরাপদ (idempotent) এডিট → `httpd -t` ফেল করলে
>    ব্যাকআপ রিস্টোর + Apache রিস্টার্ট *না* → পাস হলেই রিস্টার্ট; `-DryRun`,
>    `-Undo`)। **চালায়নি** — Apache রিস্টার্ট = সিস্টেম-পরিবর্তন। ড্রাই-রানে
>    মাপা: `DryRun - would write ProxyTimeout 20 above: ProxyPass /Jamiatussunnah_apps/ws/`।
>    R১৬ (টানেলে presence) এই কারণেই এখনও ১৫০ সে.-তেও ফেল করে — (i) চলানোর
>    পর তা ≤৩০ সে. হওয়ার কথা, তখন গেটের সীমা নামানো যাবে।
>  * **একই ফ্লো-আপে বাকি:** `tool/install-lan-ca.bat` (PC-তে LAN CA trust —
>    P৩b/ক্রোমের জন্য দরকার; `-Verify` মাপা: এখন **অ-ট্রাস্টেড**),
>    `tool/install-realtime-service.bat` (রিস্টার্ট-প্রতিরোধ; পুরোনো .ps1-এ
>    `"$i:` পেয়ার্স-এরর ছিল — রিরাইটের পর `-DryRun` সফল)।

* **(i) Apache:** `extra/httpd-ssl.conf`-এর ws `ProxyPass` লাইনের সঙ্গে `ProxyTimeout 20` (অথবা ঐ `Location`-এ) → মরা ডাউনস্ট্রিম ২০ সে.-এ ছেড়ে আসে। Node-র ৫ সে. পিং + Dart-এর স্বয়ংক্রিয় পং থাকায় **সুস্থ টানেল কখনো ২০ সে. নিষ্ক্রিয় থাকে না**, তাই ঝুঁকি কম; তবু **Apache রিস্টার্ট লাগবে** এবং এটি সিস্টেম-পরিবর্তন → আপনার অনুমোদন/রান।
* **(ii) প্রোটোকল:** ✅ সম্পন্ন (উপরে) — ক্যালি রিং পেলে `event:'ack'`, ৬ সে.-এ না-এলে প্রেরক `signal:unconfirmed` পায়।
   **গেট:** R২১/R২২ ✅ সবুজ; R১৬ টানেলে ≤৩০ সে. (i)-এর রানের পর মাপতে হবে।

### ধাপ ৬ — P৩b ব্রাউজার ↔ অ্যাপ অডিও (১ দিন; **D-১-এর পরে**)

> 🟡 **২০২৬-১১-০৩ বিকেল — কোড + লাইভ গেট ✅ (সমান্তরাল সেশনে লেখা, আমি মুলুকেছি), ম্যানুয়াল বাকি।**
>  * `server/admin/call.php` (৫২২ লাইন) + `server/admin/assets/rtc.js` (৭৮৬ লাইন, কোনো
>    লাইব্রেরি নয় — `BrowserCallManager`, সিগন্যালিং একই ws রুমে, `peerType:'browser'`);
>    প্যানেল-নেভে “লাইভ কল”।
>  * গেট: `tool/browser-call-check.php` **B1–B10 সবুজ** — অ্যাডমিন টোকেন→`ws_auth`,
>    direct conv, ব্রাউজার→শিক্ষক `call_create` (ringing+`call_events`), শিক্ষক accept
>    →`active` (`connected_at`), ব্রাউজার hangup →`ended` (`duration_s`), **দ্বিমুখী কলিং**,
>    ফাইল-সাম্য (`admin/` ↔ `server/admin/`), rtc.js-এ ম্যানেজার+stats, ক্লিনআপে আসল
>    হিসাব অক্ষত।
>  * **ব্লকার (আপনার এক ক্লিক):** PC-তে LAN CA trust নেই (`tool/install-lan-ca.ps1 -Verify`
>    মাপা) → `https://<LAN-IP>/Jamiatussunnah_apps/admin/call.php`-এ ক্রোম সতর্কতা দেখায়,
>    আর সতর্কতা-উপরে `getUserMedia` অনিরাপদ গণ্য হতে পারে। ইনস্টল: `tool/install-lan-ca.bat`।
>  * **অ-যাচাই:** ক্রোম ↔ ফোনে **আসল দ্বিমুখী অডিও** (গেট HTTP+DB-স্তরের, মিডিয়া শোনে না)।
* `admin/assets/rtc.js` (~১৫০ লাইন, কোনো লাইব্রেরি নয়) + `admin/call.php`: একই সিগন্যাল রুম, `peerType:'browser'`; `getUserMedia` **শুধু সিকিউর কনটেক্সটে** → `https://localhost/...` বা LAN-IP-সহ mkcert cert।
   **গেট:** PC Chrome ↔ ফোন A↔B দ্বিমুখী অডিও, `pc.getStats()`-এ ICE `connected`, `call_sessions`-এ browser-পক্ষের রেকর্ড।

### ধাপ ৭ — P৬ ভিডিও ১-to-১ (১.৫ দিন)

> 🟡 **২০২৬-১১-০৩ বিকেল — কোড + গেট ✅ (সমান্তরাল সেশন), ডিভাইস-টেস্ট বাকি।**
>  * `lib/screens/video_call_screen.dart` (`RTCVideoRenderer` লোকাল PIP, ক্যামেরা সুইচ),
>    `call_screen.dart:129` থেকে নেভিগেশন, `call_service.dart`-এ `videoOn`/`localRenderer`/
>    `remoteRenderer` + `_teardown()`-এ ডিসপোজ; নতুন `test/video_call_test.dart`।
>  * স্কিমা+লাইভ DB: `call_sessions.mode ENUM('audio','video')` (`schema.sql:505`,
>    `SHOW COLUMNS`-এ মাপা) — `call_create.php` ডিফল্ট `audio`, অবৈধ মান → `audio`।
>  * গেট: `tool/video-call-check.php` **V1–V8 সবুজ** (mode='video' রেকর্ড, active→ended
>    চক্র, audio-রিগ্রেশন, ডিফল্ট/অবৈধ mode, rtc.js-তে `placeVideoCall`, `admin/` ↔
>    `server/admin/` ফাইল-সাম্য, ক্লিনআপ)। Dart-পক্ষ: ভিডিও-টেস্টসহ **৪২৬ পাস / ০ ফেল**।
>  * **অ-যাচাই:** দুই ফোনে ≥৬০ সে. ভিডিও+অডিও, বিলম্ব <৩০০ ms, `framesDropped`/বিক্রেট;
>    AP-isolation হলে P2P ভিডিও LAN-এই না-চলার ঝুঁকি (T-৮/T-১৯)।
* একই সিগন্যাল + ভিডিও ট্র্যাক, `RTCVideoRenderer` (লোকাল ছোট PIP), ক্যামেরা সুইচ, ৪৮০p ডিফল্ট/৭২০p টগল; stats-এ `framesDropped`/বিক্রেট (CallQuality-তে ভিডিও-ফিল্ড যোগ, টেস্টসহ)।
   **গেট:** দুই ফোনে ভিডিও + অডিও ≥৬০ সে., বিলম্ব <৩০০ ms, `ignoredSignals` ০; নতুন `test/call_quality_test.dart` ভিডিও-রো কেস।

### ধাপ ৮ — P৯ গ্রুপ কল mesh ≤৪ (১ দিন) + পর্যবেক্ষণ (০.৫ দিন)

> 🟢 **পর্যবেক্ষণ অর্ধ ✅ মাপা · 🟢 mesh (P৯) স্লাইস ১–৪ ✅ মাপা · 🟡 স্লাইস ৫ (মিডিয়া+UI) কোড ✅ (২৩টি নতুন টেস্ট), 🔴 ৩+ ফোনে আসল অডিও মাপা বাকি।** (২০২৬-১১-০৩ রাত)
> বিস্তারিত ও প্রমাণ: **`PLAN-GROUP-CALL-MESH.md`** (ডিজাইন+স্লাইস-স্টেটাস), গেট-সারি: `PLAN-MESSAGING-CALL.md` **T-৩৫**।
>  * `call_sessions`-এ `avg_rtt_ms` / `max_jitter_ms` / `packet_loss` (INT NULL) —
>    **`schema.sql:512-514` + লাইভ MariaDB `SHOW COLUMNS`-এ মাপা** (additive)।
>  * Dart: কল শেষে `CallService` গড়/জিটার/হারানো পাঠায় (`avg_rtt_ms` ইত্যাদি
>    `call_state.php`-তে) — `call_service.dart:377,662-673`।
>  * অ্যাডমিন: `admin/messages.php:131` রিয়েলটাইম-কার্ডের পাশে `AVG(NULLIF(avg_rtt_ms,0))`
>    / জিটার / `SUM(packet_loss)` হিসাব দেখায়।
>  * গেট: `tool/call-check.php` **K17** (“কল কোয়ালিটি মেট্রিক্স `call_sessions`-এ সেভ হয়”)
>    — পুরো গেট এখন **১৯ লাইন সবুজ**, আসল `call_sessions=19→19` অক্ষত।
>  * **mesh স্লাইস ১–৪ (মাপা):** স্কিমা (`call_participants` + `callee_user_id NULL`) ব্যাকআপ-পূর্বে,
>    ইডেম্পোটেন্ট (`--verify` → `MESH_SCHEMA_OK`, আসল ১৯ সেশন ১৯→১৯); API (`call_create.php`-এর
>    গ্রুপ-শাখা, নতুন `call_peer.php`, participant-দেখা busy/expire) → **গেট
>    `tool/group-call-check.php` G1–G17 `GROUP_CALL_GATES_PASS`**; সিগন্যাল (Node-র রিং-নজরের
>    কম্পোজিট কী `call_id + ':' + to`) → **R২৩**; রাজ্য (`CallPeer`/`PeerState` + গ্রুপ-API) →
>    **`test/group_call_machine_test.dart` ১৫টি কেস** + `call-check` ১৯/১৯ রিগ্রেশন।
>  * **mesh স্লাইস ৫ (কোড ✅, অডিও অ-মাপা 🔴):** `rtc_peer_engine.dart` + `call_peer_link.dart`
>    + `group_call_screen.dart` + `CallService`-এর গ্রুপ-শাখা (`startGroup`/`roster`-পরিচয়/
>    `call_peer.php`) — **১-to-১ পথ অক্ষত** (ফোনে যাচাইকরা বলে ছোয়া হয়নি)। গেট-প্রমাণ:
>    `group_call_service_test` **১৭** + `group_call_screen_test` **৬** (ফেক ইঞ্জিন/API) —
>    এখানেই Hero-সংঘাত, `creatorId`-চুরকাই, `bye`-শুধু-লিংকে, listener-বিহীন UI — ৪টি বগ ধরা
>    পড়েছে (T-৩৭)। **যা এখনো মাপা যায় না:** ৩ জনে একসাথে আসল অডিও/প্রতিধ্বনি/CPU ও
>    ভিডিও টাইল (ল্যাবে ২টি ফোন), T-১৯ AP-isolation; **mid-call invite নেই** (সার্ভারে
>    join-ইভেন্ট লাগে → P১০), তাই আমন্ত্রণের আগেই বাছনি। SFU সিদ্ধান্ত D-৫-তেই থাকে।
* ✅ সার্ভার-পক্ষে সীমা বাধ্য (৫ম আমন্ত্রণ → **409 `CALL_FULL`**, গেট G8b) ও প্রতি-পিয়ার স্টেট DB-তে আলাদা (`call_participants`)।
* 🔴 বাকি (স্লাইস ৫): গ্রুপে কল বোতাম + ≤৪ সতর্কবার্তা UI, N−১ `RTCPeerConnection`, প্রতি-পিয়ার টাইল — ৩+ ফোনে মাপা-সাপেক্ষ; SFU **D-৫ সিদ্ধান্তের পর**।
* অবজার্ভেবিলিটি: ✅ সম্পন্ন (উপরে)।
   **গেট:** `call-check` ১৯/১৯ ✅ (K17) + mesh-এর নতুন লাইন ✅ — `group-call-check` **G1–G17** (≤৪, ৫ম-এ `CALL_FULL`, decline/timeout/leave/all_left, creator-ছেড়া, outsider 403) ও realtime **R২৩** (কম্পোজিট রিং-নজর)।

---

## ৫. প্রথম ৫ দিন (প্রস্তাবিত দিন-ক্রম)

| দিন | কাজ | ফল যা হাতে লাগে |
|---|---|---|
| ১ | ধাপ ০ (দুই ফোনে ম্যানুয়াল + ৫টি কমিট) | §১১.৯.৪ চেকলিস্ট ✅, `git log`-এ ৫ কমিট |
| ২ | ধাপ ১: F২ হ্যাশ + F৩ রিভোক | ড্রাই-রান রিপোর্ট, `password_plain`=NULL সবাই, টেস্ট-লগইন |
| ৩ | ধাপ ২ + ৩ (presence/R১৬, রিট্রাই/রসিদ/সার্চ) | `realtime-check` ১৭/১৭, `chat-smoke` ২৫/২৫ |
| ৪ | ধাপ ৪ (F৯ স্ট্রিম) | ৬০ MB আপলোদে RAM <১২০ MB মাপা |
| ৫ | ধাপ ৪ (F১০ চাঙ্ক + P৭ UI) | `file-check` ১২/১২, ফোনে ফাইল আদান-প্রদান |
| (+৬/৭) | D-১ অনুমোদনের রাতে F১ wss → তারপর ধাপ ৫ (P৫) | `wss://`-এ realtime-check, অ্যাপ-বন্ধে রিং |
| (+৮) | **ধাপ ৫b (R-৯)** — রিং-অ্যাক ✅ (গেট R২১/R২২), `ProxyTimeout 20` টুল ✅ (রান = আপনার ডাবল-ক্লিক) | টানেলে অ্যাক-না-এলে ৬ সে.-এ `signal:unconfirmed`; (i)-এর পর টানেলে R১৬ ≤৩০ সে. |

মোট ~১০-১১ কার্যদিবস (V3-এর "৯-১০ দিন" প্রায় ঠিক; অতিরিক্ত ১ দিন = অ-যাচাই ডিভাইস-রাউন্ড + কমিট/রিভিউ)।

---

## ৬. ঝুঁকি (V৩-এর ৩টি + যা আমি যোগ করছি)

| # | ঝুঁকি | প্রতিকার |
|---|---|---|
| R-১ | Cleartext HTTP/`ws://` (V3 #১) | F১/D-১; এই পর্যন্ত **LAN-সীমাই প্রোটেকশন** বলে স্পষ্ট করে বলা |
| R-২ | F৯ RAM (V3 #২) | ধাপ ৪; মাপা গেট (RAM <১২০ MB) |
| R-৩ | Doze/অটোস্টার্ট (V3 #৩) | ধাপ ৫ foreground service; UDP wake-up পরে |
| **R-৪** | **কোড কমিটই হয়নি — ১৪৫ পাথ ডার্টি, HEAD `cb76a0a`** | ধাপ ০-তেই ৫টি coherent কমিট; এর আগে বড় রিফ্যাক্টর না |
| **R-৫** | `server/` ↔ রুটের `api/`/`admin/` মিরর ভাঙলে গেট "ফেল" করে অথচ কোড ঠিক (মাপা: আজ ৩টি R-গেট এতে ভেঙেছিল) | প্রতি PHP-সম্পাদনার পর `diff -rq api server/api`; **`admin/`-এ আপনার নিজের ড্রিফট আছে — ওভাররাইট নয়, শুধু ছোঁয়া-ফাইল কপি** |
| **R-৬** | Node প্রসেস রিস্টার্ট ভুলে গেলে `server.js` ফিক্স চলবে না | §৬ গেটে উল্লেখ; `tool/install-realtime-service.ps1` (লেখা, চালানো হয়নি) আপনার অনুমোদনে |
| **R-৭** | universal APK ১০৪ MB — ফোনে OTA কপি/ইনস্টল ধীর, হটস্পটে আটকানো | মিশ্র ফ্লিটে universal, সব arm64 হলে `build_release_apk.bat` (~৩৫–৪০ MB) |
| **R-৮** | ভিডিও + গ্রুপ mesh-এ WiFi AP-isolation থাকলে P2P টিকেই না | §৯ আইটেম ৬; T-১৯-এ রাউটার-প্রফাইল মেপে দেখা |
| **R-৯** | **`wss://` টানেলে মরা ফোনের সকেট Apache ~৩০০ সে. ধরে রাখে** (মাপা ২০২৬-১১-০৩: RST-এর ১৫০ সে. পরেও `/health sockets` কমেনি; Apache-তে `ProxyTimeout` নেই → ডিফল্ট `Timeout 300`) | প্রেজেন্স মিনিট-খানেক ধুলো, আর `relaySignal` সকেট *পেয়ে যায়* → রিং কালো-ছিদ্রে হারায়, `signal:undelivered`ও যায় না। **প্রতিকারের অবস্থা:** **(ii) প্রোটোকল-অর্ধ ✅ সম্পন্ন ও মাপা** — ক্যালি `event:'ack'` পাঠায়; ৬ সে.-এ না-এলে প্রেরক `signal:unconfirmed` পায় (গেট **R২১/R২২, ws ও wss দুইয়েই**; wss-তে মাপা **৬,০০৪ মি.সে.**) → "পৌঁছাল না-হারালাম" এখন ৬ সে.-এর ভেতরেই জানা যায়; পুরোনো APK অ্যাক পাঠায় না, তাই তাদের কাছে এটি **নরম নোটিশ** (`CallService.deliveryNotice`), কল থামে না। **(i) `ProxyTimeout 20` প্রয়োগকৃত (২০২৬-১১-০৪ ১০:১৩, UAC-এ রান): `httpd -t` rc=0, `Apache2.4 restarted`, কনফিগে লাইন ১২৭-এ `ProxyTimeout 20` — কিন্তু মাপা ফল নেই:** আপগ্রেড-হওয়া `wss` টানেলে এই ডিরেক্টিভ কাজ করে না (গেটের মরা ক্লায়েন্টের সকেট ১৫০ সে.-এর মধ্যে Node ছাড়ে না; `/health` sockets এক রানে ১৯২ সে.-এ পড়েছে, আরেক রানে ২৫০ সে.-এর মধ্যেও পড়েনি — মানে Node-র ping/alive রি-পেটও ওই টানেল-সকেটে পৌঁছায় না) → **R১৬ টানেল-রানে এখনো লাল, সোজা ws-রানে সবুজ (ms=৯)**। সুতরাং R-৯-এর বাস্তব প্রতিরোধ = **রিং-অ্যাক (ii)**, আর টানেল-রিপে হলে সেটি আলাদা সমাধান (Node-নিজস্ব অ্যাপ্লিকেশন-স্তরের হার্টবিট/টাইমআউট, অথবা ফোনগুলোকে `ws://:8090`-তে রাখা)। এই রানে স্ক্রিপ্টের নিজের একটি **মিথ্যা-নেগেটিভ**ও ধরা পড়ে: `$ErrorActionPreference='Stop'` থাকা অবস্থায় `httpd -t`-এর stderr-এ `Syntax OK` NativeCommandError হয়ে rc=-1 বানাত → ব্যাকআপ রিস্টোর, Apache রিস্টার্ট বন্ধ (নিরাপত্তাজাল ঠিকই কাজ করেছে, তবে সুস্থ কনফিগে); এখন ওই কলের চারপাশে `Continue` + সঙ্গে সঙ্গে `$LASTEXITCODE` পড়া, আর কনফিগ লেখা হয় ASCII-তে (`Set-Content -Encoding UTF8` PS 5.1-এ **BOM** বসাত)। |
| **R-১০** | **ট্রায়াল/রিলিজ OTA split-brain:** `build_release_apk.bat` চারটি নামেই (latest + arm64 + armv7, `updates/` ও `server/updates/` দুই জায়গায়) কপি করে, কিন্তু **`build_trial_apk.bat` শুধু `latest.apk` বদলায়** (লাইন ৭৫–৭৬)। একবার ট্রায়াল চালালে ABI-নামের ফাইল পুরোনো থাকে → `apk_pick()` ABI-ফাইলই প্রাধান্য দেয়, তাই **`X-Device-Abi`-সহ ফোন পুরোনো বিল্ড পায়**, আর হেডার-বিহীন ক্লায়েন্ট **মেয়াদ-সহ ট্রায়াল** APK “সাধারণ আপডেট” নামে পায়। **মাপা (২০২৬-১১-০৩ রাত):** `latest.apk` = +68 ট্রায়াল (sha256 `7e78987e0e15bd8464102303d12b38eb`, `trial-60-days/…-arm64-v8a.apk`-এর হুবহু কপি), `arm64-v8a`/`armeabi-v7a` = +66 | নতুন গেট **B15/B16** (`tool/apk-abi-check.php`) — **আজ লাল, কারণ অসামঞ্জস্যটি বাস্তব**। সবুজ করার উপায়: (ক) `build_release_apk.bat` একবার (নন-ট্রায়াল, চার নামেই একই বিল্ড), বা (খ) ট্রায়ালই ফোনে চাইলে trial ফাইল দুটো ABI-নামে কপি + `updates/.apk_hash.json` মোছা। **ফোনের ম্যানুয়াল চেকলিস্ট শুরুর আগে এটি সবুজ বাধ্যতামূলক** — নাহলে +66 টেস্ট হবে, যেখানে রিং-অ্যাক/ভিডিও/লগআউট-ক্লিনআপ নেই। **✅ সমাধান (২০২৬-১১-০৩ ২১:৩৩–২১:৪৫): `2.1.2+69` (মেয়াদ-বিহীন) চার নামেই প্রমোশন — B15/B16 সবুজ; প্রমাণপত্র `updates/.apk_provenance.json` যোগ হয়েছে, এবং `.bat` শুধু ডাবল-ক্লিকে (Git Bash-এর `cmd //c`-তে `chcp`-পরবর্তী অফসেট বাগে কপি-ধাপ আটকায় — মাপা), এজেন্ট-পথ `tool/build-apk.ps1`** (T-৩৬-এ বিস্তারিত) |
| **R-১১** | **রিয়েলটাইম = একটি detach করা node প্রসেস; একটি হোঁচটে সব স্ট্যাটিক ঠিক থাকলেও চ্যাট-পুশ/কল-রিং মরে যায়** (মাপা ২০২৬-১১-০৪ সকাল: রাতের বেলা প্রসেসটি নীরবে মরেছে — শেষ লাইন `TAIL_FAIL http 500 DB_ERROR`, স্ট্যাক-ট্রেস নেই; সকালে অ্যাডমিন কার্ড "রিয়েলটাইম সার্ভার বন্ধ", `:8090`-এ কোনো লিসনারই না) | তিন স্তরে বন্ধ: (১) `tool/realtime-loop.ps1` **সুপারভাইজর** (৩ সে.-ব্যাকঅফ, ক্র্যাশ-লুপে ৬০ সে. পর্যন্ত; থামাতে `tool/.realtime.stop`) — `restart-realtime.ps1` এখন এটিই চালায়; (২) `uncaughtException`/`unhandledRejection` গার্ড + `/health`-এ `faults/sweep_*` কাউন্টার (নীরবে মরা বনাম লগে দৃশ্যমান); (৩) **`realtime_sweep.php`** — আটকে-থাকা `ringing` সারি নিয়মিত `missed` হয়, যাতে "কল চলছে"/`BUSY` মিথ্যা না থাকে (গেট S1–S4)। **আপনার রান:** `tool/install-realtime-service.bat` (PC রিবুটের পরও স্বয়ংক্রিয়ভাবে) —wrapper-এর ১৭-লাইনের বাগ ফিক্স হয়েছে, টাস্ক `Last Result 255` থেকে এখন ঠিক হওয়া উচিত |

---

## ৭. সংযুক্তি — এই মূল্যায়নের প্রতিটি দাবির উৎস

`server/api/config.php:26,101,157,187,199-215` · `server/api/login.php:51-65` · `server/api/_chat_lib.php:25,222,237` · `server/schema.sql:418-421,356` · `admin/users.php:45,59-62,110,123,146,179` · `api/.htaccess:12-14` · `tool/realtime-server/server.js:41-43` · `lib/services/chat_service.dart:247-262` · `lib/services/sync_api.dart:235-255` · `lib/services/call_service.dart` (`speakerOn=false`, `_audioMaxBitrate`, `_tuneSenders`, `sampleQuality`) · `lib/models/call_models.dart` (`CallQuality.fromStats`) · `lib/models/chat_models.dart:235,256` (`read_seq`) · `lib/providers/chat_provider.dart` (`raiseAlerts`, `ensureAlertPermission`) · `lib/widgets/{call_host,message_alert_banner}.dart` · `android/app/src/main/kotlin/.../MainActivity.kt` (`notifyMessage`, `requestNotifPermission`, `vibrate`) · `AndroidManifest.xml` (POST_NOTIFICATIONS, VIBRATE) · পরীক্ষা-ফল: `flutter test` ৩৪৪/২/১, `realtime-check` ১৫/১৫, `call-smoke` ২১/২১, `throttle-check` ৯/৯, `admin-inbox-check` ১১/১১, `call-check` ১৫/১৫, `aapt` +58 · PHP রান-টাইম: `password_hash(PASSWORD_ARGON2ID)` → `$argon2id$v=19$m=6…`, `password_verify=yes` (XAMPP PHP 7.4.33) · আগের বিস্তারিত: `PLAN-MESSAGING-CALL.md` §১১.৫–§১১.৯
