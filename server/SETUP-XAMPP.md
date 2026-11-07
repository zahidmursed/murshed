# Dakhila Camera — সার্ভার সেটআপ গাইড (XAMPP / cPanel)

**অবস্থা: ✅ তৈরি ও লাইভ-যাচাই করা** — এই পিসির XAMPP-এ (PHP 7.4.33 + MariaDB 10.4.27)
স্কিমা ইমপোর্ট করে, ইউজার বানিয়ে, সত্যিকারের API চালিয়ে **১৭টি স্বয়ংক্রিয় পরীক্ষা
১০০% পাস** করানো হয়েছে (লগইন, টোকেন-গার্ড, তালিকা-pull, delta-sync, ছবি-আপলোড,
dedup, ডাউনলোড hash-মিল, admin পরিসংখ্যান, path-traversal প্রতিরোধ)।

## ফাইল-তালিকা

| ফাইল | কাজ |
|---|---|
| `schema.sql` | ৭টি টেবিল (users, auth_tokens, students, documents, case_notes, sync_log, **teachers**) — **পুনরায় চালানো নিরাপদ** |
| `api/config.php` | DB সংযোগ + সাহায্যকারী ফাংশন (এখানেই পাসওয়ার্ড) |
| `api/login.php` | ইমেইল+পাসওয়ার্ড → ৬০ দিনের টোকেন |
| `api/pull.php` | ছাত্র/ডক-তালিকা delta (`since` দিলে শুধু বদলানোটা) |
| `api/push_doc.php` | ছবি-আপলোড (sha256-dedup, jpeg/png ≤১০MB) |
| `api/download_file.php` | ছবি ফেরত (টোকেন+নিবন্ধন যাচাই, path-traversal নিরাপদ) — **অ্যাপের "সার্ভার থেকে ছবি আনুন"** পথ; `X-File-Sha256`/`X-File-Size` হেডারে ডেটাবেজের হিসাব (ফোন ডাউনলোড-পরে যাচাই করে) |
| `api/push_teacher.php` | শিক্ষকের ছবি আপলোড (`class_name,forik_no,file`) → `storage_path`; একই ছবি (sha256) আগে থাকলে `{skipped:true}` — **অ্যাপের শিক্ষক-ছবি ক্যামেরা** পথ |
| `api/push_teacher_doc.php` | **শিক্ষকের ডকুমেন্ট** (ভোটার আইডি/ফরম) আপলোড, sha256-ডেডাপ · ফরমে PDF-ও চলে |
| `api/fetch_teacher_doc.php` | GET `?class_name=…&forik=…&doc_type=VOTER_ID|FORM` → ডকুমেন্ট + `X-File-Sha256` |
| `api/push_teachers.php` | **শিক্ষক-তালিকা (নাম/মোবাইল + UID/বিভাগ/পদবি) ছবি ছাড়াই** পাঠায় — admin-প্যানেলে নাম ও প্রাতিষ্ঠানিক তথ্য দেখানোর জন্য (ছবি না থাকলেও সারি বসে) |
| `api/fetch_teacher.php` | GET `?class_name=…&forik_no=…` → শিক্ষকের ছবি (টোকেন যাচাই) + `X-File-Sha256` হেডার |
| `api/admin_stats.php` | admin: ক্লাসভিত্তিক অগ্রগতি + সিঙ্ক-লগ |
| `api/create_user.php` | CLI-তে admin/শিক্ষক তৈরি (শুধু টার্মিনাল থেকে চলে) |
| `api/.htaccess` | Authorization হেডার পাস + আপলোড-সীমা |
| `uploads/.htaccess` | আপলোড করা ফোল্ডারে কোনো স্ক্রিপ্ট চলবে না |
| `admin/teachers.php` | admin: শিক্ষক-তালিকা (ক্লাস/ফরিক ফিল্টার + সার্চ) ও ছোট থাম্বনেইল |
| `admin/teacher_photo.php` | admin: শিক্ষকের ছবি দেখানো (টোকেন যাচাই + ডিবিতে নিবন্ধিত পথ মাত্র) |
| `admin/teacher_doc.php` | admin: ভোটার আইডি/ফরম দেখা-ডাউনলোড (`?raw=1`) |
| `admin/import_results.php` | পরীক্ষার গড় নম্বর বাল্ক-ইমপোর্ট — **এক্সেল (.xlsx) বা CSV, দুটোই** |
| `admin/_xlsx.php` | ছোট xlsx-পড়ক (`ZipArchive`+`SimpleXML`, Composer-এর লাইব্রেরি ছাড়াই) |
| `admin/results_template.php` | খালি টেমপ্লেট ডাউনলোড (`?f=csv` / `?f=xlsx`) — PHP থেকে তৈরি হয়, কারণ `.htaccess` স্বাভাবিকভাবেই `.xlsx` ডাউনলোড বন্ধ রাখে (সোর্স-কোড সুরক্ষা) |
| `smoke-test.ps1` | উপরের সব কিছু স্বয়ংক্রিয়ভাবে পরীক্ষা করে |
| `smoke_teacher_photo.php` | শিক্ষক-ছবির আপলোড→ডাউনলোড→sha-যাচাই→pull→৪০১ পরীক্ষা |

---

## ধাপ ১ — ডাটাবেজ ও টেবিল

**উপায় ক (কমান্ড-লাইন, দ্রুততম):**
```powershell
cd D:\dakhila_camera
D:\xampp\mysql\bin\mysql.exe -u root < server\schema.sql
```

