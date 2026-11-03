# গ্রুপ কল — mesh ≤৪ (P৯) — ডিজাইন ও বাস্তবায়ন পরিকল্পনা

**তারিখ:** 2026-11-03 • **বেসলাইন:** `v2.1.2+66`, HEAD `cb76a0a` (কমিট-বন্ধ, D-২)
**রোডম্যাপ:** `PLAN-MESSAGING-CALL-V4-REVIEW-ROADMAP.md` → ধাপ ৮ (P৯ অর্ধ)
**স্টেটাস:** 🟢 **স্লাইস ১–৫ কোড-সম্পন্ন ও টেস্ট-যাচাই (২০২৬-১১-০৩ রাত)** · 🔴 **৩+ ফোনে আসল অডিও (মিক্স/প্রতিধ্বনি/CPU) এখনো অ-মাপা** (ল্যাবে ২টি ফোন)

> **স্লাইস ১ (ডেটা) ✅:** `tool/mesh-migrate.php` — `--dry-run` → ব্যাকআপ → `--apply` → `--verify`।
> মাপা: ব্যাকআপ `tool/../_db_backup/pre-mesh-20261103-132126.sql` (১৭,৫৮৭ বাইট, ৫৪ সারি),
> `callee_user_id` NOT NULL → NULL, `call_participants` তৈরি, **পুরোনো ১৯টি সেশন অক্ষত**
> (callee-সহ ১৯ → ১৯), `--verify` → `MESH_SCHEMA_OK`, দ্বিতীয় `--apply` = পরিবর্তন নেই
> (ইডেম্পোটেন্ট)। **শিক্ষা:** এই পিসিতে `mysqldump` হ্যাং করে ০-বাইট ফাইল দেয়
> (`SHOW PROCESSLIST`-এ কোনো কুয়েরিই না) → ব্যাকআপ এখন PHP থেকেই `REPLACE INTO` লেখা হয়।
>
> **স্লাইস ২ (API) ✅:** `_call_lib.php`-এ `CALL_MAX_PEERS=4`, `call_is_group/is_member/
> participants/add_participants/peer_set/peer_forget_all/resolve_session`,
> `call_open_session`+`call_expire_stale` এখন participant-ও দেখে; `call_create.php`-এর গ্রুপ
> শাখা (আগের `GROUP_CALL_LATER` বিদায়); নতুন `call_peer.php`। **গেট
> `tool/group-call-check.php` G1–G17 সবুজ** (G8b CALL_FULL, G10 CALLEE_BUSY participant-
> দেখে, G13b creator-ছেড়া=সবাই বন্ধ, G15 টাইমআউটে সেশন+সবার সারি `missed`, G15b দেরি-আসা
> accept 400, G16 চূড়ান্ত-পরে 409, G17 আসল হিসাব অক্ষত)। রিগ্রেশন: `call-check` **১৯/১৯**
> (K4 নতুন চুক্তিতে: `GROUP_CALL_LATER` আর আসে না), `background-ring` **R1–R7** সবুজ।
>
> **স্লাইস ৩ (সিগন্যাল) ✅:** `server.js`-এ রিং-নজরের কী এখন **`call_id + ':' + to`**
> (`ringKey/clearRingKey/clearRing(callId,to)/resolveRing`) — একই কলে একাধিক পিয়ারের নজর
> আলাদা। **গেট R23** (দুই পিয়ার: অ্যাক-না-করারই শুধু `unconfirmed`) ws-তে সবুজ; সাথে
> R21/R22 অক্ষুণ্ণ।
>
> **স্লাইস ৪ (রাজ্য/Dart) ✅:** `CallPeer`/`PeerState` + `CallMachine.myId/peers/startGroup/
> receiveGroupIncoming/selfJoined/peerEvent/groupTick/resolveSessionState/resolveEndReason`,
> `_applyResolution` (peerEvent ও groupTick একই নিয়ম), `reset()`-এ peers পরিষ্কার।
> **নতুন `test/group_call_machine_test.dart` ১৫টি কেস** — সার্ভার §৩-এর সঙ্গে আচরণ-মিল
> (যেমন: active-এ যাওয়ার পর বাকি রিং-এ থাকলে সেশন `ringing`-এ ফেরে না = গেট G6-এর প্রতিরূপ)।
> `flutter analyze` ০ · কল-টেস্ট ৪৮/৪৮।
>
> **স্লাইস ৫ (মিডিয়া+UI) — কোড ✅, অডিও অ-মাপা 🔴 (২০২৬-১১-০৩ রাত):**
> * **নতুন ফাইল:** `lib/services/rtc_peer_engine.dart` (অ্যাবস্ট্রাক্ট `RtcPeerEngine` +
>    প্লাগিন-ব্যাকড `WebRtcPeerEngine`; LAN-only ICE, Opus ৪০kbps — ১-to-১-এর
>    ফোনে-যাচাই-করা কনস্ট্রেইন্টই `_mediaConstraints()` থেকে শেয়ার),
>    `lib/services/call_peer_link.dart` (প্রতি-পিয়ার SDP/ICE ক্রম + মুলতুবি→ফ্লাশ),
>    `lib/screens/group_call_screen.dart` (টাইল গ্রিড, প্রতি-ব্যক্তির অবস্থা, মিউট/স্পিকার/ছেড়া)।
> * **CallService-এ গ্রুপ-শাখা:** `startGroup/acceptGroup/declineGroup/leaveGroup/
>    _handleGroupSignal/_linkFor/sampleGroupQuality` + `updates`-সিদ্ধান্ত: **১-to-১ পথ
>    (ফোনে যাচাইকরা) মোটেই বদলায়নি**, গ্রুপ আলাদা লিংক-ম্যাপে চলে।
>    **পরিচয়-করিয়ে-দেওয়ার নিয়ম:** *যে পরে যোগ দেয় সেই offer করে* — ডাকিনী `accept`-এর
>    পর `roster` পাঠায়, যোগদানকারী তালিকার প্রত্যেককে সরাসরি `offer` → P2P (ডাকিনী মাধ্যম নয়)।
>    DB-তে নিজের সারি যায় `call_peer.php` দিয়ে (active/declined/left); **গ্রুপে
>    `call_state.php`-এ `ended`/`missed` পাঠানো হয় না** (ডাকিনী ছাড়া বাকিরা — গেট G13b/G15)।
> * **যাচাই (মাপা):** `test/group_call_service_test.dart` **১৭** +
>    `test/group_call_screen_test.dart` **৬** (ফেক ইঞ্জিন/API/ট্রান্সপোর্ট) ·
>    `flutter analyze` **০** · ফুল-স্যুট **৪৬৭ পাস / ২ স্কিপ / ০ ফেল**।
>    টেস্ট **চারটি আসল বগ ধরেছে**: (১) একই স্ক্রিনে দুটি FAB → **Hero ট্যাগ সংঘাত**
>    (নেভিগেশনে অ্যাসার্শন; `heroTag` বসানো), (২) ব্যস্ত অবস্থায় উপেক্ষিত ডাক
>    `creatorId` মুছে দিচ্ছিল (ভুল পাশে সিগন্যাল), (৩) `bye` শুধু খোলা লিংকে
>    যাচ্ছিল (লিংক-বিহীন পিয়ারের টাইল অ্যাপডেট হতো না → peer-তালিকা থেকে পাঠানো),
>    (৪) স্ক্রিন service-listener ছাড়া টাইমারের (১ সে.) অপেক্ষায় স্থিত হতো।
> * **এই ল্যাবে মাপা যায় না (সৎভাবে বলা):** ৩ জনে একসাথে **আসল অডিও**
>    (মিক্স/প্রতিধ্বনি/বিলম্ব), প্রতি-ফোনে ৩টি ডাউনলিংকের CPU/তাপ, আর
>    `bindPeerRenderer` দিয়ে ভিডিও টাইল (UI অডিও-প্রধান — §৭-এর সিদ্ধান্ত)।
>    **T-১৯ (AP-isolation)** ও এই রাউন্ডেই মাপা যাবে।
> * **সীমা (নতুন, নথিভুক্ত):** **কল চলতে থাকলে পরে কাউকে ডাকা যায় না** — সার্ভার
>    এক `call_create`-এই অংশগ্রহণকারীর সারি বানায়; mid-call join-এর জন্য নতুন
>    ইভেন্ট/এন্ডপয়েন্ট লাগে (**P১০**)। তাই বাছনি হয় ডাকার আগেই (থ্রেড-হেডার শিট,
>    সর্বোচ্চ ৩ আমন্ত্রিত = আপনাসহ ৪)।

