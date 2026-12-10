# একাডেমিক কোর টেবিল — রিয়ালাইজ ও যাচাইকৃত প্ল্যান

**তারিখ:** ২০২৬-১১-১৮  
**পরিধি:** ছাত্র স্টাটাস (অন/অফ), ডিভিশন → ক্লাস → সেকশন, একাডেমিক সেশন/বর্ষ, সাবজেক্ট, পরীক্ষা — বর্তমান সিস্টেমের সঙ্গে সমন্বয় করে।  
**অবস্থা:** পরিকল্পনা। কোনো টেবিল তৈরি, কোনো ALTER বা কোনো লাইভ ডিপ্লয় **এখনো করা হয়নি**।  
**যাচাইয়ের ভিত্তি:** লোকাল `dakhila_camera` DB-তে শুধু read-only কুয়েরি, `server/schema.sql` ও কোড-গ্রেপ। কোনো লেখা হয়নি।

---

## ০. এক নজরে সুপারিশ

1. **পুরোনো স্ট্রিং-কলাম ভাঙবেন না।** `students.class_name`, `forik_no`, `attendance.class_name`, `class_routines.class_name`, `acc_accounts.class_name` — এগুলো এখন ৫৮টি ফাইলে ৫১২+ বার ব্যবহৃত। নতুন টেবিল **পাশে যোগ হবে**, প্রতিস্থাপন নয়।
2. **নতুন কাঠামো আইডি-ভিত্তিক হবে:** `academic_sessions` → `divisions` → `classes` → `sections`। পুরোনো স্ট্রিং থেকে ব্যাকফিল করে আইডি বসানো হবে; স্ট্রিং snapshot হিসেবে থাকবে।
3. **স্টুডেন্ট অন/অফ = নতুন `status` কলাম, `deleted_at` নয়।** `deleted_at` সিঙ্ক-টুম্বস্টোন (ফোন থেকেও বাদ পড়ে); `status` শুধু অপারেশনাল তালিকা (হাজিরা/চাঁদা/আইডি) থেকে বাদ দেয়, কিন্তু ডেটা ও ইতিহাস থাকে।
4. **প্রমোশন ইতিহাসের জন্য `student_enrollments`।** এখন `bulk_class` সরাসরি `class_name` ওভাররাইট করে — কোন ছাত্র কোন সেশনে কোন ক্লাসে ছিল তার প্রমাণ থাকে না। এটাই সবচেয়ে বড় কাঠামোগত ঘাটতি।
5. **পরীক্ষা ধাপে হবে:** আগে পরীক্ষার মাস্টার (নাম, সেশন, তারিখ, শ্রেণি-বিষয়, পূর্ণমান), পরে নম্বর এন্ট্রি ও ফলাফল। বর্তমান `avg_num_month/1st/2nd/final` (৪২১০/৪২১০/৩৯৯৮/০ ভরা) অক্ষত থাকবে এবং নতুন ফলাফল প্রকাশে সেগুলোতে ব্রিজ-রাইট হবে।
6. **শুরু করুন স্কিমা-হাইজিন দিয়ে।** ক্যানোনিক্যাল `server/schema.sql`-এ লাইভ DB-র ১০টি টেবিলই নেই (announcements, feedbacks, routine-এর ৩টি, student_audit, app_settings, admin_saved_views, daily_stats, call_hides)। নতুন ১০টি টেবিল যোগ করার আগে এটা ঠিক না করলে ভবিষ্যতের ফ্রেশ ইনস্টল/রিস্টোর অসম্পূর্ণ হবে।

---

## ১. এখনকার বাস্তবতা (যা যাচাই করে পাওয়া গেল)

### ১.১ ডেটা-চিত্র (লোকাল লাইভ-কপি)

| কী | সংখ্যা | মন্তব্য |
|---|---:|---|
| ছাত্র | ৪,২৩৮ | `deleted_at` সেট করা ০ |
| ডিস্টিংক্ট `class_name` | ২৪ | + ১টি ফাঁকা (`dakhila=1000`) |
| ডিস্টিংক্ট `forik_no` | ২৭ | `1`–`27`, ASCII অঙ্ক |
| ক্লাস × সেকশন জোড়া | ১২৫ | এর মধ্যে সেকশনসহ ১১৭ |
| ক্লাস যাদের সেকশন নেই | ৮ | আদব, ইফতা, উচ্চতর ক্বিরাআত ও তাজভীদ, উলূমুল হাদীস ১ম/২য় বর্ষ, বোর্ড বিশেষ, বোর্ড- জানুয়ারী, শরহেজামী |
| সেকশনসহ ক্লাস | ১৬ | যেমন নাযেরা ১৫, হিফয সবকী ২৭ |
| ফাঁকা `forik_no`-সহ ছাত্র | ১৭৪ | একক-সেকশন ক্লাসগুলো |
| শিক্ষক | ২০৯ | `(class_name, forik)` কী; ১২টি "ক্লাস" আসলে বিভাগ/স্টাফ-গ্রুপ |
| রুটিন স্লট | ৪০২ | ৬২টি ক্লাস×ফরিক জোড়া, ১০৮টি ডিস্টিংক্ট `subject_name` |
| রুটিন পিরিয়ড | ২২ | `class_routine_time` ২২ + `routine_periods` ২২ |
| হাজিরা সারি | ১৮৭ | `class_name`/`forik_no` snapshot |
| হিসাবের রুম | ২১০ | `acc_accounts` মোট ৪২০ (room ২১০, person ২০৯, treasury ১); ৮৪টি রুমের `class_name` ছাত্র-ক্লাসে নেই (স্টাফ/পুরোনো রুম) |
| `avg_num_month` ভরা | ৪,২১০ | `avg_num_1st` ৪,২১০; `avg_num_2nd` ৩,৯৯৮; `avg_num_final` ০ |
| `exam_year` ভরা | ০ | কার্যত অব্যবহৃত |
| `dakhila_year` | ২০২৬ (৪,২৩৭) | admission year হিসেবে ব্যবহৃত |
| `class_level` | ২–২৫ | ক্রম-নির্দেশক; `class_defs.level`-এর উৎস |

### ১.২ কোড-কাপলিং (কেন স্ট্রিং ভাঙা যাবে না)

| স্তর | `class_name` রেফারেন্স | `forik_no` |
|---|---:|---:|
| `api/` + `admin/` | ৪৩ ফাইল, ৩৮৬ বার | — |
| `lib/` (Flutter) | ১৫ ফাইল, ১২৬ বার | — |
| মোট `forik_no` (সব স্তর) | — | ২৩৫ বার |

সবচেয়ে ঘন কোথায়: `lib/db/database_helper.dart` (৭৫), `admin/_accounts_query.php` (৩৭), `admin/students.php` (২২), `admin/_attendance_query.php` (২০), `admin/index.php` (১৮), `admin/account_entry.php` (১৮), `admin/routine.php` (১৪)।

### ১.৩ সিঙ্ক-আচরণ (নতুন কলামের জন্য নির্ণায়ক)

- `api/pull.php` ছাত্রদের `SELECT *` দেয়, কিন্তু ফোন শুধু `_serverStudentCols`-এর অনুমোদিত কলাম নেয় (`database_helper.dart:2844`)।
- **ফাঁকা/NULL সার্ভার-মান লোকাল মান মুছে ফেলে না** (২৮৯৮–২৯০৪)। তাই `status` খালি পাঠালে "অফ" কোনোদিন ফোনে পৌঁছাবে না — `status` সর্বদা non-empty (`active` ডিফল্ট) হতে হবে।
- `is_edited=1` ছাত্রের ক্ষেত্রে pull শুধু `_serverResultCols` (৪টি avg কলাম) মার্জ করে। **`status` এই তালিকায় না থাকলে অ্যাডমিনের অন/অফ শিক্ষকের এডিট করা ছাত্রদের ফোনে পৌঁছাবে না।**
- `api/push_students.php`-এর `STUDENT_COLUMNS`-এ নতুন ফিল্ড না থাকলে অ্যাপ সার্ভারের মান ওভাররাইট করবে না — স্টাটাসের একক লেখক (single writer) অ্যাডমিনই থাকবে।
- `attendance`/`acc_*`-এর স্কোপ-স্ট্রিং **snapshot**: পরে ক্লাস বদলালেও পুরোনো রিপোর্ট অক্ষত থাকে। নতুন আইডি যোগ করলেও এই নীতি বদলাবে না।

### ১.৪ বর্তমান স্কিমা ও স্কিমা-ড্রিফট

