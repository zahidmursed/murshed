/// অ্যাপ-হাজিরার মডেল ও তারিখ-সহায়ক (ধাপ ১)।
///
/// সার্ভারের `attendance` টেবিলের কোডই এখানে ব্যবহৃত হয় — **P** (উপস্থিত),
/// **A** (অনুপস্থিত), **L** (ছুটি)। `admin/_attendance_query.php`-এর সঙ্গে
/// হুবহু মিল রাখা হয়েছে, তাই অ্যাপ ও অ্যাডমিন প্যানেল একই মার্ক দেখে।
library;

/// হাজিরার তিনটি অবস্থা।
enum AttendanceStatus {
  present('P', 'উপস্থিত'),
  absent('A', 'অনুপস্থিত'),
  leave('L', 'ছুটি');

  const AttendanceStatus(this.code, this.label);

  /// সার্ভার-কোড (ENUM-এর মান)।
  final String code;

  /// ইউজার-দেখানো বাংলা নাম।
  final String label;

  /// কোড → অবস্থা (অজানা/ফাঁকা হলে null)।
  static AttendanceStatus? fromCode(Object? code) {
    final c = '${code ?? ''}'.trim().toUpperCase();
    for (final s in values) {
      if (s.code == c) return s;
    }
    return null;
  }
}

/// এক শিক্ষার্থীর এক-দিনের হাজিরা (লোকাল-প্রতিচ্ছবি)।
///
/// সার্ভারে নেই — অ্যাপে থাকা দুটি অতিরিক্ত তথ্য: `syncState` ও `syncError`
/// (অফলাইন-কিউ), আর `attempts` (ব্যাকঅফ)। সার্ভারের নিয়মে `class_name` ও
/// `forik_no` মার্ক করার সময়ের snapshot — পরে ছাত্রের শ্রেণি বদলালেও পুরোনো
/// দিনের হিসাব বদলায় না।
class AttendanceMark {
  final String attDate;
  final String dakhila;
  final AttendanceStatus status;
  final String className;
  final String forikNo;
  final String markedBy;
  final String? markedAt;
  final String? updatedAt;

  /// `synced` = সার্ভারে পৌঁছেছে; `pending` = এখনো পাঠানো হয়নি।
  final String syncState;
  final String? syncError;
  final int attempts;

  const AttendanceMark({
    required this.attDate,
    required this.dakhila,
    required this.status,
    this.className = '',
    this.forikNo = '',
    this.markedBy = '',
    this.markedAt,
    this.updatedAt,
    this.syncState = 'pending',
    this.syncError,
    this.attempts = 0,
  });

  bool get pending => syncState != 'synced';

  static AttendanceMark? fromRow(Map<String, Object?> r) {
    final st = AttendanceStatus.fromCode(r['status']);
    if (st == null) return null;
    return AttendanceMark(
      attDate: '${r['att_date'] ?? ''}',
      dakhila: '${r['dakhila'] ?? ''}',
      status: st,
      className: '${r['class_name'] ?? ''}',
      forikNo: '${r['forik_no'] ?? ''}',
      markedBy: '${r['marked_by'] ?? ''}',
      markedAt: r['marked_at'] == null ? null : '${r['marked_at']}',
      updatedAt: r['updated_at'] == null ? null : '${r['updated_at']}',
      syncState: '${r['sync_state'] ?? 'pending'}',
      syncError: r['sync_error'] == null ? null : '${r['sync_error']}',
      attempts: (r['attempts'] as num?)?.toInt() ?? 0,
    );
  }
}

/// সেভ করার জন্য এক সারি (শিক্ষার্থী-তথ্য snapshot সহ)।
class AttendanceEntry {
  final String dakhila;
  final AttendanceStatus status;
  final String className;
  final String forikNo;

  const AttendanceEntry({
    required this.dakhila,
    required this.status,
    this.className = '',
    this.forikNo = '',
  });
}