**উপায় খ (phpMyAdmin):** `http://localhost/phpmyadmin` → **Import** → `server/schema.sql` → **Go**
(আগে কোনো ডাটাবেজ সিলেক্ট করার দরকার নেই — ফাইলটি নিজেই `dakhila_camera` তৈরি করে।)

> **⚠️ গুরুত্বপূর্ণ:** এই ফাইলটি **MySQL/MariaDB-এর**। Postgres-এর (`uuid`, `timestamptz`)
> কোনো ফাইল phpMyAdmin-এ চালালে `#1064 ... MariaDB server version` এরর আসবে — সেটা
> ভুল ফাইল। পুরোনো ফাইল দিয়ে আগে চালানো হয়ে থাকলে নতুন ফাইল আবার চালালেই ঠিক হয়ে যাবে
> (`CREATE TABLE IF NOT EXISTS`, ইনডেক্স টেবিলের ভেতরে — তাই `#1061 Duplicate key`
> আর আসবে না)।

মোবাইল অ্যাপের নতুন আবেদন/অনুমোদন চালুর জন্যও আপডেটেড `server/schema.sql` একবার চালান।
অ্যাডমিন প্যানেলের **অ্যাপ আবেদন** পাতায় আবেদন অনুমোদন করলে তবেই শিক্ষক অ্যাকাউন্ট তৈরি হবে।

যাচাই:
```powershell
D:\xampp\mysql\bin\mysql.exe -u root dakhila_camera -e "SHOW TABLES;"
```

## ধাপ ২ — সার্ভার-কোড বসানো

`server/` ফোল্ডারের **ভেতরের সব কিছু** কপি করুন:
- **এই পিসিতে:** `D:\xampp\htdocs\dakhila\`
- **cPanel হোস্টিংয়ে:** `public_html/dakhila/`

```powershell
New-Item -ItemType Directory -Force D:\xampp\htdocs\dakhila | Out-Null
Copy-Item -Recurse -Force D:\dakhila_camera\server\* D:\xampp\htdocs\dakhila\
```

শেষ গঠন: `htdocs\dakhila\api\*.php` + `htdocs\dakhila\uploads\` (ছবি এখানে জমা হবে)।

## ধাপ ৩ — `api/config.php` যাচাই

XAMPP ডিফল্ট = `DB_USER='root'`, `DB_PASS=''` — এই পিসিতে এটাই কাজ করছে।
**cPanel/প্রোডাকশনে অবশ্যই আলাদা DB-ইউজার + শক্ত পাসওয়ার্ড দিন, আর `config.php`
ওয়েবরুটের বাইরে রাখুন।**

## ধাপ ৪ — প্রথম admin ও শিক্ষক তৈরি

XAMPP → **Shell** বাটন (বা `D:\xampp\php\php.exe` দিয়ে):
```powershell
cd D:\xampp\htdocs\dakhila\api
D:\xampp\php\php.exe create_user.php admin@madrasa.com "আপনার নাম" StrongPass123 admin
D:\xampp\php\php.exe create_user.php teacher1@madrasa.com "শিক্ষকের নাম" TeacherPass123 teacher
```
সফল হলে দেখাবে: `✓ তৈরি হয়েছে: admin@madrasa.com (admin)`

> **নোট:** শিক্ষক শুধু নিজের তোলা ছবি+তালিকা দেখতে পারে; admin সব কিছু + অনুমোদন (`is_verified`)।

## ধাপ ৫ — ছাত্রদের তালিকা সার্ভারে তোলা

ছবি আপলোড হতে হলে আগে ওই দাখিলার ছাত্র সার্ভারে থাকতে হবে (`push_doc.php` না পেলে
`NO_STUDENT` দেয়)। এখন তালিকা তোলার পথ = **phpMyAdmin → students টেবিল → Import → CSV**।

- CSV অবশ্যই **UTF-8** হতে হবে, কলাম-নাম হুবহু টেবিলের নামের মতো
  (`dakhila, stu_name, class_name, forik_no, dakhila_year, exam_year, ...`), আর **`dakhila` = PRIMARY KEY**।
- Excel থেকে সেভ করলে "CSV UTF-8" ফরম্যাট বেছে নিন, নইলে বাংলা `?` হয়ে যাবে।

> **⚠️ কনসোল দিয়ে বাংলা লিখবেন না:** `mysql -e "INSERT ... 'টেস্ট ছাত্র'"` করলে
> Windows-এর কোডপেজে বাংলা `?????` (hex `3F3F…`) হয়ে যায় — এটা আমরা লাইভে দেখেছি।
> phpMyAdmin, বা `mysql --default-character-set=utf8mb4 < file.sql` ব্যবহার করুন।

একই দাখিলা ভিন্ন বছর = **একই ব্যক্তি** (স্কিমায় বছর মাত্র তথ্য-কলাম), তাই নতুন বছরের
তালিকা ইমপোর্টে পুরোনো ছবি/ডক হারায় না (উপরে `dakhila`-ই দাঁড়িয়ে থাকে)।

## ধাপ ৬ — যাচাই (স্বয়ংক্রিয় স্মোক-টেস্ট)

```powershell
# Apache চালু থাকলে:
pwsh -File D:\dakhila_camera\server\smoke-test.ps1 `
  -Email admin@madrasa.com -Password 'StrongPass123'

# ছবি-আপলোডও পরীক্ষা করতে (দাখিলাটি students-এ থাকতে হবে):
pwsh -File D:\dakhila_camera\server\smoke-test.ps1 `
  -Email admin@madrasa.com -Password 'StrongPass123' `
  -Dakhila 554 -Photo C:\path\to\photo.jpg -DocType PHOTO
```
সব ঠিক থাকলে শেষ লাইন: `=== ফল: 17 পাস • 0 ফেল ===`

