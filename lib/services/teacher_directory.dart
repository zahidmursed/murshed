import 'package:excel/excel.dart';

import '../models/teacher.dart';
import '../utils/contact_helper.dart';

/// শিক্ষক-তালিকার লজিক — bundled `assets/Negran_Teacher_Name.xlsx`
/// (Sheet: "Teacher Name") পার্স + ছাত্রের ক্লাস+ফরিক মিলিয়ে শিক্ষক খোঁজা।
///
/// ডেটা-সোর্স এখন DB-র `teachers` টেবিল (স্তর ৪ — অ্যাপে সম্পাদনাযোগ্য);
/// এই ক্লাসে শুধু pure ফাংশন — পার্স, নরমালাইজ, ম্যাচ।
class TeacherDirectory {
  TeacherDirectory._();

  /// বান্ডেল করা সিড-ফাইল — DB-র teachers টেবিল প্রথমবার চালু/আপগ্রেডে
  /// খালি থাকলে এখান থেকে ভরা হয় (DB helper ব্যবহার করে)।
  static const String assetPath = 'assets/Negran_Teacher_Name.xlsx';

  /// প্রাতিষ্ঠানিক স্টাফ-তথ্যের সিড (`Teacher_info.xlsx`) — Sheet1-এ UID_NO,
  /// DEPT_NAME_B, DESIG_NAME_B, EMP_NAME, EMP_NAME_B, MOBILE_NO আছে।
  /// [assetPath]-এর ক্লাস-শিক্ষকদের সাথে **মোবাইল (পরে নাম) মিলিয়ে** যুক্ত হয়;
  /// মেলেনি এমন স্টাফ (মুহতামিম/নাযেম/কর্মচারী) আলাদা রো হিসেবে বসে।
  static const String infoAssetPath = 'assets/Teacher_info.xlsx';

  /// হেডার → ফিল্ড (case-insensitive; স্পেস→আন্ডারস্কোর করা হয়)।
  static const Map<String, String> _headerMap = {
    'CLASS_NAME': 'CLASS_NAME',
    'FORIK_NAME': 'FORIK_NAME',
    'FORIK': 'FORIK_NAME',
    'FORIK_NO': 'FORIK_NAME',
    'TEACHER_NAME_B': 'TEACHER_NAME_B',
    'TEACHER_NAME_BANGLA': 'TEACHER_NAME_B',
    'TEACHER_NAME': 'TEACHER_NAME',
    'TEACHER': 'TEACHER_NAME',
    'MOBILE_NO': 'MOBILE_NO',
    'MOBILE': 'MOBILE_NO',
    'PHONE': 'MOBILE_NO',
    'PHONE_NO': 'MOBILE_NO',
    'UID': 'UID_NO',
    'UID_NO': 'UID_NO',
    'DEPARTMENT': 'DEPARTMENT',
    'DEPT': 'DEPARTMENT',
    'DEPT_NAME_B': 'DEPARTMENT',
    'DESIGNATION': 'DESIGNATION',
    'DESIG': 'DESIGNATION',
    'DESIG_NAME_B': 'DESIGNATION',
    // প্রাতিষ্ঠানিক তথ্য-শিটের (Teacher_info.xlsx) নাম-কলাম
    'EMP_NAME': 'TEACHER_NAME',
    'EMP_NAME_B': 'TEACHER_NAME_B',
    'EMPLOYEE_NAME': 'TEACHER_NAME',
    'EMP_SL': 'EMP_SL',
  };

