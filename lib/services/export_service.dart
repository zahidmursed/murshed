import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:csv/csv.dart';
import 'package:excel/excel.dart' as xl;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../db/database_helper.dart';
import '../models/document.dart';
import '../services/storage_service.dart';
import '../utils/class_scope.dart';
import '../utils/task_controller.dart';

/// Phase 8: অফিস এক্সপোর্ট v2 — doc-aware (PHOTO/BIRTH/FORM)।
/// স্কোপ: classFilter/forikFilter (মূল লিস্টের বর্তমান ফিল্টার থেকে আসে)।
class ExportService {
  ExportService._();

  /// এক্সপোর্ট ফাইল যেখানে বসে: <app-dir>/Export/
  static Future<String> ensureExportDir() async {
    final appDir = await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(appDir.path, 'Export'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir.path;
  }

  /// ফোল্ডার/ফাইলের নামে নিষিদ্ধ অক্ষর বাদ
  static String _sanitize(String name) =>
      name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();

  /// মেমোরি ফিক্স: এমবেডের আগে ছবি isolate-এ প্রিন্ট/পেজ-প্রয়োজনীয়
  /// রেজোলিউশনে নামানো হয়। বড় স্কোপে pw.Document-এর মেমোরি কয়েকগুণ কমে —
  /// হাজার খানেক ছবিতে OOM ঝুঁকি কমায়।
  static Future<Uint8List> _downscaledImageBytes(
    String path, {
    required int maxWidth,
  }) =>
      Isolate.run(() async {
        final raw = await File(path).readAsBytes();
        final decoded = img.decodeImage(raw);
        if (decoded == null) return raw;
        if (decoded.width <= maxWidth) return raw;
        return img.encodeJpg(
          img.copyResize(decoded, width: maxWidth),
          quality: 88,
        );
      });

  static String _scopeTag({String? classFilter, String? forikFilter}) {
    final c = (classFilter == null || classFilter.isEmpty)
        ? null
        : _sanitize(classFilter);
    final f = (forikFilter == null || forikFilter.isEmpty) ? null : forikFilter;
    if (c != null && f != null) return '${c}_F$f';
    if (c != null) return c;
    return 'All';
  }

  static String _stamp() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '${now.year}-$m-$d';
  }

  /// স্কোপের সব ছাত্র + ডকুমেন্ট ম্যাপ লোড
  static Future<List<StudentWithDocs>> _loadScope(
      {String? classFilter, String? forikFilter}) async {
    final students = await DatabaseHelper.instance
        .getAllStudents(classFilter: classFilter, forikFilter: forikFilter);
    final docsMap = await DatabaseHelper.instance.getAllDocumentsMap();
    return students
        .map((s) => StudentWithDocs(
              student: s,
              docs: docsMap[s.dakhila] ?? const <DocType, StudentDocument>{},
            ))
        .toList();
  }

  /// ছাত্রের বিদ্যমান ডকুমেন্ট ফাইলগুলো (ডিস্কে আছে শুধু)
  static List<StudentDocument> _existingDocs(StudentWithDocs swd) =>
      swd.docs.values
          .whereType<StudentDocument>()
          .where((d) => File(d.filePath).existsSync())
          .toList();

  /// Status report CSV v2 (UTF-8 BOM): প্রতি ছাত্রের Photo/Birth/Form স্ট্যাটাস।
  /// CSV formula injection রোধ: সেল = + - @ দিয়ে শুরু হলে সামনে ' বসে —
  /// Excel টেক্সট ধরে, ফর্মুলা হিসেবে চালায় না।
  static String _csvSafe(String v) =>
      (v.isNotEmpty && const {'=', '+', '-', '@'}.contains(v[0]))
          ? "'$v"
          : v;

  static String _statusCsvContent(List<StudentWithDocs> scope) {
    String yn(bool v) => v ? 'yes' : 'no';
    final rows = <List<dynamic>>[
      [
        'Dakhila',
        'Name',
        'Class',
        'Forik',
        'Photo',
        'Birth',
        'Form',
        'MissingCount'
      ],
      ...scope.map((swd) => [
            _csvSafe(swd.student.dakhila),
            _csvSafe(swd.student.stuName),
            _csvSafe(swd.student.className),
            _csvSafe(swd.student.forikNo),
            yn(swd.hasDoc(DocType.PHOTO)),
            yn(swd.hasDoc(DocType.BIRTH)),
            yn(swd.hasDoc(DocType.FORM)),
            3 - swd.completedCount,
          ]),
    ];
    return '\uFEFF${const ListToCsvConverter().convert(rows)}';
  }