- ক্যানোনিক্যাল ফাইল `server/schema.sql` (৮৫৫ লাইন)। রুটের `schema.sql` পুরোনো ও আলাদা — দুটোই রাখা বিভ্রান্তির উৎস।
- লাইভ/লোকাল DB-তে ৪০টি টেবিল; `server/schema.sql`-এ নেই এমন টেবিল **১০টি**:

```
announcements, feedbacks, class_routines, class_routine_time,
routine_periods, student_audit, app_settings, admin_saved_views,
daily_stats, call_hides
```

- `server/schema.sql`-এ `students`-এর `idx_dash_*` ইনডেক্সও নেই (লাইভে আছে)।
- অতএব: **নতুন টেবিলের আগে ফেজ ০-এ ক্যানোনিক্যাল স্কিমা সম্পূর্ণ করতে হবে**, নইলে নতুন ফ্রেশ ইনস্টল আধা-কার্যকর হবে।
- `class_defs` টেবিল **কেবল ফোনে** (SQLite v29), সার্ভারে নেই। অর্থাৎ ক্লাস-ক্রম এখন সার্ভার থেকে নিয়ন্ত্রণযোগ্য নয়।

### ১.৫ ডেটা-অসঙ্গতি ও ব্যতিক্রম (ব্যাকফিলে হ্যান্ডেল করতে হবে)

| ব্যতিক্রম | সংখ্যা | সিদ্ধান্ত |
|---|---:|---|
| ফাঁকা `class_name` (`dakhila=1000`, মুশফিকুর রহমান) | ১ | `class_id=NULL`; তালিকায় "ক্লাস নেই" ফিল্টার; ইমপোর্টে ধরার নিয়ম |
| ফাঁকা `class_level` | ১ | উপরের একই ছাত্র |
| `teachers.class_name`-এ থাকা বিভাগ/স্টাফ-গ্রুপ | ১২ | এগুলো `classes` নয় — `divisions`-এর সঙ্গে ম্যাপ করার চেষ্টাও করবেন না; স্ট্রিংই থাকুক |
| `acc_accounts` room যাদের `class_name` ছাত্র-ক্লাসে নেই | ৮৪ | পুরোনো/স্টাফ রুম; `section_id=NULL` থাকুক, ডেটা অক্ষত |
| `marhala` সব খালি | ৪,২৩৮ | নতুন মডেলে ব্যবহার না করা; ভবিষ্যতে চাইলে আলাদা ম্যাপিং |
| `exam_year` সব খালি | ৪,২৩৮ | নতুন `exams.session_id`-ই এর বিকল্প; কলাম আপাতত থাকুক |
| রুটিনের `admissionyear=2027` বনাম ছাত্রের `dakhila_year=2026` | — | সেশন সিড করার সময় স্পষ্ট সিদ্ধান্ত দরকার (নিচে §১২) |

---

## ২. নকশার ৮টি অলঙ্ঘনীয় নিয়ম

1. **Additive-only:** কোনো পুরোনো কলাম/টেবিল rename বা drop নয়। নতুন টেবিল ও nullable কলাম।
2. **`dakhila` অপরিবর্তনীয়:** ছাত্রের স্থায়ী পরিচয়; সেশন/ক্লাস বদলালেও `dakhila` একই।
3. **স্ট্রিং = snapshot, আইডি = শ্রেণিবিন্যাস:** লেনদেন/হাজিরা/রুটিনে পুরোনো স্ট্রিং থাকবে; নতুন আইডি শুধু সম্পর্ক ও রিপোর্টিংয়ের জন্য।
4. **অন/অফ ≠ ডিলিট:** `status` বিপরীতমুখী ও রিপোর্টযোগ্য; `deleted_at` কেবল সিঙ্ক-টুম্বস্টোন।
5. **এক লেখক:** মাস্টার ডেটা (সেশন/ডিভিশন/ক্লাস/সেকশন/সাবজেক্ট/পরীক্ষা) কেবল অ্যাডমিন প্যানেল লেখে; অ্যাপ পড়ে।
6. **কোনো hard FK নেই স্টাফ-বিভাগ বা লিগ্যাসি রুমের উপর:** `teachers`/`acc_accounts`-এর স্ট্রিং কলাম অপরিবর্তিত; ম্যাপিং শুধু যেখানে মেলে।
7. **ইমপোর্ট ভাঙবে না:** পুরোনো এক্সেল ফাইল আগের মতোই কাজ করবে; নতুন ক্লাস/সেকশন পেলে ইমপোর্ট-রিপোর্টে দেখাবে, নীরবে টাইপো-ক্লাস বানাবে না।
8. **প্রতিটি ধাপ নিজে নিজে কার্যকর:** ফেজ ১ শেষে অ্যাপের পুরোনো ভার্সনই চলবে; নতুন অ্যাপ বাধ্যতামূলক নয় যতক্ষণ না স্টাটাস UI দরকার।

---

## ৩. প্রস্তাবিত মডেল

```
academic_sessions (২০২৬, is_current)
        │
        ├── student_enrollments ── students (dakhila, status)
        │        │                     │
        │        └── classes ◄─────────┘ (current class_id/section_id)
        │                │
divisions ──────────────┤
        │                └── sections (১, ২, ৩… / ক, খ)
        │
        └── exams ── exam_subjects ── exam_marks
                 │         │
                 │         └── subjects ── class_subjects
                 └── exam_results
```

- **ডিভিশন** = কিতাব/হিফজ/নাযেরা-ক্বিরাআত/বোর্ড/বিশেষ (প্রস্তাবিত সিড, §১২)।
- **ক্লাস** = আদব, মিযান, কাফিয়া… (২৪টি)।
- **সেকশন** = বর্তমান `forik_no` (১–২৭)। যে ৮টি ক্লাসে সেকশন নেই, সেখানে সেকশন-রো তৈরি হবে না; `section_id=NULL`।
- **সেশন** = শিক্ষাবর্ষ; ছাত্রের বর্তমান শ্রেণি `students`-এ, ইতিহাস `student_enrollments`-এ।

---

## ৪. টেবিল-বাই-টেবিল নকশা

### ৪.১ `academic_sessions` — একাডেমিক বর্ষ/সেশন

| কলাম | ধরন | উদ্দেশ্য |
|---|---|---|
| `id` | INT UNSIGNED PK | |
| `name` | VARCHAR(64) UNIQUE | "২০২৬" (সিদ্ধান্ত) |
| `academic_year` | INT | ২০২৬ (রিপোর্ট/ফিল্টার) |
| `starts_on`, `ends_on` | DATE NULL | |
| `is_current` | TINYINT DEFAULT 0 | একটির বেশি ১ নয় — গেটে যাচাই |
| `is_active` | TINYINT DEFAULT 1 | |
| `note` | VARCHAR(255) | |
| `created_at`, `updated_at` | DATETIME | |

কেন এক টেবিল: "একাডেমিক বছর" ও "সেশন" আলাদা টেবিলে ভাগ করলে প্রায় সব কুয়েরিতে জোড়া লাগবে, অথচ বাস্তবে একই সারির দুই গুণ। `academic_year` কলামই বছরের ভিত্তি।

### ৪.২ `divisions` — বিভাগ

`id`, `name` (VARCHAR(150) UNIQUE), `name_en`, `code` (UNIQUE NULL), `sort`, `is_active`, টাইমস্ট্যাম্প।

### ৪.৩ `classes` — ক্লাস

`id`, `division_id` (FK), `name` (VARCHAR(150) UNIQUE), `display_name`, `level` (INT, `class_level` থেকে), `sort`, `is_active`, টাইমস্ট্যাম্প।  
`UNIQUE(name)` ইচ্ছাকৃত: বর্তমান ২৪টি নাম অনন্য, আর `students.class_name` দিয়ে নির্ভুল ম্যাপিংয়ের জন্য এটি দরকার। ভবিষ্যতে দুই বিভাগে একই নাম লাগলে `code`/`display_name` দিয়ে সমাধান, অথবা আলাদা মাইগ্রেশনে uniqueness শিথিল।

### ৪.৪ `sections` — সেকশন/ফরিক

`id`, `class_id` (FK), `name` (VARCHAR(64)), `name_en`, `capacity`, `sort`, `is_active`, টাইমস্ট্যাম্প।  
`UNIQUE(class_id, name)`। বর্তমান `forik_no`-এর হুবহু মান (`'1'`, `'2'`, …, `'27'`) দিয়ে সিড হবে, যাতে ব্যাকফিলে রূপান্তর-ভুল না হয়। UI-তে বাংলা অঙ্কে দেখানো যাবে, DB-তে লিগ্যাসি মান।

### ৪.৫ `subjects` ও `class_subjects` — সাবজেক্ট

