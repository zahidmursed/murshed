import 'dart:isolate';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import '../models/document.dart';
import '../models/case_note.dart';
import '../models/forik_stat.dart';
import '../models/student.dart';
import '../models/teacher.dart';
import '../models/teacher_document.dart';
import '../services/teacher_directory.dart';
import '../utils/task_controller.dart';
/// `app_meta` টেবিলের কী-সংজ্ঞা (v19)।
///
/// অ্যাপ এখন "যেকোনো মাদ্রাসার" হওয়ায় বান্ডেল করা কোনো প্রতিষ্ঠানের ডেটা
/// নিজে থেকে ঢোকানো হয় না — কে কী ইম্পোর্ট করেছে, প্রতিষ্ঠানের পরিচয় কী,
/// প্রথমবার সেটআপ হয়েছে কি না — সব এই key-value টেবিলে থাকে।
class MetaKeys {
  MetaKeys._();

  /// ডেটা কোথা থেকে এসেছে: `none` | `bundled` | `imported`
  static const String dataSource = 'data_source';

  /// প্রথমবার ওনবোর্ডিং সম্পন্ন হয়েছে কি না (`1`/`0`)
  static const String onboardingDone = 'onboarding_done';

  /// শেষবারের মাস্টার-ফাইল ইমপোর্টের ISO-সময়
  static const String masterImportedAt = 'master_imported_at';

  /// শেষবার ইমপোর্ট করা ফাইলের নাম (সমস্যা হলে কোন ফাইল ছিল বোঝার জন্য)
  static const String masterImportedFile = 'master_imported_file';

  /// শেষবার যে স্কিমা-সংস্করণে অ্যাপ চলেছে (ডায়াগনস্টিক)।
  ///
  /// আপডেটের পর সাপোর্টে বোঝা সহজ হয় "কোন সংস্করণে চলছি" — কোনো আচরণ এই
  /// কী-এর উপর নির্ভর করে না, তাই ভুল/পুরনো মান থাকলেও ক্ষতি নেই।
  static const String lastVersionSeen = 'last_version_seen';

  // --- প্রতিষ্ঠানের পরিচয় (Institute শিট) ---
  static const String instituteName = 'institute_name';
  static const String instituteNameEn = 'institute_name_en';
  static const String instituteCode = 'institute_code';
  static const String instituteAddress = 'institute_address';
  static const String institutePhone = 'institute_phone';
  static const String principalName = 'principal_name';
  static const String academicSession = 'academic_session';

  /// প্রতিষ্ঠান-সংক্রান্ত সব কী (মাস্টার-ফাইল এক্সপোর্টে ব্যবহার হয়)।
  static const List<String> instituteKeys = [
    instituteName,
    instituteNameEn,
    instituteCode,
    instituteAddress,
    institutePhone,
    principalName,
    academicSession,
  ];
}

/// রিসেটের স্তর (S2) — কতটা মুছবে।
///
/// * `listsOnly` — শুধু তালিকা/ডক-রেকর্ড (ছবি ফাইল ডিস্কে থাকে)
/// * `freshMadrasa` — নতুন মাদ্রাসার জন্য: উপরের সব + সিঙ্ক-ইতিহাস/ক্যাশ/
///   ক্লাস-সংজ্ঞা/প্রতিষ্ঠান-পরিচয় ⇒ ওনবোর্ডিং আবার দেখাবে
/// * `everything` — সব কিছু (+ প্রিফস; ছবি-ফাইল আলাদা চেকবক্সে)
enum ResetScope { listsOnly, freshMadrasa, everything }

/// ডেটার উৎসের অবস্থা (app_meta.data_source-এর মান)।
class DataSource {
  DataSource._();

  /// কিছু ইম্পোর্ট হয়নি — ফ্রেশ ইনস্টল, ওনবোর্ডিং বাকি।
  static const String none = 'none';

  /// অ্যাপের সাথে আসা ডেমো/বাণ্ডেল তথ্য (শুধু ডেভেলপমেন্ট ও মালিক-মাদ্রাসা)।
  static const String bundled = 'bundled';

  /// ব্যবহারকারীর নিজের এক্সেল ফাইল থেকে আসা (সত্যিকারের অবস্থা)।
  static const String imported = 'imported';
}



/// replaceAllStudents()-এর ফল-রিপোর্ট (Phase 1 H2 collision-গার্ড)।
class ReplaceReport {
  /// ইমপোর্ট হওয়া রেকর্ড সংখ্যা (replaceAllStudents শেষে সেট হয়)।
  int imported = 0;

  /// দাখিলা একই কিন্তু বছর-জোড়া (dakhila_year|exam_year) ভিন্ন — এই
  /// দাখিলাগুলোর পুরনো ছবি/সম্পাদনা/ডক নতুন ছাত্রের নামে বসেনি।
  /// UI-তে ইউজারকে দেখানো হয় যেন নতুন ব্যাচের এই ছাত্রদের ছবি নতুন করে তোলা হয়।
  final List<String> collisions = <String>[];
}

/// সার্ভারের তালিকা বসানোর ফল (S2 pull)।
class StudentApplyStats {
  /// নতুন দাখিলা — এই ফোনে ছিল না।
  int added = 0;

  /// সার্ভারের মান বসানো হলো — হয় লোকালে সম্পাদনা ছিল না, নয়তো
  /// is_edited=1 হলেও **ফলাফল-কলাম** (avg_num_*) বদলে গেছে।
  int updated = 0;

  /// শিক্ষক নিজে সম্পাদনা করেছিলেন (is_edited=1) এবং ফলাফলেও কিছু বদলায়নি —
  /// কেন্দ্রীয় মান চাপানো হলো না, শুধু synced_at হালনাগাদ।
  int conflicts = 0;

  /// সার্ভারে soft-delete (deleted_at) → এই ফোনের তালিকা থেকেও বাদ।
  int deactivated = 0;

