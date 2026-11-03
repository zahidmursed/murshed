# পরিকল্পনা: ছাত্রদের ম্যনুয়াল হাজিরা সিস্টেম

> **স্কোপ:** ওয়েব অ্যাডমিন প্যানেলে (`http://localhost/dakhila_camera/admin/`) ক্লাস→ফরিক
> ফিল্টারিং সহ সিঙ্গেল/বাল্ক হাজিরা-এন্ট্রি ও সামারী + ক্লাস>ফরিক রিপোর্ট।
>
> **অবস্থা:** ✅ **সম্পূর্ণ — পর্যায় ০–৪ সবই সম্পন্ন** (২০২৬-১০-০৭/০৮) • ভবিষ্যৎ পর্যায় ৫ ঐচ্ছিক • **শেষ হালনাগাদ:** 2026-10-08
> **রেফারেন্স কমিট:** cb76a0a

---

## ০. কোডবেস-অবজারভেশন (যার উপর এই পরিকল্পনা দাঁড়িয়ে)

| বিষয় | বর্তমান অবস্থা |
|---|---|
| উৎস ফোল্ডার | `server/admin/` (git-tracked)। **root-এর `/admin/` হলো deploy-artifact** (`.gitignore:80:/admin/`) — `tool/deploy-server.ps1` কপি করে |
| URL | `http://localhost/dakhila_camera/admin/index.php` → অর্থাৎ root `/admin/` |
| হাজিরা টেবিল/পেজ | **একদম নেই** (grep করে নিশ্চিত) — greenfield |
| `students` | `dakhila` PK, `class_name`, `forik_no`, `class_level`, `deleted_at`; ইনডেক্স `KEY idx_students_forik (class_name, forik_no)` |
| ক্লাস→ফরিক ফিল্টারের রেফারেন্স | `server/admin/teachers.php` + `server/admin/_teachers_query.php` (cascading select, গ্রুপ-ভিউ, `$sumLink`/`$keepQs` closure) |
| বাল্ক ইনপুটের রেফারেন্স | `server/admin/import_results.php` (CSV/XLSX), `server/admin/student.php` (POST + CSRF + flash + redirect) |
| রিপোর্ট/এক্সপোর্টের রেফারেন্স | `server/admin/report.php` (সামারী কার্ড → ১০০ রো প্রিভিউ → `?format=csv` stream, UTF-8 BOM + `csv_safe()`) |
| CSS প্রাইমিটিভ | `server/admin/style.css`-এ `.cards .card .statbar .stat .tprog .filters .badge .pager .panel .grid2 .pill .trend` + `@media print` |
| Bootstrap helpers | `server/admin/_guard.php`: `require_admin_panel()`, `h()`, `csrf_field()`, `csrf_verify()`, `flash()`, `redirect()`, `dv()`, `csv_safe()` |
| নেভ | `server/admin/_layout.php`-এর `$nav` অ্যারে |
| PHP/DB | PHP 7.4.33 (XAMPP CLI: `D:\xampp\php\php.exe`), mysqli, `db()` ← `server/api/config.php` |
| মাইগ্রেশন ধাঁচ | `server/schema.sql` — `CREATE TABLE IF NOT EXISTS` + শর্তসাপেক্ষ `ALTER` (INFORMATION_SCHEMA + `PREPARE/EXECUTE`) |

---

## ১. লক্ষ্য ও অ-লক্ষ্য

**লক্ষ্য (v1):**

1. ক্লাস → ফরিক ক্যাসকেডিং ফিল্টারে ছাত্র-রোস্টার দেখে হাজিরা নেওয়া।
2. দুই মোড: **বাল্ক** (এক ক্লিকে পুরো শ্রেণি) ও **সিঙ্গেল** (একজন একজন দ্রুত)।
3. রিপোর্ট: **সামারী** (KPI + ক্লাসভিত্তিক অগ্রগতি + ট্রেন্ড) ও **ক্লাস>ফরিক ম্যাট্রিক্স** (ছাত্র × তারিখ)।
4. CSV এক্সপোর্ট ও প্রিন্ট-উপযোগী আউটপুট।
5. ড্যাশবোর্ডে আজকের হাজিরা-অবস্থা ও দ্রুত-লিংক।

**অ-লক্ষ্য (v1-এ নয়):**

- মোবাইল অ্যাপে হাজিরা সিঙ্ক / শিক্ষক-অ্যাকাউন্ট দিয়ে হাজিরা নেওয়া (Phase 5 / আলাদা সিদ্ধান্ত)।
- পিরিয়ড/বিষয়ভিত্তিক হাজিরা (স্কিমায় `period` কলাম সংরক্ষিত, UI-তে নেই)।
- অভিভাবক SMS/নোটিফিকেশন।

---

## ২. ডাটাবেজ ডিজাইন

`server/schema.sql`-এর বিদ্যমান ধাঁচে idempotent ব্লক হিসেবে যোগ হবে:

