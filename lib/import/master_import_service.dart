/// মাস্টার-ফাইল ইমপোর্টের **পুরো ধাপ** — ড্রাই-রান থেকে বসানো পর্যন্ত।
///
/// নিরাপত্তা-নিয়ম (পর্ব ০):
/// 1. আগে **শুধু পড়া** হয় (dry-run) — কিছু লেখা হয় না;
/// 2. ব্যবহারকারী রিপোর্ট দেখে "হ্যাঁ" বলার পরেই এক ট্রানজ্যাকশনে বসানো হয়;
/// 3. ছবি/ডকুমেন্ট কখনোই মোছে না (`replaceAllStudents`-এর মতোই)।
library;

import 'dart:isolate';

import '../db/database_helper.dart';
import '../models/student.dart';
import '../models/teacher.dart';
import '../services/teacher_directory.dart';
import 'master_file_parser.dart';
import '../utils/task_controller.dart';

class MasterImportService {
  MasterImportService._();

  /// ফাইলের বাইট → ড্রাই-রান ফলাফল (কিছু লেখে না)।
  ///
  /// ভারী পার্সিং আলাদা isolate-এ — UI freeze হবে না। `task` দিলে পার্সের ঠিক
  /// আগে ক্যানসেল-সুযোগ মেলে (isolate-চলাকালীন মাঝপথে থামানো যায় না)।
  static Future<MasterParseResult> dryRun(List<int> bytes,
      {TaskController? task}) async {
    task?.checkpoint();
    final result = await Isolate.run(() => MasterFileParser.parse(bytes));
    task?.progress(1, total: 1);
    return result;
  }

  /// ড্রাই-রান ফলাফল → DB-তে বসানো (এক ট্রানজ্যাকশনে)।
  ///
  /// ফাইলে যা পাওয়া যায়নি সেটা **অক্ষত থাকে**:
  /// * `Students` শিট না থাকলে বর্তমান ছাত্র-তালিকা মুছে না (return 0)
  /// * `Classes` শিট না থাকলে `class_defs` অক্ষত থাকে
  static Future<MasterApplyReport> apply(MasterParseResult result,
      {TaskController? task}) async {
    final db = DatabaseHelper.instance;
    final students = result.firstOf(SheetKind.students);
    final classes = result.firstOf(SheetKind.classes);
    final institute = result.firstOf(SheetKind.institute);
    final teachersSheet = result.firstOf(SheetKind.teachers); // S3
    final staffSheet = result.firstOf(SheetKind.staff); // S3

    if (students == null &&
        classes == null &&
        institute == null &&
        teachersSheet == null &&
        staffSheet == null) {
      return const MasterApplyReport(
        applied: false,
        message: 'ফাইলে কোনো পরিচিত শিট পাওয়া যায়নি',
      );
    }
    task?.setTotal(5);

    // প্রতিষ্ঠান-পরিচয়: key/value জোড়া
    var profileWrites = 0;
    if (institute != null) {
      final pairs = <String, String>{};
      for (final row in institute.rows) {
        final k = (row['key'] ?? '').toString().trim();
        final v = (row['value'] ?? '').toString().trim();
        if (k.isEmpty || v.isEmpty) continue;
        pairs[k] = v;
      }
      if (pairs.isNotEmpty) {
        await db.setInstituteProfile(pairs);
        profileWrites = pairs.length;
      }
    }
    task?.progress(1);

    // ক্লাস-সংজ্ঞা
    var classCount = 0;
    if (classes != null && classes.rows.isNotEmpty) {
      classCount = await db.saveClassDefs(classes.rows);
    }
    task?.progress(2);

    // ছাত্র-তালিকা — ফাইলে না থাকলে ডেটা অক্ষত
    var studentCount = 0;
    var collisions = 0;
    if (students != null && students.rows.isNotEmpty) {
      // S6: ছাত্র-তালিকা বদলানো সবচেয়ে বড় ধাপ — লেখার ঠিক আগে শেষ ক্যানসেল,
      // তারপর `committing` (এর পরে আর বাতিল নয়)।
      task?.checkpoint();
      task?.committing(label: 'ছাত্র-তালিকা লেখা হচ্ছে...');
      final maps = _toUpperKeys(students.rows)
          .map((j) => Student.fromJson(j).toMap())
          .toList();
      final report = await db.replaceAllStudents(maps);
      studentCount = report.imported;
      collisions = report.collisions.length;
    }
    task?.progress(3);

    // ৩) শিক্ষক/স্টাফ ডিরেক্টরি (S3) — এক্সেলের `Teachers`/`Staff` শিট থেকে।
    //    ⚠️ ছবি/ডকের কলাম ছোঁয়া হয় না (ডাক্তার-আপলোড করা ছবি অটুট থাকে)।
    var teachersInserted = 0;
    var teachersUpdated = 0;
    final hasTeachers = teachersSheet != null && teachersSheet.rows.isNotEmpty;
    final hasStaff = staffSheet != null && staffSheet.rows.isNotEmpty;
    if (hasTeachers || hasStaff) {
      final list = <TeacherInfo>[
        if (hasTeachers)
          ...TeacherDirectory.fromMasterRows(teachersSheet.rows),
        if (hasStaff)
          ...TeacherDirectory.fromMasterRows(staffSheet.rows, staffSheet: true),
      ];
      if (list.isNotEmpty) {
        final r = await db.upsertTeacherDirectory(list, task: task);
        teachersInserted = r.inserted;
        teachersUpdated = r.updated;
      }
    }
    task?.progress(4);

    await db.markOnboarded(DataSource.imported);
    task?.progress(5);

    final teacherTouched = teachersInserted + teachersUpdated;
    return MasterApplyReport(
      applied: true,
      students: studentCount,
      classes: classCount,
      instituteFields: profileWrites,
      collisions: collisions,
      teachersInserted: teachersInserted,
      teachersUpdated: teachersUpdated,
      message: students == null
          ? (teacherTouched > 0
              ? 'শিক্ষক/স্টাফ: $teachersInserted নতুন · $teachersUpdated হালনাগাদ '
                  '(ছাত্র-তালিকা ফাইলে ছিল না)'
              : 'ক্লাস/প্রতিষ্ঠানের তথ্য সংরক্ষিত হয়েছে (ছাত্র-তালিকা ফাইলে ছিল না)')
          : '$studentCount জন ছাত্র সংরক্ষিত হয়েছে'
              '${teacherTouched > 0 ? ' · শিক্ষক/স্টাফ: $teachersInserted নতুন, $teachersUpdated হালনাগাদ' : ''}',
    );
  }

