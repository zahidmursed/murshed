# 📗 এক্সেল ইমপোর্ট গাইড — কোন শিটে কোন কলাম

> ⚠️ এই ফাইলটি **কোড থেকেই যাচাই করা হয়**: `test/import_guide_test.dart` কোডের
> প্রতিটি কলাম-সংজ্ঞা পড়ে দেখে যে এখানে সেটি আছে কি না। কোডে কলাম বদলালে/
> যোগ হলে এই ফাইলও হালনাগাদ করতে হবে — নইলে টেস্ট ফেল করবে (তাই কলাম মিসিং হয় না)।
>
> সত্যের উৎস (source of truth):
> * `lib/import/master_sheet_defs.dart` → Institute · Classes · Students · **Teachers · Staff** শিট
> * `lib/import/field_defs.dart` → হেডার-নাম কীভাবে মেলানো হয় (`normalizeHeader`)
> * `lib/services/teacher_directory.dart` → শিক্ষক/স্টাফ ফাইল

---

## ১. মাস্টার ফাইল (এক `.xlsx` = এক মাদ্রাসা)

**শিটের নাম মুখ্য নয়** — হেডারের নাম দেখেই শিট চেনা হয়। অর্থাৎ `Students`
শিটের নাম যা-ই হোক, নিচের হেডারগুলো থাকলেই সেটি ছাত্র-তালিকা হিসেবে পড়া হবে।
যেসব শিট চেনা যায় না, সেগুলো বাদ যায় ও রিপোর্টে লেখা হয় — কিছুই নষ্ট হয় না।

হেডার মেলানোর নিয়ম: বড়/ছোট হাতার ভেদ নেই, স্পেস · ডট · ড্যাশ · স্ল্যাশ
`_` হয়ে যায়, চারপাশের ফাঁকা বাদ যায় (যেমন `Father Name` = `FATHER_NAME` = `father_name`)।

### ১.১ `Institute` শিট (key/value জোড়া)

শিটের নাম: `Institute` / `Settings` / `Madrasa` / `প্রতিষ্ঠান` / `সেটিংস`

| DB/কী | গ্রহণযোগ্য হেডার | বাধ্যতামূলক |
|---|---|---|
| `key` | `key`, `setting`, `কী`, `নাম` | ✅ |
| `value` | `value`, `মান`, `তথ্য` | ✅ |

প্রতিষ্ঠানের পরিচয়ের জন্য চেনা `key`-এর নাম (row-এর `key` কলামে এগুলো লিখুন):

| key | মানে |
|---|---|
| `institute_name` | প্রতিষ্ঠানের নাম (বাংলা) — AppBar ও রিপোর্টে বসে |
| `institute_name_en` | নাম (ইংরেজি) |
| `institute_code` | প্রতিষ্ঠান-কোড (যেমন `JSS`) |
| `institute_address` | ঠিকানা |
| `institute_phone` | ফোন |
| `principal_name` | প্রধান/মুহতামিমের নাম |
| `academic_session` | শিক্ষাবর্ষ (যেমন `২০২৬`) |

### ১.২ `Classes` শিট — ক্লাসের ক্রম (শিক্ষাক্রম)

শিটের নাম: `Classes` / `Class` / `ক্লাস` / `ক্লাস তালিকা`

| DB কলাম | গ্রহণযোগ্য হেডার | বাধ্যতামূলক |
|---|---|---|
| `class_name` | `CLASS_NAME`, `class`, `classname`, `ক্লাস`, `ক্লাসের নাম` | ✅ |
| `display_name` | `display_name`, `display`, `রিপোর্টের নাম`, `দেখানোর নাম` | — |
| `level` | `level`, `class_level`, `order`, `sort`, `ক্রম`, `লেভেল`, `ক্রমাঙ্ক` | — |
| `is_active` | `is_active`, `active`, `সক্রিয়` | — |
| `sort_hint` | `sort_hint`, `hint`, `ক্রম_ইঙ্গিত` | — |

> শিক্ষক ফাইলেও হেডার-নাম ছোট/বড় হাত মিলিয়ে নেওয়া হয়, স্পেস→`_`।


### ১.৩ `Students` শিট — ছাত্র-তালিকা (সবচেয়ে গুরুত্বপূর্ণ)

শিটের নাম: `Students` / `Student` / `ছাত্র` / `ছাত্র তালিকা`

