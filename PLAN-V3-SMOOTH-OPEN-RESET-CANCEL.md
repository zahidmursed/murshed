# PLAN-V3-SMOOTH-OPEN-RESET-CANCEL.md

> তৈরি: 2026-09-29 | ভিত্তি: DB **v20** · অ্যাপ `2.1.1+46` · ৬ দফা চাহিদা
> (দ্রুত ওপেন · নতুন মাদ্রাসার রিসেট · এক্সেল ইমপোর্ট (ছাত্র/শিক্ষক) · আপডেটে ডেটা অক্ষত · লোড/বিঘ্নহীন · সর্বত্র ক্যানসেল)
>
> **নীতি:** প্রতিটি ফেজ ছোট, স্বতন্ত্র কমিটযোগ্য, নিজস্ব টেস্ট + QA-ধাপসহ — ব্যর্থ হলে আগের ফেজে ফিরে গেলেও কোনো ডেটা হারাবে না।

---

## ০. চাহিদা → ব্যাখ্যা (যাচাই করা)

| # | আপনি যা চেয়েছেন | আমার ব্যাখ্যা | টীকা |
|---|---|---|---|
| ১ | "অ্যাপ ডিফল্টভাবে ওপেন হবে" | **স্মুথ/দ্রুত খুলবে** — অপেক্ষা/স্পিনার ছাড়া | ৫ নম্বরের সঙ্গে একই লক্ষ্য ধরা হয়েছে |
| ২ | নতুন মাদ্রাসায় ব্যবহারের জন্য রিসেট | রিসেটের **স্তরভেদ** থাকবে — শুধু তালিকা, না সম্পূর্ণ (ছবি/ডক/নোট/সেটিংস) | আগে অটো-ব্যাকআপ, পরে ওনবোর্ডিং |
| ৩ | ইমপোর্ট: ছাত্র, টিচার ইত্যাদি এক্সেল থেকে | **এক মাস্টার-এক্সেলেই সব শিট** (Institute/Classes/Students/**Teachers/Staff**) | এখন Teachers/Staff শিটের পার্সারই নেই |
| ৪ | আপডেট-ইনস্টলে ছবি/ডক ক্লিয়ার হবে না | আপডেট কখনো ডেটা মোছবে না — শুধু স্কিমা-মাইগ্রেশন | রিসেট কেবল ম্যানুয়াল, ২ স্তরের নিশ্চিতকরণসহ |
| ৫ | খোলার সময় কোনো লোড দেখাবে না, বিঘ্নও হবে না | প্রথম ফ্রেমেই কাজের স্ক্রিন; ভারী কাজ ব্যাকগ্রাউন্ডে | আজ ২ জায়গায় পূর্ণ-স্ক্রিন স্পিনার আছে |
| ৬ | ভুল ক্লিকে ‘বাতিল’ (ক্যানসেল) বাটন | প্রতিটি দীর্ঘ কাজে প্রগ্রেস + **বাতিল** | ডেটা-ধ্বংসাত্মক কাজে বাতিলের সীমা নির্ধারিত |

---

## ১. আজ কী আছে (কোড-যাচাই করা অবস্থা)

### ১.১ খোলার ফ্লো (চাহিদা ১ ও ৫)
| কী হয় | কোথায় |
|---|---|
| `main()` → prefs + trial লোড → `ListScreen` | `lib/main.dart:13-18, 54-56` |
| `initState`-এ `provider.load()` + `sync.maybeAutoSync()` + `_checkOnboarding()` | `lib/screens/list_screen.dart:42-51` |
| **পূর্ণ-স্ক্রিন স্পিনার #১** — ওনবোর্ডিং ফ্ল্যাগ DB থেকে জানতে গিয়ে | `list_screen.dart:38-39, 53-74, 78-82` |
| **পূর্ণ-স্ক্রিন স্পিনার #২** — `provider.isLoading` | `list_screen.dart:204-205` |
| `_doLoad()` — পরপর ৮টি ধাপ (trash-sweep, seed-check, instituteName, classes, foriks, students, docs-map, photo-heal, forikStats) | `lib/providers/student_provider.dart:439-481` |
| সিঙ্ক ব্যাজ স্পিনার (AppBar) | `list_screen.dart:150` |

⇒ ফ্রেশ ইনস্টলেও **দুইবার স্পিনার**; বড় DB-তে `_healPhotoPaths()` (৪ হাজার+ রো-র ফাইল-চেক) প্রথম ওপেন ধীর করে।

### ১.২ রিসেট (চাহিদা ২)
| কী আছে | কোথায় |
|---|---|
| ২-স্তরের নিশ্চিতকরণ + রিসেট-পূর্ব অটো-ব্যাকআপ | `lib/screens/settings_screen.dart:460-527` |
| `provider.resetData()` → `DatabaseHelper.deleteAllStudents()` | `student_provider.dart:1210-1215`, `database_helper.dart:2184-2190` |
| **ঘাটতি:** `deleteAllStudents()` শুধু `documents` + `students` মোছে | `teachers`, `teacher_docs`, `case_notes`, `cloud_docs`, `sync_log`, `name_cache`, `class_defs`, `app_meta` **অক্ষত থাকে** |
| **ঘাটতি:** রিসেটের পর `importJsonIfEmpty()` (v19 থেকে) খালি DB-তে কিছু সিড করে না ⇒ তালিকা খালি, কিন্তু onboarding ফ্ল্যাগ ১-ই ⇒ ব্যবহারকারী বুঝতে পারেন না কী করবেন | `student_provider.dart:445`, `database_helper.dart:1673-1682` |
| **ঘাটতি:** ডিস্কের ছবি/ডক/লোগো মুছে ফেলার কোনো পথ নেই | `lib/services/storage_service.dart` (v2/Teachers/teacher_docs/branding) |

### ১.৩ এক্সেল ইমপোর্ট (চাহিদা ৩)
| কী আছে | কোথায় |
|---|---|
| মাস্টার-পার্সার: **Institute · Classes · Students** তিন শিটই | `lib/import/master_sheet_defs.dart`, `master_file_parser.dart:141-152` |
| ড্রাই-রান → রিপোর্ট → এক ট্রানজ্যাকশনে apply | `lib/import/master_import_service.dart:21-88`, `import_report_screen.dart` |
| **ঘাটতি:** `Teachers`/`Staff` শিটের `SheetDef` নেই (`SheetKind.teachers` enum-এ আছে, ম্যাপিং নেই) ⇒ "শিট চেনা হয়নি — বাদ" | `master_file_parser.dart:35, 147-152` |
| শিক্ষক-ইমপোর্ট আলাদা পথে বিদ্যমান (শুধু asset-ফরম্যাট) | `database_helper.dart:1471-1522` (`importTeachersFromBytes`), `settings_screen.dart:186` |
| ছবি/ডক-সুরক্ষার নীতি ইতিমধ্যে আছে (photo_* কলাম ছোঁয়া হয় না) | `database_helper.dart:1469, 1495-1521` |

### ১.৪ আপডেটে ডেটা-সুরক্ষা (চাহিদা ৪)
| কী আছে | কোথায় |
|---|---|
| ইন-অ্যাপ APK আপডেট শুধু ডাউনলোড+ইনস্টল — DB/ফাইল স্পর্শ করে না | `lib/widgets/update_flow.dart:15, 153-176` |
| DB মাইগ্রেশন শুধু ইনক্রিমেন্টাল (কলাম/টেবিল যোগ) | `database_helper.dart:264-368` |
| পুরনো ইনস্টল (ডেটা থাকলে) আবার onboarding দেখায় না | `database_helper.dart:332-346` |

⇒ বর্তমান আচরণ নিরাপদ, তবে **কোনো স্বয়ংক্রিয় টেস্ট নেই** যা প্রমাণ করে "আপডেটে ছবি/ডক অক্ষত"।

### ১.৫ ক্যানসেল (চাহিদা ৬)
| কী আছে | কোথায় |
|---|---|
| শুধু `bulkImportDocuments`-এ `shouldStop` কলব্যাক | `student_provider.dart:1073, 1101-1102` |
| বাকি সব দীর্ঘ কাজে ক্যানসেল নেই (master import, teacher import, export, folder import, backup, restore, sync download-all, reset) | — |
| কিছু বাটনে `_busy`-গার্ড আছে (ডাবল-ট্যাপ আটকায়), সব জায়গায় নয় | `settings_screen.dart:1104, 1114` |

---

## ২. ডেটা-সুরক্ষা চুক্তি (সব ফেজে অপরিবর্তনীয় নিয়ম)

1. **কোনো আপডেটে, কোনো অটো-প্রক্রিয়ায় ছবি/ডক/নোট কখনো মুছবে না** — মুছে ফেলা কেবল ব্যবহারকারীর স্পষ্ট অনুরোধে।
2. **ধ্বংসাত্মক কাজের আগে অটো-ব্যাকআপ**; ব্যাকআপ ব্যর্থ হলে ব্যবহারকারীকে জানিয়ে সিদ্ধান্ত নিতে দেওয়া (`settings_screen.dart:484-517`-এর নীতি ধরে রাখা)।
3. **ডিলিট/ইমপোর্ট সবসময় এক ট্রানজ্যাকশনে** — মাঝপথে ব্যর্থ = সম্পূর্ণ রোলব্যাক।
4. **ক্যানসেলের সীমা:** ডেটা-লেখা (transaction) **শুরু হওয়ার আগে** ক্যানসেল; শুরু হলে *"এটি শেষ হতে দিন"* দেখিয়ে পরের ধাপগুলো ক্যানসেল করা যাবে (আধা-লেখা কখনো নয়)।
5. **ফাইল-ডিলিট** কেবল "সম্পূর্ণ রিসেট" পথে, আলাদা চেকবক্স দিয়ে (ডিফল্টে ছবি ফাইল অক্ষত)।
6. প্রতিটি ফেজ শেষে: `flutter analyze` (নতুন issue শূন্য) + `flutter test` (বিদ্যমান ২৩৫+ টেস্টসহ সব pass)।
7. পুরনো DB-এর জন্য ইনক্রিমেন্টাল মাইগ্রেশন (`v20 → v21 …`) — সরাসরি ড্রপ/রিক্রিয়েট নয়।

---

## ৩. ফেজ-প্ল্যান (ধাপে ধাপে কাজ)

### S1 — ওপেন হবে স্পিনারবিহীন ও দ্রুত (চাহিদা ১ + ৫)

**লক্ষ্য:** ফ্রেশ/পুরনো — দুই ক্ষেত্রেই অ্যাপ খুলেই ব্যবহারযোগ্য; শূন্য পূর্ণ-স্ক্রিন স্পিনার।

**কাজ**
1. নতুন `lib/services/app_boot.dart`: প্রিফস-ভিত্তিক হালকা বুট-অবজেক্ট — `onboarded` ফ্ল্যাগ + `institution_name` ক্যাশ রাখা (`DatabaseHelper.markOnboarded()` লেখার সময় প্রিফসেও লিখবে, `main()` সেটা DB খোলার আগেই পড়বে)।
2. `list_screen.dart:38-82` — `_checkingOnboarding`-এর পূর্ণ-স্ক্রিন স্পিনার বাদ; প্রিফস-মান দিয়ে **প্রথম ফ্রেমেই** হয় `OnboardingScreen`, নয় তালিকা; DB-যাচাই ব্যাকগ্রাউন্ডে, অমিল হলে স্ক্রিন বদল।
3. `student_provider._doLoad()` (`:439-481`) ভাগ করা:
   - `quickLoad()` → students + docs-map + classes/foriks (পর্দায় তালিকা)
   - `slowLoad()` → `_healPhotoPaths()`, `forikStats`, trash-sweep — ব্যাকগ্রাউন্ডে, UI আটকাবে না
4. `list_screen.dart:204-205` — স্পিনার কেবল তখনই, যখন **তালিকা সত্যিই খালি**; নইলে তালিকা + উপরে সরু progress-line।
5. `initState`-এর `sync.maybeAutoSync()` → first-frame-এর পরে + ২-৩ সেকেন্ড দেরি (খোলার মুহূর্তে I/O প্রতিযোগিতা এড়াতে)।
6. ওনবোর্ডিং-চেক ব্যর্থ হলে (DB সমস্যা) তালিকা দেখাও — আজ যেমন `:57-59`-এ আছে, তেমনই থাকবে।

**যাচাই:** profile-mode-এ timeline — ফ্রেম #১-এ কনটেন্ট, তালিকা ≤ ৫০০ms (৪,২৩৮ রো-র ডিভাইসে); `flutter test`।
**ঝুঁকি:** প্রিফস ও DB-ফ্ল্যাগ ডিসিঙ্ক (যেমন ম্যানুয়াল রিসেটে) — তাই ক্যাশ লেখা (`AppBoot.setOnboarded`) + DB-যাচাই (`_verifyOnboarding`) দুইটাই রাখা।

> ✅ **সম্পন্ন (2026-09-29)** — কী বদলালো:
> * নতুন `lib/services/app_boot.dart` — প্রিফস-ভিত্তিক বুট-ক্যাশ (`onboarded`, `institute_name`); `main()`-এ `runApp`-এর
>   **আগেই** লোড হয়, তাই প্রথম ফ্রেমেই সঠিক স্ক্রিন আঁকা যায় (কোনো DB-কল নেই)।
> * `ListScreen`: `_checkingOnboarding` পূর্ণ-স্ক্রিন স্পিনার-গেট **সরানো**; DB-যাচাই এখন ব্যাকগ্রাউন্ডে
>   (`_verifyOnboarding`) — অমিল হলে স্ক্রিন নিজেই বদলায়, DB ব্যর্থ হলে ব্যবহারকারী আটকান না।
> * ডেটা-লোড প্রথম ফ্রেমের পরে (`addPostFrameCallback` → `loadFast()`); অটো-সিঙ্ক **৩ সেকেন্ড দেরিতে**।
> * `StudentProvider`: নতুন **`loadFast()`** — তালিকা আগে, আর ভারী ধাপ (`_healPhotoPaths` ফাইল-স্ক্যান +
>   `getForikStats`) ব্যাকগ্রাউন্ডে (`_enrichInBackground`), শেষে নিজে থেকেই তালিকা হালনাগাদ। পুরনো
>   **`load()` অপরিবর্তিত ডিটারমিনিস্টিক** (ইমপোর্ট/সম্পাদনা/টেস্টের জন্য) — `waitForBackground()` শুধু টেস্ট-সুবিধা।
> * বডির পূর্ণ-স্ক্রিন স্পিনারের বদলে সরু `LinearProgressIndicator` + খালি-তালিকার বার্তা; প্রতিষ্ঠানের নাম
>   DB থেকে পড়ার পর প্রিফসেও ক্যাশ হয় (পরের ওপেনে AppBar-এ সাথে সাথে দেখা যায়)।
> * **বোনাস বাগ-ফিক্স:** আগে `ListScreen` ওনবোর্ডিং স্ক্রিনটি **দুইবার** দেখাত (বডি + পুশ করা রুট) — ফলে
>   ইমপোর্ট সফল হওয়ার পরও ব্যবহারকারী একই স্ক্রিনে আটকে থাকতেন। এখন `OnboardingScreen(onDone:)`
>   কলব্যাক পথ যুক্ত (পুশ-ব্যবহারে পুরনো `pop(true)` আগের মতোই)।
> * টেস্ট: নতুন `test/fast_boot_test.dart` — ৫টি কেস (AppBoot ক্যাশ · `loadFast` বনাম `load` · এবং ২টি
>   **সোর্স-গার্ড**: স্পিনার-গেট ফিরে এলে বা `AppBoot` আগে লোড না হলে টেস্ট ফেল করবে)।
>   ফল: `flutter test` = **261 pass · 1 skip · 0 fail**, `flutter analyze` = **No issues found**।
>   ⏱ ফোনে প্রকৃত খোলার গতি (≤ ৫০০ms যাচাই) আপনার ডিভাইসে একবার দেখে নেওয়া বাকি।

---

### S2 — নতুন মাদ্রাসার "রিসেট সিস্টেম" (চাহিদা ২)

**লক্ষ্য:** এক ট্যাপে "নতুন মাদ্রাসা সেটআপ" — কী কী মুছবে স্পষ্ট দেখা, ব্যাকআপ, তারপর ওনবোর্ডিং → মাস্টার-এক্সেল ইমপোর্ট।

**কাজ**
1. নতুন `enum ResetScope { listsOnly, freshMadrasa, everything }` (`lib/db/database_helper.dart` কাছে বা নতুন `lib/services/reset_service.dart`)।
2. `DatabaseHelper.resetAllData(ResetScope)` — এক ট্রানজ্যাকশনে:
   | Scope | মুছে ফেলা টেবিল | ডিস্কের ফাইল |
   |---|---|---|
   | `listsOnly` | `documents`, `students`, `teachers`, `teacher_docs`, `case_notes` | অক্ষত |
   | `freshMadrasa` | উপররের সব + `cloud_docs`, `sync_log`, `name_cache`, `class_defs`, `app_meta` | অক্ষত (ডিফল্ট) — আলাদা চেকবক্স দিলে মোছবে |
   | `everything` | `freshMadrasa` + সব প্রিফস (`institute_name`, `theme`, টোকেন-সেটিংস; **trial-স্ট্যাম্প ছাড়া**) | `DakhilaCamera/` (v2 · Teachers · teacher_docs · branding) — `storage_service`-এ নতুন `purgeAllFiles()` |
3. রিসেটের পর `onboarding_done='0'` + `data_source='none'` ⇒ **সরাসরি ওনবোর্ডিং স্ক্রিন** (আজকের বাগ: ফ্ল্যাগ ১-ই থেকে যায়)।
4. UI: সেটিংসে নতুন "🔄 নতুন মাদ্রাসা সেটআপ (রিসেট)" কার্ড — সেকশনভিত্তিক চেকবক্স + লাইভ সারাংশ ("৪,২৩৮ ছাত্র · ৩,১০২ ডক · ১২৪ ছবি-ফাইল মুছবে") + ব্যাকআপ-পথ + **"রিসেট" লিখে নিশ্চিতকরণ** + প্রগ্রেস/বাতিল (S6-এর কন্ট্রোলার)।
5. রিসেট-পূর্ব **অটো-ব্যাকআপ স্কিপ** করার অপশন নয় (নীতি ২), তবে "ব্যাকআপ ব্যর্থ — তবু রিসেট" পথটি থাকবে (`:499-503`)।
6. `settings_screen.dart:460-527`-এর পুরনো `_confirmReset()` এই নতুন পেজে যুক্ত/স্থলাভিষিক্ত; পুরনো `resetData()` backward-compat রাখা।

**যাচাই:** নতুন `test/reset_scope_test.dart` — প্রতিটি scope-এ কোন টেবিল খালি/অটুট + ছবি-ফাইল অক্ষত/মুছে-যাওয়া; রিসেটের পর `isOnboarded()==false`।
**ঝুঁকি:** `everything`-এ প্রিফস মুছলে trial-স্ট্যাম্প মুছে গিয়ে ট্রায়াল রিসেট হতে পারে — তাই trial-কী বাদ দেওয়া বাধ্যতামূলক।

> ✅ **সম্পন্ন (2026-09-29)** — যা যোগ হলো:
> * `DatabaseHelper.resetAllData(ResetScope, task:)` — এক ট্রানজ্যাকশনে; FK-ক্রম মেনে
>   (`documents → cloud_docs → students → teacher_docs → teachers → case_notes`), তারপর
>   `freshMadrasa`/`everything`-এ `sync_log · name_cache · class_defs · app_meta` খালি করে
>   `onboarding_done='0'` + `data_source='none'` বসে ⇒ অ্যাপ আবার ওনবোর্ডিং দেখায়।
> * নতুন `lib/services/reset_service.dart` — ক্রম: **DB → ডিস্কের ফাইল → প্রিফস**; ট্রায়াল-কী
>   (`trial_started_at_v1`, `trial_last_seen_at_v1`) কখনো মুছে না; শেষে `AppBoot` ক্যাশেও
>   `onboarded=false`।
> * `StorageService.purgeAllFiles()` — প্রথম (এবং একমাত্র) জায়গা যেখানে তোলা ছবি ডিস্ক থেকে যায়
>   (ডিফল্টে বন্ধ; আলাদা চেকবক্স) — রিটার্ন: মুছে-ফেলা ফাইল-সংখ্যা।
> * UI (`settings_screen`) — পুরনো ২-ধাপের `_confirmReset()` বদলে **স্তরভেদ ডায়ালগ**:
>   ৩টি radio (শুধু তালিকা · নতুন মাদ্রাসা · সম্পূর্ণ) + 📷 ফাইল-মুছার চেকবক্স + **"রিসেট" লিখে**
>   নিশ্চিতকরণ + রিসেট-পূর্ব অটো-ব্যাকআপ (S6 প্রগ্রেস/বাতিলসহ)।
> * `StudentProvider.needsOnboarding` + `clearForNewMadrasa()` — রিসেটের পর **রিস্টার্ট ছাড়াই**
>   ওনবোর্ডিং পর্দা ফিরে আসে (S1-এর স্পিনারবিহীন ফ্লোতেই)।
> * টেস্ট: `test/reset_scope_test.dart` — ৪টি (তিন স্তরের সম্পূর্ণ টেবিল-তালিকা + pre-cancelled
>   task-এ "কিছুই মোছে না")। ফল: `flutter test` = **281 pass · 1 skip · 0 fail**, analyze = **0 issue**।

---

## ৯. এক্সেল-ইমপোর্ট গাইড (কলাম-ম্যাপিং কখনো মিসিং হবে না)

**সমস্যা:** ব্যবহারকারী/অফিস-কর্মী ফাইল বানানোর সময় হেডার-নাম ভুল হলে ইমপোর্টে
কলাম "মিসিং" হয়ে ডেটা বাদ পড়ে — কোডের ম্যাপিং আর তাঁর জানা-নাম আলাদা হয়ে যায়।

**সমাধান (সম্পন্ন):**
| ফাইল | কাজ |
|---|---|
| `assets/EXCEL-IMPORT-GUIDE.md` | **সব কলাম-নামের রিপোর্ট**: Institute · Classes · Students (২৭টি DB-কলাম, প্রতিটির গ্রহণযোগ্য হেডার-নাম) + শিক্ষক/স্টাফ ফাইল + অচেনা-হেডারের নিয়ম + নিয়ম-কানুন + কপি-করা টেমপ্লেট |
| `lib/screens/import_guide_screen.dart` | গাইডটি **অ্যাপেই পড়া যায়** (SelectableText + "সব কপি") — লিংক: সেটিংস → 📗 এক্সেল ইমপোর্ট গাইড, আর ওনবোর্ডিং স্ক্রিনে |
| `test/import_guide_test.dart` | **রক্ষক-টেস্ট (৫টি)**: কোড থেকে প্রতিটি `FieldDef.key`, **প্রতিটি হেডার-অ্যালিয়াস**, শিক্ষক-ফাইলের প্রতিটি হেডার ও শিট-নাম গাইডে খুঁজে দেখে — না মিললে টেস্ট ফেল। অর্থাৎ কোড বদলে গাইড না বদলালে সাথে সাথে ধরা পড়বে। |
| `pubspec.yaml` | গাইডটি asset হিসেবে বান্ডল হয় (অ্যাপেই পড়া যায়) |

> গাইডে ইচ্ছাকৃতভাবে লেখা আছে **যেগুলো এক্সেল থেকে বসে না** (`image_path` · `is_captured` ·
> `total_docs` · `is_edited` · ছবি/ডক ফাইল) — যাতে কেউ ওই কলাম খুঁজে সময় নষ্ট না করেন।

---

### S3 — এক এক্সেল = সব (ছাত্র + শিক্ষক + স্টাফ) (চাহিদা ৩)

**লক্ষ্য:** একটি `.xlsx`-এ `Institute · Classes · Students · Teachers · Staff` — সব শিট একসঙ্গে ইমপোর্ট; শিক্ষকের ছবি/ডক অটুট।

**কাজ**
1. `TeachersSheet.def` যোগ — নাম: `Teachers / Teacher / শিক্ষক`; কলাম: `class_name` (বাধ্যতামূলক), `forik`, `name_bn`, `name_en`, `mobile`, `uid` — অ্যালিয়াস ওয়ার্ডগুলো `lib/services/teacher_directory.dart:66-133`-এর হেডার-ম্যাপ থেকে (হুবহু এক রাখা, দুই পথেই একই ফাইল চলবে)।
2. `StaffSheet.def` যোগ — নাম: `Staff / কর্মচারী`; কলাম: `staff_name`, `designation`, `department`, `mobile`, `uid` (`parseInfoFromBytes`-এর সেমান্টিক)।
3. `master_file_parser.dart` — `_allDefs` (`:141-145`)-এ দুই def যোগ; `_kindOf()` (`:147-152`)-এ `SheetKind.teachers` ম্যাপিং; `SheetKind`-এ `staff` যোগ (নতুন) + রিপোর্টে দেখানো।
4. `master_import_service.dart:29-88` — `apply()`-এ teachers/staff লেখা: `importTeachersFromBytes`-এর **merge নীতি reuse** (`database_helper.dart:1495-1521`) — `photo_path/photo_sha256/photo_server_*` কলাম ও ডিস্কের ছবি/ডক **কখনো মোছা হবে না**; replace নয়, upsert।
5. `import_report_screen.dart` — নতুন সারি: "শিক্ষক: ১২০ (নতুন ৮ · হালনাগাদ ১১২)" / "স্টাফ: ৩৪" + বাদ-পড়া রো-র কারণ।
6. সেটিংসের বিদ্যমান শিক্ষক-ফাইল ইমপোর্ট (`settings_screen.dart:186`) রাখা হবে (পুরনো ফাইল ফরম্যাট কেউ ব্যবহার করলে ভাঙবে না)।
7. ওনবোর্ডিং স্ক্রিনের লেখা ঠিক করা — "Teachers · Staff" শিট এখন সত্যিই পড়া হয় (আজ এটা মিথ্যা প্রতিশ্রুতি)।

**যাচাই:** `test/master_import_test.dart`-এ Teachers/Staff শিটসহ ফিক্সচার; শিক্ষকের `photo_path` ইমপোর্টের আগে-পরে অপরিবর্তিত (assert)।
**ঝুঁকি:** একই ক্লাস+ফরিক-এ দুই সারি → merge-নীতিতে কোনটি জেতে তা ডকুমেন্ট করা + রিপোর্টে দেখানো।

> ✅ **সম্পন্ন (2026-09-29)** — এখন **এক `.xlsx`-এ পাঁচটি শিট**:
> * `TeachersSheet` (class_name* · forik · name_bn/name_en · mobile · uid · department · designation)
>   ও `StaffSheet` (staff_name* · department · designation · mobile · uid) — হেডার-অ্যালিয়াস
>   আগের শিক্ষক-ফাইলের `_headerMap`-এর **হুবহু**, তাই একই ফরম্যাট দুই পথেই চলে।
> * `master_file_parser` — নতুন `SheetKind.staff`; শিট-চেনা এখন **বেস্ট-ম্যাচ**
>   (বাধ্যতামূলক কলাম না থাকলে ওই ধরন নয় + সবচেয়ে বেশি কলাম মিলেছে যেটি) — নইলে
>   `Teachers` শিট `CLASS_NAME`-এর কারণে `Students`/`Classes` ভুল ধরা পড়ত।
> * `DatabaseHelper.upsertTeacherDirectory()` — এক ট্রানজ্যাকশনে insert/update;
>   🔒 `photo_path` · `photo_server_path` · `photo_sha256` · `photo_sync_state` ·
>   `photo_server_at` · `photo_by` **কখনো ছোঁয়া না**; খালি সেল পুরনো মান মোছে না।
> * স্টাফ-শিটের স্কিমা: `class_name` ঘরে **বিভাগ**, `forik` ঘরে **UID**
>   (`parseInfoFromBytes`-এর সঙ্গে হুবহু এক)।
> * ড্রাই-রান রিপোর্টে "শিক্ষক · স্টাফ" সংখ্যা + *"শিক্ষকের ছবি ও ডকুমেন্ট আগের মতোই থাকবে"*
>   সতর্কবার্তা; `MasterApplyReport.teachersInserted/Updated/teachers` যোগ।
> * **গাইড** `EXCEL-IMPORT-GUIDE.md` §১.৪/§১.৫ + টেমপ্লেট হালনাগাদ — রক্ষক-টেস্ট এটাই
>   দাবি করে (কলাম/অ্যালিয়াস না থাকলে টেস্ট ফেল)।
> * টেস্ট: `test/master_import_teachers_test.dart` — ৩টি (শনাক্তকরণ ও Classes-এর সঙ্গে
>   গুলায়-না · **ছবি-কলাম অক্ষত** থেকে হালনাগাদ · স্টাফ-স্কিমা + ছাত্র-তালিকা অপরিবর্তিত)।
> ফল: `flutter test` = **284 pass · 1 skip · 0 fail**, analyze = **0 issue**।

---

### S4 — আপডেট-ইনস্টলে ছবি/ডক কখনো হারাবে না (চাহিদা ৪)

**লক্ষ্য:** "আপডেট = ডেটা অটুট" — শুধু কোডে নয়, **টেস্টে প্রমাণিত**।

**কাজ**
1. নিয়ম কোডে মুদ্রিত: `_upgradeDB`-এর ডকে "কোনো মাইগ্রেশন কোনো রো/ফাইল মুছবে না; মুছতে হলে নতুন টেবিলে মাইগ্রেট করে পরে ডিলিট" লিখে রাখা।
2. নতুন `test/upgrade_photo_safety_test.dart`: v20 ডাম্পে ৩ জন ছাত্র + PHOTO/BIRTH/FORM ডক + ডিস্কে ডামি ফাইল → `openDatabase(version: 21)` → assertions: `documents` রো-সংখ্যা অপরিবর্তিত, `students` অপরিবর্তিত, `photo_path`/`storage_path` অপরিবর্তিত, `isOnboarded()==true`।
3. আপডেট-পথে কোনো "প্রথম-রান" লজিক যেন না চলে: `_createDB` (ফ্রেশ) ও `_upgradeDB` (আপডেট) — দুইটির আচরণ আলাদা রাখা; `onboarding_done` আপডেটে কখনো `'0'` নয় (`:340-344` নীতি টেস্টে বন্ধনী করা)।
4. ডায়াগনস্টিক: `app_meta`-তে `last_version_seen` লিখে রাখা — সাপোর্টে "আপডেটের পর কী হয়েছে" বোঝা সহজ হবে (কোনো আচরণ বদলায় না)।
5. ইন-অ্যাপ APK আপডেট (`update_flow.dart`) — ডাউনলোড ব্যর্থ/ইনস্টল ব্যর্থ হলে **কিছুই স্পর্শ করে না** (আজ যেমন আছে, টেস্ট/কোড-কমেন্টে বন্ধনী)।

**যাচাই:** উপরের নতুন টেস্ট + বিদ্যমান `document_db_test.dart`, `teacher_photo_test.dart` pass।
**ঝুঁকি:** কম — এই ফেজ মূলত গ্যারান্টি+টেস্ট, আচরণ বদলায় না।

> ✅ **সম্পন্ন (2026-09-29)** — DB `schemaVersion` = **21** (`_upgradeToV21` কেবল ডায়াগনস্টিক
> `app_meta.last_version_seen` লেখে), `_upgradeDB`-এ আপডেট-সেফটি চুক্তি মুদ্রিত,
> নতুন রক্ষক-টেস্ট `test/upgrade_photo_safety_test.dart` (৪টি কেস: তথ্য অটুট · idempotent
> পুনঃখোলা · **ডাউনগ্রেড-সহনশীলতা** · ফ্রেশ ইনস্টল), ৫টি টেস্টের সংস্করণ-দাবি ২০→২১ হালনাগাদ।
> `onDowngrade` যোগ করার দরকার হয়নি — sqflite 2.5.12 নিজেই ডাউনগ্রেডে exception ছোড়ে না,
> কেবল সংস্করণ-নাম্বার নামায় (সোর্স-যাচাই করা: `sqflite_common/lib/src/database_mixin.dart`)।
> ফল: `flutter test` = **256 pass · 1 skip · 0 fail**, `flutter analyze` = নতুন কোনো issue নেই।

---

### S5 — পরিচালনার সময় বিঘ্ন নেই (চাহিদা ৫-এর দ্বিতীয় অংশ)

**লক্ষ্য:** ভারী কাজ চললেও UI সাড়া দেয়; ভুল ট্যাপে ঝাঁকুনি/হ্যাং হয় না।

**কাজ**
1. `_healPhotoPaths()` (৪,২৩৮ রো × ফাইল-চেক) — S1-এ ইতিমধ্যে ব্যাকগ্রাউন্ডে যাবে; সেখানে `limit`/batch যোগ করা যাতে প্রতি Oপেনে সব না চেক করে।
2. এক্সপোর্টের ভারী অংশ (XLSX/PDF/ZIP তৈরি) isolate-এ সরানো — `lib/utils/report_pdf.dart`, `lib/services/export_service.dart:296-330`, `admin` নয়; অগ্রগতি + ক্যানসেল (S6)।
3. `notifyListeners()` ঝড় কমানো — `student_provider.dart`-এ ফিল্টার/আপডেটে ব্যাচ করা (প্রতি ট্যাপে একবার)।
4. সব ক্রিয়া-বাটনে `_busy`/`TaskController` গার্ড — ডাবল-ট্যাপে দুইবার কাজ শুরু হবে না (আজ আংশিক: `settings_screen.dart:1104, 1114`, `sync_screen.dart:791`)।
5. কাজ চলাকালীন স্ক্রিন ছেড়ে গেলে (back) কাজ থামবে না বটে, তবে UI-হ্যান্ডেল বন্ধ হবে (mounted-চেক ইতিমধ্যে আছে) — `PopScope` দিয়ে নিশ্চিত করা।

**যাচাই:** profile-mode timeline — ইমপোর্ট/এক্সপোর্ট চলাকালে জ্যাংক ফ্রেম (jank) না থাকা; `flutter test`।

> ✅ **সম্পন্ন (2026-09-29)** — ভারী কাজ আর main-isolate-এ নামিয়ে আনা হয়েছে:
> * **`exportPdfSheet`** — এখন দুই ধাপ: (১) প্রতি ছবির বাইট আলাদা isolate-এ (আগের থেকেই) +
>   প্রগ্রেস/বাতিল-চেক, (২) **PDF বানানো+সেভ সম্পূর্ণ isolate-এ** (`_buildPrintSheetPdf`) — আগে
>   `pw.Document` তৈরি ও `doc.save()` main-isolate-এ চলত (হাজার ছবিতে ফ্রিম জ্যাম)।
> * **`exportStudentsXlsx`** — সারি-তৈরিও এখন isolate-এ (আগে ৪২৩৮ × ২৮ কলাম main-এ)।
> * **`exportMissingCsv`** — CSV টেক্সট isolate-এ।
> * **`exportZip`** — প্রতি ২০ ফাইলে একবার ইভেন্ট-লুপে ছাড়া (`Duration.zero`) +
>   `missing.csv`/`summary.txt`-এর হাজার+ রো আলাদা isolate-এ।
> * **`_healPhotoPaths`** (ফোনে ৪ হাজার+ রো × ফাইল-চেক) — প্রতি ১৫০ জনে একবার
>   ইভেন্ট-লুপে ছাড়া, ফলে ব্যাকগ্রাউন্ডেও UI ফ্রেম আটকে না।
> * **ডাবল-ট্যাপ গার্ড** — `ListScreen._onAppBarAction`-এ ১ সেকেন্ডের ভেতরে দ্বিতীয়
>   চাপ উপেক্ষা (আগে একই স্ক্রিন দুইবার খুলে যেত)।
> * কাজ চলাকালীন back-বাটন — `TaskProgressDialog`-এ `barrierDismissible:false` +
>   `PopScope(canPop:false)` আগে থেকেই আছে (S6)।
> * টেস্ট: `test/export_service_test.dart`-এ ২টি নতুন — (ক) isolate-বিল্ডিত প্রিন্ট-শিট PDF
>   তৈরি ও প্রগ্রেস-হিসাব (done == total), (খ) বাতিলে কোনো PDF ফাইল লেখা হয় না।
> ফল: `flutter test` = **286 pass · 1 skip · 0 fail**, analyze = **0 issue**।
> ⏱ ফোনে DevTools-এ একবার "Performance" মাড় দিয়ে এক্সপোর্ট/খোলা দেখে নিলে ফ্রেম-গ্রাফ নিশ্চিত হবে।

---

### S6 — সর্বত্র "ক্যানসেল" (চাহিদা ৬)

**লক্ষ্য:** যেকোনো দীর্ঘ কাজ (ইমপোর্ট · আপলোড · এক্সপোর্ট · ব্যাকআপ · রিস্টোর · সিঙ্ক · রিসেট) — প্রগ্রেস + **বাতিল**; ভুল ট্যাপে ক্ষতি নেই।

**কাজ**
1. নতুন `lib/utils/task_controller.dart`: `TaskController extends ChangeNotifier` — `label`, `done/total`, `state{idle,running,committing,done,cancelled,failed}`, `cancelRequested`, `cancel()`; `checkpoint()` প্রতিটি লুপে চেক করে `TaskCancelled` ছোড়ে।
2. নতুন `lib/widgets/task_progress_dialog.dart`: বন্ধ-করা যায় না এমন প্রগ্রেস-ডায়ালগ + "বাতিল" বাটন; শেষে সারসংক্ষেপ ("৩৪/১২০ রো বসেছে · বাকি বাতিল")।
3. ক্যানসেল-যোগ্য করার তালিকা ও সীমা:
   | কাজ | ক্যানসেল কোথায় কাজ করবে |
   |---|---|
   | মাস্টার ইমপোর্ট dry-run | isolate-পার্সে প্রতি শিট/ব্যাচে |
   | মাস্টার ইমপোর্ট apply | **শুধু transaction-শুরুর আগে** (শুরু হলে শেষ হতে দেওয়া) |
   | শিক্ষক/স্টাফ ইমপোর্ট | transaction-পূর্বে |
   | JSON/Excel ছাত্র-ইমপোর্ট | পার্সের পরে, লেখার আগে |
   | ফোল্ডার-ইমপোর্ট | প্রতি ছবি (আজ `shouldStop` আছে → কন্ট্রোলারে যুক্ত) |
   | এক্সপোর্ট (PDF/XLSX/ZIP/গ্যালারি) | প্রতি ফাইল; আধা-তৈরি ফাইল মুছে ফেলা |
   | সার্ভার সিঙ্ক (upload/download-all) | প্রতি আইটেম (যা হয়ে গেছে তা থাকবে) |
   | ব্যাকআপ/রিস্টোর | রিস্টোর-এর transaction-পূর্বে |
   | রিসেট | transaction-পূর্বেই কেবল |
4. `async` কাজের প্রতিটি লুপে `checkpoint()` — `student_provider.dart` (bulkImportDocuments, backupAllToGallery, recoverFromGallery, migrateStorageToV2), `sync_service.dart` (আপ/ডাউন লুপ), `export_service.dart`।
5. ক্যানসেলের পর UI: "বাতিল হয়েছে" + কতটা হয়েছে তার সঠিক হিসাব + পুনরায় চালানোর বাটন।

**যাচাই:** নতুন `test/task_controller_test.dart` (cancel → checkpoint থ্রো, state `cancelled`); ম্যানুয়াল: ৫০০ ছবির ফোল্ডার-ইমপোর্ট মাঝপথে বাতিল → অ্যাপ স্থিতিশীল, ডেটা অসংগত নয়।
**ঝুঁকি:** ক্যানসেল-চেক ভুল জায়গায় বসালে আধা-লেখা — তাই "transaction-পূর্বে ক্যানসেল, পরে নয়" নিয়ম কঠোরভাবে মানা।

> ✅ **সম্পন্ন (2026-09-29)** — ক্যানসেল এখন সত্যিই **সব জায়গায়**:
>
> | স্তর | কী যোগ হলো |
> |---|---|
> | কোর | `lib/utils/task_controller.dart` — `TaskController` (label · done/total · state · `cancel()` · `checkpoint()` → `TaskCancelled`) + নিয়ম: `committing()`-এর পরে `cancel()` কিছুই করে না |
> | UI | `lib/widgets/task_progress_dialog.dart` — বন্ধ-করা-যায়-না এমন প্রগ্রেস-ডায়ালগ + **"বাতিল"**; ডেটা-লেখার ধাপে বাটন নিষ্ক্রিয় হয়ে "শেষ হতে দিন..." দেখায়; `TaskRunner.run()` সহায়ক (বাতিল হলে `null` ফেরে + SnackBar) |
> | ইমপোর্ট | মাস্টার-এক্সেল (dry-run + apply) · শিক্ষক-ফাইল · JSON · Excel · রাউন্ড-ট্রিপ · bulk-ডক · ফোল্ডার-ইমপোর্ট |
> | এক্সপোর্ট | ZIP (ফাইল-প্রতি) · PDF প্রিন্ট শিট (ছবি-প্রতি) — বাতিল হলে **আধা-তৈরি ফাইল মুছে ফেলা হয়** (encoder বন্ধ করে) |
> | ব্যাকআপ | পূর্ণ ব্যাকআপ (ফাইল-প্রতি) · রিস্টোর (ডেটা-বদলের ঠিক আগে শেষ চেকপয়েন্ট) |
> | অন্যান্য | গ্যালারি-ব্যাকআপ · গ্যালারি-রিকভারি · স্টোরেজ v2-মাইগ্রেশন · সিঙ্ক "সব ছবি আনুন" (ছবি-প্রতি) · ডেটা-রিসেট |
>
> কারিগরি: প্রোভাইডার/সার্ভিসের লুপগুলোতে ঐচ্ছিক `TaskController? task` প্যারামিটার (পুরনো `onProgress`/`shouldStop` অপরিবর্তিত — কোনো কলার ভাঙেনি)।
> ফোল্ডার-ইমপোর্টের পুরনো ইনলাইন "বাতিল করুন" বোতামটি সরানো হয়েছে — এখন একটাই বাতিল-সূত্র (ডায়ালগ)।
> টেস্ট: `test/task_controller_test.dart` (৭টি) + `test/cancel_wiring_test.dart` (৪টি — বাতিল হলে **ডেটা/ফাইল একটুও বদলায় না**, আধা-তৈরি ZIP পড়ে থাকে না)।
> ফল: `flutter test` = **272 pass · 1 skip · 0 fail**, `flutter analyze` = **No issues found**।
>
> ✅ **S6.1 আপলোড-ক্যানসেল — সম্পন্ন (2026-09-29)**: `syncNow` থেকে `_syncBody` ছাড়া প্রতিটি
> আপলোড-ফাংশনে (`_uploadPending` · `_pushStudentsInChunks` · `_pushTeacherDirectory` ·
> `_uploadTeacherPhotos` · `_uploadTeacherDocs` · `pushDocsFor`) `TaskController? task` প্লাম্ব
> করে **প্রতিটি আইটেম/চাঙ্কের আগে `task?.checkpoint()`** ও প্রগ্রেস-হিসাব বসানো হয়েছে; সিঙ্ক-স্ক্রিনে
> `TaskRunner`-এর ডায়ালগে **"বাতিল"** বাটন এসেছে (`_runSync`)। যা আপলোড হয়ে গেছে তা থেকে যায় —
> পরের সিঙ্কে বাকিটা যাবে। রক্ষক-টেস্ট: `test/sync_cancel_wiring_test.dart` (৩টি — প্রতিটি লুপে
> চেক আছে, সব কল-সাইটে `task` পৌঁছে, UI-তে ডায়ালগ আছে)।
>
> ⏳ **এখনো বাকি:** কেবল XLSX/CSV এক্সপোর্ট — একবারে তৈরি হওয়ায় (S5-এ ইতিমধ্যে
> isolate-ি, তাই UI ফ্রিম ফাঁকা) **মাঝপথে বাতিল নেই**; এখানে বাতিল-বাটন দেখানো হয়নি (কাজ না-করা
> মিথ্যা বাটনের চেয়ে ভালো)। চাইলে ভবিষ্যতে চাপ-ব্যাচ ভাগ করে দেওয়া যাবে।
> ফল: `flutter test` = **289 pass · 1 skip · 0 fail**, analyze = **0 issue**।

---

## ৪. ফেজ-ক্রম ও নির্ভরতা

```
S4 (আপডেট-সেফটি · টেস্ট)  ─┐  (আগে করলে নিরাপদ ভিত্তি)
                            ├─→ S1 (দ্রুত ওপেন) ─→ S5 (বিঘ্নহীন)
S6 (TaskController)         ─┘        │
                                      ├─→ S2 (রিসেট — S1/S6-এর উপর দাঁড়ায়)
                                      └─→ S3 (ছাত্র+শিক্ষক ইমপোর্ট — S1/S6 + রিপোর্ট UI)
```

**প্রস্তাবিত বাস্তবায়ন-ক্রম:** `S4 → S1 → S6 → S2 → S3 → S5`
(কারণ: S4 নিঃশব্দে-নিরাপদ; S1+S6 পরের সব কাজের ভিত্তি — প্রতি প্রগ্রেস/ক্যানসেল UI এক জায়গায়; S5 শেষে বসিয়ে পারফরম্যান্স মাপা যায়।)

প্রতিটি ফেজ = একটি আলাদা কমিট + `pubspec.yaml` build +1 + সংক্ষিপ্ত রিপোর্ট।

---

## ৫. টেস্ট ও QA

**নতুন টেস্ট**
| ফাইল | কী প্রমাণ করে |
|---|---|
| `test/upgrade_photo_safety_test.dart` | v20 → v21 আপডেটে ছবি/ডক/পাঠ অপরিবর্তিত |
| `test/reset_scope_test.dart` | তিনটি ResetScope-এ ঠিক কোন টেবিল/ফাইল মুছে, কোনটা টেকে |
| `test/master_import_teachers_test.dart` | Teachers/Staff শিট পড়া + শিক্ষকের ছবি অটুট |
| `test/task_controller_test.dart` | cancel → checkpoint থ্রো/state, প্রগ্রেস-হিসাব |

**বিদ্যমান টেস্ট যেগুলো ভাঙা যাবে না:** `multi_madrasa_test.dart`, `master_import_test.dart`, `document_db_test.dart`, `teacher_photo_test.dart`, `phase3_tuning_test.dart` — প্রতিটি ফেজের পরে `flutter test`।

**প্রতি ফেজে আবশ্যক:** `flutter analyze` (নতুন issue শূন্য) → `flutter test` (সব pass) → `QA_CHECKLIST.md`-এ নতুন সেকশন (হাতে টেস্টের ধাপ)।

**ডিভাইস-যাচাই (প্রতি ফেজে):**
- ফ্রেশ ইনস্টল: খোলার গতি (stopwatch) + স্পিনার নেই
- আপডেট ইনস্টল (পুরনো APK-র উপর নতুন): ছবি/ডক গণনা আগে-পরে সমান
- নতুন মাদ্রাসা: রিসেট → ওনবোর্ডিং → মাস্টার এক্সেল → তালিকা+শিক্ষক
- যেকোনো দীর্ঘ কাজ: প্রগ্রেস + বাতিল কাজ করে

---

## ৬. আমার নেওয়া অনুমান (ভুল হলে বলুন)

1. "ফিল্টভাবে ওপেন" = **দ্রুত/স্মুথ** (স্পিনার-বিহীন) — ৫ নম্বরের সাথে একই লক্ষ্য ধরা হয়েছে।
2. রিসেটের ডিফল্ট = **তালিকা + শিক্ষক + ডক-রেকর্ড মুছে, ডিস্কের ছবি-ফাইল রাখে**; "ছবিও মুছুন" আলাদা চেকবক্স।
3. রিসেটের পর = **ওনবোর্ডিং স্ক্রিন** (নতুন মাদ্রাসার স্বাভাবিক পথ), বান্ডেল ডেমো নয়।
4. বান্ডেল ডেটা (`assets/Data_basic.json` + ২টি xlsx) APK-এ **থাকবে** (ডেমো-বাটনের জন্য), তবে নিজে থেকে কখনো সিড করবে না — v19 নীতি বহাল।
5. "টিচার ইত্যাদি" = `Teachers` (শ্রেণি-ভিত্তিক) + `Staff` (প্রাতিষ্ঠানিক UID/পদবি) — দুই শিটই মাস্টার-ফাইলে যুক্ত হবে।

---

## ৭. ডোড (সাফল্যের মানদণ্ড)

- [x] ফ্রেশ খোলা: কোনো পূর্ণ-স্ক্রিন স্পিনার নেই; তালিকা ≤ ৫০০ms-এ দৃশ্যমান *(কোড-সিদ্ধ ✅ — ডিভাইসে একবার মিলিয়ে নিন)*
- [ ] আপডেটের পর ছবি/ডক গণনা অপরিবর্তিত (টেস্টে প্রমাণিত) *(✅ `test/upgrade_photo_safety_test.dart`)*
- [ ] নতুন মাদ্রাসা: সেটিংস → রিসেট → ওনবোর্ডিং → এক এক্সেল থেকে ছাত্র+শিক্ষক+স্টাফ *(✅ কোড+টেস্ট — ফোনে একবার দেখে নিন)*
- [ ] যেকোনো দীর্ঘ কাজে প্রগ্রেস + বাতিল; বাতিলের পর ডেটা অসংগত নয় *(✅ কোড+টেস্ট — ফোনে একবার দেখে নিন)*
- [ ] `flutter analyze` ০ issue · `flutter test` সব pass · সংকল্পমূলক কমিট-বার্তা
- [ ] `QA_CHECKLIST.md` ও `README.md` হালনাগাদ

---

## ৮. রোলআউট

- সোর্স-নিয়ন্ত্রণ: `server/`-ই একক উৎস (root `api/` · `admin/` ডিপ্লয়-কপি — `tool/deploy-server.ps1`)। এই কাজগুলো পুরোপুরি `lib/`-এ, তাই সার্ভারে কিছু বদলাবে না।
- প্রতিটি ফেজের পর: `flutter build apk --split-per-abi` → `updates/dakhila-camera-latest.apk` কপি (S4-এর আপডেট-পরীক্ষার জন্য দরকার)।
- শেষে: `increment_build_number.ps1` + APK রিলিজ + `README-V2.md`/`FUTURE_PLAN.md` হালনাগাদ।

### ৮.১ বিল্ড-স্বয়ংক্রিয়তা (S4.1 — সম্পন্ন 2026-09-29)

আগে: রুটের `build_*.bat` শুধু **বিল্ড নম্বর** +1 করত; সরাসরি `flutter build apk` বা IDE-বিল্ডে **কিছুই বাড়ত না**;
version-name (`2.1.1`) কখনোই স্বয়ংক্রিয় ছিল না।

এখন:
| ফাইল | কাজ |
|---|---|
| `tool/build-apk.ps1` | একটিই বিল্ড-স্ক্রিপ্ট — build+1 (ডিফল্ট), `-VersionBump patch/minor/major`, `-Universal`, `-Trial -TrialDays`, `-NoBump`, `-SkipClean`, `-NoDeploy`, `-DryRun`; বিল্ডের পর `updates/` + `server/updates/`-এ কপি ও `.apk_hash.json` বাতিল |
| `.vscode/tasks.json` | `Ctrl+Shift+B` → ৭টি বিল্ড-টাস্ক + ৩টি যাচাই-টাস্ক (সব বিল্ড-টাস্ক auto-increment) |
| `BUILD_APK.md` | কোন পথে নম্বর বাড়ে/বাড়ে না — স্পষ্ট টেবিল + উদাহরণ |

sandbox-যাচাই (আসল pubspec স্পর্শ না করে): `2.1.1+46 → 2.1.1+47` (ডিফল্ট) → `2.1.2+48` (`-VersionBump patch`)
→ `2.1.2+49` (`-Universal -Trial -TrialDays 30`) → `2.1.2+49` (`-NoBump`); কমান্ড-প্রিভিউ:
`flutter build apk --release --build-number=49 --build-name=2.1.2 --dart-define=TRIAL_DAYS=30`।
pwsh 7 ও Windows PowerShell 5.1 — দুটোতেই চলে (স্ক্রিপ্ট UTF-8 **BOM**-সহ লেখা, নইলে 5.1 বাংলা ম্ল্যাঞ্জড করে)।

### ৮.২ অপ্রয়োজনীয় অংশ পরিষ্কার (S4.2 — সম্পন্ন)

`flutter analyze` = **No issues found!** (আগে ৮টি) —
`test/device_info_test.dart` (অব্যবহৃত import), `test/master_import_test.dart` (`library;` + অপ্রয়োজনীয় cascade),
`test/multi_madrasa_test.dart` (`library;`), `tool/build_php_translit.dart` (package-import + `const` + `print`→`stdout.writeln`)।
পূর্ণ স্যুট: **256 pass · 1 skip · 0 fail**।

---