`subjects`: `id`, `name` (VARCHAR(150) UNIQUE), `name_en`, `code`, `kind ENUM('kitab','general','activity')`, `sort`, `is_active`।  
`class_subjects`: `id`, `class_id`, `subject_id`, `is_optional`, `full_marks`, `pass_marks`, `sort`, `UNIQUE(class_id, subject_id)`।

⚠️ বর্তমানে রুটিনে ১০৮টি ডিস্টিংক্ট `subject_name`, যার মধ্যে ভ্যারিয়েন্ট আছে (`শরহেবিকায়া`/`শরহেবিক্বায়া`, `বুখারী ১ম`/`বুখারী ১-২`, `মিশকাত ১ম`/`২য়`)। তাই:
- `class_routines.subject_name` **থাকবে** (snapshot), পাশে nullable `subject_id` যোগ হবে (ফেজ ৩)।
- সাবজেক্ট-মাস্টার তৈরির সময় ভ্যারিয়েন্ট একীভূত করার একটি রিভিউ-স্ক্রিন দরকার; অটো-মার্জ ঝুঁকিপূর্ণ।

### ৪.৬ `student_enrollments` — সেশনভিত্তিক শ্রেণি-ইতিহাস

`id`, `dakhila` (FK), `session_id` (FK), `class_id` (FK), `section_id` (FK NULL), `roll_no` (NULL), `status ENUM('enrolled','promoted','repeated','left','graduated','transferred')`, `started_on`, `ended_on`, `note`, টাইমস্ট্যাম্প।  
`UNIQUE(dakhila, session_id)`, `KEY(session_id, class_id, section_id)`।

এটিই প্রমোশনের সঠিক ঠিকানা: বর্তমানে `admin/students.php`-এর `bulk_class` (প্রায় ২৩১–২৪৩) শুধু `UPDATE students SET class_name=…` করে — ইতিহাস হারায়।

### ৪.৭ `exams`, `exam_subjects`, `exam_marks`, `exam_results`

- `exams`: `session_id`, `name`, `type ENUM('monthly','half_yearly_1','half_yearly_2','annual','board','model','other')`, `starts_on`, `ends_on`, `status ENUM('draft','active','marks_entry','published','closed')`, `legacy_avg_column ENUM('avg_num_month','avg_num_1st','avg_num_2nd','avg_num_final') NULL`, `note`, `created_by`। `UNIQUE(session_id, name)`।
- `exam_subjects`: `exam_id`, `class_id`, `subject_id`, `exam_date`, `start_time`, `full_marks`, `pass_marks`, `is_optional`, `sort`। `UNIQUE(exam_id, class_id, subject_id)`।
- `exam_marks`: `exam_subject_id`, `dakhila`, `marks DECIMAL(6,2) NULL`, `is_absent`, `grade`, `note`, `entered_by`, টাইমস্ট্যাম্প। `UNIQUE(exam_subject_id, dakhila)`; `dakhila`-তে FK।
- `exam_results`: `exam_id`, `dakhila`, `class_id`/`section_id` (snapshot), `total_marks`, `average`, `grade`, `position_in_class`, `is_pass`, `published_at`। `UNIQUE(exam_id, dakhila)`।

**ব্রিজ:** `exams.legacy_avg_column` সেট থাকলে publish-এ প্রতিটি ছাত্রের `average` ওই পুরোনো `avg_num_*` কলামে লেখা হবে — ফলে বর্তমান রিপোর্ট/কার্ড/অ্যাপ (v29) কিছুই টের পাবে না। এটাই সবচেয়ে কম-ঝুঁকির Migration Path।

### ৪.৮ `students`-এ যোগ (ALTER, nullable)

```sql
status       ENUM('active','inactive','left','graduated','transferred','suspended')
             NOT NULL DEFAULT 'active',
status_date  DATE NULL,
status_note  VARCHAR(255) NULL,
division_id  INT UNSIGNED NULL,
class_id     INT UNSIGNED NULL,
section_id   INT UNSIGNED NULL
```

`status` non-empty ডিফল্ট হওয়ায় সিঙ্কের "ফাঁকা মান উপেক্ষা" নিয়ম ভাঙবে না। `division_id/class_id/section_id` শুধু "বর্তমান" পয়েন্টার; ইতিহাস `student_enrollments`-এ। এই তিনটি আইডি-কলামে ইনডেক্স থাকবে, কিন্তু `students`-এ hard FK **চাপানো হবে না** — রিস্টোর/ইমপোর্টের ক্রম নমনীয় রাখতে ও ভবিষ্যতে মাস্টার পুনর্গঠন সহজ রাখতে। সম্পর্ক অ্যাপ্লিকেশন-লেভেলে যাচাই হবে।

---

## ৫. বর্তমান মডিউলের সঙ্গে সমন্বয়

| মডিউল | আজ কী ব্যবহার করে | নতুন মডেলে | করণীয় | ঝুঁকি |
|---|---|---|---|---|
| ছাত্র তালিকা/রিপোর্ট | `class_name`, `forik_no`, `class_level` | একই + আইডি | স্টাটাস ফিল্টার; ড্রপডাউন মাস্টার থেকে | কম |
| হাজিরা | `attendance.class_name/forik_no` snapshot | অপরিবর্তিত | রোস্টারে `status='active'`; snapshot থাকবে | মাঝারি |
| হিসাব/চাঁদা | `acc_accounts.class_name/forik_no` | অপরিবর্তিত | ডিউ-রোস্টারে active; পুরোনো বকেয়া অক্ষত | মাঝারি |
| রুটিন | `class_routines.class_name/forik_no`, `subject_name` | + `subject_id`, `section_id` (nullable) | ড্রপডাউন মাস্টার+সাবজেক্ট | কম |
| শিক্ষক | `teachers.class_name/forik` (১২টি বিভাগ/স্টাফ) | অপরিবর্তিত | কোনো FK নয়; বিভাগ-ভ্যালু আলাদা রাখুন | কম |
| আইডি কার্ড/স্টিকার | ক্লাস/ফরিক স্ট্রিং | অপরিবর্তিত | স্টাটাস-ফিল্টার শুধু ডিফল্টে | কম |
| অ্যাপ সিঙ্ক | `_serverStudentCols`, `is_edited` মার্জ | + `status` authoritative | `status`-কে ফলাফল-কলামের মতো মার্জ করুন | মাঝারি |
| এক্সেল ইমপোর্ট | `master_sheet_defs.dart`, `class_defs` | + মাস্টার-ম্যাপিং | অজানা ক্লাস/সেকশন রিপোর্টে দেখান | মাঝারি |
| প্রমোশন | `bulk_class` UPDATE | + enrollment + session | ওভাররাইটের বদলে ইতিহাস লিখুন | বেশি |

---

## ৬. ফেজ-প্ল্যান (নির্ভরতা ও গেটসহ)

### ফেজ ০ — স্কিমা-হাইজিন ও মাইগ্রেশন-ভিত্তি (আকার: S)

- `server/schema.sql`-এ অনুপস্থিত ১০টি টেবিল যোগ করুন (লাইভ `SHOW CREATE TABLE` থেকে হুবহু), `students`-এর `idx_dash_*` সহ।
- রুটের পুরোনো `schema.sql` সম্পর্কে সিদ্ধান্ত: হয় `server/schema.sql`-এর দিকে পুনর্নির্দেশ, নয়তো স্পষ্ট "DEPRECATED" হেডার।
- `tool/deploy/migration-academic-core-20261118.sql` (idempotent) তৈরি — এখনই চালানো নয়।
- `tool/edu-core-check.php` গেট-স্ক্রিপ্ট (read-only, `--live` মোডে env creds)।

**Done when:** খালি DB-তে `server/schema.sql` ইমপোর্ট করলে লাইভের ৪০টি টেবিলই পাওয়া যায়; স্ক্রিপ্ট দুইবার চালালেও কোনো error/পরিবর্তন নেই।

### ফেজ ১ — ছাত্র স্টাটাস অন/অফ (আকার: M)

- `students`-এ `status`/`status_date`/`status_note`।
- অ্যাডমিন: ছাত্র-তালিকায় স্টাটাস ব্যাজ, একক ও বাল্ক পরিবর্তন, কারণ/তারিখ, অডিট (`student_audit`-এ `status` অ্যাকশন)।
- অপারেশনাল কুয়েরি: হাজিরা, ডিউ, আইডি কার্ড, ড্যাশবোর্ড কাউন্ট — `active` ফিল্টার। পুরোনো রিপোর্টে ফিল্টারযোগ্য।
- API: `push_students.php`-এ status **নয়**; `pull.php`-এ status;
- অ্যাপ v30: লোকাল `status` কলাম, তালিকা/প্রোফাইলে ব্যাজ, হাজিরা/ডিউ রোস্টার থেকে বাদ, "সব/সক্রিয়/নিষ্ক্রিয়" ফিল্টার।