| DB কলাম (অ্যাপের টেবিল) | গ্রহণযোগ্য হেডার-নাম | বাধ্যতামূলক |
|---|---|---|
| `dakhila` | `DAKHILA` · `dakhila_no` · `id` · `roll` · `দাখিলা` · `দাখিলা নম্বর` | ✅ |
| `stu_name` | `STU_NAME` · `name` · `student_name` · `নাম` · `শিক্ষার্থীর নাম` | — |
| `class_name` | `CLASS_NAME` · `class` · `ক্লাস` | — |
| `forik_no` | `FORIK_NO` · `forik` · `ফরিক` | — |
| `father_name` | `FATHER_NAME` · `father` · `পিতা` | — |
| `mother_name` | `MOTHER_NAME` · `mother` · `মাতা` | — |
| `guardian_mobile` | `GAR_MOB_NO` · `GUARDIAN_MOBILE` · `MOBILE` · `MOBILE_NO` · `PHONE` · `অভিভাবকের মোবাইল` · `মোবাইল` | — |
| `dakhila_year` | `DAKHILA_YEAR` · `year` · `দাখিলা বছর` | — |
| `class_level` | `CLASS_LEVEL` · `level` · `লেভেল` | — |
| `marhala` | `MARHALA` · `মারহালা` | — |
| `exam_year` | `EXAM_YEAR` · `পরীক্ষার বছর` | — |
| `birth_date` | `BIRTH_DATE` · `DOB` · `জন্ম তারিখ` | — |
| `birth_certificate_no` | `BIRTH_CERTIFICATE_NO` · `BIRTH_CERT_NO` · `ID_BIRTH_NO` · `জন্মসনদ নম্বর` | — |
| `stu_name_en` | `STU_NAME_EN` · `name_en` · `নাম (ইংরেজি)` | — |
| `stu_name_ar` | `STU_NAME_AR` · `name_ar` · `নাম (আরবি)` | — |
| `father_name_en` | `FATHER_NAME_EN` · `পিতা (ইংরেজি)` | — |
| `father_name_ar` | `FATHER_NAME_AR` · `পিতা (আরবি)` | — |
| `mother_name_en` | `MOTHER_NAME_EN` · `মাতা (ইংরেজি)` | — |
| `mother_name_ar` | `MOTHER_NAME_AR` · `মাতা (আরবি)` | — |
| `address_vill` | `PAR_ADD_VILL` · `VILLAGE` · `গ্রাম` | — |
| `address_po` | `PAR_ADD_PO` · `POST_OFFICE` · `ডাকঘর` | — |
| `address_ps` | `PAR_ADD_PS` · `THANA` · `থানা` | — |
| `address_dist` | `PAR_ADD_DIST` · `DISTRICT` · `জেলা` | — |
| `avg_num_month` | `AVG_NUM_MONTH` · `মাসিক` | — |
| `avg_num_1st` | `AVG_NUM_1ST` · `প্রথম সাময়িক` | — |
| `avg_num_2nd` | `AVG_NUM_2ND` · `দ্বিতীয় সাময়িক` | — |
| `avg_num_final` | `AVG_NUM_FINAL` · `বার্ষিক` | — |

**যেগুলো এক্সেল থেকে বসবে না (ইচ্ছাকৃত):**

| কলাম | কেন |
|---|---|
| `image_path` · `is_captured` · `total_docs` | ফোনে ছবি/ডক তোলার হিসাব — ডিস্কের আসল অবস্থা থেকে গণনা হয় |
| `is_edited` | শিক্ষক/অ্যাডমিন নিজে সম্পাদনা করেছেন কি না (কেন্দ্রীয় মান চাপানো আটকায়) |
| ছবি/ডক ফাইল | `PHOTO` · `BIRTH` · `FORM` ক্যামেরা/স্ক্যানার/ফোল্ডার-ইমপোর্ট থেকে আসে, এক্সেল থেকে নয় |

> 🔎 নাম-কলামের সূক্ষ্ম দিক: ইংরেজি নামের হেডার `NAME_EN`/`STU_NAME_EN` — খালি
> `NAME` লিখলে সেটি **বাংলা নাম** (`stu_name`) হিসেবেই ধরা হবে। আরবির জন্য
> `NAME_AR`/`STU_NAME_AR`।


### ১.৪ `Teachers` শিট — শিক্ষক-তালিকা (S3)

শিটের নাম: `Teachers` / `Teacher` / `শিক্ষক` / `শিক্ষক তালিকা`

