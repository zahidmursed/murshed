/// **ধাপ ১ — অ্যাপ-হাজিরা**: মডেল, অফলাইন-কিউ DAO, সার্ভার-সিঙ্ক, প্রোভাইডার,
/// WhatsApp নোটিশ-টেমপ্লেট ও DB v26 → v27 আপডেট-সেফটি।
///
/// ঝুঁকির জায়গা যেগুলো এখানে পাহারা হয়:
///  ১) নেট ছাড়া টিক দিলেও মার্ক **ফোনে** থাকে (`pending`), পরে যায়
///  ২) pull-আসা সার্ভার-মার্ক ইউজারের **না-পাঠানো** টিক মুছে দেয় না
///  ৩) ব্যর্থ পাঠে ব্যাকঅফ — «আবার চেষ্টা»তে সঙ্গে সঙ্গে যোগ্য হয়
///  ৪) আপডেটে (v26→v27) পুরোনো ছাত্র-তথ্য অটুট থাকে
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/db/attendance_dao.dart';
import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/models/attendance_models.dart';
import 'package:jamiatussunnah_apps/models/student.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/providers/attendance_provider.dart';
import 'package:jamiatussunnah_apps/providers/student_provider.dart';
import 'package:jamiatussunnah_apps/screens/attendance_screen.dart';
import 'package:jamiatussunnah_apps/screens/attendance_summary_screen.dart';
import 'package:jamiatussunnah_apps/services/app_boot.dart';
import 'package:jamiatussunnah_apps/services/attendance_service.dart';
import 'package:jamiatussunnah_apps/services/sync_api.dart';
import 'package:jamiatussunnah_apps/services/sync_service.dart';
import 'package:jamiatussunnah_apps/services/whatsapp_template_service.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('attendance_');
    await databaseFactory.setDatabasesPath(tmp.path);
  });

  tearDown(() async {
    await DatabaseHelper.instance.close();
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  AttendanceEntry e(String dakhila, AttendanceStatus st,
          {String cls = 'তাহফীজ', String forik = '১'}) =>
      AttendanceEntry(
          dakhila: dakhila, status: st, className: cls, forikNo: forik);

  Student stu(String dakhila,
          {String name = 'ছাত্র', String cls = 'তাহফীজ', String forik = '১'}) =>
      Student(
        dakhila: dakhila,
        stuName: name,
        className: cls,
        forikNo: forik,
        fatherName: '',
        dakhilaYear: '',
      );

  group('মডেল ও তারিখ', () {
    test('কোড → অবস্থা', () {
      expect(AttendanceStatus.fromCode('p'), AttendanceStatus.present);
      expect(AttendanceStatus.fromCode('A'), AttendanceStatus.absent);
      expect(AttendanceStatus.fromCode('L'), AttendanceStatus.leave);
      expect(AttendanceStatus.fromCode('Z'), isNull);
      expect(AttendanceStatus.fromCode(null), isNull);
    });

    test('বাংলা তারিখ-লেবেল', () {
      expect(bengaliDateLabel('2026-11-16'), '১৬ নভেম্বর ২০২৬');
      expect(bengaliRangeLabel('2026-11-01', '2026-11-16'),
          '০১–১৬ নভেম্বর ২০২৬');
      expect(bengaliRangeLabel('2026-10-28', '2026-11-02'),
          '২৮ অক্টোবর ২০২৬ – ০২ নভেম্বর ২০২৬');
      expect(parseIsoDate('2026-02-31'), isNull);
    });

    test('শতকরা উপস্থিতি', () {
      const r = AttendanceSummaryRow(
          dakhila: '1',
          stuName: 'ক',
          className: '১',
          forikNo: '১',
          present: 18,
          absent: 2,
          leave: 0);
      expect(r.total, 20);
      expect(r.presentPercent, 90);
      expect(const AttendanceDayCount(present: 1, absent: 1).total, 2);
    });

    test('ব্যাকঅফ: ১ · ৫ · ১৫ · ৬০ · ৩০০ সে.', () {
      expect(AttendanceDao.backoffFor(1).inSeconds, 1);
      expect(AttendanceDao.backoffFor(2).inSeconds, 5);
      expect(AttendanceDao.backoffFor(3).inSeconds, 15);
      expect(AttendanceDao.backoffFor(4).inSeconds, 60);
      expect(AttendanceDao.backoffFor(5).inSeconds, 300);
      expect(AttendanceDao.backoffFor(9).inSeconds, 300);
    });
  });

  group('DAO — অফলাইন-কিউ', () {
    test('সেভ → pending; পাঠালে synced', () async {
      const dao = AttendanceDao();
      await dao.saveMarks(date: '2026-11-16', entries: [
        e('1', AttendanceStatus.present),
        e('2', AttendanceStatus.absent),
      ]);
      expect(await dao.pendingCount(), 2);
      final marks = await dao.marksForDate('2026-11-16');
      expect(marks['2']!.status, AttendanceStatus.absent);
      expect(marks['2']!.pending, isTrue);
      expect(marks['2']!.className, 'তাহফীজ');

      await dao.markSynced([(date: '2026-11-16', dakhila: '1')]);
      expect(await dao.pendingCount(), 1);
      expect((await dao.marksForDate('2026-11-16'))['1']!.pending, isFalse);
    });

    test('pull-মার্ক না-পাঠানো টিক ঢেকে দেয় না', () async {
      const dao = AttendanceDao();
      await dao.saveMarks(
          date: '2026-11-16', entries: [e('1', AttendanceStatus.absent)]);
      final applied = await dao.applyServerMarks([
        {
          'att_date': '2026-11-16',
          'dakhila': '1',
          'status': 'P',
          'class_name': 'তাহফীজ',
          'forik_no': '১',
        },
        {
          'att_date': '2026-11-16',
          'dakhila': '9',
          'status': 'P',
          'class_name': 'তাহফীজ',
          'forik_no': '১',
        },
      ]);
      expect(applied, 1, reason: 'শুধু নতুন সারি; pending-টি অটুট');
      final marks = await dao.marksForDate('2026-11-16');
      expect(marks['1']!.status, AttendanceStatus.absent);
      expect(marks['1']!.pending, isTrue);
      expect(marks['9']!.pending, isFalse);
    });

    test('synced-সারি সার্ভার-মান দিয়ে হালনাগাদ হয়', () async {
      const dao = AttendanceDao();
      await dao.saveMarks(
          date: '2026-11-16', entries: [e('1', AttendanceStatus.present)]);
      await dao.markSynced([(date: '2026-11-16', dakhila: '1')]);
      await dao.applyServerMarks([
        {'att_date': '2026-11-16', 'dakhila': '1', 'status': 'A'}
      ]);
      expect((await dao.marksForDate('2026-11-16'))['1']!.status,
          AttendanceStatus.absent);
    });

    test('ব্যর্থ পাঠ → ব্যাকঅফ; «আবার চেষ্টা»তে আবার যোগ্য', () async {
      const dao = AttendanceDao();
      await dao.saveMarks(
          date: '2026-11-16', entries: [e('5', AttendanceStatus.present)]);
      await dao.markPushFailed(
          [(date: '2026-11-16', dakhila: '5')], 'নেট নেই');
      expect(await dao.pendingCount(), 1);
      expect(await dao.pendingMarks(), isEmpty, reason: 'এখনো ব্যাকঅফ-সময়');
      await dao.retryNow();
      expect(await dao.pendingMarks(), hasLength(1));
    });

    test('সারসংক্ষেপ ও দিন-গণনা (শিক্ষার্থী-জয়েন)', () async {
      final db = await DatabaseHelper.instance.database;
      await db.insert('students',
          {'dakhila': '1', 'stu_name': 'ক', 'class_name': 'তাহফীজ', 'forik_no': '১'});
      await db.insert('students',
          {'dakhila': '2', 'stu_name': 'খ', 'class_name': 'তাহফীজ', 'forik_no': '১'});

      const dao = AttendanceDao();
      await dao.saveMarks(date: '2026-11-15', entries: [
        e('1', AttendanceStatus.present),
        e('2', AttendanceStatus.absent),
      ]);
      await dao.saveMarks(date: '2026-11-16', entries: [
        e('1', AttendanceStatus.present),
        e('2', AttendanceStatus.leave),
      ]);

      final rows = await dao.summary(from: '2026-11-15', to: '2026-11-16');
      expect(rows, hasLength(2));
      final first = rows.firstWhere((r) => r.dakhila == '1');
      expect(first.present, 2);
      expect(first.presentPercent, 100);
      expect(first.stuName, 'ক');

      final days = await dao.dayCounts(from: '2026-11-15', to: '2026-11-16');
      expect(days['2026-11-15']!.present, 1);
      expect(days['2026-11-16']!.leave, 1);
      expect((await dao.dayCount('2026-11-15')).total, 2);
    });

    test('নোটিশ-লগ: একই দিনে একবার', () async {
      const dao = AttendanceDao();
      await dao.logNotified(date: '2026-11-16', dakhila: '7', byName: 'শিক্ষক');
      await dao.logNotified(date: '2026-11-16', dakhila: '7', byName: 'শিক্ষক');
      expect(await dao.notifiedFor('2026-11-16'), {'7'});
      expect(await dao.notifiedFor('2026-11-15'), isEmpty);
    });
  });

  group('AttendanceService — push/pull', () {
    late _FakeApi api;
    late AttendanceService svc;

    setUp(() {
      api = _FakeApi();
      svc = AttendanceService(
        settings: SyncSettings(serverUrl: 'http://test', token: 't'),
        apiFactory: () => api,
      );
    });

    tearDown(() => svc.close());

    test('পাঠানো সফল → সারিতে ফাইল/তারিখ/কোড', () async {
      const dao = AttendanceDao();
      await dao.saveMarks(date: '2026-11-16', entries: [
        e('1', AttendanceStatus.present),
        e('2', AttendanceStatus.absent),
      ]);

      final r = await svc.pushPending();
      expect(r.pushed, 2);
      expect(r.failed, 0);
      expect(api.posts, hasLength(1));
      expect(api.posts.first['file'], 'attendance_save.php');
      expect(api.posts.first['date'], '2026-11-16');
      expect((api.posts.first['rows'] as List), hasLength(2));
      expect(await dao.pendingCount(), 0);
    });

    test('নেট-ব্যর্থতা → failed + ব্যাকঅফ, টিক হারায় না', () async {
      const dao = AttendanceDao();
      await dao.saveMarks(
          date: '2026-11-16', entries: [e('3', AttendanceStatus.absent)]);
      api.failPost = true;

      final r = await svc.pushPending();
      expect(r.failed, 1);
      expect(r.note, 'নেট নেই');
      expect(await dao.pendingCount(), 1);
      expect((await dao.marksForDate('2026-11-16'))['3']!.status,
          AttendanceStatus.absent);
    });

    test('pull — নতুন সারি বসে, pending অটুট, server_now সংরক্ষিত', () async {
      const dao = AttendanceDao();
      await dao.saveMarks(
          date: '2026-11-16', entries: [e('2', AttendanceStatus.absent)]);
      api.pullResponse = {
        'marks': [
          {'att_date': '2026-11-16', 'dakhila': '2', 'status': 'P'},
          {'att_date': '2026-11-16', 'dakhila': '4', 'status': 'P'},
        ],
        'now': '2026-11-16 09:30:00',
        'clamped': false,
        'truncated': false,
      };

      final r = await svc.pull(from: '2026-11-16', to: '2026-11-16');
      expect(r.applied, 1);
      expect(await dao.getState('server_now'), '2026-11-16 09:30:00');
      final marks = await dao.marksForDate('2026-11-16');
      expect(marks['2']!.status, AttendanceStatus.absent);
      expect(marks['4']!.status, AttendanceStatus.present);
    });

    test('লগইন নেই → কোনো নেট-কল নয়, কারণ বলে', () async {
      final offline = AttendanceService(
        settings: SyncSettings(serverUrl: '', token: ''),
        apiFactory: () => api,
      );
      final r = await offline.pushPending();
      expect(r.failed, 0);
      expect(r.note, contains('লগইন নেই'));
      expect(api.posts, isEmpty);
      offline.close();
    });
  });

  group('AttendanceProvider — UI-অবস্থা', () {
    test('সব উপস্থিত + সেভ: অনুপস্থিত তালিকা ও অফলাইন-বার্তা', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final students = [stu('1'), stu('2'), stu('3', name: 'গ')];
      final p = AttendanceProvider(prefs: prefs);

      p.markAllPresent(students);
      p.setStatus('2', AttendanceStatus.absent);
      expect(p.countsFor(students).present, 2);
      expect(p.countsFor(students).absent, 1);
      expect(p.hasDraft, isTrue);

      final out = await p.save(students);
      expect(out.saved, 3);
      expect(out.absent.map((s) => s.dakhila), ['2']);
      expect(out.message, contains('ফোনে সংরক্ষিত'));
      expect(p.pending, 3);
      expect(p.isPending('1'), isTrue);
      expect(p.statusOf('2'), AttendanceStatus.absent);
    });
  });

  group('WhatsApp নোটিশ', () {
    const tpl = WhatsAppNoticeTemplate(
        type: WhatsAppNoticeType.absence, title: '', description: '');

    test('নির্দিষ্ট দিনের লেবেল বসে', () {
      final msg = tpl.buildMessage(
        student: stu('12', name: 'আবদুল্লাহ'),
        dateLabel: '১৬ নভেম্বর ২০২৬',
      );
      expect(msg, contains('১৬ নভেম্বর ২০২৬-এ'));
      expect(msg, contains('আবদুল্লাহ'));
      expect(msg, contains('দাখিলা: 12'));
    });

    test('লেবেল না-দিলে পুরোনো «আজ» অটুট', () {
      final msg = tpl.buildMessage(student: stu('12'));
      expect(msg, contains(' আজ মাদ্রাসায় উপস্থিত হয়নি'));
    });
  });

  group('DB আপডেট v26 → v27', () {
    test('হাজিরা-টেবিল যোগ হয়, পুরোনো ছাত্র-তথ্য অটুট', () async {
      final legacy = await databaseFactory.openDatabase(
        p.join(tmp.path, 'dakhila.db'),
        options: OpenDatabaseOptions(
          version: 26,
          onCreate: (db, version) async {
            await db.execute('CREATE TABLE students('
                'dakhila TEXT PRIMARY KEY, stu_name TEXT, class_name TEXT, '
                'forik_no TEXT, class_level TEXT, image_path TEXT, '
                'is_captured INTEGER, total_docs INTEGER, is_edited INTEGER, '
                'synced_at TEXT)');
            await db.execute('CREATE TABLE app_meta('
                'key TEXT PRIMARY KEY, value TEXT, updated_at TEXT)');
          },
        ),
      );
      await legacy.insert('students',
          {'dakhila': '281', 'stu_name': 'পুরনো ছাত্র', 'class_name': 'তাহফীজ'});
      await legacy.close();

      final db = await DatabaseHelper.instance.database;
      final names = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table'");
      final tables = {for (final r in names) '${r['name']}'};
      expect(tables, containsAll([
        'attendance',
        'attendance_notice_log',
        'attendance_state',
      ]));
      final old = await db.query('students',
          where: 'dakhila = ?', whereArgs: ['281']);
      expect(old.single['stu_name'], 'পুরনো ছাত্র');
      expect(await db.getVersion(), DatabaseHelper.schemaVersion);
    });
  });

  group('UI স্মোক', () {
    late SharedPreferences prefs;
    late StudentProvider sp;

    setUp(() async {
      // setUp বাইরের জোনে চলে — DB-র আসল async এখানে নিরাপদ
      SharedPreferences.setMockInitialValues({
        'boot_onboarded_v1': true,
        'institutionName': 'টেস্ট মাদ্রাসা',
      });
      prefs = await SharedPreferences.getInstance();
      await AppBoot.load(prefs);
      await DatabaseHelper.instance.markOnboarded('test');
      final db = await DatabaseHelper.instance.database;
      await db.insert('students', {
        'dakhila': '281',
        'stu_name': 'আবদুল্লাহ',
        'class_name': 'তাহফীজ',
        'forik_no': '১',
        'class_level': '1',
      });
      await const AttendanceDao().saveMarks(date: isoDate(DateTime.now()), entries: [
        const AttendanceEntry(
          dakhila: '281',
          status: AttendanceStatus.present,
          className: 'তাহফীজ',
          forikNo: '১',
        ),
      ]);
      sp = StudentProvider(prefs: prefs);
      await sp.loadFast();
    });

    Future<void> settle(WidgetTester tester) async {
      // DB/LAN-কল আসল async — ঘড়ি এগিয়ে ফ্রেম গুলোই আঁকি
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 250)));
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    testWidgets('AttendanceScreen — তালিকা, «সব উপস্থিত» ও অফলাইন-সেভ',
        (tester) async {
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: sp),
          ChangeNotifierProvider(create: (_) => AttendanceProvider(prefs: prefs)),
          ChangeNotifierProvider(create: (_) => SyncService(prefs: prefs)),
        ],
        child: const MaterialApp(home: AttendanceScreen()),
      ));
      await settle(tester);

      expect(find.text('দৈনিক হাজিরা'), findsOneWidget);
      expect(find.text('আবদুল্লাহ'), findsOneWidget);

      await tester.tap(find.text('সব উপস্থিত'));
      await tester.pump();
      await tester.tap(find.text('সংরক্ষণ'));
      await settle(tester);

      expect(find.text('ফোনে সংরক্ষিত; লগইন হলে সার্ভারে যাবে'), findsOneWidget,
          reason: 'লগইন ছাড়া সেভেও টিক ফোনে থাকার কথা জানায়');
      expect(tester.takeException(), isNull);
    });

    testWidgets('AttendanceSummaryScreen — সারি, শতকরা ও PDF-বাটন',
        (tester) async {
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: sp),
          ChangeNotifierProvider(create: (_) => AttendanceProvider(prefs: prefs)),
        ],
        child: const MaterialApp(home: AttendanceSummaryScreen()),
      ));
      await settle(tester);

      expect(find.text('হাজিরা সারসংক্ষেপ'), findsOneWidget);
      expect(find.text('আবদুল্লাহ'), findsOneWidget);
      // টোটাল-কার্ডে ১০০% + ছাত্র-সারিতে ১০০%
      expect(find.text('১০০%'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });
  });
}

/// নেটওয়ার্ক-ছাড়া সার্ভিস-টেস্টের জন্য অন্তর্নির্মিত প্রতিস্থাপন।
class _FakeApi extends SyncApi {
  _FakeApi() : super(baseUrl: 'http://fake');

  final List<Map<String, dynamic>> posts = [];
  bool failPost = false;
  Map<String, dynamic> pullResponse = const {'marks': <dynamic>[]};

  @override
  Future<Map<String, dynamic>> chatPost(String file,
      Map<String, dynamic> body,
      [int timeoutMs = 20000]) async {
    if (failPost) throw const SyncApiException(0, 'NET', 'নেট নেই');
    posts.add({'file': file, ...body});
    return {'ok': true};
  }

  @override
  Future<Map<String, dynamic>> chatGet(String file,
          [Map<String, String>? query, int timeoutMs = 20000]) async =>
      pullResponse;
}