  /// summary.txt: ফরিক-ভিত্তিক হিসাব
  static String _summaryContent(List<StudentWithDocs> scope) {
    final byForik = <String, List<StudentWithDocs>>{};
    for (final swd in scope) {
      byForik.putIfAbsent(swd.student.forikNo, () => []).add(swd);
    }
    final buf = StringBuffer();
    var totalStudents = 0;
    var totalDone = 0;
    // ফরিকের প্রাকৃতিক ক্রম (১, ২, …, ১০) — সাধারণ স্ট্রিং sort দিলে
    // "1, 10, 2" হতো, যা মাদ্রাসার প্রকৃত ক্রম নয় (সার্ভার-পাশের
    // sql_forik_order()-এর সমতুল্য)।
    final forikKeys = byForik.keys.toList()..sort(compareForikNatural);
    for (final forik in forikKeys) {
      final list = byForik[forik]!;
      final done = list.fold<int>(0, (sum, s) => sum + s.completedCount);
      totalStudents += list.length;
      totalDone += done;
      buf.writeln(
          'Forik $forik: ${list.length} students, $done/${list.length * 3} docs done');
    }
    buf.writeln();
    buf.writeln('Total: $totalStudents students, '
        '$totalDone/${scope.length * 3} docs done');
    return buf.toString();
  }

  /// Phase 8 — ZIP v2: ছাত্র-প্রতি ফোল্ডারে সব ডক (PHOTO/BIRTH/FORM)
  /// + `_reports/missing.csv` + `_reports/summary.txt`।
  /// Streaming encoder — হাজার খানেক ফাইলেও মেমোরি নিরাপদ।
  static Future<String> exportZip({
    String? classFilter,
    String? forikFilter,
    String? outDir,
    void Function(int done, int total)? onProgress,
    TaskController? task,
  }) async {
    final dir = outDir ?? await ensureExportDir();
    final scope =
        await _loadScope(classFilter: classFilter, forikFilter: forikFilter);
    final zipPath = p.join(
      dir,
      'Dakhila_${_scopeTag(classFilter: classFilter, forikFilter: forikFilter)}_${_stamp()}.zip',
    );

    // আগে সব entry যাচাই — কিছু না থাকলে খালি zip-ই তৈরি হবে না
    final docFiles = <(String, String)>[]; // (zipEntry, sourcePath)
    for (final swd in scope) {
      final s = swd.student;
      final classDir = _sanitize(s.className.isEmpty ? 'Unknown' : s.className);
      final studentDir =
          '$classDir/Forik_${_sanitize(s.forikNo)}/${s.dakhila}_${_sanitize(s.stuName)}';
      for (final d in _existingDocs(swd)) {
        docFiles.add((
          '$studentDir/${StorageService.documentFolderName(d.type)}/'
              '${StorageService.fileName(s.dakhila, d.ext)}',
          d.filePath
        ));
      }
    }
    if (docFiles.isEmpty) {
      throw StateError('এই স্কোপে কোনো ডকুমেন্ট ফাইল নেই');
    }

    final encoder = ZipFileEncoder();
    encoder.create(zipPath);
    var done = 0;
    try {
      for (final (entry, source) in docFiles) {
        task?.checkpoint(); // S6: "বাতিল" চাইলে এখানেই থেমে যায়
        encoder.addFile(File(source), entry);
        done++;
        // S5: প্রতি ২০টি ফাইল পর একবার ইভেন্ট-লুপে ছাড়ি — হাজার ফাইল
        // জিপ করার সময়ও UI ফ্রেম ফাঁকা থাকে (jank কমে)
        if (done % 20 == 0) await Future<void>.delayed(Duration.zero);
        onProgress?.call(done, docFiles.length);
        task?.progress(done);
      }
      // S5: রিপোর্ট-টেক্সট (হাজার+ রো) isolate-এ বানানো — main-isolate ফাঁকা থাকে
      final reports = await Isolate.run(() => (
            status: _statusCsvContent(scope),
            summary: _summaryContent(scope),
          ));
      final statusCsv = utf8.encode(reports.status);
      encoder.addArchiveFile(
          ArchiveFile('_reports/missing.csv', statusCsv.length, statusCsv));
      final summary = utf8.encode(reports.summary);
      encoder.addArchiveFile(
          ArchiveFile('_reports/summary.txt', summary.length, summary));
      encoder.close();
    } catch (e) {
      // S6: বাতিল/ব্যর্থ হলে আধা-তৈরি ZIP ফেলে রাখা যায় না — ভুল ধারণা তৈরি
      // করে ("এক্সপোর্ট হয়েছে" ভেবে কেউ পাঠিয়ে দিতে পারে)। ⚠️ আগে encoder
      // বন্ধ করতে হয়, নইলে ফাইল-হ্যান্ডেল খোলা থাকায় delete ব্যর্থ হয়।
      try {
        encoder.close();
      } catch (_) {
        // ইতিমধ্যেই বন্ধ/ব্যর্থ — উপেক্ষা
      }
      try {
        final partial = File(zipPath);
        if (await partial.exists()) await partial.delete();
      } catch (_) {
        // ডিলিট ব্যর্থ হলেও আসল কারণটাই উপরে যাবে
      }
      rethrow;
    }
    return zipPath;
  }

