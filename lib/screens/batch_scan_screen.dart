import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/document.dart';
import '../models/student.dart';
import '../providers/student_provider.dart';
import '../utils/class_scope.dart';
import 'document_scanner_screen.dart';

/// ক্লাস/ফরিক ধরে ছাত্র-তালিকা ছাঁকা (খালি মান = ফিল্টার নেই)।
///
/// খাঁটি ফাংশন — প্রোভাইডার/UI ছাড়াই টেস্ট করা যায়; ব্যাচ-স্ক্যানের
/// «বাকি» তালিকা ও স্বয়ংক্রিয় «পরের ছাত্র» — দুটোই একই নিয়ম মানে।
List<Student> filterByClassForik(
  List<Student> students, {
  String className = '',
  String forikNo = '',
}) {
  return [
    for (final s in students)
      if ((className.isEmpty || s.className == className) &&
          (forikNo.isEmpty || s.forikNo == forikNo))
        s,
  ];
}

/// ব্যাচ স্ক্যান — একই ধরনের ডকুমেন্ট (BIRTH/FORM) অনেক ছাত্রের জন্য
/// পরপর স্ক্যান করা। লিস্টে শুধু যাদের এই ডক এখনো নেই তারাই দেখায়;
/// স্ক্যান-সেভ হয়ে ফিরলে লিস্ট নিজেই ছোট হয়ে যায়।
class BatchScanScreen extends StatefulWidget {
  final DocType type;

  const BatchScanScreen({super.key, required this.type});

  @override
  State<BatchScanScreen> createState() => _BatchScanScreenState();
}

class _BatchScanScreenState extends State<BatchScanScreen> {
  final Set<String> _scannedThisSession = {};

  /// ক্লাস/ফরিক ফিল্টার — খালি মানে «সব»।
  String _classSel = '';
  String _forikSel = '';

  /// ক্লাস-তালিকা — প্রোভাইডারের ক্রমেই (getDistinctClasses → class_defs.level)।
  /// এখানে আবার `..sort()` করলে বর্ণানুক্রমে ফিরে যেত ("আদব" আগে, "ইফতা" পরে)।
  List<String> _classes(StudentProvider p) =>
      orderedClassesFromProvider(p.classes, p.students);

  /// ফরিক-তালিকা — সংখ্যার প্রাকৃতিক ক্রমে (১, ২, …, ১০), স্ট্রিং sort নয়।
  List<String> _foriks(StudentProvider p) =>
      foriksForClass(p.students, _classSel);

  /// বাকি ডক-এর তালিকা — ফিল্টারসহ। ব্যাচ-চক্রের «পরের ছাত্র»-ও এটিই মানে।
  List<Student> _pending(StudentProvider p) => filterByClassForik(
        p.students
            .where((s) => p.docOf(s.dakhila, widget.type) == null)
            .toList(),
        className: _classSel,
        forikNo: _forikSel,
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('ব্যাচ স্ক্যান: ${widget.type.label}'),
        backgroundColor: Colors.teal,
      ),
      body: Consumer<StudentProvider>(
        builder: (context, provider, _) {
          final classes = _classes(provider);
          final foriks = _foriks(provider);
          final pending = _pending(provider);
          return Column(
            children: [
              Container(
                width: double.infinity,
                color: Colors.teal.shade50,
                padding: const EdgeInsets.all(10),
                child: Text(
                  'বাকি: ${pending.length} • এই সেশনে স্ক্যান: '
                  '${_scannedThisSession.length}\n'
                  'ক্লাস/ফরিক বেছে নিন — তালিকা ও পরের-স্ক্যান দুটোই সেই অনুযায়ী। '
                  'ছাত্রে ট্যাপ করুন → স্ক্যান হবে → ফিরে এসে পরেরটা করুন।',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('cls-$_classSel'),
                        initialValue: _classSel,
                        isDense: true,
                        decoration: const InputDecoration(
                          labelText: 'ক্লাস',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: [
                          const DropdownMenuItem(
                              value: '', child: Text('সব ক্লাস')),
                          for (final c in classes)
                            DropdownMenuItem(value: c, child: Text(c)),
                        ],
                        onChanged: (v) => setState(() {
                          _classSel = v ?? '';
                          _forikSel = '';
                        }),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('forik-$_classSel-$_forikSel'),
                        initialValue: _forikSel,
                        isDense: true,
                        decoration: const InputDecoration(
                          labelText: 'ফরিক',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: [
                          const DropdownMenuItem(
                              value: '', child: Text('সব ফরিক')),
                          for (final f in foriks)
                            DropdownMenuItem(value: f, child: Text(f)),
                        ],
                        onChanged: (v) =>
                            setState(() => _forikSel = v ?? ''),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: pending.isEmpty
                    ? const Center(
                        child: Text(
                            'এই ধরনের সব ছাত্রের ডকুমেন্ট আছে ✓',
                            textAlign: TextAlign.center),
                      )
                    : ListView.separated(
                        itemCount: pending.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, i) {
                          final s = pending[i];
                          final fresh =
                              _scannedThisSession.contains(s.dakhila);
                          return ListTile(
                            leading: Icon(
                              Icons.description,
                              color: fresh ? Colors.green : Colors.deepOrange,
                            ),
                            title: Text(
                                '${s.dakhila} - ${s.stuName}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold)),
                            subtitle: Text('${s.className} | ফরিক ${s.forikNo}'),
                            trailing: fresh
                                ? const Icon(Icons.check_circle,
                                    color: Colors.green)
                                : const Icon(Icons.chevron_right),
                            onTap: () => _runBatch(context, provider, s),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// ব্যাচ চক্র: স্ক্যান → সেভ → স্বয়ংক্রিয়ভাবে পরের "বাকি" ছাত্রের
  /// স্ক্যান-স্ক্রিন। ইউজার ব্যাক করলে (result != true) চক্র থামে —
  /// ফাঁদে আটকায় না; স্কোপ শেষ হলে উদযাপন-বার্তা।
  Future<void> _runBatch(
      BuildContext context, StudentProvider provider, Student first) async {
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    Student? current = first;
    while (current != null) {
      final s = current;
      final saved = await nav.push(MaterialPageRoute(
          builder: (_) => DocumentScannerScreen(student: s, type: widget.type)));
      if (!mounted) return;
      if (saved != true) break; // ব্যাক/বাতিল — ইউজার বেরিয়ে যেতে চায়
      if (provider.docOf(s.dakhila, widget.type) == null) break; // সেভ হয়নি
      setState(() => _scannedThisSession.add(s.dakhila));

      final pending = _pending(provider);
      if (pending.isEmpty) {
        messenger.showSnackBar(const SnackBar(
            content: Text('🎉 এই স্কোপে সব ডকুমেন্ট সম্পন্ন!')));
        break;
      }
      current = pending.first; // তালিকার ক্রমেই পরের "বাকি"
    }
  }
}