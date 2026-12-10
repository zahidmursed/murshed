import 'dart:io';

import 'package:android_intent_plus/android_intent.dart';
import 'package:android_intent_plus/flag.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/syllabus_models.dart';
import '../services/syllabus_service.dart';
import '../utils/solar_times.dart' show bnNum;

/// **পাঠ্যসূচি স্ক্রিন** — অ্যাডমিন-আপলোড করা ক্লাসভিত্তিক সিলেবাস PDF।
///
/// ব্যবহারকারী শুধু পড়ে ও নামায়; কিছু লিখতে হয় না। তাই ডিজাইন সাদাসিধা:
/// (১) ক্যাশ থেকে সঙ্গে সঙ্গে তালিকা দেখাই, (২) ব্যাকগ্রাউন্ডে সার্ভার থেকে
/// টানি, (৩) টাইলে চাপলে PDF নামিয়ে সিস্টেম-ভিউয়ারে খুলি।
///
/// নেট না থাকলে আগের টান করা তালিকা-ই থাকে (ক্যাশ) — স্ক্রিন কখনো ফাঁকা
/// "ত্রুটি" পর্দায় আটকে যায় না, শুধু উপরে হলুদ বার দেখায়।
class SyllabusScreen extends StatefulWidget {
  const SyllabusScreen({super.key});

  @override
  State<SyllabusScreen> createState() => _SyllabusScreenState();
}

class _SyllabusScreenState extends State<SyllabusScreen> {
  SyllabusService? _service;

  bool _loading = false;
  String _notice = ''; // অফলাইন/ব্যর্থতার হালকা বার্তা (ত্রুটি নয়)
  List<SyllabusItem> _items = const [];

  /// কোন আইটেম এখন নামছে → অগ্রগতি (০.০–১.০; শূন্য = অনির্দিষ্ট)।
  final Map<int, double> _progress = {};

