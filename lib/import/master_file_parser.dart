/// "এক এক্সেল = এক মাদ্রাসা" — ফাইল পড়ার দায়িত্ব (পার্স + ড্রাই-রান)।
///
/// ফাইল-ভিত্তিক, তাই একই অ্যাপ যেকোনো মাদ্রাসার ফাইল পড়তে পারে।
library;

import 'package:excel/excel.dart';

import 'field_defs.dart';
import 'master_sheet_defs.dart';
import 'validators.dart';

/// একটি শিট-পার্সের ফলাফল (ড্রাই-রান — এখনো কিছু লেখা হয়নি)।
class ParsedSheet {
  const ParsedSheet({
    required this.sheetName,
    required this.kind,
    required this.rows,
    required this.issues,
    required this.unknownHeaders,
  });

  final String sheetName;
  final SheetKind kind;
  final List<Map<String, dynamic>> rows;
  final List<RowIssue> issues;

  /// ফাইলের যেসব হেডার অ্যাপ চেনে না (বাদ যাবে)।
  final List<String> unknownHeaders;

  int get errorCount => issues.where((i) => i.severity == IssueSeverity.error).length;
  int get warningCount =>
      issues.where((i) => i.severity == IssueSeverity.warning).length;
}

enum SheetKind { students, classes, institute, teachers, staff, unknown }

/// মাস্টার-ফাইল পড়ার সামগ্রিক ফলাফল (ড্রাই-রান)।
class MasterParseResult {
  const MasterParseResult({required this.sheets, this.fatalMessage});

  final List<ParsedSheet> sheets;

  /// ফাইলটি একেবারে পড়া গেল না (তখন [sheets] খালি)।
  final String? fatalMessage;

  bool get isOk => fatalMessage == null;

  /// প্রথম যে শিটে এই ধরনের কলাম পাওয়া যায় সেটিই ধরা হয়।
  ParsedSheet? firstOf(SheetKind kind) {
    for (final s in sheets) {
      if (s.kind == kind) return s;
    }
    return null;
  }

  /// এই ধরনের সব শিট (একাধিক থাকলে)।
  List<ParsedSheet> allOf(SheetKind kind) =>
      sheets.where((s) => s.kind == kind).toList();

  /// সব শিটের রো-সংখ্যার যোগ।
  int get totalRows => sheets.fold(0, (sum, s) => sum + s.rows.length);

  /// ফ্যাটাল-সমস্যা (ত্রুটি) মোট সংখ্যা।
  int get totalErrors => sheets.fold(0, (sum, s) => sum + s.errorCount);

  /// সতর্কতা মোট সংখ্যা।
  int get totalWarnings => sheets.fold(0, (sum, s) => sum + s.warningCount);
}

/// মাস্টার-ফাইল পার্সার — **প্রথমে ড্রাই-রান** (কিছু লেখে না), তারপর আলাদা
/// ধাপে বসানো হয়। ফলে ভুল ফাইল দিলে কোনো ক্ষতি হয় না।
class MasterFileParser {
  MasterFileParser._();

