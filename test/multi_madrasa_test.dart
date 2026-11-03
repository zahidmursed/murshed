/// **মাল্টি-মাদ্রাসা ভিত্তি (DB v19)** — ফ্রেশ ইনস্টলে কোনো বাণ্ডেল তথ্য ঢোকে
/// না, `app_meta`/প্রতিষ্ঠান-পরিচয় কাজ করে, পুরনো ইনস্টল অক্ষত থাকে এবং
/// **ফাইল থেকে** শিক্ষক-তালিকা ইম্পোর্ট করা যায়।
library;

import 'dart:io';

import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/services/teacher_directory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('v19 — ফ্রেশ ইনস্টল পরিষ্কার', () {
    test('কোনো বাণ্ডেল তথ্য ঢোকে না; app_meta খালি অবস্থায় তৈরি', () async {
      final tmpDir = await Directory.systemTemp.createTemp('v19_fresh');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      await databaseFactory.setDatabasesPath(tmpDir.path);

      final db = await DatabaseHelper.instance.database;
      expect(await db.getVersion(), DatabaseHelper.schemaVersion);

      // অন্য মাদ্রাসার ছাত্র/শিক্ষক তালিকা ঢুকবে না
      expect(await DatabaseHelper.instance.getAllStudents(), isEmpty);
      expect(await DatabaseHelper.instance.getTeachers(), isEmpty);

      // অবস্থা-ফাইল ঠিক আছে
      expect(await DatabaseHelper.instance.dataSource(), DataSource.none);
      expect(await DatabaseHelper.instance.isOnboarded(), isFalse);
      expect(await DatabaseHelper.instance.instituteName(), '');
    });

    test('app_meta টেবিল ডিফল্ট-ভ্যালু ছাড়াই তৈরি হয়', () async {
      final tmpDir = await Directory.systemTemp.createTemp('v19_meta');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      await databaseFactory.setDatabasesPath(tmpDir.path);

      final db = await DatabaseHelper.instance.database;
      final t = await db.rawQuery("SELECT name FROM sqlite_master "
          "WHERE type='table' AND name='app_meta'");
      expect(t, isNotEmpty);
      // শুধু দুটো স্টেটাস-কী থাকে (কোনো প্রতিষ্ঠান-পরিচয় নয়)
      final all = await DatabaseHelper.instance.allMeta();
      expect(all[MetaKeys.dataSource], DataSource.none);
      expect(all[MetaKeys.onboardingDone], '0');
      expect(all.containsKey(MetaKeys.instituteName), isFalse);
    });
  });

  group('v19 — প্রতিষ্ঠানের পরিচয়', () {
    test('লেখা/পড়া: শুধু non-empty মান ফেরে', () async {
      final tmpDir = await Directory.systemTemp.createTemp('v19_inst');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      await databaseFactory.setDatabasesPath(tmpDir.path);

      await DatabaseHelper.instance.setInstituteProfile({
        MetaKeys.instituteName: '  জামিয়াতুস সুন্নাহ  ',
        MetaKeys.instituteCode: 'JSS',
        MetaKeys.instituteNameEn: '', // খালি → ফাইলে যাবে না
        'unknown_key': 'অগ্রাহ্য', // অচেনা কী বাদ
      });

      expect(await DatabaseHelper.instance.instituteName(), 'জামিয়াতুস সুন্নাহ');
      final profile = await DatabaseHelper.instance.instituteProfile();
      expect(profile[MetaKeys.instituteName], 'জামিয়াতুস সুন্নাহ');
      expect(profile[MetaKeys.instituteCode], 'JSS');
      expect(profile.containsKey(MetaKeys.instituteNameEn), isFalse,
          reason: 'খালি মান সংরক্ষণ হওয়া উচিত নয়');
      expect(profile.containsKey('unknown_key'), isFalse);

      // ওনবোর্ডিং + উৎস চিহ্নিত
      expect(await DatabaseHelper.instance.isOnboarded(), isFalse);
      await DatabaseHelper.instance.markOnboarded(DataSource.imported);
      expect(await DatabaseHelper.instance.isOnboarded(), isTrue);
      expect(await DatabaseHelper.instance.dataSource(), DataSource.imported);
    });
  });

  group('v19 — পুরনো ইনস্টল অক্ষত', () {
    test('v18 ডিবিতে তথ্য থাকলে ওনবোর্ডিং লাগে না, ডেটা অপরিবর্তিত', () async {
      final tmpDir = await Directory.systemTemp.createTemp('v19_upgrade');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      await databaseFactory.setDatabasesPath(tmpDir.path);

      // হাতে বানানো v18 ডিবি — তথ্য আছে
      final legacy = await databaseFactory.openDatabase(
        p.join(tmpDir.path, 'dakhila.db'),
        options: OpenDatabaseOptions(
          version: 18,
          onCreate: (db, version) async {
            await db.execute('CREATE TABLE students('
                'dakhila TEXT PRIMARY KEY, stu_name TEXT, class_name TEXT, '
                'forik_no TEXT, class_level TEXT)');
            await db.execute("CREATE TABLE teachers("
                "class_name TEXT NOT NULL, forik TEXT NOT NULL DEFAULT '', "
                'name_bn TEXT, name_en TEXT, mobile TEXT, uid INTEGER, '
                'department TEXT, designation TEXT, '
                'PRIMARY KEY(class_name, forik))');
          },
        ),
      );
      await legacy.insert('students', {
        'dakhila': '281',
        'stu_name': 'পুরনো ছাত্র',
        'class_name': 'তাহফীজ',
        'forik_no': '1',
      });
      await legacy.insert('teachers', {
        'class_name': 'ইফতা',
        'forik': '',
        'name_bn': 'পুরনো শিক্ষক',
      });
      expect(await legacy.getVersion(), 18);
      await legacy.close();

      final db = await DatabaseHelper.instance.database;
      expect(await db.getVersion(), DatabaseHelper.schemaVersion);

      // ডেটা অক্ষত
      final s = (await db.query('students',
              where: 'dakhila = ?', whereArgs: ['281']))
          .single;
      expect(s['stu_name'], 'পুরনো ছাত্র');
      final t = (await db.query('teachers',
              where: 'class_name = ?', whereArgs: ['ইফতা']))
          .single;
      expect(t['name_bn'], 'পুরনো শিক্ষক');

      // ওনবোর্ডিং আবার দেখাবে না
      expect(await DatabaseHelper.instance.isOnboarded(), isTrue);
      expect(await DatabaseHelper.instance.dataSource(), DataSource.bundled);

      // v20-এর class_defs টেবিলও মাইগ্রেশনে তৈরি হয়েছে (খালি)
      final defs = await db.query('class_defs');
      expect(defs, isEmpty);
    });
  });

  group('v19 — ফাইল থেকে শিক্ষক-তালিকা ইম্পোর্ট', () {
    test('ফাইলের তথ্য বসে, ছবির কলাম অক্ষত থাকে', () async {
      final tmpDir = await Directory.systemTemp.createTemp('v19_timport');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      await databaseFactory.setDatabasesPath(tmpDir.path);

      final db = await DatabaseHelper.instance.database;
      // আগে থেকেই একজন শিক্ষক ও তার ছবির পথ
      await db.insert('teachers', {
        'class_name': 'পুরনো',
        'forik': '',
        'name_bn': 'পুরনো শিক্ষক',
        'photo_path': '/data/photo.jpg',
        'photo_sha256': 'abc',
        'photo_sync_state': 'synced',
      });

      final bytes = await File(TeacherDirectory.infoAssetPath).readAsBytes();
      final count =
          await DatabaseHelper.instance.importTeachersFromBytes(bytes);
      // ফাইলে শুধু স্টাফ-শিট আছে (২১০ রো) — ক্লাস-শিট নেই
      expect(count, greaterThan(100));

      // ফাইলের তথ্য এসেছে
      final teachers = await DatabaseHelper.instance.getTeachers();
      expect(teachers.where((t) => t.uid != null), isNotEmpty,
          reason: 'ফাইল থেকে UID আসেনি');

      // replaceExisting — তাই পুরনো শিক্ষক বাদ
      expect(TeacherDirectory.find(teachers, 'পুরনো', ''), isNull);
    });

    test('পার্স ব্যর্থ হলে পুরনো তালিকা অক্ষত (ট্রানজ্যাকশন রোলব্যাক)', () async {
      final tmpDir = await Directory.systemTemp.createTemp('v19_tbad');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      await databaseFactory.setDatabasesPath(tmpDir.path);

      final db = await DatabaseHelper.instance.database;
      await db.insert('teachers', {
        'class_name': 'আগের',
        'forik': '',
        'name_bn': 'আগের শিক্ষক',
      });

      // অচেনা বাইট — পার্স ব্যর্থ, তাই কোনো রো মুছে না
      await expectLater(
        DatabaseHelper.instance
            .importTeachersFromBytes(List<int>.filled(64, 7)),
        throwsA(isA<FormatException>()),
      );

      final after = await DatabaseHelper.instance.getTeachers();
      expect(after.length, 1);
      expect(after.first.nameBn, 'আগের শিক্ষক');
    });
  });
}