---

## ০. সমস্যা এবং যা আগে থেকেই সত্য (কোড-প্রমাণ)

| # | সত্য (মাপা) | কীতে বাধা |
|---|---|---|
| ১ | `call_create.php:21` গ্রুপ conv-তে `GROUP_CALL_LATER` 400 দেয় | গ্রুপ কল কোনোভাবেই সম্ভব নয় |
| ২ | `call_create.php:25` ক্যালি বের হয় `conv.user_a`/`user_b` থেকে | ৩+ সদস্যের মডেলে `user_a/user_b` জোড়া-ধারণাই বহন করে না |
| ৩ | `call_sessions.callee_user_id CHAR(36) NOT NULL` (`schema.sql:504`) | এক সেশনে এক-ই প্রতিপক্ষ; NULL ছাড়া গ্রুপ-সারি অসম্ভব |
| ৪ | `_call_lib.php:72 call_open_session()` জিজ্ঞেসে `caller_user_id = ? OR callee_user_id = ?` | গ্রুপ-অংশগ্রহণকারী "ব্যস্ত" ধরা পড়ত না |
| ৫ | `CallMachine` (খাঁটি Dart)-এ **একটি** `peerId`, একটি `_pc` (`call_service.dart:29`) | N−১ পিয়ারের অফার/আনসার/ICE/স্টেট রাখার জায়গা নেই |
| ৬ | Node `relaySignal()` `to`-ভিত্তিক রিলে + `verifyConv()` সদস্যপদ PHP থেকে (R১১/R১৩ প্রমাণিত) | **এটিই আমাদের মূল সুবিধা** — বহু-পিয়ার রিলে সার্ভারে নতুন প্রোটোকল ছাড়াই চলে |
| ৭ | `watchRing()` নজর রাখে **`call_id`-ধরে** (`server.js`) | একই `call_id`-তে ৩ জনকে ডাকলে নজর মিশে যাবে — **কম্পোজিট কী দরকার** |
| ৮ | রিং-অ্যাক (`event:'ack'`) ইতিমধ্যেই আছে (R২১/R২২ মাপা) | মেশে প্রতি-পিয়ার আলাদাভাবে অ্যাক/আনকনফার্মড দেখাতে হবে |