  /// xlsx বাইট → সব শিটের পার্স-ফলাফল।
  ///
  /// ব্যর্থতা ফাইলের বদলে **ফ্যাটাল নয়**: কোনো শিট না চিনলেও বাকিগুলো
  /// পড়া হয়, আর `fatalMessage`-এ কারণটি থাকে (UI-তে দেখাতে)।
  static MasterParseResult parse(List<int> bytes) {
    final Excel excel;
    try {
      excel = Excel.decodeBytes(bytes);
    } catch (e) {
      return const MasterParseResult(
        sheets: [],
        fatalMessage: 'ফাইলটি পড়া যায়নি — শুধু .xlsx (Excel) ফাইল দিন',
      );
    }

    final out = <ParsedSheet>[];
    final seenKinds = <SheetKind>{};

    for (final entry in excel.tables.entries) {
      final sheet = entry.value;
      final rows = sheet.rows;
      if (rows.isEmpty) continue;
      final headerRow = rows.first;
      final headers = <String>[
        for (var c = 0; c < headerRow.length; c++)
          headerRow[c]?.value?.toString() ?? '',
      ];
      if (headers.every((h) => h.trim().isEmpty)) continue;

      // শিট-সংজ্ঞা খোঁজা — প্রতিটি ধরনের জন্য; **সবচেয়ে ভালো মিল** জেতে
      SheetKind? kind;
      HeaderMatch? match;
      for (final candidate in _allDefs) {
        final k = _kindOf(candidate);
        // একই ধরনের দ্বিতীয় শিট এড়াই (প্রথমটিই ধরা হয়)
        if (seenKinds.contains(k)) continue;
        final m = matchSheet(entry.key, headers, candidate);
        if (m == null) continue;
        // বাধ্যতামূলক কলাম না থাকলে এটি ওই ধরনের শিটই নয় — যেমন `Teachers`
        // শিটে CLASS_NAME আছে কিন্তু `dakhila` নেই ⇒ এটি ছাত্র-তালিকা নয়।
        if (!m.isUsable) continue;
        // একাধিক সংজ্ঞা মিললে যেটিতে বেশি কলাম মিলেছে সেটিই সঠিক ধরন
        // (Classes আর Teachers — দুইটিতেই CLASS_NAME থাকে)।
        if (match == null ||
            m.fieldToColumn.length > match.fieldToColumn.length) {
          kind = k;
          match = m;
        }
      }
      if (kind == null || match == null) {
        out.add(ParsedSheet(
          sheetName: entry.key,
          kind: SheetKind.unknown,
          rows: const [],
          issues: const [
            RowIssue(rowNumber: 1, message: 'শিটটি চেনা হয়নি — বাদ দেওয়া হয়েছে'),
          ],
          unknownHeaders: const [],
        ));
        continue;
      }
      seenKinds.add(kind);
      out.add(_parseSheet(entry.key, kind, headers, rows, match));
    }

    if (out.isEmpty) {
      return const MasterParseResult(
        sheets: [],
        fatalMessage: 'ফাইলে কোনো তথ্য পাওয়া যায়নি',
      );
    }
    return MasterParseResult(sheets: out);
  }

  static const List<SheetDef> _allDefs = [
    InstituteSheet.def,
    StudentsSheet.def,
    TeachersSheet.def,
    StaffSheet.def,
    ClassesSheet.def,
  ];

  static SheetKind _kindOf(SheetDef def) {
    if (identical(def, InstituteSheet.def)) return SheetKind.institute;
    if (identical(def, ClassesSheet.def)) return SheetKind.classes;
    if (identical(def, StudentsSheet.def)) return SheetKind.students;
    if (identical(def, TeachersSheet.def)) return SheetKind.teachers;
    if (identical(def, StaffSheet.def)) return SheetKind.staff;
    return SheetKind.unknown;
  }

  static ParsedSheet _parseSheet(
    String sheetName,
    SheetKind kind,
    List<String> headers,
    List<dynamic> rows,
    HeaderMatch match,
  ) {
    final parsed = <Map<String, dynamic>>[];
    final issues = <RowIssue>[];

    for (var r = 1; r < rows.length; r++) {
      final row = rows[r];
      String? cellAt(int col) {
        if (col >= row.length) return null;
        final v = row[col]?.value;
        if (v == null) return null;
        final t = v.toString().trim();
        return t.isEmpty ? null : t;
      }

      final map = <String, dynamic>{};
      var anyValue = false;
      match.fieldToColumn.forEach((key, col) {
        final v = cellAt(col);
        if (v != null) {
          map[key] = v;
          anyValue = true;
        }
      });
      if (!anyValue) continue; // সম্পূর্ণ খালি রো

      final rowNumber = r + 1; // হেডার লাইন ১ হওয়ায়
      if (kind == SheetKind.students) {
        final res = validateStudentRow(map, rowNumber);
        if (!res.isValid) {
          issues.addAll(res.issues);
          continue; // ভুল রো বসবে না
        }
        issues.addAll(res.issues.where((i) => i.severity == IssueSeverity.warning));
      }
      parsed.add(map);
    }

    return ParsedSheet(
      sheetName: sheetName,
      kind: kind,
      rows: parsed,
      issues: issues,
      unknownHeaders: match.unknownHeaders,
    );
  }
}
