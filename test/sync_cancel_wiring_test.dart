/// **S6.1 — আপলোড-পথে ক্যানসেল-ওয়্যারিং**।
///
/// সিঙ্কের প্রতিটি আপলোড/পুল লুপে `task?.checkpoint()` বসানো আছে কি না — সোর্স
/// যাচাই করে (লাইভ সার্ভার বা নেটওয়ার্ক ছাড়াই), যাতে ভবিষ্যতে কেউ লুপ বদলালে
/// বাতিল বোতাম নিষ্ক্রিয় না হয়ে যায়।
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/services/sync_service.dart').readAsStringSync();

  test('প্রতিটি আপলোড/পুল লুপে বাতিল-চেক আছে', () {
    const loops = <String>[
      'for (final doc in batch) {', // ছাত্রের ছবি আপলোড
      'for (final t in batch) {', // শিক্ষকের ছবি আপলোড
      'for (final d in batch) {', // শিক্ষকের ডকুমেন্ট আপলোড
      'for (var i = 0; i < rows.length; i += size) {', // ছাত্র-তালিকা (চাঙ্কে)
      'for (final row in batch) {', // সার্ভার থেকে ছবি ডাউনলোড
    ];
    for (final loop in loops) {
      final idx = src.indexOf(loop);
      expect(idx, greaterThan(-1), reason: 'লুপ পাওয়া যায়নি: $loop');
      final head = src.substring(idx, idx + 200);
      expect(head, contains('task?.checkpoint()'),
          reason: 'এই লুপে বাতিল-চেক নেই: $loop');
    }
  });

  test('syncNow → _syncBody → সব আপলোড-ফাংশনে task পৌঁছে যায়', () {
    expect(src, contains('TaskController? task,'),
        reason: 'syncNow/_syncBody-এ task প্যারামিটার নেই');
    for (final call in const [
      '_uploadPending(api, force: force, startNote: note, task: task)',
      '_pushStudentsInChunks(api, rows, replaceStudents, task: task)',
      '_pushTeacherDirectory(api, task: task)',
      '_uploadTeacherPhotos(api, task: task)',
      '_uploadTeacherDocs(api, task: task)',
    ]) {
      expect(src, contains(call), reason: 'কল-সাইটে task বাদ পড়েছে: $call');
    }
  });

  test('সিঙ্ক-স্ক্রিনে প্রগ্রেস-ডায়ালগ (বাতিল বোতাম) আছে', () {
    final ui = File('lib/screens/sync_screen.dart').readAsStringSync();
    expect(ui, contains('TaskRunner.run('));
    expect(ui, contains('task: task,'));
  });
}
