/// হেডার-সারি থেকে কোন কলামে কোন `FieldDef` — মিল পাওয়া যায়নি এমন কলামগুলোও
/// জানা দরকার (ব্যবহারকারীকে "এই কলামটি অ্যাপ চেনে না" বলে দেখাতে)।
library;

import 'field_defs.dart';

class HeaderMatch {
  HeaderMatch({
    required this.sheetName,
    required this.fieldToColumn,
    required this.unknownHeaders,
    required this.missingRequired,
  });

  /// যে শিটটি এই [SheetDef]-এর সাথে মিলেছে।
  final String sheetName;

  /// field.key → ফাইলের কলাম-ইনডেক্স (মিল পাওয়া কলামগুলোই)।
  final Map<String, int> fieldToColumn;

  /// ফাইলের সেই হেডারগুলো, যেগুলো অ্যাপের কোনো কলামের সাথে মেলেনি।
  final List<String> unknownHeaders;

  /// বাধ্যতামূলক কলামগুলোর মধ্যে ফাইলে নেই যেগুলো।
  final List<String> missingRequired;

  /// ফাইলটি প্রয়োজনীয়ভাবে পড়ার উপযোগী কি না।
  bool get isUsable => missingRequired.isEmpty;
}

/// হেডার-সারি → `SheetDef`-এর কলাম-মানচিত্র।
HeaderMatch? matchSheet(
  String sheetName,
  List<String> headers,
  SheetDef def,
) {
  final normalized = headers.map(normalizeHeader).toList();
  final used = <int>{};
  final fieldToColumn = <String, int>{};

  for (final field in def.fields) {
    for (final key in field.searchKeys) {
      final idx = normalized.indexOf(key);
      if (idx < 0 || used.contains(idx)) continue;
      used.add(idx);
      fieldToColumn[field.key] = idx;
      break;
    }
  }

  final missing = <String>[];
  for (final field in def.fields) {
    if (field.required && !fieldToColumn.containsKey(field.key)) {
      missing.add(field.label.isEmpty ? field.key : field.label);
    }
  }

  final unknown = <String>[];
  for (var i = 0; i < headers.length; i++) {
    if (used.contains(i)) continue;
    if (headers[i].trim().isEmpty) continue;
    unknown.add(headers[i].trim());
  }

  // কোনো কলামই মেলেনি → এই শিটটি ওই ধরনের নয়
  if (fieldToColumn.isEmpty) return null;

  return HeaderMatch(
    sheetName: sheetName,
    fieldToColumn: fieldToColumn,
    unknownHeaders: unknown,
    missingRequired: missing,
  );
}

/// একটি রো-এর সমস্যা (ড্রাই-রানে UI-তে দেখানোর জন্য)।
class RowIssue {
  const RowIssue({
    required this.rowNumber,
    required this.message,
    this.severity = IssueSeverity.warning,
  });

  /// ফাইলের ১-ভিত্তিক লাইন নম্বর (হেডার = লাইন ১)।
  final int rowNumber;
  final String message;
  final IssueSeverity severity;

  @override
  String toString() => 'লাইন $rowNumber: $message';
}

enum IssueSeverity { warning, error }

/// একটি ছাত্র-রো যাচাইয়ের ফলাফল।
class ValidationResult {
  const ValidationResult(this.issues);

  final List<RowIssue> issues;

  bool get hasError => issues.any((i) => i.severity == IssueSeverity.error);
  bool get isValid => !hasError;
}

/// ছাত্র-রোর যাচাই — কোনো বাধ্যতামূলক ক্ষেত্র খালি/অদ্ভুত কি না।
ValidationResult validateStudentRow(
  Map<String, dynamic> row,
  int rowNumber, {
  Set<String>? knownClasses,
}) {
  final issues = <RowIssue>[];

  final dakhila = (row['dakhila'] ?? '').toString().trim();
  if (dakhila.isEmpty) {
    issues.add(RowIssue(
      rowNumber: rowNumber,
      message: 'দাখিলা নম্বর খালি',
      severity: IssueSeverity.error,
    ));
  }

  final cls = (row['class_name'] ?? '').toString().trim();
  if (cls.isEmpty) {
    issues.add(RowIssue(
      rowNumber: rowNumber,
      message: 'ক্লাসের নাম খালি',
      severity: IssueSeverity.error,
    ));
  } else if (knownClasses != null && knownClasses.isNotEmpty) {
    if (!knownClasses.contains(cls)) {
      issues.add(RowIssue(
        rowNumber: rowNumber,
        message: '"$cls" ক্লাসটি এই ফাইলের Classes শিটে নেই',
      ));
    }
  }

  // মোবাইল থাকলে অন্তত ৭ ডিজিট হওয়া উচিত (সম্পূর্ণ ফোন-নম্বর না হলেও
  // ভুল টাইপের মান ধরতে কাজে)। খালি মোবাইল সমস্যা নয়।
  final mob = (row['guardian_mobile'] ?? '').toString().trim();
  if (mob.isNotEmpty) {
    final digits = mob.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 7) {
      issues.add(RowIssue(
        rowNumber: rowNumber,
        message: 'মোবাইল "$mob" ঠিক মনে হচ্ছে না',
      ));
    }
  }

  return ValidationResult(issues);
}
