# PLAN — ব্যবহারকারী ও প্রোফাইল ব্যবস্থাপনা (User & Profile Management)

**তারিখ:** ২০২৬-১১-১৮ · **স্ট্যাটাস:** প্রস্তাব (কোড লেখা শুরু হয়নি)
**ভিত্তি:** বর্তমান কোডবেস পরিদর্শন (২০২৬-১১-১৮) — অ্যাডমিন প্যানেল, `server/api`, Flutter অ্যাপ, লোকাল DB
**পরিধি:** প্রশাসনিক অ্যাকাউন্ট (admin) ও শিক্ষক-অ্যাকাউন্ট (teacher) — লগইন, প্রোফাইল, পাসওয়ার্ড, সেশন, আবেদন/অনুমোদন।
**পরিধির বাইরে:** ছাত্র-প্রোফাইল (`admin/student.php`, `students.php` — আলাদা ও পরিণত), শিক্ষক-ডিরেক্টরি ডেটা (`teachers` টেবিল, `teachers.php`), কল/চ্যাটের কার্যকারিতা।

---

## ১. লক্ষ্য ও নীতি

1. **অফলাইন-ফার্স্ট অটুট** — অ্যাকাউন্ট-ফিচার কখনো অ্যাপের মূল কাজ আটকাবে না; নেট/লগইন ছাড়া আগের মতোই চলবে।
2. **একই নিয়ম দুই পাশে** — অ্যাডমিন প্যানেল ও অ্যাপে পাসওয়ার্ড/স্ট্যাটাস/সেশন-নীতি অভিন্ন।
3. **কোনো প্লেইনটেক্সট নয়** — শুধু `password_hash` (argon2id/bcrypt); অ্যাডমিনও পাসওয়ার্ড *দেখবে* না, *নতুন সেট* করবে।
4. **অ্যাডিটেবল** — কে কখন কার অ্যাকাউন্টে কী করল, তা টেবিলে থাকবে।
5. **Additive migration** — পুরোনো টেবিল/ডেটা মুছে না; দুইবার চালালেও নিরাপদ।
6. **প্রতি ধাপে গেট** — `PASS/FAIL` ছাড়া কোনো ধাপ "সম্পন্ন" নয়; লাইভে ফাইল/মাইগ্রেশন আপনি upload করবেন।

---

## ২. বর্তমান অবস্থা (প্রমাণসহ)

### ২.১ অ্যাডমিন প্যানেল

| ক্ষমতা | কোথায় | মন্তব্য |
|---|---|---|
| ইউজার-তালিকা, সার্চ-ছাড়া | `server/admin/users.php:295` | ১০ ইউজার এখন; search/filter/pagination নেই |
| নতুন ইউজার তৈরি | `users.php:195` | `username` সেট হয় না, পাসওয়ার্ড সর্বনিম্ন **৬** অক্ষর |
| অ্যাডমিন-নির্ধারিত পাসওয়ার্ড | `users.php:217` | নতুন পাসওয়ার্ড সেট → সব টোকেন বাতিল |
| ডিভাইস-সেশন দেখা/বাতিল | `users.php:228`, `:235` | `auth_tokens`-এর ডিভাইস-তথ্য সহ |
| ভূমিকা বদল | `users.php:238` | শেষ admin সুরক্ষিত |
| স্থগিত/সক্রিয় | `users.php:251` | কারণ/কখন/কে — কিছুই সংরক্ষণ হয় না |
| ইউজার মুছে ফেলা | `users.php:269` | **হার্ড ডিলিট**; `documents.captured_by` → NULL (attribution হারায়) |
| অ্যাপ-আবেদন অনুমোদন/বাতিল | `server/admin/registrations.php:27` | অনুমোদনে role সবসময় `teacher` |
| নিজের পাসওয়ার্ড বদল | `server/admin/change_password.php:47` | সব টোকেন বাতিল (নিজেরও) |
| পাসওয়ার্ড-ভুলে-যাওয়া | `server/admin/forgot.php` | **স্ট্যাটিক সাহায্য-পাতা** — SMTP নেই, অ্যাডমিন/CLI ভরসা |
| প্যানেল-লগইন | `server/admin/login.php:36` | throttle + `session_regenerate_id` + admin-only |
| নিজের প্রোফাইল পেজ | — | নেই; শুধু `change_password.php` |