**Done when:** অ্যাডমিনে অফ করা ছাত্র পরের sync-এ ফোনে `inactive` হয়, হাজিরা রোস্টারে আসে না, কিন্তু পুরোনো হাজিরা/বকেয়া রিপোর্টে থাকে; `is_edited=1` ছাত্রেও স্টাটাস পৌঁছায়।

### ফেজ ২ — একাডেমিক কাঠামো (সেশন/ডিভিশন/ক্লাস/সেকশন) (আকার: L)

- টেবিল তৈরি + `academic_sessions`-এ চলমান সেশন সিড।
- ব্যাকফিল: ২৪ ক্লাস, ১১৭ সেকশন, ৪,২৩৭ এনরোলমেন্ট (১টি ফাঁকা-ক্লাস ছাত্র বাদে)।
- অ্যাডমিনে "একাডেমিক" বিভাগ: সেশন, ডিভিশন, ক্লাস, সেকশন CRUD (admin-only)।
- ক্লাস/সেকশন ড্রপডাউন নতুন মাস্টার থেকে, কিন্তু `class_name` স্ট্রিং আগের মতোই লেখা হবে।
- `class_defs` (ফোন) → সার্ভার `classes`/`sections` থেকে pull করার পথ।

**Done when:** `classes`=২৪, `sections`=১১৭, `class_id` NULL=১ (শুধু ফাঁকা-ক্লাস), ভুল-ম্যাপ=০; পুরোনো অ্যাপ v29 আগের মতোই চলে।

### ফেজ ৩ — সাবজেক্ট মাস্টার ও রুটিন লিংক (আকার: M)

- ১০৮টি `subject_name` থেকে ডুপ্লিকেট-রিভিউ স্ক্রিন; `subjects` + `class_subjects`।
- `class_routines.subject_id` nullable ব্যাকফিল; `subject_name` snapshot থাকবে।
- অ্যাডমিন রুটিনে সাবজেক্ট-ড্রপডাউন (ফ্রি-টেক্সটও থাকবে)।

**Done when:** সব রুটিন-স্লটের `subject_id` পূরণ (বা সচেতনভাবে NULL-এর তালিকা), পুরোনো স্লটের `subject_name` অপরিবর্তিত।

### ফেজ ৪ — পরীক্ষা (আকার: L, দুই ধাপ)

- **৪ক (মাস্টার):** `exams` + `exam_subjects`; পরীক্ষার তালিকা, সেশন, শ্রেণি-বিষয়, পূর্ণমান/পাসমান, সময়সূচি।
- **৪খ (নম্বর/ফলাফল):** `exam_marks` + `exam_results`; গ্রিড এন্ট্রি, অনুপস্থিত, গ্রেড, মেধাক্রম, publish।
- publish-এ `legacy_avg_column` থাকলে পুরোনো `avg_num_*`-এ গড় লেখা হবে (ব্রিজ)।
- অ্যাপে ফলাফল দেখানো পরের ফেজে; প্রথমে অ্যাডমিন-রিপোর্ট।

**Done when:** একটি টেস্ট পরীক্ষায় ১টি ক্লাসের সব বিষয়ে নম্বর দিয়ে publish করলে `exam_results` মেলে এবং নির্ধারিত `avg_num_*` কলামে গড় বসে; বর্তমান রিপোর্ট/কার্ড অপরিবর্তিত।

### ফেজ ৫ — প্রমোশন ও সেশন-রিপোর্ট (আকার: M)

- `bulk_class`-এর বদলে প্রমোশন উইজার্ড: from-session → to-session, ক্লাস-ম্যাপিং প্রিভিউ, enrollments বন্ধ/নতুন, `status` (পাস/ফেল/গ্র্যাজুয়েট)।
- সেশনভিত্তিক রিপোর্ট: "২০২৬ সেশনে কে কোন ক্লাসে ছিল"।
- অ্যাপে enrollment pull (ঐচ্ছিক)।

**Done when:** প্রমোশনের পরও আগের সেশনের ক্লাস-তালিকা/হাজিরা/ফলাফল অপরিবর্তিত; নতুন সেশনে নতুন এনরোলমেন্ট।

---

## ৭. ব্যাকফিল অ্যালগরিদম

```
ধাপ ১: divisions সিড (৫টি — সিদ্ধান্ত ২০২৬-১১-১৮)
ধাপ ২: classes = SELECT DISTINCT class_name, MIN(class_level)
        → division_id ম্যাপিং টেবিল থেকে
ধাপ ৩: sections = SELECT DISTINCT class_name, forik_no WHERE forik_no<>''
        → ১১৭টি
ধাপ ৪: students.class_id/section_id = (class_name, forik_no) ম্যাপিং
        → ১টি ছাত্র বাদে সব; বাদটি রিপোর্টে
ধাপ ৫: academic_sessions-এ চলমান সেশন = ২০২৬ (সিদ্ধান্ত ২০২৬-১১-১৮)
ধাপ ৬: student_enrollments = প্রতিটি সক্রিয় ছাত্রের জন্য ১টি সারি
        (session=current, class, section, status='enrolled')
ধাপ ৭: teachers/acc_accounts/routine-এর স্ট্রিং অপরিবর্তিত;
        শুধু যেখানে (class,forik) মেলে সেখানে ঐচ্ছিক আইডি (ফেজ ২-এর পরে)
```

ব্যতিক্রম হ্যান্ডলিং:
- ফাঁকা ক্লাসের ১ ছাত্র → `class_id=NULL`, আলাদা তালিকায় দেখান।
- ৮টি সেকশনহীন ক্লাস → `section_id=NULL`; জোর করে "১" বানাবেন না।
- ১২টি শিক্ষক-বিভাগ ও ৮৪টি লিগ্যাসি রুম → কখনো `classes`-এ বানাবেন না।
- `forik_no` NULL বনাম `''` → উভয়ই "সেকশন নেই" হিসেবে এক।

---

## ৮. যাচাই গেট (PASS/FAIL)

সব গেট read-only; লোকালে পূর্ণ, লাইভে `--live` + env creds। প্রস্তাবিত স্ক্রিপ্ট: `tool/edu-core-check.php`।

| গেট | কী মাপে | PASS শর্ত |
|---|---|---|
| G0 | ক্যানোনিক্যাল স্কিমা | খালি DB ইমপোর্টে ৪০ টেবিল; ২য়বার চালালে error নেই |
| G1 | নতুন টেবিল | ১০টি টেবিলের অস্তিত্ব; `academic_sessions`-এ `is_current=1` সর্বোচ্চ ১ |
| G2 | ক্লাস ম্যাপিং | `classes`=২৪; `class_id IS NULL AND class_name<>''`=০ |
| G3 | সেকশন ম্যাপিং | `sections`=১১৭; `section.class_id<>student.class_id`=০ |
| G4 | এনরোলমেন্ট | সক্রিয় ছাত্রের সংখ্যা = current-session enrollment সংখ্যা (৪২৩৮−১ = ৪২৩৭) |
| G5 | স্টাটাস ডিফল্ট | `status<>'active'`=০ (আপাতত); `status` NULL=০ |
| G6 | অ্যাপ সিঙ্ক | pull-এর পর ফোনে ৩ জনের নমুনায় status/class_id মেলে |
| G7 | নন-রিগ্রেশন | `smoke-test.ps1`, attendance/accounts/routine API, পুরোনো অ্যাপ v29 |
| G8 | ইমপোর্ট | পুরোনো মাস্টার-এক্সেল ইমপোর্টে ছাত্রসংখ্যা/ক্লাস/সেকশন অপরিবর্তিত |
| G9 | ব্যাকফিল পুনরাবৃত্তি | মাইগ্রেশন ২বার চালালেও সংখ্যা/ডেটা এক |

প্রমাণ-কুয়েরি (লোকালে চালানো হয়েছে; মাইগ্রেশনের পরে একইগুলোই গেট হবে):

```sql
-- বর্তমান বাস্তবতা
SELECT COUNT(*) FROM students;                                  -- 4238
SELECT COUNT(DISTINCT class_name) FROM students WHERE class_name<>''; -- 24
SELECT COUNT(*) FROM (SELECT DISTINCT class_name, forik_no FROM students
                      WHERE class_name<>'' AND forik_no<>'') x; -- 117
SELECT COUNT(*) FROM students WHERE class_name='' OR class_name IS NULL; -- 1
SELECT COUNT(*) FROM students WHERE forik_no='' OR forik_no IS NULL;     -- 174
```

---

## ৯. অ্যাপ-সাইড (Flutter) পরিবর্তনের সারাংশ