```sql
-- ---------------------------------------------------------------------------
-- ৯. attendance — ছাত্রদের ম্যনুয়াল হাজিরা (দৈনিক; period ভবিষ্যতের জন্য সংরক্ষিত)
--    এক ছাত্র × এক দিন × এক period = এক সারি (UNIQUE) → পুনরায় মার্ক করলে update
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS attendance (
  id          BIGINT      NOT NULL AUTO_INCREMENT PRIMARY KEY,
  att_date    DATE        NOT NULL,
  period      VARCHAR(32) NOT NULL DEFAULT '',   -- ভবিষ্যতে সকাল/বিকাল; v1-এ খালি
  dakhila     VARCHAR(64) NOT NULL,
  class_name  VARCHAR(190) NOT NULL DEFAULT '',  -- মার্ক করার সময়ের স্ন্যাপশট
  forik_no    VARCHAR(32)  NOT NULL DEFAULT '',
  status      ENUM('P','A','L') NOT NULL DEFAULT 'P',  -- উপস্থিত/অনুপস্থিত/ছুটি
  note        VARCHAR(190) NULL,
  marked_by   CHAR(36)   NULL,
  marked_at   DATETIME   NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at  DATETIME   NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_att_day (att_date, period, dakhila),
  KEY idx_att_scope (att_date, class_name, forik_no),
  KEY idx_att_student (dakhila, att_date),
  CONSTRAINT fk_att_student FOREIGN KEY (dakhila)
    REFERENCES students(dakhila) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
```

**ডিজাইন-যুক্তি:**

- `class_name`/`forik_no` **ডিনর্মালাইজড স্ন্যাপশট** — পরে ছাত্র ক্লাস/ফরিক বদলালেও পুরনো
  রিপোর্ট ও আর্কাইভ অক্ষত থাকবে। (সেভের সময় `students` থেকে কপি হয়।)
- `UNIQUE (att_date, period, dakhila)` → ডুপ্লিকেট অসম্ভব; তাই সেভ হবে
  `INSERT … ON DUPLICATE KEY UPDATE` — বারবার মার্ক করলেও রিস্ক নেই।
- `idx_att_scope (att_date, class_name, forik_no)` → ক্লাস>ফরিক রিপোর্ট ইনডেক্স-স্ক্যানে বসবে।
- `idx_att_student (dakhila, att_date)` → একজন ছাত্রের মাসিক ম্যাট্রিক্স/শতাংশ।
- `idx_students_forik (class_name, forik_no)` (বিদ্যমান) → রোস্টার কোয়েরি।
- নাম `attendance` — একই সার্ভারের অন্য মাদ্রাসা DB-তেও এই নাম ব্যবহৃত হয়,
  তাই ইকোসিস্টেমের সাথে সামঞ্জস্য।
- FK `ON DELETE CASCADE` — `documents`/`case_notes`-এর মতোই (ছাত্ররা soft-delete হয়,
  তাই বাস্তবে খুব কমই ট্রিগার হবে)।

### মাইগ্রেশন ধাপ

1. `admin/backup.php?action=download` থেকে সম্পূর্ণ `.sql` ব্যাকআপ নিন।
2. `server/schema.sql`-এ উপরের ব্লক যোগ করুন।
3. phpMyAdmin → Import → `server/schema.sql` (idempotent, পুনরায় চালালেও কিছু ভাঙে না)।
4. `tool/deploy-server.ps1` চালিয়ে root `/admin/`-এ অ্যাপ-ফাইল পৌঁছে দিন।

---

## ৩. ফাইল ম্যাপ

| ফাইল | অবস্থা | কাজ |
|---|---|---|
| `server/admin/_attendance_query.php` | **নতুন** | ফিল্টার-পার্সার, রোস্টার/সামারী/ম্যাট্রিক্স কোয়েরি, `attendance_save()` |
| `server/admin/attendance.php` | **নতুন** | হাজিরা এন্ট্রি — ক্লাস→ফরিক ফিল্টার + সিঙ্গেল/বাল্ক |
| `server/admin/attendance_report.php` | **নতুন** | সামারী + ক্লাস>ফরিক ম্যাট্রিক্স + CSV/প্রিন্ট |
| `server/admin/_layout.php` | সম্পাদনা | nav-এ `'attendance.php' => 'হাজিরা'` ও `'attendance_report.php' => 'হাজিরা রিপোর্ট'` |
| `server/admin/index.php` | সম্পাদনা | ড্যাশবোর্ডে "আজকের হাজিরা" KPI ও "হাজিরা বাকি" প্যানেল |
| `server/admin/style.css` | সম্পাদনা | স্ট্যাটাস-সেগমেন্ট বাটন, ম্যাট্রিক্স স্টিকি-হেডার, কাউন্টার-ফুটার |
| `server/schema.sql` | সম্পাদনা | উপরের `attendance` ব্লক |

> **গুরুত্ব:** কোড শুধু `server/admin/`-এই লিখবেন। root `/admin/` শুধু
> `tool/deploy-server.ps1` দিয়ে কপি হয় — সরাসরি হাতে বদলালে git-এ যাবে না。

---

## ৪. `_attendance_query.php` — শেয়ারড লজিক

`_teachers_query.php`-র মডেলে (সব কোয়েরি এক জায়গায়, দুই পেজই ব্যবহার করবে):

```php
function attendance_filter(array $get): array
//   ফেরত: where, params, types, date, class, forik, q, mode, tab, from, to, status
//   কী: date(YYYY-MM-DD), class, forik(''=সব | 'none'=ফরিক খালি | অন্য=সেই ফরিক),
//        q(দাখিলা/নাম), mode(single|bulk), tab(summary|matrix), from, to, status(P|A|L)

function attendance_class_options(): array
//   students থেকে ক্লাস-তালিকা, ড্যাশবোর্ডের ক্রমে:
//   ORDER BY MIN(CAST(NULLIF(class_level,'') AS UNSIGNED)) IS NULL,
//            MIN(CAST(NULLIF(class_level,'') AS UNSIGNED)), class_name

function attendance_forik_options(string $class): array
//   SELECT DISTINCT forik_no FROM students
//    WHERE deleted_at IS NULL AND class_name = ?
//    ORDER BY CAST(NULLIF(forik_no,'') AS UNSIGNED), forik_no

function attendance_roster(string $where, array $params, string $types): array
//   students LEFT JOIN attendance (att_date = ?) → রোস্টার + আগের অবস্থা

function attendance_save(string $date, array $rows, ?string $userId): array
//   ট্রানজেকশনে upsert; $rows = [['dakhila','class_name','forik_no','status'], …]
//   ফেরত: ['saved' => n, 'skipped' => n]

function attendance_summary(string $from, string $to, string $class, string $forik): array
function attendance_matrix(string $from, string $to, string $class, string $forik): array
function attendance_keep_qs(array $over = []): string   // URL ধরে রাখা (export/paging)
```