### ২.২ API (`server/api`)

| বিষয় | প্রমাণ | মন্তব্য |
|---|---|---|
| লগইন | `login.php` | ইমেইল **বা** username; ডিভাইস-মেটাডেটা; brute-force throttle; `is_suspended` চেক |
| টোকেন | `login.php` + `config.php:93` | `TOKEN_DAYS = 60`; sliding নয় |
| রেজিস্ট্রেশন-আবেদন | `register.php` | IP-থ্রোটল, duplicate চেক, pending |
| **লগআউট** | — | **সার্ভার-এন্ডপয়েন্ট নেই** |
| **প্রোফাইল পড়া/বদল** | — | নেই (`login` রেসপন্সেই ইউজার-রো) |
| **নিজের পাসওয়ার্ড বদল** | — | নেই (শুধু অ্যাডমিন) |
| **সেশন-তালিকা/বাতিল** | — | নেই (শুধু অ্যাডমিন প্যানেল) |
| CLI | `create_user.php`, `set_password.php` | প্রথম-সেটআপ/রিকভারি |

### ২.৩ অ্যাপ (Flutter)

| বিষয় | প্রমাণ | মন্তব্য |
|---|---|---|
| লগইন/আবেদন/লগআউট UI | `lib/screens/sync_screen.dart:485–630`, `:932` | সিঙ্ক-স্ক্রিনেই সব |
| লগআউট | `lib/services/sync_service.dart:359` | **শুধু লোকাল prefs মুছে** — সার্ভার-টোকেন ৬০ দিন বেঁচে থাকে |
| সংরক্ষিত পরিচয় | `lib/models/sync_models.dart:16–30` | email, teacherName, role, token |
| প্রোফাইল স্ক্রিন | — | নেই; শুধু স্ট্যাটাস-কার্ডে নাম/রোল |
| পাসওয়ার্ড বদল (নিজে) | — | নেই → শিক্ষককে অ্যাডমিনের কাছে যেতে হয় |
| পাসওয়ার্ড-ভুলে-যাওয়া | — | নেই |

### ২.৪ ডেটাবেজ (লোকাল মিরর, ২০২৬-১১-১৮)

- `users`: ১০টি (admin ১), `is_suspended=0`; সবগুলোতে `username` খালি; সক্রিয় টোকেন ৩০টি।
- `users.password_plain` এখনো **কলাম হিসেবে আছে** কিন্তু **০টি সারিতে মান** (লোকাল); `server/schema.sql`-এ ইচ্ছাকৃতভাবে নেই।
- `auth_tokens`: ৬০ দিনের টোকেন, ডিভাইস-মেটাডেটা সহ।
- `registration_requests`, `registration_attempts` আছে; **`user_audit` / `password_reset_requests` নেই।**

---

## ৩. ফাঁক ও অগ্রাধিকার

