/// সূর্যোদয়/সূর্যাস্ত ও আরবী (হিজরি) তারিখের হিসাব — বিদেশি প্যাকেজ ছাড়াই।
///
/// * অবস্থান: মাদারীপুর সদর (অ্যাপ-ব্যাপী ফিক্সড — ব্যবহারকারী নিজে বেছেছেন)।
/// * সময়: বাংলাদেশ (UTC+৬), ডিভাইসের টাইমজোন যাই হোক।
/// * সূর্যের হিসাব: NOAA-র সরলীকৃত সৌর-সূত্র (সভ্যতার মাপে ±১ মিনিট)।
/// * আরবী তারিখ: কুয়েতি (সারণি-ভিত্তিক) হিজরি রূপান্তর — চাঁদ দেখার সঙ্গে
///   মাঝেমধ্যে ±১ দিন হেরফের হতে পারে; তাই অ্যাপে এটি "হিজরি" হিসেবেই দেখানো হয়।
library;

import 'dart:math' as math;

/// মাদারীপুর সদর কেন্দ্রের অক্ষাংশ (উত্তর+)।
const double kMadrasaLat = 23.1707;

/// মাদারীপুর সদর কেন্দ্রের দ্রাঘিমাংশ (পূর্ব+)।
const double kMadrasaLon = 90.1956;

/// বাংলাদেশ সময় (UTC+৬) — সারাবছর ডিএসটি নেই।
const Duration kBdOffset = Duration(hours: 6);

double get _latRad => kMadrasaLat * math.pi / 180.0;

/// সূর্যোদয়/সূর্যাস্ত — কোনটি সামনে সেটির ধরন।
enum SolarEvent {
  sunrise('সূর্যোদয়'),
  sunset('সূর্যাস্ত');

  const SolarEvent(this.labelBn);
  final String labelBn;
}

/// সামনের সৌর-ঘটনা: ধরন + সঠিক UTC মুহূর্ত।
class NextSolarEvent {
  const NextSolarEvent(this.event, this.utc);
  final SolarEvent event;
  final DateTime utc;
}

/// UTC-কে বাংলাদেশের ঘড়ি হিসেবে দেখায় (ফেরত DateTi-র UTC ফিল্ডগুলোই BD দেয়াল-ঘড়ি)।
DateTime bdWallClock(DateTime instant) => instant.toUtc().add(kBdOffset);

int _dayOfYear(int y, int m, int d) {
  const cum = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334];
  var n = cum[m - 1] + d;
  final leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0;
  if (leap && m > 2) n++;
  return n;
}

({double eqtime, double decl}) _solarParams(int doy) {
  final g = 2 * math.pi / 365.0 * (doy - 1 + 0.5);
  final eqtime = 229.18 *
      (0.000075 +
          0.001868 * math.cos(g) -
          0.032077 * math.sin(g) -
          0.014615 * math.cos(2 * g) -
          0.040849 * math.sin(2 * g));
  final decl = 0.006918 -
      0.399912 * math.cos(g) +
      0.070257 * math.sin(g) -
      0.006758 * math.cos(2 * g) +
      0.000907 * math.sin(2 * g) -
      0.002697 * math.cos(3 * g) +
      0.00148 * math.sin(3 * g);
  return (eqtime: eqtime, decl: decl);
}

/// সূর্য ৯০.৮৩° নিচে থাকলে অস্ত/উদয়ের ঘণ্টা-কোণ; মেরু-অঞ্চলে null।
double? _hourAngleDeg(double decl) {
  final cosHa = math.cos(90.833 * math.pi / 180.0) /
          (math.cos(_latRad) * math.cos(decl)) -
      math.tan(_latRad) * math.tan(decl);
  if (cosHa < -1 || cosHa > 1) return null;
  return math.acos(cosHa) * 180.0 / math.pi;
}

DateTime? _sunInstant(int y, int m, int d, {required bool rise}) {
  final p = _solarParams(_dayOfYear(y, m, d));
  final ha = _hourAngleDeg(p.decl);
  if (ha == null) return null;
  final minutesUtc = 720 - 4 * (kMadrasaLon + (rise ? ha : -ha)) - p.eqtime;
  return DateTime.utc(y, m, d)
      .add(Duration(milliseconds: (minutesUtc * 60000).round()));
}

/// বাংলাদেশ তারিখ [bd] (y/m/d ফিল্ডই BD তারিখ) অনুযায়ী সূর্যোদয়।
DateTime? sunriseUtcOn(DateTime bd) =>
    _sunInstant(bd.year, bd.month, bd.day, rise: true);

/// বাংলাদেশ তারিখ [bd] অনুযায়ী সূর্যাস্ত।
DateTime? sunsetUtcOn(DateTime bd) =>
    _sunInstant(bd.year, bd.month, bd.day, rise: false);

/// এখনকার পরে যেটি আগে আসবে (সূর্যোদয়/সূর্যাস্ত) সেটিই ফেরত দেয়।
NextSolarEvent? nextSolarEvent(DateTime nowUtc) {
  final now = nowUtc.toUtc();
  final bd = bdWallClock(now);
  final sr = sunriseUtcOn(bd);
  final ss = sunsetUtcOn(bd);
  if (sr != null && now.isBefore(sr)) return NextSolarEvent(SolarEvent.sunrise, sr);
  if (ss != null && now.isBefore(ss)) return NextSolarEvent(SolarEvent.sunset, ss);
  final tomorrow = bd.add(const Duration(days: 1));
  final sr2 = sunriseUtcOn(tomorrow);
  return sr2 == null ? null : NextSolarEvent(SolarEvent.sunrise, sr2);
}