  /// Phase 8 — Status CSV v2: প্রতি ছাত্রের Photo/Birth/Form স্ট্যাটাস
  /// + MissingCount (Excel-friendly, UTF-8 BOM)।
  static Future<String> exportMissingCsv({
    String? classFilter,
    String? forikFilter,
    String? outDir,
  }) async {
    final dir = outDir ?? await ensureExportDir();
    final scope =
        await _loadScope(classFilter: classFilter, forikFilter: forikFilter);
    if (scope.isEmpty) {
      throw StateError('এই স্কোপে কোনো ছাত্র নেই');
    }
    final csvPath = p.join(
      dir,
      'Status_Report_${_scopeTag(classFilter: classFilter, forikFilter: forikFilter)}_${_stamp()}.csv',
    );
    await File(csvPath).writeAsString(
      // S5: বড় তালিকায় CSV বানানোও isolate-এ — UI জ্যাম করে না
      await Isolate.run(() => _statusCsvContent(scope)),
      encoding: utf8,
    );
    return csvPath;
  }

  /// Excel (xlsx) — পূর্ণ তথ্য: নাম (বাংলা/ইংরেজি/আরবী), পিতা-মাতা
  /// (তিন লিপিতে), মোবাইল, ক্লাস/ফরিক, নম্বর, ঠিকানা, ডকুমেন্ট-স্ট্যাটাস।
  /// ক্লাস/ফরিক ফিল্টার-সমর্থিত; [outDir] টেস্টে ওভাররাইড।
  /// পারফরম্যান্স: ওয়ার্কবুক তৈরি isolate-এ (৪২৩৮ রো × ২৮ কলামেও UI ফ্রিজ নেই)।
  /// নিরাপত্তা: সব মান TextCellValue (আক্ষরিক টেক্সট) — সেল-মান কখনো
  /// ফর্মুলা হিসেবে চলে না, তাই formula-injection ঝুঁকি নেই।
  static Future<String> exportStudentsXlsx({
    String? classFilter,
    String? forikFilter,
    String? outDir,
  }) async {
    final dir = outDir ?? await ensureExportDir();
    final scope =
        await _loadScope(classFilter: classFilter, forikFilter: forikFilter);
    if (scope.isEmpty) {
      throw StateError('এই স্কোপে কোনো ছাত্র নেই');
    }

    // S5: সারি-তৈরিও isolate-এ (৪ হাজার+ রো × ২৮ কলাম main-isolate-এ আটকাত)।
    final bytes = await Isolate.run(() => _buildXlsxBytes(
        <List<Object?>>[for (final swd in scope) _rowValues(swd)]));
    final path = p.join(
      dir,
      'Students_${_scopeTag(classFilter: classFilter, forikFilter: forikFilter)}_${_stamp()}.xlsx',
    );
    await File(path).writeAsBytes(bytes, flush: true);
    return path;
  }