| # | ফাঁক | ঝুঁকি | অগ্রাধিকার |
|---|---|---|---|
| G1 | অ্যাপ-লগআউটে সার্ভার-টোকেন বাতিল হয় না | চুরি-যাওয়া ফোনে ৬০ দিন অ্যাক্সেস | **উচ্চ** |
| G2 | শিক্ষক নিজে পাসওয়ার্ড বদলাতে পারে না | অ্যাডমিন-নির্ভরতা, দুর্বল পাসওয়ার্ড টিকে থাকে | **উচ্চ** |
| G3 | পাসওয়ার্ড-ভুলে-যাওয়ার কোনো সেলফ-সার্ভিস নেই | অ্যাকাউন্ট লক → ফোন-কল/CLI | **উচ্চ** |
| G4 | ইউজার-অ্যাকশনের অডিট নেই | কে suspend/role/password করল, অজানা | **উচ্চ** |
| G5 | পাসওয়ার্ড-নীতির অসঙ্গতি (৬ vs ৮) | দুর্বল পাসওয়ার্ড | মধ্যম |
| G6 | `password_plain` কলাম লাইভে থাকতে পারে | নিরাপত্তা-ঋণ (মান না থাকলেও) | মধ্যম |
| G7 | suspend-এর কারণ/সময়/কে নেই | ইউজার জিজ্ঞেস করলে উত্তর নেই | মধ্যম |
| G8 | হার্ড-ডিলিটে attribution হারায় | ডকুমেন্ট/চ্যাট-ইতিহাস অস্পষ্ট | মধ্যম |
| G9 | তালিকায় search/filter/pagination নেই | ১০ → ১০০ ইউজারে ব্যবহারযোগ্য নয় | মধ্যম |
| G10 | শেষ-লগইন (`last_login_at/ip`) নেই | নিষ্ক্রিয় অ্যাকাউন্ট চেনা যায় না | নিম্ন |
| G11 | প্রোফাইল-ক্ষেত্র পাতলা (mobile/photo/designation) | চ্যাটে শুধু নাম; পরিচয়-অস্পষ্ট | নিম্ন |
| G12 | অ্যাডমিনের নিজের প্রোফাইল-পেজ নেই | নিজের সেশন দেখতে পারে না | নিম্ন |

---

## ৪. সিদ্ধান্ত-লগ (প্রস্তাব; আপনার সম্মতি চাই)

| # | সিদ্ধান্ত | প্রস্তাব |
|---|---|---|
| D1 | পরিচয়ের একক | `users`-ই অ্যাকাউন্ট-মাস্টার; শিক্ষক-ডিরেক্টরি (`teachers`) আলাদা থাকবে, পরে ঐচ্ছিক `users.teacher_uid` দিয়ে যুক্ত হবে |
| D2 | অ্যাপে কী বদলানো যাবে | **শুধু** `full_name` + পাসওয়ার্ড + নিজের সেশন; email/username/role কেবল অ্যাডমিন |
| D3 | অ্যাপ-পাসওয়ার্ড-বদল | বর্তমান পাসওয়ার্ড বাধ্যতামূলক; সফলে **অন্য সব টোকেন বাতিল, চলমান টোকেন টেকে** |
| D4 | লগআউট | নতুন `POST api/logout.php` — শুধু নিজের টোকেন মুছবে; অ্যাপ best-effort কল করবে (নেট না থাকলেও লোকাল লগআউট চলবে) |
| D5 | পাসওয়ার্ড-রিসেট | SMTP নেই ⇒ **আবেদন-কিউ + অ্যাডমিন-ইস্যুড এক-বারের অস্থায়ী পাসওয়ার্ড** (`must_change_password=1`); অস্থায়ী পাসওয়ার্ড প্যানেলে একবার দেখাবে, DB-তে প্লেইন রাখা হবে না |
| D6 | ডিলিট বনাম আর্কাইভ | "মুছুন" → **আর্কাইভ** (`archived_at`); লিস্ট/লগইন থেকে বাদ, রেকর্ড/attribution থাকে; আসল purge কেবল CLI টুলে |
| D7 | suspend | `suspend_reason`/`suspended_at`/`suspended_by` যোগ; লগইনে কারণ দেখানো (পাসওয়ার্ড সঠিক হলেই) |
| D8 | টোকেন-আয়ু | ৬০ দিন অক্ষুণ্ণ; নিরাপত্তা আসবে লগআউট + সেশন-তালিকা + revoke থেকে (sliding নয়) |
| D9 | পাসওয়ার্ড-নীতি | সর্বনিম্ন **৮**, সর্বোচ্চ ১৯০; যৌগিক-নিয়ম (বড়/ছোট/চিহ্ন) নয় (NIST); ২য়বার একই |
| D10 | অডিট-টেবিল | আলাদা `user_audit` (ছাত্র-অডিট `student_audit`-এর সঙ্গে মেশানো হবে না) |