  /// **S3 — মাস্টার-ফাইলের `Teachers`/`Staff` শিটের রো → [TeacherInfo]**।
  ///
  /// কী-নাম আসে `lib/import/master_sheet_defs.dart`-এর শিট-সংজ্ঞা (snake_case)
  /// থেকে — এখানে কোনো হেডার-নাম guess করা হয় না (তাই ভুল ম্যাপিংয়ের সুযোগ নেই)।
  ///
  /// * [staffSheet] `false` → ক্লাস-শিট: `class_name` · `forik` · নাম/মোবাইল/UID/বিভাগ/পদবি
  /// * [staffSheet] `true` → স্টাফ-শিট: ক্লাস/ফরিক নেই, তাই স্কিমা মেনে
  ///   `class_name` ঘরে **বিভাগ** ও `forik` ঘরে **UID** বসে
  ///   (`parseInfoFromBytes`-এর সঙ্গে হুবহু এক নীতি)।
  static List<TeacherInfo> fromMasterRows(
    Iterable<Map<String, dynamic>> rows, {
    bool staffSheet = false,
  }) {
    final out = <TeacherInfo>[];
    for (final r in rows) {
      String s(String k) => normText((r[k] ?? '').toString());
      // স্টাফ-শিটে নাম আসে `staff_name` ঘরে, ক্লাস-শিটে `name_bn`-এ
      final nameBn = s('name_bn').isEmpty ? s('staff_name') : s('name_bn');
      final nameEn = s('name_en');
      final mobile = normMobile(s('mobile'));
      final uid = int.tryParse(s('uid'));
      final dept = s('department');
      final desig = s('designation');

      if (staffSheet) {
        if (nameBn.isEmpty && nameEn.isEmpty) continue; // নামহীন রো নয়
        out.add(TeacherInfo(
          className: dept.isEmpty ? 'স্টাফ' : dept,
          forik: uid == null ? '' : '$uid',
          nameBn: nameBn,
          nameEn: nameEn,
          mobile: mobile,
          uid: uid,
          department: dept,
          designation: desig,
        ));
      } else {
        final className = s('class_name');
        if (className.isEmpty) continue; // বাধ্যতামূলক (পার্সারেও ছাঁকা)
        out.add(TeacherInfo(
          className: className,
          forik: s('forik'),
          nameBn: nameBn,
          nameEn: nameEn,
          mobile: mobile,
          uid: uid,
          department: dept,
          designation: desig,
        ));
      }
    }
    return out;
  }

