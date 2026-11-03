import 'package:jamiatussunnah_apps/models/teacher.dart';
import 'package:jamiatussunnah_apps/services/teacher_directory.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';

/// ইন-মেমোরি শিক্ষক-এক্সেল: ফরিক-নির্দিষ্ট + ক্লাস-লেভেল + নরমালাইজ কেস।
List<int> _teacherXlsx() {
  final excel = Excel.createExcel(); // ডিফল্ট 'Sheet1' খালি থাকবে
  final sheet = excel['Teacher Name'];
  sheet.appendRow([
    TextCellValue('SL'),
    TextCellValue('CLASS_NAME'),
    TextCellValue('FORIK_NAME'),
    TextCellValue('TEACHER_NAME_B'),
    TextCellValue('TEACHER_NAME'),
    TextCellValue('MOBILE_NO'),
  ]);
  sheet.appendRow([
    const IntCellValue(1),
    TextCellValue('হিফয সবকী'),
    TextCellValue('1'),
    TextCellValue('মাওঃ আ'),
    TextCellValue('A'),
    TextCellValue('01711 000001'), // স্পেসসহ → 01711000001
  ]);
  sheet.appendRow([
    const IntCellValue(2),
    TextCellValue('হিফয সবকী'),
    TextCellValue('2'),
    TextCellValue('মাওঃ ব'),
    TextCellValue('B'),
    TextCellValue('1745682855'), // leading 0 নেই → 01745682855
  ]);
  sheet.appendRow([
    const IntCellValue(3),
    TextCellValue('ইফতা'),
    TextCellValue(''), // ফরিক-উদাসীন (পুরো ক্লাস)
    TextCellValue('মাওঃ ক'),
    TextCellValue('C'),
    TextCellValue('01913 379742'),
  ]);
  sheet.appendRow([
    const IntCellValue(4),
    TextCellValue('বোর্ড-  জানুয়ারী'), // ডাবল স্পেস → normalize হবে
    TextCellValue(''),
    TextCellValue('মাওঃ ঘ'),
    TextCellValue('D'),
    const IntCellValue(0), // মোবাইল নেই
  ]);
  return excel.encode()!;
}

/// ইন-মেমোরি স্টাফ-শিট — `Teacher_info.xlsx`-এর মতো হেডার (CLASS_NAME নেই)।
List<int> _infoXlsx() {
  final excel = Excel.createExcel();
  final sheet = excel['Sheet1'];
  sheet.appendRow([
    TextCellValue('DEPT_NAME_B'),
    TextCellValue('EMP_SL'),
    TextCellValue('UID_NO'),
    TextCellValue('DESIG_NAME_B'),
    TextCellValue('EMP_NAME'),
    TextCellValue('EMP_NAME_B'),
    TextCellValue('MOBILE_NO'),
  ]);
  // ঢাকা ১: ইতোমধ্যে থাকা শিক্ষকের সাথে মোবাইল মিলবে (নতুন রো নয়)
  sheet.appendRow([
    TextCellValue('কিতাব বিভাগ'),
    const IntCellValue(1),
    const IntCellValue(3),
    TextCellValue('মুহাদ্দিস'),
    TextCellValue('C'),
    TextCellValue('মাওঃ ক'),
    TextCellValue('01913 379742'),
  ]);
  // ঢাকা ২: ক্লাস-তালিকায় নেই — নতুন বিভাগ-রো (class=বিভাগ, forik=UID)
  sheet.appendRow([
    TextCellValue('বাংলা বিভাগ'),
    const IntCellValue(2),
    const IntCellValue(42),
    TextCellValue('শিক্ষক'),
    TextCellValue('Sekandar Shah'),
    TextCellValue('শাহ সেকান্দার'),
    TextCellValue('01700 000042'),
  ]);
  return excel.encode()!;
}

