import 'dart:io';

import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/models/document.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<void> openTempDb() async {
    final tmpDir = await Directory.systemTemp.createTemp('dakhila_sync_test');
    await databaseFactory.setDatabasesPath(tmpDir.path);
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });
  }

  Future<void> seedStudents(List<String> dakhilas) async {
    await DatabaseHelper.instance.replaceAllStudents([
      for (final d in dakhilas)
        {
          'dakhila': d,
          'stu_name': 'টেস্ট ছাত্র $d',
          'class_name': 'হিফজুল কুরআন',
          'forik_no': '1',
          'father_name': 'অভিভাবক',
          'dakhila_year': '2026',
        },
    ]);
  }

  Future<void> insertDoc(String dakhila, String type, String path) async {
    final db = await DatabaseHelper.instance.database;
    await db.insert('documents', {
      'dakhila': dakhila,
      'doc_type': type,
      'file_path': path,
      'file_ext': 'jpg',
      'mime_type': 'image/jpeg',
      'status': 1,
      'updated_at': '2026-09-19T10:00:00',
    });
  }

  test('doc sync-state lifecycle: pending → synced/failed + retry', () async {
    await openTempDb();
    await seedStudents(['554']);
    await insertDoc('554', 'PHOTO', '/tmp/554.jpg');

    final counts0 = await DatabaseHelper.instance.docSyncCounts();
    expect(counts0['pending'], 1);
    expect(counts0['total'], 1);
    expect(await DatabaseHelper.instance.countPendingDocs(), 1);

    // সফল আপলোড → synced (storage_path সহ)
    await DatabaseHelper.instance.markDocSynced(
        '554', DocType.PHOTO, 'uploads/2026/554.jpg', 'teacher@x.com');
    var counts = await DatabaseHelper.instance.docSyncCounts();
    expect(counts['synced'], 1);
    expect(counts['pending'], 0);

    // দ্বিতীয় ডক ব্যর্থ হলে failed — নতুন নিয়মে সঙ্গে-সঙ্গে পুনঃচেষ্টা নয়
    // (ব্যাকঅফ ২ মিনিট); সময় পার হলে getPendingDocs আবার তাকেই দেয়।
    await insertDoc('554', 'BIRTH', '/tmp/554_b.jpg');
    await DatabaseHelper.instance.markDocFailed('554', DocType.BIRTH,
        code: 'FILE_MISSING', reason: 'ফাইলটি নেই');
    expect(await DatabaseHelper.instance.getPendingDocs(limit: 10), isEmpty,
        reason: 'ব্যাকঅফ চলাকালীন স্বয়ংক্রিয় কিউতে আসে না');
    final db = await DatabaseHelper.instance.database;
    final failedRow = (await db.query('documents',
            where: 'dakhila = ? AND doc_type = ?',
            whereArgs: ['554', 'BIRTH']))
        .first;
    expect(failedRow['sync_state'], 'failed');
    expect(failedRow['sync_error_code'], 'FILE_MISSING');
    expect(failedRow['sync_error'], 'ফাইলটি নেই');
    expect(failedRow['sync_attempts'], 1);
    expect(failedRow['next_retry_at'], isNotNull);
    // ব্যাকঅফ-সময় পেরিয়েছে ধরে নিলে আবার কিউতে
    await db.rawUpdate(
        "UPDATE documents SET next_retry_at = '2000-01-01T00:00:00'");
    final pending = await DatabaseHelper.instance.getPendingDocs(limit: 10);
    expect(pending.map((d) => d.type.name), contains('BIRTH'));

    // skipped হলে তালিকা থেকে বাদ
    await DatabaseHelper.instance
        .markDocSynced('554', DocType.BIRTH, 'uploads/2026/554_b.jpg', null);
    await db.update('documents', {'sync_state': 'skipped'},
        where: 'dakhila = ? AND doc_type = ?', whereArgs: ['554', 'PHOTO']);
    expect(await DatabaseHelper.instance.getPendingDocs(limit: 10), isEmpty);

    // পুরনো ছবির নিয়ম: synced নয় এমন সবকিছু → pending
    // (আগে PHOTO=skipped, BIRTH=synced ছিল → কেবল PHOTO বদলায়)
    final n = await DatabaseHelper.instance.setAllDocsSyncState(true);
    expect(n, 1);
    final counts2 = await DatabaseHelper.instance.docSyncCounts();
    expect(counts2['pending'], 1);
    expect(counts2['synced'], 1);
  });

  test('requeueSyncedDocs: আগের সার্ভারের synced ছবি আবার pending', () async {
    await openTempDb();
    await seedStudents(['554', '555', '556']);
    await insertDoc('554', 'PHOTO', '/tmp/554.jpg');
    await insertDoc('555', 'PHOTO', '/tmp/555.jpg');
    final db = await DatabaseHelper.instance.database;
    await db.update('documents', {'sync_state': 'synced'});
    // 555 = skipped (ইউজার নিজে বাদ দিয়েছে) — নতুন সার্ভারেও উঠবে না
    await db.update('documents', {'sync_state': 'skipped'},
        where: 'dakhila = ?', whereArgs: ['555']);
    // 556 = synced কিন্তু ডিস্কে ফাইল নেই (ফাঁকা path) — ব্যাজ পচাবে না
    await db.insert('documents', {
      'dakhila': '556',
      'doc_type': 'PHOTO',
      'file_path': '',
      'file_ext': 'jpg',
      'status': 1,
      'sync_state': 'synced',
    });

    final n = await DatabaseHelper.instance.requeueSyncedDocs();
    expect(n, 1, reason: 'কেবল ডিস্কে-ফাইল-থাকা synced রো ফেরে');
    final rows =
        await db.query('documents', columns: ['dakhila', 'sync_state']);
    expect(
        rows.firstWhere((r) => r['dakhila'] == '554')['sync_state'], 'pending');
    expect(
        rows.firstWhere((r) => r['dakhila'] == '555')['sync_state'], 'skipped');
    expect(
        rows.firstWhere((r) => r['dakhila'] == '556')['sync_state'], 'synced');
    final counts = await DatabaseHelper.instance.docSyncCounts();
    expect(counts['pending'], 1,
        reason: 'ফাঁকা-পথ রো upload-শর্তেও পড়ে না, তাই ব্যাজ বাড়ে না');
  });

  test('requeueSyncedDocsNotOnServer: কেবল নতুন সার্ভারে-না-থাকা রো', () async {
    await openTempDb();
    await seedStudents(['554', '555', '556']);
    await insertDoc('554', 'PHOTO', '/tmp/554.jpg'); // সার্ভারে আছে
    await insertDoc('555', 'PHOTO', '/tmp/555.jpg'); // সার্ভারে নেই
    await insertDoc('556', 'PHOTO', '/tmp/556.jpg'); // সার্ভারে আছে
    final db = await DatabaseHelper.instance.database;
    await db.update('documents', {'sync_state': 'synced'});

    final n = await DatabaseHelper.instance
        .requeueSyncedDocsNotOnServer({'554|PHOTO', '556|PHOTO'});
    expect(n, 1);
    final rows =
        await db.query('documents', columns: ['dakhila', 'sync_state']);
    expect(
        rows.firstWhere((r) => r['dakhila'] == '554')['sync_state'], 'synced');
    expect(
        rows.firstWhere((r) => r['dakhila'] == '555')['sync_state'], 'pending');
    expect(
        rows.firstWhere((r) => r['dakhila'] == '556')['sync_state'], 'synced');
  });

  test('sync_log keeps only last 30 sessions', () async {
    await openTempDb();
    for (var i = 0; i < 35; i++) {
      await DatabaseHelper.instance.addSyncLog(
        startedAt: '2026-09-19T10:$i:00',
        uploaded: i,
        downloaded: 0,
        failed: 0,
        note: 't$i',
      );
    }
    final logs = await DatabaseHelper.instance.recentSyncLogs(limit: 5);
    expect(logs.length, 5);
    // নতুন আগে — সর্বশেষ সেশন প্রথমে
    expect(logs.first['note'], 't34');
    final db = await DatabaseHelper.instance.database;
    final total = (await db.rawQuery('SELECT COUNT(*) c FROM sync_log')).first;
    expect(total['c'], 30);
  });

  test('applyServerStudents: add, update, conflict (is_edited), soft-delete',
      () async {
    await openTempDb();
    await seedStudents(['554', '555']);

    // 554 লোকালে সম্পাদিত (is_edited=1) → conflict, মান চাপানো হবে না
    final db = await DatabaseHelper.instance.database;
    await db.update('students', {'is_edited': 1, 'stu_name': 'শিক্ষকের নাম'},
        where: 'dakhila = ?', whereArgs: ['554']);

    final stats = await DatabaseHelper.instance.applyServerStudents([
      {
        // নতুন — এই ফোনে ছিল না
        'dakhila': '900',
        'stu_name': 'সার্ভারে নতুন',
        'class_name': 'ইফতা',
        'updated_at': '2026-09-19 10:00:00',
      },
      {
        // বিদ্যমান, লোকালে অসম্পাদিত → আপডেট
        'dakhila': '555',
        'stu_name': 'সার্ভার আপডেট',
        'updated_at': '2026-09-19 10:05:00',
      },
      {
        // বিদ্যমান + is_edited=1 → দ্বন্দ্ব
        'dakhila': '554',
        'stu_name': 'কেন্দ্রীয় নাম',
        'updated_at': '2026-09-19 10:06:00',
      },
      {
        // সার্ভারে soft-delete → লোকালে ছোঁয়া হয় না
        'dakhila': '555',
        'deleted_at': '2026-09-19 10:07:00',
      },
    ]);
    expect(stats.added, 1);
    expect(stats.updated, 1);
    expect(stats.conflicts, 1);
    expect(stats.deactivated, 1);

    final s554 = await DatabaseHelper.instance.getStudentByDakhila('554');
    // শিক্ষকের সম্পাদনা অক্ষত
    expect(s554!.stuName, 'শিক্ষকের নাম');
    final s900 = await DatabaseHelper.instance.getStudentByDakhila('900');
    expect(s900!.stuName, 'সার্ভারে নতুন');
    // soft-delete: 555 ফোনের তালিকা থেকেও বাদ (ছবি-ফাইল ডিস্কে অক্ষত থাকে)
    final s555 = await DatabaseHelper.instance.getStudentByDakhila('555');
    expect(s555, isNull);
  });

  test('ফলাফল-আপডেট → pull: avg_num_2nd ফোনে বসে, দ্বিতীয় ইমপোর্টও আসে',
      () async {
    // অ্যাডমিন প্যানেলের `import_results.php` সার্ভারে avg_num_2nd + updated_at
    // বদলায়; ফোনের pull → applyServerStudents-এ সেই মান বসা উচিত। শিক্ষক
    // নাম/ঠিকানা এডিট করলেও (is_edited=1) ফলাফল কেন্দ্রীয় ডেটা — তাই
    // ফলাফল-কলাম merge হয় (নাম-ঠিকানা লোকালই থাকে)।
    await openTempDb();
    await seedStudents(['601', '602']);
    final db = await DatabaseHelper.instance.database;
    await db.update('students', {'is_edited': 1, 'stu_name': 'শিক্ষকের নাম'},
        where: 'dakhila = ?', whereArgs: ['602']);

    var stats = await DatabaseHelper.instance.applyServerStudents([
      {
        'dakhila': '601',
        'avg_num_1st': '70',
        'avg_num_2nd': '78.5',
        'updated_at': '2026-11-14 10:00:00',
      },
      {
        'dakhila': '602',
        'stu_name': 'কেন্দ্রীয় নাম', // লোকাল এডিট প্রাধান্য পায়
        'avg_num_2nd': '88',
        'updated_at': '2026-11-14 10:00:00',
      },
    ]);
    expect(stats.updated, 2); // দুটোই সত্যি বদলেছে (ফলাফল merge)
    expect(stats.conflicts, 0);
    final s601 = await DatabaseHelper.instance.getStudentByDakhila('601');
    expect(s601!.avg2nd, '78.5');
    expect(s601.avg1st, '70');
    // is_edited=1 হলেও ফলাফল কেন্দ্র থেকে বসে, নাম অক্ষত
    final s602 = await DatabaseHelper.instance.getStudentByDakhila('602');
    expect(s602!.avg2nd, '88');
    expect(s602.stuName, 'শিক্ষকের নাম');

    // দ্বিতীয়বার ফলাফল বদলালে (নতুন ইমপোর্ট) আবারও বসে — delta-পুলের ভিত্তি
    stats = await DatabaseHelper.instance.applyServerStudents([
      {
        'dakhila': '601',
        'avg_num_2nd': '85',
        'updated_at': '2026-11-14 12:30:00',
      },
    ]);
    expect(stats.updated, 1);
    expect((await DatabaseHelper.instance.getStudentByDakhila('601'))!.avg2nd,
        '85');
  });

  test('applyServerDocuments: local update + cloud_docs registry + stats',
      () async {
    await openTempDb();
    await seedStudents(['554']);
    await insertDoc('554', 'PHOTO', '/tmp/554.jpg');

    final touched = await DatabaseHelper.instance.applyServerDocuments([
      {
        // এই ফোনে আছে → storage_path/captured_by বসে
        'dakhila': '554',
        'doc_type': 'PHOTO',
        'storage_path': 'uploads/2026/554.jpg',
        'captured_by': 'teacher@x.com',
        'is_verified': '1',
      },
      {
        // এই ফোনে নেই → cloud_docs রেজিস্ট্রিতে
        'dakhila': '556',
        'doc_type': 'FORM',
        'storage_path': 'uploads/2026/556_form.jpg',
        'captured_by': 'other@x.com',
        'is_verified': '0',
      },
    ]);
    expect(touched, 2);

    final db = await DatabaseHelper.instance.database;
    final doc = await db.query('documents',
        where: 'dakhila = ? AND doc_type = ?', whereArgs: ['554', 'PHOTO']);
    expect(doc.first['storage_path'], 'uploads/2026/554.jpg');
    expect(doc.first['captured_by'], 'teacher@x.com');

    expect(await DatabaseHelper.instance.cloudDocTypesFor('556'), {'FORM'});
    final stats = await DatabaseHelper.instance.cloudDocStats();
    expect(stats['FORM'], 1);
  });

  test('applyServerStudents: সার্ভারের খালি/NULL মান লোকাল মান মুছে ফেলে না',
      () async {
    await openTempDb();
    await seedStudents(['554']);
    final db = await DatabaseHelper.instance.database;
    // ফোনে অটো-ফিল করা En/Ar নাম (সার্ভারে হয়তো খালি)
    await db.update(
        'students', {'stu_name_en': 'Salim Mahmud', 'stu_name_ar': 'سليم'},
        where: 'dakhila = ?', whereArgs: ['554']);

    await DatabaseHelper.instance.applyServerStudents([
      {
        'dakhila': '554',
        'stu_name': 'সালিম মাহমুদ',
        'stu_name_en': '', // সার্ভারে খালি → মুছবে না
        'stu_name_ar': null, // সার্ভারে NULL → মুছবে না
        'guardian_mobile': '01700000000', // যে মান আছে সেটা বসবে
        'updated_at': '2026-09-24 12:00:00',
      },
    ]);

    final s = await DatabaseHelper.instance.getStudentByDakhila('554');
    expect(s!.stuNameEn, 'Salim Mahmud',
        reason: 'খালি মান দিয়ে অটো-ফিল করা নাম মুছে ফেলা যাবে না');
    expect(s.stuNameAr, 'سليم');
    expect(s.guardianMobile, '01700000000');
    expect(s.stuName, 'সালিম মাহমুদ');
  });

  test('`rejected` (স্থায়ীভাবে অগ্রহণযোগ্য ফাইল) আর পুনঃচেষ্টায় আসে না',
      () async {
    await openTempDb();
    await seedStudents(['554']);
    await insertDoc('554', 'PHOTO', '/tmp/554.pdf');
    expect(await DatabaseHelper.instance.countPendingDocs(), 1);

    // সার্ভার TYPE/SIZE ত্রুটি দিলে sync_service এই কলটি ডাকে
    await DatabaseHelper.instance.markDocRejected('554', DocType.PHOTO);

    expect(await DatabaseHelper.instance.countPendingDocs(), 0,
        reason:
            'rejected কখনো pending-শর্তে পড়া উচিত নয় (অসীম রিট্রাই বন্ধ)');
    expect(await DatabaseHelper.instance.getPendingDocs(limit: 10), isEmpty);
    final counts = await DatabaseHelper.instance.docSyncCounts();
    expect(counts['pending'], 0);
    expect(counts['failed'], 1, reason: 'UI-তে ব্যর্থ হিসেবেই দেখাতে হবে');
    expect(counts['total'], 1);
  });

  test('`failed` (নেট-ঝাঁকুনি) এখনো অপেক্ষমাণ — পরে আবার চেষ্টা হয়', () async {
    await openTempDb();
    await seedStudents(['554']);
    await insertDoc('554', 'BIRTH', '/tmp/554_b.jpg');
    await DatabaseHelper.instance.markDocFailed('554', DocType.BIRTH);
    expect(await DatabaseHelper.instance.countPendingDocs(), 1,
        reason: 'failed কখনো rejected-এর মতো স্থায়ী হওয়া উচিত নয়');
  });

  test('applyServerDocuments: এক ট্রানজেকশন — মাঝপথে ব্যর্থ হলে কিছুই বসে না',
      () async {
    await openTempDb();
    await seedStudents(['554']);
    await expectLater(
      DatabaseHelper.instance.applyServerDocuments([
        {
          // প্রথম রো বৈধ — আগে এটা বসে যেত, তারপর দ্বিতীয় রো ফেল করলে
          // cloud_docs রেজিস্ট্রি অর্ধেক-প্রয়োগ অবস্থায় পড়ে থাকত
          'dakhila': '556',
          'doc_type': 'FORM',
          'storage_path': 'uploads/2026/556.pdf',
        },
        {
          // ভুল টাইপ → ভেতরে কাস্ট-ব্যর্থতা
          'dakhila': {'bad': true},
          'doc_type': 'PHOTO',
          'storage_path': 'uploads/2026/557.jpg',
        },
      ]),
      throwsA(isA<TypeError>()),
    );
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query('cloud_docs');
    expect(rows, isEmpty, reason: 'ট্রানজেকশন রোলব্যাক হয়নি');
  });

  test('docBackoff: ২মি → ১০মি → ১ঘ → ৬ঘ → ২৪ঘ (শেষে আটকে)', () {
    expect(DatabaseHelper.docBackoff(1), const Duration(minutes: 2));
    expect(DatabaseHelper.docBackoff(2), const Duration(minutes: 10));
    expect(DatabaseHelper.docBackoff(3), const Duration(hours: 1));
    expect(DatabaseHelper.docBackoff(4), const Duration(hours: 6));
    expect(DatabaseHelper.docBackoff(5), const Duration(hours: 24));
    expect(DatabaseHelper.docBackoff(99), const Duration(hours: 24));
    expect(DatabaseHelper.docBackoff(0), const Duration(minutes: 2));
  });

  test('markDocFailed: কারণ জমে, চেষ্টা বাড়ে, সীমায় পৌঁছে থেমে যায়', () async {
    await openTempDb();
    await seedStudents(['554']);
    await insertDoc('554', 'BIRTH', '/tmp/554.jpg');

    await DatabaseHelper.instance.markDocFailed('554', DocType.BIRTH,
        code: 'SERVER_500', reason: 'সার্ভার ত্রুটি');
    var row = (await (await DatabaseHelper.instance.database).query('documents',
            where: 'dakhila = ? AND doc_type = ?',
            whereArgs: ['554', 'BIRTH']))
        .first;
    expect(row['sync_state'], 'failed');
    expect(row['sync_error_code'], 'SERVER_500');
    expect(row['sync_attempts'], 1);
    final firstRetry = DateTime.parse(row['next_retry_at'] as String);
    expect(
        firstRetry.isAfter(DateTime.now().add(const Duration(seconds: 60))),
        isTrue,
        reason: 'প্রথম ব্যর্থতায় কমপক্ষে ~২ মিনিট অপেক্ষা');

    // সীমা পর্যন্ত (৮) আরও ব্যর্থ
    for (var i = 2; i <= 8; i++) {
      await DatabaseHelper.instance.markDocFailed('554', DocType.BIRTH);
    }
    row = (await (await DatabaseHelper.instance.database).query('documents',
            where: 'dakhila = ? AND doc_type = ?',
            whereArgs: ['554', 'BIRTH']))
        .first;
    expect(row['sync_attempts'], 8);
    expect(row['next_retry_at'], isNull,
        reason: 'সীমার পরে স্বয়ংক্রিয় চেষ্টা থামে (ব্যবহারকারী চাইলে ছাড়েন)');
    expect(await DatabaseHelper.instance.getPendingDocs(limit: 10), isEmpty);
    expect(await DatabaseHelper.instance.countPendingDocs(), 1,
        reason: 'ব্যাজে এখনো "বাকি" হিসেবেই থাকে');
  });

  test('NO_STUDENT ব্লক: কিউতে আসে না; clearDocBlocks খোলে', () async {
    await openTempDb();
    await seedStudents(['554']);
    await insertDoc('554', 'PHOTO', '/tmp/554.jpg');
    await insertDoc('554', 'BIRTH', '/tmp/554_b.jpg');
    await DatabaseHelper.instance.markDocFailed('554', DocType.PHOTO,
        code: 'NO_STUDENT', reason: 'ছাত্র নেই');

    final pending = await DatabaseHelper.instance.getPendingDocs(limit: 10);
    expect(pending.map((d) => d.type.name), isNot(contains('PHOTO')),
        reason: 'সার্ভারে ছাত্র না-থাকা পর্যন্ত চেষ্টা হয় না');
    expect(pending.map((d) => d.type.name), contains('BIRTH'));

    final n = await DatabaseHelper.instance.clearDocBlocks(onlyCode: 'NO_STUDENT');
    expect(n, 1);
    final after = await DatabaseHelper.instance.getPendingDocs(limit: 10);
    expect(after.map((d) => d.type.name), contains('PHOTO'));
    final row = (await (await DatabaseHelper.instance.database).query('documents',
            where: 'dakhila = ? AND doc_type = ?',
            whereArgs: ['554', 'PHOTO']))
        .first;
    expect(row['sync_state'], 'pending');
    expect(row['sync_error_code'], isNull);
    expect(row['sync_attempts'], 0);
    expect(row['next_retry_at'], isNull);
  });

  test('updateDocFile: নতুন পথ বসে, pending হয়; PHOTO-তে students.image_path', () async {
    await openTempDb();
    await seedStudents(['554']);
    await insertDoc('554', 'PHOTO', '/old/gone.jpg');
    await DatabaseHelper.instance.markDocFailed('554', DocType.PHOTO,
        code: 'FILE_MISSING', reason: 'নেই');

    await DatabaseHelper.instance
        .updateDocFile('554', DocType.PHOTO, '/new/554.png');
    final db = await DatabaseHelper.instance.database;
    final row = (await db.query('documents',
            where: 'dakhila = ? AND doc_type = ?', whereArgs: ['554', 'PHOTO']))
        .first;
    expect(row['file_path'], '/new/554.png');
    expect(row['file_ext'], 'png');
    expect(row['mime_type'], 'image/png');
    expect(row['sync_state'], 'pending');
    expect(row['sync_error_code'], isNull);
    final st = (await db.query('students', where: 'dakhila = ?', whereArgs: ['554']))
        .first;
    expect(st['image_path'], '/new/554.png');
    expect(await DatabaseHelper.instance.getPendingDocs(limit: 10),
        hasLength(1));
  });

  test('মিল-যাচাইয়ের কী: syncedDocKeys/problemDocKeys/getProblemDocs/requeueDoc',
      () async {
    await openTempDb();
    await seedStudents(['554']);
    await insertDoc('554', 'PHOTO', '/tmp/554.jpg');
    await insertDoc('554', 'BIRTH', '/tmp/554_b.jpg');
    await insertDoc('554', 'FORM', '/tmp/554_f.pdf');
    await DatabaseHelper.instance
        .markDocSynced('554', DocType.PHOTO, 'uploads/554/PHOTO.jpg', null);
    await DatabaseHelper.instance.markDocFailed('554', DocType.BIRTH,
        code: 'FILE_MISSING', reason: 'ফাইল নেই');
    await DatabaseHelper.instance.markDocRejected('554', DocType.FORM,
        code: 'TYPE', reason: 'শুধু JPEG/PNG');

    expect(await DatabaseHelper.instance.syncedDocKeys(), contains('554|PHOTO'));
    final problemKeys = await DatabaseHelper.instance.problemDocKeys();
    expect(problemKeys, containsAll(['554|BIRTH', '554|FORM']));

    final problems = await DatabaseHelper.instance.getProblemDocs();
    expect(problems, hasLength(2));
    expect(problems.first['doc_type'], 'BIRTH',
        reason: 'failed আগে, rejected পরে (দেখাতে/ঠিক করতে সহজ)');
    expect(problems.first['code'], 'FILE_MISSING');
    expect(problems.first['reason'], 'ফাইল নেই');

    // সার্ভারে অনুপস্থিত পাওয়া synced ডক আবার কিউতে
    await DatabaseHelper.instance.requeueDoc('554', 'PHOTO');
    final pending = await DatabaseHelper.instance.getPendingDocs(limit: 10);
    expect(pending.map((d) => d.type.name), contains('PHOTO'));
  });
}