> **D5 ব্যাখ্যা:** SMTP না থাকায় ইমেইল-লিংক অসম্ভব। আবেদন জমা হলে অ্যাডমিন প্যানেলে ব্যাজ দেখাবে; অনুমোদনে সিস্টেম এক-বারের অস্থায়ী পাসওয়ার্ড তৈরি করবে (স্ক্রিনে কপি-বাটন), যা অ্যাডমিন WhatsApp/ফোনে পৌঁছে দেবেন। ইউজার প্রথম লগইনে নিজে বদল করবেন।

---

## ৫. ডেটা-মডেল (additive)

### ৫.১ `users`-এ নতুন কলাম

```sql
last_login_at        DATETIME     NULL
last_login_ip        VARCHAR(45)  NULL
must_change_password TINYINT(1)   NOT NULL DEFAULT 0
suspend_reason       VARCHAR(255) NULL
suspended_at         DATETIME     NULL
suspended_by         CHAR(36)     NULL
archived_at          DATETIME     NULL
KEY idx_users_archived (archived_at)
```

### ৫.২ নতুন টেবিল

```sql
CREATE TABLE IF NOT EXISTS user_audit (
  id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  actor_id   CHAR(36) NULL,              -- কে করল (NULL = সিস্টেম)
  target_id  CHAR(36) NULL,              -- কার উপর
  action     ENUM('create','approve','reject','password_set','password_self',
                  'role','suspend','unsuspend','profile','archive','restore',
                  'session_revoke','login','login_fail','logout','reset_issue')
             NOT NULL,
  detail     VARCHAR(255) NULL,          -- আগে → পরে / কারণ
  ip         VARCHAR(45) NULL,
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_ua_target (target_id, id),
  KEY idx_ua_actor (actor_id, id),
  KEY idx_ua_action (action, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS password_reset_requests (
  id         CHAR(36) NOT NULL PRIMARY KEY,
  user_id    CHAR(36) NULL,              -- অজানা ইমেইলে NULL (enumeration বন্ধ)
  email      VARCHAR(190) NOT NULL,
  request_ip VARCHAR(45) NOT NULL DEFAULT '',
  status     ENUM('pending','issued','rejected','expired') NOT NULL DEFAULT 'pending',
  issued_by  CHAR(36) NULL,
  issued_at  DATETIME NULL,
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY idx_prr_status (status, created_at),
  KEY idx_prr_email (email)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
```

**নিয়ম:** সব `ALTER` `information_schema`-গার্ডেড; টেবিল `CREATE TABLE IF NOT EXISTS`; লাইভ-মাইগ্রেশন ফাইল `tool/deploy/migration-user-profile-YYYYMMDD.sql` — চালাবেন আপনি।

---

## ৬. API চুক্তি (নতুন/পরিবর্তিত)

`Authorization: Bearer <token>` — সব নতুন এন্ডপয়েন্ট বিদ্যমান `require_user()` (`server/api/config.php:185`) ব্যবহার করবে।

| এন্ডপয়েন্ট | মেথড | ইনপুট | আউটপুট/আচরণ |
|---|---|---|---|
| `api/me.php` | GET | — | `user{id,email,username,full_name,role,is_suspended,last_login_at}`, `sessions_summary`, `must_change_password` |
| `api/account_update.php` | POST | `{full_name}` | শুধু নাম বদল; audit `profile` |
| `api/account_password.php` | POST | `{current,new}` | `pw_check` → `pw_save`; **অন্য** টোকেন বাতিল; audit `password_self` |
| `api/account_sessions.php` | GET | — | ডিভাইস-তালিকা (token-প্রিফিক্স মাস্ক করা, current-ফ্ল্যাগ) |
| `api/account_session_revoke.php` | POST | `{device_id, token_prefix}` | নিজের **অন্য** সেশন বাতিল; audit `session_revoke` |
| `api/logout.php` | POST | — | বর্তমান টোকেন মুছে; audit `logout` (best-effort) |
| `api/password_reset_request.php` | POST | `{email}` | সবসময় একই বার্তা; IP-থ্রোটল (আবেদন/ঘণ্টা) |
| `api/login.php` (পরিবর্তিত) | POST | — | `last_login_at/ip` লেখে; রেসপন্সে `must_change_password`, suspend-কারণ |
| `api/chat_users.php` (P4) | GET | — | `photo_path/designation` (ঐচ্ছিক) |

