/// **আপডেট-সেফটি (DB v20 → v21)** — অ্যাপ আপডেট করলে ব্যবহারকারীর ছবি, ডকুমেন্ট
/// ও তথ্য কিছুই হারায় না।
///
/// ⚠️ এই ফাইলটি `DatabaseHelper._upgradeDB`-এর **আপডেট-সেফটি চুক্তির রক্ষক**:
/// ভবিষ্যতে কোনো `_upgradeToV*` ভুলে ডেটা/ফাইল মুছতে শুরু করলে এখানেই টেস্ট ফেলবে।
///
/// পদ্ধতি: হাতে একটি **v20 ইনস্টল** বানানো হয় (ছাত্র · ডক · শিক্ষক · শিক্ষক-ডক ·
/// কেস-নোট + ডিস্কে আসল ফাইল), তারপর `DatabaseHelper` দিয়ে খোলা হয় → মাইগ্রেশন
/// v21-এ ওঠে → আগের-পরের হুবহু তুলনা।
library;

import 'dart:io';

import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// হাতে বানানো v20 ইনস্টলের ফোল্ডার ও ডিস্কে থাকা ফাইলগুলোর তালিকা।
class _V20Install {
  _V20Install(this.dir, this.files);

  final Directory dir;
  final List<String> files;
}

/// একটি টেবিলের রো-সংখ্যা।
Future<int> _count(Database db, String table) async =>
    (await db.rawQuery('SELECT COUNT(*) AS c FROM $table')).first['c'] as int;

