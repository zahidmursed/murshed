/// **S1 — দ্রুত ও স্পিনারবিহীন খোলা** — বুট-ক্যাশ (`AppBoot`) এবং
/// প্রথম-ফ্রেম দ্রুত পথ (`StudentProvider.loadFast`) বনাম ডিটারমিনিস্টিক `load()`।
library;

import 'dart:io';

import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/providers/student_provider.dart';
import 'package:jamiatussunnah_apps/services/app_boot.dart';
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

  group('AppBoot ক্যাশ (প্রথম ফ্রেমের সিদ্ধান্ত, DB-কল ছাড়া)', () {
    test('প্রিফসে লেখে ও নতুন ইনস্ট্যান্স থেকেও পড়ে', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await AppBoot.load(prefs);
      expect(AppBoot.onboarded, isFalse, reason: 'ফ্রেশ ইনস্টলে শুরু false');
      expect(AppBoot.instituteName, '');

      await AppBoot.setOnboarded(true);
      await AppBoot.setInstituteName('জামিয়াতুস সুন্নাহ');

      // সত্যিই প্রিফসে লেখা হয়েছে কি না — নতুন করে পড়ে দেখি
      final again = await SharedPreferences.getInstance();
      await AppBoot.load(again);
      expect(AppBoot.onboarded, isTrue);
      expect(AppBoot.instituteName, 'জামিয়াতুস সুন্নাহ');
    });
  });

  group('S1 — loadFast(): তালিকা আগে, মেরামত পরে', () {
    late Directory tmpDir;
    late String photoPath;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('s1_fast');
      await databaseFactory.setDatabasesPath(tmpDir.path);
      final db = await DatabaseHelper.instance.database;

      // ডিস্কে আসল ফাইল আছে, কিন্তু students.image_path খালি ও is_captured=0
      // → `_healPhotoPaths`-এর মেরামত-যোগ্য অবস্থা (phase0 H3-এর মতো)
      photoPath = p.join(tmpDir.path, 'DakhilaCamera', 'v2', 'তাহফীজ', '1',
          '901', '901_PHOTO.jpg');
      await File(photoPath).create(recursive: true);
      await File(photoPath).writeAsBytes(List<int>.generate(32, (i) => i));

      await db.insert('students', {
        'dakhila': '901',
        'stu_name': 'হিল ছাত্র',
        'class_name': 'তাহফীজ',
        'forik_no': '1',
        'class_level': '1',
        'is_captured': 0,
      });
      await db.insert('students', {
        'dakhila': '902',
        'stu_name': 'দ্বিতীয় ছাত্র',
        'class_name': 'তাহফীজ',
        'forik_no': '1',
        'class_level': '1',
      });
      await db.insert('documents', {
        'dakhila': '901',
        'doc_type': 'PHOTO',
        'file_path': photoPath,
        'file_ext': 'jpg',
        'mime_type': 'image/jpeg',
        'file_size': 32,
        'status': 1,
      });
    });

    tearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    test('তালিকা দ্রুত আসে; মেরামত ও ফরিক-পরিসংখ্যান ব্যাকগ্রাউন্ডে', () async {
      final provider = StudentProvider();
      await provider.loadFast();

      // ভারী ধাপ বাদ দিয়েও তালিকা সম্পূর্ণ — লোডিং বন্ধ
      expect(provider.isLoading, isFalse);
      expect(provider.students.length, 2);
      expect(provider.forikStats, isEmpty,
          reason: 'forikStats এখনো ব্যাকগ্রাউন্ডে — দ্রুত পথে আসে না');

      // ব্যাকগ্রাউন্ড enrich শেষ হলে নিজে থেকেই হালনাগাদ
      await provider.waitForBackground();
      expect(provider.findStudent('901')!.isCaptured, 1,
          reason: 'ব্যাকগ্রাউন্ড enrich-এ heal হয়নি');
      expect(provider.captured, 1);
      expect(provider.forikStats, isNotEmpty);
    });

    test('load() আগের মতোই ডিটারমিনিস্টিক — ফেরার আগেই heal ও stats শেষ',
        () async {
      final provider = StudentProvider();
      await provider.load();

      expect(provider.isLoading, isFalse);
      expect(provider.findStudent('901')!.isCaptured, 1,
          reason: 'load() ফেরার আগেই heal হওয়া উচিত (পুরনো আচরণ অটুট)');
      expect(provider.captured, 1);
      expect(provider.forikStats, isNotEmpty);
    });
  });

  group('S1 — সোর্স-গার্ড (স্পিনার-গেট ফিরে এলে টেস্ট ফেল করবে)', () {
    test('ListScreen: প্রথম-ফ্রেম সিদ্ধান্ত AppBoot থেকে, কোনো পূর্ণ-স্ক্রিন স্পিনার নয়',
        () {
      final src = File('lib/screens/list_screen.dart').readAsStringSync();

      expect(src.contains('_checkingOnboarding'), isFalse,
          reason: 'ওনবোর্ডিং-যাচাইয়ের জন্য পূর্ণ-স্ক্রিন স্পিনার-গেট ফিরে এসেছে');
      expect(src.contains('return const Center(child: CircularProgressIndicator())'),
          isFalse,
          reason: 'বডিতে আবার পূর্ণ-স্ক্রিন স্পিনার বসেছে (প্রথম-ফ্রেম দ্রুত পথ ভাঙে)');

      expect(src.contains('AppBoot'), isTrue,
          reason: 'প্রথম ফ্রেমের সিদ্ধান্ত আর প্রিফস-ক্যাশ থেকে আসে না');
      expect(src.contains('addPostFrameCallback'), isTrue,
          reason: 'ডেটা প্রথম ফ্রেমের আগেই লোড শুরু করছে (পর্দা আটকাবে)');
      expect(src.contains('LinearProgressIndicator'), isTrue,
          reason: 'সরু প্রগ্রেস-রেখা নেই');
      expect(src.contains('seconds: 3'), isTrue,
          reason: 'অটো-সিঙ্ক আর দেরিতে শুরু হচ্ছে না');
    });

    test('main(): runApp-এর আগেই বুট-ক্যাশ লোড হয়', () {
      final src = File('lib/main.dart').readAsStringSync();
      final bootAt = src.indexOf('AppBoot.load(prefs)');
      final runAppAt = src.indexOf('runApp(');
      expect(bootAt, greaterThan(-1), reason: 'AppBoot.load(prefs) নেই');
      expect(bootAt, lessThan(runAppAt),
          reason: 'বুট-ক্যাশ runApp-এর পরে লোড হচ্ছে — প্রথম ফ্রেমে কাজে লাগবে না');
    });
  });
}