শিক্ষকের ছবির জন্য আলাদা পরীক্ষা (শুধু বেস-ঠিকানা লাগে — টোকেন DB থেকে নেয়):
```powershell
D:\xampp\php\php.exe -S 127.0.0.1:8099 -t D:\dakhila_camera    # আলাদা টার্মিনাল
D:\xampp\php\php.exe D:\dakhila_camera\server\smoke_teacher_photo.php http://127.0.0.1:8099/api/
```

Apache ছাড়া দ্রুত পরীক্ষা:
```powershell
D:\xampp\php\php.exe -S 127.0.0.1:8123 -t D:\dakhila_camera\server     # আলাদা টার্মিনাল
pwsh -File .\server\smoke-test.ps1 -Base http://127.0.0.1:8123/api -Email ... -Password ...
```

## API সারসংক্ষেপ

| Endpoint | পদ্ধতি | কাজ |
|---|---|---|
| `api/login.php` | POST JSON | `{email,password,device_id?}` → `{token, user}` (টোকেন বৈধ ৬০ দিন) |
| `api/pull.php` | GET | `?since=YYYY-MM-DD HH:MM:SS` → `{students:[], documents:[], now}` |
| `api/push_doc.php` | POST multipart | `dakhila, doc_type(PHOTO/BIRTH/FORM), file` → `{storage_path}` বা `{skipped:true}` |
| `api/push_teacher.php` | POST multipart | `class_name, forik_no, file, name?` → `{storage_path}` বা `{skipped:true}` (একই sha আগে থাকলে) |
| `api/push_teacher_doc.php` | POST multipart | `class_name, forik, doc_type(VOTER_ID/FORM), file` → `{storage_path}`; ফরমে PDF, ভোটার আইডিতে শুধু ছবি |
| `api/fetch_teacher_doc.php` | GET | উপরের মতো + `doc_type` → ডকুমেন্ট ফাইল (টোকেন প্রয়োজন) + `X-File-Sha256` |
| `api/push_teachers.php` | POST JSON | `{teachers:[{class_name,forik,name_bn,name_en,mobile,uid,department,designation}]}` → `{saved,skipped}`; **ছবি ছাড়াই** পুরো তালিকা (সর্বোচ্চ ৫০০ সারি) · `uid` সংখ্যা হলেই লেখে, বাকি সবই খালি হলে আগের মান রাখে (delta-সিঙ্ক নষ্ট হয় না) |
| `api/fetch_teacher.php` | GET | `?class_name=…&forik_no=…` → শিক্ষকের ছবি + `X-File-Sha256` (ফোন যাচাই করে) |
| `api/download_file.php` | GET | `?path=docs/554/BIRTH.jpg` → ছবি (টোকেন প্রয়োজন) + `X-File-Sha256`/`X-File-Size` হেডার (ডেটাবেজের হিসাব) |
| `api/admin_stats.php` | GET | admin: মোট/ছবি-তোলা/ডক + ক্লাসভিত্তিক + শেষ ২০টি সিঙ্ক |
| `create_user.php` | CLI | ইউজার তৈরি |

প্রত্যেক টোকেন-প্রয়োজনীয় কলে হেডার: `Authorization: Bearer <token>`
সার্ভারের সময়ই পরের `since` — ডিভাইস ঘড়ির ভুল হলেও sync নষ্ট হয় না।

## শিক্ষকের ছবি ও ডকুমেন্ট (টিচার)

অ্যাপে **ক্লাস → শিক্ষক** থেকে তিনটি ডকুমেন্ট সংগ্রহ করা যায় — **ছবি, ভোটার
আইডি, ফরম** (ছাত্রের ডক-ড্যাশবোর্ডের মতো স্লট-ভিত্তিক স্ক্রিন)। ছবি ছাড়াও
পুরো তালিকা (নাম, ক্লাস, ফরিক, মোবাইল) **সিঙ্কের সময়ই** সার্ভারে যায় — ছবি
থাকা বাধ্যতামূলক নয়, তাই admin-প্যানেলের **শিক্ষক** পাতায় সবার নাম দেখা যায়:

1. অ্যাপ সিঙ্ক → `push_teachers.php`-এ পুরো তালিকা একসাথে যায় (ছবির কলাম ছোঁয়ে
   না)। একই তালিকা আবার পাঠালে সারি বদলায় না, ফলে `updated_at` নড়ে না এবং
   pull-এর delta-সিঙ্ক নষ্ট হয় না।
2. প্রাতিষ্ঠানিক স্টাফ-তথ্য (DB v18): অ্যাপের বান্ডেল `Teacher_info.xlsx` থেকে
   `uid` · `department` · `designation` সিড হয় ও একই বস্তু `push_teachers.php`-এ
   যায় — server-এ টেবিলে `uid INT` + `department`/`designation VARCHAR(190)`
   কলাম আছে (**পুরনো DB**: `server/schema.sql` আবার ইমপোর্ট করলেই কলাম বসে,
   কাছাকাছি করলে নিজে `ALTER TABLE teachers ADD COLUMN …` দিয়ে যাবে)।
   admin-প্যানেলে নামের নিচে পদবি/বিভাগ/UID দেখায়, সার্চেও ধরে, আর
   এক্সেল/CSV এক্সপোর্টে আলাদা কলাম।
3. ছবি: `DakhilaCamera/Teachers/<ক্লাস>/<ফরিক>/` ফোল্ডারে `local` → `pending`
   → `push_teacher.php` (`uploads/teachers/…`)।
