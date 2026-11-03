/// "এক এক্সেল = এক মাদ্রাসা" মাস্টার-ফাইলের শিট-সংজ্ঞা।
///
/// সব কিছু **ডেটা-ভিত্তিক** — কোডে কোনো মাদ্রাসার ক্লাস/নাম নেই, তাই একই
/// অ্যাপ যেকোনো মাদ্রাসার ফাইল পড়তে পারে।
library;

import 'field_defs.dart';

/// `Institute` / `Settings` শিটের key-value কাঠামো।
class InstituteSheet {
  InstituteSheet._();

  static const SheetDef def = SheetDef(
    names: ['Institute', 'Settings', 'Madrasa', 'প্রতিষ্ঠান', 'সেটিংস'],
    keyColumn: null,
    fields: [
      FieldDef(key: 'key', aliases: ['key', 'setting', 'কী', 'নাম'], required: true, label: 'কী'),
      FieldDef(key: 'value', aliases: ['value', 'মান', 'তথ্য'], required: true, label: 'মান'),
    ],
  );
}

/// `Classes` শিট — ক্লাস-সংজ্ঞা ও সাজানোর ক্রম।
class ClassesSheet {
  ClassesSheet._();

  static const SheetDef def = SheetDef(
    names: ['Classes', 'Class', 'ক্লাস', 'ক্লাস তালিকা'],
    keyColumn: null,
    fields: [
      FieldDef(
        key: 'class_name',
        aliases: ['CLASS_NAME', 'class', 'classname', 'ক্লাস', 'ক্লাসের নাম'],
        required: true,
        label: 'ক্লাস',
      ),
      FieldDef(
        key: 'display_name',
        aliases: ['display_name', 'display', 'রিপোর্টের নাম', 'দেখানোর নাম'],
        label: 'রিপোর্টে নাম',
      ),
      FieldDef(
        key: 'level',
        aliases: ['level', 'class_level', 'order', 'sort', 'ক্রম', 'লেভেল', 'ক্রমাঙ্ক'],
        label: 'ক্রম',
      ),
      FieldDef(key: 'is_active', aliases: ['is_active', 'active', 'সক্রিয়'], label: 'সক্রিয়'),
      FieldDef(key: 'sort_hint', aliases: ['sort_hint', 'hint', 'ক্রম_ইঙ্গিত'], label: 'ক্রম-ইঙ্গিত'),
    ],
  );
}

/// `Teachers` শিট — শিক্ষক-তালিকা (ক্লাস-ভিত্তিক; DB-র `teachers` টেবিল)।
///
/// ⚠️ এখানে শিক্ষকের **ছবির কথা নেই** — ছবি ক্যামেরা/ফাইল-আপলোড পথে আসে এবং
/// ইমপোর্টে ছোঁয়া হয় না (`photo_*` কলাম অটুট)।
class TeachersSheet {
  TeachersSheet._();

  static const SheetDef def = SheetDef(
    names: ['Teachers', 'Teacher', 'শিক্ষক', 'শিক্ষক তালিকা'],
    keyColumn: null,
    fields: [
      FieldDef(
        key: 'class_name',
        aliases: ['CLASS_NAME', 'class', 'ক্লাস'],
        required: true,
        label: 'ক্লাস',
      ),
      FieldDef(
        key: 'forik',
        aliases: ['FORIK_NAME', 'FORIK', 'FORIK_NO', 'forik', 'ফরিক'],
        label: 'ফরিক',
      ),
      FieldDef(
        key: 'name_bn',
        aliases: [
          'TEACHER_NAME_B',
          'TEACHER_NAME_BANGLA',
          'EMP_NAME_B',
          'name_bn',
          'নাম (বাংলা)',
          'শিক্ষকের নাম',
        ],
        label: 'নাম (বাংলা)',
      ),
      FieldDef(
        key: 'name_en',
        aliases: [
          'TEACHER_NAME',
          'TEACHER',
          'EMP_NAME',
          'EMPLOYEE_NAME',
          'name_en',
          'নাম (ইংরেজি)',
        ],
        label: 'নাম (ইংরেজি)',
      ),
      FieldDef(
        key: 'mobile',
        aliases: ['MOBILE_NO', 'MOBILE', 'PHONE', 'PHONE_NO', 'মোবাইল'],
        label: 'মোবাইল',
      ),
      FieldDef(key: 'uid', aliases: ['UID', 'UID_NO', 'uid'], label: 'UID'),
      FieldDef(
        key: 'department',
        aliases: ['DEPARTMENT', 'DEPT', 'DEPT_NAME_B', 'বিভাগ'],
        label: 'বিভাগ',
      ),
      FieldDef(
        key: 'designation',
        aliases: ['DESIGNATION', 'DESIG', 'DESIG_NAME_B', 'পদবি'],
        label: 'পদবি',
      ),
    ],
  );
}

