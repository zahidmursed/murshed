import 'dart:io';

import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// SS/FIX: লাইভ অ্যাডমিন প্যানেল থেকে ফলাফল বদলালে, ফোনে আগে এডিট হওয়া
/// (`is_edited=1`) ছাত্রের রো-ও যেন নতুন ফলাফল পায় — কিন্তু নাম/ঠিকানা-র
/// মতো লোকাল সম্পাদনা অক্ষত থাকে।
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<void> freshDb() async {
    final tmpDir = await Directory.systemTemp.createTemp('result_merge_test');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });
    await databaseFactory.setDatabasesPath(tmpDir.path);
    await DatabaseHelper.instance.replaceAllStudents([
      {
        'dakhila': '9001',
        'stu_name': 'লোকাল নাম',
        'class_name': 'মিশকাত',
        'forik_no': '1',
        'guardian_mobile': '01700000000',
        'avg_num_month': '70',
        'avg_num_1st': '71',
        'avg_num_2nd': '',
        'avg_num_final': '',
      },
    ], preserveCaptures: false);
    // শিক্ষক ফোনে এডিট করেছেন → is_edited=1, sync_state=pending
    await DatabaseHelper.instance
        .updateStudentInfo('9001', {'stu_name': 'লোকাল নাম'});
  }

  test('is_edited=1 হলেও সার্ভারের ফলাফল merge হয়, লোকাল নাম অক্ষত', () async {
    await freshDb();
    final st = await DatabaseHelper.instance.applyServerStudents([
      {
        'dakhila': '9001',
        'stu_name': 'সার্ভার নাম', // লোকাল এডিট → চাপা পড়বে না
        'guardian_mobile': '01811111111', // এটাও লোকালই থাকবে
        'avg_num_1st': '88',
        'avg_num_2nd': '92',
        'avg_num_final': '',
        'updated_at': '2026-11-14 22:17:06',
      },
    ]);

    final rows = await (await DatabaseHelper.instance.database)
        .query('students', where: 'dakhila = ?', whereArgs: ['9001']);
    final r = rows.single;
    expect(r['avg_num_1st'], '88');
    expect(r['avg_num_2nd'], '92');
    expect(r['stu_name'], 'লোকাল নাম');
    expect(r['guardian_mobile'], '01700000000');
    expect(r['is_edited'], 1); // লোকাল ফ্ল্যাগ অটুট
    expect(st.updated, 1);
    expect(st.conflicts, 0);
  });

  test('ফলাফল না বদলালে edited রো দ্বন্দ্ব হিসেবেই থাকে', () async {
    await freshDb();
    final st = await DatabaseHelper.instance.applyServerStudents([
      {
        'dakhila': '9001',
        'avg_num_1st': '71', // লোকাল মানের সমান
        'updated_at': '2026-11-14 22:17:06',
      },
    ]);
    expect(st.updated, 0);
    expect(st.conflicts, 1);
  });

  test('সার্ভারের খালি ফলাফল লোকাল মান মুছে না', () async {
    await freshDb();
    await DatabaseHelper.instance
        .applyServerStudents([
          {
            'dakhila': '9001',
            'avg_num_2nd': '92',
            'updated_at': '2026-11-14 22:17:06',
          },
        ]);
    // দ্বিতীয় pull-এ সার্ভারে খালি — লোকাল ৯২ থাকা উচিত
    final st = await DatabaseHelper.instance.applyServerStudents([
      {
        'dakhila': '9001',
        'avg_num_2nd': '',
        'updated_at': '2026-11-15 09:00:00',
      },
    ]);
    final rows = await (await DatabaseHelper.instance.database)
        .query('students', where: 'dakhila = ?', whereArgs: ['9001']);
    expect(rows.single['avg_num_2nd'], '92');
    expect(st.conflicts, 1); // কিছু বদলায়নি
  });

  test('ফাইল-ইমপোর্টে ফলাফল ফাইলের মান নেয়, লোকাল নাম সংরক্ষিত', () async {
    await freshDb();
    await DatabaseHelper.instance.applyServerStudents([
      {
        'dakhila': '9001',
        'avg_num_2nd': '92',
        'updated_at': '2026-11-14 22:17:06',
      },
    ]);
    // নতুন ফলাফলসহ মাস্টার-ফাইল ইমপোর্ট (is_edited=1 রেকর্ডও আছে)
    await DatabaseHelper.instance.replaceAllStudents([
      {
        'dakhila': '9001',
        'stu_name': 'ফাইলের নাম',
        'class_name': 'মিশকাত',
        'forik_no': '1',
        'guardian_mobile': '01999999999',
        'avg_num_1st': '90',
        'avg_num_2nd': '95',
      },
    ]);
    final rows = await (await DatabaseHelper.instance.database)
        .query('students', where: 'dakhila = ?', whereArgs: ['9001']);
    final r = rows.single;
    expect(r['avg_num_1st'], '90');
    expect(r['avg_num_2nd'], '95'); // পুরনো ৯২ আর চাপে না
    expect(r['stu_name'], 'লোকাল নাম'); // লোকাল এডিট অটুট
    expect(r['guardian_mobile'], '01700000000');
  });
}
