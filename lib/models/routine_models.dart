/// ক্লাসের সময়-সূচী (রুটিন) মডেল — class_routine_time এবং routine_periods সমন্বিত।
library;

/// সময় স্ট্রিংকে ১২ ঘণ্টা AM/PM ফরম্যাটে রূপান্তর করে (যেমন: 09:00 AM, 02:15 PM)।
String formatTime12h(String timeStr) {
  if (timeStr.isEmpty) return '';
  final trimmed = timeStr.trim();
  if (trimmed.toUpperCase().contains('AM') ||
      trimmed.toUpperCase().contains('PM')) {
    return trimmed;
  }
  try {
    final parts = trimmed.split(':');
    if (parts.length >= 2) {
      int hour = int.parse(parts[0]);
      final minute = int.parse(parts[1]);
      final period = hour >= 12 ? 'PM' : 'AM';
      hour = hour % 12;
      if (hour == 0) hour = 12;
      final hStr = hour.toString().padLeft(2, '0');
      final mStr = minute.toString().padLeft(2, '0');
      return '$hStr:$mStr $period';
    }
  } catch (_) {}
  return trimmed;
}

class RoutinePeriod {
  final int id;
  final int periodNo;
  final String periodName;
  final String startTime;
  final String endTime;
  final bool isBreak;
  final int sortOrder;

  // class_routine_time ফিল্ডসমূহ
  final String routineBell;
  final String routineTimeStart;
  final String routineTimeEnd;
  final int sl;
  final int admissionYear;
  final int madrasaCode;
  final int gender;

  const RoutinePeriod({
    required this.id,
    required this.periodNo,
    required this.periodName,
    required this.startTime,
    required this.endTime,
    required this.isBreak,
    required this.sortOrder,
    this.routineBell = '',
    this.routineTimeStart = '',
    this.routineTimeEnd = '',
    this.sl = 0,
    this.admissionYear = 0,
    this.madrasaCode = 1,
    this.gender = 0,
  });

  String get displayName => routineBell.isNotEmpty ? routineBell : periodName;
  String get displayStartTime =>
      formatTime12h(startTime.isNotEmpty ? startTime : routineTimeStart);
  String get displayEndTime =>
      formatTime12h(endTime.isNotEmpty ? endTime : routineTimeEnd);

  factory RoutinePeriod.fromJson(Map<String, dynamic> json) {
    final bell = '${json['routine_bell'] ?? json['period_name'] ?? ''}';
    final pName = '${json['period_name'] ?? bell}';
    final rStart = '${json['routine_time_start'] ?? json['start_time'] ?? ''}';
    final rEnd = '${json['routine_time_end'] ?? json['end_time'] ?? ''}';
    final pStart = '${json['start_time'] ?? rStart}';
    final pEnd = '${json['end_time'] ?? rEnd}';
    final sl = (json['sl'] as num?)?.toInt() ??
        (json['period_no'] as num?)?.toInt() ??
        (json['sort_order'] as num?)?.toInt() ??
        0;

    return RoutinePeriod(
      id: (json['id'] as num?)?.toInt() ?? 0,
      periodNo: (json['period_no'] as num?)?.toInt() ?? sl,
      periodName: pName,
      startTime: pStart,
      endTime: pEnd,
      isBreak: (json['is_break'] as num?)?.toInt() == 1,
      sortOrder: (json['sort_order'] as num?)?.toInt() ?? sl,
      routineBell: bell,
      routineTimeStart: rStart,
      routineTimeEnd: rEnd,
      sl: sl,
      admissionYear: (json['admissionyear'] as num?)?.toInt() ?? 0,
      madrasaCode: (json['madrasa_code'] as num?)?.toInt() ?? 1,
      gender: (json['gender'] as num?)?.toInt() ?? 0,
    );
  }
}

class ClassRoutineItem {
  final int id;
  final String dayOfWeek; // sat, sun, mon, tue, wed, thu
  final String className;
  final String forikNo;
  final int periodId;
  final String periodName;
  final String startTime;
  final String endTime;
  final bool isBreak;
  final String subjectName;
  final String teacherName;
  final String teacherPhone;
  final String roomNo;
  final String note;

  // class_routine_time ফিল্ডসমূহ
  final String routineBell;
  final String routineTimeStart;
  final String routineTimeEnd;
  final int sl;

  const ClassRoutineItem({
    required this.id,
    required this.dayOfWeek,
    required this.className,
    this.forikNo = '',
    required this.periodId,
    required this.periodName,
    required this.startTime,
    required this.endTime,
    this.isBreak = false,
    required this.subjectName,
    this.teacherName = '',
    this.teacherPhone = '',
    this.roomNo = '',
    this.note = '',
    this.routineBell = '',
    this.routineTimeStart = '',
    this.routineTimeEnd = '',
    this.sl = 0,
  });

  String get displayName => routineBell.isNotEmpty ? routineBell : periodName;
  String get displayStartTime =>
      formatTime12h(startTime.isNotEmpty ? startTime : routineTimeStart);
  String get displayEndTime =>
      formatTime12h(endTime.isNotEmpty ? endTime : routineTimeEnd);

  String get dayName {
    switch (dayOfWeek) {
      case 'sat':
        return 'শনিবার';
      case 'sun':
        return 'রবিবার';
      case 'mon':
        return 'সোমবার';
      case 'tue':
        return 'মঙ্গলবার';
      case 'wed':
        return 'বুধবার';
      case 'thu':
        return 'বৃহস্পতিবার';
      default:
        return dayOfWeek;
    }
  }

  factory ClassRoutineItem.fromJson(Map<String, dynamic> json) {
    final bell = '${json['routine_bell'] ?? json['period_name'] ?? ''}';
    final pName = '${json['period_name'] ?? bell}';
    final rStart = '${json['routine_time_start'] ?? json['start_time'] ?? ''}';
    final rEnd = '${json['routine_time_end'] ?? json['end_time'] ?? ''}';
    final pStart = '${json['start_time'] ?? rStart}';
    final pEnd = '${json['end_time'] ?? rEnd}';
    final sl = (json['sl'] as num?)?.toInt() ?? 0;

    return ClassRoutineItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      dayOfWeek: '${json['day_of_week'] ?? ''}',
      className: '${json['class_name'] ?? ''}',
      forikNo: '${json['forik_no'] ?? ''}',
      periodId: (json['period_id'] as num?)?.toInt() ?? 0,
      periodName: pName,
      startTime: pStart,
      endTime: pEnd,
      isBreak: (json['is_break'] as num?)?.toInt() == 1,
      subjectName: '${json['subject_name'] ?? ''}',
      teacherName: '${json['teacher_name'] ?? ''}',
      teacherPhone: '${json['teacher_phone'] ?? ''}',
      roomNo: '${json['room_no'] ?? ''}',
      note: '${json['note'] ?? ''}',
      routineBell: bell,
      routineTimeStart: rStart,
      routineTimeEnd: rEnd,
      sl: sl,
    );
  }
}
