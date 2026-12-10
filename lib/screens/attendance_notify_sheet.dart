import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/attendance_models.dart';
import '../models/student.dart';
import '../providers/attendance_provider.dart';
import '../providers/student_provider.dart';
import '../providers/teacher_provider.dart';
import '../services/whatsapp_template_service.dart';
import '../utils/contact_helper.dart';

/// হাজিরা-সেভের পরে **অনুপস্থিত শিক্ষার্থীর অভিভাবক**কে হোয়াটসঅ্যাপ নোটিশ।
///
/// কেন ক্রমিক: WhatsApp-এ এক ক্লিকে অনেক নম্বরে পাঠানোর বৈধ API নেই — তাই
/// প্রতিজনের জন্য বার্তা প্রস্তুত অবস্থায় `wa.me` খোলে, পাঠানোর পরে
/// «পরের জন»। কাকে জানানো হয়েছে তা `attendance_notice_log`-এ লেখা হয়,
/// তাই একই দিনে আবার একই অভিভাবক তালিকার শুরুতে আসে না।
Future<void> showAttendanceNotifySheet(
  BuildContext context, {
  required String date,
  required List<Student> students,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => _AttendanceNotifySheet(date: date, students: students),
  );
}

class _AttendanceNotifySheet extends StatefulWidget {
  final String date;
  final List<Student> students;

  const _AttendanceNotifySheet({required this.date, required this.students});

  @override
  State<_AttendanceNotifySheet> createState() => _AttendanceNotifySheetState();
}

class _AttendanceNotifySheetState extends State<_AttendanceNotifySheet> {
  final Set<String> _sent = <String>{};
  List<String> _queue = <String>[];
  int _pos = 0;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    final notified = context.read<AttendanceProvider>().notified;
    _sent.addAll(notified.where((d) => widget.students.any((s) => s.dakhila == d)));
  }

  String? _intlOf(Student s) {
    final intl = ContactHelper.normalizeBdMobile(s.guardianMobile.trim());
    if (intl == null) return null;
    if (intl.startsWith('880')) return intl.length == 13 ? intl : null;
    return intl.length >= 10 ? intl : null;
  }

  String _messageFor(Student s) {
    final inst = context.read<StudentProvider>().institutionName;
    final teacher = context.read<TeacherProvider>().find(s.className, s.forikNo);
    final tmpl = WhatsAppNoticeTemplate.defaults.firstWhere(
      (t) => t.type == WhatsAppNoticeType.absence,
      orElse: () => WhatsAppNoticeTemplate.defaults.first,
    );
    return tmpl.buildMessage(
      student: s,
      institutionName: inst,
      teacherName: teacher?.displayName,
      teacherMobile: teacher?.mobile,
      dateLabel: bengaliDateLabel(widget.date),
    );
  }

  Student? _byDakhila(String dakhila) {
    for (final s in widget.students) {
      if (s.dakhila == dakhila) return s;
    }
    return null;
  }

  Future<void> _open(Student s) async {
    final intl = _intlOf(s);
    if (intl == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${s.stuName}: সঠিক মোবাইল নেই')),
      );
      return;
    }
    final ok = await ContactHelper.openWhatsAppChat(intl, text: _messageFor(s));
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('হোয়াটসঅ্যাপ খোলা যায়নি')),
      );
      return;
    }
    await context.read<AttendanceProvider>().markNotified(
          s.dakhila,
          byName: context.read<TeacherProvider>().find(s.className, s.forikNo)
                  ?.displayName ??
              '',
        );
    if (mounted) setState(() => _sent.add(s.dakhila));
  }

  void _start() {
    final list = widget.students
        .where((s) => !_sent.contains(s.dakhila) && _intlOf(s) != null)
        .map((s) => s.dakhila)
        .toList();
    if (list.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('পাঠানোর মতো নতুন অভিভাবক নেই — সবাইকে জানানো হয়েছে')),
      );
      return;
    }
    setState(() {
      _queue = list;
      _pos = 0;
      _started = true;
    });
    final first = _byDakhila(_queue[0]);
    if (first != null) _open(first);
  }

  void _next() {
    if (_pos + 1 >= _queue.length) {
      setState(() {
        _queue = <String>[];
        _pos = 0;
        _started = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('সবাইকে জানানো শেষ ✓')),
      );
      return;
    }
    setState(() => _pos++);
    final s = _byDakhila(_queue[_pos]);
    if (s != null) _open(s);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final valid = widget.students.where((s) => _intlOf(s) != null).length;
    final left = widget.students.where((s) => !_sent.contains(s.dakhila)).length;
    final busy = _queue.isNotEmpty;
    final current = busy && _pos < _queue.length ? _byDakhila(_queue[_pos]) : null;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.green.shade50,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.mark_chat_unread_outlined,
                        color: Colors.green.shade700),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'অনুপস্থিত ${toBnDigits(widget.students.length)} জন',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        Text(
                          '${bengaliDateLabel(widget.date)} · '
                          'সঠিক নম্বর $valid'
                          '${left > 0 ? ' · বাকি ${toBnDigits(left)}' : ''}',
                          style: const TextStyle(
                              fontSize: 11.5, color: Colors.black54),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'বন্ধ',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 10),
            if (busy)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.orange.shade50,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.play_circle, color: Colors.orange),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'চলছে ${toBnDigits(_pos + 1)}/${toBnDigits(_queue.length)}: '
                        '${current?.stuName ?? ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                itemCount: widget.students.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final s = widget.students[i];
                  final intl = _intlOf(s);
                  final done = _sent.contains(s.dakhila);
                  return ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: Icon(
                      done ? Icons.check_circle : Icons.chat,
                      color: done ? Colors.green : Colors.grey.shade600,
                    ),
                    title: Text(
                      s.stuName.isEmpty ? s.dakhila : s.stuName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5),
                    ),
                    subtitle: Text(
                      '${s.dakhila} · ${s.className}'
                      '${s.forikNo.isEmpty ? '' : ' · ফরিক ${s.forikNo}'} · '
                      '${intl == null ? 'মোবাইল নেই' : s.guardianMobile.trim()}'
                      '${done ? ' · জানানো ✓' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: intl == null ? Colors.redAccent : Colors.black54,
                      ),
                    ),
                    trailing: IconButton(
                      tooltip: 'এই অভিভাবককে WhatsApp',
                      icon: Icon(Icons.send,
                          size: 18,
                          color: intl == null
                              ? Colors.grey.shade400
                              : Colors.green.shade700),
                      onPressed: intl == null ? null : () => _open(s),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'প্রত্যেকের জন্য wa.me আলাদা খুলবে — পাঠিয়ে «পরের জন» '
                      'চাপুন। কাকে জানানো হয়েছে তা সংরক্ষিত থাকে।',
                      style:
                          TextStyle(fontSize: 10.5, color: Colors.grey.shade700),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: Colors.green.shade700),
                    icon: Icon(busy ? Icons.skip_next : Icons.send, size: 18),
                    label: Text(busy ? 'পরের জন' : 'একসাথে শুরু'),
                    onPressed: valid == 0
                        ? null
                        : (busy ? _next : (_started ? null : _start)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