  /// ফাইলের `snake_case` মান → `Student.fromJson`-এর প্রত্যাশিত বড় হাতের কী।
  static List<Map<String, dynamic>> _toUpperKeys(
      List<Map<String, dynamic>> rows) {
    return rows.map((r) {
      final out = <String, dynamic>{};
      r.forEach((k, v) => out[k.toUpperCase()] = v);
      return out;
    }).toList();
  }
}

/// ইমপোর্ট বসানোর ফলাফল।
class MasterApplyReport {
  const MasterApplyReport({
    required this.applied,
    required this.message,
    this.students = 0,
    this.classes = 0,
    this.instituteFields = 0,
    this.collisions = 0,
    this.teachersInserted = 0,
    this.teachersUpdated = 0,
  });

  /// ফাইলে কিছু পাওয়া গিয়েছিল কি না।
  final bool applied;
  final String message;
  final int students;
  final int classes;

  /// কতটি প্রতিষ্ঠান-পরিচয়ের কী লেখা হলো।
  final int instituteFields;

  /// দাখিলা একই কিন্তু বছর-ভিন্ন — নতুন ছবি দেওয়া দরকার (বিস্তারিত UI-তে)।
  final int collisions;

  /// S3: নতুন যোগ হওয়া শিক্ষক/স্টাফ।
  final int teachersInserted;

  /// S3: হালনাগাদ হওয়া শিক্ষক/স্টাফ (ছবি অটুট রেখে)।
  final int teachersUpdated;

  /// S3: শিক্ষক/স্টাফ মোট কতজনের তথ্য ছোঁয়া হলো।
  int get teachers => teachersInserted + teachersUpdated;
}