4. ভোটার আইডি/ফরম: `DakhilaCamera/Teachers/<ক্লাস>/<ফরিক>/<টাইপ>/` ফোল্ডারে
   → `push_teacher_doc.php` (`uploads/teacher_docs/…`)। ফরমে JPG/PNG/PDF,
   ভোটার আইডিতে শুধু ছবি। একই ফাইল (sha256) আগে থাকলে `{skipped:true}`।
5. অন্য ফোনে সিঙ্ক করলে `pull.php`-এর `teacher_docs`-তে তথ্য আসে; "সার্ভার থেকে
   নামান" চাপলে `fetch_teacher_doc.php` থেকে ডাউনলোড হয়, **sha256 মিলিয়ে**
   তবেই ফাইলটি রাখা হয় (না মিললে মুছে `SHA_MISMATCH` — নষ্ট ফাইল থাকে না)।
6. admin প্যানেলের **শিক্ষক** পাতায় ছবির থাম্বনেইল ও ডকুমেন্ট-লিংক দেখা যায়।

## পরীক্ষার নম্বর ইমপোর্ট (এক্সেল/CSV)

`/admin/import_results.php` পাতায় ফাইল বেছে নিয়ে **এক্সেল (.xlsx) সরাসরি**
আপলোড করা যায় — আগে CSV বানানোর দরকার ছিল। ফাইলে ২ কলাম: **১ম = দাখিলা
নম্বর, ২য় = প্রাপ্ত নম্বর**; শিরোনাম-সারি থাকলেও হয়।

* পড়া হয় নিজস্ব হালকা পড়ক দিয়ে (`admin/_xlsx.php`) — `ZipArchive` +
  `SimpleXML` ব্যবহার করে, তাই **Composer/PhpSpreadsheet লাগে না**; cPanel-এ
  `composer install` করার দরকার নেই।
* পুরনো **`.xls` (Office 97-2003) নয়** — সেটি আলাদা ফরম্যাট। এক্সেলে
  "Save As → Excel Workbook (.xlsx)" করে নিন, নয়তো ফাইলটি পড়া যাবে না।
* খালি ফাইলের নমুনা নিতে পাতার নিচের লিংক (CSV ও এক্সেল)।
* টেমপ্লেট ফাইলটি **PHP থেকে তৈরি** হয় (`results_template.php`) — প্রজেক্টের
  রুট `.htaccess` ইচ্ছাকৃতভাবে `.xlsx` ফাইল ডাউনলোড বন্ধ রাখে (সোর্স-কোড
  সুরক্ষার জন্য), সেই নিয়ম দুর্বল না করেই ডাউনলোডের ব্যবস্থা করা হয়েছে।

## অ্যাপ থেকে ছবি আমদানি (সার্ভার → ফোন)

অফিসের ফোনে তোলা ছবি/জন্মসনদ/ফরম অন্য শিক্ষকের ফোনে বা নতুন ফোনে নামাতে:

1. **সিঙ্ক** (`ক্লাউড সিঙ্ক` স্ক্রিন → "এখন সিঙ্ক করুন") — `pull` সার্ভারের
   ডক-তালিকা নিয়ে আসে; ফোনে না-থাকা ডকগুলো "ক্লাউড" তালিকায় জমা হয়
   (`cloud_docs` + `file_sha256`/`file_size`)।
2. **"সার্ভার থেকে ছবি আনুন"** বোতাম (সিঙ্ক স্ক্রিনে) অথবা ছাত্রের ডক-ড্যাশবোর্ডে
   সেই স্লটে "সার্ভার থেকে আনুন" — ছবি ডাউনলোড হয় ছাত্রের নিজের `v2` ফোল্ডারে
   (`DakhilaCamera/v2/<ক্লাস>/Forik_n/<দাখিলা>/<টাইপ>/…`) আর লোকাল DB-তে
   `documents` রো হিসেবে জমা হয় (`sync_state='synced'`, `storage_path` = সার্ভারের পথ)।
   এরপর দেখা/প্রিন্ট/গ্যালারি/জিপ এক্সপোর্ট স্বাভাবিকভাবেই কাজ করে।
3. প্রতিটি ফাইল ডাউনলোডের পর **sha256 যাচাই** হয় (DB-র হিসাবের সাথে মিলিয়ে); না
   মিললে ফাইল মুছে `SHA_MISMATCH` — নষ্ট ছবি ফোনে থাকে না।
4. সার্ভারে ফাইল না থাকলে (404) ফোনের পুরনো রেজিস্ট্রি-রো মুছে যায় (বারবার
   ব্যর্থ হওয়া ঠেকায়)। ছাত্রের তালিকা না থাকলে আগে একবার সিঙ্ক করতে হয়।

সার্ভার-পাশে নতুন কোনো টেবিল বা এন্ডপয়েন্ট লাগে না — `documents`-এ
`storage_path`, `file_sha256`, `file_size`, `mime_type` আগে থেকেই আছে
(`pull.php` `SELECT *` দেয়)। শুধু `download_file.php` এখন DB-র হিসাব থেকে
MIME ও sha256 হেডারে পাঠায়, যাতে ফোন যাচাই করে ফাইল নিতে পারে।

## রিয়েলটাইম ও সিকিউরিটির ডাবল-ক্লিক টুল (আপনার রান, ২০২৬-১১-০৩)

