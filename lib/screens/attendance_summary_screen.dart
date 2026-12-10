import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../db/attendance_dao.dart';
import '../models/attendance_models.dart';
import '../models/student.dart';
import '../providers/attendance_provider.dart';
import '../providers/student_provider.dart';
import '../utils/attendance_register_pdf.dart';
import '../widgets/pdf_actions_sheet.dart';

/// **হাজিরা সারসংক্ষেপ** — তারিখ-সীমা ও শ্রেণি/ফরিক ধরে শিক্ষার্থীভিত্তিক
/// হিসাব, আর প্রিন্ট-বান্ধব PDF রেজিস্টার (বাংলা যুক্তাক্ষর ঠিক রাখতে
/// উইজেট-ক্যাপচার পথ)।
class AttendanceSummaryScreen extends StatefulWidget {
  const AttendanceSummaryScreen({super.key});

  @override
  State<AttendanceSummaryScreen> createState() =>
      _AttendanceSummaryScreenState();
}

class _AttendanceSummaryScreenState extends State<AttendanceSummaryScreen> {
  static const _dao = AttendanceDao();

  late String _from;
  late String _to;
  String _className = '';
  String _forik = '';

  List<AttendanceSummaryRow> _rows = const [];
  Map<String, AttendanceDayCount> _days = const {};