---

## ১. সিদ্ধান্ত: কোন ডিজাইন, কেন (বিকল্প-তুলনা)

### (ক) ✅ বাছা — একটি সেশন-সারি + `call_participants` টেবিল
`call_sessions` = **কলটির পরিচয় ও সামগ্রিক অবস্থা** (audit, duration, quality);
নতুন `call_participants` = **প্রতি ব্যক্তির অবস্থা** (ringing/active/declined/missed/left)।

* **লাভ:** `call_events`-এর অডিট-ধারা অক্ষত (এক কল = এক ইভেন্ট-সিকোয়েন্স); "কে কে আছে" এক কুয়েরি;
  অংশগ্রহণকারী যোগ/ছাড়ার রেকর্ড প্রতি-ব্যক্তিতে থাকে; ১-to-১ পথ স্থির (participant ১ জন)।
* **খরচ:** `callee_user_id` NULL-যোগ্য করা (additive মাইগ্রেশন), `call_open_session()`-এর জিজ্ঞাস
  participant-টেবিলসহ প্রসার, session-অবস্থা নির্ণয়ের নিয়ম (নিচে §৩)।

### (খ) ❌ প্রতি-জোড়ায় আলাদা সেশন-সারি (`caller→peer` × N)
* ৪ জনে ৬ সারি (অথবা ৩ সারি তারার মতো) → "এই কলটি কি এখনো চলছে?" মাপা জটিল, `duration_s`/কল-রিফিউ
  প্রতি সারিতে আলাদা হয়ে অডিট দুর্বল; `call_events` ফুলে যায়; UI-তে "একটি কল" ধারণা ভাঙে।

