/// **ফেজ ১ — ছাত্র অন/অফ স্ট্যাটাস সিঙ্ক** (DB v30) রক্ষক-টেস্ট।
///
/// যে নিয়মগুলো এখানে পাহারা হয়:
///  ১) pull-এ `status` ফোনে বসে; নতুন ছাত্র inactive হলে UI-তে "নিষ্ক্রিয়"।
///  ২) সার্ভারে খালি/NULL status এলে **লোকাল মান মুছে যায় না**
///     (`_serverStudentCols`-এর খালি-মান-বাদ নীতি)।
///  ৩) শিক্ষক নিজে এডিট করা (`is_edited=1`) রেকর্ডেও status সার্ভারই ঠিক করে
///     (`_serverResultCols`) — নইলে নিষ্ক্রিয় ছাত্র চিরকাল সক্রিয় দেখাত;
///     কিন্তু শিক্ষকের নাম/ঠিকানা অটুট থাকে।
///  ৪) লোকাল মডেলের toMap-এ status নেই — এডিট/ইমপোর্ট এটি মুছে দেয় না।
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/models/student.dart';
import 'package:jamiatussunnah_apps/providers/student_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('status_sync_');
    await databaseFactory.setDatabasesPath(tmp.path);
  });
  tearDown(() async {
    await DatabaseHelper.instance.resetForTest();
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test('pull: status বসে, খালি সার্ভার-মান লোকাল মান মুছ না', () async {
    final db = DatabaseHelper.instance;
    await db.database;

    final st1 = await db.applyServerStudents([
      {
        'dakhila': '1',
        'stu_name': 'আব্দুল্লাহ',
        'class_name': 'আদব',
        'status': 'inactive',
        'status_date': '2026-11-18',
        'updated_at': '2026-11-18 10:00:00',
      },
    ]);
    expect(st1.added, 1);

    final s1 = (await db.getStudentByDakhila('1'))!;
    expect(s1.status, 'inactive');
    expect(s1.isActive, isFalse);
    expect(s1.statusLabel, 'নিষ্ক্রিয়');

    // সার্ভার খালি status পাঠালে লোকাল 'inactive' অটুট থাকবে
    await db.applyServerStudents([
      {'dakhila': '1', 'status': '', 'updated_at': '2026-11-18 11:00:00'},
    ]);
    expect((await db.getStudentByDakhila('1'))!.status, 'inactive');
  });

  test('is_edited=1 হলেও status সার্ভারের মান নেয়, নাম অটুট', () async {
    final db = DatabaseHelper.instance;
    final raw = await db.database;

    await db.applyServerStudents([
      {
        'dakhila': '2',
        'stu_name': 'সার্ভার নাম',
        'class_name': 'মিযান',
        'status': 'active',
        'updated_at': '2026-11-18 10:00:00',
      },
    ]);
    // শিক্ষক ফোনে নাম এডিট করেছেন
    await raw.update('students', {'stu_name': 'লোকাল নাম', 'is_edited': 1},
        where: 'dakhila = ?', whereArgs: ['2']);

    // admin live-এ ছাত্রকে নিষ্ক্রিয় করলেন
    await db.applyServerStudents([
      {
        'dakhila': '2',
        'stu_name': 'সার্ভার নাম',
        'status': 'inactive',
        'status_date': '2026-11-18',
        'updated_at': '2026-11-18 12:00:00',
      },
    ]);

    final s2 = (await db.getStudentByDakhila('2'))!;
    expect(s2.status, 'inactive',
        reason: 'admin-এর অন/অফ এডিট-করা রেকর্ডেও পৌঁছাতে হবে');
    expect(s2.stuName, 'লোকাল নাম',
        reason: 'শিক্ষকের সম্পাদনা সার্ভার দিয়ে চাপা পড়বে না');
  });

  test('Student.toMap-এ status নেই; copyWith এটি ধরে রাখে', () {
    final s = Student(
      dakhila: '3',
      stuName: 'নাম',
      className: 'আদব',
      forikNo: '১',
      fatherName: 'পিতা',
      dakhilaYear: '2026',
      status: 'left',
    );
    expect(s.toMap().containsKey('status'), isFalse,
        reason: 'লোকাল এডিট/ইমপোর্ট status লিখবে না — সার্ভারই কর্তা');
    expect(s.copyWith(stuName: 'নতুন').status, 'left');
    expect(s.statusLabel, 'চলে গেছে');
  });

  test('প্রোভাইডার: «সব / সক্রিয় / নিষ্ক্রিয়» ফিল্টার (DB পুনঃলোড ছাড়া)', () async {
    final db = DatabaseHelper.instance;
    await db.database;
    await db.applyServerStudents([
      {'dakhila': '11', 'stu_name': 'সক্রিয় ১', 'class_name': 'আদব',
       'status': 'active', 'updated_at': '2026-11-18 10:00:00'},
      {'dakhila': '12', 'stu_name': 'সক্রিয় ২', 'class_name': 'আদব',
       'status': 'active', 'updated_at': '2026-11-18 10:00:00'},
      {'dakhila': '13', 'stu_name': 'নিষ্ক্রিয় ১', 'class_name': 'আদব',
       'status': 'inactive', 'updated_at': '2026-11-18 10:00:00'},
    ]);

    final p = StudentProvider();
    await p.load();
    expect(p.students.length, 3);

    p.setStatus('active');
    expect(p.students.length, 2);
    expect(p.students.every((s) => s.isActive), isTrue);
    expect(p.total, 2, reason: 'হেডার-হিসাবও ফিল্টার মেনে চলবে');

    p.setStatus('inactive');
    expect(p.students.single.dakhila, '13');

    p.setStatus('');
    expect(p.students.length, 3);

    // বাল্ক-টুলের মাস্টার তালিকা ফিল্টার-নিরপেক্ষই থাকে
    expect(p.allStudents.length, 3);
  });
}