  int get total => added + updated + conflicts + deactivated;
}

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();

  /// চলমান DB স্কিমা-সংস্করণ (`openDatabase(version:)`)।
  ///
  /// ⚠️ এটি বাড়ালে `_upgradeDB`-এ নতুন একটি `_upgradeToV<N>` যোগ করতে হবে।
  /// সাধারণত মাইগ্রেশন কোনো ডেটা/ফাইল মুছে না (আপডেট-সেফটি চুক্তি); একমাত্র
  /// ব্যতিক্রম — সম্পূর্ণ বাদ-দেওয়া মডিউলের অবশিষ্ট টেবিল (v31: হিসাব acc_*)।
  static const int schemaVersion = 32;

  static Database? _database;
  DatabaseHelper._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('dakhila.db');
    return _database!;
  }

  /// ব্যাকআপ/রিস্টোরের জন্য — DB বন্ধ (পরের অ্যাক্সেসে স্বয়ংক্রিয়ভাবে
  /// আবার খোলা হবে)।
  Future<void> close() async {
    final db = _database;
    _database = null;
    if (db != null) {
      // SQLite-এর সুপারিশ: কানেকশন বন্ধ করার আগে `PRAGMA optimize` — যে
      // টেবিল/ইনডেক্সগুলো কোয়েরিতে ব্যবহৃত হলো, কেবল সেগুলোর পরিসংখ্যান
      // (sqlite_stat1) দরকারমতো হালনাগাদ করে, যাতে প্ল্যানার নতুন ইনডেক্স
      // (যেমন idx_students_class_forik) সত্যিই বেছে নেয়। ব্যর্থ হলেও
      // বন্ধ করা আটকাবে না (পুরনো SQLite-এ অজানা pragma উপেক্ষিত হয়)।
      await _optimize(db);
    }
    await db?.close();
  }

  /// `PRAGMA optimize` — কোয়েরি-প্ল্যানারের পরিসংখ্যান হালনাগাদ
  /// (SQLite 3.18+, Android 9+)। রো ফেরত দিতে পারে, তাই `execute` নয় —
  /// `rawQuery`; আর ব্যর্থতা কখনোই কলারের কাজ আটকাবে না।
  Future _optimize(Database db) async {
    try {
      await db.rawQuery('PRAGMA optimize');
    } catch (e) {
      debugPrint('PRAGMA optimize skipped: $e');
    }
  }

  /// চলমান DB ফাইল-পাথ (ব্যাকআপ/রিস্টোরের জন্য)।
  Future<String> databaseFilePath() async =>
      join(await getDatabasesPath(), 'dakhila.db');

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);
    return await openDatabase(
      path,
      version: schemaVersion,
      onCreate: _createDB,
      onUpgrade: _upgradeDB,
      onConfigure: _configureDatabase,
    );
  }

  /// কানেকশন-লেভেল PRAGMA — `onConfigure` খোলার একেবারে শুরুতে (কোনো
  /// ট্রানজেকশনের বাইরে) একবার চলে, তাই এটাই WAL-জাতীয় সেটিংয়ের সঠিক জায়গা।
  ///
  /// * `foreign_keys = ON` — schema-তে `documents → students ON DELETE
  ///   CASCADE` লেখা থাকলেও এই pragma ছাড়া SQLite সেটা প্রয়োগ করে না; ফলে
  ///   students মুছলে documents rows অনাথ (orphan) হয়ে পড়ে থাকত।
  /// * `journal_mode = WAL` — পড়া ও লেখা পাশাপাশি চলে (UI-থ্রেড ব্লক কমে) ও
  ///   commit অনেক হালকা হয় (ext4-এ ~৪x দ্রুত লেখা)। Android 9+ (API 28+)
  ///   framework নিজেই compatibility-WAL চালু করে, কিন্তু পুরনো ডিভাইসে
  ///   (API ≤ 27) ডিফল্টে rollback-journal থাকে — তাই স্পষ্টভাবে সেট করা দরকার।
  ///   ব্যাকআপের আগে `BackupService` নিজেই `wal_checkpoint(TRUNCATE)` করে, আর
  ///   রিস্টোরে `-wal/-shm` ফাইলও স্ন্যাপশট করে সরানো হয় (তাই WAL নিরাপদ)।
  /// * `synchronous = NORMAL` — WAL-এর সঙ্গেই SQLite-প্রস্তাবিত: অ্যাপ/সিস্টেম
  ///   ক্র্যাশে কমিট করা ডেটা অটুট থাকে (কেবল OS/power-loss-এ শেষ ট্রানজেকশন
  ///   হারাতে পারে), বদলে প্রতি commit-এ fsync কমে → ১,৫০০+ রো-র ব্যাচ-ইমপোর্ট
  ///   বহুগুণ দ্রুত। ⚠️ rollback-journal-এ NORMAL দুর্নীতির ঝুঁকি বাড়ায়, তাই
  ///   WAL সত্যিই চালু হয়েছে কি না মিলিয়ে দেখে তবেই এটা বসানো হয়।
  ///
  /// ⚠️ `PRAGMA journal_mode` কখনো `db.execute()` দিয়ে চালাবেন না — Android-এ
  /// ওটা প্রায়ই exception ছোড়ে ("Queries can be performed using SQLiteDatabase
  /// query or rawQuery methods only", sqflite issue #929)। `rawQuery` দুটো
  /// প্ল্যাটফর্মেই (Android + ffi) নিরাপদ।
  Future<void> _configureDatabase(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
    try {
      final rows = await db.rawQuery('PRAGMA journal_mode = WAL');
      final mode = rows.isEmpty || rows.first.values.first == null
          ? ''
          : '${rows.first.values.first}'.toLowerCase();
      if (mode == 'wal') {
        await db.execute('PRAGMA synchronous = NORMAL');
      } else {
        // কিছু স্টোরেজ/ডিভাইসে WAL সম্ভব নয় — তখন নিরাপদ ডিফল্টই থাকুক
        debugPrint('WAL চালু হলো না (journal_mode=$mode) — synchronous অপরিবর্তিত');
      }
    } catch (e) {
      debugPrint('PRAGMA journal_mode=WAL ব্যর্থ: $e');
    }
  }

  Future _createDB(Database db, int version) async {
    await db.execute('''
    CREATE TABLE students(
      dakhila TEXT PRIMARY KEY,
      stu_name TEXT,
      class_name TEXT,
      forik_no TEXT,
      father_name TEXT,
      guardian_mobile TEXT,
      dakhila_year TEXT,
      class_level TEXT,
      marhala TEXT,
      exam_year TEXT,
      mother_name TEXT,
      birth_date TEXT,
      birth_certificate_no TEXT,
      stu_name_en TEXT,
      stu_name_ar TEXT,
      father_name_en TEXT,
      father_name_ar TEXT,
      mother_name_en TEXT,
      mother_name_ar TEXT,
      is_edited INTEGER DEFAULT 0,
      avg_num_month TEXT,
      avg_num_1st TEXT,
      avg_num_2nd TEXT,
      avg_num_final TEXT,
      address_vill TEXT,
      address_po TEXT,
      address_ps TEXT,
      address_dist TEXT,
      image_path TEXT,
      is_captured INTEGER DEFAULT 0,
      total_docs INTEGER DEFAULT 0,
      -- v30: সার্ভার-কর্তৃত্বের ছাত্র-স্ট্যাটাস (admin অন/অফ)
      status TEXT NOT NULL DEFAULT 'active',
      status_date TEXT,
      status_note TEXT
    )
    ''');
    await _createIndexes(db);
    await _createDocumentsTable(db);
    await _createTeachersTable(db);
    await _createTeacherDocsTable(db);
    await _createCaseNotesTable(db);
    await _createNameCacheTable(db);
    // v13: ক্লাউড-সিঙ্ক কলাম + cloud_docs/sync_log টেবিল (ফ্রেশ ইনস্টলেও)
    await _upgradeToV13(db);
    // v19: মাল্টি-মাদ্রাসা ভিত্তি — পরিচয় টেবিল তৈরি, কিন্তু কোনো তথ্য ঢোকে না।
    //
    // ⚠️ **ফ্রেশ ইনস্টলে আর বান্ডেল করা কোনো মাদ্রাসার ছাত্র/শিক্ষক তালিকা
    // সিড হয় না।** নয়তো অন্য মাদ্রাসার নাম-মোবাইল-ছবি ভুল ফোনে ঢুকে যেত।
    // এখন ফ্রেশ ইনস্টল খালি থাকে → ওনবোর্ডিং স্ক্রিনে ব্যবহারকারী নিজের
    // মাদ্রাসার এক্সেল ফাইল ইম্পোর্ট করে (বা চাইলে ডেমো তথ্য লোড করে)।
    await _createAppMetaTable(db);
    await _putMeta(db, MetaKeys.dataSource, DataSource.none);
    await _putMeta(db, MetaKeys.onboardingDone, '0');
    // v20: ক্লাস-সংজ্ঞা টেবিল (খালি — মাস্টার ফাইল থেকে ভরবে)
    await _createClassDefsTable(db);
    // v22: চ্যাট (P১) — টেবিল তৈরি হয়, কোনো তথ্য ঢোকে না
    await _createChatTables(db);
    // v27: অ্যাপ-হাজিরা (ধাপ ১) — টেবিল তৈরি হয়, কোনো তথ্য ঢোকে না
    await _createAttendanceTables(db);
    // v32: হিসাব (অ্যাপ) — অফলাইন-কিউ + সার্ভার-ক্যাশ, কোনো তথ্য ঢোকে না
    await _createAccountsTables(db);
    // v21: ডায়াগনস্টিক — কোন সংস্করণে তৈরি হলো (কোনো আচরণ বদলায় না)
    await _putMeta(db, MetaKeys.lastVersionSeen, '$version');
  }

  /// ক্লাস-সংজ্ঞা টেবিল — ক্লাস-সাজানোর ক্রম ফাইল-নির্ভর করে।
  Future _createClassDefsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS class_defs(
        class_name   TEXT PRIMARY KEY,
        display_name TEXT,
        level        INTEGER,
        is_active    INTEGER DEFAULT 1,
        sort_hint    TEXT
      )
    ''');
  }

  /// পুরনো DB-কে নতুন স্কিমায় তুলে আনার চেইন (`onUpgrade`)।
  ///
  /// ## 🔒 আপডেট-সেফটি চুক্তি (অলঙ্ঘনীয়)
  ///
  /// অ্যাপ আপডেট করলে ব্যবহারকারীর **ছবি, ডকুমেন্ট ও তথ্য চিরকালীন অটুট** থাকবে:
  /// * কোনো `_upgradeToV*` কেবল **যোগ** করতে পারে (কলাম/টেবিল/ইনডেক্স) —
  ///   `DELETE` / `DROP` / টেবিল-রিক্রিয়েট কখনো নয়।
  /// * `students` · `documents` · `teachers` · `teacher_docs` · `case_notes` ·
  ///   `cloud_docs`-এর কোনো রো, এবং ডিস্কের ছবি/ডক-ফাইল কখনো মোছা যাবে না।
  /// * `onboarding_done` আপডেটে কখনো `'0'` করা যাবে না — নইলে তথ্য থাকা সত্ত্বেও
  ///   পুরনো ব্যবহারকারী হঠাৎ ওনবোর্ডিং স্ক্রিনে গিয়ে পড়বেন (`_upgradeToV19`-এর
  ///   নীতি)।
  ///
  /// রক্ষক-টেস্ট: `test/upgrade_photo_safety_test.dart`।
  Future _upgradeDB(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      // ফরিক ফিল্টার/সার্চ দ্রুত করতে index
      await _createIndexes(db);
    }
    if (oldVersion < 4) {
      await _upgradeToV4(db);
    }
    if (oldVersion < 5) {
      await _upgradeToV5(db);
    }
    if (oldVersion < 6) {
      await _upgradeToV6(db);
    }
    if (oldVersion < 7) {
      await _upgradeToV7(db);
    }
    if (oldVersion < 8) {
      await _upgradeToV8(db);
    }
    if (oldVersion < 9) {
      await _upgradeToV9(db);
    }
    if (oldVersion < 10) {
      await _upgradeToV10(db);
    }
    if (oldVersion < 11) {
      await _upgradeToV11(db);
    }
    if (oldVersion < 12) {
      await _upgradeToV12(db);
    }
    if (oldVersion < 13) {
      await _upgradeToV13(db);
    }
    if (oldVersion < 14) {
      await _upgradeToV14(db);
    }
    if (oldVersion < 15) {
      await _upgradeToV15(db);
    }
    if (oldVersion < 16) {
      await _upgradeToV16(db);
    }
    if (oldVersion < 17) {
      await _upgradeToV17(db);
    }
    if (oldVersion < 18) {
      await _upgradeToV18(db);
    }
    if (oldVersion < 19) {
      await _upgradeToV19(db);
    }
    if (oldVersion < 20) {
      await _upgradeToV20(db);
    }
    if (oldVersion < 21) {
      await _upgradeToV21(db);
    }
    if (oldVersion < 22) {
      await _upgradeToV22(db);
    }
    if (oldVersion < 23) {
      await _upgradeToV23(db);
    }
    if (oldVersion < 24) {
      await _upgradeToV24(db);
    }
    if (oldVersion < 25) {
      await _upgradeToV25(db);
    }
    if (oldVersion < 26) {
      await _upgradeToV26(db);
    }
    if (oldVersion < 27) {
      await _upgradeToV27(db);
    }
    if (oldVersion < 28) {
      await _upgradeToV28(db);
    }
    if (oldVersion < 29) {
      await _upgradeToV29(db);
    }
    if (oldVersion < 30) {
      await _upgradeToV30(db);
    }
    if (oldVersion < 31) {
      await _upgradeToV31(db);
    }
    if (oldVersion < 32) {
      await _upgradeToV32(db);
    }
  }

  /// v21 → v22: **চ্যাট (P১)** — লোকাল ফার্স্ট-স্টোরের ৪টি টেবিল।
  ///
  /// সার্ভার-স্কিমার (`server/schema.sql` ১২–১৫) প্রতিচ্ছবি, আর দুটি লোকাল-ONLY
  /// কলাম আছে যা সার্ভারে নেই:
  ///  * `pending` — পাঠানো-হয়নি (অফলাইন কিউ); `server_seq = 0` যতক্ষণ না সার্ভার
  ///    seq না দেয়। সার্ভার-পাঠানো বার্তা `pending=0, server_seq>0`।
  ///  * `send_error` — ব্যর্থতার কারণ (UI-তে "আবার পাঠান" দেখানোর জন্য)।
  ///
  /// ⚠️ আপডেট-সেফটি চুক্তি: কেবল `CREATE TABLE IF NOT EXISTS` — কোনো পুরোনো
  /// টেবিল/রো/ফাইল ছোঁয়া হয় না।
  Future _upgradeToV22(Database db) async {
    await _createChatTables(db);
    // v21-এর নীতিই অনুসরণ: "আমি কোন স্কিমা-সংস্করণে চলছি" মেটায় লেখা থাকে
    await _putMeta(db, MetaKeys.lastVersionSeen, '22');
    await _optimize(db);
  }

  /// v22 → v23: **অফলাইন-কিউর ব্যাকঅফ (ধাপ ৩)** — `attempts` + `next_retry_at`।
  ///
  /// আগে প্রতি টিকে (ws-নোটিশ/৪ সে. পোল) সব pending বার্তা আবার পাঠানোর
  /// চেষ্টা হতো, আর ব্যর্থ হলেও সময়ের সাথে চেষ্টা কমত না — দুর্বল নেটওয়ার্কে
  /// ব্যাটারি/ব্যাটারি-ড্রেইন ও অসীম রিট্রাই। এখন: ১ → ৫ → ১৫ → ৬০ → ৩০০ সে.
  /// ব্যাকঅফ, সর্বোচ্চ ১০ চেষ্টার পর স্থায়ী ব্যাজ ("আবার পাঠান" বোতাম থাকে)।
  ///
  /// ⚠️ আপডেট-সেফটি চুক্তি: কেবল `ALTER TABLE ADD COLUMN` + ইনডেক্স — কিছুই
  /// মোছা/বদলানো হয় না, তাই পুরোনো ইনস্টলেও কিউ-এর বার্তা অক্ষত থাকে।
  Future _upgradeToV23(Database db) async {
    await _createChatTables(db);          // নতুন টেবিল না-থাকলে বানাবে, থাকলে চুপ
    final cols = await db.rawQuery('PRAGMA table_info(chat_messages)');
    final has = {for (final c in cols) '${c['name']}'};
    if (!has.contains('attempts')) {
      await db.execute(
          'ALTER TABLE chat_messages ADD COLUMN attempts INTEGER NOT NULL DEFAULT 0');
    }
    if (!has.contains('next_retry_at')) {
      await db.execute('ALTER TABLE chat_messages ADD COLUMN next_retry_at TEXT');
    }
    final cc = await db.rawQuery('PRAGMA table_info(chat_conversations)');
    final cnames = {for (final c in cc) '${c['name']}'};
    if (!cnames.contains('peer_read')) {
      await db.execute(
          'ALTER TABLE chat_conversations ADD COLUMN peer_read INTEGER NOT NULL DEFAULT 0');
    }
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_chat_msg_retry
        ON chat_messages(pending, next_retry_at)
    ''');
    await _putMeta(db, MetaKeys.lastVersionSeen, '23');
  }

  /// v23 → v24: **চ্যাটের ফাইল (P৭)** — `chat_messages.attachment_json`।
  ///
  /// সার্ভারে ফাইলটির পুরো অবস্থা (`attachments` টেবিল: state/chunk_count/sha256)
  /// আছে; ফোনে শুধু বার্তার জন্য প্রযোজ্য অংশটুকু দরকার — id/নাম/মাইম/সাইজ + দুটি
  /// লোকাল-ONLY তথ্য (ফোনের পথ `local`, কত টুকরো গেছে `uploaded`), যাতে
  /// অ্যাপ রিস্টার্ট/নেট-বিচ্ছিন্ন হলেও আপলোদ **একই attachment_id থেকে
  /// বাকি টুকরো দিয়ে আবার চালু** করা যায়।
  ///
  /// ⚠️ আপডেট-সেফটি চুক্তি: কেবল `ALTER TABLE ADD COLUMN` — পুরোনো বার্তা
  /// অক্ষত, JSON কলাম NULL থাকলে আগের মতোই সাধারণ টেক্সট-বার্তা।
  Future _upgradeToV24(Database db) async {
    await _createChatTables(db);
    final cols = await db.rawQuery('PRAGMA table_info(chat_messages)');
    final has = {for (final c in cols) '${c['name']}'};
    if (!has.contains('attachment_json')) {
      await db.execute(
          'ALTER TABLE chat_messages ADD COLUMN attachment_json TEXT');
    }
    if (!has.contains('attachment_name')) {
      await db.execute(
          'ALTER TABLE chat_messages ADD COLUMN attachment_name TEXT');
    }
    await _putMeta(db, MetaKeys.lastVersionSeen, '24');
  }

  /// v24 → v25: **বার্তা-কন্ট্রোল (ধাপ ৩)** — দুটি লোকাল-প্রতিচ্ছবি কলাম।
  ///
  ///  * `edited` — সার্ভারের `messages.edited_at` বসেছে কি না (UI-তে "সংশোধিত")।
  ///  * `hidden_at` — **"শুধু এই ফোনে লুকানো"** (`messages_delete.php mode=mine`)।
  ///    সার্ভারে বার্তা অক্ষত থাকে, তাই লোকালে চিহ্ন না-দিলে পরের পুলেই আবার
  ///    ফিরে আসত। `saveMessages`-এর `INSERT OR REPLACE` এই মানটা **ধরে রাখে**
  ///    (COALESCE-subselect), নাহলে এক-বার্তা-লুকানো প্রতি সিঙ্কে মুছে যেত।
  ///
  /// আপডেট-সেফটি চুক্তি আগের মতোই: কেবল `ALTER TABLE ADD COLUMN` (DEFAULT 0 /
  /// NULL), পুরোনো বার্তা অক্ষত; কলাম না-পড়া পুরোনো সংস্করণেও DB খোলে।
  Future _upgradeToV25(Database db) async {
    await _createChatTables(db);
    final cols = await db.rawQuery('PRAGMA table_info(chat_messages)');
    final has = {for (final c in cols) '${c['name']}'};
    if (!has.contains('edited')) {
      await db.execute(
          'ALTER TABLE chat_messages ADD COLUMN edited INTEGER NOT NULL DEFAULT 0');
    }
    if (!has.contains('hidden_at')) {
      await db.execute('ALTER TABLE chat_messages ADD COLUMN hidden_at TEXT');
    }
    await _putMeta(db, MetaKeys.lastVersionSeen, '25');
  }

  /// v25 → v26: **ডক-আপলোডের কারণ ও ব্যাকঅফ**।
  ///
  /// আগে ব্যর্থ ডক শুধু `sync_state='failed'` হতো — কেন ব্যর্থ (ফাইল নেই /
  /// সার্ভারে দাখিলা নেই / সার্ভার ত্রুটি) কোথাও লেখা থাকত না, আর প্রতিটি
  /// সিঙ্কে একই ডক আবার চেষ্টা হতো। এখন:
  /// * `sync_error_code` — মেশিন-পাঠ্য কারণ (`FILE_MISSING`, `NO_STUDENT`, …)
  /// * `sync_error` — ইউজারকে দেখানোর কারণ
  /// * `sync_attempts` — কতবার চেষ্টা হয়েছে
  /// * `next_retry_at` — পরের চেষ্টার সময় (ব্যাকঅফ; ভবিষ্যৎ হলে কিউ এড়ায়)
  ///
  /// ⚠️ আপডেট-সেফটি চুক্তি: কেবল `ALTER TABLE ADD COLUMN` + ইনডেক্স।
  ///
  /// `documents` টেবিল না-থাকা পুরোনো/আংশিক ইনস্টলেও চলে — আগে CREATE IF NOT
  /// EXISTS (নতুন কলামসহ, খালি টেবিল) বানিয়ে নেওয়া হয়; থাকলে কিছুই হয় না।
  Future _upgradeToV26(Database db) async {
    // টেবিলই না-থাকলে (আংশিক ইনস্টল) নতুন স্কিমায় বানাও — কলাম+ইনডেক্সসহ।
    // টেবিল থাকলে এখানে কিছুই হয় না, তাই নিচের ALTER-গুলোই কাজ করে
    // (আগে বানাতে গেলে পুরোনো টেবিলে ইনডেক্স-কলাম না-থাকা অবস্থাতেই
    // `CREATE INDEX` চেষ্টা হয়ে মাইগ্রেশন ভাঙত)।
    final exists = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name='documents'");
    if (exists.isEmpty) await _createDocumentsTable(db);
    await _addColumnIfMissing(db, 'documents', 'sync_error_code TEXT');
    await _addColumnIfMissing(db, 'documents', 'sync_error TEXT');
    await _addColumnIfMissing(
        db, 'documents', 'sync_attempts INTEGER NOT NULL DEFAULT 0');
    await _addColumnIfMissing(db, 'documents', 'next_retry_at TEXT');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_doc_retry ON documents(next_retry_at)');
    await _putMeta(db, MetaKeys.lastVersionSeen, '26');
  }

  /// v26 → v27: **অ্যাপ-হাজিরা (ধাপ ১)** — অফলাইন-ফার্স্ট দৈনিক উপস্থিতি।
  ///
  /// * `attendance` — (att_date, dakhila) মূল চাবি; সার্ভারের `attendance`
  ///   টেবিলের লোকাল-প্রতিচ্ছবি + তিনটি লোকাল-ONLY কলাম:
  ///   `sync_state` (`pending`/`synced`), `sync_error` (ব্যর্থতার কারণ) ও
  ///   `attempts`/`next_retry_at` (ব্যাকঅফ — চ্যাট-কিউ-এর মতো)।
  /// * `attendance_notice_log` — কোন দিনে কোন অভিভাবককে WhatsApp খোলা হয়েছে
  ///   (একই দিনে বারবার নোটিশ দেখানো ঠেকায়)।
  /// * `attendance_state` — ছোট key-value (শেষ pull/সার্ভার-ঘড়ি)।
  ///
  /// ⚠️ আপডেট-সেফটি চুক্তি: কেবল `CREATE TABLE IF NOT EXISTS` + ইনডেক্স —
  /// পুরোনো কোনো টেবিল/রো/ছবি ছোঁয়া হয় না।
  Future _upgradeToV27(Database db) async {
    await _createAttendanceTables(db);
    await _putMeta(db, MetaKeys.lastVersionSeen, '27');
  }

  /// হাজিরার তিনটি টেবিল (v27) — ফ্রেশ ইনস্টল ও আপগ্রেড দুই জায়গাতেই।
  Future _createAttendanceTables(DatabaseExecutor db) async {    await db.execute('''
      CREATE TABLE IF NOT EXISTS attendance(
        att_date      TEXT NOT NULL,                 -- yyyy-MM-dd
        dakhila       TEXT NOT NULL,
        status        TEXT NOT NULL,                 -- P | A | L
        class_name    TEXT NOT NULL DEFAULT '',      -- মার্কের সময়ের snapshot
        forik_no      TEXT NOT NULL DEFAULT '',
        marked_by     TEXT NOT NULL DEFAULT '',
        marked_at     TEXT,
        updated_at    TEXT,
        -- লোকাল-ONLY (সার্ভারে নেই): অফলাইন-কিউ ও ব্যাকঅফ
        sync_state    TEXT NOT NULL DEFAULT 'pending', -- pending | synced
        sync_error    TEXT,
        attempts      INTEGER NOT NULL DEFAULT 0,
        next_retry_at TEXT,
        PRIMARY KEY(att_date, dakhila)
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_att_pending
        ON attendance(sync_state, next_retry_at)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_att_date
        ON attendance(att_date)
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS attendance_notice_log(
        att_date  TEXT NOT NULL,
        dakhila   TEXT NOT NULL,
        sent_at   TEXT,
        channel   TEXT NOT NULL DEFAULT 'whatsapp',
        by_name   TEXT,
        PRIMARY KEY(att_date, dakhila)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS attendance_state(
        key        TEXT PRIMARY KEY,
        value      TEXT,
        updated_at TEXT
      )
    ''');
  }

  /// v27 → v28: (বাদ) হিসাব ও চাঁদা মডিউল ২০২৬-১১-১৯-এ সম্পূর্ণ মুছে ফেলা
  /// হয়েছে — এই ধাপে আর কোনো টেবিল তৈরি হয় না; শুধু সংস্করণ-চিহ্ন এগোয়।
  Future _upgradeToV28(Database db) async {
    await _putMeta(db, MetaKeys.lastVersionSeen, '28');
  }

  /// v28 → v29: (বাদ) হিসাব-মডিউলের কলাম-যোগ আর প্রযোজ্য নয় (টেবিলই নেই)।
  Future _upgradeToV29(Database db) async {
    await _putMeta(db, MetaKeys.lastVersionSeen, '29');
  }

  /// v29 → v30: **ছাত্র অন/অফ স্ট্যাটাস (ফেজ ১)**।
  ///
  /// সার্ভারের `students.status` (`active`/`inactive`/`left`/`graduated`/
  /// `transferred`/`suspended`) সিঙ্কে নামে। **সার্ভারই কর্তা** — লোকাল এডিট/
  /// ইমপোর্ট এই কলাম লিখে না, তাই অন-অফ ফোনে নিজে থেকে বদলায় না।
  ///
  /// ⚠️ আপডেট-সেফটি চুক্তি: কেবল `_addColumnIfMissing` — কোনো রো/ফাইল ছোঁয়া হয় না।
  Future _upgradeToV30(Database db) async {
    await _addColumnIfMissing(
        db, 'students', "status TEXT NOT NULL DEFAULT 'active'");
    await _addColumnIfMissing(db, 'students', 'status_date TEXT');
    await _addColumnIfMissing(db, 'students', 'status_note TEXT');
    await _putMeta(db, MetaKeys.lastVersionSeen, '30');
  }

  /// v30 → v31: **হিসাব ও চাঁদা মডিউল সম্পূর্ণ বাদ (২০২৬-১১-১৯)**।
  ///
  /// অ্যাপ/সার্ভার থেকে হিসাব-ফিচার মুছে ফেলা হয়েছে; ফোনে পড়ে-থাকা পুরোনো
  /// `acc_*` লোকাল টেবিল/কিউ/ক্যাশ এই ধাপে পরিষ্কার হয়। অন্য কোনো টেবিল/রো/
  /// ফাইল ছোঁয়া হয় না — তাই ছাত্র/ছবি/হাজিরা/চ্যাট অক্ষত থাকে।
  Future _upgradeToV31(Database db) async {
    const accTables = [
      'acc_entries_local',
      'acc_accounts_cache',
      'acc_categories_cache',
      'acc_campaigns_cache',
      'acc_campaign_students_cache',
      'acc_reminder_log',
      'acc_state',
    ];
    for (final t in accTables) {
      await db.execute('DROP TABLE IF EXISTS $t');
    }
    await _putMeta(db, MetaKeys.lastVersionSeen, '31');
  }

  /// v31 → v32: **হিসাব (অ্যাপ) ধাপ ২** — অফলাইন-কিউ + সার্ভার-ক্যাশ টেবিল।
  ///
  /// v31-এ পুরোনো হিসাব-টেবিল মুছে ফেলা হয়েছিল; এখানে ছোট ও নতুন করে বসানো
  /// হয় (হাজিরার হুবহু নীতি: সেভ আগে ফোনে, পরে সার্ভারে)। সার্ভার-লজিক
  /// (`accounts_pull.php` / `account_entry_save.php`) অপরিবর্তিত।
  ///
  /// ⚠️ আপডেট-সেফটি চুক্তি: কেবল `CREATE TABLE IF NOT EXISTS` + ইনডেক্স —
  /// কোনো পুরোনো টেবিল/রো/ছবি ছোঁয়া হয় না।
  Future _upgradeToV32(Database db) async {
    await _createAccountsTables(db);
    await _putMeta(db, MetaKeys.lastVersionSeen, '32');
  }

  /// হিসাবের ছয়টি টেবিল (v32) — ফ্রেশ ইনস্টল ও আপগ্রেড দুই জায়গাতেই।
  Future _createAccountsTables(DatabaseExecutor db) async {
    // এন্ট্রি: ইউজারের না-পাঠানো (pending) ও সার্ভার-আনা (synced) — একই টেবিল।
    // `client_uuid` ← ইউজার-এন্ট্রির জন্য UUID, সার্ভার-আনার জন্য 'srv-<id>'
    // (তাই re-pull একই সারি replace করে, ডুপ্লিকেট হয় না)।
    await db.execute('''
      CREATE TABLE IF NOT EXISTS acc_entries_local(
        client_uuid   TEXT PRIMARY KEY,
        server_id     INTEGER,
        entry_date    TEXT NOT NULL,                 -- yyyy-MM-dd
        kind          TEXT NOT NULL DEFAULT 'income',
        category_id   INTEGER NOT NULL DEFAULT 0,
        campaign_id   INTEGER NOT NULL DEFAULT 0,
        dakhila       TEXT NOT NULL DEFAULT '',
        account_id    INTEGER NOT NULL DEFAULT 0,
        class_name    TEXT NOT NULL DEFAULT '',
        forik_no      TEXT NOT NULL DEFAULT '',
        amount        REAL NOT NULL DEFAULT 0,
        note          TEXT NOT NULL DEFAULT '',
        created_at    TEXT,
        -- লোকাল-ONLY (সার্ভারে নেই): অফলাইন-কিউ ও ব্যাকঅফ
        sync_state    TEXT NOT NULL DEFAULT 'pending', -- pending | synced
        sync_error    TEXT,
        attempts      INTEGER NOT NULL DEFAULT 0,
        next_retry_at TEXT
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_acc_entries_pending
        ON acc_entries_local(sync_state, next_retry_at)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_acc_entries_date
        ON acc_entries_local(entry_date)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_acc_entries_dakhila
        ON acc_entries_local(dakhila)
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS acc_categories_cache(
        id         INTEGER PRIMARY KEY,
        kind       TEXT NOT NULL DEFAULT 'income',
        name       TEXT NOT NULL DEFAULT '',
        is_active  INTEGER NOT NULL DEFAULT 1,
        synced_at  TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS acc_accounts_cache(
        id             INTEGER PRIMARY KEY,
        kind           TEXT NOT NULL DEFAULT 'room',
        name           TEXT NOT NULL DEFAULT '',
        class_name     TEXT NOT NULL DEFAULT '',
        forik_no       TEXT NOT NULL DEFAULT '',
        custodian_name TEXT NOT NULL DEFAULT '',
        balance        REAL NOT NULL DEFAULT 0,
        synced_at      TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS acc_campaigns_cache(
        id             INTEGER PRIMARY KEY,
        category_id    INTEGER NOT NULL DEFAULT 0,
        title          TEXT NOT NULL DEFAULT '',
        default_amount REAL NOT NULL DEFAULT 0,
        scope          TEXT NOT NULL DEFAULT 'all',
        class_name     TEXT NOT NULL DEFAULT '',
        forik_no       TEXT NOT NULL DEFAULT '',
        starts_on      TEXT NOT NULL DEFAULT '',
        ends_on        TEXT NOT NULL DEFAULT '',
        is_closed      INTEGER NOT NULL DEFAULT 0,
        category_name  TEXT NOT NULL DEFAULT '',
        synced_at      TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS acc_campaign_students_cache(
        campaign_id     INTEGER NOT NULL,
        dakhila         TEXT NOT NULL,
        expected_amount REAL NOT NULL DEFAULT 0,
        synced_at       TEXT,
        PRIMARY KEY(campaign_id, dakhila)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS acc_state(
        key        TEXT PRIMARY KEY,
        value      TEXT,
        updated_at TEXT
      )
    ''');
  }

  /// চ্যাট টেবিল — `client_msg_id` লোকাল-ইউনিক (রিট্রাই ডিডুপ), `seq` সার্ভার-নির্ধারিত।
  Future _createChatTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS chat_conversations(
        conv_id         TEXT PRIMARY KEY,
        kind            TEXT NOT NULL DEFAULT 'direct',   -- direct | group
        title           TEXT,
        last_seq        INTEGER NOT NULL DEFAULT 0,
        read_seq        INTEGER NOT NULL DEFAULT 0,
        visible_from    INTEGER NOT NULL DEFAULT 0,
        unread          INTEGER NOT NULL DEFAULT 0,
        -- v23: ওপাশের পড়া অবস্থান (১-to-১-এ "দেখা হয়েছে ✓✓")
        peer_read       INTEGER NOT NULL DEFAULT 0,
        preview         TEXT,
        preview_at      TEXT,
        peers_json      TEXT,                             -- [{id,name,is_me}]
        online_json     TEXT,                             -- [user_id]
        updated_at      TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS chat_messages(
        client_msg_id   TEXT PRIMARY KEY,
        conv_id         TEXT NOT NULL,
        server_seq      INTEGER NOT NULL DEFAULT 0,
        author_id       TEXT NOT NULL,
        author_name     TEXT,
        kind            TEXT NOT NULL DEFAULT 'text',     -- text | system | attachment
        body            TEXT,
        reply_to        INTEGER,
        created_at      TEXT,
        pending         INTEGER NOT NULL DEFAULT 0,
        send_error      TEXT,
        deleted         INTEGER NOT NULL DEFAULT 0,
        -- v23 (ধাপ ৩): ব্যাকঅফ-সহ রিট্রাই — কতবার চেষ্টা হয়েছে ও কখন আবার
        -- চেষ্টা করবে (ISO টাইমস্ট্যাম্প)। NULL = এখনই যোগ্য।
        attempts        INTEGER NOT NULL DEFAULT 0,
        next_retry_at   TEXT,
        -- v24 (P৭): ফাইল-বার্তার সংযুক্তি JSON (সার্ভার-অংশ + লোকাল `local`),
        -- আর নামটা আলাদা কলামে — সার্চ ও তালিকা-প্রিভিউ সেটিই পড়ে
        attachment_json TEXT,
        attachment_name TEXT,
        -- v25 (ধাপ ৩): বার্তা-কন্ট্রোল — "সংশোধিত" চিহ্ন ও "শুধু এই ফোনে লুকানো"
        edited          INTEGER NOT NULL DEFAULT 0,
        hidden_at       TEXT
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_chat_msg_conv
        ON chat_messages(conv_id, server_seq)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_chat_msg_pending
        ON chat_messages(pending, created_at)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_chat_msg_retry
        ON chat_messages(pending, next_retry_at)
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS chat_peers(
        user_id     TEXT PRIMARY KEY,
        name        TEXT,
        role        TEXT,
        online      INTEGER NOT NULL DEFAULT 0,
        seen_at     TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS chat_state(
        key   TEXT PRIMARY KEY,
        value TEXT
      )
    ''');
  }

  /// v18 → v19: **মাল্টি-মাদ্রাসা ভিত্তি** — `app_meta` টেবিল।
  ///
  /// * কী-ভ্যালু টেবিল: `data_source`, `onboarding_done`, প্রতিষ্ঠানের পরিচয়
  ///   (নাম/কোড/ঠিকানা/ফোন/অধ্যক্ষতা) ইত্যাদি।
  ///
  /// ⚠️ **পুরনো ইনস্টল (v18 বা কম) যেখানে আগে থেকেই ছাত্র/শিক্ষক আছে, সেখানে
  /// `onboarding_done=1` ও `data_source=bundled` বসে** — তাদের ডেটা একটুও নড়ে না,
  /// শুধু পরিচয় টেবিলটি তৈরি হয়। ফলে ওনবোর্ডিং স্ক্রিন আবার দেখাবে না।
  ///
  /// শুধু **ফ্রেস ইনস্টল** (onCreate) খালি থাকে ও ওনবোর্ডিং দেখায়।
  Future _upgradeToV19(Database db) async {
    await _createAppMetaTable(db);
    final students = Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM students')) ??
        0;
    final teachers = Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM teachers')) ??
        0;
    if (students > 0 || teachers > 0) {
      // আগে থেকেই তথ্য আছে — ওনবোর্ডিং লাগবে না, ডেটা 'বাণ্ডেল' হিসেবে চিহ্নিত
      await _putMeta(db, MetaKeys.onboardingDone, '1');
      await _putMeta(db, MetaKeys.dataSource, DataSource.bundled);
    }
    await _optimize(db);
  }

  /// v19 → v20: **ক্লাস-সংজ্ঞা টেবিল** (`class_defs`) — ক্লাস-সাজানোর ক্রম ফাইল-নির্ভর।
  ///
  /// * `class_name` PK — ছাত্র-টেবিলের ক্লাসের সাথে একই নামে মেলে
  /// * `display_name` — রিপোর্টে ছাপা নাম (আলাদা হতে পারে)
  /// * `level` — সাজানোর ক্রম (ছোট আগে); মিলিং টেবিলে যা আছে
  /// * `is_active` — পুরনো ক্লাস বন্ধ করা যায় (ছবি/ডক থাকে)
  ///
  /// ফাইলে `Classes` শিট না থাকলেও কোনো ক্ষতি নেই — `getDistinctClasses()`
  /// তখন আগের মতোই `students.class_level`-এর সাজানোয় ফিরে যায়।
  Future _upgradeToV20(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS class_defs(
        class_name   TEXT PRIMARY KEY,
        display_name TEXT,
        level        INTEGER,
        is_active    INTEGER DEFAULT 1,
        sort_hint    TEXT
      )
    ''');
    await _optimize(db);
  }

  /// v20 → v21: **শুধু ডায়াগনস্টিক** — কোনো স্কিমা-বদল নেই, কোনো ডেটা মোছা নেই।
  ///
  /// আপডেটের পর "আমি কোন স্কিমা-সংস্করণে চলছি" তা `app_meta`-তে লিখে রাখা হয়
  /// (সাপোর্ট/ডায়াগনস্টিকের জন্য)। এই ফাংশনটি `_upgradeDB`-এর আপডেট-সেফটি চুক্তির
  /// উদাহরণ: কেবল একটি মেটা-কী লেখে, ব্যবহারকারীর কোনো রো/ফাইল স্পর্শ করে না।
  Future _upgradeToV21(Database db) async {
    await _putMeta(db, MetaKeys.lastVersionSeen, '21');
    await _optimize(db);
  }

  /// key-value মেটা-টেবিল (একটানা সাধারণ অবস্থা/পরিচয় রাখার জন্য)।
  Future _createAppMetaTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_meta(
        key        TEXT PRIMARY KEY,
        value      TEXT,
        updated_at TEXT
      )
    ''');
  }

  /// একটি মেটা-কী লেখা (মান null হলে কী মুছে যায়)।
  Future<void> _putMeta(
    DatabaseExecutor db,
    String key,
    String? value,
  ) async {
    if (value == null) {
      await db.delete('app_meta', where: 'key = ?', whereArgs: [key]);
      return;
    }
    await db.insert(
      'app_meta',
      {
        'key': key,
        'value': value,
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// একটি মেটা-কী পড়া (না থাকলে null)।
  Future<String?> getMeta(String key) async {
    final db = await database;
    final rows = await db.query('app_meta',
        columns: ['value'], where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  /// সব মেটা-কী একসাথে (ডিবাগ/এক্সপোর্টে কাজে লাগে)।
  Future<Map<String, String>> allMeta() async {
    final db = await database;
    final rows = await db.query('app_meta', columns: ['key', 'value']);
    return {
      for (final r in rows)
        if (r['key'] != null && r['value'] != null)
          r['key'] as String: r['value'] as String,
    };
  }

  /// ডেটা কোথা থেকে এসেছে (`none` | `bundled` | `imported`; ডিফল্ট `none`)।
  Future<String> dataSource() async =>
      await getMeta(MetaKeys.dataSource) ?? DataSource.none;

  /// প্রতিষ্ঠানের পরিচয় — শুধু non-empty মান (UI-তে দেখানোর জন্য)।
  Future<Map<String, String>> instituteProfile() async {
    final all = await allMeta();
    return {
      for (final k in MetaKeys.instituteKeys)
        if ((all[k] ?? '').trim().isNotEmpty) k: all[k]!.trim(),
    };
  }

  /// প্রতিষ্ঠানের পরিচয় লেখা (এক ট্রানজ্যাকশনে সব কী)।
  Future<void> setInstituteProfile(Map<String, String> values) async {
    final db = await database;
    await db.transaction((txn) async {
      for (final entry in values.entries) {
        if (!MetaKeys.instituteKeys.contains(entry.key)) continue; // অচেনা কী বাদ
        final v = entry.value.trim();
        await _putMeta(txn, entry.key, v.isEmpty ? null : v);
      }
    });
  }

  /// প্রতিষ্ঠানের নাম (AppBar/রিপোর্টে) — না থাকলে খালি স্ট্রিং।
  Future<String> instituteName() async =>
      (await getMeta(MetaKeys.instituteName))?.trim() ?? '';

  /// ওনবোর্ডিং হয়েছে কি না (ফ্রেশ ইনস্টলে `false`)।
  Future<bool> isOnboarded() async =>
      (await getMeta(MetaKeys.onboardingDone)) == '1';

  /// ওনবোর্ডিং শেষ বলে চিহ্নিত করা + ডেটার উৎস লেখা।
  Future<void> markOnboarded(String source) async {
    final db = await database;
    await db.transaction((txn) async {
      await _putMeta(txn, MetaKeys.onboardingDone, '1');
      await _putMeta(txn, MetaKeys.dataSource, source);
    });
  }

  /// তালিকা-স্তরের টেবিল — সব রিসেট-স্তরেই খালি হয় (FK ক্রম মেনে)।
  ///
  /// ⚠️ ক্রম গুরুত্বপূর্ণ: `documents` → `students` (FK CASCADE) এবং
  /// `teacher_docs` → `teachers` (FK CASCADE) — উল্টো করলে FK বাধা দেয়।
  static const List<String> _resetListTables = [
    'documents',
    'cloud_docs',
    'students',
    'teacher_docs',
    'teachers',
    'case_notes',
    // v27: হাজিরা-লগ/অবস্থাও ছাত্র-তালিকার অংশ — রিসেটে একসাথে যায়
    'attendance',
    'attendance_notice_log',
    'attendance_state',
  ];

  /// `freshMadrasa`/`everything`-এ অতিরিক্ত যা খালি হয় (সিঙ্ক-ইতিহাস,
  /// ক্যাশ, ক্লাস-সংজ্ঞা, প্রতিষ্ঠান-পরিচয়/ওনবোর্ডিং-অবস্থা)।
  static const List<String> _resetMetaTables = [
    'sync_log',
    'name_cache',
    'class_defs',
    'app_meta',
  ];

  /// **S2 — স্তরভেদে সম্পূর্ণ ডেটা রিসেট** (এক ট্রানজ্যাকশনে; ব্যর্থ = রোলব্যাক)।
  ///
  /// ছবি/ডক **ফাইল** এখানে ছোঁয়া হয় না (ডিস্কের কাজ `StorageService`) —
  /// তাই ভুল হলেও ফাইল থেকে ডেটা ফেরানো যায়।
  ///
  /// `listsOnly` হলে প্রতিষ্ঠান-পরিচয় ও ওনবোর্ডিং-অবস্থা **অটুট** থাকে (পুরনো
  /// `deleteAllStudents`-এর মতোই); `freshMadrasa`/`everything`-এ `app_meta`
  /// খালি করে `onboarding_done=0` + `data_source=none` বসানো হয়, ফলে অ্যাপ
  /// আবার ওনবোর্ডিং স্ক্রিন দেখায়।
  Future<void> resetAllData(ResetScope scope, {TaskController? task}) async {
    task?.setTotal(2);
    task?.checkpoint(); // লেখার আগে শেষ ক্যানসেল-সুযোগ (S6)
    task?.committing(label: 'ডেটা রিসেট হচ্ছে...');
    final db = await database;
    await db.transaction((txn) async {
      for (final t in _resetListTables) {
        await txn.delete(t);
      }
      if (scope == ResetScope.listsOnly) return;
      for (final t in _resetMetaTables) {
        await txn.delete(t);
      }
      // ওনবোর্ডিং আবার চালু — নতুন মাদ্রাসার স্বাভাবিক পথ
      final now = DateTime.now().toIso8601String();
      await txn.insert('app_meta', {
        'key': MetaKeys.onboardingDone,
        'value': '0',
        'updated_at': now,
      });
      await txn.insert('app_meta', {
        'key': MetaKeys.dataSource,
        'value': DataSource.none,
        'updated_at': now,
      });
    });
    await _optimize(db);
    task?.progress(2);
  }

  /// v17 → v18: **প্রাতিষ্ঠানিক শিক্ষক/স্টাফ ডিরেক্টরি** (UID, ডিপার্টমেন্ট, পদবি)।
  ///
  /// * `uid` INTEGER — প্রাতিষ্ঠানিক স্থায়ী UID (1–440)
  /// * `department` TEXT — বিভাগ (যেমন: কিতাব বিভাগ, হিফজ বিভাগ, বাংলা বিভাগ)
  /// * `designation` TEXT — পদবি (যেমন: মুহতামিম, নাযেমে তা’লীমাত, মুহাদ্দিস)
  ///
  /// বিদ্যমান ডেটা অক্ষত রেখে কলাম যোগ ও নতুন স্টাফ সিড আপডেট করা হয়।
  Future _upgradeToV18(Database db) async {
    await _addColumnIfMissing(db, 'teachers', 'uid INTEGER');
    await _addColumnIfMissing(db, 'teachers', 'department TEXT');
    await _addColumnIfMissing(db, 'teachers', 'designation TEXT');
    await _seedTeachersFromAsset(db);
    await _optimize(db);
  }

  /// v16 → v17: **শিক্ষকের ডকুমেন্ট** (ভোটার আইডি, ফরম)।
  ///
  /// শিক্ষকের ছবি `teachers` টেবিলেই আছে (v16) — তাই নতুন টেবিলে শুধু বাকি
  /// দুটো স্লট রাখা হয়েছে, যাতে একই ছবি দুই জায়গায় থাকে না (অসম্পর্কের
  /// ঝামেলা ও ডাবল-সিঙ্ক এড়ানো)।
  ///
  /// * `file_path`/`file_ext`/`mime_type`/`file_size` — এই ফোনে সংরক্ষিত ফাইল
  /// * `storage_path`/`file_sha256` — সার্ভারের পথ ও হ্যাস (আপলোড-ডেডাপ +
  ///   ডাউনলোড-যাচাই)
  /// * `sync_state` — `local` / `pending` / `synced` / `cloud`
  /// * `captured_at`/`captured_by` — কখন ও কে তুলেছেন
  ///
  /// শুধু নতুন টেবিল বাড়ে, কোনো পুরনো রো বদলায় না — সব ডাটা অটুট থাকে।
  Future _upgradeToV17(Database db) async {
    await _createTeacherDocsTable(db);
    await _optimize(db);
  }

  /// শিক্ষকের ডকুমেন্ট-টেবিল (ভোটার আইডি/ফরম — ছবি `teachers`-এ)।
  Future _createTeacherDocsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS teacher_docs(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        class_name TEXT NOT NULL,
        forik TEXT NOT NULL,
        doc_type TEXT NOT NULL CHECK(doc_type IN ('VOTER_ID','FORM')),
        file_path TEXT,
        file_ext TEXT,
        mime_type TEXT,
        file_size INTEGER,
        storage_path TEXT,
        file_sha256 TEXT,
        sync_state TEXT DEFAULT 'local',
        captured_at TEXT,
        captured_by TEXT,
        updated_at TEXT,
        FOREIGN KEY(class_name, forik) REFERENCES teachers(class_name, forik)
          ON DELETE CASCADE,
        UNIQUE(class_name, forik, doc_type)
      )
    ''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_tdoc_key '
        'ON teacher_docs(class_name, forik, doc_type)');
  }

  /// v15 → v16: **শিক্ষকের ছবি** (ক্যামেরায় তোলা পোর্ট্রেট)।
  ///
  /// * `photo_path` — এই ফোনে সংরক্ষিত ছবির পথ
  /// * `photo_server_path` — সার্ভারে ছবির পথ (ডাউনলোড না হলেও জানা থাকে)
  /// * `photo_sha256` — আপলোড-ডেডাপ ও ডাউনলোড-যাচাইয়ের হিসাব
  /// * `photo_sync_state` — `local`(ছবি নেই) / `pending`(আপলোড বাকি) /
  ///   `synced`(দুই জায়গায় এক) / `cloud`(সার্ভারে আছে, ফোনে নেই)
  /// * `photo_server_at` / `photo_by` — কখন ও কে তুলেছেন
  ///
  /// শুধু কলাম যোগ হয়, কোনো রো বাদ যায় না — তাই পুরনো ফোনের শিক্ষক-তালিকা ও
  /// নাম/মোবাইল অপরিবর্তিত থাকে (ছবি না থাকলেও সব আগের মতো চলে)।
  Future _upgradeToV16(Database db) async {
    // খুব পুরনো (বা হাতে-বানানো) ডিবিতে `teachers` টেবিল না-ও থাকতে পারে —
    // তখন আগে টেবিলটি বানাই, তারপর কলামগুলো যোগ করি (নইলে ALTER ব্যর্থ হয়)
    await _createTeachersTable(db);
    await _addColumnIfMissing(db, 'teachers', 'photo_path TEXT');
    await _addColumnIfMissing(db, 'teachers', 'photo_server_path TEXT');
    await _addColumnIfMissing(db, 'teachers', 'photo_sha256 TEXT');
    await _addColumnIfMissing(
        db, 'teachers', "photo_sync_state TEXT DEFAULT 'local'");
    await _addColumnIfMissing(db, 'teachers', 'photo_server_at TEXT');
    await _addColumnIfMissing(db, 'teachers', 'photo_by TEXT');
    await _optimize(db);
  }

  /// v14 → v15: **সার্ভার থেকে ছবি আনুন** (server → phone আমদানি)।
  ///
  /// * `cloud_docs`-এ ফাইল-মেটাডেটা (`file_sha256`/`file_size`) — pull-এ
  ///   `SELECT *` থেকে আসা এই মানগুলো আগে উপেক্ষিত হতো, ফলে ডাউনলোডের পর
  ///   ফাইল যাচাই করা যেত না এবং সাইজ-হিসাবও মিলত না।
  ///
  /// কোনো টেবিল-স্কিমা বদলায় না — এখনও সেই এক সার্ভারই (কোনো নতুন কলাম
  /// documents-এ নেই), তাই পুরনো ফোনেও শুধু কলাম যোগ হয়, ডেটা অটুট।
  Future _upgradeToV15(Database db) async {
    // কোনো কারণে cloud_docs না-থাকলেও (অসম্পূর্ণ/অর্ধেক-লেখা পুরনো ফাইল)
    // মাইগ্রেশন থামবে না — পরে pull-এ টেবিলটা `IF NOT EXISTS`-এ তৈরি হবে।
    final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'cloud_docs'");
    if (tables.isNotEmpty) {
      await _addColumnIfMissing(db, 'cloud_docs', 'file_sha256 TEXT');
      await _addColumnIfMissing(db, 'cloud_docs', 'file_size INTEGER');
    }
    await _optimize(db);
  }

  /// v13 → v14: ক্লাস-ভিত্তিক কোয়েরির জন্য কম্পোজিট ইনডেক্স
  /// `students(class_name, forik_no)` + প্ল্যানার-পরিসংখ্যান হালনাগাদ।
  ///
  /// আগে `students.class_name`-এ কোনো ইনডেক্স ছিল না, অথচ:
  /// * `getTeachers()` প্রতিটি শিক্ষক-রো-র জন্য সাবকোয়েরি চালায়
  ///   (`WHERE s.class_name = t.class_name`) → ১,০০০ শিক্ষক × ১,৫০০ ছাত্র
  ///   ≈ ১.৫ মিলিয়ন রো-ভিজিট;
  /// * `getForikStats(classFilter:)` / `getAllStudents(classFilter:)` /
  ///   `getForiksForClass()` / `getDistinctClasses()` — সবই class_name দিয়ে
  ///   ফিল্টার বা গ্রুপ করে।
  ///
  /// একটাই কম্পোজিট ইনডেক্স যথেষ্ট: `class_name` বাঁ-দিকের কলাম হওয়ায়
  /// শুধু-ক্লাস কোয়েরিও এটাই ব্যবহার করে, তাই আলাদা class_name-only ইনডেক্স
  /// রাখা হয়নি (নাহলে একই কাজে দুইবার লিখন-খরচ)।
  Future _upgradeToV14(Database db) async {
    await _createIndexes(db);
    await _optimize(db);
  }

  /// v12 → v13 (S2: অফলাইন-ফার্স্ট + অনলাইন সিঙ্ক)।
  /// * `documents`-এ `sync_state` — কোন ডক এখনো সার্ভারে যায়নি
  ///   (`pending`/`failed`/`skipped`/`synced`), `storage_path` = সার্ভারে
  ///   ফাইলের পথ, `server_at` = সার্ভারে ওঠার সময়, `captured_by` = কোন
  ///   শিক্ষক তুলেছেন।
  /// * `students`-এ `synced_at` — সার্ভার থেকে কবে নামানো হয়েছিল।
  /// * `cloud_docs` — সার্ভারে আছে কিন্তু এই ফোনে নেই এমন ডকুমেন্টের
  ///   রেজিস্ট্রি (UI-তে "অন্য কারো তোলা ছবি" দেখানো যায়)।
  /// * `sync_log` — প্রতি সিঙ্ক-সেশনের হিসাব (ডায়াগনস্টিকস)।
  ///
  /// ফিক্স (S2): আপগ্রেডের পরে পুরনো ফোনে-তোলা সব ছবি একবার `pending` হয়
  /// (অর্থাৎ "আপলোড-অপেক্ষমাণ") — সংযোগ-স্থাপনের পরে সেটিংস/Sync স্ক্রিনে
  /// ইউজার নিজেই ঠিক করেন (পুরনো সব যাবে / শুধু নতুন যাবে)।
  Future _upgradeToV13(Database db) async {
    await _addColumnIfMissing(db, 'students', 'synced_at TEXT');
    // S2-ফিক্স: updateStudentInfo() লোকাল-সম্পাদনাকে 'pending' চিহ্নিত করে —
    // কলামটি না থাকলে যেকোনো সম্পাদনা "no such column: sync_state" ফেল করত।
    await _addColumnIfMissing(db, 'students', "sync_state TEXT DEFAULT 'local'");
    await _addColumnIfMissing(db, 'documents', 'sync_state TEXT');
    await _addColumnIfMissing(db, 'documents', 'storage_path TEXT');
    await _addColumnIfMissing(db, 'documents', 'server_at TEXT');
    await _addColumnIfMissing(db, 'documents', 'captured_by TEXT');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_doc_sync ON documents(sync_state)');
    await _createSyncTables(db);
    // বিদ্যমান ডক → অপেক্ষমাণ (ইউজার চাইলে Sync স্ক্রিন থেকে বাদ দিতে পারবেন)
    await db.execute('UPDATE documents SET sync_state = '
        "COALESCE(NULLIF(sync_state, ''), 'pending')");
  }

  Future _createSyncTables(Database db) async {
    await db.execute('''
    CREATE TABLE IF NOT EXISTS cloud_docs(
      dakhila TEXT NOT NULL,
      doc_type TEXT NOT NULL,
      storage_path TEXT,
      mime_type TEXT,
      captured_by TEXT,
      captured_at TEXT,
      is_verified INTEGER DEFAULT 0,
      synced_at TEXT,
      file_sha256 TEXT,
      file_size INTEGER,
      PRIMARY KEY(dakhila, doc_type)
    )
    ''');
    await db.execute('''
    CREATE TABLE IF NOT EXISTS sync_log(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      started_at TEXT,
      finished_at TEXT,
      uploaded INTEGER DEFAULT 0,
      downloaded INTEGER DEFAULT 0,
      failed INTEGER DEFAULT 0,
      note TEXT
    )
    ''');
  }

  /// v11 → v12: নাম-ক্যাশ — ব্যবহারকারী-নিশ্চিত (বাংলা → ইংরেজি, আরবী)
  /// পূর্ণনাম-জোড়া; পরেরবার এক-ট্যাপে নির্ভুল অটো-ফিলের জন্য।
  Future _upgradeToV12(Database db) async {
    await _createNameCacheTable(db);
  }

  Future _createNameCacheTable(Database db) async {
    await db.execute('''
    CREATE TABLE IF NOT EXISTS name_cache(
      bangla TEXT PRIMARY KEY,
      english TEXT NOT NULL,
      arabic TEXT NOT NULL,
      updated_at TEXT
    )
    ''');
  }

  /// v10 → v11: নামের ইংরেজি/আরবী রূপ — রিপোর্ট ফরম ও ভবিষ্যৎ
  /// Excel-এক্সপোর্টের জন্য (ছাত্র/পিতা/মাতা × ইংরেজি/আরবী)।
  Future _upgradeToV11(Database db) async {
    await _addColumnIfMissing(db, 'students', 'stu_name_en TEXT');
    await _addColumnIfMissing(db, 'students', 'stu_name_ar TEXT');
    await _addColumnIfMissing(db, 'students', 'father_name_en TEXT');
    await _addColumnIfMissing(db, 'students', 'father_name_ar TEXT');
    await _addColumnIfMissing(db, 'students', 'mother_name_en TEXT');
    await _addColumnIfMissing(db, 'students', 'mother_name_ar TEXT');
  }

  /// v9 → v10: ছাত্র-প্রতি কেস নোট টেবিল (আলাদা — ইমপোর্ট/রিসেটে হারায় না)।
  Future _upgradeToV10(Database db) async {
    await _createCaseNotesTable(db);
  }

  /// v8 → v9: মাতা/জন্মতারিখ/জন্মসনদ নম্বর + `is_edited` ফ্ল্যাগ;
  /// আগে থেকে থাকা bundled রেকর্ডের মানও dakhila মিলিয়ে বসায়।
  Future _upgradeToV9(Database db) async {
    await _addColumnIfMissing(db, 'students', 'mother_name TEXT');
    await _addColumnIfMissing(db, 'students', 'birth_date TEXT');
    await _addColumnIfMissing(db, 'students', 'birth_certificate_no TEXT');
    await _addColumnIfMissing(db, 'students', 'is_edited INTEGER DEFAULT 0');
    final raw = await rootBundle.loadString('assets/Data_basic.json');
    final maps = await Isolate.run(() => Student.parseJsonToMaps(raw));
    final batch = db.batch();
    for (final student in maps) {
      final dakhila = student['dakhila'] as String? ?? '';
      if (dakhila.isEmpty) continue;
      final hasValue = const [
        'mother_name',
        'birth_date',
        'birth_certificate_no'
      ].any((k) => (student[k] as String? ?? '').isNotEmpty);
      if (!hasValue) continue;
      batch.update(
          'students',
          {
            'mother_name': student['mother_name'],
            'birth_date': student['birth_date'],
            'birth_certificate_no': student['birth_certificate_no'],
          },
          where: 'dakhila = ?',
          whereArgs: [dakhila]);
    }
    await batch.commit(noResult: true);
  }

  /// v7 → v8: শিক্ষক-তালিকার `teachers` টেবিল (অ্যাপে সম্পাদনাযোগ্য) +
  /// bundled xlsx থেকে প্রথমবার সিড।
  Future _upgradeToV8(Database db) async {
    await _createTeachersTable(db);
    await _seedTeachersFromAsset(db);
  }

  /// v2/v3 → v4: নতুন কলাম + documents টেবিল + পুরনো ছবি PHOTO doc হিসেবে
  /// মাইগ্রেট (copy-not-move, idempotent — INSERT OR IGNORE)।
  Future _upgradeToV4(Database db) async {
    await _addColumnIfMissing(db, 'students', 'marhala TEXT');
    await _addColumnIfMissing(db, 'students', 'exam_year TEXT');
    await _addColumnIfMissing(db, 'students', 'total_docs INTEGER DEFAULT 0');
    await _createDocumentsTable(db);
    await db.execute('''
    INSERT OR IGNORE INTO documents
      (dakhila, doc_type, file_path, file_ext, mime_type, status, updated_at)
    SELECT dakhila, 'PHOTO', image_path, 'jpg', 'image/jpeg', 1, NULL
    FROM students
    WHERE image_path IS NOT NULL AND image_path != ''
    ''');
    await db.execute(
        'UPDATE students SET total_docs = (SELECT COUNT(*) FROM documents '
        'WHERE documents.dakhila = students.dakhila)');
  }

  /// v4 → v5: অভিভাবকের মোবাইল নম্বর যোগ করে, আগে থেকে থাকা bundled
  /// ছাত্র-রেকর্ডগুলোর নম্বরও dakhila মিলিয়ে বসায়।
  Future _upgradeToV5(Database db) async {
    await _addColumnIfMissing(db, 'students', 'guardian_mobile TEXT');
    final raw = await rootBundle.loadString('assets/Data_basic.json');
    final maps = await Isolate.run(() => Student.parseJsonToMaps(raw));
    final batch = db.batch();
    for (final student in maps) {
      final phone = student['guardian_mobile'] as String? ?? '';
      if (phone.isEmpty) continue;
      batch.update(
        'students',
        {'guardian_mobile': phone},
        where: 'dakhila = ?',
        whereArgs: [student['dakhila']],
      );
    }
    await batch.commit(noResult: true);
  }

  /// v5 → v6: dropdown-এর শিক্ষা-ক্রম `CLASS_LEVEL` bundled data থেকে যোগ।
  Future _upgradeToV6(Database db) async {
    await _addColumnIfMissing(db, 'students', 'class_level TEXT');
    final raw = await rootBundle.loadString('assets/Data_basic.json');
    final maps = await Isolate.run(() => Student.parseJsonToMaps(raw));
    final batch = db.batch();
    for (final student in maps) {
      final dakhila = student['dakhila'] as String? ?? '';
      final level = student['class_level'] as String? ?? '';
      if (dakhila.isEmpty || level.isEmpty) continue;
      batch.update('students', {'class_level': level},
          where: 'dakhila = ?', whereArgs: [dakhila]);
    }
    await batch.commit(noResult: true);
  }

  /// v6 → v7: রিপোর্ট ফরমের পরীক্ষার নম্বর (মাসিক/সাময়িক/বার্ষিক) +
  /// ঠিকানা কলাম যোগ; আগে থেকে থাকা bundled রেকর্ডগুলোর মানও dakhila মিলিয়ে বসায়।
  Future _upgradeToV7(Database db) async {
    await _addColumnIfMissing(db, 'students', 'avg_num_month TEXT');
    await _addColumnIfMissing(db, 'students', 'avg_num_1st TEXT');
    await _addColumnIfMissing(db, 'students', 'avg_num_2nd TEXT');
    await _addColumnIfMissing(db, 'students', 'avg_num_final TEXT');
    await _addColumnIfMissing(db, 'students', 'address_vill TEXT');
    await _addColumnIfMissing(db, 'students', 'address_po TEXT');
    await _addColumnIfMissing(db, 'students', 'address_ps TEXT');
    await _addColumnIfMissing(db, 'students', 'address_dist TEXT');
    final raw = await rootBundle.loadString('assets/Data_basic.json');
    final maps = await Isolate.run(() => Student.parseJsonToMaps(raw));
    final batch = db.batch();
    for (final student in maps) {
      final dakhila = student['dakhila'] as String? ?? '';
      if (dakhila.isEmpty) continue;
      final hasValue = const [
        'avg_num_month',
        'avg_num_1st',
        'avg_num_2nd',
        'avg_num_final',
        'address_vill',
        'address_po',
        'address_ps',
        'address_dist',
      ].any((k) => (student[k] as String? ?? '').isNotEmpty);
      if (!hasValue) continue;
      batch.update(
          'students',
          {
            'avg_num_month': student['avg_num_month'],
            'avg_num_1st': student['avg_num_1st'],
            'avg_num_2nd': student['avg_num_2nd'],
            'avg_num_final': student['avg_num_final'],
            'address_vill': student['address_vill'],
            'address_po': student['address_po'],
            'address_ps': student['address_ps'],
            'address_dist': student['address_dist'],
          },
          where: 'dakhila = ?',
          whereArgs: [dakhila]);
    }
    await batch.commit(noResult: true);
  }

  /// শিক্ষক-তালিকা টেবিল — (class_name, forik) natural key সহ
  /// (একই ক্লাস+ফরিকে একটাই শিক্ষক; forik খালি = পুরো ক্লাস)।
  Future _createTeachersTable(Database db) async {
    await db.execute('''
    CREATE TABLE IF NOT EXISTS teachers(
      uid INTEGER,
      class_name TEXT NOT NULL,
      forik TEXT NOT NULL DEFAULT '',
      name_bn TEXT,
      name_en TEXT,
      mobile TEXT,
      department TEXT,
      designation TEXT,
      photo_path TEXT,
      photo_server_path TEXT,
      photo_sha256 TEXT,
      photo_sync_state TEXT DEFAULT 'local',
      photo_server_at TEXT,
      photo_by TEXT,
      PRIMARY KEY(class_name, forik)
    )
    ''');
  }

  /// bundled xlsx থেকে শিক্ষক-তালিকা ভরে (পুরনো এন্ট্রি অক্ষত রাখে)।
  /// রিটার্ন: টেবিলে মোট শিক্ষক সংখ্যা।
  ///
  /// [rethrowOnError] true হলে asset/পার্স ব্যর্থতা গিলে ফেলা হয় না — কলার
  /// (যেমন [restoreTeacherSeed]) তখন ট্রানজেকশন রোলব্যাক করে সত্যিটা জানাতে
  /// পারে। নইলে "মুছে-ফেলে নতুন সিড" ফেল করলে টেবিল খালি থেকেই যেত, কিন্তু
  /// UI-তে সফল বলে দেখানো হতো।
  Future<int> _seedTeachersFromAsset(DatabaseExecutor db,
      {bool rethrowOnError = false}) async {
    try {
      final data = await rootBundle.load(TeacherDirectory.assetPath);
      final bytes =
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      var teachers =
          await Isolate.run(() => TeacherDirectory.parseFromBytes(bytes));

      // প্রাতিষ্ঠানিক স্টাফ-তথ্য (`Teacher_info.xlsx`) — থাকলে মোবাইল/নাম মিলিয়ে
      // UID · বিভাগ · পদবি বসানো হয় ও না-মেলা স্টাফ আলাদা রো হিসেবে যোগ হয়।
      //
      // ⚠️ এটি **ঐচ্ছিক enrich** — asset না থাকলে/পার্স না হলে ক্লাস-তালিকাই
      // সিড হয় (ছবি/নাম হারানোর চেয়ে কম তথ্য থাকা ভালো)। তাই আলাদা try-তে,
      // বাইরের rethrowOnError এর প্রভাব এখানে নেই।
      try {
        final info = await rootBundle.load(TeacherDirectory.infoAssetPath);
        final infoBytes =
            info.buffer.asUint8List(info.offsetInBytes, info.lengthInBytes);
        final staff = await Isolate.run(
            () => TeacherDirectory.parseInfoFromBytes(infoBytes));
        if (staff.isNotEmpty) {
          teachers = TeacherDirectory.mergeStaff(teachers, staff);
        }
      } catch (e) {
        debugPrint('স্টাফ-তথ্য (Teacher_info.xlsx) পড়া যায়নি: $e');
      }

      final batch = db.batch();
      for (final t in teachers) {
        batch.insert('teachers', t.toMap(),
            conflictAlgorithm: ConflictAlgorithm.ignore);
        // যদি রো ইতোমধ্যে থাকে (যেমন আপগ্রেড v17->v18), UID/ডিপার্টমেন্ট/পদবি আপডেট করা
        if (t.uid != null || t.department.isNotEmpty || t.designation.isNotEmpty) {
          batch.update(
            'teachers',
            {
              if (t.uid != null) 'uid': t.uid,
              if (t.department.isNotEmpty) 'department': t.department,
              if (t.designation.isNotEmpty) 'designation': t.designation,
            },
            where: 'class_name = ? AND forik = ?',
            whereArgs: [t.className, t.forik],
          );
        }
      }
      await batch.commit(noResult: true);
    } catch (e) {
      if (rethrowOnError) rethrow;
      debugPrint('Teacher seed failed: $e');
    }
    final count = Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM teachers')) ??
        0;
    return count;
  }

  /// সব শিক্ষক — **ক্লাস লেভেল (শিক্ষা-ক্রম) অনুযায়ী সিরিয়াল**:
  /// students-এর class_level থেকে ক্লাসের সর্বনিম্ন লেভেল নিয়ে সাজানো
  /// (ক্লাস-ড্রপডাউনের একই নিয়ম)। লেভেল নেই বা ছাত্র-ডেটায় ক্লাসটাই নেই
  /// এমন শিক্ষক সবার শেষে (নাম-ক্রমে); একই ক্লাসে ফরিক সংখ্যা-ক্রমে।
  Future<List<TeacherInfo>> getTeachers() async {
    final db = await database;
    final maps = await db.rawQuery('''
      SELECT t.*,
             (SELECT MIN(CAST(NULLIF(s.class_level, '') AS INTEGER))
                FROM students s
               WHERE s.class_name = t.class_name) AS level_order,
             (SELECT d.level FROM class_defs d
               WHERE d.class_name = t.class_name) AS def_level
      FROM teachers t
      ORDER BY def_level IS NULL ASC,
               def_level ASC,
               level_order IS NULL ASC,
               level_order ASC,
               t.class_name COLLATE NOCASE ASC,
               CAST(NULLIF(t.forik, '') AS INTEGER) ASC,
               t.forik ASC
    ''');
    return maps.map(TeacherInfo.fromMap).toList();
  }

  /// শিক্ষক যোগ/সম্পাদনা — (class_name, forik) natural key-এ।
  ///
  /// ⚠️ v16 থেকে **দুই ধাপে**: আগে UPDATE (শুধু নাম/মোবাইল/UID/ডিপার্টমেন্ট/পদবি), না পেলে INSERT।
  /// `ConflictAlgorithm.replace` করলে রো মুছে নতুন বসত — ফলে ক্যামেরায় তোলা
  /// `photo_*` কলাম মুছে যেত (ছবির ফাইল অক্ষত থেকেও DB-তে পথ হারাত)।
  Future<bool> upsertTeacher(TeacherInfo t) async {
    try {
      final db = await database;
      final n = await db.update(
        'teachers',
        {
          'uid': t.uid,
          'name_bn': t.nameBn,
          'name_en': t.nameEn,
          'mobile': t.mobile,
          'department': t.department,
          'designation': t.designation,
        },
        where: 'class_name = ? AND forik = ?',
        whereArgs: [t.className, t.forik],
      );
      if (n == 0) await db.insert('teachers', t.toMap());
      return true;
    } catch (e) {
      debugPrint('upsertTeacher failed: $e');
      return false;
    }
  }

  /// শিক্ষক মুছে ফেলা — রিটার্ন: মুছে ফেলা রো সংখ্যা।
  Future<int> deleteTeacher(String className, String forik) async {
    final db = await database;
    return await db.delete('teachers',
        where: 'class_name = ? AND forik = ?', whereArgs: [className, forik]);
  }

  // ------------------------------------------------------------ শিক্ষকের ছবি ---

  /// ফোনে তোলা/বসানো ছবি রেকর্ড করে (`photo_sync_state='pending'` = সার্ভারে
  /// যাবে)। [sha256] দিলে আপলোড-ডেডাপ ও ডাউনলোড-যাচাইয়ে কাজে লাগে।
  Future<void> setTeacherPhoto({
    required String className,
    required String forik,
    required String photoPath,
    String? sha256,
    String syncState = 'pending',
  }) async {
    final db = await database;
    await db.update(
      'teachers',
      {
        'photo_path': photoPath,
        'photo_sha256': sha256,
        'photo_sync_state': syncState,
      },
      where: 'class_name = ? AND forik = ?',
      whereArgs: [className, forik],
    );
  }

  /// সার্ভার থেকে নামানো ছবি একসাথে বসায়: `photo_path` (ফোনের ফাইল) +
  /// `photo_server_path` + `synced` — ডাউনলোড-পরে ডবল-আপলোড হওয়া ঠেকায়।
  Future<void> setTeacherPhotoFromServer({
    required String className,
    required String forik,
    required String photoPath,
    String? sha256,
    String? serverPath,
    String? serverAt,
  }) async {
    final db = await database;
    await db.update(
      'teachers',
      {
        'photo_path': photoPath,
        'photo_server_path': serverPath,
        'photo_sha256': sha256,
        'photo_sync_state': 'synced',
        'photo_server_at': serverAt,
      },
      where: 'class_name = ? AND forik = ?',
      whereArgs: [className, forik],
    );
  }

  /// আপলোড সফল — সার্ভারের পথ মিলিয়ে `synced`.
  Future<void> markTeacherPhotoSynced({
    required String className,
    required String forik,
    required String serverPath,
    String? sha256,
  }) async {
    final db = await database;
    await db.update(
      'teachers',
      {
        'photo_server_path': serverPath,
        'photo_sha256': sha256,
        'photo_sync_state': 'synced',
        'photo_server_at': DateTime.now().toIso8601String(),
      },
      where: 'class_name = ? AND forik = ?',
      whereArgs: [className, forik],
    );
  }

  /// সার্ভারে ছবি আছে কিন্তু এই ফোনে নেই (`cloud`) — ডাউনলোড বাটন দেখায়।
  /// ফোনে ছবি থাকলেও হ্যাশ আলাদা হলে (অন্য ফোনে নতুন ছবি) এটাই হয়।
  Future<void> markTeacherPhotoCloud({
    required String className,
    required String forik,
    required String serverPath,
    String? sha256,
    String? serverAt,
    String? photoBy,
  }) async {
    final db = await database;
    await db.update(
      'teachers',
      {
        'photo_server_path': serverPath,
        'photo_sha256': sha256,
        'photo_sync_state': 'cloud',
        'photo_server_at': serverAt,
        'photo_by': photoBy,
      },
      where: 'class_name = ? AND forik = ?',
      whereArgs: [className, forik],
    );
  }

  /// ছবি ফাইল মুছে দেওয়ার পর (caller ফাইল মোছে) — সার্ভারে ছবি থাকলে `cloud`,
  /// না থাকলে `local` (কোনো ছবি নেই)।
  Future<void> clearTeacherPhoto(String className, String forik) async {
    final db = await database;
    final rows = await db.query('teachers',
        columns: ['photo_server_path'],
        where: 'class_name = ? AND forik = ?',
        whereArgs: [className, forik]);
    final hasServer = rows.isNotEmpty &&
        (rows.first['photo_server_path'] as String? ?? '').isNotEmpty;
    await db.update(
      'teachers',
      {
        'photo_path': null,
        'photo_sync_state': hasServer ? 'cloud' : 'local',
      },
      where: 'class_name = ? AND forik = ?',
      whereArgs: [className, forik],
    );
  }

  /// সার্ভারে পাঠানো বাকি শিক্ষক-ছবি (`pending`) — ফাইল না থাকা বাদ।
  Future<List<TeacherInfo>> pendingTeacherPhotos({int limit = 20}) async {
    final db = await database;
    final rows = await db.query(
      'teachers',
      where: "photo_path IS NOT NULL AND photo_path != '' "
          "AND COALESCE(photo_sync_state, 'local') != 'synced'",
      limit: limit,
    );
    return rows.map(TeacherInfo.fromMap).toList();
  }

  /// ডাউনলোডের অপেক্ষায় থাকা সার্ভার-ছবি (`cloud`)।
  Future<List<TeacherInfo>> cloudTeacherPhotos() async {
    final db = await database;
    final rows = await db.query(
      'teachers',
      where: "COALESCE(photo_sync_state, 'local') = 'cloud' "
          "AND photo_server_path IS NOT NULL AND photo_server_path != ''",
    );
    return rows.map(TeacherInfo.fromMap).toList();
  }

  /// সার্ভারের শিক্ষক-তালিকা (delta, `pull.php` থেকে) বসায় — ছবিসহ।
  ///
  /// নিয়ম (documents-এর কনফ্লিক্ট-নীতির মতো):
  /// * এই ফোনে নতুন ছবি `pending` থাকলে সার্ভার-ছবি তার উপর **লেখে না** (নতুন
  ///   ছবি হারানোর ভয়) — রোটমোট অপেক্ষা করে;
  /// * ফোনে ছবি নেই, বা ফোনের হ্যাশ সার্ভারের চেয়ে আলাদা → `cloud` (ডাউনলোড
  ///   বাটন দেখাবে, সার্ভার-সংস্করণ জেতে);
  /// * দুই হ্যাশ মিলে → `synced`।
  /// * সার্ভারের রো এই ফোনে নেই (অন্য ফোনের নতুন শিক্ষক) → তালিকায় বসে।
  ///
  /// রিটার্ন: ছবি-সংক্রান্ত অবস্থা বদলানো রো সংখ্যা।
  Future<int> applyServerTeachers(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return 0;
    final db = await database;
    var touched = 0;
    await db.transaction((tx) async {
      for (final raw in rows) {
        final className = (raw['class_name'] as String? ?? '').trim();
        if (className.isEmpty) continue;
        final forik = (raw['forik'] as String? ?? '').trim();
        final photoPath =
            (raw['photo_path'] as String? ?? '').trim();
        final sha = (raw['file_sha256'] as String? ?? '').trim();
        final serverAt = raw['updated_at'] == null ? null : '${raw['updated_at']}';
        final photoBy = raw['photo_by'] == null ? null : '${raw['photo_by']}';

        final localRows = await tx.query('teachers',
            columns: ['photo_path', 'photo_sha256', 'photo_sync_state'],
            where: 'class_name = ? AND forik = ?',
            whereArgs: [className, forik]);
        final local = localRows.isEmpty ? null : localRows.first;
        if (local == null) {
          final uidRaw = raw['uid'];
          final uidVal = uidRaw is int ? uidRaw : int.tryParse('$uidRaw');
          await tx.insert('teachers', {
            'uid': uidVal,
            'class_name': className,
            'forik': forik,
            'name_bn': raw['name_bn'] as String?,
            'name_en': raw['name_en'] as String?,
            'mobile': raw['mobile'] as String?,
            'department': (raw['department'] as String?) ?? '',
            'designation': (raw['designation'] as String?) ?? '',
            'photo_path': null,
            'photo_server_path': photoPath.isEmpty ? null : photoPath,
            'photo_sha256': sha.isEmpty ? null : sha,
            'photo_sync_state': photoPath.isEmpty ? 'local' : 'cloud',
            'photo_server_at': serverAt,
            'photo_by': photoBy,
          });
          touched++;
          continue;
        }

        final state = (local['photo_sync_state'] as String?) ?? 'local';
        if (state == 'pending') continue; // নতুন ফোন-ছবি আগে সার্ভারে যাক
        if (photoPath.isEmpty) continue; // সার্ভারে ছবি নেই — নতুন তথ্য নেই
        final localPath = (local['photo_path'] as String?) ?? '';
        final localSha = (local['photo_sha256'] as String?) ?? '';
        final same = localPath.isNotEmpty &&
            localSha.isNotEmpty &&
            localSha.toLowerCase() == sha.toLowerCase();
        await tx.update(
          'teachers',
          {
            'photo_server_path': photoPath,
            'photo_sha256': sha.isEmpty ? null : sha,
            'photo_sync_state': same ? 'synced' : 'cloud',
            'photo_server_at': serverAt,
            'photo_by': photoBy,
          },
          where: 'class_name = ? AND forik = ?',
          whereArgs: [className, forik],
        );
        touched++;
      }
    });
    return touched;
  }

  // ------------------------------------------------ শিক্ষকের ডকুমেন্ট (v17) ---

  /// একজন শিক্ষকের সব ডকুমেন্ট-স্লট (VOTER_ID/FORM) — অস্তিত্ব নেই এমন
  /// স্লটের জন্য `null`।
  Future<Map<TeacherDocType, TeacherDocument?>> getTeacherDocs(
      String className, String forik) async {
    final db = await database;
    final rows = await db.query(
      'teacher_docs',
      where: 'class_name = ? AND forik = ?',
      whereArgs: [className, forik],
    );
    final map = <TeacherDocType, TeacherDocument?>{
      for (final t in TeacherDocType.values) t: null,
    };
    for (final r in rows) {
      final d = TeacherDocument.fromRow(r);
      // PHOTO এই টেবিলে থাকে না (v16-এর teachers টেবিলে) — ঢুকলেও উপেক্ষা
      if (d.type == TeacherDocType.PHOTO) continue;
      map[d.type] = d;
    }
    return map;
  }

  /// একটি স্লটের ডকুমেন্ট রো (না থাকলে null)।
  Future<TeacherDocument?> getTeacherDoc(
      String className, String forik, TeacherDocType type) async {
    final db = await database;
    final rows = await db.query('teacher_docs',
        where: 'class_name = ? AND forik = ? AND doc_type = ?',
        whereArgs: [className, forik, type.name]);
    return rows.isEmpty ? null : TeacherDocument.fromRow(rows.first);
  }

  /// ক্যামেরা/গ্যালারি থেকে আসা ফাইল সংরক্ষণ করে রো বসায় (নতুন সংস্করণ)।
  ///
  /// `sha256` আপলোড-ডেডাপ ও ডাউনলোড-যাচাইয়ের জন্য (ছাত্র-ডকের মতো)।
  Future<void> setTeacherDoc({
    required String className,
    required String forik,
    required TeacherDocType type,
    required String filePath,
    required String ext,
    String? mimeType,
    int? fileSize,
    String? sha256,
    String? capturedBy,
  }) async {
    assert(type != TeacherDocType.PHOTO,
        'PHOTO teachers টেবিলে — setTeacherPhoto ব্যবহার করুন');
    final db = await database;
    await db.insert(
      'teacher_docs',
      {
        'class_name': className,
        'forik': forik,
        'doc_type': type.name,
        'file_path': filePath,
        'file_ext': ext,
        'mime_type': mimeType ?? TeacherDocument.mimeTypeForExt(ext),
        'file_size': fileSize,
        'file_sha256': sha256,
        'storage_path': null,
        'sync_state': 'local',
        'captured_at': DateTime.now().toIso8601String(),
        'captured_by': capturedBy,
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// আপলোড সফল — অবস্থা `synced` ও সার্ভারের পথ বসায়।
  Future<void> markTeacherDocSynced({
    required String className,
    required String forik,
    required TeacherDocType type,
    required String serverPath,
    String? sha256,
  }) async {
    final db = await database;
    await db.update(
      'teacher_docs',
      {
        'storage_path': serverPath,
        'file_sha256': sha256,
        'sync_state': 'synced',
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'class_name = ? AND forik = ? AND doc_type = ?',
      whereArgs: [className, forik, type.name],
    );
  }

  /// ডাউনলোড সফল — ফোনের পথ বসিয়ে `synced` করে।
  Future<void> markTeacherDocDownloaded({
    required String className,
    required String forik,
    required TeacherDocType type,
    required String filePath,
    required String ext,
    required int fileSize,
    String? sha256,
    String? mimeType,
  }) async {
    final db = await database;
    await db.update(
      'teacher_docs',
      {
        'file_path': filePath,
        'file_ext': ext,
        'mime_type': mimeType ?? TeacherDocument.mimeTypeForExt(ext),
        'file_size': fileSize,
        'file_sha256': sha256,
        'sync_state': 'synced',
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'class_name = ? AND forik = ? AND doc_type = ?',
      whereArgs: [className, forik, type.name],
    );
  }

  /// সার্ভারে ডক আছে কিন্তু ফোনে নেই (`cloud`) — "সার্ভার থেকে নামান" বাটন
  /// দেখায়।
  Future<void> markTeacherDocCloud({
    required String className,
    required String forik,
    required TeacherDocType type,
    required String serverPath,
    String? sha256,
  }) async {
    final db = await database;
    await db.update(
      'teacher_docs',
      {
        'storage_path': serverPath,
        'file_sha256': sha256,
        'sync_state': 'cloud',
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'class_name = ? AND forik = ? AND doc_type = ?',
      whereArgs: [className, forik, type.name],
    );
  }

  /// ফাইল মোছার পর (caller ফাইল মোছে) — সার্ভারে থাকলে `cloud`, নইলে রো মুছে।
  Future<void> clearTeacherDoc(
      String className, String forik, TeacherDocType type) async {
    final db = await database;
    final rows = await db.query('teacher_docs',
        columns: ['storage_path'],
        where: 'class_name = ? AND forik = ? AND doc_type = ?',
        whereArgs: [className, forik, type.name]);
    final hasServer =
        rows.isNotEmpty && (rows.first['storage_path'] as String? ?? '') != '';
    if (hasServer) {
      await db.update('teacher_docs', {'file_path': null, 'sync_state': 'cloud'},
          where: 'class_name = ? AND forik = ? AND doc_type = ?',
          whereArgs: [className, forik, type.name]);
    } else {
      await db.delete('teacher_docs',
          where: 'class_name = ? AND forik = ? AND doc_type = ?',
          whereArgs: [className, forik, type.name]);
    }
  }

  /// সার্ভারে পাঠানো বাকি ডক (`local`) — ফাইল না থাকা বাদ।
  Future<List<TeacherDocument>> pendingTeacherDocs({int limit = 20}) async {
    final db = await database;
    final rows = await db.query(
      'teacher_docs',
      where: "COALESCE(sync_state, 'local') != 'synced' "
          "AND COALESCE(sync_state, 'local') != 'cloud' "
          "AND file_path IS NOT NULL AND file_path != ''",
      limit: limit,
    );
    return rows.map(TeacherDocument.fromRow).toList();
  }

  /// ডাউনলোডের অপেক্ষায় থাকা সার্ভার-ডক (`cloud`)।
  Future<List<TeacherDocument>> cloudTeacherDocs() async {
    final db = await database;
    final rows = await db.query('teacher_docs',
        where: "COALESCE(sync_state, 'local') = 'cloud' "
            "AND storage_path IS NOT NULL AND storage_path != ''");
    return rows.map(TeacherDocument.fromRow).toList();
  }

  /// সার্ভারের ডক-তালিকা (pull.php থেকে) বসায়।
  ///
  /// নিয়ম (শিক্ষক-ছবির মতো): ফোনে `local`/`pending` থাকলে সার্ভারের ফাইল তার
  /// উপর **লেখে না** (নতুন স্ক্যান হারানোর ভয়) — বাকি ক্ষেত্রে হ্যাস মিললে
  /// `synced`, না মিললে `cloud` (সার্ভার-সংস্করণ জেতে)।
  ///
  /// রিটার্ন: অবস্থা বদলানো রো সংখ্যা।
  Future<int> applyServerTeacherDocs(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return 0;
    final db = await database;
    var touched = 0;
    await db.transaction((tx) async {
      for (final raw in rows) {
        final className = (raw['class_name'] as String? ?? '').trim();
        if (className.isEmpty) continue;
        final forik = (raw['forik'] as String? ?? '').trim();
        final type = TeacherDocType.values.firstWhere(
          (t) => t.name == (raw['doc_type'] as String? ?? '').trim(),
          orElse: () => TeacherDocType.FORM,
        );
        if (type == TeacherDocType.PHOTO) continue; // ছবি `teachers`-এ
        final storagePath = (raw['storage_path'] as String? ?? '').trim();
        final sha = (raw['file_sha256'] as String? ?? '').trim();
        final capturedBy = raw['captured_by'] as String?;

        final localRows = await tx.query('teacher_docs',
            columns: ['file_path', 'file_sha256', 'sync_state'],
            where: 'class_name = ? AND forik = ? AND doc_type = ?',
            whereArgs: [className, forik, type.name]);
        final local = localRows.isEmpty ? null : localRows.first;

        if (local == null) {
          if (storagePath.isEmpty) continue; // দুই জায়গাতেই নেই
          await tx.insert('teacher_docs', {
            'class_name': className,
            'forik': forik,
            'doc_type': type.name,
            'file_path': null,
            'file_ext': null,
            'storage_path': storagePath,
            'file_sha256': sha.isEmpty ? null : sha,
            'sync_state': 'cloud',
            'captured_at': raw['captured_at'] == null
                ? null
                : '${raw['captured_at']}',
            'captured_by': capturedBy,
            'updated_at': DateTime.now().toIso8601String(),
          });
          touched++;
          continue;
        }

        final state = (local['sync_state'] as String?) ?? 'local';
        if (state == 'local' || state == 'pending') {
          continue; // ফোনের নতুন স্ক্যান আগে সার্ভারে যাক
        }
        if (storagePath.isEmpty) continue;
        final localPath = (local['file_path'] as String?) ?? '';
        final localSha = (local['file_sha256'] as String?) ?? '';
        final same = localPath.isNotEmpty &&
            localSha.isNotEmpty &&
            localSha.toLowerCase() == sha.toLowerCase();
        await tx.update(
          'teacher_docs',
          {
            'storage_path': storagePath,
            'file_sha256': sha.isEmpty ? null : sha,
            'sync_state': same ? 'synced' : 'cloud',
            'updated_at': DateTime.now().toIso8601String(),
          },
          where: 'class_name = ? AND forik = ? AND doc_type = ?',
          whereArgs: [className, forik, type.name],
        );
        touched++;
      }
    });
    return touched;
  }

  /// **ফাইল থেকে** শিক্ষক-তালিকা ইম্পোর্ট (যেকোনো মাদ্রাসার নিজের xlsx)।
  ///
  /// ফাইলে দুই ধরনের শিট থাকতে পারে — যেমনটি এই অ্যাপের বান্ডেল ফাইলে আছে:
  /// * ক্লাস-ভিত্তিক (`CLASS_NAME`, `FORIK_NAME`, `TEACHER_NAME_B`, …)
  /// * প্রাতিষ্ঠানিক স্টাফ (`UID_NO`, `DEPT_NAME_B`, `DESIG_NAME_B`, …)
  ///
  /// দুটোই থাকলে আগে ক্লাস-তালিকা নেওয়া হয়, তারপর মোবাইল/নাম মিলিয়ে
  /// স্টাফ-তথ্য (UID · বিভাগ · পদবি) যোগ হয় বা হালনাগাদ হয়
  /// ([TeacherDirectory.mergeStaff]) — একই ব্যক্তি দুবার ঢোকে না।
  ///
  /// delete+seed **একই ট্রানজ্যাকশনে**, আর পার্স ব্যর্থ হলে
  /// [rethrowOnError] true হলে রোলব্যাক (পুরনো তালিকা অক্ষত)।
  ///
  /// ⚠️ শিক্ষকের ছবি/ডকুমেন্ট এখানে মুছে না — শুধু পরিচয়-সংক্রান্ত কলাম
  /// (`photo_*`) ব্যাচ-আপডেটেও ছোঁয়া হয় না, তাই ছবি ফাইল ও DB-র পাথ অক্ষত।
  Future<int> importTeachersFromBytes(
    List<int> bytes, {
    bool replaceExisting = true,
    bool rethrowOnError = true,
    TaskController? task,
  }) async {
    List<TeacherInfo> teachers;
    task?.checkpoint(); // S6: পড়ার আগে — এখনো কিছু লেখা হয়নি
    try {
      teachers = await Isolate.run(() => _parseTeacherBytes(bytes));
    } catch (e) {
      // excel-প্যাকেজ ভিন্ন ভিন্ন ত্রুটি ছুঁড়ে (UnsupportedError/FormatException/…) —
      // UI একটাই আকারে ধরতে পারে, তাই সবকিছু FormatException-এ বদলাই।
      if (rethrowOnError) {
        throw FormatException('শিক্ষক-ফাইল পড়া যায়নি (শুধু .xlsx)', e);
      }
      return 0;
    }
    if (teachers.isEmpty) {
      if (rethrowOnError) {
        throw const FormatException(
            'ফাইলে শিক্ষক-তালিকা পাওয়া যায়নি (CLASS_NAME বা UID_NO কলাম দরকার)');
      }
      return 0;
    }
    final db = await database;
    // S6: লেখা শুরুর ঠিক আগে শেষ ক্যানসেল-সুযোগ (এর পরে আর বাতিল নয়)
    task?.checkpoint();
    task?.committing(label: 'শিক্ষক-তালিকা লেখা হচ্ছে...');
    return await db.transaction((txn) async {
      if (replaceExisting) {
        await txn.delete('teachers');
      }
      final batch = txn.batch();
      for (final t in teachers) {
        batch.insert('teachers', t.toMap(),
            conflictAlgorithm: ConflictAlgorithm.ignore);
        // ইতোমধ্যে থাকা রো (replaceExisting=false) — শুধু প্রাতিষ্ঠানিক তথ্য বসাও
        if (t.uid != null || t.department.isNotEmpty || t.designation.isNotEmpty) {
          batch.update(
            'teachers',
            {
              if (t.uid != null) 'uid': t.uid,
              if (t.department.isNotEmpty) 'department': t.department,
              if (t.designation.isNotEmpty) 'designation': t.designation,
            },
            where: 'class_name = ? AND forik = ?',
            whereArgs: [t.className, t.forik],
          );
        }
      }
      await batch.commit(noResult: true);
      return Sqflite.firstIntValue(
              await txn.rawQuery('SELECT COUNT(*) FROM teachers')) ??
          0;
    });
  }

  /// isolate-এর ভেতরে চলে (ফাইলের দুই ধরনের শিট একসাথে মিলিয়ে ফেরে)।
  static List<TeacherInfo> _parseTeacherBytes(List<int> bytes) {
    final classes = TeacherDirectory.parseFromBytes(bytes);
    final staff = TeacherDirectory.parseInfoFromBytes(bytes);
    if (classes.isEmpty && staff.isEmpty) return const <TeacherInfo>[];
    return TeacherDirectory.mergeStaff(classes, staff);
  }

  /// **S3 — মাস্টার-ফাইলের শিক্ষক/স্টাফ ডিরেক্টরি বসানো** (`teachers` টেবিল)।
  ///
  /// ⚠️ ছবি/ডকের কলাম **কখনো ছোঁয়া হয় না** — `photo_path` ·
  /// `photo_server_path` · `photo_sha256` · `photo_sync_state` · `photo_server_at` ·
  /// `photo_by` আগের মতোই থাকে; তাই ফাইল-থেকে-লেখক-আপলোড করা ছবি হারায় না।
  ///
  /// নতুন রো → insert; থাকলে → শুধু **অ-খালি** মান দিয়ে update (খালি মান পুরনো
  /// লেখা মোছে না — `importTeachersFromBytes`-এর সমান নীতি)।
  ///
  /// রিটার্ন: (inserted, updated)।
  Future<({int inserted, int updated})> upsertTeacherDirectory(
    List<TeacherInfo> teachers, {
    TaskController? task,
  }) async {
    if (teachers.isEmpty) return (inserted: 0, updated: 0);
    final db = await database;
    task?.checkpoint(); // লেখার আগে শেষ ক্যানসেল-সুযোগ (S6)
    task?.committing(label: 'শিক্ষক-তালিকা লেখা হচ্ছে...');
    var inserted = 0;
    var updated = 0;
    await db.transaction((tx) async {
      for (final t in teachers) {
        final className = t.className.trim();
        if (className.isEmpty) continue;
        final exists = (await tx.query('teachers',
                columns: ['class_name'],
                where: 'class_name = ? AND forik = ?',
                whereArgs: [className, t.forik]))
            .isNotEmpty;
        if (!exists) {
          await tx.insert('teachers', {
            'class_name': className,
            'forik': t.forik,
            'name_bn': t.nameBn,
            'name_en': t.nameEn,
            'mobile': t.mobile,
            'uid': t.uid,
            'department': t.department,
            'designation': t.designation,
          });
          inserted++;
          continue;
        }
        final map = <String, Object?>{};
        if (t.nameBn.isNotEmpty) map['name_bn'] = t.nameBn;
        if (t.nameEn.isNotEmpty) map['name_en'] = t.nameEn;
        if (t.mobile.isNotEmpty) map['mobile'] = t.mobile;
        if (t.uid != null) map['uid'] = t.uid;
        if (t.department.isNotEmpty) map['department'] = t.department;
        if (t.designation.isNotEmpty) map['designation'] = t.designation;
        if (map.isNotEmpty) {
          await tx.update('teachers', map,
              where: 'class_name = ? AND forik = ?',
              whereArgs: [className, t.forik]);
        }
        updated++;
      }
    });
    return (inserted: inserted, updated: updated);
  }

  /// শিক্ষক-তালিকা মুছে bundled xlsx থেকে নতুন করে সিড। রিটার্ন: পুনরুদ্ধারের পরে মোট শিক্ষক সংখ্যা।
  ///
  /// delete+seed **একই ট্রানজেকশনে**: asset পড়া/পার্স ব্যর্থ হলে রোলব্যাক হয়ে
  /// পুরনো তালিকা অক্ষত থাকে (আগে ব্যর্থতায় টেবিল খালি হয়ে যেত)।
  Future<int> restoreTeacherSeed() async {
    final db = await database;
    return await db.transaction((txn) async {
      await txn.delete('teachers');
      return await _seedTeachersFromAsset(txn, rethrowOnError: true);
    });
  }

  /// কেস নোট টেবিল — আলাদা টেবিল বলে JSON/Excel ইমপোর্টে হারায় না।
  Future _createCaseNotesTable(Database db) async {
    await db.execute('''
    CREATE TABLE IF NOT EXISTS case_notes(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      dakhila TEXT NOT NULL,
      note_date TEXT NOT NULL,
      category TEXT,
      title TEXT,
      details TEXT NOT NULL,
      created_at TEXT,
      updated_at TEXT
    )
    ''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_case_notes_dakhila ON case_notes(dakhila)');
  }

  /// এক ছাত্রের সব কেস নোট (সর্বশেষ তৈরি আগে)।
  Future<List<CaseNote>> getCaseNotes(String dakhila) async {
    final db = await database;
    final rows = await db.query('case_notes',
        where: 'dakhila = ?', whereArgs: [dakhila], orderBy: 'created_at DESC');
    return rows.map(CaseNote.fromRow).toList();
  }

  /// সব কেস নোট (provider-এর কেন্দ্রীয় ক্যাশের জন্য)।
  Future<List<CaseNote>> getAllCaseNotes() async {
    final db = await database;
    final rows = await db.query('case_notes', orderBy: 'created_at DESC');
    return rows.map(CaseNote.fromRow).toList();
  }

  /// কেস নোট যোগ/সম্পাদনা (id থাকলে সেই রো replace)।
  Future<bool> upsertCaseNote(CaseNote note) async {
    try {
      final db = await database;
      await db.insert('case_notes', note.toRow(),
          conflictAlgorithm: ConflictAlgorithm.replace);
      return true;
    } catch (e) {
      debugPrint('upsertCaseNote failed: $e');
      return false;
    }
  }

  /// কেস নোট মুছে ফেলা — রিটার্ন: মুছে ফেলা রো সংখ্যা।
  Future<int> deleteCaseNote(int id) async {
    final db = await database;
    return await db.delete('case_notes', where: 'id = ?', whereArgs: [id]);
  }

  Future _createDocumentsTable(Database db) async {
    await db.execute('''
    CREATE TABLE IF NOT EXISTS documents(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      dakhila TEXT NOT NULL,
      doc_type TEXT NOT NULL CHECK(doc_type IN ('PHOTO','BIRTH','FORM')),
      file_path TEXT NOT NULL,
      file_ext TEXT NOT NULL,
      mime_type TEXT,
      file_size INTEGER,
      status INTEGER DEFAULT 1,
      updated_at TEXT,
      -- v26: ব্যর্থতার কারণ/ব্যাকঅফ (পুরনো DB-তে _upgradeToV26 যোগ করে)
      sync_error_code TEXT,
      sync_error TEXT,
      sync_attempts INTEGER NOT NULL DEFAULT 0,
      next_retry_at TEXT,
      FOREIGN KEY(dakhila) REFERENCES students(dakhila) ON DELETE CASCADE,
      UNIQUE(dakhila, doc_type)
    )
    ''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_doc_dakhila_type ON documents(dakhila, doc_type)');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_doc_retry ON documents(next_retry_at)');
  }

  /// সার্ভার থেকে আসা সংখ্যা নিরাপদে পড়া।
  ///
  /// MySQL/MariaDB-এর `BIGINT` কলাম mysqli-তে **স্ট্রিং** হয়ে আসে (`"1234"`),
  /// আর `INT` আসে `int` — তাই `as int?` কাস্ট করলে সার্ভার-পুল একটি TypeError-এ
  /// ভেঙে যায় (সিঙ্ক নীরবে বন্ধ হয়ে যায়)। এই হেল্পার সেটা এড়ায়।
  static int? _asIntOrNull(Object? v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) {
      final s = v.trim();
      if (s.isEmpty) return null;
      return int.tryParse(s);
    }
    return null;
  }

  Future _addColumnIfMissing(
      Database db, String table, String columnDef) async {
    final cols = await db.rawQuery('PRAGMA table_info($table)');
    final names = cols.map((c) => (c['name'] as String?) ?? '').toSet();
    final name = columnDef.split(' ').first;
    if (!names.contains(name)) {
      await db.execute('ALTER TABLE $table ADD COLUMN $columnDef');
    }
  }

  /// ছাত্র-টেবিলের ইনডেক্স — fresh install (`_createDB`), v2 আপগ্রেড ও v14
  /// আপগ্রেড তিন জায়গা থেকেই ডাকা হয়। `IF NOT EXISTS` থাকায় বারবার চালানো
  /// নিরাপদ (কোনো ডেটা/স্ট্যাটাস বদলায় না)।
  ///
  /// * `idx_students_forik` — শুধু ফরিক দিয়ে ফিল্টার/গ্রুপ (`getForikStats()`)
  ///   ও `getForiksForClass()`-এর forik_no অংশ।
  /// * `idx_students_class_forik` — ক্লাস দিয়ে ফিল্টার/গ্রুপ। `class_name`
  ///   বাঁ-দিকের কলাম হওয়ায় শুধু-ক্লাস কোয়েরিও (getAllStudents(classFilter:),
  ///   getDistinctClasses(), getTeachers()-এর সাবকোয়েরি) এই ইনডেক্সই ব্যবহার
  ///   করে — তাই আলাদা class_name-only ইনডেক্স লাগে না।
  ///
  /// `stu_name`-এ ইনডেক্স **ইচ্ছাকৃতভাবে নেই**: সার্চ `%term%` (লিডিং
  /// wildcard) দিয়ে LIKE চালায়, যেখানে ইনডেক্স ব্যবহারই হয় না — শুধু লিখন
  /// ধীর হতো। (review M6)
  Future _createIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_students_forik ON students(forik_no)',
    );
    await db.execute('CREATE INDEX IF NOT EXISTS idx_students_class_forik '
        'ON students(class_name, forik_no)');
  }

  /// বান্ডেল `Data_basic.json` থেকে ছাত্র তালিকা সিড — **শুধু ডেমো/ডেভেলপমেন্টের জন্য**।
  ///
  /// ⚠️ **ফ্রেশ ইনস্টলে এটি আর চলে না** (v19) — নিজে থেকে কোনো মাদ্রাসার তালিকা
  /// ঢোকানো বন্ধ, কারণ অন্য মাদ্রাসার ছাত্র-নাম-মোবাইল ভুল ফোনে চলে আসত। এখন
  /// ফ্রেশ ইনস্টল খালি থাকে; ব্যবহারকারী নিজের এক্সেল ইম্পোর্ট করে, অথবা
  /// ওনবোর্ডিং-এর "ডেমো তথ্য দেখুন" চাপলে এই ফাংশনটি কল করা হয় ([seedBundledDemo]).
  ///
  /// ডেটা ইতোমধ্যে থাকলে কিছুই হয় না (idempotent)।
  Future<void> importJsonIfEmpty({bool force = false}) async {
    final db = await instance.database;
    final count = Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM students')) ??
        0;
    if (count > 0) return;
    // ফ্রেশ ইনস্টলে নিজে থেকে ঢোকাব না — শুধু force/ডেমো পাথে
    if (!force && (await dataSource()) != DataSource.bundled) return;
    await _seedBundledStudents(db);
  }

  /// ডেমো/মালিক-মাদ্রাসার জন্য: বান্ডেল ছাত্র-তালিকা + শিক্ষক-তালিকা লোড।
  ///
  /// ওনবোর্ডিং স্ক্রিনের "ডেমো তথ্য দেখুন" বোতাম এটি কল করে এবং
  /// `data_source=bundled` লিখে দেয় (পরে UI-তে ডেমো-ব্যাজ দেখানো যায়)।
  /// রিটার্ন: ছাত্র-সংখ্যা।
  Future<int> seedBundledDemo() async {
    final db = await database;
    await _seedTeachersFromAsset(db);
    final students = Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM students')) ??
        0;
    if (students == 0) {
      await _seedBundledStudents(db);
    }
    await markOnboarded(DataSource.bundled);
    return Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM students')) ??
        0;
  }

  Future<void> _seedBundledStudents(Database db) async {
    final String data = await rootBundle.loadString('assets/Data_basic.json');
    // 1.6MB JSON ডিকোড + হাজার খানেক রেকর্ড ম্যাপিং main isolate-এর বাইরে —
    // নাহলে প্রথম রানে UI freeze/ANR হয়।
    final List<Map<String, dynamic>> maps =
        await Isolate.run(() => Student.parseJsonToMaps(data));
    final Batch batch = db.batch();
    for (final m in maps) {
      batch.insert('students', m, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  Future<List<Student>> getAllStudents(
      {String? forikFilter, String? classFilter}) async {
    final db = await database;
    final where = <String>[];
    final args = <dynamic>[];
    if (classFilter != null && classFilter.isNotEmpty) {
      where.add('class_name = ?');
      args.add(classFilter);
    }
    if (forikFilter != null && forikFilter.isNotEmpty) {
      where.add('forik_no = ?');
      args.add(forikFilter);
    }
    final maps = await db.query(
      'students',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: where.isEmpty ? null : args,
      orderBy: 'CAST(dakhila AS INTEGER) ASC',
    );
    return maps.map((m) => _mapToStudent(m)).toList();
  }

  /// দাখিলা দিয়ে এক ছাত্র (সম্পাদনার আগে-পরে তুলনার জন্য)।
  Future<Student?> getStudentByDakhila(String dakhila) async {
    final db = await database;
    final maps = await db.query('students',
        where: 'dakhila = ?', whereArgs: [dakhila], limit: 1);
    return maps.isEmpty ? null : _mapToStudent(maps.first);
  }

  /// এক ছাত্রের সব ডকুমেন্ট — ক্লাস/ফরিক বদলে ফাইল-মুভের জন্য।
  Future<List<StudentDocument>> getStudentDocuments(String dakhila) async {
    final db = await database;
    final rows =
        await db.query('documents', where: 'dakhila = ?', whereArgs: [dakhila]);
    return rows.map(StudentDocument.fromRow).toList();
  }

  /// স্তর ২: ক্লাস/ফরিক বদলানোর পরে এক ট্রানজেকশনে students রো
  /// (নতুন ক্লাস/ফরিক/লেভেল + নতুন image_path) ও documents পাথ আপডেট।
  Future<bool> applyStudentMove({
    required Student updated,
    required Map<int, String> docIdToNewPath,
    required String? newImagePath,
  }) async {
    final db = await database;
    try {
      await db.transaction((txn) async {
        for (final e in docIdToNewPath.entries) {
          await txn.update('documents', {'file_path': e.value},
              where: 'id = ?', whereArgs: [e.key]);
        }
        // is_edited: 1 — কাস্টম ইমপোর্টে এই রেকর্ডের সম্পাদনা সংরক্ষিত থাকবে (স্তর ৬)
        await txn.update(
            'students',
            {...updated.toMap(), 'is_edited': 1, 'sync_state': 'pending'},
            where: 'dakhila = ?',
            whereArgs: [updated.dakhila]);
      });
      return true;
    } catch (e) {
      debugPrint('applyStudentMove failed: $e');
      return false;
    }
  }

  Future<void> updateImage(String dakhila, String path) async {
    final db = await database;
    await db.update(
      'students',
      {'image_path': path, 'is_captured': 1},
      where: 'dakhila = ?',
      whereArgs: [dakhila],
    );
    // 3-Doc: PHOTO ডকুমেন্ট হিসেবেও সেভ (total_docs recalc সহ)
    final ext = path.contains('.') ? path.split('.').last.toLowerCase() : 'jpg';
    await upsertDocument(StudentDocument(
      dakhila: dakhila,
      type: DocType.PHOTO,
      filePath: path,
      ext: ext,
      mimeType: 'image/jpeg',
      status: 1,
    ));
  }

  /// ডকুমেন্ট INSERT OR REPLACE + students.total_docs recalc।
  /// S2: নতুন/বদলানো ডক `sync_state='pending'` — ক্লাউড-সিঙ্ক চালু থাকলে
  /// পরের সুযোগে সার্ভারে উঠবে (নেট-না-থাকলে কিছুই হারায় না)।
  Future<void> upsertDocument(StudentDocument doc) async {
    final db = await database;
    final row = doc.toRow()..['sync_state'] = 'pending';
    await db.insert('documents', row,
        conflictAlgorithm: ConflictAlgorithm.replace);
    await _recalcTotalDocs(db, doc.dakhila);
  }

  /// নির্দিষ্ট টাইপের ডকুমেন্ট মুছে ফেলে + total_docs recalc।
  Future<void> deleteDocument(String dakhila, DocType type) async {
    final db = await database;
    await db.delete('documents',
        where: 'dakhila = ? AND doc_type = ?', whereArgs: [dakhila, type.name]);
    await _recalcTotalDocs(db, dakhila);
  }

  /// সরল ইনসার্ট-সহায়ক (টেস্ট/সিড): ext ও mime পাথ থেকে অনুমিত করে।
  Future<void> insertDocument(
      String dakhila, String type, String path) async {
    final dot = path.lastIndexOf('.');
    final ext = dot >= 0 ? path.substring(dot + 1).toLowerCase() : 'jpg';
    final doc = StudentDocument(
      dakhila: dakhila,
      type: DocType.values.firstWhere(
          (t) => t.name == type.toUpperCase(),
          orElse: () => DocType.PHOTO),
      filePath: path,
      ext: ext,
      mimeType: StudentDocument.mimeTypeForExt(ext),
    );
    await upsertDocument(doc);
  }

  /// নির্দিষ্ট দাখিলার সব ডকুমেন্ট (টেস্ট/যাচাই-বান্ধব)।
  Future<List<StudentDocument>> getDocuments(String dakhila) async {
    final db = await database;
    final rows = await db.query('documents', where: 'dakhila = ?',
        whereArgs: [dakhila]);
    return rows.map(StudentDocument.fromRow).toList();
  }

  /// সব ডকুমেন্ট: dakhila → (DocType → StudentDocument)।
  Future<Map<String, Map<DocType, StudentDocument>>>
      getAllDocumentsMap() async {
    final db = await database;
    final rows = await db.query('documents');
    final map = <String, Map<DocType, StudentDocument>>{};
    for (final r in rows) {
      final doc = StudentDocument.fromRow(r);
      map.putIfAbsent(doc.dakhila, () => {})[doc.type] = doc;
    }
    return map;
  }

  Future<void> _recalcTotalDocs(DatabaseExecutor db, String dakhila) async {
    final count = Sqflite.firstIntValue(await db.rawQuery(
            'SELECT COUNT(*) FROM documents WHERE dakhila = ? AND status = 1',
            [dakhila])) ??
        0;
    await db.update('students', {'total_docs': count},
        where: 'dakhila = ?', whereArgs: [dakhila]);
  }

  /// স্তর ১ সম্পাদনা: নিরাপদ ফিল্ড (নাম/পিতা/মোবাইল/ঠিকানা/নম্বর/বছর) আপডেট।
  /// [values] DB-স্কিমা কী (stu_name, father_name, ...) নেয়; দাখিলা বদলায় না।
  /// `is_edited` ফ্ল্যাগ বসায় — কাস্টম ইমপোর্টে সম্পাদনা সংরক্ষিত হয় (স্তর ৬)।
  /// S2: `sync_state='pending'` — pull-এ সার্ভারের মান এই রো চাপা দেবে না।
  Future<void> updateStudentInfo(
      String dakhila, Map<String, dynamic> values) async {
    final db = await database;
    await db.update(
      'students',
      {...values, 'is_edited': 1, 'sync_state': 'pending'},
      where: 'dakhila = ?',
      whereArgs: [dakhila],
    );
  }

  /// [forikFilter]/[classFilter] দিলে সেই সীমার মধ্যেই সার্চ হবে।
  Future<List<Student>> search(String query,
      {String? forikFilter, String? classFilter}) async {
    final db = await database;
    // ফিক্স: LIKE wildcard escape — ব্যবহারকারীর %/_ লিখলে আক্ষরিক অক্ষর হিসেবে
    // ম্যাচ হয় (নইলে '%' দিলে সবাই, '_' দিলে যেকোনো এক অক্ষর ম্যাচ করত)।
    final escaped = query
        .replaceAll('\\', '\\\\')
        .replaceAll('%', '\\%')
        .replaceAll('_', '\\_');
    String where =
        "(dakhila LIKE ? ESCAPE '\\' OR stu_name LIKE ? ESCAPE '\\')";
    final List<dynamic> args = ['%$escaped%', '%$escaped%'];
    if (classFilter != null && classFilter.isNotEmpty) {
      where += ' AND class_name = ?';
      args.add(classFilter);
    }
    if (forikFilter != null && forikFilter.isNotEmpty) {
      where += ' AND forik_no = ?';
      args.add(forikFilter);
    }
    final List<Map<String, dynamic>> maps = await db.query(
      'students',
      where: where,
      whereArgs: args,
      orderBy: 'CAST(dakhila AS INTEGER) ASC',
    );
    return maps.map((m) => _mapToStudent(m)).toList();
  }

  /// ক্যাপচার রিসেট — ছবি ডিলিটের পর রেকর্ড আবার "বাকি" হয়।
  Future<void> clearImage(String dakhila) async {
    final db = await database;
    // PHOTO ডকুমেন্টও বাদ (total_docs recalc সহ)
    await db.delete('documents',
        where: 'dakhila = ? AND doc_type = ?',
        whereArgs: [dakhila, DocType.PHOTO.name]);
    await db.update(
      'students',
      {'image_path': null, 'is_captured': 0},
      where: 'dakhila = ?',
      whereArgs: [dakhila],
    );
    await _recalcTotalDocs(db, dakhila);
  }

  /// ফরিক-ভিত্তিক প্রগ্রেস (মোট/তোলা) — প্রগ্রেস chips-এর জন্য।
  Future<List<ForikStat>> getForikStats({String? classFilter}) async {
    final db = await database;
    String where = '';
    final args = <dynamic>[];
    if (classFilter != null && classFilter.isNotEmpty) {
      where = 'WHERE class_name = ?';
      args.add(classFilter);
    }
    final rows = await db.rawQuery(
      'SELECT forik_no, COUNT(*) AS total, '
      'COALESCE(SUM(is_captured), 0) AS captured FROM students $where '
      'GROUP BY forik_no ORDER BY CAST(forik_no AS INTEGER) ASC',
      args.isEmpty ? null : args,
    );
    return rows.map(ForikStat.fromRow).toList();
  }

  /// **ক্লাস-সংজ্ঞা ফাইল থেকে বসানো** (মাস্টার ফাইলের `Classes` শিট)।
  ///
  /// [rows]-এর প্রতিটি মান: `class_name` (আবশ্যিক), `display_name`, `level`
  /// (সংখ্যা), `is_active`, `sort_hint`। কোনো ক্লাস-নাম খালি হলে রো বাদ।
  /// রিটার্ন: বসানো রো-সংখ্যা।
  Future<int> saveClassDefs(List<Map<String, dynamic>> rows) async {
    final db = await database;
    final prepared = <Map<String, dynamic>>[];
    for (final r in rows) {
      final name = (r['class_name'] ?? '').toString().trim();
      if (name.isEmpty) continue;
      final levelRaw = (r['level'] ?? '').toString().trim();
      final activeRaw = (r['is_active'] ?? '').toString().trim().toLowerCase();
      prepared.add({
        'class_name': name,
        'display_name': (r['display_name'] ?? '').toString().trim().isEmpty
            ? name
            : (r['display_name']).toString().trim(),
        'level': int.tryParse(levelRaw),
        // "0"/"false"/"না" = বন্ধ; অন্য সব = চালু
        'is_active': (activeRaw == '0' || activeRaw == 'false' || activeRaw == 'না')
            ? 0
            : 1,
        'sort_hint': (r['sort_hint'] ?? '').toString().trim(),
      });
    }
    if (prepared.isEmpty) return 0;
    await db.transaction((txn) async {
      await txn.delete('class_defs');
      final batch = txn.batch();
      for (final m in prepared) {
        batch.insert('class_defs', m,
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
    });
    return prepared.length;
  }

  /// সব ক্লাস-সংজ্ঞা (ক্রম অনুযায়ী) — খালি থাকলে `[]`।
  Future<List<Map<String, dynamic>>> getClassDefs() async {
    final db = await database;
    return db.query('class_defs', orderBy: '''
      level IS NULL ASC, level ASC, class_name COLLATE NOCASE ASC
    ''');
  }

  /// ডিস্টিংক্ট ক্লাস লিস্ট — ক্লাস ফিল্টার dropdown-এর জন্য।
  ///
  /// **সাজানোর ক্রম** `class_defs.level` থেকে (মাস্টার ফাইলের `Classes` শিট) —
  /// ফাইল না থাকলে আগের মতো `students.class_level` ব্যবহার হয়। ফাইলের ক্রম
  /// **সবসময় প্রাধান** — তাই মাদ্রাসা নিজের শিক্ষা-ক্রম ঠিক করতে পারে।
  Future<List<String>> getDistinctClasses() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT s.class_name AS class_name,
             MIN(CAST(NULLIF(s.class_level, '') AS INTEGER)) AS level_order,
             MIN(d.level) AS def_level,
             MIN(CAST(NULLIF(d.sort_hint, '') AS INTEGER)) AS hint
      FROM students s
      LEFT JOIN class_defs d ON d.class_name = s.class_name
      WHERE s.class_name IS NOT NULL AND s.class_name != ''
      GROUP BY s.class_name
      ORDER BY
        def_level IS NULL ASC,
        def_level ASC,
        hint IS NULL ASC,
        hint ASC,
        level_order IS NULL ASC,
        level_order ASC,
        s.class_name COLLATE NOCASE ASC
    ''');
    return rows
        .map((r) => (r['class_name'] as String?) ?? '')
        .where((c) => c.isNotEmpty)
        .toList();
  }

  /// ক্লাসভিত্তিক ফরিক লিস্ট (ক্লাস null হলে সব ফরিক)।
  Future<List<String>> getForiksForClass({String? className}) async {
    final db = await database;
    String where = "forik_no IS NOT NULL AND forik_no != ''";
    final args = <dynamic>[];
    if (className != null && className.isNotEmpty) {
      where += ' AND class_name = ?';
      args.add(className);
    }
    final rows = await db.rawQuery(
      'SELECT DISTINCT forik_no FROM students WHERE $where '
      'ORDER BY CAST(forik_no AS INTEGER) ASC',
      args.isEmpty ? null : args,
    );
    return rows
        .map((r) => (r['forik_no'] as String?) ?? '')
        .where((f) => f.isNotEmpty)
        .toList();
  }

  /// স্তর ৬: কাস্টম ইমপোর্টে অ্যাপে সম্পাদিত (is_edited=1) রেকর্ডের
  /// যে কলামগুলো ইমপোর্টের বদলে সংরক্ষিত থাকে। ক্লাস/ফরিকসহ — নইলে
  /// সম্পাদনার পরে ফাইল নতুন ফোল্ডারে থাকা অবস্থায় ডেটা পুরনো হয়ে যেত।
  ///
  /// **ফলাফল-কলাম (avg_num_*) ইচ্ছাকৃতভাবে বাদ** — সেগুলো শিক্ষক এডিট করেন না,
  /// লাইভ অ্যাডমিন প্যানেল থেকেই আসে। আগে এখানে থাকায় নতুন ফলাফলসহ ফাইল
  /// ইমপোর্ট করলেও ফোনের পুরনো result ফেরত চাপিয়ে বসত (is_edited=1 হলে);
  /// এখন ফলাফল সবসময় ফাইল/সার্ভারের মান অনুসরণ করে ([_serverResultCols] দ্রষ্টব্য)।
  static const List<String> _preservedEditableCols = [
    'stu_name',
    'father_name',
    'mother_name',
    'guardian_mobile',
    'dakhila_year',
    'class_name',
    'forik_no',
    'class_level',
    'marhala',
    'exam_year',
    'birth_date',
    'birth_certificate_no',
    'address_vill',
    'address_po',
    'address_ps',
    'address_dist',
  ];

  /// নামের ইংরেজি/আরবী রূপ — বান্ডেল ডেটায় এসব কলাম কখনো আসে না বলে
  /// কাস্টম ইমপোর্টে is_edited নির্বিশেষেই সংরক্ষিত থাকে (replaceAllStudents)।
  static const List<String> _preservedNameCols = [
    'stu_name_en',
    'stu_name_ar',
    'father_name_en',
    'father_name_ar',
    'mother_name_en',
    'mother_name_ar',
  ];

  ///
  /// ফিক্স (2026-09-19): দাখিলা নম্বরই ছাত্রের স্থায়ী পরিচয় — একই দাখিলা
  /// ভিন্ন বছরে = **একই ব্যক্তি** (নতুন ব্যাচ নয়)। তাই capture/edited/নাম/
  /// ডক-প্রিজার্ভ এখন শুধু **দাখিলা-মিলে** ঘটে; বছর-যাচাই নেই। ইমপোর্টে
  /// না-থাকা দাখিলা মানে সেই ছাত্র এই বছরের তালিকায় নেই — তার ডক-স্লট
  /// বাদ যাবে (পুরনো আচরণই), ফাইল ডিস্কে অক্ষত থাকে।
  /// `preserveCaptures: false` দিলে সম্পূর্ণ তাজা ইমপোর্ট (কিছুই বহন নয়)।
  Future<ReplaceReport> replaceAllStudents(List<Map<String, dynamic>> maps,
      {bool preserveCaptures = true}) async {
    final db = await database;
    final report = ReplaceReport();
    await db.transaction((txn) async {
      final old = await txn.query('students', columns: [
        'dakhila',
        'image_path',
        'is_captured',
        'is_edited',
        ..._preservedEditableCols,
        ..._preservedNameCols,
      ]);
      final captureByDakhila = <String, String?>{
        for (final r in old)
          if ((r['is_captured'] as int?) == 1)
            (r['dakhila'] as String? ?? ''): r['image_path'] as String?,
      };
      final editedByDakhila = <String, Map<String, dynamic>>{
        for (final r in old)
          if ((r['is_edited'] as int?) == 1)
            (r['dakhila'] as String? ?? ''): r,
      };
      final namesByDakhila = <String, Map<String, dynamic>>{
        for (final r in old)
          (r['dakhila'] as String? ?? ''): {
            for (final col in _preservedNameCols) col: r[col],
          }
      };
      // ইন্টিগ্রিটি ফিক্স: FK cascade চালু থাকায় students মুছলে documents rows-ও
      // মুছে যেত — তাই আগে স্ন্যাপশট নিয়ে নতুন ছাত্র বসানোর পরে ফিরিয়ে বসানো
      // হয় (নতুন ডেটায় যাদের দাখিলা আছে কেবল তাদের ডক)।
      final docRows = await txn.query('documents');
      await txn.delete('students');
      final batch = txn.batch();
      for (final source in maps) {
        final m = Map<String, dynamic>.from(source);
        final dakhila = m['dakhila'] as String? ?? '';
        // দাখিলা-মিল = একই ছাত্র — capture বহন (বছর-যাচাই নেই)
        if (preserveCaptures && captureByDakhila.containsKey(dakhila)) {
          m['image_path'] = captureByDakhila[dakhila];
          m['is_captured'] = 1;
        }
        final edited = editedByDakhila[dakhila];
        if (edited != null) {
          for (final col in _preservedEditableCols) {
            final oldV = edited[col];
            if (oldV is String && oldV.isNotEmpty) m[col] = oldV;
          }
          m['is_edited'] = 1;
        }
        final oldNames = namesByDakhila[dakhila];
        if (oldNames != null) {
          for (final col in _preservedNameCols) {
            final v = oldNames[col] as String?;
            if (v != null && v.isNotEmpty && (m[col] as String? ?? '').isEmpty) {
              m[col] = v;
            }
          }
        }
        batch.insert('students', m,
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
      // documents পুনঃস্থাপন — নতুন ডেটায় যাদের দাখিলা আছে কেবল তাদের ডক
      // (দাখিলা-মিল = একই ছাত্র, বছর-যাচাই নেই)।
      final keptDakhilas = <String>{
        for (final m in maps) (m['dakhila'] as String? ?? ''),
      };
      final docBatch = txn.batch();
      for (final r in docRows) {
        final d = (r['dakhila'] as String?) ?? '';
        if (d.isEmpty || !keptDakhilas.contains(d)) continue;
        docBatch.insert('documents', r,
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await docBatch.commit(noResult: true);
      // নতুন ডেটায় নেই এমন দাখিলার documents বাদ + total_docs recalc
      await txn.execute(
          'DELETE FROM documents WHERE dakhila NOT IN (SELECT dakhila FROM students)');
      await txn.execute(
          'UPDATE students SET total_docs = (SELECT COUNT(*) FROM documents '
          'WHERE documents.dakhila = students.dakhila)');
      report.imported = maps.length;
    });
    return report;
  }

  /// সব রেকর্ড মুছে ফেলে — পরের load()-এ বান্ডেল ডেটা আবার ইমপোর্ট হবে।
  /// ইন্টিগ্রিটি ফিক্স: documents টেবিলও সাফ হয় — আগে শুধু students মোছা হতো,
  /// তাই "ডাটা রিসেট"-এর পর বান্ডেল ডেটা ফিরে এলেও পুরনো ডকুমেন্ট (PHOTO/BIRTH/
  /// FORM) স্লট আবার যুক্ত হয়ে যেত; bundled-ডেটায় না-থাকা দাখিলার rows অনাথ
  /// পড়ে থাকত। ফাইলগুলো ডিস্কে (v2 ফোল্ডারে) অক্ষত থাকে — ব্যাকআপ/রিস্টোর
  /// দিয়ে ফিরিয়ে আনা যায়।
  Future<void> deleteAllStudents() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('documents');
      await txn.delete('students');
    });
  }

// -----------------------------------------------------------------------
  // S2: সার্ভার-সিঙ্ক (offline-first)
  // -----------------------------------------------------------------------

  /// সার্ভার students টেবিলের نص-কলাম — এগুলোই pull-এ বসানো হয়।
  /// ইচ্ছাকৃতভাবে বাদ: `image_path`, `is_captured`, `total_docs`, `is_edited`
  /// — এগুলো **এই ফোনের** অবস্থা (কার ছবি তোলা হয়েছে), সার্ভার সেটা জানে না।
  static const List<String> _serverStudentCols = [
    'stu_name', 'class_name', 'forik_no', 'father_name', 'guardian_mobile',
    'dakhila_year', 'class_level', 'marhala', 'exam_year', 'mother_name',
    'birth_date', 'birth_certificate_no', 'stu_name_en', 'stu_name_ar',
    'father_name_en', 'father_name_ar', 'mother_name_en', 'mother_name_ar',
    'avg_num_month', 'avg_num_1st', 'avg_num_2nd', 'avg_num_final',
    'address_vill', 'address_po', 'address_ps', 'address_dist',
    // v30: admin-নিয়ন্ত্রিত অন/অফ (সার্ভারই কর্তা; খালি এলে লোকাল মান থাকে)
    'status', 'status_date', 'status_note',
  ];

  /// **সার্ভার-কর্তৃত্বের কলাম** — কেন্দ্রীয়ভাবে লাইভ অ্যাডমিন প্যানেল থেকে
  /// আপডেট হয়।
  ///
  /// `is_edited=1` (শিক্ষক আগে কিছু এডিট করেছেন) হলে pull পুরো রো বাদ দিত; ফলে
  /// লাইভে ফলাফল বদলালেও ফোনে কখনো পৌঁছাত না (মাপা: ৩,৯৯৮ জন আটকে ছিল)।
  /// এখন এই কলামগুলো শুধু সার্ভারের মান দিয়ে মার্জ হয় — বাকি লোকাল সম্পাদনা
  /// (নাম/ঠিকানা/মোবাইল) আগের মতোই সুরক্ষিত থাকে।
  ///
  /// v30: `status*` — admin-এর অন/অফ/অবস্থা **সবসময় সার্ভারের মান** (এডিট
  /// করা রেকর্ডেও), নইলে নিষ্ক্রিয় ছাত্র ফোনে চিরকাল সক্রিয় দেখাত।
  static const List<String> _serverResultCols = [
    'avg_num_month', 'avg_num_1st', 'avg_num_2nd', 'avg_num_final',
    'status', 'status_date', 'status_note',
  ];

  /// সার্ভার থেকে নামানো তালিকা বসানোর ফল।
  /// * `added` — নতুন দাখিলা (এই ফোনে ছিল না)
  /// * `updated` — সার্ভারের মান বসানো হলো
  /// * `conflicts` — শিক্ষক নিজে সম্পাদনা করেছেন (is_edited=1); স্কুলের
  ///   কেন্দ্রীয় মান তার উপরে চাপানো হলো না, শুধু `synced_at` হালনাগাদ
  /// * `deactivated` — সার্ভারে মুছে-ফেলা (soft delete) → এই ফোন থেকেও বাদ
  Future<StudentApplyStats> applyServerStudents(
      List<Map<String, dynamic>> rows) async {
    final stats = StudentApplyStats();
    if (rows.isEmpty) return stats;
    final db = await database;
    await db.transaction((txn) async {
      for (final raw in rows) {
        final dakhila = (raw['dakhila'] as String? ?? '').trim();
        if (dakhila.isEmpty) continue;
        final deleted = raw['deleted_at'] != null;
        final found = await txn.query('students',
            where: 'dakhila = ?', whereArgs: [dakhila], limit: 1);
        final local = found.isEmpty ? null : found.first;

        if (deleted) {
          if (local != null) {
            // সাবধান: শুধু তালিকা থেকে বাদ যাবে — ছবি/ডক ফাইল ডিস্কে অক্ষত,
            // পরে অন্য বছর তালিকায় ফিরে এলে হাতে থাকবে।
            await txn.delete('students',
                where: 'dakhila = ?', whereArgs: [dakhila]);
            stats.deactivated++;
          }
          continue;
        }

        final m = <String, dynamic>{'dakhila': dakhila};
        for (final col in _serverStudentCols) {
          if (!raw.containsKey(col)) continue;
          final v = raw[col];
          // সার্ভারের খালি/NULL মান লোকাল মান মুছে ফেলে না: নাম En/Ar ফোনে
          // অটো-ফিল করা হতে পারে, আর সার্ভারে সেটি খালি থাকলে pull-এ সেগুলো
          // নীরবে মুছে যেত (ইমপোর্ট-পাথে সার্ভারের তালিকা বসানোর সময়ও)।
          if (v == null) continue;
          final s = v is String ? v : '$v';
          if (s.isEmpty) continue;
          m[col] = s;
        }
        m['synced_at'] =
            raw['updated_at'] == null ? null : '${raw['updated_at']}';

        if (local == null) {
          await txn.insert('students', m,
              conflictAlgorithm: ConflictAlgorithm.ignore);
          stats.added++;
        } else if ((local['is_edited'] as int?) == 1) {
          // শিক্ষকের সম্পাদনা প্রাধান্য পায় — তবে **ফলাফল নয়**: ফলাফল
          // কেন্দ্রীয় (লাইভ অ্যাডমিন) ডেটা, তাই is_edited=1 হলেও শুধু
          // avg_num_* কলামগুলো সার্ভারের মান দিয়ে মার্জ করি। সার্ভারে খালি
          // মান লোকাল মান মুছে না (নিচের m-এ খালি বাদ দেওয়া আছে)।
          final merged = <String, dynamic>{'synced_at': m['synced_at']};
          var resultsMerged = 0;
          for (final col in _serverResultCols) {
            final v = m[col];
            if (v == null) continue; // সার্ভারে খালি/NULL → লোকাল মান থাকুক
            if ('${local[col] ?? ''}' == '$v') continue;
            merged[col] = v;
            resultsMerged++;
          }
          if (resultsMerged > 0) {
            await txn.update('students', merged,
                where: 'dakhila = ?', whereArgs: [dakhila]);
            stats.updated++; // ডেটা সত্যিই বদলেছে
          } else {
            await txn.update('students', {'synced_at': m['synced_at']},
                where: 'dakhila = ?', whereArgs: [dakhila]);
            stats.conflicts++;
          }
        } else {
          await txn.update('students', m,
              where: 'dakhila = ?', whereArgs: [dakhila]);
          stats.updated++;
        }
      }
    });
    return stats;
  }

  /// সার্ভারের documents রেজিস্ট্রি মিলিয়ে নেওয়া: এই ফোনে যে ডক আগেই আছে
  /// কেবল তার `storage_path`/`server_at`/`captured_by` বসে (নকল ফাইল নামানো
  /// হয় না — ব্যান্ডউইথ বাঁচে)। এই ফোনে না-থাকা ডক `cloud_docs` রেজিস্ট্রিতে
  /// যায় (কোন ছবি অন্য শিক্ষক তুলেছেন — নামানোর তালিকা)।
  Future<int> applyServerDocuments(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return 0;
    final database0 = await database;
    var touched = 0;
    // একটিই ট্রানজেকশনে: মাঝপথে ব্যতিক্রম হলে অর্ধেক-প্রয়োগ হয়ে cloud_docs
    // রেজিস্ট্রি অসঙ্গত থাকে না (আগে প্রতি রো আলাদা await-এ চলত)।
    // ভেতরের `db` = ট্রানজেকশন-এক্সিকিউটর।
    await database0.transaction((db) async {
      for (final raw in rows) {
        final dakhila = (raw['dakhila'] as String? ?? '').trim();
        final type = '${raw['doc_type'] ?? ''}'.toUpperCase();
        if (dakhila.isEmpty || type.isEmpty) continue;
        if (raw['deleted_at'] != null) {
          await db.delete('cloud_docs',
              where: 'dakhila = ? AND doc_type = ?',
              whereArgs: [dakhila, type]);
          continue;
        }
        final storage =
            raw['storage_path'] == null ? null : '${raw['storage_path']}';
        final capturedBy =
            raw['captured_by'] == null ? null : '${raw['captured_by']}';
        final serverAt =
            raw['updated_at'] == null ? null : '${raw['updated_at']}';
        final existsOnPhone = Sqflite.firstIntValue(await db.rawQuery(
                'SELECT COUNT(*) FROM documents WHERE dakhila = ? AND doc_type = ?',
                [dakhila, type])) ??
            0;
        if (existsOnPhone > 0) {
          final n = await db.rawUpdate('''
            UPDATE documents SET storage_path = ?, server_at = ?, captured_by = ?,
              sync_state = CASE WHEN sync_state = 'pending' THEN 'pending' ELSE 'synced' END
            WHERE dakhila = ? AND doc_type = ?
          ''', [storage, serverAt, capturedBy, dakhila, type]);
          await db.delete('cloud_docs',
              where: 'dakhila = ? AND doc_type = ?',
              whereArgs: [dakhila, type]);
          if (n > 0 && storage != null && storage.isNotEmpty) touched++;
          continue;
        }
        if (storage == null || storage.isEmpty) continue;
        await db.insert(
          'cloud_docs',
          {
            'dakhila': dakhila,
            'doc_type': type,
            'storage_path': storage,
            'mime_type':
                raw['mime_type'] == null ? null : '${raw['mime_type']}',
            'captured_by': capturedBy,
            'captured_at':
                raw['captured_at'] == null ? null : '${raw['captured_at']}',
            'is_verified': '${raw['is_verified'] ?? '0'}' == '1' ? 1 : 0,
            'synced_at': serverAt,
            // আমদানি-যাচাই (v15): ডাউনলোডের পর sha256/সাইজ মিলিয়ে দেখতে
            'file_sha256':
                raw['file_sha256'] == null ? null : '${raw['file_sha256']}',
            // MySQL-এর BIGINT mysqli-তে **স্ট্রিং** হয়ে আসে (`"1234"`),
            // তাই সরাসরি `as int?` করলে পুরো pull একটি TypeError-এ ভেঙে যেত
            // (সিঙ্ক বন্ধ হয়ে যেত — ছবি/তালিকাও সার্ভারে যেত না)।
            'file_size': _asIntOrNull(raw['file_size']),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        touched++;
      }
    });
    return touched;
  }

  /// আমদানি-তালিকা — সার্ভারে ফাইল আছে কিন্তু এই ফোনে নেই এমন ডক (এক রাউন্ডে
  /// সর্বোচ্চ [limit] টি, তাই ১৫০০ ছাত্রের ৩-ডকেও মেমরি/সময় কড়া থাকে)।
  /// ফোনে আগে থেকেই থাকা ডক ইচ্ছাকৃতভাবে বাদ — তাকে নতুন করে নামানো মানে
  /// লোকাল সংস্করণ (যেটা কেউ হয়তো মেরামত করেছেন) মুছে যাওয়া।
  Future<List<Map<String, dynamic>>> importableCloudDocs(
      {String? dakhila, int limit = 25}) async {
    final db = await database;
    final where = <String>["c.storage_path IS NOT NULL", "c.storage_path != ''"];
    final args = <Object?>[];
    if (dakhila != null && dakhila.isNotEmpty) {
      where.add('c.dakhila = ?');
      args.add(dakhila);
    }
    return await db.rawQuery('''
      SELECT c.* FROM cloud_docs c
      WHERE ${where.join(' AND ')}
        AND NOT EXISTS (SELECT 1 FROM documents d
                         WHERE d.dakhila = c.dakhila
                           AND d.doc_type = c.doc_type)
      ORDER BY c.dakhila, c.doc_type
      LIMIT ?''', <Object?>[...args, limit]);
  }

  /// সার্ভার থেকে আনা ছবি ফোনের রেকর্ডে বসায় — এক ট্রানজেকশনে:
  /// * `documents`-এ রো (ফাইল ইতিমধ্যে সার্ভারেই আছে তাই `synced` — ফিরে
  ///   আপলোড হবে না), আগের লোকাল রো থাকলে সেটি replace (সার্ভার-সংস্করণ জিতে);
  /// * `cloud_docs` রো মুছে দেয় → আর পুনরায় আমদানি-তালিকায় আসে না;
  /// * PHOTO হলে `students.image_path/is_captured` + `total_docs` হালনাগাদ
  ///   (ডক-ব্যাজ ও "কতটা তোলা হলো" ঠিক থাকে)।
  Future<void> saveImportedDocument({
    required String dakhila,
    required DocType type,
    required String filePath,
    required String ext,
    String? mimeType,
    int? fileSize,
    String? storagePath,
    String? serverAt,
    String? capturedBy,
  }) async {
    final db = await database;
    await db.transaction((tx) async {
      await tx.insert(
        'documents',
        {
          'dakhila': dakhila,
          'doc_type': type.name,
          'file_path': filePath,
          'file_ext': ext,
          'mime_type': mimeType,
          'file_size': fileSize,
          'status': 1,
          'updated_at': DateTime.now().toIso8601String(),
          'sync_state': 'synced',
          'storage_path': storagePath,
          'server_at': serverAt,
          'captured_by': capturedBy,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await tx.delete('cloud_docs',
          where: 'dakhila = ? AND doc_type = ?',
          whereArgs: [dakhila, type.name]);
      if (type == DocType.PHOTO) {
        await tx.update('students', {'image_path': filePath, 'is_captured': 1},
            where: 'dakhila = ?', whereArgs: [dakhila]);
      }
      await _recalcTotalDocs(tx, dakhila);
    });
  }

  /// UI-ব্যাজ: কোন ছাত্রের কোন ডক সার্ভারে আছে কিন্তু ফোনে নেই —
  /// ডকুমেন্ট-ড্যাশবোর্ডে "সার্ভার থেকে আনুন" বাটন দেখাতে।
  Future<Map<String, Set<String>>> cloudDocTypesByStudent() async {
    final db = await database;
    final rows = await db.query('cloud_docs',
        columns: ['dakhila', 'doc_type'],
        where: "storage_path IS NOT NULL AND storage_path != ''");
    final out = <String, Set<String>>{};
    for (final r in rows) {
      out.putIfAbsent('${r['dakhila']}', () => <String>{}).add('${r['doc_type']}');
    }
    return out;
  }

  /// সার্ভারে ডকটি আর নেই (404) — পুরনো রেজিস্ট্রি-রো বাদ, নইলে প্রতিটি
  /// সিঙ্কে বারবার ব্যর্থ হবে।
  Future<void> deleteCloudDoc(String dakhila, DocType type) async {
    final db = await database;
    await db.delete('cloud_docs',
        where: 'dakhila = ? AND doc_type = ?', whereArgs: [dakhila, type.name]);
  }

  /// আপলোডের জন্য ডক — **ব্যাকঅফে থাকা ও ব্লকড ডক বাদে**।
  ///
  /// * `next_retry_at` ভবিষ্যতে → এখনই চেষ্টা নয় (বারবার একই ডকে সময়/ডেটা
  ///   নষ্ট হয় না; [markDocFailed]-এর ব্যাকঅফ)।
  /// * `sync_error_code='NO_STUDENT'` → তালিকা-পুশ/আপডেট না হওয়া পর্যন্ত
  ///   চেষ্টা নয় (সার্ভারে ছাত্রটাই নেই; প্রতিটি সিঙ্কে ৪০৪ খাওয়ার দরকার নেই)।
  /// * [maxDocAttempts] ছাড়ানো → ব্যবহারকারীর "আবার চেষ্টা" পর্যন্ত থামে।
  ///
  /// ব্যাজে এরা এখনো "বাকি/ব্যর্থ" হিসেবেই থাকে ([docSyncCounts]) — কেবল
  /// স্বয়ংক্রিয় চেষ্টা থেকে বিরতি।
  Future<List<StudentDocument>> getPendingDocs({int limit = 25}) async {
    final db = await database;
    final rows = await db.query(
        'documents',
        where: '$_pendingDocWhere '
            "AND COALESCE(sync_error_code, '') <> 'NO_STUDENT' "
            'AND COALESCE(sync_attempts, 0) < ? '
            'AND (next_retry_at IS NULL OR next_retry_at <= ?)',
        whereArgs: [maxDocAttempts, DateTime.now().toIso8601String()],
        orderBy: 'updated_at ASC',
        limit: limit);
    return rows.map(StudentDocument.fromRow).toList();
  }

  /// ব্যাজের হিসাব — অপেক্ষমাণ/সম্পন্ন/ব্যর্থ/বাদ/মোট।
  /// `sync_state` খালি/NULL (আপগ্রেড-পূর্ব পুরনো রো) = অপেক্ষমাণ ধরা হয়।
  Future<Map<String, int>> docSyncCounts() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT
        SUM(CASE WHEN $_pendingDocWhere THEN 1 ELSE 0 END) AS pending,
        SUM(CASE WHEN sync_state = 'synced' THEN 1 ELSE 0 END) AS synced,
        SUM(CASE WHEN sync_state IN ('failed','rejected') THEN 1 ELSE 0 END) AS failed,
        SUM(CASE WHEN sync_state = 'skipped' THEN 1 ELSE 0 END) AS skipped,
        COUNT(*) AS total
      FROM documents
    ''');
    final r = rows.isEmpty ? <String, Object?>{} : rows.first;
    int v(String k) => (r[k] as num?)?.toInt() ?? 0;
    return {
      'pending': v('pending'),
      'synced': v('synced'),
      'failed': v('failed'),
      'skipped': v('skipped'),
      'total': v('total'),
    };
  }

  /// সার্ভারে থাকা ডকুমেন্টের টাইপভিত্তিক হিসাব (cloud_docs রেজিস্ট্রি —
  /// এই ফোনে না-থাকা ছবিও গোনা হয়)।
  Future<Map<String, int>> cloudDocStats() async {
    final db = await database;
    final rows = await db.rawQuery(
        'SELECT doc_type, COUNT(*) AS c FROM cloud_docs GROUP BY doc_type');
    final out = <String, int>{};
    for (final r in rows) {
      final t = (r['doc_type'] as String?) ?? '?';
      out[t] = (r['c'] as num?)?.toInt() ?? 0;
    }
    return out;
  }

  /// সফল আপলোডের ছাপ।
  Future<void> markDocSynced(String dakhila, DocType type, String storagePath,
      String? capturedBy) async {
    final db = await database;
    await db.update(
      'documents',
      {
        'sync_state': 'synced',
        'storage_path': storagePath,
        'server_at': DateTime.now().toIso8601String(),
        'captured_by': capturedBy,
        // সফল হলে পুরনো ব্যর্থতার চিহ্ন মুছে যায় — নইলে UI-তে ভুল "কারণ" থাকত
        'sync_error_code': null,
        'sync_error': null,
        'sync_attempts': 0,
        'next_retry_at': null,
      },
      where: 'dakhila = ? AND doc_type = ?',
      whereArgs: [dakhila, type.name],
    );
  }

  /// স্বয়ংক্রিয় চেষ্টার সর্বোচ্চ সীমা — এর পর আর নিজে থেকে চেষ্টা হয় না
  /// (কেবল ব্যবহারকারীর "আবার চেষ্টা" বা মিল-যাচাই সত্যি পেলে)। চ্যাট-কিউয়ের
  /// `ChatDao.maxAttempts`-এর মতোই।
  static const int maxDocAttempts = 8;

  /// ব্যর্থতার পরের অপেক্ষা: ২মি → ১০মি → ১ঘ → ৬ঘ → ২৪ঘ (তারপর ২৪ঘ)।
  static Duration docBackoff(int attempt) {
    const steps = [
      Duration(minutes: 2),
      Duration(minutes: 10),
      Duration(hours: 1),
      Duration(hours: 6),
      Duration(hours: 24),
    ];
    final i = attempt <= 0 ? 0 : (attempt - 1).clamp(0, steps.length - 1);
    return steps[i];
  }

  /// ব্যর্থ (বা সার্ভারে ছাত্রই নেই) — কারণ + চেষ্টা-সংখ্যা + পরের সময় লেখে।
  ///
  /// [code] মেশিন-পাঠ্য (`FILE_MISSING`, `NO_STUDENT`, `SERVER_500`, …);
  /// [reason] ইউজারকে দেখানো বাংলা বার্তা। একই ডক বারবার ব্যর্থ হলে
  /// [docBackoff] অনুযায়ী অপেক্ষা বাড়ে, আর [maxDocAttempts]-এর পরে নিজে
  /// থেকে আর চেষ্টা হয় না — দুর্বল নেটে ব্যাটারি/ডেটা নষ্ট হয় না।
  Future<void> markDocFailed(String dakhila, DocType type,
      {String code = 'FAILED', String reason = ''}) async {
    final db = await database;
    final rows = await db.query('documents',
        columns: ['sync_attempts'],
        where: 'dakhila = ? AND doc_type = ?',
        whereArgs: [dakhila, type.name],
        limit: 1);
    final prev = rows.isEmpty ? 0 : (rows.first['sync_attempts'] as int? ?? 0);
    final attempt = prev + 1;
    final retryAt = attempt >= maxDocAttempts
        ? null
        : DateTime.now().add(docBackoff(attempt)).toIso8601String();
    await db.update(
      'documents',
      {
        'sync_state': 'failed',
        'sync_error_code': code,
        'sync_error': reason,
        'sync_attempts': attempt,
        'next_retry_at': retryAt,
      },
      where: 'dakhila = ? AND doc_type = ?',
      whereArgs: [dakhila, type.name],
    );
  }

  /// S2: সার্ভার এই ফাইল **কখনোই** নেবে না (যেমন PDF — সার্ভারে কেবল
  /// JPEG/PNG) বা ফাইল সীমার বাইরে। `rejected` কখনো [_pendingDocWhere]-এ
  /// পড়ে না, তাই প্রতি সিঙ্কে অসীম পুনঃচেষ্টা হয় না (আগে `failed` হয়ে
  /// চিরকাল লুপ করত)। কারণও সংরক্ষিত থাকে — UI-তে দেখানো যায়।
  Future<void> markDocRejected(String dakhila, DocType type,
      {String code = 'REJECTED', String reason = ''}) async {
    final db = await database;
    await db.update(
      'documents',
      {
        'sync_state': 'rejected',
        'sync_error_code': code,
        'sync_error': reason,
        'next_retry_at': null,
      },
      where: 'dakhila = ? AND doc_type = ?',
      whereArgs: [dakhila, type.name],
    );
  }

  /// **নতুন/খালি সার্ভারে** প্রথম তালিকা-আপলোডের পরে: আগের সার্ভারে
  /// `synced` হয়ে-থাকা ছবিগুলো নতুন সার্ভারে নেই — তাই আবার `pending` করি।
  ///
  /// `sync_state` কেবল ফোনের বিশ্বাস — কোন সার্ভারে উঠেছিল তা মনে রাখে না।
  /// সার্ভার বদলালে (যেমন LAN → লাইভ) তাই এই রো-গুলো চিরকাল `synced` পড়ে
  /// থাকত, অথচ লাইভে একটি ছবিও নেই (মাপা: মোবাইল "পাঠানো ৪৬৪০", লাইভে
  /// `students=0`)। `skipped`/`cloud`/`rejected` ছোঁয়া হয় না; ডিস্কে ফাইল
  /// নেই এমন রো-ও বাদ — নইলে ব্যাজে চিরকাল pending দেখাত।
  Future<int> requeueSyncedDocs() async {
    final db = await database;
    return await db.rawUpdate(
      "UPDATE documents SET sync_state = 'pending', sync_error_code = NULL, "
      'sync_error = NULL, sync_attempts = 0, next_retry_at = NULL '
      "WHERE sync_state = 'synced' "
      "AND file_path IS NOT NULL AND file_path <> ''",
    );
  }

  /// পূর্ণ pull-এ পাওয়া সার্ভার-রেজিস্ট্রির সঙ্গে মিলিয়ে: ফোনে `synced` কিন্তু
  /// **এই সার্ভারে নেই** এমন ছবি আবার `pending`। পুরনো সার্ভার থেকে আসা
  /// ফোন-অবস্থা নতুন সার্ভারে অচল ছিল — এটিই তার সমাধান, আর সঠিক সার্ভারে
  /// হলে কিছুই বদলায় না (ব্যান্ডউইথ নষ্ট হয় না)।
  Future<int> requeueSyncedDocsNotOnServer(Set<String> serverKeys) async {
    final db = await database;
    var requeued = 0;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'documents',
        columns: ['dakhila', 'doc_type'],
        where: "sync_state = 'synced' "
            "AND file_path IS NOT NULL AND file_path <> ''",
      );
      for (final r in rows) {
        final dakhila = (r['dakhila'] ?? '').toString();
        final type = (r['doc_type'] ?? '').toString().toUpperCase();
        if (serverKeys.contains('$dakhila|$type')) continue;
        await txn.update(
            'documents',
            {
              'sync_state': 'pending',
              'sync_error_code': null,
              'sync_error': null,
              'sync_attempts': 0,
              'next_retry_at': null,
            },
            where: 'dakhila = ? AND doc_type = ?',
            whereArgs: [r['dakhila'], r['doc_type']]);
        requeued++;
      }
    });
    return requeued;
  }

  /// পুরনো ছবি সার্ভারে যাবে কি না — এক কমান্ডে সব ডক সামলানো।
  /// true → সব `pending` (আপলোড হবে); false → `skipped` (শুধু নতুন ছবি যাবে)।
  /// রিটার্ন: যতগুলো রো বদলেছে। `synced` কখনো ছোঁয়া হয় না।
  Future<int> setAllDocsSyncState(bool uploadAll) async {
    final db = await database;
    return await db.rawUpdate(
      "UPDATE documents SET sync_state = ?, sync_error_code = NULL, "
      'sync_error = NULL, sync_attempts = 0, next_retry_at = NULL '
      "WHERE sync_state != 'synced'",
      [uploadAll ? 'pending' : 'skipped'],
    );
  }

  /// ব্যবহারকারী "সব আবার চেষ্টা" চাপলে বা ছাত্র-তালিকা সত্যিই বদলালে:
  /// `NO_STUDENT`-ব্লকড ও চেষ্টা-সীমা-ছাড়ানো ডক আবার কিউতে ফেরে।
  ///
  /// [onlyCode] দিলে কেবল সেই কারণের ডক; না দিলে সব failed ডক।
  Future<int> clearDocBlocks({String? onlyCode}) async {
    final db = await database;
    final codeFilter =
        onlyCode == null ? '' : 'AND sync_error_code = ?';
    return await db.rawUpdate(
      "UPDATE documents SET sync_state = 'pending', sync_error_code = NULL, "
      'sync_error = NULL, sync_attempts = 0, next_retry_at = NULL '
      "WHERE sync_state = 'failed' $codeFilter",
      onlyCode == null ? null : [onlyCode],
    );
  }

  /// আপলোডের আগে DB-র ফাইল-পথ বদলিয়ে দেয় (স্ব-নিরাময়: ক্লাস/ফরিক বদলে বা
  /// রিস্টোরের পরে ফাইল নতুন ঠিকানায় মিললে একই ডক আবার কাজ করে)।
  Future<void> updateDocFile(String dakhila, DocType type, String path) async {
    final db = await database;
    final dot = path.lastIndexOf('.');
    final ext = dot >= 0 ? path.substring(dot + 1).toLowerCase() : 'jpg';
    await db.update(
      'documents',
      {
        'file_path': path,
        'file_ext': ext,
        'mime_type': StudentDocument.mimeTypeForExt(ext),
        // নতুন ঠিকানায় ফাইল পাওয়া গেছে — পুরনো ব্যর্থতার চিহ্ন মুছে দিই
        'sync_state': 'pending',
        'sync_error_code': null,
        'sync_error': null,
        'sync_attempts': 0,
        'next_retry_at': null,
      },
      where: 'dakhila = ? AND doc_type = ?',
      whereArgs: [dakhila, type.name],
    );
    if (type == DocType.PHOTO) {
      await db.update('students', {'image_path': path},
          where: 'dakhila = ?', whereArgs: [dakhila]);
    }
  }

  /// UI-র "ব্যর্থ ডকের কারণ" তালিকা — failed + rejected।
  Future<List<Map<String, Object?>>> getProblemDocs({int limit = 100}) async {
    final db = await database;
    return await db.rawQuery(
      "SELECT dakhila, doc_type, sync_state, COALESCE(sync_error_code, '') AS "
      'code, COALESCE(sync_error, \'\') AS reason, COALESCE(sync_attempts, 0) '
      'AS attempts, next_retry_at, file_path FROM documents '
      "WHERE sync_state IN ('failed','rejected') "
      "ORDER BY CASE sync_state WHEN 'failed' THEN 0 ELSE 1 END, "
      'updated_at ASC LIMIT ?',
      [limit],
    );
  }

  /// `synced` ডকের কী-তালিকা (`dakhila|TYPE`) — সার্ভারের সঙ্গে মিল-যাচাইয়ের জন্য।
  Future<List<String>> syncedDocKeys() async {
    final db = await database;
    final rows = await db.query('documents',
        columns: ['dakhila', 'doc_type'],
        where: "sync_state = 'synced' AND file_path IS NOT NULL AND file_path <> ''");
    return [
      for (final r in rows)
        '${r['dakhila']}|${'${r['doc_type'] ?? ''}'.toUpperCase()}',
    ];
  }

  /// ব্যর্থ ডকের কী-তালিকা — সার্ভারে এগুলো আসলে আছে কি না দেখে
  /// স্বয়ংক্রিয়ভাবে `synced` করা যায় (আগের সার্ভার-বদল/অসম্পূর্ণ অডিটের দাগ)।
  Future<List<String>> problemDocKeys() async {
    final db = await database;
    final rows = await db.query('documents',
        columns: ['dakhila', 'doc_type'],
        where: "sync_state IN ('failed','rejected')");
    return [
      for (final r in rows)
        '${r['dakhila']}|${'${r['doc_type'] ?? ''}'.toUpperCase()}',
    ];
  }

  /// মিল-যাচাইয়ে "সার্ভারে আছে" প্রমাণিত হলে ব্যর্থ ডককে আপলোড **ছাড়াই**
  /// `synced` করে। `markDocSynced`-এর মতো `storage_path`/`server_at`/
  /// `captured_by` মুছে ফেলে না — এই মেথডের কাছে সার্ভারের আসল মান নেই,
  /// তাই বিদ্যমান তথ্য অটুট রাখাই নিরাপদ।
  Future<void> markDocSyncedFromServer(String dakhila, DocType type) async {
    final db = await database;
    await db.update(
      'documents',
      {
        'sync_state': 'synced',
        'sync_error_code': null,
        'sync_error': null,
        'sync_attempts': 0,
        'next_retry_at': null,
      },
      where: 'dakhila = ? AND doc_type = ?',
      whereArgs: [dakhila, type.name],
    );
  }

  /// একটি ডক আবার কিউতে (মিল-যাচাইয়ে সার্ভারে অনুপস্থিত পাওয়া গেলে)।
  Future<void> requeueDoc(String dakhila, String docType) async {
    final db = await database;
    await db.update(
      'documents',
      {
        'sync_state': 'pending',
        'sync_error_code': null,
        'sync_error': null,
        'sync_attempts': 0,
        'next_retry_at': null,
      },
      where: 'dakhila = ? AND doc_type = ?',
      whereArgs: [dakhila, docType],
    );
  }

  /// আপলোডের জন্য তালিকা (সার্ভার students টেবিলের কলাম-বিন্যাসে)।
  Future<List<Map<String, dynamic>>> getStudentsForUpload() async {
    final db = await database;
    final rows = await db.query('students',
        columns: ['dakhila', ..._serverStudentCols],
        orderBy: 'CAST(dakhila AS INTEGER) ASC');
    return rows.map((r) => Map<String, dynamic>.from(r)).toList();
  }

  /// admin তালিকা পাঠানোর পরে ছাপ।
  Future<void> markAllStudentsSynced(String? serverTime) async {
    final db = await database;
    await db.update('students', {
      'synced_at': serverTime ?? DateTime.now().toIso8601String(),
    });
  }

  /// সিঙ্ক-সেশনের হিসাব সংরক্ষণ (UI-র ইতিহাস)।
  Future<void> addSyncLog({
    required String startedAt,
    required int uploaded,
    required int downloaded,
    required int failed,
    required String note,
  }) async {
    final db = await database;
    await db.insert('sync_log', {
      'started_at': startedAt,
      'uploaded': uploaded,
      'downloaded': downloaded,
      'failed': failed,
      'note': note,
    });
    // পুরনো হিসাব জমতে না দিয়ে শেষ ৩০টি রাখা হয়
    await db.rawDelete('DELETE FROM sync_log WHERE id NOT IN '
        '(SELECT id FROM sync_log ORDER BY id DESC LIMIT 30)');
  }

  Future<List<Map<String, dynamic>>> recentSyncLogs({int limit = 5}) async {
    final db = await database;
    return await db.query('sync_log', orderBy: 'id DESC', limit: limit);
  }

  /// ইতিহাস-স্ক্রিনের জন্য পুরো লগ (সব ৩০টি)।
  Future<List<Map<String, dynamic>>> allSyncLogs() async {
    final db = await database;
    return await db.query('sync_log', orderBy: 'id DESC');
  }

  /// ইতিহাস মুছে ফেলা (ইউজারের চাপে) — শুধু হিসাব-রেকর্ড, তাই ছবি/ডেটা
  /// নিরাপদেই থাকে। রিটার্ন: কতগুলো মোছা হয়েছে।
  Future<int> clearSyncLogs() async {
    final db = await database;
    return await db.delete('sync_log');
  }

  Student _mapToStudent(Map<String, dynamic> m) {
    return Student(
      dakhila: (m['dakhila'] as String?) ?? '',
      stuName: (m['stu_name'] as String?) ?? '',
      className: (m['class_name'] as String?) ?? '',
      forikNo: (m['forik_no'] as String?) ?? '',
      fatherName: (m['father_name'] as String?) ?? '',
      guardianMobile: (m['guardian_mobile'] as String?) ?? '',
      dakhilaYear: (m['dakhila_year'] as String?) ?? '${DateTime.now().year}',
      classLevel: (m['class_level'] as String?) ?? '',
      marhala: (m['marhala'] as String?) ?? '',
      examYear: (m['exam_year'] as String?) ?? '',
      motherName: (m['mother_name'] as String?) ?? '',
      birthDate: (m['birth_date'] as String?) ?? '',
      birthCertNo: (m['birth_certificate_no'] as String?) ?? '',
      avgMonth: (m['avg_num_month'] as String?) ?? '',
      avg1st: (m['avg_num_1st'] as String?) ?? '',
      avg2nd: (m['avg_num_2nd'] as String?) ?? '',
      avgFinal: (m['avg_num_final'] as String?) ?? '',
      addressVill: (m['address_vill'] as String?) ?? '',
      addressPo: (m['address_po'] as String?) ?? '',
      addressPs: (m['address_ps'] as String?) ?? '',
      addressDist: (m['address_dist'] as String?) ?? '',
      stuNameEn: (m['stu_name_en'] as String?) ?? '',
      stuNameAr: (m['stu_name_ar'] as String?) ?? '',
      fatherNameEn: (m['father_name_en'] as String?) ?? '',
      fatherNameAr: (m['father_name_ar'] as String?) ?? '',
      motherNameEn: (m['mother_name_en'] as String?) ?? '',
      motherNameAr: (m['mother_name_ar'] as String?) ?? '',
      imagePath: m['image_path'] as String?,
      isCaptured: (m['is_captured'] as int?) ?? 0,
      totalDocs: (m['total_docs'] as int?) ?? 0,
      status: (m['status'] as String?) ?? 'active',
    );
  }

  /// Excel রাউন্ড-ট্রিপ: অ-খালি সেল-মান দিয়ে বহু ছাত্র আপডেট
  /// (is_edited=1 — কাস্টম ইমপোর্টে সংরক্ষিত)। দাখিলা মিলে গেলেই আপডেট;
  /// রিটার্ন: সত্যিই মিলে যাওয়া (আপডেট হওয়া) ছাত্র-সংখ্যা।
  Future<int> bulkApplyStudentUpdates(
      List<({String dakhila, Map<String, dynamic> values})> updates) async {
    final db = await database;
    var applied = 0;
    await db.transaction((txn) async {
      for (final u in updates) {
        applied += await txn.update(
          'students',
          {...u.values, 'is_edited': 1, 'sync_state': 'pending'},
          where: 'dakhila = ?',
          whereArgs: [u.dakhila],
        );
      }
    });
    return applied;
  }

  /// ব্যাচ নাম-ক্ষেত্র আপডেট + নাম-ক্যাশ সারি — এক ট্রানজেকশনে (হাজার খানেক
  /// রেকর্ডেও দ্রুত)। বিদ্যমান En/Ar মান খালি হলেই লেখা হয়; is_edited=1 বসে।
  /// রিটার্ন: আপডেট হওয়া ছাত্র-সংখ্যা।
  Future<int> bulkSaveNameFields(
    List<({String dakhila, String en, String ar})> updates,
    List<({String key, String en, String ar})> cacheRows,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final u in updates) {
        batch.update(
          'students',
          {
            if (u.en.isNotEmpty) 'stu_name_en': u.en,
            if (u.ar.isNotEmpty) 'stu_name_ar': u.ar,
            'is_edited': 1,
            'sync_state': 'pending',
          },
          where: 'dakhila = ?',
          whereArgs: [u.dakhila],
        );
      }
      final now = DateTime.now().toIso8601String();
      for (final c in cacheRows) {
        batch.insert(
          'name_cache',
          {
            'bangla': c.key,
            'english': c.en,
            'arabic': c.ar,
            'updated_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
    return updates.length;
  }

  /// নাম-ক্যাশ খোঁজা — আগে নিশ্চিত করা (বাংলা → ইংরেজি, আরবী) জোড়া।
  /// [bangla] = স্বাভাবিকীকৃত ক্যাশ-কী (NameTransliterator.cacheKey)।
  Future<({String english, String arabic})?> lookupNameCache(
      String bangla) async {
    final db = await database;
    final rows = await db.query(
      'name_cache',
      columns: ['english', 'arabic'],
      where: 'bangla = ?',
      whereArgs: [bangla],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return (
      english: (rows.first['english'] as String?) ?? '',
      arabic: (rows.first['arabic'] as String?) ?? '',
    );
  }

  /// নিশ্চিত করা নাম-জোড়া ক্যাশে রাখা (INSERT OR REPLACE —
  /// একই বাংলা নামের আগের মান হালনাগাদ হয়)।
  Future<void> saveNameCache(
      String bangla, String english, String arabic) async {
    final db = await database;
    await db.insert(
      'name_cache',
      {
        'bangla': bangla,
        'english': english,
        'arabic': arabic,
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ==========================================================================
  // S2: ক্লাউড-সিঙ্ক সাহায্যকারী (lib/services/sync_service.dart ব্যবহার করে)
  // ==========================================================================

  /// আপলোডের অপেক্ষায় থাকা ডকুমেন্টের শর্ত — `sync_state` খালি (পুরনো রো),
  /// 'pending' বা 'failed' সবই অপেক্ষমাণ; 'synced'/'skipped' বাদ।
  static const String _pendingDocWhere =
      "status = 1 AND file_path IS NOT NULL AND file_path <> '' "
      "AND (sync_state IS NULL OR sync_state IN ('pending','failed','local'))";

  /// ফাইল সত্যিই ডিস্কে আছে এমন অপেক্ষমাণ ডকুমেন্টের সংখ্যা।
  Future<int> countPendingDocs() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM documents WHERE $_pendingDocWhere',
        )) ??
        0;
  }

  /// সার্ভারে আছে কিন্তু এই ফোনে নেই — এক দাখিলার ডক-টাইপ সেট।
  Future<Set<String>> cloudDocTypesFor(String dakhila) async {
    final db = await database;
    final rows = await db.query('cloud_docs',
        columns: ['doc_type'], where: 'dakhila = ?', whereArgs: [dakhila]);
    return rows.map((r) => (r['doc_type'] as String?) ?? '').toSet();
  }

  /// টেস্টে ডাটাবেস ইনস্ট্যান্স রিসেট করার জন্য।
  @visibleForTesting
  Future<void> resetForTest() async {
    final db = _database;
    _database = null;
    await db?.close();
  }
}