### (গ) ❌ SFU/মিডিয়া-গেটওয়ে (D-৫)
* এই LAN-পর্যায়ে **না**: Node-তে RTP-ফরওয়ার্ডিং = নতুন প্রোটোকল + মিডিয়া-স্থিতিশীলতার ঝুঁকি;
  ≤৪ জনে mesh যথেষ্ট (প্রতি ফোনে ≤৩টি ডাউনলিংক/আপলিংক স্ট্রিম)। SFU সিদ্ধান্ত D-৫-তেই পড়ে থাকে।

---

## ২. স্কিমা মাইগ্রেশন (additive, idempotent, ব্যাকআপ-পূর্বক)

```sql
-- §২০: গ্রুপ কল (P৯) — callee NULL-যোগ্য + প্রতি-অংশগ্রহণকারীর অবস্থা
-- (মাইগ্রেশন-ব্লক `information_schema` চেকসহ, বাকিগুলোর মতোই idempotent)
ALTER TABLE call_sessions MODIFY COLUMN callee_user_id CHAR(36) NULL;

CREATE TABLE IF NOT EXISTS call_participants (
  call_id     CHAR(36) NOT NULL,
  user_id     CHAR(36) NOT NULL,
  -- creator = যিনি ডেকেছেন; invited = ডাক-প্রাপ্ত (পরে join/decline)
  role        ENUM('creator','invited') NOT NULL DEFAULT 'invited',
  state       ENUM('ringing','active','declined','missed','left') NOT NULL DEFAULT 'ringing',
  joined_at   DATETIME NULL,
  left_at     DATETIME NULL,
  end_reason  VARCHAR(40) NULL,
  PRIMARY KEY (call_id, user_id),
  KEY idx_cp_user (user_id, state),
  CONSTRAINT fk_cp_call FOREIGN KEY (call_id) REFERENCES call_sessions(id) ON DELETE CASCADE,
  CONSTRAINT fk_cp_user FOREIGN KEY (user_id) REFERENCES users(id)     ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
```

* **ঝুঁকি-নিয়ন্ত্রণ (আপনার নিয়ম):** প্রথমে `--dry-run` (কী বদলাবে তা ছাপে), তারপর
  `_db_backup/pre-mesh-<ts>.sql`, তারপর `ALTER` + `CREATE`, শেষে `SHOW COLUMNS`/`COUNT(*)` মিলিয়ে
  যাচাই। `MODIFY … NULL` সারির অবস্থান বদলায় না (একই কলাম-ধরন, শুধু NOT NULL সরানো) —
  ১৯টি বিদ্যমান `call_sessions` সারি অক্ষত থাকবে বলে প্রমাণ করা হবে (আগে/পরে COUNT + একটি নমুনা-সারি)।
* **১-to-১ পথ ভাঙে না:** পুরোনো সারিতে `callee_user_id` মান-ই থাকে; participant সারি শুধু **নতুন**
  কলেই বসে (পুরোনোতে না-থাকাটাই স্বাভাবিক)।

---

## ৩. অবস্থার নিয়ম (session ↔ participants)

**নতুন ধ্রুবক:** `CALL_MAX_PEERS = 4` (creator + ৩জন)।

