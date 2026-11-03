/// **পর্ব ২ — মাস্টার-ফাইল ইমপোর্ট ইঞ্জিন** (ড্রাই-রান + বসানো)।
/// যাচাই করে: ডেটা-ভিত্তিক কলাম-ম্যাপিং, ফ্যাটাল-নয়-ব্যর্থতা, ড্রাই-রানে
/// কিছু না লেখা, ক্লাস-ক্রম ফাইল থেকে, ছবি/সম্পাদনা অক্ষত থাকা।
library;

import 'dart:io';

import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/import/master_file_parser.dart';
import 'package:jamiatussunnah_apps/import/master_import_service.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// পরীক্ষার মাস্টার ফাইল তৈরি করে (বাস্তবসম্মত বাংলা ও ইংরেজি হেডার মিশ্র)।
List<int> _masterXlsx({
  bool withStudents = true,
  bool withClasses = true,
  bool withInstitute = true,
  List<List<String>>? studentRows,
}) {
  final excel = Excel.createExcel();

  if (withInstitute) {
    final s = excel['Institute'];
    s.appendRow([TextCellValue('key'), TextCellValue('value')]);
    s.appendRow([
      TextCellValue('institute_name'),
      TextCellValue('নিজস্ব মাদ্রাসা')
    ]);
    s.appendRow([TextCellValue('institute_code'), TextCellValue('NM')]);
    s.appendRow([TextCellValue('institute_name_en'), TextCellValue('')]);
  }

  if (withClasses) {
    final s = excel['Classes'];
    s.appendRow([
      TextCellValue('ক্লাস'),
      TextCellValue('level'),
      TextCellValue('is_active'),
    ]);
    // ⚠️ ক্রম ইচ্ছাকৃতভাবে **নাম-ক্রমের উল্টো** দেওয়া: হিফয সবকী(১০) নামে
    // পরে হওয়া সত্ত্বেও level-এ আগে বসবে — তাই ফাইলের ক্রম প্রাধান প্রমাণ হয়।
    s.appendRow([
      TextCellValue('হিফয সবকী'),
      const IntCellValue(10),
      const IntCellValue(1)
    ]);
    s.appendRow([
      TextCellValue('ইফতা'),
      const IntCellValue(30),
      const IntCellValue(1)
    ]);
    s.appendRow([
      TextCellValue('পুরনো ক্লাস'),
      const IntCellValue(99),
      const IntCellValue(0)
    ]);
  }

  if (withStudents) {
    final s = excel['Students'];
    // মিশ্র হেডার: বাংলা + ইংরেজি + অচেনা কলাম (বাদ যাওয়ার বার্তা)
    s.appendRow([
      TextCellValue('দাখিলা'),
      TextCellValue('শিক্ষার্থীর নাম'),
      TextCellValue('CLASS_NAME'),
      TextCellValue('ফরিক'),
      TextCellValue('NID'), // অ্যাপ চেনে না
    ]);
    for (final r in (studentRows ??
        [
          ['1', 'আব্দুল করিম', 'ইফতা', '1'],
          ['2', 'আব্দুল করিম', 'হিফয সবকী', '2'],
          ['3', 'রহিমা খাতুন', 'ইফতা', '2'],
        ])) {
      s.appendRow([
        TextCellValue(r[0]),
        TextCellValue(r[1]),
        TextCellValue(r[2]),
        TextCellValue(r[3]),
        TextCellValue('X-9'),
      ]);
    }
  }
  return excel.encode()!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('ড্রাই-রান — কিছু লেখে না', () {
    test('তিন শিটই চেনে, সংখ্যা মেলে, কোনো DB পরিবর্তন নেই', () async {
      final tmpDir = await Directory.systemTemp.createTemp('mi_dry');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      await databaseFactory.setDatabasesPath(tmpDir.path);

      final result = MasterFileParser.parse(_masterXlsx());
      expect(result.isOk, isTrue);
      expect(result.fatalMessage, isNull);

      final students = result.firstOf(SheetKind.students);
      expect(students, isNotNull);
      expect(students!.rows.length, 3);
      // বাংলা + ইংরেজি মিশ্র হেডার ঠিকমতো মিলেছে
      expect(students.rows.first['dakhila'], '1');
      expect(students.rows.first['stu_name'], 'আব্দুল করিম');
      expect(students.rows.first['class_name'], 'ইফতা');
      expect(students.rows.first['forik_no'], '1');

      final classes = result.firstOf(SheetKind.classes);
      expect(classes!.rows.length, 3);
      final institute = result.firstOf(SheetKind.institute);
      expect(institute!.rows.length, 3);

      // অচেনা কলামের নাম UI-তে দেখানোর জন্য জমা থাকে
      expect(students.unknownHeaders, contains('NID'));

      // ⚠️ ড্রাই-রানে DB-তে কিছুই যায়নি
      final db = await DatabaseHelper.instance.database;
      expect(await db.query('students'), isEmpty);
      expect(await db.query('class_defs'), isEmpty);
      expect(await DatabaseHelper.instance.dataSource(), DataSource.none);
    });

    test('ভুল/অশনাক্ত ফাইলে ফ্যাটাল — কারণ UI-তে দেখানো যায়', () async {
      final result = MasterFileParser.parse(List<int>.filled(32, 3));
      expect(result.isOk, isFalse);
      expect(result.fatalMessage, isNotNull);
      expect(result.sheets, isEmpty);
    });

    test('দাখিলা খালি রো ধরা পড়ে (ভুল), খালি সারি বাদ যায়', () {
      final result = MasterFileParser.parse(_masterXlsx(
        studentRows: [
          ['1', 'বৈধ ছাত্র', 'ইফতা', '1'],
          ['', 'দাখিলা নেই', 'ইফতা', '1'],
          ['', '', '', ''], // সম্পূর্ণ খালি
        ],
      ));
      final students = result.firstOf(SheetKind.students)!;
      expect(students.rows.length, 1, reason: 'শুধু বৈধ রো থাকবে');
      expect(students.errorCount, greaterThan(0));
      expect(students.issues.first.rowNumber, greaterThan(1));
    });
  });

  group('বসানো — ফাইল থেকে সব ঢোকে', () {
    test('প্রতিষ্ঠান, ক্লাস-ক্রম ও ছাত্র — তিনটিই বসে', () async {
      final tmpDir = await Directory.systemTemp.createTemp('mi_apply');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      await databaseFactory.setDatabasesPath(tmpDir.path);

      final dry = MasterFileParser.parse(_masterXlsx());
      final report = await MasterImportService.apply(dry);
      expect(report.applied, isTrue);
      expect(report.students, 3);
      expect(report.classes, 3);
      expect(report.instituteFields, 2, reason: 'খালি মান গোনা হয় না');

      // প্রতিষ্ঠান-পরিচয়
      expect(await DatabaseHelper.instance.instituteName(), 'নিজস্ব মাদ্রাসা');
      expect(await DatabaseHelper.instance.isOnboarded(), isTrue);
      expect(await DatabaseHelper.instance.dataSource(), DataSource.imported);

      // ছাত্র
      final all = await DatabaseHelper.instance.getAllStudents();
      expect(all.length, 3);
      expect(all.firstWhere((s) => s.dakhila == '1').stuName, 'আব্দুল করিম');

      // ⚠️ ক্লাস-ক্রম এখন **ফাইলের** ক্রমে (৩০ আগে ১০)
      final classes = await DatabaseHelper.instance.getDistinctClasses();
      expect(classes.first, 'হিফয সবকী',
          reason: 'Classes শিটের ক্রমই প্রাধান');
    });

    test('শিক্ষক-তালিকাও ফাইলের ক্লাস-ক্রমে সাজায়', () async {
      final tmpDir = await Directory.systemTemp.createTemp('mi_torder');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      await databaseFactory.setDatabasesPath(tmpDir.path);

      await MasterImportService.apply(MasterFileParser.parse(_masterXlsx()));
      final db = await DatabaseHelper.instance.database;
      for (final c in ['হিফয সবকী', 'ইফতা', 'পুরনো ক্লাস']) {
        await db.insert('teachers', {
          'class_name': c,
          'forik': '',
          'name_bn': '$c শিক্ষক',
        });
      }
      final names = (await DatabaseHelper.instance.getTeachers())
          .map((t) => t.className)
          .toList();
      expect(names, ['হিফয সবকী', 'ইফতা', 'পুরনো ক্লাস']);
    });

    test('ছাত্র-শিট না থাকলে বর্তমান তালিকা অক্ষত থাকে', () async {
      final tmpDir = await Directory.systemTemp.createTemp('mi_nostud');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      await databaseFactory.setDatabasesPath(tmpDir.path);

      await MasterImportService.apply(MasterFileParser.parse(_masterXlsx()));
      expect((await DatabaseHelper.instance.getAllStudents()).length, 3);

      // এবার শুধু Institute + Classes দেওয়া ফাইল
      final report = await MasterImportService.apply(
          MasterFileParser.parse(_masterXlsx(withStudents: false)));
      expect(report.applied, isTrue);
      expect(report.students, 0);
      expect(
        (await DatabaseHelper.instance.getAllStudents()).length, 3,
        reason: 'Students শিট না থাকলে তালিকা মুছে যাওয়া উচিত নয়',
      );
    });

    test('ছবি ও অ্যাপে-সম্পাদিত তথ্য ইমপোর্টেও অক্ষত থাকে', () async {
      final tmpDir = await Directory.systemTemp.createTemp('mi_photo');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      await databaseFactory.setDatabasesPath(tmpDir.path);

      await MasterImportService.apply(MasterFileParser.parse(_masterXlsx()));
      final db = await DatabaseHelper.instance.database;
      // ছবি তোলা + নিজে সম্পাদিত নাম
      await db.update(
        'students',
        {
          'image_path': '/data/1.jpg',
          'is_captured': 1,
          'is_edited': 1,
          'stu_name': 'নিজে বদলানো',
        },
        where: 'dakhila = ?',
        whereArgs: ['1'],
      );
      await db.insert('documents', {
        'dakhila': '1',
        'doc_type': 'PHOTO',
        'file_path': '/data/1.jpg',
        'file_ext': 'jpg',
        'mime_type': 'image/jpeg',
        'status': 1,
        'updated_at': '2026-01-01T00:00:00.000',
      });

      // নতুন ফাইল ইমপোর্ট (নতুন নাম)
      await MasterImportService.apply(MasterFileParser.parse(
        _masterXlsx(studentRows: [
          ['1', 'ফাইলের নাম', 'ইফতা', '1'],
        ]),
      ));

      final s = (await db.query('students',
              where: 'dakhila = ?', whereArgs: ['1']))
          .single;
      expect(s['image_path'], '/data/1.jpg',
          reason: 'ছবির পথ অক্ষত থাকা উচিত');
      expect(s['is_captured'], 1);
      expect(s['is_edited'], 1);
      expect(s['stu_name'], 'নিজে বদলানো',
          reason: 'শিক্ষকের নিজের সম্পাদনা ফাইলের নামে মুছে যাওয়া উচিত না');
      final docs =
          await db.query('documents', where: 'dakhila = ?', whereArgs: ['1']);
      expect(docs, isNotEmpty);
    });

    test('ফাইলে কিছু না থাকলে কিছুই বদলায় না', () async {
      final tmpDir = await Directory.systemTemp.createTemp('mi_empty');
      addTearDown(() async {
        await DatabaseHelper.instance.resetForTest();
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      await databaseFactory.setDatabasesPath(tmpDir.path);

      final empty = Excel.createExcel();
      empty['Something'].appendRow([TextCellValue('a')]);
      final report = await MasterImportService.apply(
          MasterFileParser.parse(empty.encode()!));
      expect(report.applied, isFalse);
      expect(await DatabaseHelper.instance.getAllStudents(), isEmpty);
      expect(await DatabaseHelper.instance.isOnboarded(), isFalse);
    });
  });
}
