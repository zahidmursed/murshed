# 📡 Messaging + File Transfer + Audio/Video Call — v3.0 Enhanced Plan (Realize, Evaluate, Strengthen)

> **Date:** 2026-11-02 রাত | Baseline: v2.1.1+47, cb76a0a | Status: P1✅ P2✅ P3✅ F4✅ P4✅
> **Target:** LAN-only → Hybrid LAN-ready → Internet-ready evolution

## ১. রিয়েলাইজেশন — আসলে কী বানানো হয়েছে?

তুমি ইতিমধ্যে যে জিনিসটা বানিয়েছো সেটা **green-field নয়, brown-field success**:
- **Auth ভিত্তি:** `users` UUID + role + `auth_tokens` device_id + last_seen_at — এটা chat/call এর জন্য perfect foundation
- **Sync ইঞ্জিন:** rev-based pull/push + local-first SQLite — message offline queue একই প্যাটার্নে বসে
- **Realtime:** Node v24.18.0 দিয়ে LAN-bound WebSocket সার্ভার চলছে, নোটিশ latency 52-406ms, 15/15 call-check পাস
- **Chat:** 1-to-1 + group + admin inbox, seq ordering, client_msg_id dedup, delivery receipt
- **Call:** State machine 16/16, foreground ring UI, echo fix (default earpiece, not speaker), Opus 40kbps + jitter/buffer stats
- **Alert:** 3-tier — HIGH importance native notification + in-app banner + vibration fallback, auto-scroll + "N নতুন ↓" pill

**প্রমাণিত গেট:**
- chat-smoke 21/21, realtime-check 15/15 (আগে 12), throttle 9/9, admin-inbox 11/11, call-check 15/15, flutter test 344 pass / 2 skip / 1 pre-existing fail

এটাই real — কাগজে নয়, কোডে।

## ২. মূল্যায়ন — কোথায় শক্ত, কোথায় ফাঁক?

### ২.১ স্কোরকার্ড v3 (0-3)

| স্তর | এখন | v3 লক্ষ্য | মূল্যায়ন |
|---|---|---|---|
| পরিচয়/অনুমোদন | 2.5 | 3 | token revoke UI নেই, plain password — **P0 blocker** |
| Presence | 1.5 → আগে 0.5 ছিল | 2.8 | ws-based presence হয়েছে, কিন্তু heartbeat + disconnect detection দুর্বল |
| Message Storage | 2.5 | 3 | আছে, কিন্তু FTS, pagination index, soft-delete GC নেই |
| Transport | 2.0 | 3 | ws আছে, কিন্তু `proxy_wstunnel` OFF, self-signed cert, reconnect backoff naive |
| Chat UI | 2.5 | 3 | alert+scroll হয়েছে, কিন্তু reply/thread, mention, read-receipt UI বাকি |
| Delivery Guarantee | 2.5 | 3 | dedup আছে, কিন্তু outbox retry exponential নয় |
| Audio Call Foreground | 2.5 | 3 | কাজ করে, দুই ফোনে audio-road manual বাকি |
| Audio Background | 0.5 | 2.5 | FCM নেই — এটাই সবচেয়ে কঠিন, LAN push gateway লাগবে |
| Attachment | 1.0 | 3 | RAM-এ পুরো ফাইল লোড (F9) — OOM risk, chunking নেই |
| Group | 1.5 | 3 | members টেবিল আছে, mesh 4 জন — 5+ হলে SFU দরকার |
| Security | 1.0 | 3 | cleartext HTTP + plain password — chat বসানোর আগে fix মাস্ট |

**Overall: 1.8/3 → Production LAN ready 70%, Internet ready 30%**

### ২.২ 3টি Critical Risk যা v2 তে underestimate হয়েছে

1. **F1 — Cleartext:** LAN হলেও ARP spoofing এ chat sniff হবে। ws:// না, wss:// mandatory।
2. **F9 — File RAM Load:** `sync_api.dart:235-255` — 100MB ভিডিও পাঠালে অ্যাপ crash।
3. **F5 — Background:** Android 12+ Doze + Xiaomi AutoStart — foreground service ছাড়া ws 30s এ মরে। FCM না থাকলে LAN-এও UDP wakeup লাগবে।

## ৩. শক্তিশালীকরণ — v3 Architecture

### ৩.১ P0 — Security Hardening (Chat-এর আগে মাস্ট, 1 দিন)

```
[ ] PASSWORD_STORAGE: plain → argon2id (PHP password_hash)
[ ] Apache: proxy + proxy_wstunnel + proxy_http + ssl + rewrite ON
     LoadModule proxy_wstunnel_module modules/mod_proxy_wstunnel.so
[ ] vhost: /ws → ws://127.0.0.1:3001/  (wss via :443)
[ ] Self-signed → mkcert local CA (PC + phone এ install), Chrome/Firefox trusted
[ ] Login throttle: IP + user, 5 fail → 15min, audit table login_attempts
[ ] Token: short-lived 24h + refresh token 7d, revoke-all UI in admin
[ ] ws_auth.php: origin check + rate limit 60msg/min/user
```

### ৩.২ Transport v3 — Reconnect & Presence (P2 সংস্কার 3)

```dart
// lib/services/ws_service.dart
- heartbeat: ping 20s, pong timeout 10s → offline mark
- backoff: 1s,2s,4s,8s,16s,30s capped + jitter
- last_seen_at: ws connect/disconnect এ touch, not only sync
- presence: Map<userId, {online, lastActive, device}>
- notice-bus: event:presence + event:typing + event:msg
```

Test: `tool/realtime-check.js` এ R16: disconnect 35s → presence offline