| ঘটনা | participant | session |
|---|---|---|
| create (গ্রুপ) | creator `active`-পথে পরে; invited-রা `ringing` | `ringing` |
| কেউ একজন ধরল (`accept`) | সে `active`, `joined_at=NOW()` | প্রথম `active` → session `active` + `connected_at` |
| অস্বীকার | সে `declined` | `active` কেউ না-থাকলে → `declined` |
| রিং ৪৫ সে. → টাইমআউট | সে `missed` (`ring_timeout`) | `active` কেউ না-থাকলে → `missed` |
| অংশগ্রহণকারী চলে গেল | সে `left`, `left_at` | বাকি `active` ≥১ → session `active`; নাহলে `ended` (`all_left`) |
| creator বন্ধ করল | বাকি সবাই `left` | `ended` (`hangup`), `duration_s` সার্ভার-ঘড়িতে |
| সর্বোচ্চ ১ ঘণ্টা | বাকি সবাই `left` | `failed` (`max_duration`) |
| ৫মজনকে ডাকা | — | **409 `CALL_FULL`** — “এক কলে সর্বোচ্চ ৪ জন” |

`call_expire_stale()` এখন **দুই পাশেই** চালাবে: `caller_user_id`/`callee_user_id` +
`call_participants`-এর `user_id` (N-কল ধরে `missed`/`failed`), যাতে কেউ স্থায়ী `BUSY` না থাকে।

---

## ৪. API পৃষ্ঠ (কী বদলায় / কী নতুন)

* **`call_create.php`** — গ্রুপ-শাখা চালু:
  `POST {conversation_id, mode?, callee_user_ids:[…]}` → ১-to-১-এর `callee_user_id` ফর্মও আগের মতোই
  চলবে (**ব্যাকওয়ার্ড-কম্প্যাটিবল**: পুরোনো APK শুধু `callee_user_id` পাঠায়)।
  যাচাই: সদস্যপদ (creator) → প্রতি আমন্ত্রিত conv-এর **সক্রিয়** সদস্য → মোট ≤৪ → সবার `call_open_session` খালি
  → সারি + participant সারি + `call_event(create)`। রেসপন্স: `{call_id, mode, state, peers:[{user_id,name}]}`।
* **`call_peer.php` (নতুন)** — প্রতি-অংশগ্রহণকারীর অবস্থা:
  `POST {call_id, state:'active'|'declined'|'left'}` (নিজের জন্যই কেবল; `by` = টোকেনের ইউজার)
  → session-নিয়ম (§৩) স্বয়ংক্রিয়। ব্যর্থ/ভুল রূপান্তর → 400/409, পুরোনো `call_state.php`-এর মতোই dedupe।
* **`call_state.php`** — সেশন-স্তরে (ended/canceled/failed/active) আগের মতো; মেশে session `ended`
  পাঠানোর দায়িত্ব creator-এর, আর শেষ-অংশগ্রহণকারী ছাড়লে `call_peer.php` সেটি নিজেই করে।
* **`ws` সিগন্যাল** — **নতুন কোনো ধরনের বার্তা নয়**: `ring`/`accept`/`offer`/`answer`/`ice`/`hangup`/`busy`/`ack`,
  প্রতিটিতেই `to` = পিয়ারের user_id (Node `relaySignal` আগে থেকেই `to`-রাউটিং + PHP-সদস্যপদ যাচাই করে)।
  মেশের জন্য দরকার শুধু **নজরের কী কম্পোজিট** করা: `watchRing(call_id, to)` → `pendingRings` key
  `call_id + ':' + to`, নইলে ৩ জনের অ্যাক/আনকনফার্মড মিশে যাবে (§০.৭)।

---

## ৫. Dart স্তর (খাঁটি-রাজ্য আগে, প্লাগিন পরে)

* **`CallMachine`-এ যোগ হয়** (টেস্টযোগ্য, `flutter_webrtc` স্পর্শ করে না):
  `Map<String, CallPeer> peers` — `CallPeer{userId, name, state: ringing|active|declined|missed|left,
  offerSent, answerReady, iceReady, muted, lastError?}`;
  `startGroup(id, peers, now)`, `peerAccept(uid)`, `peerDecline(uid)`, `peerLeave(uid)`,
  `resolveSession(now)` → `{sessionState, everyoneGone}`, `static const maxPeers = 4`,
  `bool get isGroup => peers.length > 1`।
  ১-to-১ আচরণ অপরিবর্তিত (`peers`-এ একটি এন্ট্রি = আজকের `peerId`)।