**গুরুত্বপূর্ণ:** `account_password.php`-তে `pw_check()`-এর আগে ও পরে throttle (বর্তমান পাসওয়ার্ড ভুল-চেষ্টা), এবং `admin/change_password.php`-এর নীতির সঙ্গে মিল।

---

## ৭. অ্যাপ UI (Flutter)

1. **নতুন `lib/screens/account_screen.dart`** — নাম/ইমেইল/ভূমিকা/শেষ-লগইন, নাম সম্পাদনা, পাসওয়ার্ড-বদল ফর্ম, ডিভাইস-তালিকা (এই ফোন / অন্য), লগআউট।
2. **প্রবেশপথ** — `settings_screen.dart`-এর শীর্ষে "আমার অ্যাকাউন্ট" কার্ড (লগইন না থাকলে "সার্ভারে লগইন"); `sync_screen.dart`-এর স্ট্যাটাস-কার্ডে "প্রোফাইল" লিংক। হোম-গ্রিডে নতুন টাইল নয় (ভিড় এড়াতে)।
3. **লগআউট-প্রবাহ** — `SyncService.logout()` প্রথমে `api/logout.php` (২ সেকেন্ড টাইমআউট), তারপর লোকাল `clearSession()` — net-ব্যর্থতাতেও লগআউট সফল।
4. **পাসওয়ার্ড-বদল সফল হলে** — এই ফোনের টোকেন অটুট; অ্যাপ "অন্য ডিভাইস থেকে লগআউট হয়েছে" দেখাবে।
5. **অ্যাপ DB-সংস্করণ বদলাবে না** (v30 অপরিবর্তিত); শুধু prefs/নেটওয়ার্ক।
6. **পুরোনো APK-সামঞ্জস্য** — `must_change_password` উপেক্ষা করলেও লগইন/সিঙ্ক ভাঙবে না (সার্ভারে বাধ্যতামূলক আটক নয়, শুধু UI-প্রম্পট)।

---

## ৮. অ্যাডমিন UI

1. **`admin/users.php`**
   - সার্চ (নাম/ইমেইল/ইউজারনেম) + ফিল্টার (admin/teacher/স্থগিত/আর্কাইভ) + পেজিনেশন (৫০/পৃষ্ঠা)।
   - suspend-এ কারণ বাধ্যতামূলক; তালিকায় "কারণ" tooltip।
   - "মুছুন" → "আর্কাইভ" (নিশ্চিতকরণে নাম টাইপ), আর্কাইভ-তালিকা থেকে ফেরানো।
   - নতুন ইউজারে `username` (ঐচ্ছিক) ও পাসওয়ার্ড **৮+**।
   - প্রতি ইউজারে "প্রোফাইল" বাটন → মোডাল: শেষ-লগইন, সেশন, uploads, অডিট-টাইমলাইন।
2. **নতুন `admin/profile.php`** — নিজের নাম/ইমেইল/রোল/শেষ-লগইন/সেশন; `change_password.php` এখানেই মিশে যাবে (পুরোনো URL রিডাইরেক্ট)।
3. **`admin/user_audit.php`** — ফিল্টার (target/action/তারিখ), পৃষ্ঠা-ভিত্তিক; নেভিগেশনে "ইউজার লগ"।
4. **`admin/registrations.php`** — অনুমোদনে role নির্বাচন (teacher/admin) + audit।
5. **`admin/reset_requests.php`** (বা users পেজে ট্যাব) — pending আবেদন, "অস্থায়ী পাসওয়ার্ড ইস্যু" বাটন (একবার দেখায়, কপি), reject।

---

