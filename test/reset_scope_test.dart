/// **S2 — নতুন মাদ্রাসার রিসেট** (`ResetScope`) — কোন স্তরে কী মুছে, কী টেকে,
/// আর ডিস্কের ছবি/ডক ফাইল ঠিক কখন যায়।
///
/// ⚠️ সবচেয়ে বড় ঝুঁকি: অসম্পূর্ণ রিসেট (পুরনো `deleteAllStudents()` শুধু
/// students+documents মুছত — শিক্ষক/সিঙ্ক-ইতিহাস টিকে যেত)। তাই এই ফাইলটি
/// প্রতিটি স্তরের **সম্পূর্ণ** টেবিল-তালিকা বাঁধে।
library;

import 'dart:io';

import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/services/app_boot.dart';
import 'package:jamiatussunnah_apps/services/reset_service.dart';
import 'package:jamiatussunnah_apps/services/storage_service.dart';
import 'package:jamiatussunnah_apps/utils/task_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Directory? tmpDir;
  Directory? appDir;

  /// সব টেবিলে ডেটা + ডিস্কে দুটি ফাইল ভরে দেয় (রিসেটের আগে-অবস্থা)।
  Future<void> seed() async {
    final dir = await Directory.systemTemp.createTemp('s2_reset');
    tmpDir = dir;
    await databaseFactory.setDatabasesPath(dir.path);
    // StorageService-এর বেস-ডিরেক্টরি টেস্টে override (path_provider কল হবে না)
    final app = Directory(p.join(dir.path, 'app'));
    appDir = app;
    StorageService.testBaseDir = app;

    final docFile = File(p.join(app.path, 'DakhilaCamera', 'v2', 'তাহফীজ',
        'Forik_1', '901', 'PHOTO', '901.jpg'));
    await docFile.create(recursive: true);
    await docFile.writeAsBytes(List<int>.generate(24, (i) => i));
    final teacherFile = File(p.join(app.path, 'DakhilaCamera', 'Teachers',
        'ইফতা', 'all', 'শিক্ষক.jpg'));
    await teacherFile.create(recursive: true);
    await teacherFile.writeAsBytes(List<int>.generate(24, (i) => i));

    final db = await DatabaseHelper.instance.database;
    await db.insert('students', {'dakhila': '901', 'stu_name': 'ক'});
    await db.insert('documents', {
      'dakhila': '901',
      'doc_type': 'PHOTO',
      'file_path': docFile.path,
      'file_ext': 'jpg',
      'status': 1,
    });
    await db.insert('teachers', {'class_name': 'ইফতা', 'forik': ''});
    await db.insert('teacher_docs', {
      'class_name': 'ইফতা',
      'forik': '',
      'doc_type': 'VOTER_ID',
      'storage_path': teacherFile.path,
    });
    await db.insert('case_notes', {
      'dakhila': '901',
      'note_date': '2026-01-01',
      'title': 'নোট',
      'details': 'বিস্তারিত',
    });
    await db.insert('cloud_docs', {'dakhila': '901', 'doc_type': 'PHOTO'});
    await db.insert('sync_log', {'note': 'সিঙ্ক'});
    await db.insert('class_defs', {'class_name': 'তাহফীজ', 'level': 1});
    await DatabaseHelper.instance.markOnboarded(DataSource.imported);
    await DatabaseHelper.instance
        .setInstituteProfile({MetaKeys.instituteName: 'পুরনো মাদ্রাসা'});
  }

  Future<void> cleanup() async {
    await DatabaseHelper.instance.resetForTest();
    StorageService.testBaseDir = null;
    final d = tmpDir;
    if (d != null && await d.exists()) await d.delete(recursive: true);
  }

  Future<int> count(String table) async {
    final db = await DatabaseHelper.instance.database;
    return (await db.rawQuery('SELECT COUNT(*) AS c FROM $table')).first['c']
        as int;
  }

  bool filesExist() =>
      Directory(p.join(appDir!.path, 'DakhilaCamera')).existsSync();


  test('listsOnly — শুধু তালিকা মুছে; পরিচয় · সিঙ্ক-ইতিহাস · ফাইল অটুট',
      () async {
    await seed();
    addTearDown(cleanup);

    final result =
        await ResetService.reset(prefs: null, scope: ResetScope.listsOnly);

    for (final t in [
      'students', 'documents', 'teachers', 'teacher_docs', 'case_notes',
    ]) {
      expect(await count(t), 0, reason: '$t খালি হয়নি');
    }
    // অটুট: পরিচয় · সিঙ্ক-ইতিহাস · ক্লাস-সংজ্ঞা
    // (`cloud_docs` সার্ভার-ডক-রেজিস্ট্রি — তালিকার অংশ, তাই সেটিও খালি হয়)
    expect(await count('cloud_docs'), 0);
    expect(await count('sync_log'), 1);
    expect(await count('class_defs'), 1);
    expect(await DatabaseHelper.instance.isOnboarded(), isTrue);
    expect(await DatabaseHelper.instance.instituteName(), 'পুরনো মাদ্রাসা');
    expect(filesExist(), isTrue, reason: 'ফাইল মুছে গেছে');
    expect(result.needsOnboarding, isFalse);
    expect(result.filesRemoved, 0);
  });

  test('freshMadrasa — পরিচয়/ইতিহাস/ক্যাশও মুছে; ফাইল অটুট; ওনবোর্ডিং ফিরবে',
      () async {
    await seed();
    addTearDown(cleanup);

    final result =
        await ResetService.reset(prefs: null, scope: ResetScope.freshMadrasa);

    for (final t in [
      'students', 'documents', 'teachers', 'teacher_docs', 'case_notes',
      'cloud_docs', 'sync_log', 'name_cache', 'class_defs',
    ]) {
      expect(await count(t), 0, reason: '$t খালি হয়নি');
    }
    // app_meta খালি হয়ে শুধু দুটি অবস্থা-কী বসে (ওনবোর্ডিং বাকি)
    final meta = await DatabaseHelper.instance.allMeta();
    expect(meta[MetaKeys.onboardingDone], '0');
    expect(meta[MetaKeys.dataSource], DataSource.none);
    expect(meta.containsKey(MetaKeys.instituteName), isFalse,
        reason: 'পুরনো প্রতিষ্ঠানের নাম টিকে গেছে');
    expect(await DatabaseHelper.instance.isOnboarded(), isFalse);
    expect(await DatabaseHelper.instance.dataSource(), DataSource.none);
    expect(await DatabaseHelper.instance.instituteName(), '');
    expect(filesExist(), isTrue, reason: 'ছবি ফাইল ডিফল্টে থাকে');
    expect(result.needsOnboarding, isTrue);
    expect(AppBoot.onboarded, isFalse, reason: 'বুট-ক্যাশ সিঙ্ক হয়নি');
  });

  test('everything + deleteFiles — ছবি/ডক ফাইলও যায়; ট্রায়াল-কী অটুট',
      () async {
    SharedPreferences.setMockInitialValues({
      'themeMode': 'dark',
      'institutionName': 'পুরনো মাদ্রাসা',
      'trial_started_at_v1': 12345,
    });
    final prefs = await SharedPreferences.getInstance();
    await AppBoot.load(prefs);
    await seed();
    addTearDown(cleanup);

    final result = await ResetService.reset(
      prefs: prefs,
      scope: ResetScope.everything,
      deleteFiles: true,
    );

    final meta = await DatabaseHelper.instance.allMeta();
    expect(meta[MetaKeys.onboardingDone], '0');
    expect(meta[MetaKeys.instituteName], isNull);
    expect(filesExist(), isFalse, reason: 'ছবি/ডক ফাইল মুছেনি');
    expect(result.filesDeleted, isTrue);
    expect(result.filesRemoved, greaterThanOrEqualTo(2));
    // প্রিফস: অ্যাপ-সেটিংস গেল, ট্রায়াল-স্ট্যাম্প রইল
    expect(prefs.getString('themeMode'), isNull);
    expect(prefs.getInt('trial_started_at_v1'), 12345);
  });

  test('বাতিল করলে (pre-cancelled task) কিছুই মোছে না', () async {
    await seed();
    addTearDown(cleanup);

    final task = TaskController()..start(label: 'রিসেট');
    task.cancel();
    await expectLater(
      ResetService.reset(
        prefs: null,
        scope: ResetScope.everything,
        deleteFiles: true,
        task: task,
      ),
      throwsA(isA<TaskCancelled>()),
    );
    expect(await count('students'), 1, reason: 'বাতিল সত্ত্বেও ডেটা মুছেছে');
    expect(await count('teachers'), 1);
    expect(await count('app_meta'), greaterThan(0));
    expect(filesExist(), isTrue, reason: 'বাতিল সত্ত্বেও ফাইল মুছেছে');
  });
}
