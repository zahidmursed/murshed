import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/attendance_models.dart';
import '../models/student.dart';
import '../providers/attendance_provider.dart';
import '../providers/student_provider.dart';
import '../services/sync_service.dart';
import '../utils/class_scope.dart';
import 'attendance_notify_sheet.dart';
import 'attendance_summary_screen.dart';

/// **দৈনিক হাজিরা (ধাপ ১)** — শ্রেণি/ফরিক ধরে শিক্ষার্থীদের উপস্থিতি।
///
/// অফলাইন-ফার্স্ট: টিক দিলে আগে ফোনের DB-তে জমা হয়, সুযোগ পেলে সার্ভারে যায়;
/// নেট না-থাকলেও হাজিরা হারায় না। সেভের পরে অনুপস্থিতদের অভিভাবককে
/// WhatsApp নোটিশের প্রস্তাব (সেটিংস থেকে বন্ধ করা যায়)।
class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen({super.key});

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<AttendanceProvider>().open();
    });
  }

  /// ফেজ ১: নিষ্ক্রিয় (অফ) ছাত্র রোস্টারে আসে না — পুরোনো হাজিরা রিপোর্টে অটুট।
  List<Student> _visible(StudentProvider p, AttendanceProvider a) => [
        for (final s in p.allStudents)
          if (s.isActive &&
              (a.className.isEmpty || s.className == a.className) &&
              (a.forik.isEmpty || s.forikNo == a.forik))
            s,
      ];

  Future<void> _pickDate(AttendanceProvider a) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: parseIsoDate(a.date) ?? now,
      firstDate: DateTime(now.year - 3),
      lastDate: now,
      helpText: 'হাজিরার তারিখ বাছুন',
    );
    if (picked == null) return;
    await a.setDate(isoDate(picked));
    unawaited(a.sync(from: a.date, to: a.date));
  }

  Future<void> _shiftDay(AttendanceProvider a, int delta) async {
    final d = parseIsoDate(a.date) ?? DateTime.now();
    final next = d.add(Duration(days: delta));
    if (delta > 0 && next.isAfter(DateTime.now())) return;
    await a.setDate(isoDate(next));
    unawaited(a.sync(from: a.date, to: a.date));
  }

  Future<void> _save(AttendanceProvider a, List<Student> list) async {
    final sync = context.read<SyncService>();
    final who = sync.settings.teacherName.trim().isNotEmpty
        ? sync.settings.teacherName.trim()
        : sync.settings.email.trim();
    final outcome = await a.save(list, markedBy: who);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(outcome.message)),
    );
    if (outcome.absent.isNotEmpty && sync.settings.attendanceNotifyPrompt) {
      await showAttendanceNotifySheet(
        context,
        date: a.date,
        students: outcome.absent,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<StudentProvider>();
    final a = context.watch<AttendanceProvider>();
    final list = _visible(p, a);
    final counts = a.countsFor(list);
    final unmarked = list.length - counts.total;

    final classes = sortedClasses(p.allStudents);
    final foriks = foriksForClass(p.allStudents, a.className);

    return Scaffold(
      appBar: AppBar(
        title: const Text('দৈনিক হাজিরা'),
        backgroundColor: Colors.teal,
        actions: [
          IconButton(
            tooltip: 'সারসংক্ষেপ ও PDF রেজিস্টার',
            icon: const Icon(Icons.insert_chart_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => const AttendanceSummaryScreen()),
            ),
          ),
          a.syncing
              ? const Padding(
                  padding: EdgeInsets.all(14),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  ),
                )
              : IconButton(
                  tooltip: 'সার্ভার থেকে হালনাগাদ',
                  icon: const Icon(Icons.sync),
                  onPressed: a.sync,
                ),
        ],
      ),
      body: Column(
        children: [
          _DateScopeCard(
            a: a,
            classes: classes,
            foriks: foriks,
            total: list.length,
            counts: counts,
            unmarked: unmarked,
            onPickDate: () => _pickDate(a),
            onPrev: () => _shiftDay(a, -1),
            onNext: () => _shiftDay(a, 1),
          ),
          if (a.loading) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: list.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        p.allStudents.isEmpty
                            ? 'শিক্ষার্থী তালিকা এখনো খালি — আগে তালিকা\n'
                                'ইমপোর্ট/সিঙ্ক করুন, তারপর হাজিরা নিন।'
                            : 'এই শ্রেণি/ফরিকে কোনো শিক্ষার্থী নেই।',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey.shade700),
                      ),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: () => a.sync(),
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(8, 6, 8, 16),
                      itemCount: list.length,
                      itemBuilder: (_, i) {
                        final s = list[i];
                        return _StudentAttTile(
                          student: s,
                          status: a.statusOf(s.dakhila),
                          pending: a.isPending(s.dakhila),
                          onPick: (st) => a.setStatus(s.dakhila, st),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
      bottomNavigationBar: _BottomBar(
        a: a,
        draftCount: a.hasDraft
            ? _visible(p, a).where((s) => a.isPending(s.dakhila)).length
            : 0,
        canSave: a.hasDraft && !a.saving,
        onAllPresent: () => a.markAllPresent(list),
        onSave: () => _save(a, list),
      ),
    );
  }
}

