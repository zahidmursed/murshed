import 'dart:io';

import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Phase 3A রিগ্রেশন:
/// * SQLite টিউনিং — খোলার সময় WAL + synchronous=NORMAL + foreign_keys=ON
/// * v13 → v14 মাইগ্রেশন: `students(class_name, forik_no)` ইনডেক্স, ডেটা অটুট
/// * FileProvider পাথ-স্কোপ সংকীর্ণ (root/পুরো-ট্রি খোলা বন্ধ, শেয়ার-ফোল্ডার অটুট)
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('SQLite টিউনিং (Phase 3A)', () {
    late Directory tmpDir;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('p3_tuning_db');
      await databaseFactory.setDatabasesPath(tmpDir.path);
    });

    tearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    test('খোলার সময় WAL + synchronous=NORMAL + foreign_keys=ON বসে', () async {
      await DatabaseHelper.instance.importJsonIfEmpty(force: true);
      final db = await DatabaseHelper.instance.database;

      final journal = (await db.rawQuery('PRAGMA journal_mode')).first;
      expect('${journal['journal_mode']}'.toLowerCase(), 'wal');

      // NORMAL = 1 (0=OFF, 2=FULL, 3=EXTRA)
      final sync = (await db.rawQuery('PRAGMA synchronous')).first;
      expect(sync['synchronous'], 1);

      // FK enforcement — H1b-এর নির্ভরতা (documents → students CASCADE)
      final fk = (await db.rawQuery('PRAGMA foreign_keys')).first;
      expect(fk['foreign_keys'], 1);
    });

    test('নতুন DB-তে ক্লাস/ফরিক ইনডেক্স তৈরি হয় ও কোয়েরি ঠিক থাকে', () async {
      await DatabaseHelper.instance.importJsonIfEmpty(force: true);
      final db = await DatabaseHelper.instance.database;

      final indexNames = (await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index' "
        "AND tbl_name = 'students'",
      ))
          .map((r) => r['name'] as String)
          .toSet();
      expect(
        indexNames,
        containsAll(<String>['idx_students_forik', 'idx_students_class_forik']),
      );

      // ইনডেক্স বসানোর পরেও ক্লাস-ভিত্তিক কোয়েরি আগের মতোই ফল দেয়
      final first = (await DatabaseHelper.instance.getAllStudents()).first;
      final classStudents = await DatabaseHelper.instance
          .getAllStudents(classFilter: first.className);
      expect(classStudents, isNotEmpty);
      expect(
        classStudents.every((s) => s.className == first.className),
        isTrue,
      );

      final stats = await DatabaseHelper.instance
          .getForikStats(classFilter: first.className);
      expect(stats.fold<int>(0, (sum, st) => sum + st.total),
          classStudents.length);
      expect(
        await DatabaseHelper.instance
            .getForiksForClass(className: first.className),
        isNotEmpty,
      );
    });

    test('v13 ডেটাবেস খুললেই v14…v20 মাইগ্রেশন — ডেটা অটুট, ইনডেক্স/কলাম বসে',
        () async {
      final path = p.join(tmpDir.path, 'dakhila.db');

      // হাতে বানানো পুরনো (v13) ডেটাবেস — মিনিমাল স্কিমা + v13-এর cloud_docs
      final legacy = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 13,
          onCreate: (db, version) async {
            await db.execute('CREATE TABLE students('
                'dakhila TEXT PRIMARY KEY, stu_name TEXT, '
                'class_name TEXT, forik_no TEXT)');
            await db.execute('CREATE TABLE cloud_docs('
                'dakhila TEXT NOT NULL, doc_type TEXT NOT NULL, '
                'storage_path TEXT, mime_type TEXT, captured_by TEXT, '
                'captured_at TEXT, is_verified INTEGER DEFAULT 0, '
                'synced_at TEXT, PRIMARY KEY(dakhila, doc_type))');
          },
        ),
      );
      await legacy.insert('students', {
        'dakhila': '281',
        'stu_name': 'পুরনো রেকর্ড',
        'class_name': 'তাহফীজ',
        'forik_no': '1',
      });
      expect(await legacy.getVersion(), 13);
      final legacyJournal =
          (await legacy.rawQuery('PRAGMA journal_mode')).first['journal_mode'];
      expect('$legacyJournal'.toLowerCase(), isNot('wal'),
          reason: 'পুরনো ফাইল ডিফল্টে rollback-journal-এ থাকে');
      await legacy.close();

      // helper খুললেই onConfigure + onUpgrade → সর্বশেষ স্কিমা (v22)
      final db = await DatabaseHelper.instance.database;
      expect(await db.getVersion(), DatabaseHelper.schemaVersion);

      final indexNames = (await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index' "
        "AND tbl_name = 'students'",
      ))
          .map((r) => r['name'] as String)
          .toSet();
      expect(indexNames, contains('idx_students_class_forik'),
          reason: 'v14: ক্লাস/ফরিক ইনডেক্স');

      final cloudCols = (await db.rawQuery('PRAGMA table_info(cloud_docs)'))
          .map((r) => r['name'] as String)
          .toSet();
      expect(cloudCols, containsAll(<String>['file_sha256', 'file_size']),
          reason: 'v15: আমদানি-যাচাইয়ের কলাম');

      // v16: শিক্ষক-ছবির কলাম (টেবিল না থাকলেও এখানে বানিয়ে ফেলে)
      final teacherCols = (await db.rawQuery('PRAGMA table_info(teachers)'))
          .map((r) => r['name'] as String)
          .toSet();
      expect(
          teacherCols,
          containsAll(<String>[
            'photo_path',
            'photo_server_path',
            'photo_sha256',
            'photo_sync_state',
            'photo_server_at',
            'photo_by',
          ]),
          reason: 'v16: শিক্ষকের ছবি');

      // v17: শিক্ষকের ডকুমেন্ট টেবিল
      final tdoc = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'teacher_docs'");
      expect(tdoc, isNotEmpty, reason: 'v17: teacher_docs');
      final tdocCols = (await db.rawQuery('PRAGMA table_info(teacher_docs)'))
          .map((r) => r['name'] as String)
          .toSet();
      expect(
          tdocCols,
          containsAll(<String>[
            'class_name',
            'forik',
            'doc_type',
            'file_path',
            'storage_path',
            'file_sha256',
            'sync_state',
          ]),
          reason: 'v17: ডক-কলাম');

      // v18: প্রাতিষ্ঠানিক শিক্ষক/স্টাফ তথ্য (UID, বিভাগ, পদবি) — একই teachers
      // টেবিলে যোগ হয়েছে এবং xlsx সিড থেকে মান বসেছে
      expect(
          teacherCols,
          containsAll(<String>['uid', 'department', 'designation']),
          reason: 'v18: UID/বিভাগ/পদবি');
      final staffRow = await db.query('teachers',
          where: 'uid IS NOT NULL', limit: 1);
      expect(staffRow, isNotEmpty,
          reason: 'v18: সিড থেকে UID-সহ স্টাফ-রো বসেছে');

      // ডেটা অটুট
      final rows =
          await db.query('students', where: 'dakhila = ?', whereArgs: ['281']);
      expect(rows.length, 1);
      expect(rows.first['stu_name'], 'পুরনো রেকর্ড');

      // আপগ্রেডের পরেই WAL চালু হয়েছে
      expect(
        '${(await db.rawQuery('PRAGMA journal_mode')).first['journal_mode']}'
            .toLowerCase(),
        'wal',
      );
    });
  });

  group('FileProvider পাথ-স্কোপ (Phase 3A)', () {
    test('file_paths.xml — শুধু প্রকৃত শেয়ার-ফোল্ডার খোলা, পুরো ট্রি নয়',
        () async {
      final xml = await File('android/app/src/main/res/xml/file_paths.xml')
          .readAsString();

      // root-path/external-path (পাবলিক স্টোরেজ) একেবারেই নিষিদ্ধ
      expect(xml.contains('root-path'), isFalse);
      expect(xml.contains('<external-path'), isFalse);

      // files/external-files-এ path="." = পুরো অ্যাপ-ট্রি খোলা → নিষিদ্ধ
      final wideOpen =
          RegExp(r'<(files-path|external-files-path)[^>]*path="\.\s*"');
      expect(wideOpen.hasMatch(xml), isFalse,
          reason: 'ফাইল-স্কোপ পুরো ট্রি খুলে দিচ্ছে (SEC)');

      // প্রকৃত শেয়ার/ভিউ-ফোল্ডার ঘোষিত (নাহলে শেয়ার নীরবে ভেঙে যাবে)
      for (final dir in ['Export/', 'DakhilaCamera/']) {
        expect(xml.contains('path="$dir"'), isTrue,
            reason: '$dir ঘোষিত নয় — shareFile/viewFile ব্যর্থ হবে');
      }
      // APK-আপডেট ও অস্থায়ী ফাইল cache/-এ → cache-path দরকার
      expect(xml.contains('<cache-path'), isTrue);

      // কোড-সাইড ফোল্ডার-নামের সাথে মিলছে কি না (রিফ্যাক্টারে নীরবে শেয়ার ভাঙা ঠেকাতে)
      final exportService =
          await File('lib/services/export_service.dart').readAsString();
      expect(exportService.contains("'Export'"), isTrue);
      final storage =
          await File('lib/services/storage_service.dart').readAsString();
      expect(storage.contains("'DakhilaCamera'"), isTrue);
    });

    test('manifest: provider অ-এক্সপোর্টেড, শুধু URI-grant', () async {
      final manifest =
          await File('android/app/src/main/AndroidManifest.xml').readAsString();
      // পুরো <provider>…</provider> ব্লক (paths রেফারেন্স child <meta-data>-তে)
      final provider =
          RegExp(r'<provider[\s\S]*?</provider>').firstMatch(manifest);
      expect(provider, isNotNull, reason: 'FileProvider ঘোষণা নেই');
      final decl = provider!.group(0)!;
      expect(decl.contains('android:exported="false"'), isTrue,
          reason: 'provider এক্সপোর্টেড হলে যেকোনো অ্যাপ URI চাইতে পারত');
      expect(decl.contains('android:grantUriPermissions="true"'), isTrue,
          reason: 'shareFile/viewFile intent-এ read-grant ছাড়া চলবে না');
      expect(decl.contains('@xml/file_paths'), isTrue);
    });
  });
}