  bool _loading = true;
  bool _pulling = false;
  bool _exporting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _from = isoDate(DateTime(now.year, now.month, 1));
    _to = isoDate(now);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_load(pull: true));
    });
  }

  Future<void> _load({bool pull = false}) async {
    setState(() {
      _loading = !pull;
      _pulling = pull;
      _error = null;
    });
    if (pull && mounted) {
      try {
        await context.read<AttendanceProvider>().sync(from: _from, to: _to);
      } on Object {
        // নেট/লগইন ছাড়া pull ব্যর্থ — লোকাল মার্কেই সারসংক্ষেপ দেখানো হবে
      }
    }
    try {
      final rows = await _dao.summary(
        from: _from,
        to: _to,
        className: _className,
        forik: _forik,
      );
      final days = await _dao.dayCounts(from: _from, to: _to);
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _days = days;
      });
    } on Object catch (e) {
      if (mounted) setState(() => _error = 'সারসংক্ষেপ পড়া যায়নি: $e');
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _pulling = false;
        });
      }
    }
  }

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 3),
      lastDate: now,
      initialDateRange: DateTimeRange(
        start: parseIsoDate(_from) ?? now,
        end: parseIsoDate(_to) ?? now,
      ),
      helpText: 'হাজিরার তারিখ-সীমা',
      saveText: 'দেখাও',
    );
    if (picked == null) return;
    setState(() {
      _from = isoDate(picked.start);
      _to = isoDate(picked.end);
    });
    await _load(pull: true);
  }

  Future<void> _preset(int days) async {
    final now = DateTime.now();
    setState(() {
      _from = isoDate(now.subtract(Duration(days: days - 1)));
      _to = isoDate(now);
    });
    await _load(pull: true);
  }

  Future<void> _export() async {
    if (_rows.isEmpty || _exporting) return;
    final p = context.read<StudentProvider>();
    final overlay = Overlay.of(context, rootOverlay: true);
    setState(() => _exporting = true);
    try {
      final path = await AttendanceRegisterPdf.export(
        overlay: overlay,
        rows: _rows,
        from: _from,
        to: _to,
        className: _className,
        forik: _forik,
        institutionName: p.institutionName,
        institutionLogoPath: p.institutionLogoPath,
      );
      if (!mounted) return;
      await PdfActionsSheet.show(
        context,
        path: path,
        title: 'হাজিরা রেজিস্টার তৈরি হয়েছে',
      );
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PDF তৈরি হয়নি: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<StudentProvider>();
    final classes = _classes(p.allStudents);
    final foriks = _foriks(p.allStudents, _className);

    var tp = 0, ta = 0, tl = 0;
    for (final r in _rows) {
      tp += r.present;
      ta += r.absent;
      tl += r.leave;
    }
    final totalMarks = tp + ta + tl;
    final avgPct =
        totalMarks == 0 ? 0 : ((tp * 100) / totalMarks).round();

    return Scaffold(
      appBar: AppBar(
        title: const Text('হাজিরা সারসংক্ষেপ'),
        backgroundColor: Colors.teal,
        actions: [
          if (_exporting)
            const Padding(
              padding: EdgeInsets.all(14),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white),
              ),
            )
          else
            IconButton(
              tooltip: 'PDF রেজিস্টার তৈরি',
              icon: const Icon(Icons.picture_as_pdf_outlined),
              onPressed: _rows.isEmpty ? null : _export,
            ),
        ],
      ),
      body: Column(
        children: [
          _FilterCard(
            from: _from,
            to: _to,
            classes: classes,
            foriks: foriks,
            className: _className,
            forik: _forik,
            onPickRange: _pickRange,
            onPreset: _preset,
            onClass: (v) {
              setState(() {
                _className = v ?? '';
                _forik = '';
              });
              unawaited(_load());
            },
            onForik: (v) {
              setState(() => _forik = v ?? '');
              unawaited(_load());
            },
          ),
          if (_loading || _pulling) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => _load(pull: true),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 18),
                children: [
                  _TotalsCard(
                    students: _rows.length,
                    days: _days.length,
                    present: tp,
                    absent: ta,
                    leave: tl,
                    avgPercent: avgPct,
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(_error!,
                          style: TextStyle(
                              fontSize: 11, color: Colors.red.shade700)),
                    ),
                  const SizedBox(height: 4),
                  if (_rows.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(26),
                      child: Text(
                        'এই সীমায় কোনো হাজিরা নেই।\n\n'
                        'হাজিরা নেওয়ার স্ক্রিনে টিক দিয়ে «সংরক্ষণ» করুন — '
                        'মার্ক এখানে সাথে সাথে দেখাবে; সার্ভার-মার্কও '
                        'টেনে আনা হচ্ছে।',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey.shade700),
                      ),
                    )
                  else
                    for (final r in _rows) _StudentSummaryTile(row: r),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static List<String> _classes(Iterable<Student> all) {
    final level = <String, int>{};
    for (final s in all) {
      final name = s.className;
      if (name.trim().isEmpty) continue;
      final v = int.tryParse(s.classLevel.trim()) ?? 999;
      final old = level[name];
      if (old == null || v < old) level[name] = v;
    }
    final names = level.keys.toList()
      ..sort((a, b) {
        final c = level[a]!.compareTo(level[b]!);
        return c != 0 ? c : a.compareTo(b);
      });
    return names;
  }

  static List<String> _foriks(Iterable<Student> all, String className) {
    final set = <String>{
      for (final s in all)
        if ((className.isEmpty || s.className == className) &&
            s.forikNo.trim().isNotEmpty)
          s.forikNo,
    };
    final list = set.toList()
      ..sort((a, b) =>
          (int.tryParse(a) ?? 9999).compareTo(int.tryParse(b) ?? 9999));
    return list;
  }
}

class _FilterCard extends StatelessWidget {
  final String from;
  final String to;
  final List<String> classes;
  final List<String> foriks;
  final String className;
  final String forik;
  final VoidCallback onPickRange;
  final void Function(int days) onPreset;
  final void Function(String?)? onClass;
  final void Function(String?)? onForik;

  const _FilterCard({
    required this.from,
    required this.to,
    required this.classes,
    required this.foriks,
    required this.className,
    required this.forik,
    required this.onPickRange,
    required this.onPreset,
    this.onClass,
    this.onForik,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        child: Column(
          children: [
            InkWell(
              onTap: onPickRange,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.date_range, size: 18),
                    const SizedBox(width: 6),
                    Text(
                      bengaliRangeLabel(from, to),
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.arrow_drop_down, size: 18),
                  ],
                ),
              ),
            ),
            Wrap(
              spacing: 6,
              children: [
                ActionChip(
                  label: const Text('এই মাস', style: TextStyle(fontSize: 11)),
                  onPressed: () => onPreset(_monthDays()),
                ),
                ActionChip(
                  label: const Text('গত ৩০ দিন', style: TextStyle(fontSize: 11)),
                  onPressed: () => onPreset(30),
                ),
                ActionChip(
                  label: const Text('গত ৭ দিন', style: TextStyle(fontSize: 11)),
                  onPressed: () => onPreset(7),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: className.isEmpty ? null : className,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'শ্রেণি',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('সব শ্রেণি')),
                      for (final c in classes)
                        DropdownMenuItem(value: c, child: Text(c)),
                    ],
                    onChanged: onClass,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('sum-forik-$className'),
                    initialValue: forik.isEmpty ? null : forik,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'ফরিক',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('সব ফরিক')),
                      for (final f in foriks)
                        DropdownMenuItem(value: f, child: Text('ফরিক $f')),
                    ],
                    onChanged: onForik,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static int _monthDays() {
    final now = DateTime.now();
    return now.day;
  }
}