  /// এক ছাত্রের সারি-মান (২৮ কলাম) — isolate-এ পাঠানোর উপযোগী প্লেইন টাইপ।
  static List<Object?> _rowValues(StudentWithDocs swd) {
    final s = swd.student;
    String mark(DocType t) => swd.docs[t] != null ? '✓' : '✗';
    return [
      s.dakhila,
      s.stuName,
      s.stuNameEn,
      s.stuNameAr,
      s.fatherName,
      s.fatherNameEn,
      s.fatherNameAr,
      s.motherName,
      s.motherNameEn,
      s.motherNameAr,
      s.guardianMobile,
      s.className,
      s.classLevel,
      s.forikNo,
      s.marhala,
      s.examYear,
      s.dakhilaYear,
      s.birthDate,
      s.birthCertNo,
      s.addressFull,
      s.avgMonth,
      s.avg1st,
      s.avg2nd,
      s.avgFinal,
      mark(DocType.PHOTO),
      mark(DocType.BIRTH),
      mark(DocType.FORM),
      s.totalDocs,
    ];
  }

  /// ওয়ার্কবুক তৈরি (isolate-এ চলে — বিশুদ্ধ CPU কাজ)।
  static Uint8List _buildXlsxBytes(List<List<Object?>> rows) {
    final excel = xl.Excel.createExcel();
    excel.rename('Sheet1', 'ছাত্র-তথ্য');
    final sheet = excel.sheets['ছাত্র-তথ্য'];
    if (sheet == null) throw StateError('Excel শিট তৈরি ব্যর্থ');

    const headers = <String>[
      'দাখিলা',
      'নাম (বাংলা)', 'নাম (ইংরেজি)', 'নাম (আরবী)',
      'পিতা (বাংলা)', 'পিতা (ইংরেজি)', 'পিতা (আরবী)',
      'মাতা (বাংলা)', 'মাতা (ইংরেজি)', 'মাতা (আরবী)',
      'মোবাইল', 'ক্লাস', 'লেভেল', 'ফরিক', 'মারহালা',
      'পরীক্ষার বছর', 'দাখিলা বছর', 'জন্ম তারিখ', 'জন্মসনদ নম্বর',
      'ঠিকানা', 'মাসিক', 'প্রথম সাময়িক', 'দ্বিতীয় সাময়িক', 'বার্ষিক',
      'ছবি', 'জন্মসনদ (ডক)', 'ফরম (ডক)', 'মোট ডক',
    ];
    sheet.appendRow(
        <xl.CellValue?>[for (final h in headers) xl.TextCellValue(h)]);

    for (final row in rows) {
      sheet.appendRow(<xl.CellValue?>[
        for (final v in row)
          v is int ? xl.IntCellValue(v) : xl.TextCellValue(v?.toString() ?? ''),
      ]);
    }

    final bytes = excel.save(fileName: 'Students.xlsx');
    if (bytes == null || bytes.isEmpty) {
      throw StateError('Excel ফাইল তৈরি ব্যর্থ');
    }
    return Uint8List.fromList(bytes);
  }

  /// প্রিন্ট শিট: A4 পেজে ৯টি করে ছবি (3×3), নিচে দাখিলা নম্বর।
  /// নোট: pdf প্যাকেজে বাংলা shaping নেই — তাই ক্যাপশন শুধু দাখিলা নম্বর।
  static Future<String> exportPdfSheet({
    String? classFilter,
    String? forikFilter,
    String? outDir,
    void Function(int done, int total)? onProgress,
    TaskController? task,
  }) async {
    final dir = outDir ?? await ensureExportDir();
    final scope =
        await _loadScope(classFilter: classFilter, forikFilter: forikFilter);
    final captured = scope
        .map((swd) => swd.student)
        .where((s) =>
            s.isCaptured == 1 &&
            s.imagePath != null &&
            File(s.imagePath!).existsSync())
        .toList();
    if (captured.isEmpty) {
      throw StateError('এই স্কোপে কোনো তোলা ছবি নেই');
    }

    // ১) ছবির বাইট — প্রতিটি আলাদা isolate-এ (আগের থেকেই)। এখানে শুধু প্রগ্রেস +
    //    S6-র বাতিল-চেক; main-isolate-এ কোনো ভারী কাজ নেই।
    final items = <({String dakhila, Uint8List bytes})>[];
    var done = 0;
    for (final s in captured) {
      task?.checkpoint(); // S6: প্রতি ছবির আগে বাতিল-চেক
      items.add((
        dakhila: s.dakhila,
        bytes: await _downscaledImageBytes(s.imagePath!, maxWidth: 620),
      ));
      done++;
      onProgress?.call(done, captured.length);
      task?.progress(done);
    }

    // ২) PDF বানানো — সম্পূর্ণ CPU কাজ, isolate-এ (S5: UI ফ্রেম ফাঁকা থাকে)
    final pdfBytes = await Isolate.run(() => _buildPrintSheetPdf(items));
    final pdfPath = p.join(
      dir,
      'PrintSheet_${_scopeTag(classFilter: classFilter, forikFilter: forikFilter)}_${_stamp()}.pdf',
    );
    await File(pdfPath).writeAsBytes(pdfBytes, flush: true);
    return pdfPath;
  }