**নিরাপত্তা নিয়ম (সব ফাংশনে প্রযোজ্য):**

- `status` → শুধু `['P','A','L']` allow-list; `mode`/`tab` → allow-list।
- `att_date`/`from`/`to` → `DateTime::createFromFormat('Y-m-d')` দিয়ে যাচাই;
  রিপোর্টে সর্বোচ্চ ৩৬৬ দিনের রেঞ্জ।
- কলাম-নাম কখনো ইউজার-ইনপুট নয়; সব মান prepared statement-এ।
- সার্চ `LIKE`-এ `%`/`_` escape (বিদ্যমান `students.php` প্যাটার্ন হুবহু)।

---

## ৫. `attendance.php` — হাজিরা এন্ট্রি

### ৫.১ ফিল্টার বার (`teachers.php`-র ধাঁচে, `onchange="this.form.submit()"`)

```
[তারিখ ২০২৬-১০-০৭] [ক্লাস ▾] [ফরিক ▾] [🔍 দাখিলা/নাম]  ( সিঙ্গেল | বাল্ক )  [আগের দিন থেকে কপি]
```

- **তারিখ:** default `today`; `←/→` দিয়ে এক দিন পেছানো/সামনে যাওয়া।
- **ক্লাস:** `attendance_class_options()`, খালি মানে "সব ক্লাস"।
- **ফরিক (cascading):** নির্বাচিত ক্লাসের `attendance_forik_options()` + অপশন
  `none` = "ফরিক ছাড়া" (`forik_no IS NULL OR ''`) + খালি = "সব ফরিক"।
  ক্লাস খালি থাকলে ফরিক-ড্রপডাউন disabled।
- URL প্যারামিটার: `date`, `class`, `forik`, `q`, `mode` — সবই bookmarkable
  (`attendance_keep_qs()` closure দিয়ে)।

### ৫.২ বাল্ক মোড (ডিফল্ট)

- হেডারে **মাস্টার টগল**: "সবাই উপস্থিত" / "সবাই অনুপস্থিত" / "সব মুছুন"।
- রোস্টার টেবিল: `ক্রম | দাখিলা | নাম | ফরিক | [উপস্থিত|অনুপস্থিত|ছুটি] সেগমেন্ট | আগের অবস্থা`
- প্রতি সারিতে রেডিও-স্টাইল সেগমেন্ট (JS দিয়ে hidden input ভরা)।
- **স্টিকি ফুটার:** `উপস্থিত ৩২ · অনুপস্থিত ২ · ছুটি ০ · মোট ৩৪` + **সংরক্ষণ করুন** (একটিই POST)।
- ইতিমধ্যে মার্ক করা থাকলে প্রি-সিলেক্টেড + "আপডেট হবে" সূচক (`badge b-mut`)।
- কীবোর্ড-ফ্রেন্ডলি: সারিতে ফোকাস রেখে `Space/←/→` দিয়ে স্ট্যাটাস বদলানো (ছোট inline JS)।
- খালি রোস্টার (ফিল্টারে কেউ না মিললে) → `.muted` মেসেজ + "ফিল্টার রিসেট" বাটন।

### ৫.৩ সিঙ্গেল মোড

- প্রতি ছাত্রের কার্ড/সারিতে ক্লিক → স্ট্যাটাস টগল → debounced AJAX POST
  (`action=mark_one`, CSRF টোকেন ফিল্ডে/হেডারে)।
- সার্ভার-সাইড একই `attendance_save()` লজিক (রেসপন্সে নতুন কাউন্টার ফেরত)।
- ব্যর্থ হলে পুরনো অবস্থা ফিরিয়ে এনে `flash err` দেখানো।
- সার্চ-বার দিয়ে দ্রুত ছাত্র খুঁজে এককভাবে মার্ক করা যায়।

### ৫.৪ সেভ (POST) — `action=save_bulk` / `action=mark_one`

```php
csrf_verify();                              // _guard.php
// তারিখ যাচাই, status allow-list, প্রতি ছাত্রের class/forik students থেকে নিশ্চিত
// ট্রানজেকশনে:
// INSERT INTO attendance (att_date, period, dakhila, class_name, forik_no, status, marked_by)
// VALUES (?,?,?,?,?,?,?) ON DUPLICATE KEY UPDATE status=VALUES(status), marked_by=VALUES(marked_by)
flash('৩৪ জনের হাজিরা সংরক্ষিত ✓');
redirect('attendance.php?…');   // PRG — ফর্ম-রিসাবমিশন এড়াতে
```

- `marked_by` = `$_SESSION['uid']`; `students.deleted_at IS NULL` ছাড়া কাউকে মার্ক করা যাবে না।
- "আগের দিন থেকে কপি" → আগের কার্যকর তারিখের `A`/`L` তালিকা নিয়ে আজকের ফর্মে প্রি-সিলেক্ট
  (সেভ করে না, শুধু UI-তে বসায়)।