class _DateScopeCard extends StatelessWidget {
  final AttendanceProvider a;
  final List<String> classes;
  final List<String> foriks;
  final int total;
  final AttendanceDayCount counts;
  final int unmarked;
  final VoidCallback onPickDate;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  const _DateScopeCard({
    required this.a,
    required this.classes,
    required this.foriks,
    required this.total,
    required this.counts,
    required this.unmarked,
    required this.onPickDate,
    required this.onPrev,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'আগের দিন',
                  visualDensity: VisualDensity.compact,
                  onPressed: onPrev,
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: InkWell(
                    onTap: onPickDate,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        children: [
                          Text(
                            bengaliDateLabel(a.date),
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.bold),
                          ),
                          Text(
                            'ছাত্র ${toBnDigits(total)} · বাকি ${toBnDigits(unmarked)}',
                            style: const TextStyle(
                                fontSize: 10.5, color: Colors.black54),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'পরের দিন',
                  visualDensity: VisualDensity.compact,
                  onPressed: onNext,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: a.className.isEmpty ? null : a.className,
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
                    onChanged: (v) =>
                        a.setScope(className: v ?? ''),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('att-forik-${a.className}'),
                    initialValue: a.forik.isEmpty ? null : a.forik,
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
                    onChanged: (v) => a.setScope(forik: v ?? ''),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _CountChip(
                  label: 'উপস্থিত',
                  count: counts.present,
                  color: Colors.green.shade700,
                ),
                _CountChip(
                  label: 'অনুপস্থিত',
                  count: counts.absent,
                  color: Colors.red.shade700,
                ),
                _CountChip(
                  label: 'ছুটি',
                  count: counts.leave,
                  color: Colors.orange.shade800,
                ),
                if (a.syncing)
                  const Text('সিঙ্ক হচ্ছে…',
                      style:
                          TextStyle(fontSize: 10.5, color: Colors.blueGrey)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CountChip extends StatelessWidget {
  final String label;
  final int count;
  final Color color;

  const _CountChip({
    required this.label,
    required this.count,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        margin: const EdgeInsets.only(right: 6),
        padding: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          children: [
            Text(
              toBnDigits(count),
              style: TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w800, color: color),
            ),
            Text(label,
                style: TextStyle(
                    fontSize: 9.5, color: color.withValues(alpha: 0.9))),
          ],
        ),
      ),
    );
  }
}

class _StudentAttTile extends StatelessWidget {
  final Student student;
  final AttendanceStatus? status;
  final bool pending;
  final void Function(AttendanceStatus) onPick;

  const _StudentAttTile({
    required this.student,
    required this.status,
    required this.pending,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final color = _colorOf(status);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 2.5),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(10),
        border: Border(
          left: BorderSide(
              color: status == null ? Colors.transparent : color, width: 4),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 7, 4, 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    student.stuName.isEmpty ? student.dakhila : student.stuName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    '${student.dakhila} · ${student.className}'
                    '${student.forikNo.isEmpty ? '' : ' · ফরিক ${student.forikNo}'}'
                    '${pending ? ' · পাঠানো-বাকি' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      color: pending ? Colors.orange.shade800 : Colors.black54,
                    ),
                  ),
                ],
              ),
            ),
          ),
          for (final st in AttendanceStatus.values)
            _StatusButton(
              status: st,
              selected: status == st,
              onTap: () => onPick(st),
            ),
          const SizedBox(width: 6),
        ],
      ),
    );
  }

  static Color _colorOf(AttendanceStatus? st) {
    switch (st) {
      case AttendanceStatus.present:
        return Colors.green.shade700;
      case AttendanceStatus.absent:
        return Colors.red.shade700;
      case AttendanceStatus.leave:
        return Colors.orange.shade800;
      case null:
        return Colors.grey;
    }
  }
}

class _StatusButton extends StatelessWidget {
  final AttendanceStatus status;
  final bool selected;
  final VoidCallback onTap;

  const _StatusButton({
    required this.status,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      AttendanceStatus.present => Colors.green.shade700,
      AttendanceStatus.absent => Colors.red.shade700,
      AttendanceStatus.leave => Colors.orange.shade800,
    };
    final label = switch (status) {
      AttendanceStatus.present => 'উ',
      AttendanceStatus.absent => 'অ',
      AttendanceStatus.leave => 'ছু',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 34,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? color : color.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color: selected ? color : color.withValues(alpha: 0.35)),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: selected ? Colors.white : color,
            ),
          ),
        ),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  final AttendanceProvider a;
  final int draftCount;
  final bool canSave;
  final VoidCallback onAllPresent;
  final VoidCallback onSave;

  const _BottomBar({
    required this.a,
    required this.draftCount,
    required this.canSave,
    required this.onAllPresent,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
        decoration: BoxDecoration(
          color: Theme.of(context).scaffoldBackgroundColor,
          border: Border(top: BorderSide(color: Colors.grey.shade300)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (a.lastError != null)
              Row(
                children: [
                  Icon(Icons.error_outline,
                      size: 14, color: Colors.red.shade700),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      a.lastError!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(fontSize: 10, color: Colors.red.shade700),
                    ),
                  ),
                  if (a.pending > 0)
                    TextButton(
                      onPressed: a.retryFailed,
                      child: const Text('আবার চেষ্টা',
                          style: TextStyle(fontSize: 11)),
                    ),
                ],
              ),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'টিক ${toBnDigits(draftCount)} · '
                        'পাঠানো-বাকি ${toBnDigits(a.pending)}',
                        style: const TextStyle(
                            fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                      Text(
                        a.pending > 0
                            ? 'নেট পেলে সার্ভারে যাবে — ফোনে সংরক্ষিত'
                            : 'সার্ভারে মিলে আছে ✓',
                        style: TextStyle(
                            fontSize: 9.5, color: Colors.grey.shade700),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: a.saving ? null : onAllPresent,
                  icon: const Icon(Icons.done_all, size: 18),
                  label: const Text('সব উপস্থিত'),
                ),
                const SizedBox(width: 4),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: Colors.teal.shade700),
                  onPressed: canSave ? onSave : null,
                  icon: a.saving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.save_outlined, size: 18),
                  label: const Text('সংরক্ষণ'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
