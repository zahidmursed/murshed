/// **S6 — ক্যানসেল-ওয়্যারিং** — দীর্ঘ কাজগুলো সত্যিই `TaskController` মানে, আর
/// বাতিল হলে **কোনো আধা-লেখা/আধা-ফাইল পড়ে থাকে না**।
library;

import 'dart:io';

import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/providers/student_provider.dart';
import 'package:jamiatussunnah_apps/services/export_service.dart';
import 'package:jamiatussunnah_apps/utils/task_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<Directory> freshDb(String tag) async {
    final d = await Directory.systemTemp.createTemp('s6_$tag');
    await databaseFactory.setDatabasesPath(d.path);
    return d;
  }

  test('importFromJsonFile: বাতিল হলে ডেটা একটুও বদলায় না', () async {
    final dir = await freshDb('json');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    await DatabaseHelper.instance.replaceAllStudents([
      {'dakhila': '1', 'stu_name': 'পুরনো ছাত্র'},
    ]);
    final file = File(p.join(dir.path, 'students.json'));
    await file.writeAsString('[{"DAKHILA":"9","STU_NAME":"নতুন ছাত্র"}]');

    final provider = StudentProvider();
    final task = TaskController()..start(label: 'JSON ইমপোর্ট');
    task.cancel(); // লেখার আগেই ব্যবহারকারী বাতিল চেয়েছেন

    await expectLater(
      provider.importFromJsonFile(file.path, task: task),
      throwsA(isA<TaskCancelled>()),
    );

    final rows = await DatabaseHelper.instance.getAllStudents();
    expect(rows.length, 1, reason: 'বাতিল সত্ত্বেও তালিকা বদলে গেছে');
    expect(rows.first.stuName, 'পুরনো ছাত্র');
  });

  test('bulkImportDocuments: বাতিল হলে একটি ফাইলও বসে না', () async {
    final dir = await freshDb('bulk');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final db = await DatabaseHelper.instance.database;
    await db.insert('students', {'dakhila': '1', 'stu_name': 'ক'});

    // নাম-ফরম্যাট ঠিক আছে (1_PHOTO.jpg) — তবু বাতিল হলে কিছুই বসবে না
    final f1 = File(p.join(dir.path, '1_PHOTO.jpg'));
    await f1.writeAsBytes(List<int>.generate(16, (i) => i));

    final provider = StudentProvider();
    final task = TaskController()..start(total: 1);
    task.cancel();

    await expectLater(
      provider.bulkImportDocuments([f1.path], task: task),
      throwsA(isA<TaskCancelled>()),
    );
    expect(provider.docCountOf('1'), 0);
  });

  test('exportZip: মাঝপথে বাতিল → আধা-তৈরি ZIP ফাইল পড়ে থাকে না', () async {
    final dir = await freshDb('zip');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    // দুটি ডক-ফাইলসহ একজন ছাত্র
    final db = await DatabaseHelper.instance.database;
    await db.insert('students', {
      'dakhila': '1',
      'stu_name': 'ক',
      'class_name': 'তাহফীজ',
      'forik_no': '1',
      'class_level': '1',
    });
    final photo = File(p.join(dir.path, 'PHOTO.jpg'));
    await photo.writeAsBytes(List<int>.generate(32, (i) => i));
    final birth = File(p.join(dir.path, 'BIRTH.jpg'));
    await birth.writeAsBytes(List<int>.generate(32, (i) => i));
    await db.insert('documents', {
      'dakhila': '1',
      'doc_type': 'PHOTO',
      'file_path': photo.path,
      'file_ext': 'jpg',
      'mime_type': 'image/jpeg',
      'file_size': 32,
      'status': 1,
    });
    await db.insert('documents', {
      'dakhila': '1',
      'doc_type': 'BIRTH',
      'file_path': birth.path,
      'file_ext': 'jpg',
      'mime_type': 'image/jpeg',
      'file_size': 32,
      'status': 1,
    });

    final outDir = Directory(p.join(dir.path, 'out'));
    await outDir.create(recursive: true);

    final task = TaskController()..start(label: 'ZIP');
    // প্রথম ফাইল যোগ হওয়ার পরেই বাতিল চাই (প্রগ্রেস-ইভেন্টেই ধরা পড়ে)
    task.addListener(() {
      if (task.done >= 1) task.cancel();
    });

    await expectLater(
      ExportService.exportZip(outDir: outDir.path, task: task),
      throwsA(isA<TaskCancelled>()),
    );

    final zips = outDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.zip'))
        .toList();
    expect(zips, isEmpty, reason: 'বাতিল হওয়া আধা-তৈরি ZIP ফেলে রাখা হয়েছে');
  });

  test('resetData: বাতিল হলে কিছুই মুছে যায় না', () async {
    final dir = await freshDb('reset');
    addTearDown(() async {
      await DatabaseHelper.instance.resetForTest();
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    await DatabaseHelper.instance.replaceAllStudents([
      {'dakhila': '1', 'stu_name': 'ক'},
      {'dakhila': '2', 'stu_name': 'খ'},
    ]);

    final provider = StudentProvider();
    final task = TaskController()..start(label: 'রিসেট');
    task.cancel();

    await expectLater(
      provider.resetData(task: task),
      throwsA(isA<TaskCancelled>()),
    );
    expect((await DatabaseHelper.instance.getAllStudents()).length, 2);
  });
}