/// এক দিনের গণনা।
class AttendanceDayCount {
  final int present;
  final int absent;
  final int leave;

  const AttendanceDayCount({
    this.present = 0,
    this.absent = 0,
    this.leave = 0,
  });

  int get total => present + absent + leave;
}

/// সারসংক্ষেপের এক সারি (এক শিক্ষার্থী, নির্দিষ্ট তারিখ-সীমায়)।
class AttendanceSummaryRow {
  final String dakhila;
  final String stuName;
  final String className;
  final String forikNo;
  final int present;
  final int absent;
  final int leave;

  const AttendanceSummaryRow({
    required this.dakhila,
    required this.stuName,
    required this.className,
    required this.forikNo,
    required this.present,
    required this.absent,
    required this.leave,
  });

  int get total => present + absent + leave;

  /// শতকরা উপস্থিতি (০–১০০; মার্ক না থাকলে ০)।
  int get presentPercent =>
      total == 0 ? 0 : ((present * 100) / total).round();
}

/// `yyyy-MM-dd` — লোকাল তারিখ (সার্ভারও এই ফরম্যাট নেয়)।
String isoDate(DateTime d) {
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '${d.year}-$m-$day';
}

/// `yyyy-MM-dd` → DateTime (অবৈধ হলে null)।
DateTime? parseIsoDate(String s) {
  final t = s.trim();
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(t)) return null;
  final d = DateTime.tryParse(t);
  if (d == null) return null;
  // ২০২৬-০২-৩১ → Dart স্বয়ংক্রিয়ভাবে মার্চে নিয়ে যায়; সেটি ভুল ইনপুট
  if (d.year != int.parse(t.substring(0, 4)) ||
      d.month != int.parse(t.substring(5, 7)) ||
      d.day != int.parse(t.substring(8, 10))) {
    return null;
  }
  return d;
}

const List<String> _monthsBn = [
  'জানুয়ারি',
  'ফেব্রুয়ারি',
  'মার্চ',
  'এপ্রিল',
  'মে',
  'জুন',
  'জুলাই',
  'আগস্ট',
  'সেপ্টেম্বর',
  'অক্টোবর',
  'নভেম্বর',
  'ডিসেম্বর',
];

/// ইংরেজি অঙ্ক → বাংলা অঙ্ক (`2026-11-16` → `২০২৬-১১-১৬`)।
String toBnDigits(Object? value) {
  const en = '0123456789';
  const bn = '০১২৩৪৫৬৭৮৯';
  final s = '$value';
  final b = StringBuffer();
  for (final ch in s.split('')) {
    final i = en.indexOf(ch);
    b.write(i < 0 ? ch : bn[i]);
  }
  return b.toString();
}

/// `2026-11-16` → `১৬ নভেম্বর ২০২৬` (হোয়াটসঅ্যাপ বার্তা ও UI-তে)।
String bengaliDateLabel(String iso) {
  final d = parseIsoDate(iso);
  if (d == null) return toBnDigits(iso);
  return '${toBnDigits(d.day)} ${_monthsBn[d.month - 1]} ${toBnDigits(d.year)}';
}

/// `2026-11-01`–`2026-11-16` → `০১–১৬ নভেম্বর ২০২৬` (একই মাস হলে সংক্ষিপ্ত)।
String bengaliRangeLabel(String from, String to) {
  final a = parseIsoDate(from);
  final b = parseIsoDate(to);
  if (a == null || b == null) return '${toBnDigits(from)} – ${toBnDigits(to)}';
  String full(DateTime d) =>
      '${toBnDigits(d.day.toString().padLeft(2, '0'))} '
      '${_monthsBn[d.month - 1]} ${toBnDigits(d.year)}';
  if (a.year == b.year && a.month == b.month) {
    return '${toBnDigits(a.day.toString().padLeft(2, '0'))}–${full(b)}';
  }
  return '${full(a)} – ${full(b)}';
}