// ── হিজরি (আরবী) তারিখ — কুয়েতি অ্যালগরিদম ─────────────────────────
class HijriDate {
  const HijriDate(this.year, this.month, this.day);
  final int year;
  final int month;
  final int day;

  static const List<String> monthNamesAr = [
    'মুহাররম',
    'সফর',
    'রবিউল আউয়াল',
    'রবিউস সানি',
    'জমাদিউল আউয়াল',
    'জমাদিউস সানি',
    'রজব',
    'শাবান',
    'রমজান',
    'শাওয়াল',
    'জিলকদ',
    'জিলহজ',
  ];
}

int _gregorianToJd(int y, int m, int d) =>
    (1461 * (y + 4800 + ((m - 14) ~/ 12))) ~/ 4 +
    (367 * (m - 2 - 12 * ((m - 14) ~/ 12))) ~/ 12 -
    (3 * ((y + 4900 + ((m - 14) ~/ 12)) ~/ 100)) ~/ 4 +
    d -
    32075;

/// গ্রেগরিয়ান (y/m/d) → হিজরি (সারণি-ভিত্তিক)।
HijriDate hijriFromGregorian(int y, int m, int d) {
  final jd = _gregorianToJd(y, m, d);
  var l = jd - 1948440 + 10632;
  final n = (l - 1) ~/ 10631;
  l = l - 10631 * n + 354;
  final j = ((10985 - l) ~/ 5316) * ((50 * l) ~/ 17719) +
      (l ~/ 5670) * ((43 * l) ~/ 15238);
  l = l -
      ((30 - j) ~/ 15) * ((17719 * j) ~/ 50) -
      (j ~/ 16) * ((15238 * j) ~/ 43) +
      29;
  final mm = (24 * l) ~/ 709;
  final dd = l - (709 * mm) ~/ 24;
  final yy = 30 * n + j - 30;
  return HijriDate(yy, mm, dd);
}

// ── বাংলা লেখার ফরম্যাট ────────────────────────────────────────────
const List<String> _bnDigits = ['০', '১', '২', '৩', '৪', '৫', '৬', '৭', '৮', '৯'];
const List<String> _arDigits = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];

/// ASCII অঙ্ককে বাংলা অঙ্কে।
String bnNum(Object value) {
  final buf = StringBuffer();
  for (final ch in value.toString().split('')) {
    final i = ch.codeUnitAt(0) - 48;
    buf.write(i >= 0 && i <= 9 ? _bnDigits[i] : ch);
  }
  return buf.toString();
}

/// ASCII অঙ্ককে আরবী-ভারতীয় অঙ্কে (٠١٢…).
String arNum(Object value) {
  final buf = StringBuffer();
  for (final ch in value.toString().split('')) {
    final i = ch.codeUnitAt(0) - 48;
    buf.write(i >= 0 && i <= 9 ? _arDigits[i] : ch);
  }
  return buf.toString();
}

const List<String> _bnWeekdays = [
  'সোমবার',
  'মঙ্গলবার',
  'বুধবার',
  'বৃহস্পতিবার',
  'শুক্রবার',
  'শনিবার',
  'রবিবার',
];

const List<String> _bnMonths = [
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

/// বাংলা সপ্তাহের দিন (BD দেয়াল-ঘড়ি ইনপুট)।
String banglaWeekday(DateTime bdWall) => _bnWeekdays[bdWall.weekday - 1];

/// "১৫ নভেম্বর ২০২৬" (BD দেয়াল-ঘড়ি ইনপুট)।
String formatBanglaDate(DateTime bdWall) =>
    '${bnNum(bdWall.day)} ${_bnMonths[bdWall.month - 1]} ${bnNum(bdWall.year)}';

/// ১২-ঘণ্টার "৪:০০ PM" / "৬:১৩ AM" (BD দেয়াল-ঘড়ি ইনপুট)।
String formatBanglaTime(DateTime bdWall) {
  final h24 = bdWall.hour;
  final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
  final mm = bdWall.minute.toString().padLeft(2, '0');
  return '${bnNum(h12)}:${bnNum(mm)} ${h24 < 12 ? 'AM' : 'PM'}';
}

/// বাংলা + আরবী দুটোতে হিজরি তারিখ, যেমন "৫ জমাদিউস সানি ১৪৪৮ হিজরি"
/// ও "٥ جمادى الآخرة ١٤٤٨ هـ"।
String formatHijri(HijriDate h) =>
    '${bnNum(h.day)} ${HijriDate.monthNamesAr[h.month - 1]} ${bnNum(h.year)} হিজরি';

String formatHijriArabic(HijriDate h) =>
    '${arNum(h.day)} ${_arHijriMonths[h.month - 1]} ${arNum(h.year)} هـ';

const List<String> _arHijriMonths = [
  'محرم',
  'صفر',
  'ربيع الأول',
  'ربيع الآخر',
  'جمادى الأولى',
  'جمادى الآخرة',
  'رجب',
  'شعبان',
  'رمضان',
  'شوال',
  'ذو القعدة',
  'ذو الحجة',
];