| DB কলাম (`teachers`) | গ্রহণযোগ্য হেডার-নাম | বাধ্যতামূলক |
|---|---|---|
| `class_name` | `CLASS_NAME` · `class` · `ক্লাস` | ✅ |
| `forik` | `FORIK_NAME` · `FORIK` · `FORIK_NO` · `forik` · `ফরিক` | — |
| `name_bn` | `TEACHER_NAME_B` · `TEACHER_NAME_BANGLA` · `EMP_NAME_B` · `name_bn` · `নাম (বাংলা)` · `শিক্ষকের নাম` | — |
| `name_en` | `TEACHER_NAME` · `TEACHER` · `EMP_NAME` · `EMPLOYEE_NAME` · `name_en` · `নাম (ইংরেজি)` | — |
| `mobile` | `MOBILE_NO` · `MOBILE` · `PHONE` · `PHONE_NO` · `মোবাইল` | — |
| `uid` | `UID` · `UID_NO` · `uid` | — |
| `department` | `DEPARTMENT` · `DEPT` · `DEPT_NAME_B` · `বিভাগ` | — |
| `designation` | `DESIGNATION` · `DESIG` · `DESIG_NAME_B` · `পদবি` | — |

> ⚠️ শিক্ষকের **ছবি/ডক-কলাম** (`photo_path` · `photo_sha256` · `photo_sync_state`)
> ইমপোর্টে ছোঁয়া হয় না — আগে ক্যামেরায় তোলা ছবি অটুট থাকে (শুধু নাম/মোবাইল/
> বিভাগ/পদবি হালনাগাদ হয়)। খালি সেল পুরনো মান মুছে না।

### ১.৫ `Staff` শিট — প্রাতিষ্ঠানিক স্টাফ (S3)

শিটের নাম: `Staff` / `Employees` / `কর্মচারী` / `স্টাফ`

| DB কলাম (`teachers`) | গ্রহণযোগ্য হেডার-নাম | বাধ্যতামূলক |
|---|---|---|
| `staff_name` → `name_bn` | `STAFF_NAME` · `EMP_NAME` · `TEACHER_NAME` · `EMPLOYEE_NAME` · `name` · `কর্মচারীর নাম` · `নাম` | ✅ |
| `department` | `DEPARTMENT` · `DEPT` · `DEPT_NAME_B` · `বিভাগ` | — |
| `designation` | `DESIGNATION` · `DESIG` · `DESIG_NAME_B` · `পদবি` | — |
| `mobile` | `MOBILE_NO` · `MOBILE` · `PHONE` · `PHONE_NO` · `মোবাইল` | — |
| `uid` | `UID` · `UID_NO` · `uid` | — |

> স্টাফ-শিটে ক্লাস/ফরিক থাকে না — তাই স্কিমা মেনে `class_name` ঘরে **বিভাগ** আর
> `forik` ঘরে **UID** বসে, ফলে তালিকায় বিভাগ-ভিত্তিক পাশাপাশি দেখা যায়।

---

## ২. শিক্ষক/স্টাফ ফাইল (আলাদা ইমপোর্ট — পুরনো ফাইল/ব্যান্ডল-ফরম্যাটের জন্য)

**কোথায়:** অ্যাপ → ⚙️ সেটিংস → **শিক্ষক-তালিকা ফাইল (.xlsx) ইমপোর্ট**
(মাস্টার-ফাইলের চেয়ে আলাদা পথ; একই ফরম্যাটে দুই শিট মিলিয়ে পড়া হয়)

| DB কলাম (`teachers`) | গ্রহণযোগ্য হেডার-নাম |
|---|---|
| `class_name` (ক্লাস-শিটের জন্য) | `CLASS_NAME` |
| `forik` | `FORIK_NAME` · `FORIK` · `FORIK_NO` |
| `name_bn` | `TEACHER_NAME_B` · `TEACHER_NAME_BANGLA` · `EMP_NAME_B` |
| `name_en` | `TEACHER_NAME` · `TEACHER` · `EMP_NAME` · `EMPLOYEE_NAME` |
| `mobile` | `MOBILE_NO` · `MOBILE` · `PHONE` · `PHONE_NO` |
| `uid` | `UID` · `UID_NO` |
| `department` | `DEPARTMENT` · `DEPT` · `DEPT_NAME_B` |
| `designation` | `DESIGNATION` · `DESIG` · `DESIG_NAME_B` |
| (ক্রম) | `EMP_SL` |

**শিট চেনার নিয়ম:** যে শিটে `CLASS_NAME` আছে সেটি *ক্লাস-শিক্ষক* তালিকা;
যে শিটে `CLASS_NAME` নেই কিন্তু `UID_NO` বা `TEACHER_NAME` আছে সেটি *স্টাফ*
তালিকা (সেখানে `class_name` ঘরে **বিভাগ**, `forik` ঘরে **UID** বসে — তাই
প্রতিটি স্টাফ-রো অনন্য থাকে)। দুই শিট একই ফাইলে থাকলে দুটোই পড়া হয়।