## ৯. ফেজ-পরিকল্পনা

### ফেজ U0 — সামঞ্জস্য ও নিরাপত্তা-সংশোধন (ছোট; স্কিমা-পরিবর্তন নেই)

- `users.php`-এ পাসওয়ার্ড ৮+; create-এ `username` (ঐচ্ছিক, duplicate-চেক)।
- `forgot.php`-এর টেক্সট হালনাগাদ (প্যানেল-রিসেট + টুলের সঠিক পথ)।
- লোকাল DB-তে `password_plain` ড্রপ (আগে `tool/password-migrate-argon2.php --verify`; ব্যাকআপ নিয়ে) — *আপনার সম্মতিতে*।
- **Done-when:** `php tool/user-mgmt-check.php` U1–U4 PASS (আংশিক), কোনো UI-আচরণ বদলায় না।

### ফেজ U1 — অ্যাকাউন্ট-কোর (সার্ভার + অ্যাপ) ← মূল ডেলিভারেবল

- মাইগ্রেশন: `users.last_login_at/last_login_ip/must_change_password` + `user_audit` + `password_reset_requests` (টেবিল তৈরি)।
- API: `me`, `account_update`, `account_password`, `account_sessions`, `account_session_revoke`, `logout`।
- `login.php`: last-login লেখা + রেসপন্স ফিল্ড।
- অ্যাপ: `account_screen.dart` + settings/sync এন্ট্রি + logout-প্রবাহ।
- অ্যাডমিন: users-এ প্রোফাইল-মোডাল, নিজের `profile.php`, `user_audit.php`, সব ইউজার-অ্যাকশনে audit।
- **Done-when:** গেট U1–U12 PASS; `flutter test` সবুজ (নতুন টেস্ট সহ); লোকালে হাতে-হাতে: পাসওয়ার্ড বদল → অন্য ফোনের টোকেন বাতিল, এই ফোনে সিঙ্ক চলছে; লগআউট → `auth_tokens`-এ টোকেন নেই।

### ফেজ U2 — রিসেট ও বাধ্যতামূলক-পরিবর্তন

- `password_reset_request.php` + অ্যাডমিন ইস্যু-ফ্লো + `must_change_password` UI।
- suspend-কারণ (`suspend_reason/at/by`) + লগইনে প্রদর্শন।
- **Done-when:** আবেদন → ইস্যু → নতুন অস্থায়ী পাসওয়ার্ডে লগইন → বদলানোর প্রম্পট → বদলানোর পর স্বাভাবিক; অডিটে চেইন।

### ফেজ U3 — তালিকা-পরিচালনা ও আর্কাইভ

- search/filter/pagination; ডিলিট → আর্কাইভ; পুনরুদ্ধার; CLI purge টুল (`tool/user-purge.php`, `--apply` ছাড়া শুকনো-রান)।
- **Done-when:** ৫০+ ইউজারে পেজ লোড < ১ সেকেন্ড (লোকাল), আর্কাইভড ইউজার লগইন করতে পারে না, ডকুমেন্টের attribution অটুট।

### ফেজ U4 — প্রোফাইল-সমৃদ্ধি (ঐচ্ছিক)

- `users.mobile`, `users.photo_path` **অথবা** `users.teacher_uid` → `teachers` থেকে ছবি/পদবি।
- চ্যাট-তালিকা/থ্রেডে অ্যাভাটার (বর্তমানে ইনিশিয়াল)।
- **Done-when:** প্রোফাইলে ছবি/মোবাইল দেখা যায়; `chat_users.php` ও অ্যাপ-মডেল সামঞ্জস্যপূর্ণ।

---

## ১০. গেট — `tool/user-mgmt-check.php` (নতুন, read-only)

`php tool/user-mgmt-check.php` · exit 0 = সব PASS · `--live` মোডে env (`EDU_DB_*`/`USR_DB_*`)।