এগুলো **এজেন্ট চালায়নি** — UAC/সিস্টেম-পরিবর্তন জড়িত, তাই `.bat` ডাবল-ক্লিক করে আপনি
চালাবেন। প্রতিটিতেই ব্যাকআপ + ভেরিফিকেশন + `-Undo`/`-Uninstall` পথ আছে; ব্যর্থ হলে
আগের অবস্থাই ফিরে আসে। (`.bat`/`.ps1`-এর ভেতর ইংরেজি লেখা — এই পিসিতে বাংলা
`.ps1`-এর কারণে একবার পুরো বিল্ড ভেঙেছিল, কমিট `7a3a92f`; বাংলা ব্যাখ্যা এই পাতায়ই রাখা হলো।)

| টুল | কী করে | কখন চালাবেন |
|---|---|---|
| `tool/enable-wss.bat` | Apache-তে `mod_proxy_wstunnel` + TLS: `https://<IP>/Jamiatussunnah_apps/ws/` → `ws://127.0.0.1:8090` | ইতিমধ্যেই চালানো হয়েছে (F১ ✅) |
| `tool/enable-proxy-timeout.bat` | ws টানেলে `ProxyTimeout 20` বসায় (Apache রিস্টার্টসহ) | **২০২৬-১১-০৪ ১০:১৩-এ প্রয়োগকৃত** (`httpd -t` rc=0, `Apache2.4 restarted`)। ⚠️ **মাপা ফল:** আপগ্রেড-হওয়া `wss` টানেলে এই টাইমআউট কাজে না — গেটের মরা ক্লায়েন্টের সকেট Node ~১৫০ সে.-এর মধ্যে ছাড়েনি (`/health` sockets ১৯২ সে.-এ পড়ে); তাই **R১৬ টানেল-রানে এখনো লাল**, সোজা `ws://`-রানে সবুজ (`ms=৯`)। আসল প্রতিরোধ = রিং-অ্যাক (R২১/R২২ সবুজ)। ব্যাকআপ না-মিললে `-Undo`, `httpd -t` ফেল করলে স্ক্রিপ্ট নিজেই ব্যাকআপ ফেরায় ও Apache রিস্টার্ট করে না |
| `tool/install-lan-ca.bat` | PC-র `LocalMachine\Root`-এ **শুধু পাবলিক LAN CA সার্টিফিকেট** বসায় (কী নয়) → ক্রোমে `https://192.168.100.119/Jamiatussunnah_apps/admin/call.php` বিনা-সতর্কতায় খোলে (P৩b-র `getUserMedia`-র জন্য দরকার) | অ্যাডমিন-ব্রাউজার কল ব্যবহারের আগে। স্ট্যাটাস দেখুন: `powershell -NoProfile -ExecutionPolicy Bypass -File tool\install-lan-ca.ps1 -Verify` (মাপা: এখনও **অ-ট্রাস্টেড**) |
| `tool/install-realtime-service.bat` | LAN সাবনেটের জন্য `:8090` ফায়ারওয়েল + `Jamiatussunnah-Realtime` টাস্ক (At startup + At logon — ০৭/Nov থেকে দুই ট্রিগার) → **PC রিবুট বা লগইন-রান ব্যর্থ হলেও realtime সার্ভার বাঁচে** (V৩-এর T-১১) | **২০২৬-১১-০৪ ১০:১১-এ প্রয়োগকৃত**: টাস্কের `Last Result = 0` (আগে 255 — ভাঙা wrapper-এর জন্য), দুটি ফায়ারওল রুল (192.168.100.0/24, 192.168.137.0/24)। টাস্ক-পালা সুপারভাইজর আলাদা করে চালু করে না: `tool/realtime-loop.ps1`-এ **সিঙ্গল-ইনস্ট্যান্স গার্ড** (মিউটেক্স + 8090 লিসেনার দেখে দ্বিতীয়টি সাথে সাথে বেরিয়ে যায়)। `-Uninstall` দিয়ে টাস্ক+রুল সরানো যায়, `-Verify` দিয়ে স্ট্যাটাস (ট্রিগার/সেটিং/`lastResult`/HEALTH একসাথে) |
| `tool/restart-realtime.ps1` | `server.js` বদলালে রিস্টার্ট — এখন এটি `tool/realtime-loop.ps1` (সুপারভাইজর) ডিটাচ করে চালু করে; থামাতে `tool/.realtime.stop` ফাইল (রিস্টার্ট নিজেই সেটি বসায় ও সরায়)। `-ExecutionPolicy Bypass` লাগবে | প্রতি `tool/realtime-server/server.js` এডিটের পর |
| `tool/realtime-loop.ps1` | **সুপারভাইজর:** node মরে গেলে ৩ সে. পর আবার তোলে (ক্র্যাশ-লুপ হলে ৬→৬০ সে. পর্যন্ত ব্যাকঅফ), আগের সাইকেলের লগ `tool/.realtime.prev.log`-এ রাখে, আর **সিঙ্গল-ইনস্ট্যান্স গার্ড** (মিউটেক্স/পোর্ট দেখে দ্বিতীয় ইনস্ট্যান্স বেরিয়ে যায়)। **কেন:** মাপা ২০২৬-১১-০৪ সকাল — রাতের বেলা detached প্রসেস নীরবে মরেছিল (শেষ লাইন `TAIL_FAIL http 500 DB_ERROR`, স্ট্যাক-ট্রেস নেই), সকাল পর্যন্ত অ্যাডমিন পাতা "রিয়েলটাইম সার্ভার বন্ধ" দেখায়, ফোনে পুশ/রিং কিছুই যায়নি | স্বয়ংক্রিয়ভাবে `restart-realtime.ps1`-এর মাধ্যমে; স্থায়ী (রিবুট-পরবর্তী) চাইলে `install-realtime-service.bat` |
| **সার্ভার-লগ/প্রেজেন্স টিউনিং** | `tool/.realtime.log`-এ এখন প্রতি সকেট-নামার কারণ ছাপে: `DROP <user> reason=alive-timeout\|client-close\|rate-limit\|…  sockets=N`। **মাপা (২০২৬-১১-০৪):** wss-টানেলে চলমান ফোনের সকেট ~১৫–২০ সে. পরপর `alive-timeout`-এ কাটছিল (৪ মিনিটে ১৫ বার) — একটি দেরি-পং (Doze/TLS backpressure)ই সকেট মারত; এখন **দুইটি পরপর মিস** সহ্য হয় (`--alive-miss 2`, `/health`-এ `alive_miss`) → ১৫০ সে.-এ **০টি ড্রপ**, ফোন একটাই সেশনে ধরে আছে; সোজা ws-এ মরা সকেট still `ms=৯`-এ ধরা পড়ে | রিস্টার্টেই প্রয়োগ; টিউনিং দেখুন `curl http://127.0.0.1:8090/health` |