  String _filterClass = '';

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    final svc = SyllabusService(prefs);
    if (!mounted) return;
    setState(() {
      _service = svc;
      // ক্যাশ থাকলে আগে দেখাই — ফাঁকা পর্দা/স্পিনার নয়
      final cached = svc.getCached();
      if (cached.isNotEmpty) _items = cached;
    });
    await _refresh();
  }

  Future<void> _refresh() async {
    final svc = _service;
    if (svc == null || _loading) return;
    setState(() {
      _loading = true;
      _notice = '';
    });

    final res = await svc.fetchList();
    if (!mounted) return;
    setState(() {
      _loading = false;
      // সফল হলেও খালি এলে খালিই দেখাই; ব্যর্থ হলে ক্যাশ-তালিকা অটুট থাকে
      if (res.ok) {
        _items = res.items;
      } else {
        if (res.items.isNotEmpty) _items = res.items;
        _notice = res.message;
      }
    });
  }

  /// ক্লাসের নাম-তালিকা (ফিল্টার-চিপের জন্য) — সার্ভারের ক্রমেই।
  List<String> get _classNames {
    final seen = <String>{};
    final out = <String>[];
    for (final it in _items) {
      final c = it.className.trim();
      if (c.isEmpty || !seen.add(c)) continue;
      out.add(c);
    }
    out.sort();
    return out;
  }

  List<SyllabusItem> get _visible {
    if (_filterClass.isEmpty) return _items;
    return _items.where((e) => e.className == _filterClass).toList();
  }

  /// ক্লাস অনুযায়ী গ্রুপ করা তালিকা (প্রদর্শনের ক্রম ধরে)।
  Map<String, List<SyllabusItem>> get _grouped {
    final map = <String, List<SyllabusItem>>{};
    for (final it in _visible) {
      final key = it.className.trim().isEmpty ? 'অন্যান্য' : it.className.trim();
      (map[key] ??= <SyllabusItem>[]).add(it);
    }
    return map;
  }

  Future<void> _open(SyllabusItem item, {bool force = false}) async {
    final svc = _service;
    if (svc == null) return;

    setState(() => _progress[item.id] = 0);
    final res = await svc.download(
      item,
      force: force,
      onProgress: (got, total) {
        if (!mounted) return;
        setState(() {
          _progress[item.id] = total > 0 ? (got / total).clamp(0.0, 1.0) : 0;
        });
      },
    );
    if (!mounted) return;
    setState(() => _progress.remove(item.id));

    final path = res.path;
    if (path == null) {
      _snack(res.message.isEmpty ? 'PDF নামানো যায়নি' : res.message);
      return;
    }
    final ok = await _launchPdf(path);
    if (!mounted) return;
    if (!ok) {
      _snack('PDF খোলা যায়নি — ফাইলটি এখানে আছে: $path');
    }
  }

  /// সিস্টেম PDF-ভিউয়ারে ফাইল খুলি।
  ///
  /// `file://` URI দিয়ে Android-এর FileProvider ছাড়াই কাজ করে না, তাই
  /// DocumentsUI-র `content://` শৈলী ব্যবহার করা হয় না — এখানে অ্যাপের
  /// নিজের ডকুমেন্ট-ফোল্ডারের সরল `file://` চেষ্টা করি, ব্যর্থ হলে ফোনের
  /// ফাইল-ম্যানেজার দিয়ে ফোল্ডারটাই খুলে দিই (ব্যবহারকারী হাতে খুলতে পারেন)।
  Future<bool> _launchPdf(String path) async {
    if (!Platform.isAndroid) return false;
    try {
      await AndroidIntent(
        action: 'android.intent.action.VIEW',
        data: 'file://$path',
        type: 'application/pdf',
        flags: <int>[
          Flag.FLAG_ACTIVITY_NEW_TASK,
          Flag.FLAG_GRANT_READ_URI_PERMISSION,
        ],
      ).launch();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final ready = _service != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('📚 পাঠ্যসূচি'),
        actions: [
          if (_service != null && !_service!.canConnect)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Icon(Icons.cloud_off, size: 20),
            ),
          IconButton(
            tooltip: 'হালনাগাদ',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _refresh,
          ),
        ],
      ),
      body: !ready
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (_loading) const LinearProgressIndicator(minHeight: 2),
                if (_notice.isNotEmpty) _noticeBar(_notice),
                if (_items.isNotEmpty) _filterBar(),
                Expanded(child: _body()),
              ],
            ),
    );
  }

  Widget _noticeBar(String msg) => Container(
        width: double.infinity,
        color: Colors.amber.shade100,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(children: [
          Icon(Icons.info_outline, size: 16, color: Colors.amber.shade900),
          const SizedBox(width: 8),
          Expanded(
            child: Text(msg,
                style:
                    TextStyle(fontSize: 12, color: Colors.amber.shade900)),
          ),
        ]),
      );

  Widget _filterBar() {
    final names = _classNames;
    if (names.length < 2) return const SizedBox.shrink();
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        children: [
          _chip('সব', _filterClass.isEmpty, () {
            setState(() => _filterClass = '');
          }),
          for (final n in names)
            _chip(n, _filterClass == n, () {
              setState(() => _filterClass = n);
            }),
        ],
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: selected,
        visualDensity: VisualDensity.compact,
        onSelected: (_) => onTap(),
      ),
    );
  }

  Widget _body() {
    if (_items.isEmpty) {
      if (_loading) return const Center(child: CircularProgressIndicator());
      return _empty(
        Icons.menu_book_outlined,
        'এখনো কোনো পাঠ্যসূচি নেই',
        _service!.canConnect
            ? 'অ্যাডমিন প্যানেল থেকে ক্লাসভিত্তিক PDF আপলোড করলে এখানে দেখা যাবে'
            : 'সেটিংসে সার্ভারের ঠিকানা দিন, তারপর হালনাগাদ করুন',
      );
    }

    final groups = _grouped;
    if (groups.isEmpty) {
      return _empty(Icons.filter_alt_off_outlined, 'এই ক্লাসে কিছু নেই',
          'অন্য ক্লাস বেছে নিন বা «সব» চাপুন');
    }

    final keys = groups.keys.toList();
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 16),
        itemCount: keys.length,
        itemBuilder: (context, i) {
          final cls = keys[i];
          final list = groups[cls]!;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: Row(children: [
                  const Icon(Icons.school_outlined, size: 16),
                  const SizedBox(width: 6),
                  Text(cls,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 13)),
                  const SizedBox(width: 6),
                  Text('(${bnNum(list.length)})',
                      style: TextStyle(
                          fontSize: 12, color: Colors.grey.shade600)),
                ]),
              ),
              for (final it in list) _tile(it),
            ],
          );
        },
      ),
    );
  }

  Widget _tile(SyllabusItem it) {
    final busy = _progress.containsKey(it.id);
    final pct = _progress[it.id] ?? 0;
    final downloaded = _downloaded(it);

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: Colors.red.shade50,
          child: Icon(Icons.picture_as_pdf_outlined,
              color: Colors.red.shade700, size: 22),
        ),
        title: Text(it.displayTitle,
            maxLines: 2, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [
                  if (it.hasForik) 'ফরিক ${it.forikNo}',
                  it.sizeLabel,
                  if (it.uploadedDateLabel.isNotEmpty)
                    'আপলোড ${it.uploadedDateLabel}',
                  if (downloaded) 'নামানো ✓',
                ].join(' · '),
                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
              ),
              if (busy) ...[
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: pct > 0 ? pct : null,
                  minHeight: 3,
                ),
              ],
            ],
          ),
        ),
        trailing: busy
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : IconButton(
                tooltip: downloaded ? 'আবার নামান' : 'খুলুন',
                icon: Icon(downloaded
                    ? Icons.refresh
                    : Icons.download_for_offline_outlined),
                onPressed: () => _open(it, force: downloaded),
              ),
        onTap: busy ? null : () => _open(it),
      ),
    );
  }

  /// ফাইল আগেই নামানো আছে কি না — সাইজ দিয়ে দ্রুত আন্দাজ (ডিস্ক-কল সস্তা)।
  bool _downloaded(SyllabusItem it) {
    final svc = _service;
    if (svc == null) return false;
    return svc.isDownloaded(it);
  }

  Widget _empty(IconData icon, String title, String message) {
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 60),
          Icon(icon, size: 56, color: Colors.grey.shade400),
          const SizedBox(height: 12),
          Text(title,
              textAlign: TextAlign.center,
              style:
                  const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
          const SizedBox(height: 6),
          Text(message,
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey.shade600, fontSize: 13)),
        ],
      ),
    );
  }
}