| চেক | কী যাচাই |
|---|---|
| U1 | `users`-এ নতুন ৭ কলাম + ইনডেক্স আছে |
| U2 | `user_audit`, `password_reset_requests` টেবিল ও কলাম |
| U3 | `password_plain` নেই (থাকলে WARN + মান-সংখ্যা) |
| U4 | সব `password_hash` অ-খালি, `pw_algo_of()` ∈ {argon2id, bcrypt} |
| U5 | নতুন ৬ এন্ডপয়েন্ট ফাইল আছে ও `require_auth`/`Authorization` ব্যবহার করে |
| U6 | `logout.php` শুধু নিজের টোকেন মোছে (`WHERE token = ?`) |
| U7 | `account_password.php`-এ `pw_check` + "অন্য টোকেন" বাতিল-লজিক |
| U8 | `login.php`-এ `last_login_at/ip` আপডেট |
| U9 | `users.php`/`registrations.php`-এর প্রতিটি অ্যাকশনে `user_audit` কল |
| U10 | অ্যাপে `account_screen` + `api/logout.php` কল + `must_change_password` হ্যান্ডলিং |
| U11 | `password_reset_request.php`-এ IP-থ্রোটল ও enumeration-নিরপেক্ষ বার্তা |
| U12 | `server/schema.sql`-এ নতুন টেবিল/কলাম (G0-শৈলী) |
| U13 | কোনো API রেসপন্সে `password_hash`/`password_plain` যায় না |
| U14 | read-only (কোনো INSERT/UPDATE/DELETE চালায় না) |

**পূর্বশর্ত:** U1/U2 লোকালে মাইগ্রেশন চালানোর পর; লাইভে শুধু U3/U4/U5/U9/U10/U12/U13 (স্কিমা-বিহীন)।

---

## ১১. টেস্ট প্লান

- **Dart:** `test/account_model_test.dart` — logout-এ টোকেন/নাম মোছে কিন্তু serverUrl/savedEmail থাকে; password-change-এ চলমান টোকেন অটুট; `mustChangePassword` ফ্ল্যাগ পার্স।
- **PHP গেট:** উপরের U1–U14; দুইবার চালিয়ে একই ফল (idempotency-প্রমাণ মাইগ্রেশনে)।
- **হাতে-হাতে (লোকাল XAMPP):** ২টি ডিভাইস-সিমুলেশন (browser-admin টোকেন + অ্যাপ) — একটিতে পাসওয়ার্ড বদল → অন্যটি ৪০১; suspend → লগইনে কারণ; archive → লগইন ব্যর্থ কিন্তু ডকুমেন্টের `captured_by` অটুট।
- **রিগ্রেশন:** `flutter test` (বর্তমান ৭০৪ pass / ২ skip), `flutter analyze`, `tool/status-sync-check.php`, `tool/edu-core-check.php`।

---

## ১২. ডিপ্লয় ও হস্তান্তর

| ধাপ | ফাইল/কাজ | কে |
|---|---|---|
| DB | `tool/deploy/migration-user-profile-YYYYMMDD.sql` Import | **আপনি** (লাইভ; লোকালে চাইলে আমি, ডাম্পের পর) |
| সার্ভার | `server/api/{me,account_update,account_password,account_sessions,account_session_revoke,logout,password_reset_request}.php`, `server/api/login.php` | **আপনি** upload |
| অ্যাডমিন | `users.php`, `profile.php`, `user_audit.php`, `registrations.php`, `reset_requests.php` (বা ট্যাব), `_layout.php`, `style.css` | **আপনি** upload |
| অ্যাপ | নতুন APK (build ১০২+) — অ্যাপ DB **v30 অপরিবর্তিত** | **আপনি** build/install |
| নোট | `api/version.php`-এ রিলিজ-নোট | একসাথে |

**ক্রম:** মাইগ্রেশন → সার্ভার API → অ্যাডমিন → APK। মাইগ্রেশনের আগে পুরোনো অ্যাডমিন/APK কাজ করবে; API ফাইল আগে upload করলে পুরোনো APK-ও ভাঙবে না (`me`/`logout` কেউ ডাকে না)।

---

## ১৩. ঝুঁকি ও ফেরানো