> শিক্ষক-ফাইল ইমপোর্টে `teachers` টেবিলের **ছবি/ডক-কলাম**
> (`photo_path` · `photo_sha256` · `photo_sync_state`) কখনো ছোঁয়া হয় না —
> ছবি হারানোর ভয় নেই (এই নিয়ম টেস্টে বাঁধা: `multi_madrasa_test.dart`)।

---

## ৩. যেসব হেডার/শিট চেনা যায় না

* অচেনা শিট → *"শিটটি চেনা হয়নি — বাদ দেওয়া হয়েছে"* (রিপোর্টে দেখায়)
* অচেনা কলাম → *"আপনার ফাইলে `XXX` কলাম আছে যা অ্যাপ জানে না"* — কলামটি বাদ যায়,
  কিন্তু **বাকি ডেটা ঠিকঠাক বসে**; কোনো রো এই কারণে হারায় না।

## ৪. নিয়ম-কানুন (যা মিলিয়ে দেখবেন)

1. ফাইল **`.xlsx`** হতে হবে — পুরনো `.xls` (Excel 97-2003) নয়।
2. হেডার-সারি অবশ্যই **প্রথম লাইন** হবে; তার পরের লাইনগুলো ডেটা।
3. বাধ্যতামূলক ঘর (✅) খালি থাকলে ওই রো বাদ যায় — রিপোর্টে **লাইন-নম্বর** দেখায়।
4. একই `dakhila` দুবার এলে শেষটি জেতে (একই ব্যক্তির হালনাগাদ ধরা হয়)।
5. **ইমপোর্ট কখনো ছবি/ডক/কেস-নোট মোছে না** — আগের তোলা ফাইল যেখানে ছিল সেখানেই থাকে।
6. খালি সেল = "*এই কলাম ছোঁব না*" (এক্সেল-রাউন্ড-ট্রিপ আপডেটে) — ভুলে খালি
   রেখে দিলে পুরনো মান নষ্ট হয় না।
7. ঢোকার আগে সবসময় **ড্রাই-রান**: কত রো বসবে, কোনগুলো সমস্যাযনক — রিপোর্ট দেখে
   আপনি "হ্যাঁ" না বলা পর্যন্ত কিছুই লেখা হয় না (বাতিল করা যায়)।

## ৫. দ্রুত শুরু (হুবহু কপি-করা টেমপ্লেট)

**শিট `Institute`** (২ কলাম):

| key | value |
|---|---|
| institute_name | জামিয়াতুস সুন্নাহ |
| institute_code | JSS |
| academic_session | ২০২৬ |

**শিট `Students`** (প্রথম লাইন = হেডার, বাকিগুলো ডেটা):

| DAKHILA | STU_NAME | CLASS_NAME | FORIK_NO | FATHER_NAME | GAR_MOB_NO | DAKHILA_YEAR |
|---|---|---|---|---|---|---|
| 281 | মুহাম্মদ রাসেল | তাহফীজ ১ম | 1 | আব্দুল করিম | 01712345678 | ২০২৫ |
| 282 | আহমাদ হাসান | তাহফীজ ১ম | 1 | নূর মিয়া | 01898765432 | ২০২৫ |

**শিট `Classes`:**

| CLASS_NAME | level | display_name |
|---|---|---|
| হিফজ | 1 | হিফজ বিভাগ |
| কিতাব ১ম | 2 | কিতাব বিভাগ (১ম বর্ষ) |

**শিট `Teachers`** (ছবি এখানে লাগে না — ক্যামেরা থেকে আসে):

| CLASS_NAME | FORIK_NO | TEACHER_NAME_B | MOBILE_NO | UID | DESIGNATION |
|---|---|---|---|---|---|
| হিফজ | 1 | মুহাম্মদ ইউসুফ | 01712345678 | 12 | মুহাদ্দিস |
| কিতাব ১ম | 2 | আব্দুল্লাহ | 01898765432 | 27 | নাযেমে তা’লীমাত |

**শিট `Staff`** (ক্লাস নেই; বিভাগ + UID দিলেই যথেষ্ট):

| STAFF_NAME | DEPARTMENT | DESIGNATION | MOBILE_NO | UID |
|---|---|---|---|---|
| মুহাম্মদ সফিউল্লাহ | প্রশাসন | মুহতামিম | 01700000000 | 1 |

> 📄 ফাইলটি অ্যাপেই পড়া যায়: **সেটিংস → 📗 এক্সেল ইমপোর্ট গাইড**।

