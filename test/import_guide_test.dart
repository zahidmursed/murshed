/// **এক্সেল-গাইড রক্ষক-টেস্ট** — `assets/EXCEL-IMPORT-GUIDE.md` আর কোড কখনো
/// আলাদা হয়ে যাবে না।
///
/// কেন দরকার: ব্যবহারকারী ফাইল বানানোর আগে গাইড দেখেন। কোডে কলাম-নাম বদলে গেলে
/// কিন্তু গাইডে না থাকলে তিনি ভুল হেডার দিয়ে ইমপোর্ট করবেন (কলাম "মিসিং")।
/// এই টেস্ট কোডের **প্রতিটি** কলাম-কী ও হেডার-অ্যালিয়াস গাইডে খুঁজে দেখে।
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final guide = File('assets/EXCEL-IMPORT-GUIDE.md');
  final sheetDefs = File('lib/import/master_sheet_defs.dart');
  final teacherDir = File('lib/services/teacher_directory.dart');
  final pubspec = File('pubspec.yaml');

  test('গাইড-ফাইল ও asset-নথিভুক্তি আছে', () {
    expect(guide.existsSync(), isTrue, reason: 'গাইড ফাইলটি নেই');
    expect(pubspec.readAsStringSync().contains('assets/EXCEL-IMPORT-GUIDE.md'),
        isTrue,
        reason: 'pubspec.yaml-এ asset হিসেবে যোগ করা হয়নি — অ্যাপে দেখা যাবে না');
  });

  test('মাস্টার-শিটের প্রতিটি কলাম-কী গাইডে আছে (`key` আকারে)', () {
    final text = guide.readAsStringSync();
    final src = sheetDefs.readAsStringSync();
    final keys = RegExp(r"key:\s*'([^']+)'")
        .allMatches(src)
        .map((m) => m.group(1)!)
        .toSet();
    expect(keys, isNotEmpty, reason: 'কোড থেকে কোনো কলাম-কী পড়া গেল না');
    for (final k in keys) {
      expect(text.contains('`$k`'), isTrue,
          reason: 'গাইডে এই DB-কলামটি নেই: $k');
    }
  });

  test('প্রতিটি গ্রহণযোগ্য হেডার-অ্যালিয়াস গাইডে আছে', () {
    final text = guide.readAsStringSync();
    final src = sheetDefs.readAsStringSync();
    final blocks = RegExp(r'aliases:\s*\[([^\]]*)\]', multiLine: true)
        .allMatches(src);
    var checked = 0;
    for (final b in blocks) {
      for (final a in RegExp(r"'([^']+)'").allMatches(b.group(1)!)) {
        final alias = a.group(1)!;
        checked++;
        expect(text.contains(alias), isTrue,
            reason: 'গাইডে এই হেডার-নামটি নেই: $alias');
      }
    }
    expect(checked, greaterThan(50), reason: 'অ্যালিয়াস-সংখ্যা সন্দেহজনক কম');
  });

  test('শিক্ষক/স্টাফ ফাইলের প্রতিটি হেডার-নাম গাইডে আছে', () {
    final text = guide.readAsStringSync();
    final src = teacherDir.readAsStringSync();
    final start = src.indexOf('_headerMap');
    expect(start, greaterThan(-1));
    final end = src.indexOf('};', start);
    final block = src.substring(start, end);
    final names = RegExp(r"'([A-Za-z_0-9]+)'")
        .allMatches(block)
        .map((m) => m.group(1)!)
        .toSet();
    expect(names, isNotEmpty);
    for (final n in names) {
      expect(text.contains(n), isTrue,
          reason: 'গাইডে শিক্ষক-ফাইলের এই হেডারটি নেই: $n');
    }
  });

  test('শিটের নামগুলোও গাইডে লেখা আছে', () {
    final text = guide.readAsStringSync();
    for (final s in ['Institute', 'Classes', 'Students']) {
      expect(text.contains(s), isTrue, reason: 'শিটের নাম নেই: $s');
    }
  });
}