/// `Staff` শিট — প্রাতিষ্ঠানিক স্টাফ (মুহতামিম/নাযেম/কর্মচারী)।
///
/// এতে ক্লাস/ফরিক থাকে না — তাই স্কিমা অনুযায়ী `class_name` ঘরে **বিভাগ** আর
/// `forik` ঘরে **UID** বসে (`TeacherDirectory.parseInfoFromBytes`-এর মতোই), ফলে
/// (class_name, forik) natural key অনন্য থাকে ও তালিকায় বিভাগ-ভিত্তিক দেখায়।
class StaffSheet {
  StaffSheet._();

  static const SheetDef def = SheetDef(
    names: ['Staff', 'Employees', 'কর্মচারী', 'স্টাফ'],
    keyColumn: null,
    fields: [
      FieldDef(
        key: 'staff_name',
        aliases: [
          'STAFF_NAME',
          'EMP_NAME',
          'TEACHER_NAME',
          'EMPLOYEE_NAME',
          'name',
          'কর্মচারীর নাম',
          'নাম',
        ],
        required: true,
        label: 'নাম',
      ),
      FieldDef(
        key: 'department',
        aliases: ['DEPARTMENT', 'DEPT', 'DEPT_NAME_B', 'বিভাগ'],
        label: 'বিভাগ',
      ),
      FieldDef(
        key: 'designation',
        aliases: ['DESIGNATION', 'DESIG', 'DESIG_NAME_B', 'পদবি'],
        label: 'পদবি',
      ),
      FieldDef(
        key: 'mobile',
        aliases: ['MOBILE_NO', 'MOBILE', 'PHONE', 'PHONE_NO', 'মোবাইল'],
        label: 'মোবাইল',
      ),
      FieldDef(key: 'uid', aliases: ['UID', 'UID_NO', 'uid'], label: 'UID'),
    ],
  );
}

/// `Students` শিট — ছাত্র-তালিকা (DB-র `students` স্কিমা)।
class StudentsSheet {
  StudentsSheet._();

