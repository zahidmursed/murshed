import 'dart:io';

import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/models/teacher.dart';
import 'package:jamiatussunnah_apps/services/teacher_directory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// বান্ডেল দুই এক্সেল মিলিয়ে প্রত্যাশিত মোট রো:
/// * `Negran_Teacher_Name.xlsx` — ১২৫ ক্লাস/ফরিক-রো
/// * `Teacher_info.xlsx` — ২১০ প্রাতিষ্ঠানিক স্টাফ; ১৩০টি উপরের রো-র সাথে
///   মিলে যায় (১২৪ মোবাইলে, ১ নামে — বাকিগুলো একই ব্যক্তির পুনরাবৃত্ত),
///   তাই **৮০টি নতুন** বিভাগ-রো যোগ হয়।
const int kClassRows = 125;
const int kStaffRows = 80;
const int kSeededRows = kClassRows + kStaffRows; // ২০৫

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('ফ্রেশ ইনস্টলে কোনো তালিকা সিড হয় না (v19 — অন্য মাদ্রাসার ডেটা ঢুকবে না)',
      () async {
    final tmpDir = await Directory.systemTemp.createTemp('dakhila_teacher_db');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });
    await databaseFactory.setDatabasesPath(tmpDir.path);

    // onCreate → টেবিল তৈরি হয়, কিন্তু বাণ্ডেল কোনো তথ্য ঢোকে না
    expect(await DatabaseHelper.instance.getTeachers(), isEmpty);
    expect(await DatabaseHelper.instance.dataSource(), DataSource.none);
    expect(await DatabaseHelper.instance.isOnboarded(), isFalse);

    // ওনবোর্ডিং-এ "ডেমো তথ্য দেখুন" চাপলে বাণ্ডেল তথ্য সিড হয়
    await DatabaseHelper.instance.seedBundledDemo();
    final teachers = await DatabaseHelper.instance.getTeachers();
    expect(teachers, isNotEmpty);
    expect(teachers.length, kSeededRows);
    expect(await DatabaseHelper.instance.dataSource(), DataSource.bundled);
    // ক্লাস-লেভেল (ফরিক-উদাসীন) এন্ট্রি ম্যাচ করে
    final ifta = TeacherDirectory.find(teachers, 'ইফতা', '');
    expect(ifta, isNotNull);
    expect(ifta!.mobile, isNotEmpty);
  });

  test('importJsonIfEmpty নিজে থেকে সিড করে না (শুধু force/ডেমো পাথে)', () async {
    final tmpDir =
        await Directory.systemTemp.createTemp('dakhila_teacher_noseed');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });
    await databaseFactory.setDatabasesPath(tmpDir.path);

    await DatabaseHelper.instance.importJsonIfEmpty();
    expect(await DatabaseHelper.instance.getAllStudents(), isEmpty,
        reason: 'ফ্রেশ ইনস্টলে নিজে থেকে ছাত্র তালিকা ঢুকবে না');

    // force দিলে ডেমো পথ খোলে (টেস্ট ও ডেভেলপমেন্টের জন্য)
    await DatabaseHelper.instance.importJsonIfEmpty(force: true);
    expect(await DatabaseHelper.instance.getAllStudents(), isNotEmpty);
  });

  test('upsert/edit/delete teacher works with natural key (class+forik)',
      () async {
    final tmpDir = await Directory.systemTemp.createTemp('dakhila_teacher_db2');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });
    await databaseFactory.setDatabasesPath(tmpDir.path);
    await DatabaseHelper.instance.seedBundledDemo(); // টেবিল + বাণ্ডেল সিড নিশ্চিত

    // নতুন যোগ
    final ok = await DatabaseHelper.instance.upsertTeacher(const TeacherInfo(
      className: 'টেস্ট ক্লাস',
      forik: '9',
      nameBn: 'মাওঃ টেস্ট',
      nameEn: 'Test Teacher',
      mobile: '01711000000',
    ));
    expect(ok, isTrue);

    var teachers = await DatabaseHelper.instance.getTeachers();
    final found = TeacherDirectory.find(teachers, 'টেস্ট ক্লাস', '9');
    expect(found, isNotNull);
    expect(found!.nameBn, 'মাওঃ টেস্ট');

    // সম্পাদনা (একই key → replace)
    await DatabaseHelper.instance.upsertTeacher(const TeacherInfo(
      className: 'টেস্ট ক্লাস',
      forik: '9',
      nameBn: 'মাওঃ টেস্ট উদ্ধৃত',
      nameEn: '',
      mobile: '01811000000',
    ));
    teachers = await DatabaseHelper.instance.getTeachers();
    final edited = TeacherDirectory.find(teachers, 'টেস্ট ক্লাস', '9');
    expect(edited!.nameBn, 'মাওঃ টেস্ট উদ্ধৃত');
    // একই key — ডুপ্লিকেট রো নেই
    expect(teachers.where((t) => t.className == 'টেস্ট ক্লাস').length, 1);

    // মুছে ফেলা
    final deleted =
        await DatabaseHelper.instance.deleteTeacher('টেস্ট ক্লাস', '9');
    expect(deleted, 1);
    teachers = await DatabaseHelper.instance.getTeachers();
    expect(TeacherDirectory.find(teachers, 'টেস্ট ক্লাস', '9'), isNull);

    // বান্ডেল সিড অক্ষত
    expect(TeacherDirectory.find(teachers, 'ইফতা', ''), isNotNull);
  });

  test('restoreTeacherSeed wipes edits and refills from bundled xlsx',
      () async {
    final tmpDir = await Directory.systemTemp.createTemp('dakhila_teacher_db3');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });
    await databaseFactory.setDatabasesPath(tmpDir.path);
    await DatabaseHelper.instance.seedBundledDemo(); // ডেমো সিড নিশ্চিত

    await DatabaseHelper.instance.upsertTeacher(const TeacherInfo(
      className: 'অস্থায়ী ক্লাস',
      forik: '',
      nameBn: 'মাওঃ অস্থায়ী',
      nameEn: '',
      mobile: '',
    ));

    final count = await DatabaseHelper.instance.restoreTeacherSeed();
    expect(count, kSeededRows);

    final teachers = await DatabaseHelper.instance.getTeachers();
    expect(teachers.length, kSeededRows);
    expect(TeacherDirectory.find(teachers, 'অস্থায়ী ক্লাস', ''), isNull);
    // স্টাফ-রো (বিভাগ + UID কী) পুনরুদ্ধারেও ফেরে
    expect(teachers.where((t) => t.uid != null), isNotEmpty);
  });

  test('teacher list sorts by class level (শিক্ষা-ক্রম), unknown class last',
      () async {
    final tmpDir =
        await Directory.systemTemp.createTemp('dakhila_teacher_order');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });
    await databaseFactory.setDatabasesPath(tmpDir.path);
    await DatabaseHelper.instance.seedBundledDemo(); // ডেমো সিড নিশ্চিত

    // ছাত্র-ডেটা: ইফতা=লেভেল ১, তাকমিল=লেভেল ১০; 'মিযান' — ছাত্রই নেই
    await DatabaseHelper.instance.replaceAllStudents([
      {
        'dakhila': '701',
        'stu_name': 'ক',
        'class_name': 'ইফতা',
        'forik_no': '1',
        'class_level': '1',
        'dakhila_year': '2026',
      },
      {
        'dakhila': '702',
        'stu_name': 'খ',
        'class_name': 'তাকমিল',
        'forik_no': '1',
        'class_level': '10',
        'dakhila_year': '2026',
      },
    ]);

    // শিক্ষক নাম-ক্রমে দিলে হতো [তাকমিল, মিযান, ইফতা] — লেভেলে হবে [ইফতা, তাকমিল, মিযান]
    await DatabaseHelper.instance.upsertTeacher(const TeacherInfo(
      className: 'তাকমিল',
      forik: '',
      nameBn: 'শিক্ষক তাকমিল',
      nameEn: '',
      mobile: '',
    ));
    await DatabaseHelper.instance.upsertTeacher(const TeacherInfo(
      className: 'মিযান',
      forik: '',
      nameBn: 'শিক্ষক মিযান',
      nameEn: '',
      mobile: '',
    ));
    await DatabaseHelper.instance.upsertTeacher(const TeacherInfo(
      className: 'ইফতা',
      forik: '',
      nameBn: 'শিক্ষক ইফতা',
      nameEn: '',
      mobile: '',
    ));

    final teachers = await DatabaseHelper.instance.getTeachers();
    final order = teachers.map((t) => t.className).toList();
    // বান্ডেল সিডের অন্য ক্লাসগুলোও থাকে; তাকমিল/মিযান-এর একাধিক ফরিক-রোও —
    // তাই প্রথম উপস্থিতির ক্রমেই আমার তিনটার লেভেল-ক্রম যাচাই করি
    final seen = <String>{};
    final filtered = <String>[];
    for (final c in order) {
      if (const ['ইফতা', 'তাকমিল', 'মিযান'].contains(c) && !seen.contains(c)) {
        seen.add(c);
        filtered.add(c);
      }
    }
    expect(filtered, ['ইফতা', 'তাকমিল', 'মিযান']);
  });

  // ---------------------------------------------------------- v18: UID/বিভাগ ---

  test('bundled xlsx → UID/বিভাগ/পদবি সিড হয় ও মডেল-রাউন্ডট্রিপ ঠিক', () async {
    final tmpDir =
        await Directory.systemTemp.createTemp('dakhila_teacher_v18seed');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });
    await databaseFactory.setDatabasesPath(tmpDir.path);
    await DatabaseHelper.instance.seedBundledDemo();

    final teachers = await DatabaseHelper.instance.getTeachers();
    // বান্ডেল এক্সেলে UID/বিভাগ/পদবি-সহ রো আছে
    final withUid = teachers.where((t) => t.uid != null).toList();
    expect(withUid, isNotEmpty, reason: 'xlsx থেকে UID পড়া হয়নি');
    final withDept =
        teachers.where((t) => t.department.isNotEmpty).toList();
    expect(withDept, isNotEmpty, reason: 'xlsx থেকে বিভাগ পড়া হয়নি');
    final withDesig =
        teachers.where((t) => t.designation.isNotEmpty).toList();
    expect(withDesig, isNotEmpty, reason: 'xlsx থেকে পদবি পড়া হয়নি');

    // DB-তে রাখা মান মডেল-ক্ষেত্রেই ফেরে (class_name/forik = natural key)
    final sample = withDept.first;
    final db = await DatabaseHelper.instance.database;
    final raw = await db.query('teachers',
        where: 'class_name = ? AND forik = ?',
        whereArgs: [sample.className, sample.forik]);
    expect(raw.length, 1);
    expect(raw.first['uid'], sample.uid);
    expect(raw.first['department'], sample.department);
    expect(raw.first['designation'], sample.designation);
  });

  test('upsertTeacher UID/বিভাগ/পদবি সংরক্ষণ করে (সম্পাদনায় হারায় না)',
      () async {
    final tmpDir =
        await Directory.systemTemp.createTemp('dakhila_teacher_v18upsert');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });
    await databaseFactory.setDatabasesPath(tmpDir.path);
    await DatabaseHelper.instance.seedBundledDemo(); // টেবিল + বাণ্ডেল সিড নিশ্চিত

    await DatabaseHelper.instance.upsertTeacher(const TeacherInfo(
      uid: 132,
      className: 'টেস্ট স্টাফ',
      forik: '1',
      nameBn: 'মাওঃ টেস্ট স্টাফ',
      nameEn: 'Test Staff',
      mobile: '01711000000',
      department: 'হিসাব বিভাগ',
      designation: 'হিসাবরক্ষক',
    ));

    var teachers = await DatabaseHelper.instance.getTeachers();
    var found = TeacherDirectory.find(teachers, 'টেস্ট স্টাফ', '1');
    expect(found, isNotNull);
    expect(found!.uid, 132);
    expect(found.department, 'হিসাব বিভাগ');
    expect(found.designation, 'হিসাবরক্ষক');

    // শুধু নাম বদলালেও প্রাতিষ্ঠানিক তথ্য অটুট (provider-এর upsert-পথ)
    await DatabaseHelper.instance.upsertTeacher(const TeacherInfo(
      uid: 132,
      className: 'টেস্ট স্টাফ',
      forik: '1',
      nameBn: 'মাওঃ টেস্ট স্টাফ (নতুন)',
      nameEn: '',
      mobile: '01711000000',
      department: 'হিসাব বিভাগ',
      designation: 'হিসাবরক্ষক',
    ));
    teachers = await DatabaseHelper.instance.getTeachers();
    found = TeacherDirectory.find(teachers, 'টেস্ট স্টাফ', '1');
    expect(found!.nameBn, 'মাওঃ টেস্ট স্টাফ (নতুন)');
    expect(found.uid, 132);
    expect(found.department, 'হিসাব বিভাগ');
    expect(found.designation, 'হিসাবরক্ষক');
  });

  test('v17 → v18 মাইগ্রেশন: পুরনো রো অটুট, নতুন কলাম+সিড বসে', () async {
    final tmpDir =
        await Directory.systemTemp.createTemp('dakhila_teacher_v18upgrade');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });
    await databaseFactory.setDatabasesPath(tmpDir.path);

    // হাতে বানানো পুরনো (v17) ডিবি — teachers-এ UID/বিভাগ/পদবি কলাম নেই
    final dbPath = '${tmpDir.path}/dakhila.db';
    final legacy = await databaseFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 17,
        onCreate: (db, version) async {
          await db.execute('CREATE TABLE students('
              'dakhila TEXT PRIMARY KEY, stu_name TEXT, '
              'class_name TEXT, forik_no TEXT, class_level TEXT)');
          await db.execute('''CREATE TABLE teachers(
              class_name TEXT NOT NULL,
              forik TEXT NOT NULL DEFAULT '',
              name_bn TEXT, name_en TEXT, mobile TEXT,
              photo_path TEXT, photo_server_path TEXT, photo_sha256 TEXT,
              photo_sync_state TEXT DEFAULT 'local',
              photo_server_at TEXT, photo_by TEXT,
              PRIMARY KEY(class_name, forik))''');
        },
      ),
    );
    await legacy.insert('teachers', {
      'class_name': 'ইফতা',
      'forik': '',
      'name_bn': 'পুরনো শিক্ষক',
      'name_en': 'Old Teacher',
      'mobile': '01700000000',
    });
    expect(await legacy.getVersion(), 17);
    await legacy.close();

    // helper খুললেই v18 মাইগ্রেশন — কলাম + xlsx সিড, পুরনো নাম অটুট
    final teachers = await DatabaseHelper.instance.getTeachers();
    final db = await DatabaseHelper.instance.database;
    expect(await db.getVersion(), DatabaseHelper.schemaVersion);

    final cols = (await db.rawQuery('PRAGMA table_info(teachers)'))
        .map((r) => r['name'] as String)
        .toSet();
    expect(cols, containsAll(<String>['uid', 'department', 'designation']));

    final old = teachers.firstWhere(
        (t) => t.className == 'ইফতা' && t.forik.isEmpty);
    expect(old.nameBn, 'পুরনো শিক্ষক',
        reason: 'আপগ্রেডে হাতে-সম্পাদিত নাম মুছে যাওয়া যাবে না');
    // v18 সিড-আপডেট প্রাতিষ্ঠানিক তথ্য বসায় (বান্ডেল এক্সেল থেকে)
    expect(teachers.any((t) => t.uid != null), isTrue);
  });
}