- **DB v30:** `students`-এ `status`, `status_date`, `status_note`, `division_id`, `class_id`, `section_id`; মাস্টার-ক্যাশ টেবিল (ফেজ ২-এ)।
- **মডেল:** `Student.status`, `isActive`; ডিফল্ট `active` (পুরোনো লোকাল রো-এর জন্য)।
- **সিঙ্ক:** `_serverStudentCols`-এ নতুন কলাম; `status`-কে authoritative মার্জ-তালিকায় (ফলাফলের মতো) রাখুন, নইলে `is_edited=1` ছাত্রে অফ পৌঁছাবে না। `push_students.php`-এ status পাঠাবেন না।
- **UI:** তালিকা/প্রোফাইলে ব্যাজ; ফিল্টার (সব/সক্রিয়/নিষ্ক্রিয়); হাজিরা ও ডিউ রোস্টারে inactive বাদ; এক্সপোর্টে শেষে `status` কলাম।
- **স্ক্যান/ক্যামেরা:** inactive ছাত্রের নতুন ডক আটকাবে না, তবে "নিষ্ক্রিয়" সতর্কতা দেখাবে (ডেটা হারানো নয়)।

---

## ১০. ঝুঁকি ও প্রশমন

| ঝুঁকি | সম্ভাবনা | প্রভাব | প্রশমন |
|---|---|---|---|
| স্ট্রিং বনাম আইডি দ্বৈত সত্য | উচ্চ | রিপোর্টে অসঙ্গতি | আইডি কেবল মাস্টার-ম্যাপিং; স্ট্রিং snapshot; প্রতিটি লেখায় দুটোই হালনাগাদ (ট্রিগার নয়, একক ফাংশন) |
| প্রমোশনে ইতিহাস হারানো | নিশ্চিত (আজ) | পুরোনো সেশন-রিপোর্ট অসম্ভব | `student_enrollments`; bulk_class ধীরে বদলানো |
| `is_edited` কনফ্লিক্টে স্টাটাস আটকে যাওয়া | উচ্চ | ভুল তালিকা | status authoritative-তালিকায় |
| টাইপো থেকে ভুয়া ক্লাস/সেকশন | মাঝারি | মাস্টার ডেটা নষ্ট | ইমপোর্টে রিভিউ-ধাপ; auto-create নয় |
| স্টাফ-বিভাগকে ক্লাস বানানো | মাঝারি | FK/ড্রপডাউন ভুল | `teachers`/`acc_accounts` স্ট্রিং অপরিবর্তিত; ১২+৮৪ ব্যতিক্রম তালিকা |
| স্কিমা-ড্রিফট | নিশ্চিত | ফ্রেশ ইনস্টল ভাঙা | ফেজ ০ বাধ্যতামূলক |
| লাইভে ALTER ব্যর্থ/ধীর | নিম্ন | ডাউনটাইম | আগে লোকালে ২বার রান; ব্যাকআপ; `information_schema` গার্ড; nullable-only |
| অ্যাপ পুরোনো ভার্সন | মাঝারি | নতুন UI দেখে না | additive sync; v29 অপরিবর্তিত চলে |
| ৪২১০ জনের ফলাফল হারানো | নিম্ন | বড় | `avg_num_*` অপরিবর্তিত; ব্রিজ-রাইট; কোনো UPDATE আগে ব্যাকআপ |

---

## ১১. কী বদলাবে না (নিশ্চয়তা)

- `class_name`, `forik_no`, `class_level`, `marhala`, `avg_num_*` — কোনো rename/drop নয়।
- হাজিরা/হিসাব/রুটিনের পুরোনো সারির স্কোপ-স্ট্রিং — অপরিবর্তিত।
- পুরোনো অ্যাপ (v29) এবং পুরোনো এক্সেল — আগের মতোই কাজ করবে।
- `deleted_at`-এর অর্থ — শুধু সিঙ্ক-টুম্বস্টোন; নতুন স্টাটাস এর সঙ্গে মিশবে না।
- কোনো লাইভ ডেটা মোছা হবে না।

---

## ১২. সিদ্ধান্ত-লগ

### নিশ্চিত (২০২৬-১১-১৮)

1. **ডিভিশন-সিড — অনুমোদিত:** ৫টি বিভাগই থাকবে।
   - কিতাব বিভাগ → আদব, ইফতা, ইয়াযদাহুম, উলূমুল হাদীস ১ম/২য় বর্ষ, কাফিয়া, জালালাইন, তাইসীর, তাকমিল, নাহবেমীর, মিযান, মিশকাত, শরহেজামী, শরহেবেকায়া, হিদায়াতুন্নাহু
   - হিফজ বিভাগ → হিফয খতমী, হিফয সবকী
   - নাযেরা ও ক্বিরাআত বিভাগ → নাযেরা, উচ্চতর ক্বিরাআত ও তাজভীদ
   - বোর্ড বিভাগ → বোর্ড, বোর্ড বিশেষ, বোর্ড- জানুয়ারী, বোর্ড- প্রথম
   - বিশেষ জামাত → বিশেষ জামাত
2. **চলমান সেশন — ২০২৬:** `academic_sessions.name='২০২৬'`, `academic_year=2026`, `starts_on='2026-01-01'`, `ends_on='2026-12-31'`, `is_current=1`। রুটিনের `admissionyear=2027` আলাদা বিষয়, সেশন হিসেবে ধরা হবে না।
3. **পরীক্ষা — শুধু মাস্টার:** এখন `exams` + `exam_subjects` (নাম, সেশন, তারিখ, শ্রেণি-বিষয়, পূর্ণমান/পাসমান)। `exam_marks`/`exam_results` (নম্বর এন্ট্রি ও ফলাফল) পরের রিলিজে।

### এখনো বাকি

4. **স্টাটাস-মান:** শুধু `active/inactive` দুইটি, নাকি `left/graduated/transferred/suspended`-সহ ৬টি? সুপারিশ: ৬টি (UI-তে অন/অফ হিসেবে সরল দেখানো)। মাইগ্রেশনে ৬টি রাখা হয়েছে; UI-তে দুইটি দেখানো যাবে।
5. **প্রমোশন ইতিহাস:** enrollment ব্যাকফিল এখনই হচ্ছে; প্রমোশন উইজার্ড ফেজ ২-এ, নাকি পরে? সুপারিশ: মাস্টার ডেটা ও স্টাটাস স্থির হওয়ার পরে ফেজ ৫-এ।

---

## ১৩. পরের ধাপ

নিচের দুটি ফাইল তৈরি হয়েছে:

1. `tool/deploy/migration-academic-core-20261118.sql` — idempotent DDL + ব্যাকফিল (সেশন ২০২৬, ৫ বিভাগ, ২৪ ক্লাস, ১১৭ সেকশন, ৯ টেবিল, ৬ কলাম, এনরোলমেন্ট; পরীক্ষার মাস্টার; নম্বর/ফলাফল নেই)।
2. `tool/edu-core-check.php` — G0–G9 গেট; লোকাল পূর্ণ, লাইভ read-only ও creds env থেকে।

**অবস্থা (২০২৬-১১-১৮):**

- লোকাল `dakhila_camera`: মাইগ্রেশন চালানো হয়েছে; গেট `PASS 15 / FAIL 0 / WARN 5 / SKIP 1`, exit 0 (পূর্বে ব্যাকআপ: `tool/deploy/_backups/local-dakhila_camera-pre-academic-20261118.sql`)। **২য়বার** চালানোর পরও ফল হুবহু এক — G9 সন্তুষ্ট। WARN ৫টি জানা ব্যতিক্রম (G0b schema-drift, G8a ১, G8b ১২, G8c ৮৪, G8d ৮)।
- লাইভ (cPanel): ব্যবহারকারী Import করেছেন — ৫৩ queries সফল। লাইভে SSH নেই, তাই যাচাই phpMyAdmin-এর read-only SELECT দিয়ে।

চালানোর ক্রম (নতুন পরিবেশে):

1. phpMyAdmin → Export → পূর্ণ DB ব্যাকআপ।
2. `migration-academic-core-20261118.sql` Import।
3. `php tool/edu-core-check.php` — G1–G8 PASS হতে হবে; G0b WARN থাকবে যতক্ষণ না `server/schema.sql` ক্যানোনিক্যাল হয়।
4. মাইগ্রেশনটি **২য়বার** Import করে আবার গেট চালান (G9) — সংখ্যা/ফলাফল অপরিবর্তিত থাকতে হবে।
5. লাইভ যাচাই: phpMyAdmin → SQL-এ read-only UNION কোয়েরি (৯ টেবিল, ৫ ডিভিশন, ২৪ ক্লাস, ১১৭ সেকশন, ১ সেশন, ৪২৩৭ এনরোলমেন্ট, `class_id` NULL ১, ডুপ্লিকেট ০); হোস্টে CLI থাকলে `EDU_DB_*` env দিয়ে `php tool/edu-core-check.php --live`।