  static const SheetDef def = SheetDef(
    names: ['Students', 'Student', 'ছাত্র', 'ছাত্র তালিকা'],
    keyColumn: null,
    fields: [
      FieldDef(
        key: 'dakhila',
        aliases: ['DAKHILA', 'dakhila_no', 'id', 'roll', 'দাখিলা', 'দাখিলা নম্বর'],
        required: true,
        label: 'দাখিলা',
      ),
      FieldDef(
        key: 'stu_name',
        aliases: ['STU_NAME', 'name', 'student_name', 'নাম', 'শিক্ষার্থীর নাম'],
        label: 'নাম',
      ),
      FieldDef(
        key: 'class_name',
        aliases: ['CLASS_NAME', 'class', 'ক্লাস'],
        label: 'ক্লাস',
      ),
      FieldDef(key: 'forik_no', aliases: ['FORIK_NO', 'forik', 'ফরিক'], label: 'ফরিক'),
      FieldDef(key: 'father_name', aliases: ['FATHER_NAME', 'father', 'পিতা'], label: 'পিতা'),
      FieldDef(
        key: 'mother_name',
        aliases: ['MOTHER_NAME', 'mother', 'মাতা'],
        label: 'মাতা',
      ),
      FieldDef(
        key: 'guardian_mobile',
        aliases: [
          'GAR_MOB_NO',
          'GUARDIAN_MOBILE',
          'MOBILE',
          'MOBILE_NO',
          'PHONE',
          'অভিভাবকের মোবাইল',
          'মোবাইল',
        ],
        label: 'মোবাইল',
      ),
      FieldDef(
        key: 'dakhila_year',
        aliases: ['DAKHILA_YEAR', 'year', 'দাখিলা বছর'],
        label: 'দাখিলা বছর',
      ),
      FieldDef(
        key: 'class_level',
        aliases: ['CLASS_LEVEL', 'level', 'লেভেল'],
        label: 'লেভেল',
      ),
      FieldDef(key: 'marhala', aliases: ['MARHALA', 'মারহালা'], label: 'মারহালা'),
      FieldDef(
        key: 'exam_year',
        aliases: ['EXAM_YEAR', 'পরীক্ষার বছর'],
        label: 'পরীক্ষার বছর',
      ),
      FieldDef(
        key: 'birth_date',
        aliases: ['BIRTH_DATE', 'DOB', 'জন্ম তারিখ'],
        label: 'জন্ম তারিখ',
      ),
      FieldDef(
        key: 'birth_certificate_no',
        aliases: ['BIRTH_CERTIFICATE_NO', 'BIRTH_CERT_NO', 'ID_BIRTH_NO', 'জন্মসনদ নম্বর'],
        label: 'জন্মসনদ নম্বর',
      ),
      FieldDef(key: 'stu_name_en', aliases: ['STU_NAME_EN', 'name_en', 'নাম (ইংরেজি)'], label: 'নাম (ইংরেজি)'),
      FieldDef(key: 'stu_name_ar', aliases: ['STU_NAME_AR', 'name_ar', 'নাম (আরবি)'], label: 'নাম (আরবি)'),
      FieldDef(key: 'father_name_en', aliases: ['FATHER_NAME_EN', 'পিতা (ইংরেজি)'], label: 'পিতা (ইংরেজি)'),
      FieldDef(key: 'father_name_ar', aliases: ['FATHER_NAME_AR', 'পিতা (আরবি)'], label: 'পিতা (আরবি)'),
      FieldDef(key: 'mother_name_en', aliases: ['MOTHER_NAME_EN', 'মাতা (ইংরেজি)'], label: 'মাতা (ইংরেজি)'),
      FieldDef(key: 'mother_name_ar', aliases: ['MOTHER_NAME_AR', 'মাতা (আরবি)'], label: 'মাতা (আরবি)'),
      FieldDef(key: 'address_vill', aliases: ['PAR_ADD_VILL', 'VILLAGE', 'গ্রাম'], label: 'গ্রাম'),
      FieldDef(key: 'address_po', aliases: ['PAR_ADD_PO', 'POST_OFFICE', 'ডাকঘর'], label: 'ডাকঘর'),
      FieldDef(key: 'address_ps', aliases: ['PAR_ADD_PS', 'THANA', 'থানা'], label: 'থানা'),
      FieldDef(key: 'address_dist', aliases: ['PAR_ADD_DIST', 'DISTRICT', 'জেলা'], label: 'জেলা'),
      FieldDef(key: 'avg_num_month', aliases: ['AVG_NUM_MONTH', 'মাসিক'], label: 'মাসিক'),
      FieldDef(key: 'avg_num_1st', aliases: ['AVG_NUM_1ST', 'প্রথম সাময়িক'], label: 'প্রথম সাময়িক'),
      FieldDef(key: 'avg_num_2nd', aliases: ['AVG_NUM_2ND', 'দ্বিতীয় সাময়িক'], label: 'দ্বিতীয় সাময়িক'),
      FieldDef(key: 'avg_num_final', aliases: ['AVG_NUM_FINAL', 'বার্ষিক'], label: 'বার্ষিক'),
    ],
  );
}