void main() {
  test('parses rows, skips empty default sheet, normalizes mobile', () {
    final teachers = TeacherDirectory.parseFromBytes(_teacherXlsx());
    expect(teachers.length, 4);
    expect(teachers[0].className, 'হিফয সবকী');
    expect(teachers[0].forik, '1');
    expect(teachers[0].mobile, '01711000001'); // স্পেস বাদ
    expect(teachers[1].mobile, '01745682855'); // leading 0 যোগ
    expect(teachers[3].className, 'বোর্ড- জানুয়ারী'); // ডাবল-স্পেস collapse
    expect(teachers[3].mobile, ''); // মোবাইল না থাকলে খালি
    expect(teachers[3].displayName, 'মাওঃ ঘ');
  });

  test('find: exact forik match wins', () {
    final teachers = TeacherDirectory.parseFromBytes(_teacherXlsx());
    final t = TeacherDirectory.find(teachers, 'হিফয সবকী', '2');
    expect(t, isNotNull);
    expect(t!.nameBn, 'মাওঃ ব');
  });

  test('find: forik numeric equivalence ("02" == "2")', () {
    final teachers = TeacherDirectory.parseFromBytes(_teacherXlsx());
    final t = TeacherDirectory.find(teachers, 'হিফয সবকী', '02');
    expect(t!.nameBn, 'মাওঃ ব');
  });

  test('find: falls back to class-level (FORIK খালি) entry', () {
    final teachers = TeacherDirectory.parseFromBytes(_teacherXlsx());
    final t = TeacherDirectory.find(teachers, 'ইফতা', '5');
    expect(t!.nameBn, 'মাওঃ ক');
    // ফরিক খালি হলেও ক্লাস-লেভেল শিক্ষকই আসবে
    expect(TeacherDirectory.find(teachers, 'ইফতা', '')!.nameBn, 'মাওঃ ক');
  });

  test('find: no match → null (class unknown / forik unknown)', () {
    final teachers = TeacherDirectory.parseFromBytes(_teacherXlsx());
    expect(TeacherDirectory.find(teachers, 'মিশকাত', '1'), isNull);
    // হিফয সবকী-র কোনো ক্লাস-লেভেল রো নেই, আর forik 3-ও নেই
    expect(TeacherDirectory.find(teachers, 'হিফয সবকী', '3'), isNull);
    expect(TeacherDirectory.find(teachers, '', '1'), isNull);
    expect(TeacherDirectory.find(null, 'ইফতা', '1'), isNull);
  });

  test('find: whitespace-normalized class matches ("বোর্ড-  জানুয়ারী")', () {
    final teachers = TeacherDirectory.parseFromBytes(_teacherXlsx());
    final t = TeacherDirectory.find(teachers, 'বোর্ড- জানুয়ারী', '');
    expect(t!.nameBn, 'মাওঃ ঘ');
  });

  // ----------------------------------------- প্রাতিষ্ঠানিক স্টাফ শিট (v18) ---

  test('parseInfoFromBytes: বিভাগ=class, UID=forik, পদবি পড়া হয়', () {
    final staff = TeacherDirectory.parseInfoFromBytes(_infoXlsx());
    expect(staff.length, 2);
    expect(staff[0].uid, 3);
    expect(staff[0].department, 'কিতাব বিভাগ');
    expect(staff[0].className, 'কিতাব বিভাগ'); // class_name ঘরে বিভাগ
    expect(staff[0].forik, '3'); // forik ঘরে UID
    expect(staff[0].designation, 'মুহাদ্দিস');
    expect(staff[0].mobile, '01913379742');
    expect(staff[1].className, 'বাংলা বিভাগ');
    expect(staff[1].forik, '42');
    expect(staff[1].nameBn, 'শাহ সেকান্দার');
  });

  test('parseInfoFromBytes: ক্লাস-শিট (CLASS_NAME আছে) এড়িয়ে যায়', () {
    // Negran ফরম্যাটের শিট স্টাফ-পার্সারে ফাঁকা আসবে (ভুল ব্যাখ্যা নয়)
    expect(TeacherDirectory.parseInfoFromBytes(_teacherXlsx()), isEmpty);
  });

  test('parseFromBytes: স্টাফ-শিট (CLASS_NAME নেই) ফাঁকা — বদল হয় না', () {
    expect(TeacherDirectory.parseFromBytes(_infoXlsx()), isEmpty);
  });

  test('mergeStaff: মোবাইল মিললে হালনাগাদ, না মিললে নতুন বিভাগ-রো', () {
    final teachers = TeacherDirectory.parseFromBytes(_teacherXlsx());
    final staff = TeacherDirectory.parseInfoFromBytes(_infoXlsx());
    final merged = TeacherDirectory.mergeStaff(teachers, staff);

    // ৪ ক্লাস-রো + ১ নতুন স্টাফ-রো (মোবাইল-মিলে যাওয়াটি নতুন রো নয়)
    expect(merged.length, teachers.length + 1);
    final ifta = TeacherDirectory.find(merged, 'ইফতা', '');
    expect(ifta!.uid, 3, reason: 'মোবাইল-মিলে যাওয়া শিক্ষকের UID বসেনি');
    expect(ifta.department, 'কিতাব বিভাগ');
    expect(ifta.designation, 'মুহাদ্দিস');
    expect(ifta.nameBn, 'মাওঃ ক', reason: 'ক্লাস-তালিকার নামই থাকবে');

    final staffRow = merged.firstWhere((t) => t.uid == 42);
    expect(staffRow.className, 'বাংলা বিভাগ');
    expect(staffRow.forik, '42');
    expect(staffRow.designation, 'শিক্ষক');
  });

  test('mergeStaff: একই নামের একাধিক শিক্ষক থাকলে নাম-মিল এড়িয়ে যায়', () {
    const dup = TeacherInfo(
      className: 'ইফতা',
      forik: '',
      nameBn: 'মাওঃ ক',
      nameEn: 'C',
      mobile: '',
    );
    final teachers = [
      dup,
      const TeacherInfo(
        className: 'মিশকাত',
        forik: '',
        nameBn: 'মাওঃ ক',
        nameEn: 'C',
        mobile: '',
      ),
    ];
    // মোবাইল নেই → নাম দিয়ে মিলতে চাইত, কিন্তু নামটি দুই জায়গায় → নতুন রো
    final staff = TeacherDirectory.parseInfoFromBytes(_infoXlsx());
    final merged = TeacherDirectory.mergeStaff(teachers, staff);
    expect(merged.where((t) => t.className == 'ইফতা').single.uid, isNull);
    expect(merged.where((t) => t.className == 'মিশকাত').single.uid, isNull);
    expect(merged.where((t) => t.uid == 3).length, 1); // নতুন স্টাফ-রো
  });

  test('mergeStaff: স্টাফ-তালিকা খালি হলে অপরিবর্তিত ফেরে', () {
    final teachers = TeacherDirectory.parseFromBytes(_teacherXlsx());
    expect(TeacherDirectory.mergeStaff(teachers, const []), hasLength(4));
  });
}
