import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/tambih_models.dart';
import '../providers/tambih_provider.dart';

/// তাম্বীহ বিস্তারিত — সব তথ্য + ফলো-আপ + SMS লগ + WhatsApp শেয়ার + ডিলিট/রিস্টোর।
class TambihDetailScreen extends StatefulWidget {
  final int itemId;
  const TambihDetailScreen({super.key, required this.itemId});
  @override
  State<TambihDetailScreen> createState() => _TambihDetailScreenState();
}

class _TambihDetailScreenState extends State<TambihDetailScreen> {
  TambihDetail? _d;
  bool _loading = true;
  String _err = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = '';
    });
    final d = await context.read<TambihProvider>().detail(widget.itemId);
    if (!mounted) return;
    setState(() {
      _d = d;
      _loading = false;
      if (d == null) _err = 'বিস্তারিত পাওয়া যায়নি (অনুমতি/সংযোগ চেক করুন)';
    });
  }

  Future<void> _waShare(TambihItem w) async {
    final link = w.waLink;
    if (link == null || link.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('WhatsApp নম্বর পাওয়া যায়নি')));
      return;
    }
    try {
      await AndroidIntent(
        action: 'android.intent.action.VIEW',
        data: link,
      ).launch();
      // শেয়ার-লগ সার্ভারে লিখি (best-effort) — await-এর পরে context ব্যবহার
      // করার আগে mounted যাচাই, নইলে স্ক্রিন বন্ধ থাকলে ক্র্যাশ
      if (!mounted) return;
      await context.read<TambihProvider>().update({
        'id': w.id,
        'wa_shared': true,
      });
      _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('WhatsApp খোলা যায়নি: $e')));
      }
    }
  }

  Future<void> _deleteOrRestore(TambihItem w) async {
    final isDeleted = w.deletedAt != null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isDeleted ? 'রিস্টোর করবেন?' : 'মুছে ফেলবেন?'),
        content: Text(isDeleted
            ? 'এন্ট্রিটি আবার সক্রিয় হবে।'
            : 'এন্ট্রিটি মুছে যাবে — নির্দিষ্ট সময়ের মধ্যে (২৪ ঘণ্টা) অ্যাডমিন ফেরত আনতে পারবেন।'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('না')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(isDeleted ? 'রিস্টোর' : 'মুছুন')),
        ],
      ),
    );
    if (ok != true) return;
    if (!mounted) return;
    final p = context.read<TambihProvider>();
    final res = await p.delete(w.id, action: isDeleted ? 'restore' : 'delete');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.ok ? res.message : res.message)));
    if (res.ok) {
      Navigator.pop(context, true);
    } else {
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('তাম্বীহ বিস্তারিত'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _d == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_err, textAlign: TextAlign.center),
                      const SizedBox(height: 8),
                      FilledButton(
                          onPressed: _load, child: const Text('আবার চেষ্টা')),
                    ]),
                  ),
                )
              : _body(_d!),
    );
  }

  Widget _body(TambihDetail d) {
    final w = d.warning;
    final isDeleted = w.deletedAt != null;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (isDeleted)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.red.shade50,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text('মুছে ফেলা হয়েছে: ${w.deletedAt}',
                style: TextStyle(color: Colors.red.shade800, fontSize: 12)),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${w.studentName}  ·  ${w.categoryName}',
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 17)),
              const SizedBox(height: 4),
              Text('${w.dakhila} · ${w.className} · ${w.warningDate}',
                  style: TextStyle(color: Colors.grey.shade700, fontSize: 13)),
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 4, children: [
                _chip('তীব্রতা: ${TambihItem.severityLabel(w.severity)}',
                    _sevColor(w.severity)),
                if (w.actionName.isNotEmpty)
                  _chip('কাজ: ${w.actionName}', Colors.teal),
                _chip('ফলো-আপ: ${TambihItem.followupLabel(w.followupStatus)}',
                    _fuColor(w.followupStatus)),
                _chip(
                    'SMS: ${TambihItem.smsLabel(w.smsStatus)}', Colors.indigo),
                _chip('WA: ${w.waStatus}',
                    w.waStatus == 'shared' ? Colors.green : Colors.grey),
              ]),
              const SizedBox(height: 10),
              _section('ঘটনা', w.description),
              if (w.actionDetails.isNotEmpty)
                _section('কাজের বিস্তারিত', w.actionDetails),
              if (w.internalNote.isNotEmpty && _canSeeInternal(context))
                _section('অভ্যন্তরীণ নোট', w.internalNote),
              _section('অভিভাবক মোবাইল', w.guardianMobile),
              _section('রেকর্ড',
                  'লিখেছেন: ${w.creatorName.isEmpty ? w.createdBy : w.creatorName} · ${w.createdAt}'),
            ]),
          ),
        ),

        // WhatsApp কার্ড
        if (!isDeleted && w.guardianMobile.isNotEmpty)
          Card(
            color: Colors.green.shade50,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('📱 অভিভাবক WhatsApp',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(
                        w.waStatus == 'shared'
                            ? '✓ আগে শেয়ার হয়েছে'
                            : 'wa.me লিংক — পাঠাতে Send চাপুন',
                        style: TextStyle(
                            fontSize: 12, color: Colors.green.shade800)),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        icon: const Icon(Icons.chat),
                        label: Text(w.waStatus == 'shared'
                            ? 'আবার WhatsApp-এ খুলুন'
                            : 'WhatsApp-এ মেসেজ খুলুন'),
                        onPressed: () => _waShare(w),
                      ),
                    ),
                  ]),
            ),
          ),

        // ফলো-আপ তালিকা
        if (d.followups.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 12, 4, 4),
            child: Text('ফলো-আপ',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          ),
          ...d.followups.map((f) => Card(
                child: ListTile(
                  dense: true,
                  leading: Icon(
                    f.status == 'done'
                        ? Icons.check_circle
                        : f.status == 'cancelled'
                            ? Icons.cancel
                            : Icons.schedule,
                    color: f.status == 'done'
                        ? Colors.green
                        : f.status == 'cancelled'
                            ? Colors.grey
                            : Colors.orange,
                  ),
                  title: Text(f.dueDate),
                  subtitle: Text([
                    if (f.note != null && f.note!.isNotEmpty) f.note!,
                    if (f.doneAt != null) 'সম্পন্ন: ${f.doneAt}',
                  ].join(' · ')),
                ),
              )),
        ],

        // SMS লগ
        if (d.smsLogs.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 12, 4, 4),
            child: Text('SMS ইতিহাস',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          ),
          ...d.smsLogs.map((s) => Card(
                child: ListTile(
                  dense: true,
                  leading: Icon(
                    s.status == 'sent' ? Icons.sms : Icons.sms_failed,
                    color: s.status == 'sent' ? Colors.green : Colors.red,
                  ),
                  title: Text(s.mobile),
                  subtitle: Text(s.message,
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing:
                      Text(s.status, style: const TextStyle(fontSize: 11)),
                ),
              )),
        ],

        // অডিট
        if (d.audit.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 12, 4, 4),
            child: Text('কার্যক্রম লগ',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          ),
          ...d.audit.map((a) => Card(
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.history, size: 18),
                  title: Text(a.action),
                  subtitle: Text('${a.actorName} · ${a.createdAt}'),
                ),
              )),
        ],

        const SizedBox(height: 12),
        // ডিলিট/রিস্টোর
        if (w.canDelete || isDeleted || _isAdmin(context))
          OutlinedButton.icon(
            icon: Icon(isDeleted ? Icons.restore : Icons.delete_outline,
                color: isDeleted ? Colors.green : Colors.red),
            label: Text(isDeleted ? 'রিস্টোর করুন' : 'মুছে ফেলুন',
                style: TextStyle(color: isDeleted ? Colors.green : Colors.red)),
            onPressed: () => _deleteOrRestore(w),
          ),
        const SizedBox(height: 24),
      ],
    );
  }

  bool _canSeeInternal(BuildContext context) {
    try {
      return context.read<TambihProvider>().meta?.isAdmin ?? false;
    } catch (_) {
      return false;
    }
  }

  bool _isAdmin(BuildContext context) {
    try {
      return context.read<TambihProvider>().meta?.isAdmin ?? false;
    } catch (_) {
      return false;
    }
  }

  Widget _section(String title, String body) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Colors.grey.shade600)),
          const SizedBox(height: 2),
          Text(body, style: const TextStyle(fontSize: 14)),
        ]),
      );

  Widget _chip(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(text,
            style: TextStyle(
                color: color, fontSize: 11, fontWeight: FontWeight.w600)),
      );

  Color _sevColor(String s) => switch (s) {
        'serious' => Colors.red.shade700,
        'medium' => Colors.orange.shade700,
        _ => Colors.blueGrey.shade600,
      };

  Color _fuColor(String s) => switch (s) {
        'done' => Colors.green,
        'pending' => Colors.orange,
        'cancelled' => Colors.grey,
        _ => Colors.grey,
      };
}
