import 'dart:io';

import 'package:flutter/material.dart';

import '../models/attendance_models.dart';

/// প্রিন্ট-বান্ধব **হাজিরা রেজিস্টার** — এক পৃষ্ঠা = ঠিক A4-অনুপাত।
///
/// PDF তৈরির পথ: এই উইজেট → অফস্ক্রিন PNG (Flutter নিজেই বাংলা শেপ করে) →
/// JPEG → A4 পেজ। পৃষ্ঠা-বিন্যাস এখানেই ঠিক করা, তাই PDF-স্লাইসে কোনো সারি
/// মাঝখানে কাটে না; প্রতিটি পৃষ্ঠায় শিরোনাম ও কলাম-হেডার আবার আসে।
class AttendanceRegisterPrintView extends StatelessWidget {
  /// A4-এর লজিক্যাল মাপ (৯৬ dpi) — ক্যাপচারের প্রস্থের সঙ্গে মিলতে হবে।
  static const double pageWidth = 794;
  static const double pageHeight = 1123;

  /// এক পৃষ্ঠায় সর্বোচ্চ সারি (হেডার/ফুটার/সর্বমোটের জায়গা রেখে)।
  static const int rowsPerPage = 28;

  final String institutionName;
  final String? institutionLogoPath;
  final String from;
  final String to;
  final String className;
  final String forik;
  final List<AttendanceSummaryRow> rows;
  final AttendanceSummaryRow? totals;
  final int pageIndex;
  final int pageCount;

  const AttendanceRegisterPrintView({
    super.key,
    required this.institutionName,
    this.institutionLogoPath,
    required this.from,
    required this.to,
    this.className = '',
    this.forik = '',
    required this.rows,
    this.totals,
    required this.pageIndex,
    required this.pageCount,
  });

  @override
  Widget build(BuildContext context) {
    final logo = institutionLogoPath;
    final hasLogo = logo != null && File(logo).existsSync();
    return Container(
      width: pageWidth,
      height: pageHeight,
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(24, 22, 24, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasLogo)
            Center(
              child: Image.file(File(logo), height: 42, fit: BoxFit.contain),
            ),
          if (institutionName.trim().isNotEmpty)
            Center(
              child: Text(
                institutionName.trim(),
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
          const SizedBox(height: 4),
          const Center(
            child: Text('দৈনিক হাজিরা রেজিস্টার',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 3),
          Center(
            child: Text(
              bengaliRangeLabel(from, to),
              style: const TextStyle(fontSize: 11.5, color: Colors.black87),
            ),
          ),
          Center(
            child: Text(
              'শ্রেণি: ${className.trim().isEmpty ? 'সব' : className}'
              '   ·   ফরিক: ${forik.trim().isEmpty ? 'সব' : forik}',
              style: const TextStyle(fontSize: 10, color: Colors.black54),
            ),
          ),
          const SizedBox(height: 10),
          _tableHeader(),
          for (var i = 0; i < rows.length; i++) _row(i, rows[i]),
          if (totals != null) _row(-1, totals!, isTotal: true),
          const Spacer(),
          const Divider(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  'তৈরি: ${bengaliDateLabel(isoDate(DateTime.now()))}',
                  style:
                      const TextStyle(fontSize: 8.5, color: Colors.black45),
                ),
              ),
              Text(
                'পৃষ্ঠা ${toBnDigits(pageIndex)} / ${toBnDigits(pageCount)}',
                style:
                    const TextStyle(fontSize: 8.5, color: Colors.black45),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static const Color _headColor = Color(0xFF00695C); // teal 800

  Widget _tableHeader() {
    return Container(
      height: 26,
      color: _headColor,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: const Row(
        children: [
          _Cell('#', width: 30, bold: true, light: true),
          _Cell('নাম', flex: 3, bold: true, light: true),
          _Cell('দাখিলা', width: 66, bold: true, light: true),
          _Cell('শ্রেণি', width: 88, bold: true, light: true),
          _Cell('ফরিক', width: 50, bold: true, light: true),
          _Cell('উপস্থিত', width: 52, bold: true, light: true, center: true),
          _Cell('অনুপস্থিত', width: 58, bold: true, light: true, center: true),
          _Cell('ছুটি', width: 38, bold: true, light: true, center: true),
          _Cell('মোট', width: 42, bold: true, light: true, center: true),
          _Cell('%', width: 44, bold: true, light: true, center: true),
        ],
      ),
    );
  }

  Widget _row(int index, AttendanceSummaryRow r, {bool isTotal = false}) {
    final base = isTotal
        ? const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800)
        : const TextStyle(fontSize: 9.5);
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: isTotal
            ? const Color(0xFFE0F2F1)
            : (index.isOdd ? const Color(0xFFF7F7F7) : Colors.white),
        border: const Border(
            bottom: BorderSide(color: Color(0xFFDDDDDD), width: 0.6)),
      ),
      child: Row(
        children: [
          _Cell(isTotal ? '' : toBnDigits(index + 1),
              width: 30, style: base),
          _Cell(r.stuName.trim().isEmpty ? '—' : r.stuName,
              flex: 3, style: base),
          _Cell(toBnDigits(r.dakhila), width: 66, style: base),
          _Cell(r.className, width: 88, style: base),
          _Cell(r.forikNo.trim().isEmpty ? '—' : toBnDigits(r.forikNo),
              width: 50, style: base),
          _Cell(toBnDigits(r.present),
              width: 52, center: true, style: base),
          _Cell(toBnDigits(r.absent),
              width: 58, center: true, style: base),
          _Cell(toBnDigits(r.leave), width: 38, center: true, style: base),
          _Cell(toBnDigits(r.total), width: 42, center: true, style: base),
          _Cell('${toBnDigits(r.presentPercent)}%',
              width: 44, center: true, style: base, bold: isTotal),
        ],
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  final String text;
  final double? width;
  final int flex;
  final bool center;
  final bool bold;
  final bool light;
  final TextStyle? style;

  const _Cell(
    this.text, {
    this.width,
    this.flex = 1,
    this.center = false,
    this.bold = false,
    this.light = false,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    final t = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: center ? TextAlign.center : TextAlign.start,
      style: (style ?? const TextStyle(fontSize: 9.5)).copyWith(
        color: light ? Colors.white : null,
        fontWeight: bold ? FontWeight.w700 : null,
      ),
    );
    if (width != null) return SizedBox(width: width, child: t);
    return Expanded(flex: flex, child: t);
  }
}