| ঝুঁকি | প্রশমন |
|---|---|
| পাসওয়ার্ড বদলে সব টোকেন বাতিল → শিক্ষকের চলমান সিঙ্ক থামে | **চলমান টোকেন রাখা** (D3); শুধু অন্য ডিভাইস |
| `must_change_password` পুরোনো APK-তে উপেক্ষিত | সার্ভারে আটকাবে না; শুধু UI-প্রম্পট + অ্যাডমিন-নজর |
| আর্কাইভ = ডেটা জমে থাকা | `tool/user-purge.php` শুকনো-রান → `--apply`; অডিট-রিটেনশন নীতি |
| লাইভে `password_plain` ড্রপ ভুল সময়ে | `password-migrate-argon2.php --verify` আগে; ব্যাকআপ; শুধু `--drop-column` আপনার হাতে |
| মাইগ্রেশন দুইবার | সব গার্ডেড/`IF NOT EXISTS`; গেট পুনরায় চালিয়ে প্রমাণ |
| enumeration (রিসেট-আবেদন) | সর্বদা একই বার্তা + IP-থ্রোটল + অডিট |

---

## ১৪. খোলা সিদ্ধান্ত — **সমাধান হয়েছে (২০২৬-১১-১৮)**

| # | প্রশ্ন | চূড়ান্ত সিদ্ধান্ত |
|---|---|---|
| 1 | D5 রিসেট-ফ্লো | **আবেদন-কিউ + অ্যাডমিন এক-বারের অস্থায়ী পাসওয়ার্ড** (WhatsApp-কোড নয়) |
| 2 | D6 "মুছুন" | **আর্কাইভ** (`archived_at`) — রেকর্ড/attribution থাকে |
| 3 | D2 প্রোফাইল-ক্ষেত্র | **U1-এ শুধু নাম**; মোবাইল/ছবি U4-তে (পরে) |
| 4 | U0 `password_plain` | নতুন স্কিমায়/additive মাইগ্রেশনে **যোগ করা হবে না**; লোকাল ড্রপ আলাদা আদেশে (এই দফায় নয়) |
| 5 | প্যানেল-সময়সীমা | **৮ ঘণ্টা নিষ্ক্রিয়তায় অটো-লগআউট** চালু (`ADMIN_IDLE_SECONDS`) |

**বাস্তবায়ন-অবস্থা:** U0–U3 সম্পূর্ণ (কোড + গেট)। U4 ঐচ্ছিক — বাকি।
লোকাল গেট: `php tool/user-mgmt-check.php` → PASS 18 / FAIL 0 / WARN 1
(ওয়ার্নিং = লোকাল DB-তে পুরোনো `password_plain` কলাম এখনো আছে, খালি; নতুন স্কিমায় নেই)।

---

## ১৫. কার্যক্রমের ক্রম (সারসংক্ষেপ)

```
U0  নীতি-সংশোধন (৮ অক্ষর, username, forgot-টেক্সট)
  → U1  মাইগ্রেশন + ৬ API + অ্যাপ account_screen + অ্যাডমিন audit/profile
  → গেট U1–U14 PASS → flutter test/analyze → আপনার APK + upload
  → U2  reset-request + must_change + suspend-reason
  → U3  search/filter/pagination + archive + purge টুল
  → U4  (ঐচ্ছিক) ছবি/মোবাইল/teacher-link + চ্যাট-অ্যাভাটার
```

**U1-এর Acceptance:** (ক) `auth_tokens` থেকে লগআউটের পর টোকেন অদৃশ্য; (খ) অ্যাপে পাসওয়ার্ড বদলে অন্য ডিভাইস ৪০১, নিজের সিঙ্ক চালু; (গ) অ্যাডমিন-প্যানেলে প্রতিটি অ্যাকশনের `user_audit` সারি; (ঘ) গেট PASS + `flutter test` সবুজ; (ঙ) পুরোনো APK ও পুরোনো অ্যাডমিন-পেজে কোনো রিগ্রেশন নেই।