### ৫.৫ রোস্টার কোয়েরি

```sql
SELECT s.dakhila, s.stu_name, s.class_name, s.forik_no,
       a.status AS prev_status, a.marked_at
  FROM students s
  LEFT JOIN attendance a
         ON a.dakhila = s.dakhila AND a.att_date = ? AND a.period = ''
 WHERE s.deleted_at IS NULL
   [AND s.class_name = ?]
   [AND (s.forik_no IS NULL OR s.forik_no = '')      -- forik=none
     | s.forik_no = ?]                                -- forik=…
   [AND (s.dakhila LIKE ? OR s.stu_name LIKE ? …)]    -- q
 ORDER BY CAST(NULLIF(s.forik_no,'') AS UNSIGNED), s.forik_no,
          CAST(s.dakhila AS UNSIGNED), s.dakhila
```

---

## ৬. `attendance_report.php` — সামারী + ক্লাস>ফরিক

### ৬.১ ফিল্টার ও ট্যাব

```
[শুরু ২০২৬-১০-০১] [শেষ ২০২৬-১০-৩১] [ক্লাস ▾] [ফরিক ▾] [শুধু অনুপস্থিত ☐]  ( সামারী | ক্লাস>ফরিক )
                                     [⬇ CSV] [🖨 প্রিন্ট]
```

- ডিফল্ট রেঞ্জ = চলতি মাস; ট্যাব `tab=summary|matrix`; ক্লাস>ফরিক ফিল্টার দুই ট্যাবেই প্রযোজ্য।

### ৬.২ ট্যাব A — সামারী

- **KPI কার্ড (`.cards`):** `মোট ক্লাস` · `গড় উপস্থিতি %` · `আজকের অগ্রগতি` · `মোট অনুপস্থিতি-ঘটনা`
  — প্রতিটি সংখ্যা ক্লিকযোগ্য (`$sumLink`-স্টাইল), ক্লিক করলে সেই ফিল্টারে যাবে।
- **ক্লাসভিত্তিক টেবিল + প্রোগ্রেস বার** — **`.tprog` কম্পোনেন্ট সরাসরি পুনর্ব্যবহার**
  (দুটি বার: উপস্থিতি-% ও মার্ক-করা-দিন); সারির সংখ্যায় ক্লিক → সেই ক্লাসের ম্যাট্রিক্স।
- **১৪ দিনের ট্রেন্ড** — ড্যাশবোর্ডের `.trend` চার্টের ধাঁচে দৈনিক উপস্থিতি%।
- সর্বনিম্ন উপস্থিতির ক্লাস আগে (ড্যাশবোর্ডের `$needWork` সার্ট লজিক)।

**ক্লাসভিত্তিক সামারী SQL:**

```sql
SELECT a.class_name,
       COUNT(DISTINCT a.att_date)                AS days_marked,
       COUNT(*)                                  AS marks,
       SUM(a.status = 'P')                       AS present,
       SUM(a.status = 'A')                       AS absent,
       SUM(a.status = 'L')                       AS leave,
       ROUND(100 * SUM(a.status='P') / NULLIF(COUNT(*),0), 1) AS pct
  FROM attendance a
 WHERE a.att_date BETWEEN ? AND ?
   [AND a.class_name = ?]
   [AND a.forik_no = ?  |  (a.forik_no IS NULL OR a.forik_no='')]
 GROUP BY a.class_name
 ORDER BY pct ASC, a.class_name
```

### ৬.৩ ট্যাব B — ক্লাস > ফরিক ম্যাট্রিক্স

- রো = ছাত্র, কলাম = তারিখ (`P`/`A`/`L` ব্যাজ), শেষে `উপস্থিত/মোট · %`।
- **গ্রুপ-হেডার ক্লাস → ফরিক** — `teachers.php`-র এক-পাস ট্রিক হুবহু:

```sql
ORDER BY a.class_name,
         (a.forik_no IS NULL OR a.forik_no = ''),
         CAST(NULLIF(a.forik_no,'') AS UNSIGNED), a.forik_no,
         CAST(s.dakhila AS UNSIGNED), s.dakhila
```

  PHP-তে `$clsNow`/`$forikNow` তুলনা করে হেডার বসানো — কোনো অতিরিক্ত কোয়েরি লাগে না।
- তারিখ-কলাম স্টিকি-হেডার (স্ক্রলে থাকবে); মার্ক না করা দিন = `–`।
- গ্রুপিং `attendance.class_name` (স্ন্যাপশট) ধরে — রোস্টারের বর্তমান ক্লাস নয়,
  যেন ঐতিহাসিক রিপোর্ট স্থির থাকে।

**ম্যাট্রিক্স ডেটা-সোর্স:**

```sql
SELECT s.dakhila, s.stu_name, a.att_date, a.status
  FROM students s
  JOIN attendance a ON a.dakhila = s.dakhila
 WHERE a.att_date BETWEEN ? AND ?   -- + ক্লাস/ফরিক ফিল্টার
```

PHP-তে `statusMap[dakhila][att_date] = status` বানিয়ে টেবিল বানানো হবে
(তারিখ-কলাম গতিশীল, তাই পিভট SQL নয় — PHP pivot, ≤৩৬৬ দিনের সীমায়)।

### ৬.৪ এক্সপোর্ট ও প্রিন্ট

- `?format=csv` → **stream** (পুরো রোস্টার, মেমোরি-নিরাপদ), UTF-8 BOM, `csv_safe()` —
  `report.php`-র লজিক হুবহু অনুসরণ।
  হেডার: `দাখিলা, নাম, ক্লাস, ফরিক, <তারিখগুলো…, উপস্থিত, মোট, %>` (ম্যাট্রিক্স) অথবা
  `ক্লাস, দিন, মার্ক, উপস্থিত, অনুপস্থিত, ছুটি, %` (সামারী)।