তারপর ফেজ ১-এর অ্যাডমিন UI (স্ট্যাটাস) শুরু হবে।

---

## ১৩ক. ফেজ ১ — ছাত্র অন/অফ স্ট্যাটাস + অ্যাপ-সিঙ্ক (বাস্তবায়িত ২০২৬-১১-১৮)

**নীতি:** `deleted_at` = সিঙ্ক-টুম্বস্টোন (ফোন থেকে বাদ), `status` = অফিসিয়াল অন/অফ (ইতিহাস থাকে)। অ্যাপ-আপলোড (`push_students.php`) status **কখনো লেখে না**; admin-ই একমাত্র কর্তা।

**সার্ভার (আপলোড করতে হবে):**

| ফাইল | পরিবর্তন |
|---|---|
| `admin/students.php` | সারি-ভিত্তিক **অন/অফ** বাটন (`act=status_set`, allow-list, CSRF, অডিট `audit_add`), স্ট্যাটাস-ব্যাজ (নিষ্ক্রিয়/চলে গেছে/তাকমিল…), ফিল্টার `status=`, চিপ «⏸️ নিষ্ক্রিয় (অফ)», CSV-এ «স্ট্যাটাস» কলাম। update-এ `status_date=CURDATE()`, `updated_at=NOW()` → pull-delta ছড়ায় |
| `tool/status-sync-check.php` | নতুন read-only গেট (P1–P6 ডেটা, S1–S5 সোর্স-যাচাই), exit 0/1/2 |

**API:** কোনো পরিবর্তন লাগেনি — `pull.php` ইতিমধ্যে `SELECT *` (status যায়), `push_students.php`-এর `STUDENT_COLUMNS`-এ status নেই।

**অ্যাপ (বিল্ড করতে হবে):**

| ফাইল | পরিবর্তন |
|---|---|
| `lib/db/database_helper.dart` | `schemaVersion 30`; ফ্রেশ-ইনস্টলে `status/status_date/status_note`; `_upgradeToV30` (কেবল `_addColumnIfMissing`); `_serverStudentCols` + `_serverResultCols`-এ status\* (edited রেকর্ডেও সার্ভার-কর্তৃত্ব); `_mapToStudent`-এ status |
| `lib/models/student.dart` | `status` (ডিফল্ট active), `isActive`, `statusLabel`; **`toMap`-এ নেই** (এডিট/ইমপোর্ট status মুছবে না), `copyWith` ধরে রাখে |
| `lib/screens/list_screen.dart` | তালিকায় নিষ্ক্রিয়-ব্যাজ |
| `test/status_sync_test.dart` | ৩টি রক্ষক-টেস্ট: pull বসানো / খালি মান রক্ষা / is_edited-এও status বদলায় কিন্তু নাম অটুট |
| `test/upgrade_photo_safety_test.dart` | v30 কলাম-যাচাই + সংস্করণ ৩০ |

**যাচাই (লোকালে চালানো হয়েছে):**

```
php tool/status-sync-check.php        → PASS 10 / FAIL 0 / WARN 0 / SKIP 0 (exit 0)
flutter test test/status_sync_test.dart test/upgrade_photo_safety_test.dart → All passed
flutter analyze --no-pub              → No issues found
```

লাইভে গেট: `STA_DB_*` env দিয়ে `php tool/status-sync-check.php --live` (read-only)।

**চালানোর নিয়ম:** `admin/students.php` লাইভে আপলোড → লাইভে একজন ছাত্রকে অফ করুন → অ্যাপে সিঙ্ক (build 102+) → তালিকায় «নিষ্ক্রিয়» ব্যাজ ও সার্ভারে `student_audit`-এ `action='status'` সারি দেখা যাবে।

---

## ১৩খ. ফেজ ১ (সম্পূর্ণ) — নিষ্ক্রিয় বাদ ও অ্যাপ-ফিল্টার (২০২৬-১১-১৮)

ফেজ ১-এর বাকি কাজ: নিষ্ক্রিয় ছাত্র **অপারেশনাল রোস্টার** থেকে বাদ, কিন্তু
**ঐতিহাসিক ডেটা/রিপোর্ট অক্ষত**।

| ফাইল | পরিবর্তন |
|---|---|
| `admin/_attendance_query.php` | হাজিরা-রোস্টারে `status='active'` — শুধু মার্কিং-তালিকা; ক্লাস/ফরিক-ড্রপডাউনের গণনা ও পুরোনো হাজিরা/রিপোর্ট অপরিবর্তিত (রিপোর্ট-ড্রপডাউনে নিষ্ক্রিয়দের ইতিহাসও দেখা যায়) |
| `admin/_accounts_query.php` | `acc_campaign_due`: যে নিষ্ক্রিয় ছাত্রের এই চাঁদায় **ব্যতিক্রম-হার বা আদায় নেই** কেবল সে-ই বাদ; টাকা-জড়িত সারি কখনো লুকায় না (রিপোর্টের প্রত্যাশিত/আদায় অটুট) |
| `lib/providers/student_provider.dart` | `selectedStatus` (`''`/`active`/`inactive`) — ইন-মেমোরি ফিল্টার, সার্চ-ফলাফলেও প্রযোজ্য; `students`/`total`/`captured` ফিল্টার মানে |
| `lib/screens/list_screen.dart` | «সব / সক্রিয় / নিষ্ক্রিয়» ChoiceChip সারি |
| `lib/screens/attendance_screen.dart` | হাজিরা-রোস্টারে `s.isActive` |
| `lib/screens/accounts_screen.dart` | নতুন এন্ট্রি-পিকারে inactive বাদ |
| `lib/providers/accounts_provider.dart` | `dueFor`: নিষ্ক্রিয় + টাকা-জড়িত নয় — তবেই বাদ (admin-এর হুবহু নিয়ম) |
| `tool/status-sync-check.php` | নতুন S6–S10 (রোস্টার/ফিল্টার সোর্স-যাচাই) |
| `test/status_sync_test.dart` | প্রোভাইডার-ফিল্টার টেস্ট (সব/সক্রিয়/নিষ্ক্রিয় + মাস্টার-তালিকা অপরিবর্তিত) |

**যাচাই (লোকালে):** `php tool/status-sync-check.php` → **PASS 15 / FAIL 0**;
`flutter test` → **704 passed**; `flutter analyze` → clean। লোকাল DB-তে
active-only কুয়েরি চালিয়ে দেখা গেছে: ২৪ ক্লাস, ৪২৩৭ ছাত্র (ক্লাস-শূন্য ১ জন
বাদ), active মোট ৪২৩৮।

**নীতি:** এই ফিল্টার কেবল *নতুন কাজের তালিকা* (মার্কিং/আদায়) থেকে বাদ দেয়।
পুরোনো হাজিরা-ম্যাট্রিক্স, রিপোর্ট, বকেয়া-এন্ট্রি ও আইডি-কার্ড আগের মতোই
সব ছাত্র দেখায় — কোনো ডেটা লুকায় না বা মোছে না।

**টাকা-সুরক্ষা নিয়ম (ডিউ):** নিষ্ক্রিয় ছাত্রকে ডিউ-তালিকা থেকে বাদ দেওয়া হয়
কেবল যখন এই চাঁদায় তার কোনো ব্যতিক্রম-হার বা আদায় নেই। কেউ নিষ্ক্রিয় হওয়ার
আগে টাকা দিয়ে থাকলে (বা তার নির্দিষ্ট হার নির্ধারিত থাকলে) সারিটি তালিকায়ই
থাকে — রিপোর্টের প্রত্যাশিত/আদায়/বাকি যোগফল অপরিবর্তিত। অ্যাডমিন-রিপোর্ট
(`account_report.php`) ও অ্যাপের চাঁদা — দুটোতেই একই নিয়ম।

---

## ১৩গ. ফেজ ০ — ক্যানোনিক্যাল `server/schema.sql` (২০২৬-১১-১৮)

**কী হলো:** `server/schema.sql` এখন লাইভ DB-র পূর্ণ প্রতিচ্ছবি — **৪৯ টেবিল**।