* **`CallService`**: `Map<String, RTCPeerConnection> _pcs` + প্রতি-পিয়ার
  `_pendingSdp`/`_pendingIce`/`_remoteStreams`; **অডিও মিশ্রণ** = সব রিমোট audio track একটি
  সমন্বিত `MediaStream`-এ যুক্ত করে একটাই রেন্ডারে (দ্বৈত-স্রোত আটকাতে); ভিডিও টাইল প্রতি-পিয়ার
  নিজের `RTCVideoRenderer`।
* **UI**: নতুন `lib/screens/group_call_screen.dart` (২×২ টাইল গ্রিড, প্রতি-টাইলে মিউট/নেট-অবস্থা,
  নিজের টাইলে ক্যামেরা সুইচ, “বাকি N জন” চিপ) — থ্রেড-হেডারে গ্রুপ কল বোতাম (≤৪ না-হলে সতর্কবার্তাসহ নিষ্ক্রিয়),
  `CallHost` রিং-স্টেটে `mode=group` হলে এই স্ক্রিন খুলবে।

---

## ৬. যাচাই-পরিকল্পনা (গভীর, ধাপে ধাপে)

| স্তর | কী মাপা হয় | টুল |
|---|---|---|
| DB | মাইগ্রেশন idempotent (২ বার চালান), `callee NULL` হয়, পুরোনো ১৯ সারি অক্ষত, participant FK CASCADE | `--dry-run` → apply → `SHOW COLUMNS`/`COUNT` মিল |
| API | ≤৪ সীমা (৫ম → 409 `CALL_FULL`), অ-সদস্য আমন্ত্রণ → 403, প্রথম accept → session `active`+`connected_at`, decline/timeout/leave-এর সর্বশেষ নিয়ম, `all_left → ended`, outsider `call_peer` → 403, শেষে নিজের সারি মোছা + আসল ডেটা অক্ষত | **নতুন `tool/group-call-check.php`** (G1–G17) |
| সিগন্যাল | **মাপা:** ২ পিয়ারের একই `call_id`-তে নজর আলাদা — যে অ্যাক করে নি শুধু তারই `signal:unconfirmed` (R২৩, **ws ২৩/২৩ ও wss ২২/২৩**; wss-র একমাত্র ফেল R১৬ = `ProxyTimeout` রান-বাকি)। **বাকি (স্লাইস ৫):** ৩ পিয়ারে সবাই অডিও পায় কি না, এক পিয়ার `bye`-তে বাকি দুইজনের স্ট্রিম টিকে থাকে কি না — সেগুলো আসল `RTCPeerConnection` ছাড়া মাপা যায় না | `tool/realtime-check.js` R২৩ (ws **ও** wss) + ফোনে ম্যানুয়াল |
| রাজ্য (Dart) | peer-transitions, session-resolution টেবিল, max-peers, ডুপ-ইভেন্ট, দেরি-আসা accept, শেষের-পরে লেখা | `test/group_call_machine_test.dart` (নতুন, ~১৫ কেস) |
| **অ-মাপা (স্পষ্ট)** | ৩+ ফোনে **আসল অডিও মিশ্রণ/প্রতিধ্বনি/বিলম্ব**, ভিডিও টাইল, AP-isolation-এ mesh candidate (T-১৯) | ফোনে ম্যানুয়াল — **এই ল্যাবে ২টি ফোন, তাই স্লাইস ৫ ডিভাইস-টেস্ট ছাড়াই ডকুমেন্ট-মতো সমাপ্ত ঘোষণা করা হবে না** |

`flutter analyze` ০ + ফুল-স্যুট পাস + প্রতিটি লাইভ গেট (realtime ws/wss, group-call, call-check,
chat-smoke, file-check, admin-inbox, …) + `diff -rq api server/api` — **প্রতি স্লাইসের শেষে**, শুধু সমাপ্তিতে নয়।

---

