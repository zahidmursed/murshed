/// **ড্রাই-রান রিপোর্ট** — ইমপোর্টের আগে যা পাওয়া গেছে তা দেখায়। এখানে
/// "হ্যাঁ" না বলা পর্যন্ত **ফোনে একটিও তথ্য লেখা হয় না**।
library;

import 'package:flutter/material.dart';

import '../import/master_file_parser.dart';
import '../import/validators.dart';

class ImportReportScreen extends StatelessWidget {
  const ImportReportScreen({
    super.key,
    required this.result,
    required this.fileName,
  });

  /// ড্রাই-রান ফলাফল ([MasterFileParser.parse]-এর আউটপুট)।
  final MasterParseResult result;

  /// ব্যবহারকারী যে ফাইল বেছে নিয়েছেন (শুধু দেখানোর জন্য)।
  final String fileName;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('ইমপোর্ট যাচাই'),
        backgroundColor: Colors.teal,
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text('ফাইল: ${fileName.split(RegExp(r'[/\\]')).last}',
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 12),
                  _summary(context),
                  const SizedBox(height: 16),
                  for (final sheet in result.sheets) ...[
                    _sheetCard(sheet),
                    const SizedBox(height: 12),
                  ],
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(false),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text('বাতিল'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: result.isOk
                            ? () => Navigator.of(context).pop(true)
                            : null,
                        child: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text('হ্যাঁ, বসান'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summary(BuildContext context) {
    final students = result.firstOf(SheetKind.students);
    final classes = result.firstOf(SheetKind.classes);
    final institute = result.firstOf(SheetKind.institute);
    final teachers = result.firstOf(SheetKind.teachers); // S3
    final staff = result.firstOf(SheetKind.staff); // S3
    final willReplace = students?.rows.isNotEmpty ?? false;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('যা পাওয়া গেছে',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            _line('প্রতিষ্ঠানের তথ্য', '${institute?.rows.length ?? 0} টি কী'),
            _line('ক্লাস-সংজ্ঞা', '${classes?.rows.length ?? 0} টি ক্লাস'),
            _line('ছাত্র', '${students?.rows.length ?? 0} জন'),
            _line('শিক্ষক', '${teachers?.rows.length ?? 0} জন'),
            _line('স্টাফ', '${staff?.rows.length ?? 0} জন'),
            if ((teachers?.rows.isNotEmpty ?? false) ||
                (staff?.rows.isNotEmpty ?? false))
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'শিক্ষকের ছবি ও ডকুমেন্ট আগের মতোই থাকবে — শুধু নাম/মোবাইল/'
                  'বিভাগ/পদবি হালনাগাদ হবে।',
                  style: TextStyle(color: Colors.teal, height: 1.4),
                ),
              ),
            if (result.totalErrors > 0)
              _line('ভুল রো (বাদ যাবে)', '${result.totalErrors} টি',
                  color: Colors.red),
            if (result.totalWarnings > 0)
              _line('সতর্কতা', '${result.totalWarnings} টি',
                  color: Colors.orange.shade800),
            if (willReplace)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  '⚠️ বর্তমান ছাত্র-তালিকা এই ফাইলের তালিকায় বদলে যাবে।\n'
                  'তোলা ছবি ও অ্যাপে সম্পাদিত তথ্য অক্ষত থাকবে।',
                  style: TextStyle(color: Colors.orange, height: 1.4),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _line(String k, String v, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            SizedBox(width: 130, child: Text(k)),
            Expanded(
              child: Text(v,
                  style: TextStyle(fontWeight: FontWeight.bold, color: color)),
            ),
          ],
        ),
      );


  Widget _sheetCard(ParsedSheet sheet) {
    return Card(
      child: ExpansionTile(
        initiallyExpanded: sheet.rows.isNotEmpty && sheet.issues.isEmpty,
        title: Text('${_kindLabel(sheet.kind)} — ${sheet.rows.length} টি রো'),
        subtitle: Text(
          'শিট: ${sheet.sheetName}'
          '${sheet.errorCount > 0 ? ' · ভুল ${sheet.errorCount}' : ''}'
          '${sheet.warningCount > 0 ? ' · সতর্ক ${sheet.warningCount}' : ''}',
        ),
        children: [
          if (sheet.unknownHeaders.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'অ্যাপ চেনে না এমন কলাম (বাদ যাবে): '
                '${sheet.unknownHeaders.join(', ')}',
                style: const TextStyle(
                    color: Colors.orange, fontSize: 12, height: 1.4),
              ),
            ),
          if (sheet.issues.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final i in sheet.issues.take(50))
                    Text(
                      '• ${i.toString()}',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: i.severity == IssueSeverity.error
                            ? Colors.red
                            : Colors.orange.shade800,
                      ),
                    ),
                  if (sheet.issues.length > 50)
                    Text('… আরো ${sheet.issues.length - 50} টি সমস্যা',
                        style: const TextStyle(fontSize: 12)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static String _kindLabel(SheetKind kind) {
    switch (kind) {
      case SheetKind.students:
        return 'ছাত্র';
      case SheetKind.classes:
        return 'ক্লাস';
      case SheetKind.institute:
        return 'প্রতিষ্ঠান';
      case SheetKind.teachers:
        return 'শিক্ষক';
      case SheetKind.staff:
        return 'স্টাফ';
      case SheetKind.unknown:
        return 'অজানা শিট';
    }
  }
}