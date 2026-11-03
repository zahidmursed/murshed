import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:jamiatussunnah_apps/services/backup_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Phase 1 (C2): ব্যাকআপ ZIP-এর সত্যতা যাচাই।
///
/// আগে `ZipFileEncoder.close()` (async) await করা হতো না — তাই central
/// directory লেখা শেষ হওয়ার আগেই ব্যাকআপ "সফল" দেখাতে পারত, আর ফাইলটি
/// আসলে কাটা/অবৈধ থাকত। এখন `verifyZip()` সেটা ধরে ফেলে।
void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('dakhila_backup_test');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Future<String> makeZip(String name, int files) async {
    final path = p.join(tmp.path, name);
    final encoder = ZipFileEncoder();
    encoder.create(path);
    for (var i = 0; i < files; i++) {
      final f = File(p.join(tmp.path, 'f$i.txt'))..writeAsStringSync('x$i');
      await encoder.addFile(f, 'entry_$i.txt');
    }
    final mBytes = <int>[1, 2, 3];
    encoder.addArchiveFile(ArchiveFile('manifest.json', mBytes.length, mBytes));
    // এখানেই আসল ফিক্স: close() async, তাই অবশ্যই await
    await encoder.close();
    return path;
  }

  test('বৈধ ZIP: EOCD মেলে ও এন্ট্রি-সংখ্যা প্রত্যাশার সমান', () async {
    final path = await makeZip('ok.zip', 3);
    final entries = await BackupService.verifyZip(path, expectedEntries: 4);
    expect(entries, 4);
  });

  test('কাটা ZIP (EOCD নেই) → StateError', () async {
    final path = await makeZip('cut.zip', 3);
    final raw = await File(path).readAsBytes();
    // শেষ ৪০ বাইট কেটে ফেলি — central directory/EOCD হারায়
    await File(path).writeAsBytes(raw.sublist(0, raw.length - 40));
    await expectLater(BackupService.verifyZip(path), throwsA(isA<StateError>()));
  });

  test('ZIP নয় এমন ফাইল → StateError', () async {
    final bogus = File(p.join(tmp.path, 'not.zip'))
      ..writeAsStringSync('এটি কোনো ZIP নয়, শুধু লেখা।');
    await expectLater(
        BackupService.verifyZip(bogus.path), throwsA(isA<StateError>()));
  });

  test('অনুপস্থিত ফাইল → StateError', () async {
    await expectLater(
        BackupService.verifyZip(p.join(tmp.path, 'nope.zip')),
        throwsA(isA<StateError>()));
  });

  test('এন্ট্রি-সংখ্যা প্রত্যাশার সাথে না মিললে → StateError', () async {
    final path = await makeZip('mismatch.zip', 3);
    await expectLater(BackupService.verifyZip(path, expectedEntries: 99),
        throwsA(isA<StateError>()));
  });

  test('এন্ট্রি-সংখ্যা না দিলেও বৈধ ZIP পাস করে', () async {
    final path = await makeZip('plain.zip', 1);
    // ১টি ফাইল + ১টি manifest = ২টি এন্ট্রি
    expect(await BackupService.verifyZip(path), 2);
  });
}