  /// টেক্সট নরমালাইজ — একাধিক স্পেস/ট্যাব → এক স্পেস + trim
  /// ("বোর্ড-  জানুয়ারী" → "বোর্ড- জানুয়ারী")।
  static String normText(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

  /// মোবাইল নরমালাইজ — [ContactHelper.normalizeLocalMobile] দিয়ে; অসম্পূর্ণ
  /// (<১০ ডিজিট) হলে খালি (কল/হোয়াটসঅ্যাপ বাটন লুকাবে)।
  static String normMobile(String raw) {
    final digits = ContactHelper.normalizeLocalMobile(raw);
    return digits.length >= 10 ? digits : '';
  }

  /// xlsx bytes → TeacherInfo তালিকা। প্রথম যে শিটে CLASS_NAME কলাম
  /// পাওয়া যায় সেটাই ডেটা ধরা হয় (ExcelParser-এর মতো)।
  static List<TeacherInfo> parseFromBytes(List<int> bytes) {
    final excel = Excel.decodeBytes(bytes);
    for (final sheet in excel.tables.values) {
      final rows = sheet.rows;
      if (rows.isEmpty) continue;

      final header = rows.first;
      final col = <int, String>{};
      for (var c = 0; c < header.length; c++) {
        final raw = header[c]?.value?.toString().trim() ?? '';
        final key = raw.toUpperCase().replaceAll(' ', '_');
        final mapped = _headerMap[key];
        if (mapped != null) col[c] = mapped;
      }
      final classCol = col.entries
          .firstWhere((e) => e.value == 'CLASS_NAME', orElse: () => const MapEntry(-1, ''))
          .key;
      if (classCol < 0) continue;

      final out = <TeacherInfo>[];
      for (var r = 1; r < rows.length; r++) {
        final row = rows[r];
        String cell(String? field) {
          if (field == null) return '';
          final c = col.entries
              .firstWhere((e) => e.value == field, orElse: () => const MapEntry(-1, ''))
              .key;
          if (c < 0 || c >= row.length) return '';
          final v = row[c]?.value;
          return v == null ? '' : v.toString();
        }

        final className = normText(cell('CLASS_NAME'));
        final nameBn = normText(cell('TEACHER_NAME_B'));
        final nameEn = normText(cell('TEACHER_NAME'));
        if (className.isEmpty || (nameBn.isEmpty && nameEn.isEmpty)) {
          continue; // খালি/অসম্পূর্ণ রো স্কিপ
        }
        final uidStr = normText(cell('UID_NO'));
        final uid = int.tryParse(uidStr);
        final department = normText(cell('DEPARTMENT'));
        final designation = normText(cell('DESIGNATION'));

        out.add(TeacherInfo(
          uid: uid,
          className: className,
          forik: normText(cell('FORIK_NAME')),
          nameBn: nameBn,
          nameEn: nameEn,
          mobile: normMobile(cell('MOBILE_NO')),
          department: department,
          designation: designation,
        ));
      }
      if (out.isNotEmpty) return out;
    }
    return const <TeacherInfo>[];
  }

  // ------------------------------------------- প্রাতিষ্ঠানিক স্টাফ (UID) ---

  /// `assets/Teacher_info.xlsx` bytes → স্টাফ-তালিকা।
  ///
  /// ওই শিটে CLASS_NAME/FORIK নেই (ওটা কারিকুলাম-ক্লাসের তালিকা নয়) — তাই
  /// `class_name` ঘরে **বিভাগ** (DEPT_NAME_B) আর `forik` ঘরে **UID** বসানো হয়;
  /// এতে (class_name, forik) natural key অনন্য থাকে ও লিস্টে স্টাফরা
  /// বিভাগ-অনুযায়ী পাশাপাশি দেখায়। CLASS_NAME-কলামওয়ালা শিট এড়িয়ে যাওয়া হয়
  /// ([parseFromBytes] ওই ফরম্যাটের)।
  static List<TeacherInfo> parseInfoFromBytes(List<int> bytes) {
    final excel = Excel.decodeBytes(bytes);
    for (final sheet in excel.tables.values) {
      final rows = sheet.rows;
      if (rows.isEmpty) continue;

      final header = rows.first;
      final col = <int, String>{};
      for (var c = 0; c < header.length; c++) {
        final raw = header[c]?.value?.toString().trim() ?? '';
        final key = raw.toUpperCase().replaceAll(' ', '_');
        final mapped = _headerMap[key];
        if (mapped != null) col[c] = mapped;
      }
      final values = col.values.toSet();
      // ক্লাস-তালিকার শিট (CLASS_NAME আছে) = parseFromBytes-এর কাজ
      if (values.contains('CLASS_NAME')) continue;
      if (!values.contains('UID_NO') && !values.contains('TEACHER_NAME')) {
        continue; // স্টাফ-শিটও নয়
      }

      String cellOf(List<dynamic> row, String field) {
        final c = col.entries
            .firstWhere((e) => e.value == field,
                orElse: () => const MapEntry(-1, ''))
            .key;
        if (c < 0 || c >= row.length) return '';
        final v = row[c]?.value;
        return v == null ? '' : v.toString();
      }

      final out = <TeacherInfo>[];
      for (var r = 1; r < rows.length; r++) {
        final row = rows[r];
        final nameBn = normText(cellOf(row, 'TEACHER_NAME_B'));
        final nameEn = normText(cellOf(row, 'TEACHER_NAME'));
        if (nameBn.isEmpty && nameEn.isEmpty) continue; // খালি রো স্কিপ
        final department = normText(cellOf(row, 'DEPARTMENT'));
        final staffSl = normText(cellOf(row, 'EMP_SL'));
        final uid = int.tryParse(normText(cellOf(row, 'UID_NO')));
        out.add(TeacherInfo(
          uid: uid,
          className: department.isEmpty ? 'স্টাফ' : department,
          // forik = UID (স্টাফ-আইডি); UID না থাকলে EMP_SL
          forik: uid != null
              ? '$uid'
              : (staffSl.isEmpty ? '' : 'S$staffSl'),
          nameBn: nameBn,
          nameEn: nameEn,
          mobile: normMobile(cellOf(row, 'MOBILE_NO')),
          department: department,
          designation: normText(cellOf(row, 'DESIGNATION')),
        ));
      }
      if (out.isNotEmpty) return out;
    }
    return const <TeacherInfo>[];
  }

  /// ক্লাস-তালিকা + স্টাফ-তথ্য জোড়া দেয়:
  ///
  /// * স্টাফ-রো যদি কোনো শিক্ষকের **একই মোবাইল** (না পেলে একই নাম) হয় →
  ///   ওই রো-তেই শুধু `uid`/`department`/`designation` বসে (ডুপ্লিকেট হয় না)।
  /// * না মিললে স্টাফ-রো নতুন এন্ট্রি হিসেবে যোগ হয় (বিভাগ + UID কী)।
  ///
  /// নাম-মিল শুধু তখনই ধরা হয় যখন নামটি স্টাফ-তালিকায় অনন্য (একই নামের দুজন
  /// থাকলে ভুল ব্যক্তিকে UID বসানো ঠেকাতে)।
  static List<TeacherInfo> mergeStaff(
    List<TeacherInfo> teachers,
    List<TeacherInfo> staff,
  ) {
    String nameKey(String s) => normText(s).toLowerCase();
    String tag(TeacherInfo t) => '${t.className}\u0001${t.forik}';

    // নাম → ইনডেক্স; একই নাম একাধিকবার থাকলে অচল (ambiguous) চিহ্ন
    final byName = <String, int>{};
    final ambiguous = <String>{};
    for (var i = 0; i < teachers.length; i++) {
      for (final n in [nameKey(teachers[i].nameEn), nameKey(teachers[i].nameBn)]) {
        if (n.isEmpty) continue;
        if (byName.containsKey(n)) {
          ambiguous.add(n);
        } else {
          byName[n] = i;
        }
      }
    }

    final out = List<TeacherInfo>.of(teachers);
    final byMobile = <String, int>{};
    for (var i = 0; i < out.length; i++) {
      final m = normMobile(out[i].mobile);
      if (m.isNotEmpty) byMobile.putIfAbsent(m, () => i);
    }
    final seenKeys = out.map(tag).toSet();

    for (final s in staff) {
      final m = normMobile(s.mobile);
      int? idx = m.isEmpty ? null : byMobile[m];
      idx ??= () {
        for (final n in [nameKey(s.nameEn), nameKey(s.nameBn)]) {
          if (n.isEmpty || ambiguous.contains(n)) continue;
          final hit = byName[n];
          if (hit != null) return hit;
        }
        return null;
      }();

      if (idx != null) {
        // পরিচিত শিক্ষক — শুধু প্রাতিষ্ঠানিক তথ্য যোগ/হালনাগাদ
        out[idx] = out[idx].copyWith(
          uid: s.uid,
          department: s.department.isEmpty ? null : s.department,
          designation: s.designation.isEmpty ? null : s.designation,
        );
        continue;
      }

      // অজানা স্টাফ — বিভাগ-কী দিয়ে নতুন রো (একই কী আগে থাকলে স্কিপ)
      if (!seenKeys.add(tag(s))) continue;
      out.add(s);
    }
    return out;
  }

  /// ছাত্রের ক্লাস+ফরিক দিয়ে দায়িত্বপ্রাপ্ত শিক্ষক।
  /// ১) ক্লাস+ফরিক exact → ২) ক্লাসের ফরিক-উদাসীন এন্ট্রি → ৩) null।
  static TeacherInfo? find(
      List<TeacherInfo>? teachers, String className, String forikNo) {
    if (teachers == null || teachers.isEmpty) return null;
    final cls = normText(className);
    if (cls.isEmpty) return null;
    final forik = normText(forikNo);
    TeacherInfo? classLevel;
    for (final t in teachers) {
      if (t.className != cls) continue;
      if (t.forik.isEmpty) {
        classLevel ??= t;
      } else if (forik.isNotEmpty && _sameForik(t.forik, forik)) {
        return t; // ফরিক-নির্দিষ্ট ম্যাচ — সর্বোচ্চ অগ্রাধিকার
      }
    }
    return classLevel;
  }

  static bool _sameForik(String a, String b) {
    if (a == b) return true;
    final na = int.tryParse(a);
    final nb = int.tryParse(b);
    return na != null && nb != null && na == nb; // "01" ও "1" এক
  }
}