- প্রিন্ট → `@media print` ইতিমধ্যে `.filters/.toolbar/td:last-child` লুকায়;
  মাত্র কয়েকটি অতিরিক্ত নিয়ম (স্টিকি ফুটার/টগল লুকানো)।

---

## ৭. ড্যাশবোর্ড ইন্টিগ্রেশন (`server/admin/index.php`)

- **KPI কার্ড:** "আজকের হাজিরা" → `মার্ক করা ০/৩৪` (লিংক `attendance.php?date=today`)।
  মার্কই না থাকলে `badge b-wait`, সম্পূর্ণ হলে `badge b-ok`।
- **"এখনই যা দরকার" প্যানেলে** নতুন সারি: আজকের হাজিরা না দিলে
  "📅 আজকের হাজিরা বাকি →" (`attendance.php?date=today`)।
- **nav (`_layout.php`):**

  ```php
  'attendance.php'        => 'হাজিরা',
  'attendance_report.php' => 'হাজিরা রিপোর্ট',
  ```

---

## ৮. নিরাপত্তা চেকলিস্ট

- [x] প্রতিটি পেজ: `_guard.php` + `require_admin_panel()` (প্যানেল admin-only)।
- [x] সব POST: `csrf_verify()`; ফর্মে `csrf_field()`।
- [x] সব কোয়েরি prepared statement; কলাম-নাম allow-list থেকে।
- [x] আউটপুট `h()`; CSV `csv_safe()` (formula-injection)।
- [x] `status`/`mode`/`tab`/`sort` → কঠোর allow-list।
- [x] তারিখ যাচাই + রিপোর্ট রেঞ্জ ≤ ৩৬৬ দিন।
- [x] `admin/.htaccess`-এ `^_` ব্লকড → `_attendance_query.php` URL-এ যাবে না।
- [x] POST → `redirect()` (PRG), যান ডুপ্লিকেট-সাবমিট।

---

## ৯. পর্যায়ভিত্তিক সময়সূচি

| পর্যায় | কাজ | ডেলিভারেবল |
|---|---|---|
| **0** ✅ | ব্যাকআপ → `schema.sql` মাইগ্রেশন → ডিপ্লয় | `attendance` টেবিল চালু |
| **1** ✅ | `_attendance_query.php` + `attendance.php` (বাল্ক) + nav | দৈনিক হাজিরা চালু |
| **2** ✅ | সিঙ্গেল/AJAX মোড, সার্চ ✅(পর্যায় ১-এই), "গত দিন থেকে কপি", কীবোর্ড শর্টকাট | দ্রুত সংশোধন |
| **3** ✅ | `attendance_report.php` (সামারী + ম্যাট্রিক্স) + CSV + প্রিন্ট | রিপোর্ট সম্পূর্ণ |
| **4** ✅ | ড্যাশবোর্ড KPI + CSS পলিশ + সব পেজে ক্রস-লিংক | ইন্টিগ্রেশন |
| **5** *(ঐচ্ছিক)* | `api/push_attendance.php` (অ্যাপ সিঙ্ক), পিরিয়ড UI, অভিভাবক SMS | ভবিষ্যৎ |

**অনুমান:** পর্যায় 0–1 ≈ ১ সেশন, 2–3 ≈ ১ সেশন, 4 ≈ আধা সেশন।

### পর্যায় ০–১ সম্পন্নকরণ-নোট (২০২৬-১০-০৭)

**ডেলিভারেবল:** `server/schema.sql` (সেকশন ১১) · `_db_backup/mig_attendance.sql` ·
`server/admin/_attendance_query.php` (২৫৮ লাইন) · `server/admin/attendance.php` (৩১১ লাইন) ·
`style.css` (হাজিরা-ব্লক) · `_layout.php` nav-এ "হাজিরা"।

**যাচাইয়ের ফলাফল:**

- ব্যাকআপ: `_db_backup/pre_attendance_20261007-221357.sql` (৩.০৬ MB)।
- মাইগ্রেশন: দুইবার চালানো হয়েছে → idempotent (exit=0), টেবিল+৩ ইনডেক্স+FK প্রমাণিত।
- `php -l` → ৪ ফাইলেই "No syntax errors"।
- ডিপ্লয়: `deploy-server.ps1 -SkipUpdates` → ৯ কপি, ০ স্কিপ।
- HTTP: `attendance.php` → 302 login (কম্পাইল ঠিক), `_attendance_query.php` → 403 (.htaccess)।
- CLI স্মোক (লাইভ DB): GET রেন্ডার ৫৮০-ছাত্রের রোস্টার, ০ PHP-সমস্যা, ৫৮০ seg/১৭৪০ রেডিও;
  POST → ২ সারি (P/A) + ক্লাস/ফরিক স্ন্যাপশট + `marked_by` ✓; পুনর্রেন্ডারে ২টি ✓-ব্যাজ
  ও "মুছুন" লেবেল; D-পোস্ট → ১টি মুছে গেছে; টেস্ট-তারিখের সব সারি পরিষ্কার (remaining=0)।
- রিগ্রেশন: `index/students/report/teachers/attendance` — ৫ পেজই ০ PHP-সমস্যায় রেন্ডার।

**টীকা:** `attendance_report.php`-এর nav-এন্ট্রি যোগ হয়নি (৪০৪ এড়াতে) — পর্যায় ৩-এ যোগ হবে।

