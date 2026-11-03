import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/models/document.dart';
import 'package:jamiatussunnah_apps/services/storage_service.dart';
import 'package:jamiatussunnah_apps/services/sync_api.dart';
import 'package:jamiatussunnah_apps/services/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// **সার্ভার থেকে অ্যাপে ছবি আনা** (server → phone আমদানি) — রিগ্রেশন।
/// * DB: pull-এ আসা sha256/size সংরক্ষণ, আমদানি-তালিকা, documents-এ বসানো,
///   cloud_docs-মুছে ফেলা, total_docs/ছবি-ব্যাজ হালনাগাদ।
/// * HTTP: লাইভ লোকাল সার্ভার থেকে ডাউনলোড, sha256 যাচাই (না-মিললে ফাইল মোছা),
///   404-এর আচরণ।
/// * পূর্ণ পাইপলাইন: `SyncService.importCloudDocs()` → v2-ফোল্ডারে বসা ও রেজিস্ট্রি।
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('DB — ক্লাউড-রেজিস্ট্রি থেকে আমদানি', () {
    late Directory dbDir;

    setUp(() async {
      dbDir = await Directory.systemTemp.createTemp('imp_db');
      await databaseFactory.setDatabasesPath(dbDir.path);
    });

    tearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await dbDir.exists()) await dbDir.delete(recursive: true);
    });

    /// pull-এর মতো একটি সার্ভার-ডক সারি (documents টেবিলের `SELECT *` আকার)।
    Map<String, dynamic> serverDoc(
      String dakhila,
      DocType type, {
      String ext = 'jpg',
      String sha = '',
    }) =>
        {
          'dakhila': dakhila,
          'doc_type': type.name,
          'storage_path': 'docs/$dakhila/${type.name}.$ext',
          'mime_type': ext == 'pdf' ? 'application/pdf' : 'image/jpeg',
          'file_size': 3,
          'file_sha256': sha,
          'captured_by': null,
          'captured_at': null,
          'is_verified': 1,
          'updated_at': '2026-09-20 10:00:00',
        };

    test('pull-এ আসা sha256/size cloud_docs-এ জমা হয়', () async {
      await DatabaseHelper.instance.importJsonIfEmpty(force: true);
      final sha = 'a' * 64;
      await DatabaseHelper.instance
          .applyServerDocuments([serverDoc('281', DocType.BIRTH, sha: sha)]);

      final db = await DatabaseHelper.instance.database;
      final rows = await db
          .query('cloud_docs', where: 'dakhila = ?', whereArgs: ['281']);
      expect(rows.length, 1);
      expect(rows.first['storage_path'], 'docs/281/BIRTH.jpg');
      expect(rows.first['file_sha256'], sha,
          reason:
              'ডাউনলোড-পরে যাচাইয়ের জন্য hash লাগে — না থাকলে যাচাই হতো না');
      expect(rows.first['file_size'], 3);
      expect(await DatabaseHelper.instance.cloudDocTypesFor('281'),
          contains(DocType.BIRTH.name));
    });

    test('আমদানি: documents-এ বসে, cloud_docs সাফ, ব্যাজ ঠিক থাকে', () async {
      await DatabaseHelper.instance.importJsonIfEmpty(force: true);
      await DatabaseHelper.instance
          .applyServerDocuments([serverDoc('281', DocType.PHOTO)]);
      const path = 'D:/fake/v2/tahfij/Forik_1/281/PHOTO/281.jpg';

      expect((await DatabaseHelper.instance.importableCloudDocs()).length, 1);
      await DatabaseHelper.instance.saveImportedDocument(
        dakhila: '281',
        type: DocType.PHOTO,
        filePath: path,
        ext: 'jpg',
        mimeType: 'image/jpeg',
        fileSize: 3,
        storagePath: 'docs/281/PHOTO.jpg',
        serverAt: '2026-09-20 10:00:00',
      );

      final db = await DatabaseHelper.instance.database;
      final docs =
          await db.query('documents', where: 'dakhila = ?', whereArgs: ['281']);
      expect(docs.length, 1);
      expect(docs.first['file_path'], path);
      expect(docs.first['sync_state'], 'synced',
          reason: 'সার্ভারেই আছে — ফিরে আপলোড হওয়া উচিত নয়');
      expect(docs.first['storage_path'], 'docs/281/PHOTO.jpg');
      expect(docs.first['file_size'], 3);

      expect(
          await db
              .query('cloud_docs', where: 'dakhila = ?', whereArgs: ['281']),
          isEmpty);
      expect(await DatabaseHelper.instance.importableCloudDocs(), isEmpty);
      expect(await DatabaseHelper.instance.getPendingDocs(), isEmpty,
          reason: 'আমদানি-করা ছবি আপলোড-কিউতে যাবে না');

      final s = await DatabaseHelper.instance.getStudentByDakhila('281');
      expect(s, isNotNull);
      expect(s!.isCaptured, 1,
          reason: 'সার্ভার থেকে আসা PHOTO-ও "ছবি তোলা" গোনা হবে');
      expect(s.totalDocs, 1);
      expect(s.imagePath, path);
    });

    test('ফোনে আগে থেকেই থাকা ডক আমদানি-তালিকায় ঢোকে না', () async {
      await DatabaseHelper.instance.importJsonIfEmpty(force: true);
      await DatabaseHelper.instance
          .applyServerDocuments([serverDoc('281', DocType.BIRTH)]);
      // লোকালভাবে ছবিটা বসিয়ে দিই (যেন রেজিস্ট্রির প্রশ্নটাই যাচাই হয়)
      await DatabaseHelper.instance.upsertDocument(const StudentDocument(
        dakhila: '281',
        type: DocType.BIRTH,
        filePath: 'D:/fake/local.jpg',
        ext: 'jpg',
      ));

      expect(await DatabaseHelper.instance.importableCloudDocs(), isEmpty,
          reason: 'লোকাল সংস্করণ মুছে ফেলা উচিত না — সার্ভার-সংস্করণ জেতে না');
    });

    test('দাখিলা-ছাঁকা সব ক্লাউড-ডক (UI-ব্যাজ) শুধু সেই ছাত্রের', () async {
      await DatabaseHelper.instance.importJsonIfEmpty(force: true);
      await DatabaseHelper.instance.applyServerDocuments([
        serverDoc('281', DocType.BIRTH),
        serverDoc('282', DocType.PHOTO),
      ]);

      final byStudent = await DatabaseHelper.instance.cloudDocTypesByStudent();
      expect(byStudent['281'], {DocType.BIRTH.name});
      expect(byStudent['282'], {DocType.PHOTO.name});

      final only281 =
          await DatabaseHelper.instance.importableCloudDocs(dakhila: '281');
      expect(only281.length, 1);
      expect(only281.first['dakhila'], '281');
    });

    test('সার্ভারে আর নেই (404) — পুরনো রেজিস্ট্রি deleteCloudDoc মুছে',
        () async {
      await DatabaseHelper.instance.importJsonIfEmpty(force: true);
      await DatabaseHelper.instance
          .applyServerDocuments([serverDoc('281', DocType.FORM, ext: 'pdf')]);
      expect((await DatabaseHelper.instance.importableCloudDocs()).length, 1);
      await DatabaseHelper.instance.deleteCloudDoc('281', DocType.FORM);
      expect(await DatabaseHelper.instance.importableCloudDocs(), isEmpty);
    });
  });

  group('SyncService.importCloudDocs — সম্পূর্ণ আমদানি', () {
    late HttpServer server;
    late String base;
    HttpOverrides? saved;
    late Directory dbDir;
    late Directory storeDir;
    final bytes = List<int>.generate(40 * 1024, (i) => (i % 241) + 1);
    final sha = sha256.convert(bytes).toString();

    setUp(() async {
      saved = HttpOverrides.current;
      HttpOverrides.global = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((req) async {
        final path = req.uri.queryParameters['path'] ?? '';
        if (req.uri.path == '/api/download_file.php' &&
            path == 'docs/281/BIRTH.jpg') {
          req.response.headers.set('x-file-sha256', sha);
          req.response.headers.contentLength = bytes.length;
          req.response.add(bytes);
        } else {
          req.response.statusCode = 404;
          req.response.write('nope');
        }
        await req.response.close();
      });
      dbDir = await Directory.systemTemp.createTemp('imp_pipe_db');
      storeDir = await Directory.systemTemp.createTemp('imp_pipe_store');
      await databaseFactory.setDatabasesPath(dbDir.path);
      StorageService.testBaseDir = storeDir;
      SharedPreferences.setMockInitialValues({
        'sync.serverUrl': base,
        'sync.token': 'tok',
        'sync.email': 'teacher@madrasa.com',
        'sync.role': 'teacher',
        'sync.wifiOnly': false,
      });
    });

    tearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      StorageService.testBaseDir = null;
      await server.close(force: true);
      HttpOverrides.global = saved;
      for (final d in [dbDir, storeDir]) {
        if (await d.exists()) await d.delete(recursive: true);
      }
    });

    test('ছবি v2-ফোল্ডারে বসে, রেজিস্ট্রি হয়, দ্বিতীয়বার ডাউনলোড হয় না',
        () async {
      await DatabaseHelper.instance.replaceAllStudents([
        {
          'dakhila': '281',
          'stu_name': 'রহিম',
          'class_name': 'তাহফীজ',
          'forik_no': '1',
          'father_name': 'আব্দুল করিম',
          'dakhila_year': '2026',
        }
      ]);
      // pull-এর মতো সার্ভার-ডক এসে বসল (ক্লাউড-রেজিস্ট্রি)।
      await DatabaseHelper.instance.applyServerDocuments([
        {
          'dakhila': '281',
          'doc_type': 'BIRTH',
          'storage_path': 'docs/281/BIRTH.jpg',
          'mime_type': 'image/jpeg',
          'file_size': bytes.length,
          'file_sha256': sha,
          'captured_by': null,
          'captured_at': null,
          'is_verified': 1,
          'updated_at': '2026-09-20 10:00:00',
        }
      ]);

      final prefs = await SharedPreferences.getInstance();
      final svc = SyncService(prefs: prefs);
      await svc.init();
      expect(svc.cloudDocTotal, 1, reason: 'UI বাজ দেখানোর হিসাব');

      final report = await svc.importCloudDocs(force: true);
      expect(report.imported, 1);
      expect(report.failed, 0);

      // ছবি অ্যাপের স্বাভাবিক v2-লেআউটে বসেছে (গ্যালারি/এক্সপোর্টে একই পথ)
      final expected = await StorageService.peekDocumentPath(
          'তাহফীজ', '1', '281', DocType.BIRTH, 'jpg');
      final file = File(expected);
      expect(await file.exists(), isTrue);
      expect(await file.readAsBytes(), bytes);

      final docs = await DatabaseHelper.instance.getStudentDocuments('281');
      expect(docs.length, 1);
      expect(docs.first.type, DocType.BIRTH);
      expect(docs.first.filePath, expected);

      // রেজিস্ট্রি সাফ, বাজ ঠিক, আপলোড-কিউ খালি
      expect(await DatabaseHelper.instance.cloudDocTypesFor('281'), isEmpty);
      expect(svc.cloudDocTotal, 0);
      expect(await DatabaseHelper.instance.getPendingDocs(), isEmpty);
      expect(
          (await DatabaseHelper.instance.getStudentByDakhila('281'))!.totalDocs,
          1);

      // দ্বিতীয়বার চাপ দিলে আর নামবে না
      final again = await svc.importCloudDocs(force: true);
      expect(again.imported, 0);
      expect(again.isEmpty, isTrue);
    });
  });

  group('SyncApi.downloadDocument — লাইভ লোকাল সার্ভার', () {
    late HttpServer server;
    late String base;
    HttpOverrides? saved;
    final bytes = List<int>.generate(48 * 1024, (i) => (i % 251) + 1);
    final sha = sha256.convert(bytes).toString();

    setUp(() async {
      // flutter_test সব HttpClient-কে 400 দেয় — লাইভ সার্ভারের জন্য আসল ক্লায়েন্ট
      // ফিরিয়ে আনি (app_update_test-এর হ্যারনেস)।
      saved = HttpOverrides.current;
      HttpOverrides.global = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((req) async {
        final path = req.uri.queryParameters['path'] ?? '';
        if (req.uri.path != '/api/download_file.php' || path.isEmpty) {
          req.response.statusCode = 404;
          req.response.write('not found');
        } else if (path == 'docs/281/BIRTH.jpg') {
          req.response.headers.set('x-file-sha256', sha);
          req.response.headers.contentLength = bytes.length;
          req.response.add(bytes);
        } else {
          req.response.statusCode = 404;
          req.response.write('not registered');
        }
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      HttpOverrides.global = saved;
    });

    test('ছবি ডাউনলোড হয় — sha256 যাচাই ও প্রগ্রেস ঠিক', () async {
      final tmp = await Directory.systemTemp.createTemp('imp_dl_');
      final dest = '${tmp.path}/281.jpg';
      final progress = <(int, int)>[];
      final api = SyncApi(baseUrl: base, token: 'tok');

      final file = await api.downloadDocument(
        storagePath: 'docs/281/BIRTH.jpg',
        savePath: dest,
        sha256: sha,
        onProgress: (r, t) => progress.add((r, t)),
      );

      expect(await file.readAsBytes(), bytes);
      expect(progress, isNotEmpty);
      expect(progress.last.$1, bytes.length);
      expect(progress.last.$2, bytes.length);
      await tmp.delete(recursive: true);
    });

    test('sha256 না-মিললে SHA_MISMATCH ও আধা-ফাইল মোছা', () async {
      final tmp = await Directory.systemTemp.createTemp('imp_dl_bad_');
      final dest = '${tmp.path}/bad.jpg';
      final api = SyncApi(baseUrl: base, token: 'tok');

      await expectLater(
        api.downloadDocument(
            storagePath: 'docs/281/BIRTH.jpg',
            savePath: dest,
            sha256: 'b' * 64),
        throwsA(isA<SyncApiException>()
            .having((e) => e.code, 'code', 'SHA_MISMATCH')),
      );
      expect(await File(dest).exists(), isFalse,
          reason: 'যাচাই-ব্যর্থ ফাইল রেখে দিলে পরে "সফল" ভাবে বসে যেত');
      await tmp.delete(recursive: true);
    });

    test('সার্ভারে নেই (404) — পরিষ্কার ত্রুটি, ফাইল থাকে না', () async {
      final tmp = await Directory.systemTemp.createTemp('imp_dl_404_');
      final dest = '${tmp.path}/none.jpg';
      final api = SyncApi(baseUrl: base, token: 'tok');

      await expectLater(
        api.downloadDocument(storagePath: 'docs/999/PHOTO.jpg', savePath: dest),
        throwsA(isA<SyncApiException>().having((e) => e.status, 'status', 404)),
      );
      expect(await File(dest).exists(), isFalse);
      await tmp.delete(recursive: true);
    });
  });
}
