import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/tambih_models.dart';
import '../providers/tambih_provider.dart';
import 'tambih_detail_screen.dart';

/// নতুন তাম্বীহ এন্ট্রি — ছাত্র-সার্চ + ক্যাটাগরি/কার্য + ফলো-আপ + SMS/WhatsApp প্রিভিউ।
class TambihNewScreen extends StatefulWidget {
  const TambihNewScreen({super.key});
  @override
  State<TambihNewScreen> createState() => _TambihNewScreenState();
}

class _TambihNewScreenState extends State<TambihNewScreen> {
  final _studentQ = TextEditingController();
  TambihStudentHit? _student;
  final _desc = TextEditingController();
  final _actDetails = TextEditingController();
  final _internal = TextEditingController();
  final _fuDate = TextEditingController();

  TambihMeta? _meta;
  List<TambihStudentHit> _hits = const [];
  bool _searching = false;
  bool _searched = false;
  int? _catId;
  String _sev = 'light';
  int? _actId;
  bool _fuOn = false;
  bool _sendSms = false;
  bool _busy = false;
  String _hint = '';

  // মেসেজ প্রিভিউ
  String _prevMobile = '';
  String _prevSms = '';
  String _prevWaMsg = '';
  String _prevWaLink = '';
  String _prevErr = '';

