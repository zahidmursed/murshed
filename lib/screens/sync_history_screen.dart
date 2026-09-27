import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/sync_service.dart';

/// সিঙ্ক-ইতিহাসের একটি সেশন-রেকর্ড (DB `sync_log` সারি)।
class SyncLogEntry {
  final int id;
  final DateTime? startedAt;
  final int uploaded;
  final int downloaded;
  final int failed;
  final String note;

  const SyncLogEntry({
    required this.id,
    required this.startedAt,
    required this.uploaded,
    required this.downloaded,
    required this.failed,
    required this.note,
  });

  /// DB সারি → মডেল। `started_at` অসম্পূর্ণ/ত্রুটিপূর্ণ হলে `null` (ক্র্যাশ নয়)।
  factory SyncLogEntry.fromRow(Map<String, dynamic> r) {
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    return SyncLogEntry(
      id: n(r['id']),
      startedAt: DateTime.tryParse('${r['started_at'] ?? ''}'),
      uploaded: n(r['uploaded']),
      downloaded: n(r['downloaded']),
      failed: n(r['failed']),
      note: '${r['note'] ?? ''}'.trim(),
    );
  }

  /// কোনো কাজ হয়েছিল কি না (সব শূন্য + নোট নেই = নিষ্ক্রিয় সেশন)।
  bool get isEmptyNote =>
      uploaded == 0 && downloaded == 0 && failed == 0 && note.isEmpty;

  /// ব্যর্থ আছে কি না — রঙ/আইকন নির্বাচনে।
  bool get hasProblem => failed > 0;
}

/// সিঙ্ক-ইতিহাস স্ক্রিন — প্রতিটি সেশনের বিস্তারিত হিসাব।
class SyncHistoryScreen extends StatefulWidget {
  const SyncHistoryScreen({super.key});

  @override
  State<SyncHistoryScreen> createState() => _SyncHistoryScreenState();
}

class _SyncHistoryScreenState extends State<SyncHistoryScreen> {
  late Future<List<SyncLogEntry>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<SyncLogEntry>> _load() async {
    final rows = await context.read<SyncService>().loadHistory();
    return rows.map(SyncLogEntry.fromRow).toList();
  }

  void _reload() => setState(() => _future = _load());

  /// মুছে ফেলা — আগে নিশ্চিত করে নেওয়া হয় (রেকর্ড মুছলেও ছবি থাকে)।
  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('সিঙ্ক-ইতিহাস মুছবেন?'),
        content: const Text(
          'শুধু হিসাব-রেকর্ড মুছে যাবে। ছবি, ছাত্র-তালিকা বা কোনো ডকুমেন্ট '
          'মুছবে না — তবে আর ফিরিয়ে দেখা যাবে না।',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('থাক'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('মুছে ফেলুন'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final n = await context.read<SyncService>().clearHistory();
    if (!mounted) return;
    _reload();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$n টি রেকর্ড মুছে ফেলা হয়েছে')),
    );
  }

  /// "2026-09-19T10:20:31" → "19/09/2026 10:20"
  static String _time(DateTime? d) {
    if (d == null) return 'সময় অজানা';
    String p(int v) => v.toString().padLeft(2, '0');
    return '${p(d.day)}/${p(d.month)}/${d.year} ${p(d.hour)}:${p(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('সিঙ্ক-ইতিহাস'),
        backgroundColor: Colors.teal,
        actions: [
          IconButton(
            tooltip: 'হিসাব মুছে ফেলুন',
            icon: const Icon(Icons.delete_outline),
            onPressed: _clear,
          ),
        ],
      ),
      body: FutureBuilder<List<SyncLogEntry>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final rows = snap.data ?? const <SyncLogEntry>[];
          if (rows.isEmpty) {
            return const Center(
              child: Text('এখনো কোনো সিঙ্ক হয়নি',
                  style: TextStyle(color: Colors.black54)),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: rows.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (_, i) => _card(rows[i]),
          );
        },
      ),
    );
  }

  Widget _card(SyncLogEntry e) {
    final color = e.hasProblem ? Colors.red : Colors.teal;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  e.hasProblem
                      ? Icons.error_outline
                      : (e.isEmptyNote
                          ? Icons.remove_circle_outline
                          : Icons.check_circle_outline),
                  size: 18,
                  color: color,
                ),
                const SizedBox(width: 6),
                Text(
                  _time(e.startedAt),
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                _chip('আপলোড', e.uploaded, Icons.upload, Colors.blue),
                _chip('আমদানি', e.downloaded, Icons.download, Colors.purple),
                _chip('ব্যর্থ', e.failed, Icons.close, Colors.red),
              ],
            ),
            if (e.note.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                e.note,
                style: const TextStyle(fontSize: 12, color: Colors.black87),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, int n, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            '$label $n',
            style: TextStyle(
                fontSize: 11, color: color, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
