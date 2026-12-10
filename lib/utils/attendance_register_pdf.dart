import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/attendance_models.dart';
import '../services/export_service.dart';
import '../widgets/attendance_register_print_view.dart';
import 'widget_capture.dart';

/// হাজিরা-সারসংক্ষেপ → **PDF রেজিস্টার** (প্রিন্ট/শেয়ার)।
///
/// পথ: প্রিন্ট-বান্ধব উইজেট (প্রতি পৃষ্ঠা ঠিক A4-অনুপাত) → অফস্ক্রিন PNG →
/// JPEG → pdf প্যাকেজে এক-পৃষ্ঠা-প্রতি-ছবি। Flutter নিজেই বাংলা শেপ করে,
/// তাই pdf প্যাকেজের যুক্তাক্ষর-সীমাবদ্ধতা এখানে প্রযোজ্য নয়।
class AttendanceRegisterPdf {
  AttendanceRegisterPdf._();

  static const double _pixelRatio = 2.2;

  static Future<String> export({
    required OverlayState overlay,
    required List<AttendanceSummaryRow> rows,
    required String from,
    required String to,
    String className = '',
    String forik = '',
    required String institutionName,
    String? institutionLogoPath,
    String? outDir,
  }) async {
    if (rows.isEmpty) throw StateError('রেজিস্টারে কোনো সারি নেই');
    final dir = outDir ?? await ExportService.ensureExportDir();

    // সব পৃষ্ঠার মোট (কেবল শেষ পৃষ্ঠায় দেখানো হয়)
    var tp = 0, ta = 0, tl = 0;
    for (final r in rows) {
      tp += r.present;
      ta += r.absent;
      tl += r.leave;
    }
    final totals = AttendanceSummaryRow(
      dakhila: '',
      stuName: 'সর্বমোট',
      className: '',
      forikNo: '',
      present: tp,
      absent: ta,
      leave: tl,
    );

    const perPage = AttendanceRegisterPrintView.rowsPerPage;
    final pageCount = (rows.length + perPage - 1) ~/ perPage;
    final warmup = <ImageProvider>[];
    if (institutionLogoPath != null &&
        File(institutionLogoPath).existsSync()) {
      warmup.add(FileImage(File(institutionLogoPath)));
    }

    final doc = pw.Document();
    for (var i = 0; i < pageCount; i++) {
      final start = i * perPage;
      final chunk = rows.sublist(
        start,
        (start + perPage) > rows.length ? rows.length : start + perPage,
      );
      final png = await WidgetCapture.capturePng(
        overlay: overlay,
        logicalWidth: AttendanceRegisterPrintView.pageWidth,
        pixelRatio: _pixelRatio,
        warmupImages: warmup,
        builder: (_) => AttendanceRegisterPrintView(
          institutionName: institutionName,
          institutionLogoPath: institutionLogoPath,
          from: from,
          to: to,
          className: className,
          forik: forik,
          rows: chunk,
          totals: i == pageCount - 1 ? totals : null,
          pageIndex: i + 1,
          pageCount: pageCount,
        ),
      );
      final jpeg = await Isolate.run(() => _toJpeg(png));
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Image(pw.MemoryImage(jpeg), fit: pw.BoxFit.fill),
      ));
    }

    final path = p.join(dir, 'Attendance_${_tag(className, forik)}_'
        '${from.replaceAll('-', '')}_${to.replaceAll('-', '')}_'
        '${_stamp()}.pdf');
    await File(path).writeAsBytes(await doc.save(), flush: true);
    return path;
  }

  static Uint8List _toJpeg(Uint8List pngBytes) {
    final decoded = img.decodePng(pngBytes);
    if (decoded == null) throw StateError('PNG ডিকোড ব্যর্থ');
    return Uint8List.fromList(img.encodeJpg(decoded, quality: 90));
  }

  static String _tag(String className, String forik) {
    final parts = <String>[
      if (className.trim().isNotEmpty) className.trim(),
      if (forik.trim().isNotEmpty) 'forik${forik.trim()}',
    ];
    if (parts.isEmpty) return 'All';
    return _sanitize(parts.join('_'));
  }

  static String _sanitize(String name) =>
      name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();

  static String _stamp() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '${now.year}-$m-$d';
  }
}
