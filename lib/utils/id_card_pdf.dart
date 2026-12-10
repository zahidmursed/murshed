import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/document.dart';
import '../services/export_service.dart';
import '../utils/task_controller.dart';
import '../utils/widget_capture.dart';
import '../widgets/id_card_print_view.dart';

/// শিক্ষার্থীর **আইডি কার্ড PDF** — একজনের কার্ড বা স্কোপ-ভিত্তিক ব্যাচ।
///
/// পদ্ধতি (রিপোর্ট ফরম PDF-এর মতোই): প্রিন্ট-ভিউ উইজেট → অফস্ক্রিন PNG
/// (Flutter নিজেই বাংলা/আরবী শেপ করে) → JPEG → pdf-পেজে **প্রকৃত মাপ**
/// ৮৫.৬ × ৫৪ মিমি (CR80) বাক্সে বসানো। ব্যাচে A4-এ ২×৪ = ৮টি কার্ড।
class IdCardPdf {
  IdCardPdf._();

  /// CR80 কার্ডের প্রকৃত মাপ (পয়েন্টে)।
  static double get cardW => 85.6 * PdfPageFormat.mm;
  static double get cardH => 54.0 * PdfPageFormat.mm;

  /// এক ছাত্রের আইডি কার্ড PDF।
  static Future<String> exportOne({
    required OverlayState overlay,
    required StudentWithDocs swd,
    required String institutionName,
    String? institutionLogoPath,
    String? outDir,
  }) {
    return exportBatch(
      overlay: overlay,
      students: [swd],
      institutionName: institutionName,
      institutionLogoPath: institutionLogoPath,
      outDir: outDir,
      singleTag: swd.student.dakhila,
    );
  }

  /// একাধিক ছাত্রের আইডি কার্ড — প্রতি A4 পেজে ৮টি, প্রকৃত মাপে (কাটার উপযোগী)।
  static Future<String> exportBatch({
    required OverlayState overlay,
    required List<StudentWithDocs> students,
    required String institutionName,
    String? institutionLogoPath,
    String? outDir,
    String? singleTag,
    void Function(int done, int total)? onProgress,
    TaskController? task,
  }) async {
    if (students.isEmpty) {
      throw StateError('কোনো ছাত্র নির্বাচন করা হয়নি');
    }
    final dir = outDir ?? await ExportService.ensureExportDir();

    final shots = <Uint8List>[];
    var done = 0;
    for (final swd in students) {
      task?.checkpoint(); // বাতিল করা যায়
      final warmup = <ImageProvider>[];
      if (institutionLogoPath != null &&
          File(institutionLogoPath).existsSync()) {
        warmup.add(FileImage(File(institutionLogoPath)));
      }
      final photo = IdCardPrintView.photoPathOf(swd);
      if (photo != null) warmup.add(FileImage(File(photo)));

      final png = await WidgetCapture.capturePng(
        overlay: overlay,
        logicalWidth: IdCardPrintView.cardWidth,
        pixelRatio: 3.2, // ≈ ৩৪০ DPI — ছোট কার্ডে ছবি ঝকঝকে
        warmupImages: warmup,
        builder: (_) => IdCardPrintView(
          swd: swd,
          institutionName: institutionName,
          institutionLogoPath: institutionLogoPath,
        ),
      );
      // PNG ভারী — isolate-এ JPEG-এ নামিয়ে PDF মেমোরি কম রাখি
      shots.add(await Isolate.run(() => _toJpeg(png)));
      done++;
      onProgress?.call(done, students.length);
      task?.progress(done);
    }

    final bytes = await Isolate.run(() => _buildPdf(shots));
    final tag = singleTag != null
        ? 'ID_Card_${_sanitize(singleTag)}'
        : 'ID_Cards_${students.length}';
    final path = p.join(dir, '${tag}_${_stamp()}.pdf');
    await File(path).writeAsBytes(bytes, flush: true);
    return path;
  }

  static Uint8List _toJpeg(Uint8List png) {
    final decoded = img.decodePng(png);
    if (decoded == null) return png;
    return Uint8List.fromList(img.encodeJpg(decoded, quality: 92));
  }

  /// PDF তৈরি — isolate-এ (বিশুদ্ধ CPU কাজ)। প্রতি পেজে ২ কলাম × ৪ সারি।
  static Future<Uint8List> _buildPdf(List<Uint8List> shots) async {
    final doc = pw.Document();
    const gap = 4.0 * PdfPageFormat.mm;
    const margin = 9.0 * PdfPageFormat.mm;
    const perPage = 8;

    for (var i = 0; i < shots.length; i += perPage) {
      final batch = shots.skip(i).take(perPage).toList();
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Padding(
          padding: const pw.EdgeInsets.all(margin),
          child: pw.Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final b in batch)
                pw.Container(
                  width: cardW,
                  height: cardH,
                  decoration: pw.BoxDecoration(
                    // হালকা কাট-গাইড — প্রিন্টের পরে সাদা মার্জিন রাখে
                    border: pw.Border.all(
                        color: const PdfColor.fromInt(0xFFB0BEC5),
                        width: 0.4),
                  ),
                  child: pw.Image(pw.MemoryImage(b), fit: pw.BoxFit.fill),
                ),
            ],
          ),
        ),
      ));
    }
    return doc.save();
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