## ৭. ঝুঁকি ও প্রতিরোধ

| ঝুঁকি | প্রতিরোধ |
|---|---|
| মেশে ৩ জনে ৩টি ডাউনলিংক স্ট্রিম = ফোন ল্যাগ/গরম | `maxPeers=4` সার্ভার-বাধ্য + UI-তে আগেই সতর্কতা; প্রথম সংস্করণে অডিও-প্রধান (ভিডিও ১ টাইল + বাকি অডিও-অনলি "audio only" টগল — টগল না-থাকলে ভিডিও ৪৮০p) |
| অর্ধ-মরা participant সারি (ফোন সোয়াইপ-মারা) | `call_expire_stale()` participant-সহ + প্রেসেন্স-টাইমার; কেউ স্থায়ী `ringing` থাকলে §৩ অনুযায়ী `missed` |
| একই কল বনাম অন্য কলের সিগন্যাল মিশে যাওয়া | `call_id` + `to` ছাঁকনি (দুইয়েই মেলে, নইলে `ignoredSignals++`) |
| পুরোনো APK (১-to-১-only) গ্রুপ রিং পেলে কী করে? | সে `ringing` দেখিয়েও accept করলে নিজের একক-মোডে `_pc` খুলবে → **তারা ১ জনের সঙ্গে কথা বলবে, বাকিদের না** — গ্রহণযোগ্য ফলব্যাক; গ্রুপ-কলে শুধু নতুন সংস্করণ (+67) আমন্ত্রিত হবে (server `min_group_build` কনফিগ — ধরা যাক ফোনের versionCode থেকে) |
| গ্রুপ কলে অ্যাডমিন-অডিট কি কনটেন্ট দেখায়? | কল-কনটেন্ট কখনো DB-তে যায় না (§০.৬); কেবল মেটাডেটা (`call_participants`) → N-১৩-এর সঙ্গে সামঞ্জস্যপূর্ণ |

---

## ৮. স্লাইস-ক্রম (প্রতিটি আলাদাভাবে সবুজ গেটসহ)

1. **স্লাইস ১ (ডেটা):** schema §১৮-ক (`call_participants`) + §২০ (`callee_user_id` NULL) + লাইভ
   মাইগ্রেশন (dry-run → backup → apply → verify) — গেট: নিজের idempotency + পুরোনো সারি অক্ষত।
2. **স্লাইস ২ (API):** `_call_lib` (participant হেল্পার, composite open-session, stale-expire),
   `call_create.php` গ্রুপ-শাখা, `call_peer.php` → **`tool/group-call-check.php` G1–G17**।
3. **স্লাইস ৩ (সিগন্যাল):** `server.js`-এ `pendingRings` কম্পোজিট কী + মাল্টি-পিয়ার নজর →
   realtime **R২৩** ws ও wss-এ মাপা (R২৪/R২৫ = ৩-পিয়ার অডিও/`bye`-সহ্য — স্লাইস ৫-এর ফোন-টেস্টে)।
4. **স্লাইস ৪ (রাজ্য):** `CallMachine` peers/§৩ + `test/group_call_machine_test.dart` (~১৫) → analyze+test সবুজ।
5. **স্লাইস ৫ (মিডিয়া+UI):** `_pcs` ম্যাপ, অডিও-মিক্স, `group_call_screen.dart`, থ্রেড-হেডার বোতাম,
   `CallHost` শিফট → **ডিভাইস-টেস্ট ৩ ফোনে** (T-১৯)+ নথি/মেমোরি হালনাগাদ।

**কমিট:** ব্যবহারকারী “কমিট করো” না বলা পর্যন্ত নয় (D-২) — তবে স্লাইস ১–৪ শেষে DB+কোড রোলব্যাক-যোগ্য
অবস্থায় থাকবে (ব্যাকআপ + idempotent মাইগ্রেশন + শুধু-যোগ)।

---

## ৯. চূড়ান্ত রান (২০২৬-১১-০৩, ১৯:৫০–২০:০৫) — পুরো চেইন আবার