/// v20 ইনস্টল বানায় — স্কিমা + ডেটা + ডিস্কে আসল ফাইল।
Future<_V20Install> _makeV20Install(String tag) async {
  final tmpDir = await Directory.systemTemp.createTemp('upgrade_$tag');
  await databaseFactory.setDatabasesPath(tmpDir.path);

  // --- ডিস্কের ফাইল: ৩টি ছাত্র-ডক + ১টি শিক্ষক-ছবি + ১টি শিক্ষক-ডক ---
  final docDir = Directory(
      p.join(tmpDir.path, 'DakhilaCamera', 'v2', 'তাহফীজ', '1', '281'));
  await docDir.create(recursive: true);
  final photo = File(p.join(docDir.path, '281_PHOTO.jpg'));
  final birth = File(p.join(docDir.path, '281_BIRTH.jpg'));
  final form = File(p.join(docDir.path, '281_FORM.pdf'));

  final teacherPhoto = File(p.join(
      tmpDir.path, 'DakhilaCamera', 'Teachers', 'ইফতা', 'all', 'শিক্ষক.jpg'));
  await teacherPhoto.parent.create(recursive: true);
  final voter = File(p.join(
      tmpDir.path, 'DakhilaCamera', 'teacher_docs', 'ইফতা', 'VOTER_ID.jpg'));
  await voter.parent.create(recursive: true);

  for (final f in [photo, birth, form, teacherPhoto, voter]) {
    await f.writeAsBytes(List<int>.generate(64, (i) => i));
  }

  // --- হাতে বানানো v20 ডিবি, তথ্য সহ ---
  final legacy = await databaseFactory.openDatabase(
    p.join(tmpDir.path, 'dakhila.db'),
    options: OpenDatabaseOptions(
      version: 20,
      onCreate: (db, version) async {
        await db.execute('CREATE TABLE students('
            'dakhila TEXT PRIMARY KEY, stu_name TEXT, class_name TEXT, '
            'forik_no TEXT, class_level TEXT, image_path TEXT, '
            'is_captured INTEGER, total_docs INTEGER, is_edited INTEGER, '
            'synced_at TEXT)');
        await db.execute('CREATE TABLE documents('
            'id INTEGER PRIMARY KEY AUTOINCREMENT, dakhila TEXT, doc_type TEXT, '
            'storage_path TEXT, mime_type TEXT, file_size INTEGER, '
            'file_sha256 TEXT, captured_by TEXT, captured_at TEXT, '
            'updated_at TEXT, deleted_at TEXT, is_verified INTEGER)');
        await db.execute('CREATE TABLE teachers('
            "class_name TEXT NOT NULL, forik TEXT NOT NULL DEFAULT '', "
            'name_bn TEXT, photo_path TEXT, photo_sha256 TEXT, '
            "photo_sync_state TEXT DEFAULT 'local', "
            'PRIMARY KEY(class_name, forik))');
        await db.execute('CREATE TABLE teacher_docs('
            "class_name TEXT NOT NULL, forik TEXT NOT NULL DEFAULT '', "
            'doc_type TEXT NOT NULL, storage_path TEXT, file_sha256 TEXT, '
            'PRIMARY KEY(class_name, forik, doc_type))');
        await db.execute('CREATE TABLE case_notes('
            'id INTEGER PRIMARY KEY AUTOINCREMENT, dakhila TEXT, note_date TEXT, '
            'category TEXT, title TEXT, details TEXT, deleted_at TEXT)');
        await db.execute('CREATE TABLE app_meta('
            'key TEXT PRIMARY KEY, value TEXT, updated_at TEXT)');
      },
    ),
  );

  await legacy.insert('students', {
    'dakhila': '281',
    'stu_name': 'পুরনো ছাত্র',
    'class_name': 'তাহফীজ',
    'forik_no': '1',
    'class_level': '1',
    'image_path': photo.path,
    'is_captured': 1,
    'total_docs': 3,
    'is_edited': 1,
  });
  await legacy.insert('students', {
    'dakhila': '282',
    'stu_name': 'দ্বিতীয় ছাত্র',
    'class_name': 'তাহফীজ',
    'forik_no': '1',
  });
  await legacy.insert('documents', {
    'dakhila': '281',
    'doc_type': 'PHOTO',
    'storage_path': photo.path,
    'mime_type': 'image/jpeg',
    'file_size': 64,
    'file_sha256': 'sha-photo',
    'captured_at': '2026-01-01 10:00:00',
    'is_verified': 1,
  });
  await legacy.insert('documents', {
    'dakhila': '281',
    'doc_type': 'BIRTH',
    'storage_path': birth.path,
    'mime_type': 'image/jpeg',
    'file_size': 64,
    'file_sha256': 'sha-birth',
  });
  await legacy.insert('documents', {
    'dakhila': '281',
    'doc_type': 'FORM',
    'storage_path': form.path,
    'mime_type': 'application/pdf',
    'file_size': 64,
    'file_sha256': 'sha-form',
  });
  // আগেই নরম-মুছে-ফেলা (soft-deleted) রো — মাইগ্রেশনে আবার সক্রিয় হবে না
  await legacy.insert('documents', {
    'dakhila': '282',
    'doc_type': 'FORM',
    'storage_path': '/tmp/already-deleted.pdf',
    'mime_type': 'application/pdf',
    'file_size': 10,
    'file_sha256': 'sha-old',
    'deleted_at': '2026-02-02 09:00:00',
  });
  await legacy.insert('teachers', {
    'class_name': 'ইফতা',
    'forik': '',
    'name_bn': 'পুরনো শিক্ষক',
    'photo_path': teacherPhoto.path,
    'photo_sha256': 'sha-teacher',
    'photo_sync_state': 'synced',
  });
  await legacy.insert('teacher_docs', {
    'class_name': 'ইফতা',
    'forik': '',
    'doc_type': 'VOTER_ID',
    'storage_path': voter.path,
    'file_sha256': 'sha-voter',
  });
  await legacy.insert('case_notes', {
    'dakhila': '281',
    'note_date': '2026-01-05',
    'category': 'সাধারণ',
    'title': 'পুরনো নোট',
    'details': 'মাইগ্রেশনে মুছবে না',
  });
  await legacy.insert('app_meta', {'key': MetaKeys.onboardingDone, 'value': '1'});
  await legacy.insert(
      'app_meta', {'key': MetaKeys.dataSource, 'value': DataSource.bundled});
  await legacy.insert(
      'app_meta', {'key': MetaKeys.instituteName, 'value': 'পুরনো মাদ্রাসা'});

  expect(await legacy.getVersion(), 20);
  await legacy.close();
  return _V20Install(
      tmpDir, [photo.path, birth.path, form.path, teacherPhoto.path, voter.path]);
}


