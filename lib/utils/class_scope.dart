/// শিক্ষার্থী-তালিকা থেকে ক্লাস/ফরিকের সাজানো তালিকা — হাজিরা ও হিসাব একই
/// ক্রম দেখে (ক্লাস-লেভেল অনুযায়ী, তারপর নাম; ফরিক সংখ্যা-ক্রমে)।
library;

import '../models/student.dart';

/// ফরিকের প্রাকৃতিক ক্রম (১, ২, …, ১০) — সাধারণ `String.compareTo()` দিলে
/// "1, 10, 2" হতো, যা মাদ্রাসার প্রকৃত ক্রম নয়। সংখ্যা আগে, তারপর অন্যান্য।
int compareForikNatural(String a, String b) {
  final ia = int.tryParse(a);
  final ib = int.tryParse(b);
  if (ia != null && ib != null) return ia.compareTo(ib);
  if (ia != null) return -1;
  if (ib != null) return 1;
  return a.compareTo(b);
}

/// ক্লাস-তালিকা — `class_level` ছোট আগে, সমান হলে নাম।
List<String> sortedClasses(Iterable<Student> all) {
  final level = <String, int>{};
  for (final s in all) {
    if (s.className.trim().isEmpty) continue;
    final v = int.tryParse(s.classLevel.trim()) ?? 999;
    final old = level[s.className];
    if (old == null || v < old) level[s.className] = v;
  }
  final names = level.keys.toList()
    ..sort((a, b) {
      final c = level[a]!.compareTo(level[b]!);
      return c != 0 ? c : a.compareTo(b);
    });
  return names;
}

/// ফরিক-তালিকা (শ্রেণি-বাছা থাকলে শুধু সেই শ্রেণির) — সংখ্যা-ক্রমে।
List<String> foriksForClass(Iterable<Student> all, String className) {
  final set = <String>{
    for (final s in all)
      if ((className.isEmpty || s.className == className) &&
          s.forikNo.trim().isNotEmpty)
        s.forikNo,
  };
  final list = set.toList()..sort(compareForikNatural);
  return list;
}

/// প্রোভাইডারের ইতিমধ্যে-সাজানো `classes` তালিকা ধরে রেখে, তাতে না-থাকা
/// ক্লাস (বিরল) শেষে যোগ করে সম্পূর্ণ তালিকা।
///
/// কেন: `StudentProvider.classes` আসে `getDistinctClasses()` থেকে, যা
/// মাস্টার-ফাইলের `class_defs.level` মেনে চলে — মাদ্রাসা নিজের শিক্ষা-ক্রম
/// ঠিক করতে পারে। স্ক্রিনে আবার `..sort()` করলে সেই ক্রম নষ্ট হয়ে
/// বর্ণানুক্রমে ফিরে যেত।
List<String> orderedClassesFromProvider(
    Iterable<String> providerClasses, Iterable<Student> all) {
  final seen = <String>{};
  final out = <String>[];
  for (final c in providerClasses) {
    final v = c.trim();
    if (v.isNotEmpty && seen.add(v)) out.add(v);
  }
  for (final s in all) {
    final v = s.className.trim();
    if (v.isNotEmpty && seen.add(v)) out.add(v);
  }
  return out;
}
