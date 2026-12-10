import 'dart:convert';
import 'dart:io';

import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/services/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// **নতুন/খালি সার্ভারে সিঙ্ক** — বাস্তব ঘটনার গেট।
///
/// ঘটনা: ফোনের হিসাবে ৪৬৪০ ছবি "পাঠানো হয়েছে", কিন্তু লাইভ সার্ভারে
/// `students=0` — কারণ `sync_state='synced'` কোন সার্ভারের তা মনে রাখে না।
/// এখন: (ক) সার্ভার বদলালে পূর্ণ pull করে "সার্ভারে নেই" এমন ছবি আবার
/// অপেক্ষমাণ হয়, (খ) সার্ভারে তালিকা না থাকলে ৪৬৪০ বার 404 না করে একবারেই
/// স্পষ্ট বার্তা দেয়, (গ) তালিকা-পুশের পরে একই সিঙ্কে ছবিও ওঠে।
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

  // মক-সার্ভারের অবস্থা — প্রতি টেস্টে রিসেট
  var serverStudents = 0;
  var serverDocs = <Map<String, dynamic>>[];
  var pushedStudents = <String>[];
  var pushedDocs = <String>[];
  var pullSince = <String?>[];

  Future<void> startServer() async {
    serverStudents = 0;
    serverDocs = [];
    pushedStudents = [];
    pushedDocs = [];
    pullSince = [];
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
          'students': serverStudents,
          'time': '2026-11-10 10:00:00',
        }));
      } else if (path == '/api/pull.php') {
        pullSince.add(req.uri.queryParameters['since']);
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'ok': true,
          'now': '2026-11-10 10:00:01',
          'students': [],
          'documents': serverDocs,
          'teachers': [],
          'teacher_docs': [],
        }));
      } else if (path == '/api/push_students.php') {
        final raw = await utf8.decoder.bind(req).join();
        final body = jsonDecode(raw) as Map<String, dynamic>;
        final rows = (body['students'] as List? ?? const []);
        for (final r in rows) {
          pushedStudents.add('${(r as Map)['dakhila']}');
        }
        serverStudents += rows.length;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'ok': true,
          'upserted': rows.length,
          'skipped': 0,
          'failed': [],
          'deactivated': 0,
        }));
      } else if (path == '/api/push_doc.php') {
        await req.drain<void>();
        // মাল্টিপার্ট বডি থেকে দাখিলা/টাইপ আলাদা পড়া হয় না — গোনাই যথেষ্ট;
        // কোন দুটি গেল তা ফোন-পক্ষের তালিকা থেকেই মেলানো হয়।
        pushedDocs.add('call');
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'ok': true,
          'skipped': false,
          'storage_path': 'docs/x/PHOTO.jpg',
        }));
      } else {
        await req.drain<void>();
        req.response.statusCode = 404;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'ok': false, 'error': 'NOT_FOUND'}));
      }
      await req.response.close();
    });
  }

  Future<void> seedPhone({required bool withFiles}) async {
    dbDir = await Directory.systemTemp.createTemp('fresh_sync_db');
    filesDir = await Directory.systemTemp.createTemp('fresh_sync_files');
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
        'dakhila': '555',
        'stu_name': 'টেস্ট ৫৫৫',
        'class_name': 'হিফজ',
        'forik_no': '2',
        'dakhila_year': '2026',
      },
    ]);
    final db = await DatabaseHelper.instance.database;
    for (final d in ['554', '555']) {
      final path = '${filesDir.path}/$d.jpg';
      if (withFiles) {
        await File(path).writeAsBytes(List<int>.generate(64, (i) => i + 1));
      }
      await db.insert('documents', {
        'dakhila': d,
        'doc_type': 'PHOTO',
        'file_path': path,
        'file_ext': 'jpg',
        'mime_type': 'image/jpeg',
        'file_size': 64,
        'status': 1,
        'sync_state': 'synced',
        'storage_path': 'uploads/old/$d.jpg',
        'updated_at': '2026-11-09T10:00:00',
      });
    }
  }

  Future<SyncService> service() async {
    SharedPreferences.setMockInitialValues({
      'sync.serverUrl': base,
      'sync.token': 'tok',
      'sync.email': 'admin@madrasa.com',
      'sync.role': 'admin',
      'sync.wifiOnly': false,
      'sync.autoSync': false,
    });
    return SyncService(prefs: await SharedPreferences.getInstance());
  }

  Future<List<Map<String, Object?>>> docRows() async {
    final db = await DatabaseHelper.instance.database;
    return db.query('documents', columns: ['dakhila', 'sync_state']);
  }

  setUp(() async {
    await startServer();
    await seedPhone(withFiles: true);
  });

  tearDown(() async {
    await DatabaseHelper.instance.resetForTest();
    await server.close(force: true);
    HttpOverrides.global = savedOverrides;
    for (final d in [dbDir, filesDir]) {
      if (await d.exists()) await d.delete(recursive: true);
    }
  });

  test('খালি সার্ভার + তালিকা-পুশ: তালিকা ও পুরনো ছবি একই সিঙ্কে ওঠে',
      () async {
    final svc = await service();
    final report = await svc.syncNow(uploadStudents: true, force: true);

    expect(pushedStudents, containsAll(['554', '555']),
        reason: 'admin-এর তালিকা-পুশ সত্যিই গেছে');
    expect(pushedDocs.length, 2,
        reason: 'নতুন সার্ভারে "synced" ছবিও আবার যায়');
    expect(report.note, contains('তালিকা'));
    expect(report.note, contains('পুরনো ছবি'));
    final rows = await docRows();
    expect(rows.map((r) => r['sync_state']).toSet(), {'synced'});
    // পূর্ণ pull দিয়ে অডিট হয়েছে (since যায়নি)
    expect(pullSince.single, isNull);
  });

  test('ছবিগুলো ইতিমধ্যে ওই সার্ভারে থাকলে আবার পাঠানো হয় না', () async {
    serverStudents = 2;
    serverDocs = [
      {
        'dakhila': '554',
        'doc_type': 'PHOTO',
        'storage_path': 'docs/554/PHOTO.jpg',
        'updated_at': '2026-11-10 09:00:00',
      },
      {
        'dakhila': '555',
        'doc_type': 'PHOTO',
        'storage_path': 'docs/555/PHOTO.jpg',
        'updated_at': '2026-11-10 09:00:00',
      },
    ];
    final svc = await service();
    final report = await svc.syncNow(force: true);

    expect(pushedDocs, isEmpty,
        reason: 'সার্ভারে-থাকা ছবি আবার পাঠানো = ব্যান্ডউইথ নষ্ট');
    final rows = await docRows();
    expect(rows.map((r) => r['sync_state']).toSet(), {'synced'});
    expect(report.note ?? '', isNot(contains('ছাত্র-তালিকা নেই')));
  });

  test('তালিকা ছাড়া সিঙ্ক: চুপচাপ ব্যর্থ না — স্পষ্ট বার্তা, তারপর পুশে যায়',
      () async {
    final svc = await service();
    final silent = await svc.syncNow(force: true);

    expect(pushedDocs, isEmpty,
        reason: 'তালিকা না থাকলে ৪৬৪০ বার NO_STUDENT চেষ্টা করা যাবে না');
    expect(silent.note, contains('ছাত্র-তালিকা নেই'));
    var rows = await docRows();
    expect(rows.map((r) => r['sync_state']).toSet(), {'pending'},
        reason: 'নতুন সার্ভারে নেই — অপেক্ষমাণ, হারায়নি');

    // এরপর admin তালিকা পাঠালে ছবিও ওঠে
    final fixed = await svc.syncNow(uploadStudents: true, force: true);
    expect(pushedDocs.length, 2);
    expect(fixed.note, contains('তালিকা'));
    rows = await docRows();
    expect(rows.map((r) => r['sync_state']).toSet(), {'synced'});
  });
}