class _TotalsCard extends StatelessWidget {
  final int students;
  final int days;
  final int present;
  final int absent;
  final int leave;
  final int avgPercent;

  const _TotalsCard({
    required this.students,
    required this.days,
    required this.present,
    required this.absent,
    required this.leave,
    required this.avgPercent,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        child: Column(
          children: [
            Row(
              children: [
                _pill('শিক্ষার্থী', students, Colors.teal.shade700),
                _pill('দিন', days, Colors.blueGrey.shade600),
                _pill('উপস্থিতি', avgPercent, Colors.green.shade700,
                    suffix: '%'),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                _pill('উপস্থিত মার্ক', present, Colors.green.shade700,
                    compact: true),
                _pill('অনুপস্থিত', absent, Colors.red.shade700,
                    compact: true),
                _pill('ছুটি', leave, Colors.orange.shade800, compact: true),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _pill(String label, int value, Color color,
      {String suffix = '', bool compact = false}) {
    return Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: EdgeInsets.symmetric(vertical: compact ? 3 : 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          children: [
            Text(
              '${toBnDigits(value)}$suffix',
              style: TextStyle(
                  fontSize: compact ? 12.5 : 15,
                  fontWeight: FontWeight.w800,
                  color: color),
            ),
            Text(label,
                style: TextStyle(
                    fontSize: compact ? 9 : 9.5,
                    color: color.withValues(alpha: 0.9))),
          ],
        ),
      ),
    );
  }
}

class _StudentSummaryTile extends StatelessWidget {
  final AttendanceSummaryRow row;

  const _StudentSummaryTile({required this.row});

  @override
  Widget build(BuildContext context) {
    final pct = row.presentPercent;
    final color = pct >= 90
        ? Colors.green.shade700
        : pct >= 75
            ? Colors.teal.shade700
            : pct >= 50
                ? Colors.orange.shade800
                : Colors.red.shade700;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2.5),
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  row.stuName.trim().isEmpty ? row.dakhila : row.stuName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                '${toBnDigits(pct)}%',
                style: TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w800, color: color),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${row.dakhila} · ${row.className}'
                  '${row.forikNo.isEmpty ? '' : ' · ফরিক ${toBnDigits(row.forikNo)}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(fontSize: 10, color: Colors.black54),
                ),
              ),
              Text(
                'উ ${toBnDigits(row.present)} · '
                'অ ${toBnDigits(row.absent)} · '
                'ছু ${toBnDigits(row.leave)}',
                style: const TextStyle(fontSize: 10, color: Colors.black54),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: pct / 100,
              minHeight: 5,
              backgroundColor: color.withValues(alpha: 0.12),
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }
}
