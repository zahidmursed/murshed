import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/models/teacher.dart';
import 'package:jamiatussunnah_apps/models/teacher_document.dart';
import 'package:jamiatussunnah_apps/providers/teacher_provider.dart';
import 'package:jamiatussunnah_apps/services/storage_service.dart';
import 'package:jamiatussunnah_apps/services/sync_api.dart';
import 'package:jamiatussunnah_apps/services/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// **টিচার-টেবিলে ক্যামেরা** (শিক্ষকের ছবি) — DB v16 মাইগ্রেশন, ছবি-স্টেট
/// মেশিন, upsert-এ ছবি-সুরক্ষা এবং সার্ভার-ডেল্টা কনফ্লিক্ট-নীতি।
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('DB — শিক্ষকের ছবি (v16)', () {
    late Directory dbDir;
    late Directory filesDir;

    setUp(() async {
      dbDir = await Directory.systemTemp.createTemp('tphoto_db');
      filesDir = await Directory.systemTemp.createTemp('tphoto_files');
      await databaseFactory.setDatabasesPath(dbDir.path);
      StorageService.testBaseDir = filesDir;
    });

    tearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      StorageService.testBaseDir = null;
      if (await dbDir.exists()) await dbDir.delete(recursive: true);
      if (await filesDir.exists()) await filesDir.delete(recursive: true);
    });

    Future<void> seed(String cls, String forik,
        {String name = 'শিক্ষক'}) async {
      await DatabaseHelper.instance.upsertTeacher(TeacherInfo(
        className: cls,
        forik: forik,
        nameBn: name,
        nameEn: '',
        mobile: '01700000000',
      ));
    }

    Future<Map<String, dynamic>> rowOf(String cls, String forik) async {
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query('teachers',
          where: 'class_name = ? AND forik = ?', whereArgs: [cls, forik]);
      return rows.single;
    }

    test('ছবি বসানো → pending, হ্যাস ও পথ সংরক্ষিত', () async {
      await seed('ক্লাস-৫', '1');
      final p = await StorageService.teacherPhotoPath('ক্লাস-৫', '1');
      await DatabaseHelper.instance.setTeacherPhoto(
        className: 'ক্লাস-৫',
        forik: '1',
        photoPath: p,
        sha256: 'b' * 64,
      );
      final r = await rowOf('ক্লাস-৫', '1');
      expect(r['photo_path'], p);
      expect(r['photo_sha256'], 'b' * 64);
      expect(r['photo_sync_state'], 'pending');

      final pending = await DatabaseHelper.instance.pendingTeacherPhotos();
      expect(pending.length, 1);
      expect(pending.single.className, 'ক্লাস-৫');
    });

    test('আপলোড-পরে synced; cloud-তে গেলে cloud-তে থাকে', () async {
      await seed('ক্লাস-৫', '2');
      await DatabaseHelper.instance.setTeacherPhoto(
          className: 'ক্লাস-৫', forik: '2', photoPath: '/tmp/a.jpg');
      await DatabaseHelper.instance.markTeacherPhotoSynced(
        className: 'ক্লাস-৫',
        forik: '2',
        serverPath: 'teachers/x/2/photo.jpg',
        sha256: 'c' * 64,
      );
      expect((await rowOf('ক্লাস-৫', '2'))['photo_sync_state'], 'synced');
      expect((await DatabaseHelper.instance.pendingTeacherPhotos()).length, 0);

      await DatabaseHelper.instance.markTeacherPhotoCloud(
        className: 'ক্লাস-৫',
        forik: '2',
        serverPath: 'teachers/x/2/photo.jpg',
        sha256: 'd' * 64,
        serverAt: '2026-09-26 10:00:00',
      );
      final r = await rowOf('ক্লাস-৫', '2');
      expect(r['photo_sync_state'], 'cloud');
      expect(r['photo_server_at'], '2026-09-26 10:00:00');
      expect((await DatabaseHelper.instance.cloudTeacherPhotos()).length, 1);
    });

    test('নাম/মোবাইল বদলালেও ছবি মুছে যায় না (upsert-সুরক্ষা)', () async {
      await seed('ক্লাস-৫', '3', name: 'পুরনো নাম');
      await DatabaseHelper.instance.setTeacherPhoto(
          className: 'ক্লাস-৫', forik: '3', photoPath: '/tmp/keep.jpg');
      await DatabaseHelper.instance.upsertTeacher(const TeacherInfo(
        className: 'ক্লাস-৫',
        forik: '3',
        nameBn: 'নতুন নাম',
        nameEn: 'New',
        mobile: '01800000000',
      ));
      final r = await rowOf('ক্লাস-৫', '3');
      expect(r['name_bn'], 'নতুন নাম');
      expect(r['mobile'], '01800000000');
      expect(r['photo_path'], '/tmp/keep.jpg', reason: 'ছবির পথ টিকে থাকা উচিত');
    });

    test('ছবি মুছলে সার্ভারে থাকলে cloud, না থাকলে local', () async {
      await seed('ক্লাস-৫', '4');
      await DatabaseHelper.instance.setTeacherPhoto(
          className: 'ক্লাস-৫', forik: '4', photoPath: '/tmp/x.jpg');
      await DatabaseHelper.instance.clearTeacherPhoto('ক্লাস-৫', '4');
      expect((await rowOf('ক্লাস-৫', '4'))['photo_sync_state'], 'local');

      await DatabaseHelper.instance.markTeacherPhotoCloud(
        className: 'ক্লাস-৫',
        forik: '4',
        serverPath: 'teachers/y/4/photo.jpg',
      );
      await DatabaseHelper.instance.setTeacherPhoto(
          className: 'ক্লাস-৫', forik: '4', photoPath: '/tmp/z.jpg');
      await DatabaseHelper.instance.clearTeacherPhoto('ক্লাস-৫', '4');
      final r = await rowOf('ক্লাস-৫', '4');
      expect(r['photo_path'], isNull);
      expect(r['photo_sync_state'], 'cloud');
    });

    test('সার্ভার-ডেল্টা: নতুন শিক্ষক জুড়ে যায়, pending-কে ছোঁয় না', () async {
      await seed('ক্লাস-৫', '5');
      await DatabaseHelper.instance.setTeacherPhoto(
          className: 'ক্লাস-৫', forik: '5', photoPath: '/tmp/pending.jpg');

      final n = await DatabaseHelper.instance.applyServerTeachers([
        // ফোনে নেই এমন শিক্ষক
        {
          'class_name': 'ক্লাস-৬',
          'forik': '',
          'name_bn': 'নতুন শিক্ষক',
          'mobile': '01900000000',
          'photo_path': 'teachers/z/all/photo.jpg',
          'file_sha256': 'e' * 64,
          'updated_at': '2026-09-26 09:00:00',
        },
        // ফোনে pending — সার্ভারের ছবি লেখা উচিত নয়
        {
          'class_name': 'ক্লাস-৫',
          'forik': '5',
          'photo_path': 'teachers/y/5/photo.jpg',
          'file_sha256': 'f' * 64,
          'updated_at': '2026-09-26 09:00:00',
        },
      ]);
      expect(n, 1);

      final newRow = await rowOf('ক্লাস-৬', '');
      expect(newRow['name_bn'], 'নতুন শিক্ষক');
      expect(newRow['photo_sync_state'], 'cloud');
      expect(newRow['photo_server_path'], 'teachers/z/all/photo.jpg');

      final pendingRow = await rowOf('ক্লাস-৫', '5');
      expect(pendingRow['photo_sync_state'], 'pending');
      expect(pendingRow['photo_path'], '/tmp/pending.jpg');
    });

    test('সার্ভার-ডেল্টা: হ্যাশ মিললে synced, না মিললে cloud', () async {
      await seed('ক্লাস-৭', '1');
      await DatabaseHelper.instance.setTeacherPhotoFromServer(
        className: 'ক্লাস-৭',
        forik: '1',
        photoPath: '/tmp/same.jpg',
        sha256: 'a' * 64,
        serverPath: 'teachers/q/1/photo.jpg',
      );
      await DatabaseHelper.instance.applyServerTeachers([
        {
          'class_name': 'ক্লাস-৭',
          'forik': '1',
          'photo_path': 'teachers/q/1/photo.jpg',
          'file_sha256': 'A' * 64, // বড় হাতে একই হ্যাস
          'updated_at': '2026-09-26 10:00:00',
        },
      ]);
      expect((await rowOf('ক্লাস-৭', '1'))['photo_sync_state'], 'synced');

      await DatabaseHelper.instance.applyServerTeachers([
        {
          'class_name': 'ক্লাস-৭',
          'forik': '1',
          'photo_path': 'teachers/q/1/photo.jpg',
          'file_sha256': '9' * 64, // অন্য ছবি
          'updated_at': '2026-09-26 11:00:00',
        },
      ]);
      expect((await rowOf('ক্লাস-৭', '1'))['photo_sync_state'], 'cloud');
    });

    test('স্টোরেজ: ছবি-পথ কী-ভিত্তিক, কপি ও ডিলিট কাজ করে', () async {
      final src = File('${filesDir.path}/src.jpg');
      await src.writeAsBytes([1, 2, 3, 4]);
      final copy = await StorageService.copyToTeacherFolder(
        className: 'ক্লাস-৮',
        forik: '1',
        oldPath: src.path,
      );
      expect(copy, isNotNull);
      expect(copy!.endsWith('ক্লাস-৮_1.jpg'), isTrue,
          reason: 'ফাইলের নাম (class, forik)-কী-ভিত্তিক');
      expect(await File(copy).readAsBytes(), [1, 2, 3, 4]);
      // নাম বদলালেও পথ একই থাকে
      final again = await StorageService.teacherPhotoPath('ক্লাস-৮', '1');
      expect(again, copy);

      await StorageService.deleteTeacherPhotoFile(copy);
      expect(await File(copy).exists(), isFalse);
    });

    test('প্রোভাইডার: setPhoto হ্যাস হিসাব করে, clearPhoto ফাইল মোছে', () async {
      final prov = TeacherProvider();
      await prov.ensureLoaded();
      await prov.upsert(const TeacherInfo(
        className: 'ক্লাস-৯',
        forik: '1',
        nameBn: 'প্রভাইডার শিক্ষক',
        nameEn: '',
        mobile: '',
      ));
      final src = File('${filesDir.path}/p.jpg');
      await src.writeAsBytes(List<int>.generate(64, (i) => i % 251));

      final ok = await prov.setPhoto(
        const TeacherInfo(
            className: 'ক্লাস-৯', forik: '1', nameBn: 'x', nameEn: '', mobile: ''),
        src.path,
      );
      expect(ok, isTrue);
      final t = prov.teachers.firstWhere((e) => e.className == 'ক্লাস-৯');
      expect(t.hasLocalPhoto, isTrue);
      expect(t.isPhotoPending, isTrue);
      final expectSha =
          (await sha256.bind(File(t.photoPath!).openRead()).first).toString();
      expect(t.photoSha256, expectSha);
      expect(await File(t.photoPath!).exists(), isTrue);

      await prov.clearPhoto(t);
      final t2 = prov.teachers.firstWhere((e) => e.className == 'ক্লাস-৯');
      expect(t2.hasLocalPhoto, isFalse);
      expect(t2.photoSyncState, 'local');
    });
  });

  group('মডেল — toMap ছবি-কলাম লেখে না (seed ছবি মুছবে না)', () {
    test('toMap-এ কেবল নাম/মোবাইল', () {
      final m = TeacherInfo(
        className: 'ক',
        forik: '',
        nameBn: 'ন',
        nameEn: '',
        mobile: '01700000000',
        photoPath: '/p.jpg',
        photoServerPath: 'teachers/a/photo.jpg',
        photoSha256: 'a' * 64,
        photoSyncState: 'synced',
      ).toMap();
      expect(m.keys, isNot(contains('photo_path')));
      expect(m.keys, isNot(contains('photo_sync_state')));
      expect(m['class_name'], 'ক');
    });

    test('copyWith ছবি-ক্ষেত্র অক্ষত রাখে', () {
      const t = TeacherInfo(
        className: 'ক',
        forik: '1',
        nameBn: 'পুরনো',
        nameEn: '',
        mobile: '',
        photoPath: '/p.jpg',
        photoSyncState: 'pending',
      );
      final t2 = t.copyWith(nameBn: 'নতুন');
      expect(t2.nameBn, 'নতুন');
      expect(t2.photoPath, '/p.jpg');
      expect(t2.photoSyncState, 'pending');
    });
  });

  group('HTTP — push_teacher.php / fetch_teacher.php (মক-সার্ভার)', () {
    late HttpServer server;
    late String base;
    HttpOverrides? saved;
    late Directory dbDir;
    late Directory storeDir;
    final bytes = List<int>.generate(24 * 1024, (i) => (i % 251) + 1);
    final sha = sha256.convert(bytes).toString();
    var pushCalls = 0;
    var directoryCalls = 0;
    final directoryBodies = <Map<String, dynamic>>[];

    setUp(() async {
      pushCalls = 0;
      directoryCalls = 0;
      directoryBodies.clear();
      saved = HttpOverrides.current;
      HttpOverrides.global = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((req) async {
        // শিক্ষক-তালিকা (নাম, ছবি ছাড়া)
        if (req.uri.path == '/api/push_teachers.php') {
          final raw = await utf8.decoder.bind(req).join();
          directoryCalls++;
          directoryBodies.add(
              jsonDecode(raw) as Map<String, dynamic>);
          req.response.headers.contentType = ContentType.json;
          req.response.write('{"ok":true,"saved":3,"skipped":0}');
          // push_teacher.php-এর মতোই ফাঁকা বডি
        } else if (req.uri.path == '/api/push_teacher.php') {
          await req.drain<void>();
          pushCalls++;
          req.response.headers.contentType = ContentType.json;
          req.response.write('{"ok":true,"skipped":false,'
              '"storage_path":"teachers/m/1/photo.jpg"}');
        } else if (req.uri.path == '/api/fetch_teacher.php' &&
            req.uri.queryParameters['forik'] == '1') {
          final cls = req.uri.queryParameters['class_name'];
          final corrupt = cls == 'corrupt';
          req.response.headers.set('x-file-sha256',
              corrupt ? ('0' * 64) : sha);
          // ক্ষতিগ্রস্ত কেসে আসল ছবির বদলে ভিন্ন বাইট যায় (যাচাই ধরে ফেলবে)
          final out = corrupt
              ? (List<int>.from(bytes)..[0] = (bytes[0] + 1) % 251)
              : bytes;
          req.response.headers.contentLength = out.length;
          req.response.add(out);
        } else {
          req.response.statusCode = 404;
          req.response.write('nope');
        }
        await req.response.close();
      });
      dbDir = await Directory.systemTemp.createTemp('tphoto_net_db');
      storeDir = await Directory.systemTemp.createTemp('tphoto_net_files');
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

    test('pushTeacherPhoto: storage_path ফেরত, ফাইল-পঠনো হয়', () async {
      final file = File('${storeDir.path}/up.jpg');
      await file.writeAsBytes(bytes);
      final api = SyncApi(baseUrl: base, token: 'tok');
      final r = await api.pushTeacherPhoto(
        className: 'ক্লাস-১',
        forik: '1',
        file: file,
        nameBn: 'নাম',
      );
      expect(r.skipped, isFalse);
      expect(r.storagePath, 'teachers/m/1/photo.jpg');
      expect(pushCalls, 1);
    });

    test('downloadTeacherPhoto: sha যাচাই হয়, অমিললে ফাইল মুছে ছোঁড়ে',
        () async {
      final api = SyncApi(baseUrl: base, token: 'tok');
      final dest = '${storeDir.path}/dl.jpg';

      final ok = await api.downloadTeacherPhoto(
          className: 'ক্লাস-১', forik: '1', savePath: dest);
      expect(await File(ok.path).readAsBytes(), bytes);

      // সার্ভার ভুল হ্যাস পাঠাচ্ছে → ফাইল মুছে যেতে হবে
      await expectLater(
        () => api.downloadTeacherPhoto(
            className: 'corrupt',
            forik: '1',
            savePath: dest,
            sha256: sha),
        throwsA(isA<SyncApiException>()
            .having((e) => e.code, 'code', 'SHA_MISMATCH')),
      );
      expect(await File(dest).exists(), isFalse);
    });

    test('সিঙ্ক চালালে অপেক্ষমাণ শিক্ষক-ছবি ওঠে ও synced হয়', () async {
      await DatabaseHelper.instance.upsertTeacher(const TeacherInfo(
        className: 'ক্লাস-২',
        forik: '1',
        nameBn: 'শিক্ষক দুই',
        nameEn: '',
        mobile: '',
      ));
      final photo = await StorageService.teacherPhotoPath('ক্লাস-২', '1');
      final f = File(photo);
      await f.parent.create(recursive: true);
      await f.writeAsBytes(bytes);
      await DatabaseHelper.instance.setTeacherPhoto(
        className: 'ক্লাস-২',
        forik: '1',
        photoPath: photo,
        sha256: sha,
      );

      // pull=false — শুধু আপলোড-পথ পরীক্ষা করি
      final svc = SyncService(
        prefs: await SharedPreferences.getInstance(),
        teachers: TeacherProvider(),
      );
      await svc.syncNow(pull: false, force: true);
      expect(pushCalls, 1);

      final db = await DatabaseHelper.instance.database;
      final rows = await db.query('teachers',
          where: 'class_name = ? AND forik = ?', whereArgs: ['ক্লাস-২', '1']);
      expect(rows.single['photo_sync_state'], 'synced');
      expect(rows.single['photo_server_path'], 'teachers/m/1/photo.jpg');
      // দ্বিতীয় সিঙ্কে আর ওঠে না (আর pending নেই)
      await svc.syncNow(pull: false, force: true);
      expect(pushCalls, 1);
    });

    test('সিঙ্কে শিক্ষক-তালিকা (নাম) যায় — ছবি ছাড়াই', () async {
      final prov = TeacherProvider();
      await prov.ensureLoaded();
      await prov.upsert(const TeacherInfo(
        uid: 132,
        className: 'ক্লাস-৩',
        forik: '1',
        nameBn: 'তালিকা শিক্ষক',
        nameEn: 'List Teacher',
        mobile: '01700000000',
        department: 'কিতাব বিভাগ',
        designation: 'মুহাদ্দিস',
      ));

      // নাম-তালিকা ডাউনলোডে ধরা
      directoryCalls = 0;
      final svc = SyncService(
        prefs: await SharedPreferences.getInstance(),
        teachers: prov,
      );
      await svc.syncNow(pull: false, force: true);
      expect(directoryCalls, 1);

      final sent = directoryBodies.single['teachers'] as List;
      final me = sent.firstWhere((e) => e['class_name'] == 'ক্লাস-৩');
      expect(me['name_bn'], 'তালিকা শিক্ষক');
      expect(me['forik'], '1');
      expect(me['mobile'], '01700000000');
      // v18: প্রাতিষ্ঠানিক তথ্যও যায় (admin-প্যানেলে দেখানোর জন্য)
      expect(me['uid'], 132);
      expect(me['department'], 'কিতাব বিভাগ');
      expect(me['designation'], 'মুহাদ্দিস');
    });

    test('provider.upsert নাম বদলালেও UID/বিভাগ/পদবি হারায় না', () async {
      final prov = TeacherProvider();
      await prov.ensureLoaded();
      await prov.upsert(const TeacherInfo(
        uid: 42,
        className: 'ক্লাস-৪',
        forik: '2',
        nameBn: 'প্রথম নাম',
        nameEn: '',
        mobile: '01700000002',
        department: 'বাংলা বিভাগ',
        designation: 'শিক্ষক',
      ));
      // শুধু নাম বদলানো হয় (যেভাবে স্ক্রিনের ডায়ালগ কাজ করে)
      await prov.upsert(const TeacherInfo(
        uid: 42,
        className: 'ক্লাস-৪',
        forik: '2',
        nameBn: 'বদলানো নাম',
        nameEn: '',
        mobile: '01700000002',
        department: 'বাংলা বিভাগ',
        designation: 'শিক্ষক',
      ));
      final t = prov.find('ক্লাস-৪', '2');
      expect(t, isNotNull);
      expect(t!.nameBn, 'বদলানো নাম');
      expect(t.uid, 42);
      expect(t.department, 'বাংলা বিভাগ');
      expect(t.designation, 'শিক্ষক');

      // DB-তেও ঠিক আছে
      final db = await DatabaseHelper.instance.database;
      final row = (await db.query('teachers',
          where: 'class_name = ? AND forik = ?', whereArgs: ['ক্লাস-৪', '2']))
          .single;
      expect(row['uid'], 42);
      expect(row['department'], 'বাংলা বিভাগ');
      expect(row['designation'], 'শিক্ষক');
    });

    test('ফোনে কোনো শিক্ষক না থাকলে তালিকা-পাঠানো এড়িয়ে যায়', () async {
      // নতুন DB-তে bundled xlsx থেকে সিড হয়ে যায় — খালি করে দিই
      final db = await DatabaseHelper.instance.database;
      await db.delete('teachers');
      final prov = TeacherProvider();
      await prov.ensureLoaded();
      expect(prov.teachers, isEmpty);

      final svc = SyncService(
        prefs: await SharedPreferences.getInstance(),
        teachers: prov,
      );
      await svc.syncNow(pull: false, force: true);
      expect(directoryCalls, 0);
      expect(svc.lastError, isEmpty, reason: 'সিংক নিজে ভাঙেনি');
    });
  });

  group('DB — শিক্ষকের ডকুমেন্ট (v17)', () {
    late Directory dbDir;
    late Directory storeDir;

    setUp(() async {
      dbDir = await Directory.systemTemp.createTemp('tdoc_db');
      storeDir = await Directory.systemTemp.createTemp('tdoc_files');
      await databaseFactory.setDatabasesPath(dbDir.path);
      StorageService.testBaseDir = storeDir;
      await DatabaseHelper.instance.upsertTeacher(const TeacherInfo(
        className: 'ক্লাস-ড',
        forik: '1',
        nameBn: 'ডক শিক্ষক',
        nameEn: '',
        mobile: '',
      ));
    });

    tearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      StorageService.testBaseDir = null;
      for (final d in [dbDir, storeDir]) {
        if (await d.exists()) await d.delete(recursive: true);
      }
    });

    test('নতুন ডিবিতে teacher_docs টেবিল আছে ও স্কিমা সর্বশেষ ভার্সনে', () async {
      final db = await DatabaseHelper.instance.database;
      expect(await db.getVersion(), DatabaseHelper.schemaVersion);
      final t = await db.rawQuery("SELECT name FROM sqlite_master "
          "WHERE type='table' AND name='teacher_docs'");
      expect(t, isNotEmpty);
    });

    test('ডক সংরক্ষণ: local → synced, মডেল-ক্ষেত্র ঠিক', () async {
      await DatabaseHelper.instance.setTeacherDoc(
        className: 'ক্লাস-ড',
        forik: '1',
        type: TeacherDocType.VOTER_ID,
        filePath: '/tmp/v.jpg',
        ext: 'jpg',
        fileSize: 500,
        sha256: 'a' * 64,
      );
      var doc = await DatabaseHelper.instance
          .getTeacherDoc('ক্লাস-ড', '1', TeacherDocType.VOTER_ID);
      expect(doc, isNotNull);
      expect(doc!.type, TeacherDocType.VOTER_ID);
      expect(doc.syncState, 'local');
      expect(doc.isPending, isTrue);
      expect(doc.mimeTypeForView, 'image/jpeg');

      await DatabaseHelper.instance.markTeacherDocSynced(
        className: 'ক্লাস-ড',
        forik: '1',
        type: TeacherDocType.VOTER_ID,
        serverPath: 'teacher_docs/ক্লাস-ড/1/VOTER_ID.jpg',
        sha256: 'a' * 64,
      );
      doc = await DatabaseHelper.instance
          .getTeacherDoc('ক্লাস-ড', '1', TeacherDocType.VOTER_ID);
      expect(doc!.syncState, 'synced');
      expect(doc.isPending, isFalse);
      expect(doc.storagePath, 'teacher_docs/ক্লাস-ড/1/VOTER_ID.jpg');
    });

    test('ছবির ফাইল-নামে শিক্ষকের নাম থাকে', () async {
      final withName = await StorageService.teacherPhotoPath('ক্লাস-এ', '1',
          name: 'মোহাম্মদ আব্দুল্লাহ');
      expect(withName, contains('মোহাম্মদ'));
      expect(withName, contains('ক্লাস-এ'));
      expect(withName, endsWith('.jpg'));

      // নাম না থাকলে আগের মতো ক্লাস-ফরিক-নাম
      final noName = await StorageService.teacherPhotoPath('ক্লাস-এ', '1');
      expect(noName, endsWith('ক্লাস-এ_1.jpg'));

      // ফাইল-নামে অবৈধ অক্ষর থাকলে বাদ যায়, লেখা অক্ষত থাকে
      final odd = await StorageService.teacherPhotoPath('ক', '1',
          name: 'a/b:c*?"<>|d');
      final base = odd.split('/').last;
      expect(base, isNot(contains(':')));
      expect(base, isNot(contains('*')));
      expect(base, isNot(contains('/')));
      expect(base, contains('a b c d'),
          reason: 'অবৈধ অক্ষরের জায়গায় ফাঁকা, লেখা অক্ষত');
    });

    test('ডক-ফাইল-পথ: <টাইপ>/ ফোল্ডারে, ছবির পথ থেকে আলাদা', () async {
      final doc = await StorageService.teacherDocPath(
          'ক্লাস-ড', '1', TeacherDocType.FORM,
          ext: 'pdf');
      final photo = await StorageService.teacherPhotoPath('ক্লাস-ড', '1');
      expect(doc, contains('Teachers'));
      expect(doc, contains('FORM'));
      expect(doc, endsWith('.pdf'));
      expect(doc, isNot(photo));
      expect(doc, startsWith(storeDir.path));
    });

    test('অপেক্ষমাণ-ডক তালিকায় ধরা পড়ে, sync-এর পরে আর নয়', () async {
      await DatabaseHelper.instance.setTeacherDoc(
        className: 'ক্লাস-ড',
        forik: '1',
        type: TeacherDocType.FORM,
        filePath: '${storeDir.path}/f.jpg',
        ext: 'jpg',
      );
      var pend = await DatabaseHelper.instance.pendingTeacherDocs();
      expect(pend.length, 1);
      expect(pend.first.type, TeacherDocType.FORM);

      await DatabaseHelper.instance.markTeacherDocSynced(
        className: 'ক্লাস-ড',
        forik: '1',
        type: TeacherDocType.FORM,
        serverPath: 'teacher_docs/x/1/FORM.jpg',
      );
      pend = await DatabaseHelper.instance.pendingTeacherDocs();
      expect(pend, isEmpty);
    });
    test('সার্ভার-ডক pull: নতুন → cloud, ডাউনলোডে synced', () async {
      await DatabaseHelper.instance.applyServerTeacherDocs([
        {
          'class_name': 'ক্লাস-ড',
          'forik': '1',
          'doc_type': 'VOTER_ID',
          'storage_path': 'teacher_docs/a/1/VOTER_ID.jpg',
          'file_sha256': 'b' * 64,
        }
      ]);
      var d = await DatabaseHelper.instance
          .getTeacherDoc('ক্লাস-ড', '1', TeacherDocType.VOTER_ID);
      expect(d!.syncState, 'cloud');
      expect(d.filePath, isEmpty);
      expect(d.isCloud, isTrue);

      await DatabaseHelper.instance.markTeacherDocDownloaded(
        className: 'ক্লাস-ড',
        forik: '1',
        type: TeacherDocType.VOTER_ID,
        filePath: '/tmp/v.jpg',
        ext: 'jpg',
        fileSize: 900,
        sha256: 'b' * 64,
      );
      d = await DatabaseHelper.instance
          .getTeacherDoc('ক্লাস-ড', '1', TeacherDocType.VOTER_ID);
      expect(d!.syncState, 'synced');
      expect(d.filePath, '/tmp/v.jpg');
    });

    test('ফোনে local স্ক্যান থাকলে pull সেটির উপর লেখে না', () async {
      await DatabaseHelper.instance.setTeacherDoc(
        className: 'ক্লাস-ড',
        forik: '1',
        type: TeacherDocType.FORM,
        filePath: '/tmp/mine.jpg',
        ext: 'jpg',
        sha256: 'c' * 64,
      );
      await DatabaseHelper.instance.applyServerTeacherDocs([
        {
          'class_name': 'ক্লাস-ড',
          'forik': '1',
          'doc_type': 'FORM',
          'storage_path': 'teacher_docs/a/1/FORM.jpg',
          'file_sha256': 'd' * 64,
        }
      ]);
      final d = await DatabaseHelper.instance
          .getTeacherDoc('ক্লাস-ড', '1', TeacherDocType.FORM);
      expect(d!.syncState, 'local', reason: 'নতুন স্ক্যান হারানো উচিত নয়');
      expect(d.filePath, '/tmp/mine.jpg');
      expect(d.storagePath, isNull);
    });

    test('মুছলে: সার্ভারে থাকলে cloud, না থাকলে রো মোছা', () async {
      await DatabaseHelper.instance.setTeacherDoc(
        className: 'ক্লাস-ড',
        forik: '1',
        type: TeacherDocType.FORM,
        filePath: '/tmp/f.jpg',
        ext: 'jpg',
      );
      await DatabaseHelper.instance
          .clearTeacherDoc('ক্লাস-ড', '1', TeacherDocType.FORM);
      expect(
          await DatabaseHelper.instance
              .getTeacherDoc('ক্লাস-ড', '1', TeacherDocType.FORM),
          isNull);

      await DatabaseHelper.instance.setTeacherDoc(
        className: 'ক্লাস-ড',
        forik: '1',
        type: TeacherDocType.VOTER_ID,
        filePath: '/tmp/v.jpg',
        ext: 'jpg',
      );
      await DatabaseHelper.instance.markTeacherDocSynced(
        className: 'ক্লাস-ড',
        forik: '1',
        type: TeacherDocType.VOTER_ID,
        serverPath: 'teacher_docs/a/1/VOTER_ID.jpg',
      );
      await DatabaseHelper.instance
          .clearTeacherDoc('ক্লাস-ড', '1', TeacherDocType.VOTER_ID);
      final d = await DatabaseHelper.instance
          .getTeacherDoc('ক্লাস-ড', '1', TeacherDocType.VOTER_ID);
      expect(d!.syncState, 'cloud');
      expect(d.filePath, isEmpty, reason: 'ফোনে ফাইল নেই');
      expect((await DatabaseHelper.instance.cloudTeacherDocs()).length, 1);
    });
  });

  group('মডেল — TeacherDocType', () {
    test('তিনটি স্লট ও লেবেল', () {
      expect(TeacherDocType.values.length, 3);
      expect(TeacherDocType.PHOTO.label, 'ছবি');
      expect(TeacherDocType.VOTER_ID.label, 'ভোটার আইডি');
      expect(TeacherDocType.FORM.label, 'ফরম');
    });

    test('ফরমে PDF-ও চলে, ভোটার আইডিতে ছবি-ই', () {
      expect(TeacherDocType.FORM.allowedExtensions, contains('pdf'));
      expect(TeacherDocType.VOTER_ID.allowedExtensions, isNot(contains('pdf')));
      expect(TeacherDocType.PHOTO.isDocument, isFalse);
      expect(TeacherDocType.FORM.isDocument, isTrue);
    });

    test('DB থেকে মডেলে গেলে-আসে (round-trip)', () {
      const d = TeacherDocument(
        className: 'ক',
        forik: '1',
        type: TeacherDocType.FORM,
        filePath: '/p.pdf',
        ext: 'pdf',
        syncState: 'synced',
      );
      final back = TeacherDocument.fromRow(d.toRow());
      expect(back.type, TeacherDocType.FORM);
      expect(back.filePath, '/p.pdf');
      expect(back.syncState, 'synced');
      expect(back.mimeTypeForView, 'application/pdf');
    });
  });

  group('লাইভ সার্ভার — শিক্ষক-তালিকা admin-প্যানেলে থাকে', () {
    // এই গ্রুপ চলে শুধু তখন, যখন লাইভ সার্ভার চালু:
    //   flutter test test/teacher_photo_test.dart --dart-define=LIVE_API=http://localhost/dakhila_camera
    // (টেকন পাওয়া যায় সেই ইমেইলের লগইন দিয়ে — নিচের const দেখুন)
    const liveApi = String.fromEnvironment('LIVE_API');
    const liveEmail = String.fromEnvironment('LIVE_EMAIL');
    const livePass = String.fromEnvironment('LIVE_PASS');
    final enabled = liveApi.isNotEmpty && liveEmail.isNotEmpty;

    late Directory dbDir;
    late Directory storeDir;
    late SyncService svc;
    final prov = TeacherProvider();

    setUpAll(() async {
      if (!enabled) return;
      // flutter test নেটওয়ার্ক ব্লক করে (HttpOverrides) — লাইভ কলের জন্য বন্ধ
      HttpOverrides.global = null;
      final api = SyncApi(baseUrl: liveApi, token: '');
      final r = await api.login(liveEmail, livePass);
      SharedPreferences.setMockInitialValues({
        'sync.serverUrl': liveApi,
        'sync.token': r.token,
        'sync.email': liveEmail,
        'sync.role': r.role,
        'sync.wifiOnly': false,
        'sync.lastSyncAt': '', // প্রতিবার পূর্ণ pull
      });
    });

    setUp(() async {
      if (!enabled) return;
      dbDir = await Directory.systemTemp.createTemp('live_db');
      storeDir = await Directory.systemTemp.createTemp('live_files');
      await databaseFactory.setDatabasesPath(dbDir.path);
      StorageService.testBaseDir = storeDir;
      await prov.ensureLoaded();
      svc = SyncService(
        prefs: await SharedPreferences.getInstance(),
        teachers: prov,
      );
    });

    tearDown(() async {
      if (!enabled) return;
      await DatabaseHelper.instance.resetForTest();
      StorageService.testBaseDir = null;
      for (final d in [dbDir, storeDir]) {
        if (await d.exists()) await d.delete(recursive: true);
      }
    });

    test('তালিকা সিঙ্ক করলে নাম সার্ভারে যায়, ছবি ছাড়াই', () async {
      if (!enabled) {
        markTestSkipped('লাইভ সার্ভারের জন্য LIVE_API/LIVE_EMAIL/LIVE_PASS দিন');
        return;
      }
      // ফোনে তিনজন শিক্ষক (নামসহ, ছবি ছাড়া)
      for (final t in const [
        (c: 'লাইভ-ক্লাস', f: '1', n: 'আব্দুল হাসান', m: '01711111111'),
        (c: 'লাইভ-ক্লাস', f: '2', n: 'সালমা আক্তার', m: '01722222222'),
        (c: 'লাইভ-ক্লাস', f: '', n: 'পুরো-ক্লাস শিক্ষক', m: ''),
      ]) {
        await prov.upsert(TeacherInfo(
          className: t.c,
          forik: t.f,
          nameBn: t.n,
          nameEn: '',
          mobile: t.m,
        ));
      }
      expect(prov.teachers.length, greaterThanOrEqualTo(3));

      await svc.syncNow(force: true);
      expect(svc.lastError, isEmpty, reason: 'সিঙ্ক ত্রুটিমুক্ত হওয়া উচিত');

      // সার্ভার থেকে যাচাই (পুরো pull)
      final api = SyncApi(baseUrl: liveApi, token: svc.settings.token);
      final p = await api.pull();
      final names = <String>{};
      for (final t in p.teachers) {
        if ((t['class_name'] ?? '') == 'লাইভ-ক্লাস') {
          names.add('${t['forik']}|${t['name_bn']}');
        }
      }
      expect(names, contains('1|আব্দুল হাসান'));
      expect(names, contains('2|সালমা আক্তার'));
      expect(names, contains('|পুরো-ক্লাস শিক্ষক'));

      // পরের সিঙ্কেও নাম থাকে (একবার দেখিয়ে মুছে যাওয়া উচিত নয়)
      await svc.syncNow(force: true);
      final p2 = await api.pull();
      final names2 = <String>{};
      for (final t in p2.teachers) {
        if ((t['class_name'] ?? '') == 'লাইভ-ক্লাস') {
          names2.add('${t['forik']}|${t['name_bn']}');
        }
      }
      expect(names2, contains('1|আব্দুল হাসান'));
      expect(names2, contains('2|সালমা আক্তার'));
    });
    test('DB — file_size স্ট্রিং হলেও pull ভাঙে না', () async {
      // MySQL-এর BIGINT mysqli-তে স্ট্রিং আসে — আগে এখানে TypeError হয়ে
      // পুরো সিঙ্ক নীরবে ভেঙে যেত (ছবি/তালিকা সার্ভারে যেত না)।
      final n = await DatabaseHelper.instance.applyServerDocuments([
        {
          'dakhila': '281',
          'doc_type': 'PHOTO',
          'file_path': '/p.jpg',
          'file_ext': 'jpg',
          'file_size': '111641', // ← স্ট্রিং
          'storage_path': 'docs/281/PHOTO.jpg',
          'file_sha256': 'e' * 64,
          'updated_at': '2026-09-20 10:00:00',
        },
      ]);
      expect(n, greaterThanOrEqualTo(0)); // ছুঁড়ে গেলে এখানেই ব্যর্থ
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query('cloud_docs',
          where: 'dakhila = ?', whereArgs: ['281']);
      if (rows.isNotEmpty) {
        expect(rows.first['file_size'], anyOf(isNull, isA<int>()));
      }
    });
  });
}