| যোগ | বিস্তার |
|---|---|
| লাইভ-বেসলাইন ১০ | `announcements`, `feedbacks`, `class_routines`, `class_routine_time`, `routine_periods`, `student_audit`, `app_settings`, `admin_saved_views`, `daily_stats`, `call_hides` — `SHOW CREATE TABLE` থেকে হুবহু |
| একাডেমিক কোর ৯ | `academic_sessions`, `divisions`, `classes`, `sections`, `subjects`, `class_subjects`, `exams`, `exam_subjects`, `student_enrollments` (মাইগ্রেশনের হুবহু DDL) |
| `students` | `status/status_date/status_note`, `division_id/class_id/section_id`, `idx_students_status`, `idx_students_class_id`, এবং লাইভের `idx_dash_class`/`idx_dash_captured`/`idx_dash_level` |
| প্যারিটি-ফিক্স | `users.is_suspended`, `conversations.is_announcement_only`, `acc_entries.paid_to`/`approved_by` (চারটিই কোড ব্যবহার করে; পুরোনো DB-র জন্য `information_schema`-গার্ডেড `ALTER`) + `documents.idx_dash_docs`। লাইভের `users.password_plain` **ইচ্ছাকৃতভাবে বাদ** (বাতিলের তালিকায়) |
| সিড | সেশন «২০২৬» + ৫ বিভাগ — `ON DUPLICATE KEY UPDATE name = VALUES(name)` (বদলানো মান চাপা দেয় না) |
| রুট `schema.sql` | «DEPRECATED» হেডার — ক্যানোনিক্যাল = `server/schema.sql` |

**গেট আপডেট (`tool/edu-core-check.php`):**

- `G0c` (নতুন): লাইভ DB-র **প্রতিটি** টেবিল schema.sql-এ আছে
- `G0d` (নতুন): schema.sql-এর `students`-এ নতুন ৬ কলাম + ৫ ইনডেক্স
- `G0e` (নতুন): ফেজ ০/১-এর ১৯ টেবিলের **কলাম-তালিকা** লাইভ DB-র সঙ্গে হুবহু

**ফল (লোকাল):**

```
php tool/edu-core-check.php
G0   PASS   বেসলাইন ১০ টেবিল
G0b  PASS   schema.sql ক্যানোনিক্যাল (সব টেবিল আছে)
G0c  PASS   ৪৯টি টেবিলই schema.sql-এ আছে
G0d  PASS   students-এর ৬ কলাম + ৫ ইনডেক্স
G0e  PASS   ১৯টি টেবিলের কলাম-প্যারিটি
...
PASS 19  FAIL 0  WARN 4  SKIP 1   (WARN = G8a–d প্রত্যাশিত ব্যতিক্রম)
```

**ফ্রেশ-ইনস্টল যাচাই (২০২৬-১১-১৮, সম্পন্ন):** স্ক্র্যাচ DB
`dakhila_schema_gate_20261118`-এ `server/schema.sql`-এর নাম-বদলানো কপি **দুইবার**
Import — দুইবারই `exit 0`, stderr খালি, তৃতীয়-বার-প্রেক্ষিতে শুধু idempotency-Note
(1007/1050), একটিও error নয়। ফল: **৪৯ টেবিল** (লাইভ ও দুই রানের তালিকা হুবহু এক),
সেশন ১/বিভাগ ৫/`is_current=1` — দুইবার চালানোর পরও ডুপ্লিকেট ০, `students` ৩৮ কলাম +
৯ ইনডেক্স। ফ্রেশ DB-তে `classes=0`/`enrollments=0` প্রত্যাশিত (ব্যাকফিল ছাত্র-ডেটার
উপর নির্ভরশীল; লোকাল মিররে ২৪/১১৭/৪২৩৭)। কলাম-সেট তুলনা: schema-only ০, live-only
শুধু `users.password_plain` (ইচ্ছাকৃত বাদ)। ইনডেক্স: schema-only ০; live-এর
`documents.idx_dash_dakhila` ও `sync_log.idx_dash_sync` বাদ — দুটিই বিদ্যমান
`uq_doc`/`idx_sync_time`-এর হুবহু ডুপ্লিকেট। লাইভ-মিরর `dakhila_camera` অপরিবর্তিত।



---

## পরিশিষ্ট A — প্রস্তাবিত DDL (রিভিউয়ের জন্য; চূড়ান্ত মাইগ্রেশন ফাইলে `information_schema` গার্ড থাকবে)

```sql
SET NAMES utf8mb4;

CREATE TABLE IF NOT EXISTS academic_sessions (
  id            INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  name          VARCHAR(64)  NOT NULL,
  academic_year INT          NOT NULL,
  starts_on     DATE         NULL,
  ends_on       DATE         NULL,
  is_current    TINYINT      NOT NULL DEFAULT 0,
  is_active     TINYINT      NOT NULL DEFAULT 1,
  note          VARCHAR(255) NULL,
  created_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
                ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_session_name (name),
  KEY idx_session_current (is_current, is_active)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS divisions (
  id         INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  name       VARCHAR(150) NOT NULL,
  name_en    VARCHAR(150) NULL,
  code       VARCHAR(32)  NULL,
  sort       INT          NOT NULL DEFAULT 0,
  is_active  TINYINT      NOT NULL DEFAULT 1,
  created_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
             ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_div_name (name),
  UNIQUE KEY uq_div_code (code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS classes (
  id           INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  division_id  INT UNSIGNED NOT NULL,
  name         VARCHAR(150) NOT NULL,
  display_name VARCHAR(150) NULL,
  level        INT          NULL,
  sort         INT          NOT NULL DEFAULT 0,
  is_active    TINYINT      NOT NULL DEFAULT 1,
  created_at   DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at   DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
               ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_class_name (name),
  KEY idx_class_div (division_id, sort),
  KEY idx_class_level (level),
  CONSTRAINT fk_class_div FOREIGN KEY (division_id) REFERENCES divisions(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS sections (
  id         INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  class_id   INT UNSIGNED NOT NULL,
  name       VARCHAR(64)  NOT NULL,
  name_en    VARCHAR(64)  NULL,
  capacity   INT          NULL,
  sort       INT          NOT NULL DEFAULT 0,
  is_active  TINYINT      NOT NULL DEFAULT 1,
  created_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
             ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_section (class_id, name),
  KEY idx_section_class (class_id, sort),
  CONSTRAINT fk_section_class FOREIGN KEY (class_id) REFERENCES classes(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS subjects (
  id         INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  name       VARCHAR(150) NOT NULL,
  name_en    VARCHAR(150) NULL,
  code       VARCHAR(32)  NULL,
  kind       ENUM('kitab','general','activity') NOT NULL DEFAULT 'kitab',
  sort       INT          NOT NULL DEFAULT 0,
  is_active  TINYINT      NOT NULL DEFAULT 1,
  created_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
             ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_subject_name (name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS class_subjects (
  id          INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  class_id    INT UNSIGNED NOT NULL,
  subject_id  INT UNSIGNED NOT NULL,
  is_optional TINYINT      NOT NULL DEFAULT 0,
  full_marks  DECIMAL(6,2) NULL,
  pass_marks  DECIMAL(6,2) NULL,
  sort        INT          NOT NULL DEFAULT 0,
  created_at  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
              ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_class_subject (class_id, subject_id),
  CONSTRAINT fk_cs_class   FOREIGN KEY (class_id)   REFERENCES classes(id),
  CONSTRAINT fk_cs_subject FOREIGN KEY (subject_id) REFERENCES subjects(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS exams (
  id                INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  session_id        INT UNSIGNED NOT NULL,
  name              VARCHAR(190) NOT NULL,
  type              ENUM('monthly','half_yearly_1','half_yearly_2','annual','board','model','other')
                    NOT NULL DEFAULT 'other',
  starts_on         DATE NULL,
  ends_on           DATE NULL,
  status            ENUM('draft','active','marks_entry','published','closed')
                    NOT NULL DEFAULT 'draft',
  legacy_avg_column ENUM('avg_num_month','avg_num_1st','avg_num_2nd','avg_num_final') NULL,
  note              VARCHAR(255) NULL,
  created_by        CHAR(36) NULL,
  created_at        DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at        DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
                    ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_exam (session_id, name),
  KEY idx_exam_status (status, starts_on),
  CONSTRAINT fk_exam_session FOREIGN KEY (session_id) REFERENCES academic_sessions(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS exam_subjects (
  id          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  exam_id     INT UNSIGNED NOT NULL,
  class_id    INT UNSIGNED NOT NULL,
  subject_id  INT UNSIGNED NOT NULL,
  exam_date   DATE NULL,
  start_time  VARCHAR(10) NULL,
  full_marks  DECIMAL(6,2) NOT NULL DEFAULT 100,
  pass_marks  DECIMAL(6,2) NOT NULL DEFAULT 33,
  is_optional TINYINT NOT NULL DEFAULT 0,
  sort        INT NOT NULL DEFAULT 0,
  UNIQUE KEY uq_exam_class_subject (exam_id, class_id, subject_id),
  KEY idx_es_class (class_id, exam_id),
  CONSTRAINT fk_es_exam    FOREIGN KEY (exam_id)    REFERENCES exams(id) ON DELETE CASCADE,
  CONSTRAINT fk_es_class   FOREIGN KEY (class_id)   REFERENCES classes(id),
  CONSTRAINT fk_es_subject FOREIGN KEY (subject_id) REFERENCES subjects(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS exam_marks (
  id              BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  exam_subject_id BIGINT UNSIGNED NOT NULL,
  dakhila         VARCHAR(64) NOT NULL,
  marks           DECIMAL(6,2) NULL,
  is_absent       TINYINT NOT NULL DEFAULT 0,
  grade           VARCHAR(8) NULL,
  note            VARCHAR(190) NULL,
  entered_by      CHAR(36) NULL,
  entered_at      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
                  ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_mark (exam_subject_id, dakhila),
  KEY idx_mark_student (dakhila),
  CONSTRAINT fk_mark_es FOREIGN KEY (exam_subject_id)
    REFERENCES exam_subjects(id) ON DELETE CASCADE,
  CONSTRAINT fk_mark_student FOREIGN KEY (dakhila)
    REFERENCES students(dakhila) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS exam_results (
  id                BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  exam_id           INT UNSIGNED NOT NULL,
  dakhila           VARCHAR(64) NOT NULL,
  class_id          INT UNSIGNED NULL,
  section_id        INT UNSIGNED NULL,
  total_marks       DECIMAL(8,2) NULL,
  average           DECIMAL(8,2) NULL,
  grade             VARCHAR(8) NULL,
  position_in_class INT NULL,
  is_pass           TINYINT NULL,
  published_at      DATETIME NULL,
  UNIQUE KEY uq_result (exam_id, dakhila),
  KEY idx_result_class (exam_id, class_id, position_in_class),
  CONSTRAINT fk_res_exam FOREIGN KEY (exam_id) REFERENCES exams(id) ON DELETE CASCADE,
  CONSTRAINT fk_res_student FOREIGN KEY (dakhila) REFERENCES students(dakhila) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS student_enrollments (
  id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  dakhila    VARCHAR(64) NOT NULL,
  session_id INT UNSIGNED NOT NULL,
  class_id   INT UNSIGNED NOT NULL,
  section_id INT UNSIGNED NULL,
  roll_no    VARCHAR(32) NULL,
  status     ENUM('enrolled','promoted','repeated','left','graduated','transferred')
             NOT NULL DEFAULT 'enrolled',
  started_on DATE NULL,
  ended_on   DATE NULL,
  note       VARCHAR(255) NULL,
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
             ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_enroll (dakhila, session_id),
  KEY idx_enroll_class (session_id, class_id, section_id),
  CONSTRAINT fk_enroll_student FOREIGN KEY (dakhila) REFERENCES students(dakhila) ON DELETE CASCADE,
  CONSTRAINT fk_enroll_session FOREIGN KEY (session_id) REFERENCES academic_sessions(id),
  CONSTRAINT fk_enroll_class   FOREIGN KEY (class_id)   REFERENCES classes(id),
  CONSTRAINT fk_enroll_section FOREIGN KEY (section_id) REFERENCES sections(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- students-এ যোগ (প্রতিটি ALTER information_schema গার্ডে থাকবে)
ALTER TABLE students
  ADD COLUMN status ENUM('active','inactive','left','graduated','transferred','suspended')
      NOT NULL DEFAULT 'active' AFTER deleted_at,
  ADD COLUMN status_date DATE NULL AFTER status,
  ADD COLUMN status_note VARCHAR(255) NULL AFTER status_date,
  ADD COLUMN division_id INT UNSIGNED NULL AFTER status_note,
  ADD COLUMN class_id    INT UNSIGNED NULL AFTER division_id,
  ADD COLUMN section_id  INT UNSIGNED NULL AFTER class_id,
  ADD KEY idx_students_status (status),
  ADD KEY idx_students_class_id (class_id, section_id);
```

