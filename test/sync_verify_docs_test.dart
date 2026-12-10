import 'dart:convert';
import 'dart:io';

import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/services/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// **সিঙ্ক-শেষের ডক-মিলন** (`verify_docs.php`) — পুরো পথের গেট।
///
/// মক-সার্ভার আসল `verify_docs.php`-এর শেপ দেয়: `present`/`missing`।
///  * ফোনে `synced` অথচ সার্ভারে নেই ⇒ আবার আপলোড (একই সিঙ্কেই)
///  * ফোনে `failed` অথচ সার্ভারে আছে ⇒ synced (আপলোড নয়)
///  * পুরোনো সার্ভার (404) ⇒ নীরবে বাদ, কিছু নষ্ট হয় না
///  * দিনে একবার ⇒ ২৪ ঘণ্টার ভেতর দ্বিতীয় সিঙ্কে আর কল হয় না
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late HttpServer server;
  late String base;
  late Directory dbDir;
  late Directory filesDir;
  HttpOverrides? savedOverrides;

  var presentKeys = <String>{}; // verify-এ "আছে" বলার কী
  var verifyCalls = 0;
  var verifyOldServer = false; // 404 HTML (পুরোনো সার্ভার)
  var pushedDakhilas = <String>[];
  var serverDocs = <Map<String, dynamic>>[];

  Future<void> startServer() async {
    presentKeys = {};
    verifyCalls = 0;
    verifyOldServer = false;
    pushedDakhilas = [];
    serverDocs = [];
    savedOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((req) async {
      final path = req.uri.path;
      if (path == '/api/ping.php') {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'ok': true,
          'db': true,
          'students': 2,
          'time': '2026-11-10 10:00:00',
        }));
      } else if (path == '/api/pull.php') {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'ok': true,
          'now': '2026-11-10 10:00:01',
          'students': [],
          'documents': serverDocs,
          'teachers': [],
          'teacher_docs': [],
        }));
      } else if (path == '/api/push_doc.php') {
        final bytes = await req.fold<List<int>>([], (a, b) => a..addAll(b));
        final text = latin1.decode(bytes, allowInvalid: true);
        final m = RegExp(r'name="dakhila"\r\n\r\n([0-9A-Za-z]+)').firstMatch(text);
        if (m != null) pushedDakhilas.add(m.group(1)!);
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'ok': true,
          'skipped': false,
          'storage_path': 'docs/${m?.group(1) ?? 'x'}/PHOTO.jpg',
        }));
      } else if (path == '/api/verify_docs.php') {
        verifyCalls++;
        final raw = await utf8.decoder.bind(req).join();
        if (verifyOldServer) {
          req.response.statusCode = 404;
          req.response.headers.contentType = ContentType.html;
          req.response.write('<html>Not Found</html>');
        } else {
          final items = (jsonDecode(raw)['items'] as List? ?? const []);
          final present = <Map<String, String>>[];
          final missing = <Map<String, String>>[];
          for (final it in items) {
            final d = '${(it as Map)['dakhila']}';
            final t = '${it['doc_type']}'.toUpperCase();
            final row = {'dakhila': d, 'doc_type': t};
            (presentKeys.contains('$d|$t') ? present : missing).add(row);
          }
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'ok': true,
            'present': present,
            'missing': missing,
          }));
        }
      } else {
        await req.drain<void>();
        req.response.statusCode = 404;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'ok': false, 'error': 'NOT_FOUND'}));
      }
      await req.response.close();
    });
  }

  Future<void> seedPhone() async {
    dbDir = await Directory.systemTemp.createTemp('verify_sync_db');
    filesDir = await Directory.systemTemp.createTemp('verify_sync_files');
    await databaseFactory.setDatabasesPath(dbDir.path);
    await DatabaseHelper.instance.replaceAllStudents([
      {
        'dakhila': '554',
        'stu_name': 'টেস্ট ৫৫৪',
        'class_name': 'হিফজ',
        'forik_no': '1',
        'dakhila_year': '2026',
      },
      {
        'dakhila': '556',
        'stu_name': 'টেস্ট ৫৫৬',
        'class_name': 'হিফজ',
        'forik_no': '2',
        'dakhila_year': '2026',
      },
    ]);
    final db = await DatabaseHelper.instance.database;
    // দুটিই ফোনে আছে; ৫৫৪ = synced, ৫৫৬ = failed (ব্যাকঅফে পড়ে আছে)
    for (final (d, type, state) in [
      ('554', 'PHOTO', 'synced'),
      ('556', 'BIRTH', 'failed'),
    ]) {
      final path = '${filesDir.path}/$d.jpg';
      await File(path).writeAsBytes(List<int>.generate(64, (i) => i + 1));
      await db.insert('documents', {
        'dakhila': d,
        'doc_type': type,
        'file_path': path,
        'file_ext': 'jpg',
        'mime_type': 'image/jpeg',
        'file_size': 64,
        'status': 1,
        'sync_state': state,
        'storage_path': 'docs/old/$d.jpg',
        'updated_at': '2026-11-09T10:00:00',
        'sync_attempts': state == 'failed' ? 1 : 0,
        'next_retry_at': state == 'failed' ? '2099-01-01T00:00:00' : null,
        'sync_error_code': state == 'failed' ? 'FILE_MISSING' : null,
        'sync_error': state == 'failed' ? 'পুরনো কারণ' : null,
      });
    }
  }

  Future<SyncService> service({String? verifyAt}) async {
    SharedPreferences.setMockInitialValues({
      'sync.serverUrl': base,
      'sync.token': 'tok',
      'sync.email': 'admin@madrasa.com',
      'sync.role': 'admin',
      'sync.wifiOnly': false,
      'sync.autoSync': false,
      // সার্ভার আগে থেকেই চেনা ⇒ পূর্ণ pull/অডিট নয়, delta-পথেই চলা
      'sync.docsServerUrl': base,
      'sync.lastSyncAt': '2026-11-10 09:00:00',
      if (verifyAt != null) 'sync.verifyAt': verifyAt,
    });
    return SyncService(prefs: await SharedPreferences.getInstance());
  }

  Map<String, String> docStates = {};

  Future<void> loadStates() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query('documents',
        columns: ['dakhila', 'doc_type', 'sync_state', 'storage_path']);
    docStates = {
      for (final r in rows) '${r['dakhila']}|${r['doc_type']}': '${r['sync_state']}',
    };
  }

  setUp(() async {
    await startServer();
    await seedPhone();
  });

  tearDown(() async {
    await DatabaseHelper.instance.resetForTest();
    await server.close(force: true);
    HttpOverrides.global = savedOverrides;
    for (final d in [dbDir, filesDir]) {
      if (await d.exists()) await d.delete(recursive: true);
    }
  });

  test('ফোনে synced কিন্তু সার্ভারে নেই → একই সিঙ্কে আবার আপলোড', () async {
    // সার্ভারে ৫৫৬|BIRTH আছে; ৫৫৪|PHOTO নেই
    presentKeys = {'556|BIRTH'};
    final svc = await service();
    final report = await svc.syncNow(force: true);

    expect(verifyCalls, 1, reason: 'মিল-যাচাই একবার চলেছে');
    expect(pushedDakhilas, ['554'],
        reason: 'ফোনে synced হলেও সার্ভারে না-থাকা ছবিটিই আবার গেল');
    expect(report.uploaded, 1);
    expect(report.note, contains('মিল-যাচাই'));
    expect(report.note, contains('সার্ভারে নেই'));

    await loadStates();
    expect(docStates['554|PHOTO'], 'synced');
    // verifyAt সংরক্ষিত — ২৪ ঘণ্টা আর চলবে না
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('sync.verifyAt'), isNotNull);
  });

  test('ফোনে failed কিন্তু সার্ভারে আছে → আপলোড ছাড়াই synced, তথ্য অটুট',
      () async {
    // ৫৫৪ সার্ভারে আছে (তাই requeue হবে না); ৫৫৬ও আছে অথচ ফোনে failed
    presentKeys = {'554|PHOTO', '556|BIRTH'};
    final svc = await service();
    final report = await svc.syncNow(force: true);

    expect(pushedDakhilas, isEmpty,
        reason: 'সার্ভারে আছে — আবার পাঠানোর দরকার নেই');
    expect(report.note, contains('সার্ভারে ছিল'));
    await loadStates();
    expect(docStates['556|BIRTH'], 'synced');
    final db = await DatabaseHelper.instance.database;
    final row = (await db.query('documents',
            where: "dakhila = '556' AND doc_type = 'BIRTH'"))
        .single;
    expect(row['sync_error_code'], isNull);
    expect(row['storage_path'], 'docs/old/556.jpg',
        reason: 'মিল-যাচাইয়ে আসল storage_path মোছা যায় না');
  });

  test('পুরোনো সার্ভারে verify_docs.php নেই (404) → সিঙ্ক ভাঙে না', () async {
    verifyOldServer = true;
    final svc = await service();
    final report = await svc.syncNow(force: true);

    expect(verifyCalls, 1);
    expect(report.uploaded, 0, reason: 'ছবি synced ছিল — কিছু যায়নি');
    await loadStates();
    expect(docStates['554|PHOTO'], 'synced');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('sync.verifyAt'), isNotNull,
        reason: 'অনুপস্থিত endpoint প্রতিবার খোঁজা হবে না');
  });

  test('২৪ ঘণ্টার ভেতর দ্বিতীয় সিঙ্কে মিল-যাচাই হয় না', () async {
    final svc = await service(verifyAt: DateTime.now().toIso8601String());
    await svc.syncNow(force: true);
    expect(verifyCalls, 0);
  });
}