**০৭/Nov-এ শক্ত করা (মাপা):** আগের টাস্কে **একমাত্র ট্রিগার ছিল «At logon»**, `RestartCount=0`, `DisallowStartIfOnBatteries=True`, `ExecutionTimeLimit=PT72H` — ফলে ০৭/Nov সকালে লগইন-রানটি `0xC000013A` (কনসোল-বাতিল) দিয়ে তাৎক্ষণিক মরে যায়, কেউ আবার চেষ্টা করে না, আর প্যানেল সারা দিন «রিয়েলটাইম বন্ধ» দেখায় (লগের শেষ লাইন ০৫/Nov ২১:২২ `ECONNREFUSED 127.0.0.1:80` = Apache নেমেছিল)। এখন: BootTrigger+LogonTrigger, `StartWhenAvailable=True`, `RestartCount=2 / PT1M`, ব্যাটারি-ব্লক বন্ধ, `ExecutionTimeLimit=PT0S`, `MultipleInstances=IgnoreNew`; ফায়ারওয়াল রুল মুছে-আবার বসানো হয় (ডুপ্লিকেট জমে না)। **কোল্ড-স্টার্ট প্রমাণ (১০:৩২):** সব প্রসেস মেরে ৮০৯০-এ লিসেনার ০ → শুধু `schtasks /Run` → ২ সে.-এ `/health ok`, node ১ / সুপারভাইজার ১ / লিসেনার ১, `lastResult=0x00041301` (= চলছে)

**ফাইল/ডিস্ক পরিষ্কারকরণ এখন স্বয়ংক্রিয় + অ্যাডমিনে দৃশ্যমান:** নতুন পাতা
**`admin/chat_files.php`** (নেভে “চ্যাট ফাইল”) মোট ডেটা, স্টেট-গণনা (`uploading/ready/failed/deleted`),
প্রতি-ইউজার ৫০০MB কোটা-বার, কয়টির **কোনো বার্তা নেই** (অর্বান) এবং কয়টির **রো আছে কিন্তু
ডিস্ক-ফাইল নেই** (ভাঙা ফাইল) দেখায়; 🧹“ডিস্ক পরিস্কার” ও ⚠️“ভাঙা ফাইল চিহ্নিত করুন” বোতাম আছে
(CSRF, শুধু admin)। নতুন আপলোদের সঙ্গে সঙ্গেই পুরোনো অর্বান/আধা-আপলোদ স্বয়ংক্রিয়ভাবে মোছে
(`api/file_init.php`); ইউজার মোছার আগে তার চ্যাট-ফাইল+ডিস্ক-কপিও মোছে (`admin/users.php`)।

**বার্তা-লগে খোঁজ:** `admin/messages.php?q=…` — গ্রুপের বার্তার লেখা ও ফাইলের নাম খোঁজে;
**১-to-১ কথোপকথনের লেখা কুয়েরিতে তোলা হয় না** (N-১৩), তাই সেখানে মিলে কেবল শিরোনাম/সদস্যের নামে।

**গেট (প্রতি পরিবর্তনের পর এই ক্রমে):**

এক কমান্ডে মূল চেইন (লেখার গেট → realtime → B → ME → A → K → chat-smoke → ক্লিনআপ):

```
bash tool/gate-chain.sh
```

ক্রমের কারণ: প্রতিটি স্যুট শেষে নিজের টেস্ট-ইউজার মোছে (CASCADE), তাই `chat-smoke`-এর
আগে ইউজার আলাদে বানাতে হয়; `--dump-tokens` ছাড়া `tool/.chat-tokens.json`-এ
**পূর্ব-রানের মরা টোকেন** থাকে — গেট R0 এখন সেটি স্পষ্ট বার্তাসহ ধরে।