  String _today() => _fmt(DateTime.now());
  static String _fmt(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final p = context.read<TambihProvider>();
      if (p.meta == null) await p.loadMeta();
      setState(() => _meta = p.meta);
    });
  }

  @override
  void dispose() {
    _studentQ.dispose();
    _desc.dispose();
    _actDetails.dispose();
    _internal.dispose();
    _fuDate.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _studentQ.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _searching = true;
      _searched = true;
    });
    final p = context.read<TambihProvider>();
    final hits = await p.searchStudents(q);
    if (!mounted) return;
    setState(() {
      _hits = hits;
      _searching = false;
    });
  }

  Future<void> _refreshPreview() async {
    final s = _student;
    if (s == null || _catId == null) {
      setState(() {
        _prevErr = 'ছাত্র ও ক্যাটাগরি নির্বাচন করুন';
        _prevMobile = _prevSms = _prevWaMsg = _prevWaLink = '';
      });
      return;
    }
    final p = context.read<TambihProvider>();
    final r = await p.preview(
        dakhila: s.dakhila,
        categoryId: _catId,
        actionId: _actId,
        date: _today());
    setState(() {
      _prevMobile = r.mobile;
      _prevSms = r.message;
      _prevWaMsg = r.waMessage;
      _prevWaLink = r.waLink;
      _prevErr = r.error;
    });
  }

  Future<void> _save() async {
    final s = _student;
    if (s == null) {
      setState(() => _hint = 'প্রথমে ছাত্র নির্বাচন করুন');
      return;
    }
    if (_catId == null) {
      setState(() => _hint = 'ক্যাটাগরি নির্বাচন করুন');
      return;
    }
    if (_desc.text.trim().isEmpty) {
      setState(() => _hint = 'বর্ণনা লিখুন');
      return;
    }
    if (_fuOn && _fuDate.text.trim().isEmpty) {
      setState(() => _hint = 'ফলো-আপ তারিখ দিন অথবা ফলো-আপ বন্ধ করুন');
      return;
    }
    setState(() {
      _busy = true;
      _hint = '';
    });
    final p = context.read<TambihProvider>();
    final res = await p.save({
      'dakhila': s.dakhila,
      'category_id': _catId,
      'severity': _sev,
      'description': _desc.text.trim(),
      'action_id': _actId,
      'action_details': _actDetails.text.trim(),
      'internal_note': _internal.text.trim(),
      'date': _today(),
      'followup_on': _fuOn,
      'followup_date': _fuDate.text.trim(),
      'send_sms': _sendSms,
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (res.ok) {
      // WhatsApp লিংক থাকলে আগে সেটার প্রম্পট দেখাই
      if (res.waLink.isNotEmpty) {
        final goWa = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('তাম্বীহ সংরক্ষিত ✓'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('অভিভাবককে WhatsApp-এ মেসেজ পাঠাতে পারেন —'),
              const SizedBox(height: 8),
              SelectableText(res.waMessage,
                  style: const TextStyle(fontSize: 13)),
            ]),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('পরে'),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.chat, size: 18),
                label: const Text('WhatsApp'),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
        );
        if (goWa == true) _openLink(res.waLink);
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('তাম্বীহ সংরক্ষিত হয়েছে')));
      }
      if (res.id > 0 && mounted) {
        Navigator.pushReplacement(
            context,
            MaterialPageRoute(
                builder: (_) => TambihDetailScreen(itemId: res.id)));
      } else if (mounted) {
        Navigator.pop(context, true);
      }
    } else {
      setState(() => _hint = res.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final meta = _meta;
    return Scaffold(
      appBar: AppBar(title: const Text('নতুন তাম্বীহ')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          // ছাত্র সার্চ
          Row(children: [
            Expanded(
              child: TextField(
                controller: _studentQ,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: 'দাখিলা / নাম / মোবাইল',
                  hintText: 'দাখিলা, নাম বা মোবাইল নম্বর',
                  isDense: true,
                  suffixIcon: _studentQ.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () => setState(() {
                            _studentQ.clear();
                            _hits = const [];
                            _searched = false;
                          }),
                        )
                      : null,
                ),
                onSubmitted: (_) => _search(),
                onChanged: (v) {
                  setState(() {});
                  if (v.trim().length >= 3) {
                    _search();
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: _searching ? null : _search,
              icon: _searching
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.search),
            ),
          ]),
          if (_searching)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                    SizedBox(width: 8),
                    Text('অনুসন্ধান করা হচ্ছে...',
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                  ],
                ),
              ),
            )
          else if (_searched && _hits.isEmpty && _student == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Center(
                child: Text('কোনো শিক্ষার্থী পাওয়া যায়নি',
                    style: TextStyle(color: Colors.red, fontSize: 13)),
              ),
            ),
          if (_hits.isNotEmpty)
            ..._hits.map((h) => ListTile(
                  dense: true,
                  title: Text('${h.name} (${h.dakhila})'),
                  subtitle: Text('${h.klass} ${h.forik} · ${h.mobile}'),
                  trailing: _student?.dakhila == h.dakhila
                      ? const Icon(Icons.check_circle, color: Colors.green)
                      : null,
                  onTap: () => setState(() {
                    _student = h;
                    _hits = const [];
                    _studentQ.text = '${h.name} (${h.dakhila})';
                    _refreshPreview();
                  }),
                )),
          if (_student != null)
            Card(
              color: Colors.green.shade50,
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.person, color: Colors.green),
                title: Text(_student!.name),
                subtitle: Text(
                    '${_student!.dakhila} · ${_student!.klass} ${_student!.forik}\nঅভিভাবক: ${_student!.mobile}'),
                isThreeLine: true,
                trailing: IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: () => setState(() {
                          _student = null;
                          _studentQ.clear();
                          _prevMobile =
                              _prevSms = _prevWaMsg = _prevWaLink = '';
                        })),
              ),
            ),
          const SizedBox(height: 8),

          // ক্যাটাগরি + তীব্রতা
          DropdownButtonFormField<int>(
            initialValue: _catId,
            decoration:
                const InputDecoration(labelText: 'ক্যাটাগরি *', isDense: true),
            items: (meta?.categories ?? const [])
                .map((c) => DropdownMenuItem(value: c.id, child: Text(c.name)))
                .toList(),
            onChanged: (v) => setState(() {
              _catId = v;
              _refreshPreview();
            }),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            for (final e in [
              ('light', 'হালকা', Colors.blueGrey),
              ('medium', 'মাঝারি', Colors.orange),
              ('serious', 'গুরুতর', Colors.red)
            ])
              ChoiceChip(
                label: Text(e.$2),
                selected: _sev == e.$1,
                selectedColor: e.$3.withValues(alpha: 0.25),
                onSelected: (_) => setState(() => _sev = e.$1),
              ),
          ]),
          const SizedBox(height: 8),

          // বর্ণনা
          TextField(
            controller: _desc,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'ঘটনা বর্ণনা *',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 8),

          // সংশোধনমূলক কাজ
          DropdownButtonFormField<int>(
            initialValue: _actId,
            decoration: const InputDecoration(
                labelText: 'সংশোধনমূলক কাজ', isDense: true),
            items: (meta?.actions ?? const [])
                .where((a) => meta!.isAdmin || !a.needsAdmin)
                .map((a) => DropdownMenuItem(
                    value: a.id,
                    child: Text(a.needsAdmin ? '${a.name} 🔒' : a.name)))
                .toList(),
            onChanged: (v) => setState(() {
              _actId = v;
              _refreshPreview();
            }),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _actDetails,
            decoration: const InputDecoration(
                labelText: 'কাজের বিস্তারিত (ঐচ্ছিক)', isDense: true),
          ),
          const SizedBox(height: 8),

          // অভ্যন্তরীণ নোট (শিক্ষকদের কাছে লুকানো)
          TextField(
            controller: _internal,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'অভ্যন্তরীণ নোট (শুধু অ্যাডমিন দেখবে)',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 8),

          // ফলো-আপ
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('ফলো-আপ দরকার', style: TextStyle(fontSize: 14)),
            value: _fuOn,
            onChanged: (v) => setState(() => _fuOn = v),
          ),
          if (_fuOn)
            TextField(
              controller: _fuDate,
              decoration: const InputDecoration(
                  labelText: 'ফলো-আপ তারিখ (YYYY-MM-DD)', isDense: true),
              keyboardType: TextInputType.datetime,
            ),
          const SizedBox(height: 8),

          // SMS / WhatsApp
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('অভিভাবককে SMS পাঠান',
                style: TextStyle(fontSize: 14)),
            value: _sendSms,
            onChanged: (v) => setState(() => _sendSms = v ?? false),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.preview_outlined, size: 18),
            label: const Text('মেসেজ প্রিভিউ'),
            onPressed: _refreshPreview,
          ),
          if (_prevErr.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_prevErr,
                  style: const TextStyle(color: Colors.red, fontSize: 12)),
            ),
          if (_prevSms.isNotEmpty) ...[
            const SizedBox(height: 6),
            _box('SMS মেসেজ ($_prevMobile)', _prevSms),
          ],
          if (_prevWaMsg.isNotEmpty) ...[
            const SizedBox(height: 6),
            _box('WhatsApp মেসেজ', _prevWaMsg),
            const SizedBox(height: 4),
            if (_prevWaLink.isNotEmpty)
              ElevatedButton.icon(
                icon: const Icon(Icons.chat, size: 18),
                label: const Text('সেভের পর WhatsApp-এ পাঠান'),
                onPressed: _openWa,
              ),
          ],
          const SizedBox(height: 12),

          if (_hint.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(_hint, style: const TextStyle(color: Colors.red)),
            ),
          FilledButton.icon(
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.save),
            label: const Text('সংরক্ষণ'),
            onPressed: _busy ? null : _save,
          ),
        ],
      ),
    );
  }

  Widget _box(String title, String body) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.green.shade50,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.green.shade200),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                  color: Colors.green.shade800)),
          const SizedBox(height: 4),
          Text(body, style: const TextStyle(fontSize: 13)),
        ]),
      );

  /// প্রিভিউ-লিংক দিয়ে WhatsApp খোলে (wa.me — ফ্রি, API লাগে না)।
  Future<void> _openWa() => _openLink(_prevWaLink);

  /// যেকোনো wa.me লিংক দিয়ে WhatsApp খোলে।
  Future<void> _openLink(String url) async {
    if (url.isEmpty) return;
    try {
      await AndroidIntent(
        action: 'android.intent.action.VIEW',
        data: url,
      ).launch();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('WhatsApp খোলা যায়নি: $e')));
      }
    }
  }
}