### পর্যায় ২ সম্পন্নকরণ-নোট (২০২৬-১০-০৭)

**ডেলিভারেবল** (৩টি ফাইল পরিবর্তিত, সব `server/admin/`-এ):

- `attendance.php` — **মোড-সিলেক্টর** (`mode=bulk|single`, ডিফল্ট বাল্ক) · AJAX এন্ডপয়েন্ট
  `mark_one` (সিঙ্গেল-মোড: প্রতি ক্লিকে সঙ্গে সঙ্গে সেভ, ফ্লাইট-লক + ব্যর্থে পুরনো অবস্থা ফেরত) ও
  `prev_marks` (শুধু পাঠার জন্য) · **⏮ "গত দিনের A/L"** কপি-বোতাম (স্কোপ-সচেতন MAX(att_date),
  শুধু UI-তে প্রি-সিলেক্ট, কিছুই লেখা নয়; আজ মার্ক থাকলে ছোঁয় না, হাতে-বাছাই জয়ী) ·
  **কীবোর্ড** `↑↓` সারি · `১/২/৩/০ · p/a/l/d · Space · ⌫` · "মুছুন" লেবেল সবসময় DOM-এ
  (hidden দিয়ে নিয়ন্ত্রণ) · **ডার্টি-কাউন্টার** (সেভ-বোতাম শুধু পরিবর্তন থাকলেই চালু) ·
  `#att-msg` AJAX-ফ্ল্যাশ · `data-mode` + `mode` hidden.
- `_attendance_query.php` — `attendance_filter()`-এ `mode` (allow-list: অজানা মান→বাল্ক),
  `attendance_keep_qs()`-এ `mode`, নতুন **`attendance_prev_date($date,$class,$forik)`**
  (স্কোপ-সচেতন আগের কার্যকর তারিখ; A/L কপির ভিত্তি)।
- `style.css` — `.attfoot .dw` (পরিবর্তন-রং), `.attkb` (কীবোর্ড-হিন্ট), `.seg.pending`
  (AJAX চলাকালীন সেগমেন্ট লক)।

**যাচাইয়ের ফলাফল:**

- `php -l` → ২ ফাইলেই ক্লিন। **JS: ৮৭২৩ বাইট এক্সট্র্যাক্ট → `node --check` exit=0।**
- ডিপ্লয় → ৩ কপি, ০ স্কিপ; HTTP `attendance.php` → 302 login।
- AJAX স্মোক (লাইভ DB): `mark_one P/A` → `{"ok":1,"prev":…,"at":…}` + DB-সারি ✓ ·
  `prev_marks` → `date:2099-01-14`, `marks`-এ **শুধু A, P বাদ** (পাঠ-নিরপেক্ষ প্রমাণ) ✓ ·
  আগের কোনো ডেটা না থাকলে `ok:0` + বাংলা এরর ✓ · **অবৈধ `status=X` → `ok:0` (allow-list)** ✓ ·
  `D` → `{"ok":1,"deleted":1}` + সারি উঠে গেছে ✓ · টেস্ট-সময়ে ২০৯৯-তারিখে **০টি** অতিরিক্ত সারি।
- রেন্ডার: `mode=single` → ০ PHP-সমস্যা + ৮/৮ মার্কার (data-mode, copy, dirty, tabindex,
  attkb, মাস্টার-টগল hidden, ড্রপডাউন selected, "সঙ্গে সঙ্গে সেভ" নোট) ✓ ·
  `mode=bulk` → ০ PHP-সমস্যা, মাস্টার-টগল দৃশ্যমান, বাল্ক-নোট ✓।
- **লাইভ ব্যবহারের প্রমাণ:** ২০২৬-১০-০৭ তারিখে **১৮২ সারি** ব্রাউজার থেকে সেভ
  (২২:৪৩:০৬-এ ১৮১ P বাল্ক-সেভ, ৫০ সেকেন্ড পরে ১টি A) — কেউ লাইভ পেজে ব্যবহার করেছেন;
  টেস্ট-পরিষ্কার শুধু ২০৯৯-তারিখে চলেছে, **এই আসল ডেটা অক্ষত**।

### পর্যায় ৩ সম্পন্নকরণ-নোট (২০২৬-১০-০৭)

**ডেলিভারেবল:**

- **নতুন** `server/admin/attendance_report.php` (~৪০০ লাইন) — ট্যাব-টগল (📊 সামারী |
  ▦ ক্লাস>ফরিক) · ফিল্টার (শুরু–শেষ তারিখ, "চলতি মাস", ক্লাস→ফরিক cascading,
  "শুধু অনুপস্থিত") · **সামারী**: ৪টি ক্লিকযোগ্য KPI + ১৪ দিনের ট্রেন্ড-চার্ট
  (রং: ৯০+/৭৫+/কম) + "এখানে কাজ বাকি" + ক্লাসভিত্তিক টেবিল (দুই প্রোগ্রেস-বার,
  সর্বনিম্ন-% আগে, প্রতি সারিতে ▦ ম্যাট্রিক্স ও ✏️ হাজিরা লিংক) · **ম্যাট্রিক্স**:
  ক্লাস→ফরিক `gcard` গ্রুপ (teachers.php-র ধাঁচে), ছাত্র × তারিখ (P/A/L/–),
  স্টিকি হেডার, `উপস্থিত/মোট` + `%` · **CSV** (BOM, `csv_safe`, স্ট্রিম) · **প্রিন্ট**
  (`@media print`-এ ফিল্টার/টুলবার লুকিয়ে ম্যাট্রিক্স কম্প্যাক্ট)।