| চেক | ফল |
|---|---|
| `flutter analyze` | **No issues found!** |
| `flutter test` (ফুল-স্যুট) | **৪৪৫ পাস / ১ স্কিপ / ০ ফেল** (`All tests passed!`) |
| `tool/group-call-check.php` | **G1–G17 `GROUP_CALL_GATES_PASS`** |
| `tool/call-check.php` | **১৯/১৯ `ALL_GATES_PASS`** (K4 = গ্রুপে `GROUP_CALL_LATER` নেই) |
| `tool/background-ring-check.php` | **R1–R7 `BACKGROUND_RING_GATES_PASS`** |
| `node tool/realtime-check.js` (ws) | **২৩/২৩ `ALL_GATES_PASS`** (R২৩সহ) |
| `WS_URL=wss://…/ws/` (টানেল) | **২২/২৩** — শুধু **R১৬ ফেল** (Apache মরা টানেল ~৩০০সে. ধরে রাখে; `tool/enable-proxy-timeout.bat` আপনার রান, R-৯) |
| `file-check` / `ws-origin-check` / `chat-smoke` / `admin-inbox` / `video-call-check` / `browser-call-check` | সবুজ (A26c / L5 / T9 / A1–A14 / V1–V8 / B1–B10) |
| মিরর | `diff -rq api server/api` **পরিষ্কার**; `admin/`-এর তফাত শুধু আপনার নিজের ৫টি ফাইলে (`_guard`, `attendance`, `student`, `style.css`, `teacher_sticker_report.php`) — স্পর্শ করা হয়নি |
| DB শেষ-অবস্থা | users 7 / conversations 5 / messages 69 / call_sessions 20 / call_participants 0 / TEST-token 0 / এতিম বার্তা ০ — সাময়িক সব মোছা, আসল ডেটা অক্ষত |

**যাচাইকালে পাওয়া নতুন তথ্য → 🟡 ডেড-স্কিমা:** লাইভ DB-তে ২০২৬-১১-০৩ **১৫:৪৬**-এ তৈরি
`group_calls` + `group_call_participants` টেবিল দুটো এখনো আছে, **দুটোই খালি** এবং কোনো
PHP/Dart/JS কোড সেগুলো ছুঁয়েছে না (grep-প্রমাণ; `server/schema.sql`-ও নেই) — এগুলো
এই ডকের §১(খ) বাতিল নকশার অবশিষ্টাংশ। খালি-থাকাই বিপদ (কেউ ভাবতে পারে গ্রুপ-কল এখানে লেখে),
তাই মোছার টুল লেখা হয়েছে: **`php tool/drop-legacy-group-tables.php`** — ডিফল্ট `--dry-run`
(মাপা: দুটোই "আছে | সারি=0 | বহিঃ FK=0", `call_participants` আছে ✅), `--apply` শুধু
০-সারি + বহিঃ-FK-নেই + প্রতি-স্থাপন-আছে শর্তে `DROP` করে, আগে `SHOW CREATE TABLE` ব্যাকআপ
(`_db_backup/legacy-group-DDL-<সময়>.sql`) রাখে। **রান করা হয়নি** — আপনার অনুমোদনের অপেক্ষায়।

**আরেকটি মাপা নকশা-তথ্য:** রান-চলাকালীন আপনার নিজের দুই অ্যাকাউন্টের (`zahidbd30 → zahidbd25`)
একটি লাইভ ১-to-১ কল `ringing` অবস্থায় দেখা গেছে (সার্ভার-রো ১৯:৫০:৫১)। গেটগুলো সেই সারি ছুঁয়েছে না
(প্রতিটি গেটের শেষ লাইনে `call_sessions` before=after) — তবে সেটি এখনও DB-তে `ringing`-এ পড়ে আছে,
কারণ এক্সপায়ার **লেজি/lazy** (সংশ্লিষ্ট ইউজারের পরের API-কলে `call_expire_stale` চলে)। পরের কলেই
স্বয়ংক্রিয় `missed` হবে; না চাইলেও কোনো সমস্যা নেই।