### ৩.৩ Message v3 — Reliability & Search

**MySQL:**
```sql
conversations: id, type ENUM('direct','group','custom'), name, created_by, created_at, avatar_url
conversation_members: conv_id, user_id, role ENUM('admin','member'), joined_at, muted_until
messages: id BIGINT AUTO_INCREMENT, conv_id, sender_id, client_msg_id VARCHAR(64) UNIQUE, 
  seq BIGINT, body TEXT, type ENUM('text','system','file','call_log'), 
  reply_to BIGINT, deleted_at, created_at, INDEX(conv_id, seq)
message_status: message_id, user_id, status ENUM('sent','delivered','read'), at TIMESTAMP
```

**Dart SQLite:** same + FTS5 virtual table for search

**Delivery:**
- client_msg_id = uuid v4, server dedup 24h window
- seq = per-conversation monotonic, server-side transaction
- outbox: SQLite queue, retry exponential (1s,5s,15s,60s), max 10 try → failed badge

### ৩.৪ File Transfer v3 — Dual Path + Chunking (P7, F10 আগে)

**দুই পথ, কিন্তু v3 তে smart:**

1. **Server-stored (default):** chunked upload 1MB, SHA256 per chunk, resumable, magic-byte + mime check
   - `POST /api/file/init` → file_id, total chunks
   - `POST /api/file/chunk` → chunk index + hash
   - `POST /api/file/commit` → merge, scan
   - Download: Range request support

2. **LAN P2P fast path (optional):** sender → ws → receiver: `file:offer {file_id, size, name, md5, ip:port}` → receiver fetch via `http://sender_ip:8081/file/{id}` (Flutter http server mini)
   - Same Wi-Fi check: if both in 192.168.x.x/24 → offer P2P, else server
   - Progress UI: 0-100%

**Fix F9:**
```dart
// never read whole file
final stream = File(path).openRead();
await for (chunk in stream) { upload chunk }
```

Limit: image 10MB, video 100MB, doc 50MB, total per user 500MB (quota table)

### ৩.৫ Call v3 — Audio → Browser → Video

**P3b — Admin Browser ↔ App (next):**
- Admin panel https://localhost (mic permission)
- JS: `navigator.mediaDevices.getUserMedia` + RTCPeerConnection same signaling
- ws: same room logic, `peerType: browser`
- Test: PC Chrome + Android app 2-way

**P5 — Background Ring (LAN workaround, no FCM):**
- ForegroundService: `android:foregroundServiceType="microphone|phoneCall"` + full-screen intent
- Keep ws alive: WorkManager 15min + AlarmManager exact + `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` prompt
- Xiaomi/Oppo: guide to AutoStart + Lock task
- UI: incoming call screen even when app killed (Flutter `flutter_callkeep` alternative custom)

**P6 — Video:**
- Same signaling, add video track, camera switch, mute
- Bandwidth: simulcast off (LAN), resolution 480p default, 720p toggle
- `getStats` video: `framesDropped`, `qp`, `bitrate`

**P9/P10 — Group Call:**
- 2-4: mesh (current)
- 5-8: SFU needed — Janus/mediasoup on same PC (Node alternative: `werift` SFU)
- Plan: Phase 1 limit 4, Phase 2 SFU

### ৩.৬ Observability v3

- `call_sessions`: duration_s, end_reason, avg_rtt, max_jitter, packet_loss, device info
- `message_metrics`: delivery latency p50/p95
- Admin dashboard: active ws connections, presence list, call quality heatmap
- `flutter analyze 0` + `tool/*-check` CI gate pre-commit

## ৪. Roadmap v3 — Prioritized

| Phase | কাজ | সময় | Gate |
|---|---|---|---|
| **P0** | Security: argon2, wss, proxy_wstunnel, throttle | 1 দিন | login + ws wss |
| **P2.3** | Presence + heartbeat + backoff | 0.5 দিন | realtime-check 16/16 |
| **P3b** | Browser ↔ App audio (PC Chrome) | 1 দিন | call-check browser 4/4 |
| **P5** | Background ring (foreground service) | 2 দিন | manual: app killed → ring |
| **F10** | File chunked upload fix F9 | 1 দিন | 100MB upload no OOM |
| **P7** | File transfer dual path | 2 দিন | file-check 10/10 |
| **P6** | Video 1-1 | 1.5 দিন | video-check |
| **P9** | Group call 4 mesh limit + UI | 1 দিন | group-call 4-way |

Total: ~9-10 working days for full LAN production.

## ৫. চূড়ান্ত শক্তিশালী সিদ্ধান্ত

1. **LAN স্কোপই তোমার superpower:** TURN/STUN বিলিং বাদ — কিন্তু wss + chunking + background এই তিনটি না করলে LAN-এও "বগ" মনে হবে।
2. **File আগে, Video পরে:** User file পাঠাতে চায় chat-এ — video পরে।
3. **Background ছাড়া call অর্ধেক:** FCM ছাড়া LAN push — foreground service + battery guide বাধ্যতামূলক, না হলে "কল আসে না" complain আসবেই।

> v2 তোমাকে 70% LAN production এ নিয়ে গেছে। v3 তোমাকে 100% LAN + 40% Internet-ready করবে — একই PC, একই Wi-Fi, কোনো VPS ছাড়া।

---
### প্রমাণ-চেইন
`ws_auth.php`, `proxy_wstunnel`, `sync_api.dart:235-255`, `MainActivity.kt notifyMessage`, `call_service.dart opus 40kbps`, `call_quality_test.dart 8/8`, `chat_alert_test.dart 8/8`