- `_attendance_query.php` +৫ ফাংশন: `attendance_report_filter` (≤৩৬৬ দিন ক্ল্যাম্প),
  `attendance_report_keep_qs`, `attendance_scope_sql` (রিফারেন্স-ভিত্তিক স্কোপ),
  `attendance_report_summary`, `attendance_report_trend`, `attendance_report_matrix`।
- `_layout.php` nav-এ **হাজিরা রিপোর্ট** · `style.css` +২৪ লাইন (`.rp-tabs`, `.mxwrap`,
  `table.mx` স্টিকি + P/A/L রং, প্রিন্ট-নিয়ম)।

**যাচাইয়ের ফলাফল (লাইভ DB, আসল ১৮৭ সারি দিয়ে):**

- `php -l` → ৩ ফাইল OK · ডিপ্লয় → ৪+২ কপি, ০ স্কিপ · HTTP → 302/302/403।
- **সামারী**: ০ PHP-সমস্যা, ৮/৮ মার্কার, ট্রেন্ডে ৭ কলাম, "কাজ বাকি" ১টি ক্লাস।
- **ম্যাট্রিক্স**: ১.৪ MB HTML, ০ সমস্যা, ২৫ ক্লাস-গ্রুপ, ১৮৬ P + ১ A সেল।
- **absent**: ১ ছাত্রই (ঠিক) · **clamp**: ৩৬৬-দিন সতর্কতা + `from=2025-10-07` ✓ ·
  **empty**: খালি-স্টেট ✓ · **cls/cls_matrix**: মার্ক-করা ক্লাসে সামারী ও ম্যাট্রিক্স
  দুটোই ডেটা-সহ (gcard=1, P=181, A=1, ৪ ফরিক-পিল) ✓।
- **CSV**: দুটোতেই BOM ✓ · সামারী ৩ লাইন → হেডার + `তাকমিল,1,182,181,1,0,99.5` +
  `"উলূমুল হাদীস ২য় বর্ষ",…` (DB-সাংগতিক, কোটিং সহ) · ম্যাট্রিক্স ৪২৩৯ লাইন,
  হেডারে পূর্ণ `2026-10-07` কলাম ✓।
- **রিগ্রেশন**: `index/students/attendance/attendance_report/teachers` — ৫ পেজই
  ০ PHP-সমস্যা + নেভে **হাজিরা** ও **হাজিরা রিপোর্ট** দুই লিংক উপস্থিত ✓।

**যে বাগ পাওয়া-ও-ফিক্স হলো:** ক্লাস-ফিল্টার সহ রিপোর্টে `Unknown column 'a.class_name'`
fatal — `attendance_scope_sql('a'|'s', …)` অ্যালিয়াস বানালেও ৩ কোয়েরির `FROM`-এ
অ্যালিয়াস ছিল না (trend, matrix-students, আজকের-KPI)। **৩টিই `FROM attendance a` /
`FROM students s` করে ঠিক**, রি-টেস্টে পাস। শেখার মতো: ফিল্টার-ছাড়া টেস্ট বাগ ধরতে পারে না —
**স্কোপ-সহ টেস্ট করতে হয়**।

**লাইভ নোট:** টেস্টের সময়ও ব্যবহারকারী মার্ক করছিলেন — ২২:৪৩-এ ১৮২ → ২৩:২৮-এ **১৮৭ সারি**
(তাকমিল ক্লাস, ফরিক ১–৪ + উলূমুল হাদীস ৫টি)। সব তথ্য রিপোর্টে সঠিক দেখাচ্ছে।

### পর্যায় ৪ সম্পন্নকরণ-নোট (২০২৬-১০-০৮)

**ডেলিভারেবল:**

- `index.php` (ড্যাশবোর্ড) — নতুন **আজকের-হাজিরা কোয়েরি** (`CURDATE()`, মার্ক-সংখ্যা/
  P/A/ক্লাস-সংখ্যা + মোট ক্লাস) · **KPI কার্ড "📅 আজকের হাজিরা"** (৭ম কার্ড, প্রথমেই) —
  বড় সংখ্যা = আজ মার্ক, ব্যাজ: `শুরু হয়নি` (b-wait) / `X/Y ক্লাস` (b-wait) /
  `🎉 সম্পূর্ণ` (b-ok), `✓ P · ✕ A`, ক্লাস-অগ্রগতি বার, লিংক `attendance.php?date=today` ·
  **"এখনই যা দরকার"-এ সবচেয়ে আগে** 📅 সারি (তিন অবস্থা: শুরু হয়নি / X-Y ক্লাস বাকি
  + বার / সম্পূর্ণ হলে সবুজ `allgood` + রিপোর্ট-লিংক) · **দ্রুত কাজে** 📅 হাজিরা ও
  📊 রিপোর্ট লিংক।
- `attendance.php` — ফিল্টারে **📊 রিপোর্ট** ক্রস-লিংক (তারিখ/ক্লাস/ফরিক সহিত যায়)।
- `style.css` — `a.card` hover, `td.att-state` nowrap, প্রিন্টে `.rp-tabs` লুকানো।

**যাচাই:**

