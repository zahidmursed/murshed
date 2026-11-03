// BUILD-TIME TOOL — মোবাইলের NameTransliterator চালিয়ে PHP/ওয়েব-ফর্মের
// জন্য লুকআপ-টেবিল জেনারেট করে। ফলাফল ফোনের হুবহু, কারণ একই কোড
// ব্যবহার করে (পুনরায়-লেখা নয়)।
//
// ইনপুট: tool/_names.txt — প্রতি লাইনে একটি বাংলা নাম (ট্যাব-আলাদা
// ফাইল হলে প্রথম কলাম নেওয়া হয়)। সাধারণত ডেটাবেস থেকে আসে।
//
// চালানো: dart run tool/build_php_translit.dart
// ফলাফল: server/api/data/name_translit.json
import 'dart:convert';
import 'dart:io';

import 'package:jamiatussunnah_apps/utils/name_transliterator.dart';

void main(List<String> args) {
  final src = File('tool/_names.txt');
  if (!src.existsSync()) {
    stderr.writeln('tool/_names.txt নেই।');
    exit(2);
  }
  final lines =
      src.readAsLinesSync().where((l) => l.trim().isNotEmpty).toList();

  final en = <String, String>{};
  final ar = <String, String>{};
  var failed = 0;

  for (final line in lines) {
    final bn = NameTransliterator.normalizeYaRa(line.split('\t').first.trim());
    if (bn.isEmpty) continue;
    try {
      final r = NameTransliterator.transliterate(bn);
      // ফাঁকা ফল, বা বাংলা অক্ষর ফাঁসা থাকলে বাদ দিই — আমরা চাই
      // খাঁটি ইংরেজি/আরবি লেখাই।
      if (r.isEmpty ||
          NameTransliterator.containsBengali(r.english) ||
          NameTransliterator.containsBengali(r.arabic)) {
        failed++;
        continue;
      }
      en[bn] = r.english;
      ar[bn] = r.arabic;
    } catch (_) {
      failed++;
    }
  }

  final out = {
    'generated': DateTime.now().toIso8601String(),
    'source': 'lib/utils/name_transliterator.dart',
    'count': en.length,
    'en': en,
    'ar': ar,
  };
  const path = 'server/api/data/name_translit.json';
  File(path).parent.createSync(recursive: true);
  File(path).writeAsStringSync(jsonEncode(out));

  // কনসোল-আউটপুট `print()` নয় — অ্যাপ-কোডে `avoid_print` লিন্ট চালু আছে।
  stdout.writeln('ইনপুট ${lines.length} · সফল ${en.length} · বাদ $failed');
  stdout.writeln('লেখা হয়েছে: $path');
}
