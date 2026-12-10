import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/student.dart';
import '../providers/student_provider.dart';
import '../providers/teacher_provider.dart';
import '../services/whatsapp_template_service.dart';
import '../utils/class_scope.dart';
import '../utils/contact_helper.dart';

/// **ব্যাচ/বাল্ক অভিভাবক হোয়াটসঅ্যাপ নোটিশ** — ক্লাস/ফরিক ধরে ছাত্র বেছে
/// একই টেমপ্লেটে একজনের পর একজন অভিভাবকের নম্বরে `wa.me` বার্তা খোলে।
///
/// কেন আলাদা খোলা লাগে: ব্যক্তিগত WhatsApp-এ ব্রাউজার থেকে এক-ক্লিকে অনেক
/// নম্বরে পাঠানোর বৈধ API নেই। তাই এখানে **ক্রমিক কিউ** — প্রতিটির জন্য
/// বার্তা প্রস্তুত অবস্থায় WhatsApp খোলে, পাঠানোর পরে "পরের জন"।
class BulkNoticeScreen extends StatefulWidget {
  const BulkNoticeScreen({super.key});

  @override
  State<BulkNoticeScreen> createState() => _BulkNoticeScreenState();
}

class _BulkNoticeScreenState extends State<BulkNoticeScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();

  String _class = '';
  String _forik = '';
  String _query = '';
  WhatsAppNoticeType _type = WhatsAppNoticeType.absence;

  final Set<String> _selected = {};
  final Set<String> _sent = {};

  /// চলমান কিউ (দাখিলা-তালিকা) — ০ মানে চলছে না।
  List<String> _queue = [];
  int _queuePos = 0;

  @override
  void initState() {
    super.initState();
    final p = context.read<StudentProvider>();
    _class = p.selectedClass;
    _forik = p.selectedForik;
    // শিক্ষক-তালিকা আগেই লোড — প্রতি বার্তায় শিক্ষকের নাম/মোবাইল যোগ হবে
    context.read<TeacherProvider>().ensureLoaded();
    _searchCtrl.addListener(() {
      final v = _searchCtrl.text.trim();
      if (v != _query) setState(() => _query = v);
    });
    _noteCtrl.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  /// `8801XXXXXXXXX` — সঠিক ১৩-সংখ্যার বাংলাদেশি মোবাইল।
  static String? _intlOf(Student s) {
    final intl = ContactHelper.normalizeBdMobile(s.guardianMobile.trim());
    if (intl == null) return null;
    if (intl.startsWith('880')) {
      return intl.length == 13 ? intl : null;
    }
    return intl.length >= 10 ? intl : null;
  }

  String _messageFor(Student s) {
    final inst = context.read<StudentProvider>().institutionName;
    final teacher = context.read<TeacherProvider>().find(s.className, s.forikNo);
    final tmpl = WhatsAppNoticeTemplate.defaults.firstWhere(
      (t) => t.type == _type,
      orElse: () => WhatsAppNoticeTemplate.defaults.first,
    );
    final base = tmpl.buildMessage(
      student: s,
      institutionName: inst,
      teacherName: teacher?.displayName,
      teacherMobile: teacher?.mobile,
    );
    final note = _noteCtrl.text.trim();
    return note.isEmpty ? base : '$base\n\n📌 $note';
  }

  List<Student> _baseList(StudentProvider p) => p.allStudents;

  List<Student> _filteredList(StudentProvider p) {
    final q = _query.toLowerCase();
    return _baseList(p).where((s) {
      if (_class.isNotEmpty && s.className != _class) return false;
      if (_forik.isNotEmpty && s.forikNo != _forik) return false;
      if (q.isEmpty) return true;
      return s.dakhila.toLowerCase().contains(q) ||
          s.stuName.toLowerCase().contains(q) ||
          s.stuNameEn.toLowerCase().contains(q) ||
          s.guardianMobile.toLowerCase().contains(q);
    }).toList();
  }

  List<Student> _selectedStudents(StudentProvider p) =>
      _baseList(p).where((s) => _selected.contains(s.dakhila)).toList();

  Future<void> _openOne(Student s) async {
    final intl = _intlOf(s);
    if (intl == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${s.stuName}: সঠিক মোবাইল নেই')),
      );
      return;
    }
    final ok = await ContactHelper.openWhatsAppChat(intl, text: _messageFor(s));
    if (!mounted) return;
    if (ok) {
      setState(() => _sent.add(s.dakhila));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('হোয়াটসঅ্যাপ খোলা যায়নি')),
      );
    }
  }

  Future<void> _startQueue(StudentProvider p) async {
    final list = _selectedStudents(p)
        .where((s) => _sent.contains(s.dakhila) == false)
        .where((s) => _intlOf(s) != null)
        .toList();
    if (list.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('পাঠানোর মতো ছাত্র নেই (বাছাই / সঠিক মোবাইল দেখুন)')),
      );
      return;
    }
    setState(() {
      _queue = list.map((s) => s.dakhila).toList();
      _queuePos = 0;
    });
    await _openQueueCurrent();
  }

  Future<void> _openQueueCurrent() async {
    if (_queuePos < 0 || _queuePos >= _queue.length) return;
    final p = context.read<StudentProvider>();
    final matches = _baseList(p).where((x) => x.dakhila == _queue[_queuePos]);
    if (matches.isEmpty) return;
    await _openOne(matches.first);
  }

  void _nextInQueue() {
    if (_queuePos + 1 >= _queue.length) {
      setState(() {
        _queue = [];
        _queuePos = 0;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('কিউ শেষ — সবাইকে খোলা হয়েছে ✓')),
      );
      return;
    }
    setState(() => _queuePos++);
    _openQueueCurrent();
  }

  Future<void> _sendSingle(Student s) => _openOne(s);

  @override
  Widget build(BuildContext context) {
    final p = context.watch<StudentProvider>();
    final all = _baseList(p);
    final filtered = _filteredList(p);

    // ক্লাসের ক্রম প্রোভাইডার থেকে (getDistinctClasses → class_defs.level) —
    // এখানে আবার `..sort()` করলে বর্ণানুক্রমে ফিরে যেত ("আদব" আগে)।
    final classNames = orderedClassesFromProvider(p.classes, all);
    final forikSet = all
        .where((s) => _class.isEmpty || s.className == _class)
        .map((s) => s.forikNo)
        .where((f) => f.isNotEmpty)
        .toSet()
        .toList()
      ..sort((a, b) => (int.tryParse(a) ?? 9999).compareTo(int.tryParse(b) ?? 9999));

    final selected = _selectedStudents(p);
    final validSelected = selected.where((s) => _intlOf(s) != null).length;
    final invalidSelected = selected.length - validSelected;

    return Scaffold(
      appBar: AppBar(
        title: const Text('হোয়াটসঅ্যাপ বাল্ক নোটিশ'),
        backgroundColor: Colors.green.shade700,
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
              itemCount: filtered.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _scopeCard(p, classNames, forikSet),
                      const SizedBox(height: 8),
                      _selectionCard(filtered, selected, validSelected,
                          invalidSelected),
                      if (_queue.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        _queueCard(),
                      ],
                      const SizedBox(height: 4),
                      const Text('ছাত্র বাছুন (টিক দিন):',
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 4),
                    ],
                  );
                }
                final s = filtered[i - 1];
                final intl = _intlOf(s);
                final isSent = _sent.contains(s.dakhila);
                return CheckboxListTile(
                  dense: true,
                  value: _selected.contains(s.dakhila),
                  onChanged: (v) => setState(() {
                    if (v == true) {
                      _selected.add(s.dakhila);
                    } else {
                      _selected.remove(s.dakhila);
                    }
                  }),
                  secondary: Icon(
                    isSent ? Icons.check_circle : Icons.chat,
                    color: isSent ? Colors.green : Colors.grey.shade600,
                  ),
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          s.stuName.isEmpty ? s.dakhila : s.stuName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'শুধু এই অভিভাবককে পাঠান',
                        icon: Icon(Icons.send,
                            size: 16,
                            color: intl == null
                                ? Colors.grey.shade400
                                : Colors.green.shade700),
                        onPressed: intl == null ? null : () => _sendSingle(s),
                      ),
                    ],
                  ),
                  subtitle: Text(
                    '${s.dakhila} · ${s.className}'
                    '${s.forikNo.isEmpty ? '' : ' · ফরিক ${s.forikNo}'} · '
                    '${intl == null ? 'মোবাইল নেই' : s.guardianMobile.trim()}'
                    '${isSent ? ' · পাঠানো ✓' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: intl == null ? Colors.redAccent : Colors.black54,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
      bottomSheet: _bottomBar(p, selected, validSelected),
    );
  }

  Widget _scopeCard(StudentProvider p, List<String> classNames, List<String> foriks) {
    final noteLen = _noteCtrl.text.trim().length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('স্কোপ ও টেমপ্লেট',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _class.isEmpty ? null : _class,
                    isExpanded: true,
                    decoration: const InputDecoration(
                        labelText: 'ক্লাস', isDense: true,
                        border: OutlineInputBorder()),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('সব ক্লাস')),
                      for (final c in classNames)
                        DropdownMenuItem(value: c, child: Text(c)),
                    ],
                    onChanged: (v) => setState(() {
                      _class = v ?? '';
                      _forik = '';
                    }),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    // ক্লাস বদলালে ফরিক-ফিল্ড নতুন করে বসে (নইলে পুরোনো
                    // ফরিক দেখাত, অথচ ফিল্টার ইতিমধ্যে খালি হয়ে গেছে)
                    key: ValueKey('forik-$_class'),
                    initialValue: _forik.isEmpty ? null : _forik,
                    isExpanded: true,
                    decoration: const InputDecoration(
                        labelText: 'ফরিক', isDense: true,
                        border: OutlineInputBorder()),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('সব ফরিক')),
                      for (final f in foriks)
                        DropdownMenuItem(value: f, child: Text('ফরিক $f')),
                    ],
                    onChanged: (v) => setState(() => _forik = v ?? ''),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<WhatsAppNoticeType>(
              initialValue: _type,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'নোটিশ টেমপ্লেট', isDense: true,
                  border: OutlineInputBorder()),
              items: [
                for (final t in WhatsAppNoticeTemplate.defaults)
                  DropdownMenuItem(
                    value: t.type,
                    child: Text('${t.title} — ${t.description}',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() => _type = v ?? _type),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _noteCtrl,
              maxLines: 2,
              maxLength: 300,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                labelText: 'অতিরিক্ত লাইন (ঐচ্ছিক) — সব বার্তার শেষে যোগ হবে',
                border: OutlineInputBorder(),
                isDense: true,
                counterText: '',
              ),
            ),
            if (noteLen > 0)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('অতিরিক্ত $noteLen অক্ষর',
                    style: const TextStyle(fontSize: 10, color: Colors.black45)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _selectionCard(List<Student> filtered, List<Student> selected,
      int validSelected, int invalidSelected) {
    final filteredUnsent = filtered.where((s) => !_sent.contains(s.dakhila)).length;
    return Card(
      color: Colors.green.shade50,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _searchCtrl,
              decoration: const InputDecoration(
                hintText: 'দাখিলা / নাম / মোবাইল সার্চ',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
                isDense: true,
                filled: true,
                fillColor: Colors.white,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('দেখানো: ${filtered.length} জন',
                    style: const TextStyle(fontSize: 12)),
                Text('বাছাই: ${selected.length}',
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.bold)),
                if (invalidSelected > 0)
                  Text('· মোবাইল নেই: $invalidSelected',
                      style: const TextStyle(
                          fontSize: 12, color: Colors.redAccent)),
                if (_sent.isNotEmpty)
                  Text('· পাঠানো: ${_sent.length}',
                      style: const TextStyle(
                          fontSize: 12, color: Colors.green)),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.done_all, size: 18),
                  label: Text('দেখানো সব ($filteredUnsent)'),
                  onPressed: filteredUnsent == 0
                      ? null
                      : () => setState(() {
                            for (final s in filtered) {
                              _selected.add(s.dakhila);
                            }
                          }),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.clear_all, size: 18),
                  label: const Text('বাছাই বাতিল'),
                  onPressed: _selected.isEmpty
                      ? null
                      : () => setState(_selected.clear),
                ),
              ],
            ),
            const Text(
              'প্রতিটি নম্বরে WhatsApp আলাদা করে খুলবে (wa.me); পাঠানোর পর '
              '«পরের জন» চাপুন। ব্রাউজার থেকে এক ক্লিকে সবাইকে পাঠানোর বৈধ '
              'উপায় নেই — তাই এই ক্রমিক ব্যবস্থা।',
              style: TextStyle(fontSize: 10.5, color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }

  Widget _queueCard() {
    final p = context.read<StudentProvider>();
    final matches = _baseList(p).where((x) => x.dakhila == _queue[_queuePos]);
    final name = matches.isEmpty ? _queue[_queuePos] : matches.first.stuName;
    return Card(
      color: Colors.orange.shade50,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            const Icon(Icons.play_circle, color: Colors.orange),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'চলছে ${_queuePos + 1}/${_queue.length}: $name',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),
            TextButton(
              onPressed: _nextInQueue,
              child: Text(_queuePos + 1 >= _queue.length ? 'শেষ করুন' : 'পরের জন'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottomBar(StudentProvider p, List<Student> selected, int validSelected) {
    final canStart = validSelected > 0;
    final busy = _queue.isNotEmpty;
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        decoration: BoxDecoration(
          color: Theme.of(context).scaffoldBackgroundColor,
          border: Border(top: BorderSide(color: Colors.grey.shade300)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('বাছাই ${selected.length} · সঠিক নম্বর $validSelected',
                      style: const TextStyle(fontSize: 11)),
                  if (busy)
                    Text('কিউ: ${_queuePos + 1}/${_queue.length}',
                        style: TextStyle(
                            fontSize: 11, color: Colors.orange.shade800)),
                ],
              ),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                  backgroundColor: Colors.green.shade700),
              icon: Icon(busy ? Icons.skip_next : Icons.send, size: 18),
              label: Text(busy ? 'পরের জন' : 'পাঠানো শুরু'),
              onPressed: !canStart
                  ? null
                  : () {
                      if (busy) {
                        _nextInQueue();
                      } else {
                        _startQueue(p);
                      }
                    },
            ),
          ],
        ),
      ),
    );
  }
}