```
php tool/chat-test-users.php && php tool/chat-test-users.php extra
php tool/chat-test-users.php --dump-tokens
node tool/realtime-check.js                     # R0–R28b (টোকেন-তাজা + রিং-অ্যাক + মেশ-নজর + হার্টবিট + এডিট/মোছা নোটিশ)
WS_URL=wss://127.0.0.1/Jamiatussunnah_apps/ws/ node tool/realtime-check.js
php tool/ws-origin-check.php                    # O1–O13 + L1–L5 (Origin → ৪০৩ BAD_ORIGIN)
php tool/chat-smoke.php && php tool/throttle-check.php
php tool/call-check.php                         # K0–K17 (K17 = কল-কোয়ালিটি স্টোরেজ)
php tool/group-call-check.php                   # G1–G17 (গ্রুপ mesh ≤৪: CALL_FULL/decline/timeout/all_left)
php tool/mesh-migrate.php --verify              # MESH_SCHEMA_OK (callee NULL + call_participants)
php tool/drop-legacy-group-tables.php           # ড্রাই-রান: বাতিল group_calls টেবিল দুটো খালি ও অব্যবহৃত
php tool/file-check.php                         # A1–A26c (অর্বান/ইউজার-পার্জ/ভাঙা-ফাইল)
php tool/apk-abi-check.php                      # B1–B16 (ছোট ABI + OTA সামঞ্জস্য: latest==ABI build, ট্রায়াল নয়)
node tool/apk-cert-check.js <apk> [<apk> ...]        # JDK ছাড়াই সাইনিং সার্টিফিকেটের SHA-256 (পুরোনো APK-এর সঙ্গে মিললেই ফোনে আপডেট বসবে)
php tool/file-view-check.php                      # V0–V6 (আসল png/jpg/pdf/docx/xlsx/txt → init→get, মাইম/Range/403)
php tool/fileprovider-paths-check.php            # F1–F6 (FileProvider-রুট কভারেজ; --selftest = গেট ফেল-করে প্রমাণ)
php tool/background-ring-check.php              # R1–R7 (ringing→active→ended/missed)
php tool/admin-inbox-check.php                  # A1–A25 (খোঁজ + chat_files + লাইভ JSON API + «সংশোধিত»)
php tool/teachers-panel-check.php               # TP1–TP8 (শিক্ষক-তালিকা: ফিল্টার/ফ্র্যাগমেন্ট/CSV/ইনজেকশন)
php tool/message-controls-migrate.php --verify  # MESSAGE_CONTROLS_SCHEMA_OK (events/hides/call_signals)
php tool/message-controls-check.php             # ME1–ME14 (এডিট · রি-কল · নিজের-ফোনে লুকানো · আউটবক্স)
php tool/browser-call-check.php                 # B1–B18 (ব্রাউজার ↔ অ্যাপ কল + পাতা-রেন্ডার + অ্যাডমিন ফোর্স-এন্ড)
php tool/apk-fileprovider-check.php             # P0–P4 (আসল APK-তে FileProvider-রুট; --selftest = ফেল-প্রমাণ)
php tool/video-call-check.php                   # V1–V8 (ভিডিও মোড)
php tool/registration-check.php                 # G0–G10 (নিবন্ধন + ইমেইল/ইউজারনেম লগইন, লাইভ মিররসহ)
php tool/realtime-sweep-check.php               # S1–S4 (আটকে-থাকা ringing → missed; গ্রুপসহ)
php tool/bangla-text-check.php                     # নিজের লেখা: লিপি/বানান/আর্টিফ্যাক্ট (কমিট-বার্তাও: HEAD~N..HEAD); `--selftest` = নিয়মগুলো ফাঁকা-পাস নয় প্রমাণ
php tool/presence-touch-check.php && php tool/password-live-check.php
php tool/token-revoke-check.php
php tool/chat-test-users.php --cleanup          # সবসময় শেষে
```

⚠️ `tool/bangla-text-check.php`-র ডিফল্ট মোড এখন **অট্র্যাকড নতুন ফাইলও** দেখে
(`git status --porcelain`) — আগে `git diff --name-only HEAD`-ই চলত, ফলে
নতুন `messages_edit.php`-এর মতো ফাইলে দেৱনাগরী/চক্রপাণি অক্ষর ঢুকলেও ধরা
পড়েনি (মাপা)। `lib/utils/translit/`-এ সেই লিপি ইচ্ছাকৃত ডোমেইন-উদাহরণ, তাই
সেখানে LIPPI নিয়মটি প্রযোজ্য নয়।

## ট্রাবলশুটিং (যা যা লাইভে ধরা পড়েছে)

| উপসর্গ | কারণ ও সমাধান |
|---|---|
| `#1064 ... near 'uuid' / 'timestamptz'` | Postgres-এর স্কিমা phpMyAdmin-এ চালানো হয়েছে → **শুধু `server/schema.sql`** চালান |
| `#1061 Duplicate key name 'idx_...'` | পুরোনো স্কিমা-ফাইল; এখন ইনডেক্স টেবিলের ভেতরে — নতুন ফাইল আবার চালালেই ঠিক |
| `টোকেন ছাড়া 401` তবে টোকেন পাঠিয়েও 401 | Apache CGI/FastCGI-তে Authorization হেডার PHP-তে পৌঁছায় না → `api/.htaccess` (SetEnvIf) ফাইলটি রাখতে ভুলবেন না |
| লগইন পেজ/আপলোড 500, `Call to undefined function str_contains()` | PHP 8-only কোড PHP 7.4-এ — এখন সব PHP 7.4-সামঞ্জস্য (XAMPP 7.4.33-এ যাচাই করা) |
| আপলোড 10MB-এর বেশি হলে ফেল | `api/.htaccess`-এ `upload_max_filesize 12M`/`post_max_size 14M` দেওয়া আছে; cPanel-এ PHP সেটিং থেকে বাড়ান |
| বাংলা `?????` হয়ে গেল | কনসোল-কোডপেজ; phpMyAdmin বা `--default-character-set=utf8mb4` দিয়ে UTF-8 ফাইল ইমপোর্ট করুন |
| `NO_STUDENT — এই দাখিলার ছাত্র সার্ভারে নেই` | প্রথমে ধাপ ৫-এর মতো তালিকা সার্ভারে তুলুন |
| `skipped:true` এল | একই ছবি আগেই আপলোড হয়েছে (sha256 মিল) — এটাই কাঙ্ক্ষিত, ব্যান্ডউইথ বাঁচে |