void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('v20 → v21 আপডেট (আপডেট-সেফটি)', () {
    test('ছবি · ডক · শিক্ষক · নোট — সব তথ্য হুবহু অক্ষত', () async {
      final install = await _makeV20Install('safe');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await install.dir.exists()) await install.dir.delete(recursive: true);
      });

      final db = await DatabaseHelper.instance.database;
      expect(await db.getVersion(), DatabaseHelper.schemaVersion);
      expect(DatabaseHelper.schemaVersion, 32,
          reason: 'স্কিমা-সংস্করণ বদলালে এই রক্ষক-টেস্ট নতুন সংস্করণের জন্য হালনাগাদ করুন');

      // v22: চ্যাট টেবিল, v23: কিউ-ব্যাকঅফের কলাম, v24: ফাইল-সংযুক্তি —
      // মাইগ্রেশন কেবল **যোগ** করে, কিছু মুছে ফেলে না (আপডেট-সেফটি চুক্তি)
      final chatTables = (await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name LIKE 'chat_%' "
        'ORDER BY name')).map((r) => r['name']).toList();
      expect(chatTables, containsAll(<String>[
        'chat_conversations', 'chat_messages', 'chat_peers', 'chat_state'
      ]), reason: 'v21→v22 মাইগ্রেশনে চ্যাট টেবিল তৈরি হতে হবে');

      // v23→v24→v25: পুরনো ইনস্টলে নতুন কলামগুলো ALTER-এ এসেছে কি না — এটিই
      // প্রমাণ যে আপগ্রেড চেইন **অ্যাডিটিভ** (কিছুই নষ্ট হয় না, পুরোনো ইনস্টলও টিকে)
      final msgCols = (await db.rawQuery('PRAGMA table_info(chat_messages)'))
          .map((r) => '${r['name']}')
          .toSet();
      expect(msgCols, containsAll(<String>[
        'attempts', 'next_retry_at', 'attachment_json', 'attachment_name'
      ]), reason: 'v23/v24-এর চারটি কলামই পুরনো DB-তে যোগ হতে হবে');
      expect(msgCols, containsAll(<String>['edited', 'hidden_at']),
          reason: 'v25 (বার্তা-কন্ট্রোল): সংশোধন-চিহ্ন ও লোকাল-লুকানোর কলাম ALTER-এ আসবে');

      // ---- ছাত্র: রো-সংখ্যা ও মান অপরিবর্তিত ----
      expect(await _count(db, 'students'), 2);
      // v30: admin-নিয়ন্ত্রিত স্ট্যাটাস-কলাম পুরনো DB-তে যোগ হলো, ডিফল্ট active
      final stuCols = (await db.rawQuery('PRAGMA table_info(students)'))
          .map((r) => '${r['name']}')
          .toSet();
      expect(stuCols, containsAll(<String>['status', 'status_date', 'status_note']),
          reason: 'v30: status কলাম অ্যাডিটিভ ALTER-এ আসবে');
      expect(
          (await db.query('students', where: "dakhila = '281'")).single['status'],
          'active',
          reason: 'পুরোনো ছাত্রের ডিফল্ট স্ট্যাটাস active — কিছুই হারায় না');
      final s = (await db.query('students',
              where: 'dakhila = ?', whereArgs: ['281']))
          .single;
      expect(s['stu_name'], 'পুরনো ছাত্র');
      expect(s['class_name'], 'তাহফীজ');
      expect(s['image_path'], isNotNull);
      expect(s['is_captured'], 1);
      expect(s['total_docs'], 3);
      expect(s['is_edited'], 1);

      // ---- ডকুমেন্ট: ৪টি রো-ই অটুট (নরম-মুছে-ফেলা রো সহ) ----
      expect(await _count(db, 'documents'), 4);
      final photoRow = (await db.query('documents',
              where: "doc_type = 'PHOTO'"))
          .single;
      expect(photoRow['file_sha256'], 'sha-photo');
      expect(photoRow['storage_path'], isNotNull);
      expect(photoRow['is_verified'], 1);
      final softDeleted = (await db.query('documents',
              where: 'deleted_at IS NOT NULL'))
          .single;
      expect(softDeleted['dakhila'], '282');
      expect(softDeleted['deleted_at'], '2026-02-02 09:00:00');

      // ---- শিক্ষক · শিক্ষক-ডক · কেস-নোট ----
      final t = (await db.query('teachers')).single;
      expect(t['name_bn'], 'পুরনো শিক্ষক');
      expect(t['photo_sha256'], 'sha-teacher');
      expect(t['photo_sync_state'], 'synced');
      expect((await db.query('teacher_docs')).single['file_sha256'], 'sha-voter');
      expect((await db.query('case_notes')).single['title'], 'পুরনো নোট');

      // ---- ডিস্কের ৫টি ফাইলই আছে ----
      for (final path in install.files) {
        expect(File(path).existsSync(), isTrue,
            reason: 'আপডেটে ফাইল হারিয়ে গেছে: $path');
      }

      // ---- ওনবোর্ডিং আবার আসবে না; প্রতিষ্ঠান-পরিচয় ও ডেটা-উৎস অটুট ----
      expect(await DatabaseHelper.instance.isOnboarded(), isTrue);
      expect(await DatabaseHelper.instance.dataSource(), DataSource.bundled);
      expect(await DatabaseHelper.instance.instituteName(), 'পুরনো মাদ্রাসা');
      expect((await DatabaseHelper.instance.allMeta())[MetaKeys.lastVersionSeen],
          '${DatabaseHelper.schemaVersion}');

      // ---- v22→v24 চেইনে চ্যাট-টেবিল + ফাইল-কলাম এসেছে (পুরনো ডেটা অক্ষত) ----
      final chatCols = await db.rawQuery('PRAGMA table_info(chat_messages)');
      final chatNames = {for (final c in chatCols) '${c['name']}'};
      expect(chatNames, containsAll(['attempts', 'next_retry_at', 'attachment_json']));
      expect(await _count(db, 'chat_messages'), 0);

      // ---- অ্যাপের আসল পাঠ-পথ পুরনো ডেটায় কাজ করে ----
      expect((await DatabaseHelper.instance.getAllStudents()).length, 2);
    });

    test('আবার খুললেও (রিস্টার্ট/আপডেট) ডেটা অপরিবর্তিত — idempotent', () async {
      final install = await _makeV20Install('twice');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await install.dir.exists()) await install.dir.delete(recursive: true);
      });

      final first = await DatabaseHelper.instance.database;
      expect(await first.getVersion(), DatabaseHelper.schemaVersion);
      expect(await _count(first, 'students'), 2);
      expect(await _count(first, 'documents'), 4);

      // বন্ধ করে আবার খোলা — দ্বিতীয়বার কোনো মাইগ্রেশন চলে না
      await DatabaseHelper.instance.resetForTest();
      final second = await DatabaseHelper.instance.database;
      expect(await second.getVersion(), DatabaseHelper.schemaVersion);
      expect(await _count(second, 'students'), 2);
      expect(await _count(second, 'documents'), 4);
      expect(await _count(second, 'teachers'), 1);
      expect(await DatabaseHelper.instance.isOnboarded(), isTrue);
      for (final path in install.files) {
        expect(File(path).existsSync(), isTrue);
      }
    });

    test('পুরনো APK ফিরিয়ে ইনস্টল করলেও (ডাউনগ্রেড) ডেটা ও ফাইল অটুট', () async {
      final install = await _makeV20Install('downgrade');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await install.dir.exists()) await install.dir.delete(recursive: true);
      });

      // ১) নতুন অ্যাপ: v20 → v21 আপডেট
      final upgraded = await DatabaseHelper.instance.database;
      expect(await upgraded.getVersion(), DatabaseHelper.schemaVersion);
      await DatabaseHelper.instance.resetForTest();

      // ২) পুরনো কোড সিমুলেট: একই ফাইল `version: 20` দিয়ে খোলা।
      //    sqflite ডাউনগ্রেডে কিছু মোছে না — কেবল সংস্করণ-নাম্বার নামায়
      //    (`sqflite_common/lib/src/database_mixin.dart`)।
      final legacy = await databaseFactory.openDatabase(
        p.join(install.dir.path, 'dakhila.db'),
        options: OpenDatabaseOptions(version: 20),
      );
      expect(await legacy.getVersion(), 20);
      expect(await _count(legacy, 'students'), 2);
      expect(await _count(legacy, 'documents'), 4);
      await legacy.close();

      // ৩) আবার নতুন অ্যাপ: ২০ → ২১ মাইগ্রেশন পুনরায় চলে — ডেটা অপরিবর্তিত
      final again = await DatabaseHelper.instance.database;
      expect(await again.getVersion(), DatabaseHelper.schemaVersion);
      expect(await _count(again, 'students'), 2);
      expect(await _count(again, 'documents'), 4);
      expect(await _count(again, 'teachers'), 1);
      expect(await DatabaseHelper.instance.isOnboarded(), isTrue);
      for (final path in install.files) {
        expect(File(path).existsSync(), isTrue,
            reason: 'ডাউনগ্রেড/পুনঃআপডেটে ফাইল হারিয়ে গেছে: $path');
      }
    });
  });

  group('ফ্রেশ ইনস্টল (v24)', () {
    test('নিজে থেকে কোনো বাণ্ডেল ডেটা ঢোকে না; স্কিমা-সংস্করণ লেখা হয়',
        () async {
      final tmpDir = await Directory.systemTemp.createTemp('upgrade_fresh');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      await databaseFactory.setDatabasesPath(tmpDir.path);

      final db = await DatabaseHelper.instance.database;
      expect(await db.getVersion(), DatabaseHelper.schemaVersion);
      expect(await _count(db, 'students'), 0);
      expect(await _count(db, 'teachers'), 0);
      expect(await DatabaseHelper.instance.isOnboarded(), isFalse);
      expect(await DatabaseHelper.instance.dataSource(), DataSource.none);
      expect((await DatabaseHelper.instance.allMeta())[MetaKeys.lastVersionSeen],
          '${DatabaseHelper.schemaVersion}');
    });
  });
}

