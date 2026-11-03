/// **S3 — এক এক্সেলে ছাত্র + শিক্ষক + স্টাফ** (মাস্টার-ফাইল)।
library;

import 'dart:io';

import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/import/master_file_parser.dart';
import 'package:jamiatussunnah_apps/import/master_import_service.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// পরীক্ষার মাস্টার-ফাইল (প্রতিটি শিট আলাদা করে চালু/বন্ধ করা যায়)।
List<int> _xlsx({
  bool withInstitute = true,
  bool withClasses = true,
  bool withStudents = true,
  bool withTeachers = true,
  bool withStaff = false,
}) {
  final excel = Excel.createExcel();

  if (withInstitute) {
    final s = excel['Institute'];
    s.appendRow([TextCellValue('key'), TextCellValue('value')]);
    s.appendRow([TextCellValue('institute_name'), TextCellValue('নতুন মাদ্রাসা')]);
  }
  if (withClasses) {
    final s = excel['Classes'];
    s.appendRow([
      TextCellValue('CLASS_NAME'),
      TextCellValue('level'),
      TextCellValue('display_name'),
    ]);
    s.appendRow([
      TextCellValue('হিফজ'),
      const IntCellValue(1),
      TextCellValue('হিফজ বিভাগ'),
    ]);
  }
  if (withStudents) {
    final s = excel['Students'];
    s.appendRow([
      TextCellValue('DAKHILA'),
      TextCellValue('STU_NAME'),
      TextCellValue('CLASS_NAME'),
    ]);
    s.appendRow([
      TextCellValue('281'),
      TextCellValue('রাশেদ'),
      TextCellValue('হিফজ'),
    ]);
  }
  if (withTeachers) {
    final s = excel['Teachers'];
    s.appendRow([
      TextCellValue('CLASS_NAME'),
      TextCellValue('FORIK_NO'),
      TextCellValue('TEACHER_NAME_B'),
      TextCellValue('MOBILE_NO'),
      TextCellValue('UID'),
      TextCellValue('DESIGNATION'),
    ]);
    s.appendRow([
      TextCellValue('হিফজ'),
      TextCellValue('1'),
      TextCellValue('মুহাম্মদ ইউসুফ'),
      TextCellValue('01712345678'),
      const IntCellValue(12),
      TextCellValue('মুহাদ্দিস'),
    ]);
  }
  if (withStaff) {
    final s = excel['Staff'];
    s.appendRow([
      TextCellValue('STAFF_NAME'),
      TextCellValue('DEPARTMENT'),
      TextCellValue('DESIGNATION'),
      TextCellValue('UID'),
    ]);
    s.appendRow([
      TextCellValue('মুহতামিম সাহেব'),
      TextCellValue('প্রশাসন'),
      TextCellValue('মুহতামিম'),
      const IntCellValue(1),
    ]);
  }
  return excel.encode()!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<Directory> freshDb(String tag) async {
    final d = await Directory.systemTemp.createTemp('s3_$tag');
    await databaseFactory.setDatabasesPath(d.path);
    return d;
  }

  test('ড্রাই-রান: Teachers/Staff শিট চেনা হয়, Classes-এর সঙ্গে গুলায় না',
      () async {
    final dir = await freshDb('parse');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    final result = MasterFileParser.parse(_xlsx(withStaff: true));
    expect(result.isOk, isTrue);
    expect(result.firstOf(SheetKind.teachers)!.rows.length, 1);
    expect(result.firstOf(SheetKind.staff)!.rows.length, 1);
    // ⚠️ `Teachers` শিটেও `CLASS_NAME` থাকে — তবু `Classes` হিসেবে ভুল ধরা হচ্ছে না
    expect(result.firstOf(SheetKind.classes)!.rows.length, 1);
    expect(result.firstOf(SheetKind.students)!.rows.length, 1);
    expect(result.firstOf(SheetKind.institute)!.rows.length, 1);
  });

  test('ইমপোর্ট: শিক্ষকের ছবি/ডক-কলাম অক্ষত থেকে নাম হালনাগাদ হয়', () async {
    final dir = await freshDb('apply');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final db = await DatabaseHelper.instance.database;
    // আগের শিক্ষক + তোলা ছবি ও সিঙ্ক-অবস্থা
    await db.insert('teachers', {
      'class_name': 'হিফজ',
      'forik': '1',
      'name_bn': 'পুরনো নাম',
      'photo_path': '/data/photo.jpg',
      'photo_sha256': 'sha-old',
      'photo_sync_state': 'synced',
    });

    final dry = MasterFileParser.parse(_xlsx());
    final report = await MasterImportService.apply(dry);
    expect(report.applied, isTrue);
    expect(report.teachersUpdated, 1, reason: 'আগের শিক্ষক হালনাগাদ হওয়া উচিত');

    final t = (await db.query('teachers',
        where: 'class_name = ? AND forik = ?',
        whereArgs: ['হিফজ', '1']))
        .single;
    expect(t['name_bn'], 'মুহাম্মদ ইউসুফ');
    expect(t['uid'], 12);
    expect(t['designation'], 'মুহাদ্দিস');
    // 🔒 ছবি-সংক্রান্ত কলাম একটুও বদলানো হয়নি
    expect(t['photo_path'], '/data/photo.jpg');
    expect(t['photo_sha256'], 'sha-old');
    expect(t['photo_sync_state'], 'synced');
    // ছবি-হিসাবের কোনো কলামও চোঁয়া হয়নি — অতিরিক্ত রোও বসেনি
    expect((await db.query('teachers')).length, 1, reason: 'অতিরিক্ত শিক্ষক-রো বসেছে');
  });

  test('স্টাফ-শিট: বিভাগ→class_name, UID→forik (স্কিমা-অনুযায়ী)', () async {
    final dir = await freshDb('staff');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final db = await DatabaseHelper.instance.database;
    await db.insert('students', {'dakhila': '1', 'stu_name': 'পুরনো ছাত্র'});

    final dry = MasterFileParser.parse(_xlsx(
      withStudents: false,
      withClasses: false,
      withTeachers: false,
      withStaff: true,
    ));
    final report = await MasterImportService.apply(dry);
    expect(report.applied, isTrue);
    expect(report.teachersInserted, 1);

    final s = (await db.query('teachers')).single;
    expect(s['class_name'], 'প্রশাসন');
    expect(s['forik'], '1');
    expect(s['name_bn'], 'মুহতামিম সাহেব');
    expect(s['designation'], 'মুহতামিম');
    // ছাত্র-শিট না থাকায় আগের ছাত্র-তালিকা **অপরিবর্তিত**
    expect((await DatabaseHelper.instance.getAllStudents()).length, 1);
  });
}