## নিরাপত্তা-চেকলিস্ট (আগে পড়ুন)

1. **HTTPS ছাড়া ইন্টারনেটে খুলবেন না** — টোকেন ও ছবি খোলা যাবে। cPanel-এ ফ্রি
   Let's Encrypt; XAMPP-এ শুধু স্থানীয় টেস্টের জন্য `http` ঠিক আছে।
2. `api/config.php` — প্রোডাকশনে ওয়েবরুটের বাইরে রাখুন, শক্ত DB-পাসওয়ার্ড দিন।
3. `uploads/`-এ PHP বন্ধ (`php_flag engine off` — `.htaccess` ফাইলে দেওয়া আছে)।
4. **টোকেন ৬০ দিনে মেয়াদোত্তীর্ণ**; শিক্ষক চলে গেলে `/admin` থেকে ইউজার মুছুন
   (`auth_tokens` CASCADE-এ মুছে যাবে)।
5. **নিয়মিত ব্যাকআপ:** `D:\xampp\mysql\bin\mysqldump.exe -u root dakhila_camera > backup.sql`
   + `uploads/` ফোল্ডারের কপি। প্রোডাকশনে দিনে একবার স্বয়ংক্রিয় করুন।
6. ছবি/নাম/অভিভাবকের নম্বর = সংবেদনশীল ডেটা → প্রতিষ্ঠানের লিখিত সম্মতি নিন,
   অ্যাক্সেস কেবল দায়িত্বপ্রাপ্ত শিক্ষকদের দিন।

## এখনো যা নেই (পরের ধাপে)

| বাকি কাজ | কারণ/proposed |
|---|---|
| **ছাত্র-তালিকা সার্ভারে push** (`push_students.php`) | এখন phpMyAdmin-এ CSV ইমপোর্ট করতে হয়; S2-তে অ্যাপ থেকেই সরাসরি যাবে |
| **Flutter SyncService (S2)** | লগইন স্ক্রিন, `pull` → লোকাল DB, pending-ছবির তালিকা → `push_doc`, অফলাইন-কিউ + retry, AppBar ব্যাজ |
| **লোকাল DB v10** | `sync_state`, `server_rev`, `captured_by` কলাম (এখন স্কিমায় টেবিল প্রস্তুত) |
| **Admin Panel (S5)** | `admin_stats.php`-এর ডেটা দিয়ে ক্লাসভিত্তিক অগ্রগতি, অনুমোদন, ছবি-যাচাই |
| **sync_log লেখা** | `push` শেষে `sync_log`-এ হিসাব যোগ (এখন টেবিল ও endpoint প্রস্তুত) |

---

# মোবাইল সিঙ্ক-স্ক্রিন পলিশ (2026-09-27)

সার্ভার-অ্যাপের সংযোগ আটকে গেলে শিক্ষকরা হাতে-কলমে ঠিক করতে পারতেন না —
এই ধাপে চারটি সমস্যার সমাধান করা হয়েছে।

| সমস্যা | সমাধান | ফাইল |
|---|---|---|
| সার্ভারের IP বদলে গেলে (রাউটার রিস্টার্ট/DHCP) ইউজার হাতে-কলমে IP মনে করতেন | **সংযোগ-স্থায়িত্ব:** কাজ-করা ৫টি ঠিকানা prefs-এ মনে রাখা হয়; লগইন কার্ডে চিপে চাপ দিলেই বসে যায়। সাথে "সার্ভারের শেষ সাড়া" সময় দেখায় | `sync_models.dart`, `sync_screen.dart` |
| কেন সিঙ্ক হচ্ছে না বুঝতে আলাদা আলাদা বোতাম চাপতে হতো | **"সব ঠিক করুন" ডায়াগনস্টিক:** ৯টি চেক (ঠিকানা, ওয়াইফাই, সার্ভার-টিসিপি, ডাটাবেজ, লগইন, wifiOnly, অটো-সিঙ্ক, ব্যর্থ ছবি, স্টোরেজ) এক ট্যাপে; প্রতিটির সাথে বোতামযোগ্য সমাধান | `sync_diagnostics.dart` (নতুন), `sync_screen.dart` |
| ইতিহাসে শুধু শেষ ৫টি এক-লাইনের হিসাব | **বিস্তারিত ইতিহাস স্ক্রিন:** সব ৩০টি সেশন, প্রতিটির আপলোড/আমদানি/ব্যর্থ চিপ + পূর্ণ নোট, মুছে ফেলার সুবিধা | `sync_history_screen.dart` (নতুন) |
| সিঙ্ক চলাকালীন শুধু একটা অনিশ্চিত বার — কতটা হয়েছে বোঝা যেত না | **বাস্তব ধাপ-প্রগতি:** AppBar ব্যাজে `৩/২৫` ও determinate রিং; কার্ডে "ধাপ ২/৫" | `sync_models.dart`, `sync_service.dart`, `list_screen.dart` |

**গুরুত্বপূর্ণ সিদ্ধান্ত:** ডায়াগনস্টিক-এর চেকগুলো একটি **আলাদা ক্লাসে
(`SyncDiagnostics.run`)**, UI থেকে বিচ্ছিন্ন — ফলে ফোন/সার্ভার ছাড়াই টেস্ট করা
যায় (`test/sync_diagnostics_test.dart`, ২৩টি অ্যাসার্শন)।
`runDiagnostics()` শুধু ডিভাইস-পর্যায়ের পরীক্ষাগুলো (ওয়াইফাই/টিসিপি/স্টোরেজ)
সমান্তরালে চালায়, যাতে কম সময় লাগে।