  /// প্রিন্ট-শিট PDF বানানো — **isolate-এ** চলে (শুধু বিশুদ্ধ CPU কাজ)।
  static Future<Uint8List> _buildPrintSheetPdf(
      List<({String dakhila, Uint8List bytes})> items) async {
    final doc = pw.Document();
    const perPage = 9;
    for (var i = 0; i < items.length; i += perPage) {
      final batch = items.skip(i).take(perPage).toList();
      final cells = <pw.Widget>[];
      for (final it in batch) {
        final image = pw.MemoryImage(it.bytes);
        cells.add(pw.Column(
          mainAxisAlignment: pw.MainAxisAlignment.center,
          children: [
            pw.Expanded(
              child: pw.Center(
                child: pw.Image(image, fit: pw.BoxFit.contain),
              ),
            ),
            pw.Text(
              it.dakhila,
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
            ),
          ],
        ));
      }
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(18),
        build: (_) => pw.GridView(
          crossAxisCount: 3,
          childAspectRatio: 0.72, // ছবি (3:4) + ক্যাপশন
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
          children: cells,
        ),
      ));
    }
    return doc.save();
  }

  /// Phase 8: একজন ছাত্রের সব ডক এক PDF-এ (প্রতি ডক এক A4 পেজ)।
  /// ইমেজ ডক (JPG/PNG) এমবেড হয়; PDF ডক থাকলে নোট পেজ যোগ হয়।
  static Future<String> exportStudentMergedPdf({
    required String dakhila,
    String? outDir,
  }) async {
    final dir = outDir ?? await ensureExportDir();
    final docsMap = await DatabaseHelper.instance.getAllDocumentsMap();
    final docs = docsMap[dakhila];
    if (docs == null || docs.isEmpty) {
      throw StateError('এই ছাত্রের কোনো ডকুমেন্ট নেই');
    }
    final ordered = [DocType.PHOTO, DocType.BIRTH, DocType.FORM]
        .map((t) => docs[t])
        .whereType<StudentDocument>()
        .toList();
    if (ordered.isEmpty) {
      throw StateError('এই ছাত্রের কোনো ডকুমেন্ট নেই');
    }

    final doc = pw.Document();
    for (final d in ordered) {
      if (d.ext == 'pdf') {
        // PDF ডক pdf প্যাকেজে এমবেড করা যায় না — নোট পেজ
        doc.addPage(pw.Page(
          pageFormat: PdfPageFormat.a4,
          build: (_) => pw.Center(
            child: pw.Column(
              mainAxisAlignment: pw.MainAxisAlignment.center,
              children: [
                pw.Text('${d.type.name} (PDF)',
                    style: pw.TextStyle(
                        fontSize: 16, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 8),
                pw.Text('Separate file: ${d.filePath}',
                    style: const pw.TextStyle(fontSize: 10)),
              ],
            ),
          ),
        ));
        continue;
      }
      // পুরো A4 পেজের জন্য ১৬০০px ≈ ১৯০ DPI — বড় ক্যামেরার ছবিও নামিয়ে নেয়
      final bytes =
          await _downscaledImageBytes(d.filePath, maxWidth: 1600);
      final image = pw.MemoryImage(bytes);
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => pw.Column(children: [
          pw.Text('${d.type.name} — $dakhila',
              style:
                  pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 8),
          pw.Expanded(
            child: pw.Center(child: pw.Image(image, fit: pw.BoxFit.contain)),
          ),
        ]),
      ));
    }

    final pdfPath = p.join(dir, 'Merged_${_sanitize(dakhila)}_${_stamp()}.pdf');
    await File(pdfPath).writeAsBytes(await doc.save());
    return pdfPath;
  }
}
