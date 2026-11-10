# অনলাইন ডিপ্লয় গাইড — ITnut BDIX Business (শেয়ার্ড হোস্টিং)

**সাবডোমেইন:** `jamiatussunnah.charkamlapurmadrasa.com`
**অ্যাপ-পথ:** `https://jamiatussunnah.charkamlapurmadrasa.com/Jamiatussunnah_apps/`
**লক্ষ্য:** চ্যাট + ফাইল + অডিও/ভিডিও কল ইন্টারনেটে চালানো।

---

## ০. আগে জানুন — কী চলবে, কী লাগবে

BDIX Business **শেয়ার্ড** হোস্টিং: SSH নেই, Node.js নেই, root নেই। তাই:

| বিষয় | অবস্থা |
|---|---|
| চ্যাট, গ্রুপ, ফাইল আদান-প্রদান | ✅ চলবে — **পোলিং মোডে** («ধীরগতি», ~৪ সেকেন্ড অন্তর) |
| রিয়েলটাইম WebSocket | ❌ Node চালানো যায় না → অ্যাপ নীরবে পোলিং-এ ফিরে যায়, চ্যাট মরে না |
| অডিও/ভিডিও কল | ⚠️ চলবে, তবে **HTTPS + STUN + TURN** লাগে (নিচে ৬ নং ধাপ) |
| নিজস্ব TURN (coturn) | ❌ root নেই → বাইরের TURN-সেবা লাগবে |

> পূর্ণ লাইভ মোড (ws-চালিত, তাৎক্ষণিক) চাইলে **BDIX Power** (SSH✓ Node✓) বা VPS লাগবে।
> এই গাইড Business-এর জন্য। কোড ইতিমধ্যে প্রস্তুত — পোলিং ফলব্যাক আগে থেকেই আছে।

---

## ১. PHP সংস্করণ ও এক্সটেনশন (cPanel)

1. cPanel → **Select PHP Version** (বা MultiPHP Manager)।
2. সংস্করণ **8.2 বা 8.3** দিন। (কোড PHP 8.x-পরীক্ষিত: ১০৪টি ফাইল লিন্ট-পাস, কোনো PHP-8-ভাঙা ফাংশন নেই।)
3. **Extensions** ট্যাবে এগুলো চালু আছে কি না দেখুন: `mysqli`, `mbstring`, `zip`, `fileinfo`, `openssl`, `json`। (cPanel-এ সাধারণত ডিফল্টে চালু থাকে।)
4. **Options** ট্যাবে: `upload_max_filesize = 12M`, `post_max_size = 14M`, `max_execution_time = 60`।
   - শেয়ার্ড হোস্টিংয়ে `.htaccess`-এর `php_value` কাজ না-ও করতে পারে (CGI/LiteSpeed) — তাই এখান থেকেই সেট করুন।

## ২. ডাটাবেজ তৈরি ও ইমপোর্ট (cPanel)

1. cPanel → **MySQL Databases**:
   - নতুন DB বানান, যেমন `charkaml_jamiatussunnah`।
   - নতুন ইউজার বানান (শক্ত পাসওয়ার্ড দিন), যেমন `charkaml_jsun`।
   - ইউজারকে DB-তে যোগ করে **ALL PRIVILEGES** দিন।
   - DB-নাম/ইউজার/পাসওয়ার্ড মনে রাখুন — ধাপ ৪-এ লাগবে।
2. cPanel → **phpMyAdmin** → বাম পাশে নতুন DB নির্বাচন → **Import** ট্যাব:
   - `tool/deploy/schema-hosting.sql` ফাইলটি আপলোড করে **Go** দিন।
   - এতে ৩০টি টেবিল তৈরি হবে (কোনো ডেটা নয় — শুধু কাঠামো)।

> পুরোনো LAN-এর ছাত্র/শিক্ষক ডেটাও আনতে চাইলে: এই মুহূর্তে LAN DB-র একটি পূর্ণ ডাম্প
> (ডেটাসহ) নিয়ে সেটি ইমপোর্ট করুন। তবে নতুন করে শুরু করাই পরিষ্কার — ছাত্র/শিক্ষক
> পরে অ্যাপ/প্যানেল থেকে যোগ করা যাবে।

## ৩. ফাইল আপলোড (cPanel File Manager)

1. সাবডোমেইনের **document root** খুঁজুন: cPanel → **Domains** → `jamiatussunnah.charkamlapurmadrasa.com`-এর ডান পাশে root পথ (যেমন `public_html/jamiatussunnah` বা আলাদা ফোল্ডার)।
2. সেই root-এর ভেতরে `Jamiatussunnah_apps` নামে ফোল্ডার বানান।
   - ⚠️ ফোল্ডারের নাম **হুবহু `Jamiatussunnah_apps`** রাখুন — অ্যাপ ও প্যানেল এই পথ ধরে চলে।