- `php -l` → ২ ফাইল OK · ডিপ্লয় → ৩ কপি, ০ স্কিপ · HTTP index → 302।
- ড্যাশবোর্ড রেন্ডার: ০ PHP-সমস্যা, ৭টি KPI, নতুন todo-সারি ও দুই দ্রুত-লিংক উপস্থিত।
- **প্রাকৃতিক মিডনাইট-পরীক্ষা:** রেন্ডারের সময় `2026-10-08 00:06` (মাঝরাত পেরিয়ে),
  সব ১৮৭ সারি ০৭-এ → `CURDATE()` নতুন দিন, তাই KPI ঠিক **"শুরু হয়নি" (b-wait)** দেখাল —
  অবস্থা ০ লাইভ-প্রমাণিত। আংশিক/সম্পূর্ণ অবস্থা একই যুক্তির সাধারণীকরণ (আজকের আসল
  ডেটায় বলপূর্বক লেখা না ঘেঁষে — বাস্তব ব্যবহারকারীর দিন কলুষ না করার জন্য)।
- রিগ্রেশন: `attendance/attendance_report/students/teachers/report` — ৫ পেজই
  ০ PHP-সমস্যা; attendance-এ 📊 রিপোর্ট-লিংক উপস্থিত ✓।

**পুরো প্রকল্পের সারাংশ:** পর্যায় ০ (DB) → ১ (বাল্ক এন্ট্রি) → ২ (সিঙ্গেল/AJAX + কপি +
কীবোর্ড) → ৩ (সামারী + ম্যাট্রিক্স + CSV/প্রিন্ট) → ৪ (ড্যাশবোর্ড + ক্রস-লিংক) —
**সব ✅**; মোট ২টি বাগ (অ্যালিয়াস-মিস ×৩ জায়গা) পাওয়া-ও-ফিক্স হয়েছে, ৩টি টেস্ট-হারনেস
চলেছে ও মুছে ফেলা হয়েছে, টেস্ট-ডেটা শূন্য, আসল লাইভ-ডেটা (১৮৭ সারি) অক্ষত।




---

## ১০. যাচাই-পরিকল্পনা (Validation)

PHP ইউনিট-টেস্ট ফ্রেমওয়ার্ক রিপোতে নেই → লিন্ট + লাইভ স্মোক:

1. **লিন্ট (প্রতিটি নতুন/বদলের ফাইলে):**

   ```
   D:\xampp\php\php.exe -l server/admin/_attendance_query.php
   D:\xampp\php\php.exe -l server/admin/attendance.php
   D:\xampp\php\php.exe -l server/admin/attendance_report.php
   D:\xampp\php\php.exe -l server/admin/index.php
   D:\xampp\php\php.exe -l server/admin/_layout.php
   ```

2. **ডিপ্লয় যাচাই:** `tool/deploy-server.ps1` চালিয়ে root `admin/attendance.php`
   ও `admin/attendance_report.php` আছে কিনা — **নাহলে URL-এ আসবে না**।

3. **লাইভ স্মোক (`http://localhost/dakhila_camera/admin/`):**

   - খালি দিনে বাল্ক মার্ক → সেভ → `flash ok` → রিপোর্টে দেখা যায়।
   - **একই দিনে আবার মার্ক → ডুপ্লিকেট না হয়ে আপডেট** (`COUNT(*)` অপরিবর্তিত)।
   - ক্লাস সিলেক্ট → ফরিক ড্রপডাউন শুধু সেই ক্লাসের ফরিক দেখায়;
     `forik=none` → শুধু ফরিক-খালি ছাত্র; ক্লাস খালি → ফরিক disabled।
   - সিঙ্গেল মোডে ক্লিক → স্ট্যাটাস বদলায়, রিফ্রেশেও থাকে।
   - সামারী: গড় % + ক্লাসভিত্তিক বার + ট্রেন্ড ঠিক; ম্যাট্রিক্সে গ্রুপ-হেডার ক্লাস→ফরিক ক্রমে।
   - CSV → Excel-এ বাংলা ঠিক দেখায়, ফর্মুলা-ইনজেকশন নেই।
   - প্রিন্ট-প্রিভিউতে ফিল্টার/ফুটার লুকানো।
   - CSRF ছাড়া POST → 400; teacher role → 403; লগইন ছাড়া → login redirect।
   - ৩৬৬+ দিনের রিপোর্ট রেঞ্জ → সীমা-মেসেজ।

4. **রিগ্রেশন:** বিদ্যমান `students.php`, `report.php`, `teachers.php`,
   `index.php` আগের মতোই কাজ করছে কিনা (nav বদলার পরও)।

---

## ১১. ধারণা-সীমা ও সিদ্ধান্ত-বিন্দু

1. **শুধু ওয়েব অ্যাডমিন, নাকি অ্যাপেও?** — v1 শুধু ওয়েব প্যানেল;
   মোবাইলে কোনো attendance সিঙ্ক নেই (Phase 5)।
2. **শিক্ষক কি হাজিরা নেবে?** — বর্তমানে `_guard.php` প্যানেল **শুধু admin**-এর জন্য
   সীমাবদ্ধ। শিক্ষক নিতে চাইলে role-gate ঢিলে করতে হবে + আলাদা পারমিশন-সিদ্ধান্ত লাগবে।
3. **দৈনিক নাকি পিরিয়ড?** — স্কিমায় `period` কলাম আছে (ডিফল্ট খালি);
   v1 UI দৈনিক, ভবিষ্যতে UI-তে যোগ করলে স্কিমা-পরিবর্তন লাগবে না।
4. **"ছুটি (L)" কি দরকার?** — ENUM-এ রাখা আছে; UI-তে দেখাবে না চাইলে
   সেগমেন্ট থেকে বাদ দিলেই হবে।
5. **সফট-ডিলিট ছাত্র** — `deleted_at IS NOT NULL` হলে রোস্টারে আসবে না,
   তবে পুরনো attendance-সারি থাকবে (রিপোর্ট ইতিহাস অক্ষত)।