---

## পরিশিষ্ট B — সেশন-ব্যাকফিলের SQL স্কেচ (উদাহরণ, চূড়ান্ত নয়)

```sql
-- চলমান সেশন (সিদ্ধান্ত ২০২৬-১১-১৮)
INSERT INTO academic_sessions (name, academic_year, starts_on, ends_on, is_current)
VALUES ('২০২৬', 2026, '2026-01-01', '2026-12-31', 1)
ON DUPLICATE KEY UPDATE is_current = VALUES(is_current);

-- ক্লাস (division_id ম্যানুয়াল ম্যাপিং টেবিল থেকে)
INSERT INTO classes (division_id, name, level, sort)
SELECT m.division_id, s.class_name,
       MIN(CAST(NULLIF(s.class_level,'') AS UNSIGNED)),
       MIN(CAST(NULLIF(s.class_level,'') AS UNSIGNED))
FROM students s
JOIN tmp_division_map m ON m.class_name = s.class_name
WHERE s.class_name <> ''
GROUP BY m.division_id, s.class_name;

-- সেকশন
INSERT INTO sections (class_id, name, sort)
SELECT c.id, s.forik_no, CAST(s.forik_no AS UNSIGNED)
FROM (SELECT DISTINCT class_name, forik_no FROM students
      WHERE class_name <> '' AND forik_no <> '') s
JOIN classes c ON c.name = s.class_name;

-- ছাত্রের বর্তমান পয়েন্টার
UPDATE students s
JOIN classes c  ON c.name = s.class_name
LEFT JOIN sections sec ON sec.class_id = c.id AND sec.name = s.forik_no
SET s.class_id = c.id,
    s.division_id = c.division_id,
    s.section_id = sec.id
WHERE s.class_name <> '';

-- চলমান সেশনের এনরোলমেন্ট
INSERT INTO student_enrollments (dakhila, session_id, class_id, section_id, status)
SELECT s.dakhila, (SELECT id FROM academic_sessions WHERE is_current = 1 LIMIT 1),
       s.class_id, s.section_id, 'enrolled'
FROM students s
WHERE s.class_id IS NOT NULL
ON DUPLICATE KEY UPDATE class_id = VALUES(class_id),
                        section_id = VALUES(section_id);
```

`tmp_division_map` হবে অস্থায়ী/ওয়ার্ক-টেবিল; লাইভে স্থায়ী টেবিল হিসেবে রাখবেন না।

---

## পরিশিষ্ট C — যাচাইয়ের সময় ব্যবহৃত প্রমাণ (পুনরুৎপাদনযোগ্য)

```sql
-- কাঠামো
SELECT COUNT(*) FROM information_schema.TABLES
 WHERE TABLE_SCHEMA = DATABASE();                       -- 39

-- ক্লাস/সেকশন
SELECT COUNT(DISTINCT class_name) FROM students WHERE class_name<>'';       -- 24
SELECT COUNT(*) FROM (SELECT DISTINCT class_name, forik_no FROM students
                      WHERE class_name<>'' AND forik_no<>'') x;             -- 117
SELECT COUNT(*) FROM (SELECT class_name FROM students WHERE class_name<>''
                      GROUP BY class_name
                      HAVING COALESCE(SUM(forik_no<>''),0)=0) x;            -- 8

-- ব্যতিক্রম
SELECT COUNT(*) FROM students WHERE class_name IS NULL OR class_name='';    -- 1
SELECT COUNT(*) FROM students WHERE forik_no IS NULL OR forik_no='';        -- 174
SELECT COUNT(DISTINCT class_name) FROM teachers t
 WHERE NOT EXISTS (SELECT 1 FROM students s
                   WHERE s.class_name=t.class_name AND s.class_name<>'');   -- 12
SELECT COUNT(*) FROM acc_accounts a WHERE a.kind='room' AND a.class_name IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM students s WHERE s.class_name=a.class_name);-- 84

-- ফলাফল-ব্যবহার
SELECT COUNT(*) FROM students WHERE avg_num_month<>'';     -- 4210
SELECT COUNT(*) FROM students WHERE avg_num_1st<>'';       -- 4210
SELECT COUNT(*) FROM students WHERE avg_num_2nd<>'';       -- 3998
SELECT COUNT(*) FROM students WHERE avg_num_final<>'';     -- 0
```

---

**শেষ কথা:** এই প্ল্যানের মূল সিদ্ধান্ত একটাই — *নতুন কাঠামো যোগ করুন, পুরোনো সত্য ভাঙবেন না*। এতে আজকের হাজিরা/হিসাব/রুটিন/অ্যাপ অক্ষত থাকবে, আর আগামী সেশন থেকে প্রমোশন, পরীক্ষা ও সেশন-রিপোর্ট সঠিক ইতিহাসের উপর দাঁড়াবে।