3. `tool/deploy/jamiatussunnah-hosting.zip` আপলোড করুন ঐ `Jamiatussunnah_apps` ফোল্ডারে।
4. zip-এর ওপর ডান-ক্লিক → **Extract**। ভেতরে থাকবে:
   ```
   Jamiatussunnah_apps/
   ├── .htaccess
   ├── api/            (config.php, call_ice.php, create-admin.php, ... সব PHP + data/)
   ├── admin/          (প্যানেল + assets/rtc.js, chat_live.js ...)
   └── uploads/        (শুধু .htaccess; ফাইল এখানে জমা হবে)
   ```
5. Extract-এর পর মূল zip ফাইলটি মুছে দিন।

> `uploads/` ফোল্ডারটি যেন **writable** থাকে (cPanel-এ সাধারণত 755; সমস্যা হলে 775)।
> `updates/` (OTA APK) প্রাথমিকভাবে নেই — অ্যাপ আপডেট চালু করতে পরে APK আপলোড করুন (ধাপ ৮)।

## ৪. config.php-এ ডাটাবেজ-তথ্য বসান

zip-এর `api/config.php` ইতিমধ্যে হোস্টিং-টেমপ্লেট (সাবডোমেইন + STUN বসানো), শুধু DB-তথ্য খালি।

cPanel File Manager → `Jamiatussunnah_apps/api/config.php` → **Edit**:

```php
const DB_HOST = 'localhost';
const DB_NAME = 'charkaml_jamiatussunnah';   // ← ধাপ ২-এর DB নাম
const DB_USER = 'charkaml_jsun';             // ← ধাপ ২-এর ইউজার
const DB_PASS = 'আপনার-পাসওয়ার্ড';           // ← ধাপ ২-এর পাসওয়ার্ড
```

Save করুন। ব্যস — বাকি সব (সাবডোমেইন origin, STUN) আগে থেকেই বসানো।

## ৫. HTTPS চালু (AutoSSL)

1. cPanel → **SSL/TLS Status** → সাবডোমেইনটি নির্বাচন → **Run AutoSSL**।
   - Let's Encrypt ফ্রি সার্টিফিকেট দেবে। শর্ত: সাবডোমেইনের DNS আগে সার্ভারের দিকে নির্দেশিত থাকতে হবে (ITnut nameserver-এ সাধারণত নিজেই হয়)।
2. ব্রাউজারে `https://jamiatussunnah.charkamlapurmadrasa.com/Jamiatussunnah_apps/api/ping.php` খুলুন — JSON উত্তর এলে HTTPS + PHP + পথ ঠিক আছে।
3. (ঐচ্ছিক) cPanel → **Domains** → সাবডোমেইনের জন্য **Force HTTPS Redirect** চালু করুন।

> কল ও ব্রাউজার-মাইকের জন্য HTTPS **বাধ্যতামূলক** (Secure Context)। HTTP-তে কল কাজ করবে না।

## ৬. প্রথম অ্যাডমিন তৈরি

নতুন DB-তে কোনো অ্যাডমিন নেই, অথচ রেজিস্ট্রেশন অনুমোদনে অ্যাডমিন লাগে। তাই:

1. ব্রাউজারে খুলুন:
   `https://jamiatussunnah.charkamlapurmadrasa.com/Jamiatussunnah_apps/api/create-admin.php`
2. ফর্মে ইমেইল, নাম, পাসওয়ার্ড (≥৮ অক্ষর) দিয়ে **অ্যাডমিন তৈরি করুন**।
3. সফল হলে **ফাইলটি immediately মুছে ফেলুন** (File Manager → `api/create-admin.php` → Delete)।
   - স্ক্রিপ্টটি নিজেই শুধু প্রথমবার কাজ করে (অ্যাডমিন থাকলে অস্বীকার করে), তবু মুছে ফেলাই নিরাপদ।
4. এখন অ্যাডমিন প্যানেলে লগইন করুন:
   `https://jamiatussunnah.charkamlapurmadrasa.com/Jamiatussunnah_apps/admin/`

## ৭. কলের জন্য STUN/TURN

`api/config.php`-এ পাবলিক STUN আগে থেকেই বসানো (`stun:stun.l.google.com:19302`)। একই NAT-এর ভেতরে (যেমন একই অফিসের ওয়াইফাই) কল এতেই চলবে।

**ভিন্ন নেটওয়ার্ক/মোবাইল ডেটায়** কল ধরতে প্রায়ই TURN লাগে:

1. একটি বাইরের TURN-সেবা নিন — যেমন [metered.ca](https://www.metered.ca/) (ফ্রি টিয়ার আছে) বা Cloudflare Calls। নিজস্ব coturn শেয়ার্ড হোস্টিংয়ে চালানো যায় না।
2. প্রোভাইডারের দেওয়া `turn:` URL, username, credential `config.php`-এ বসান:
   ```php
   const ICE_SERVERS = [
       ['urls' => 'stun:stun.l.google.com:19302'],
       ['urls' => 'turn:turn.প্রোভাইডার.com:3478',
        'username' => 'প্রোভাইডার-ইউজার', 'credential' => 'প্রোভাইডার-পাসওয়ার্ড'],
   ];
   ```
3. Save — অ্যাপ/প্যানেল পরের কলেই নতুন মান পাবে (APK রিবিল্ড লাগে না)।

> TURN-ক্রেডেনশিয়াল সার্ভারে থাকে, APK-তে হার্ডকোড নয় — তাই বদলালে সব ফোন সঙ্গে সঙ্গে পায়।
> শুধু STUN দিয়ে শুরু করে পরে TURN যোগ করা যাবে।

## ৮. অ্যাপকে অনলাইনে সংযুক্ত করা

ফোনের অ্যাপে **সার্ভার ঠিকানা** বদলান:

- অ্যাপ → সিঙ্ক/সেটিংস → সার্ভার URL:
  `https://jamiatussunnah.charkamlapurmadrasa.com/Jamiatussunnah_apps`
- অথবা নতুন APK বিল্ড করে ডিফল্ট ঠিকানা বসানো যায় (ডেভেলপারের কাজ)।

> বর্তমান ইনস্টল-করা অ্যাপে সেটিংস থেকে URL বদলালেই চলবে। নতুন APK-তে STUN/TURN
> সাপোর্ট ইতিমধ্যে যুক্ত হয়েছে — পুরোনো APK-তে কল LAN-এর বাইরে কাজ করবে না।

OTA আপডেট চালু করতে: `updates/` ফোল্ডার বানিয়ে APK ফাইলগুলো আপলোড করুন
(`jamiatussunnah-apps-latest.apk` + ABI ভ্যারিয়েন্ট)। `version.php` নিজেই সংস্করণ পড়বে।

## ৯. যাচাই চেকলিস্ট

- [ ] `api/ping.php` → JSON উত্তর (HTTPS-এ)
- [ ] `admin/` → অ্যাডমিন লগইন হচ্ছে
- [ ] অ্যাডমিন → শিক্ষক রেজিস্ট্রেশন অনুমোদন → শিক্ষক লগইন
- [ ] অ্যাপে নতুন URL → চ্যাট বার্তা আদান-প্রদান (পোলিং মোড, ~৪ সেকেন্ড)
- [ ] ফাইল আপলোড/ডাউনলোড
- [ ] দুই ফোনে অডিও কল (একে ভিন্ন নেটওয়ার্কে হলে TURN লাগবে)
- [ ] `api/create-admin.php` **মোছা হয়েছে**

---

## সীমাবদ্ধতা ও নোট

- **পোলিং মোড:** বার্তা ~৪ সেকেন্ড অন্তর আসে (ws নেই)। UI-তে «ধীরগতি» দেখাতে পারে — এটি স্বাভাবিক, ত্রুটি নয়।
- **কল সিগন্যাল:** ws না থাকলে HTTP পোলিংয়ে চলে (ফোনে রিং ঢোকে, কাটা/বাতিল পৌঁছায়) — আগে থেকেই বাস্তবায়িত।
- **কল মিডিয়া:** STUN/TURN ছাড়া ভিন্ন NAT-এ কল ধরবে না। ধাপ ৭ অনুসরণ করুন।
- **কোনো সিস্টেম-পরিবর্তন নেই:** এই গাইডের সব ধাপ cPanel-এর ভেতরে; সার্ভার-রুট/SSH লাগে না।
- **নিরাপত্তা:** `config.php` কখনো পাবলিক শেয়ার/git কমিট নয়; `create-admin.php` কাজ শেষে মোছা; HTTPS বাধ্য।

## ডেভেলপার-রেফারেন্স (কী বদলানো হয়েছে)

- `config.php`: `ICE_SERVERS` + `ice_servers()` যুক্ত (LAN-এ খালি = অপরিবর্তিত)।
- `api/call_ice.php`: টোকেন-গার্ডেড ICE-এন্ডপয়েন্ট (অ্যাপ টেনে নেয়)।
- `rtc.js`, `chat_live.js`, `call.php`, `chat.php`: ব্রাউজার কনফিগ থেকে ICE নেয়।
- `CallService` (Dart): কল-সেটআপে `call_ice.php` থেকে ICE আনে (ক্যাশড, ব্যর্থ হলে LAN host-only)।
- গেট: `tool/call-ice-check.php` (I1–I8) + নেগেটিভ কন্ট্রোল; গেট-চেইনে যুক্ত।
- টেমপ্লেট/ZIP নতুন করে বানাতে: `php tool/deploy/build-hosting-zip.php`।