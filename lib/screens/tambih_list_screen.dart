import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/tambih_models.dart';
import '../providers/tambih_provider.dart';
import 'tambih_detail_screen.dart';
import 'tambih_new_screen.dart';

/// তাম্বীহ তালিকা — সার্ভার-সাইড স্কোপ (ustaz=অ্যাসাইনড ক্লাস) প্রয়োগ হয়।
class TambihListScreen extends StatefulWidget {
  const TambihListScreen({super.key});
  @override
  State<TambihListScreen> createState() => _TambihListScreenState();
}

class _TambihListScreenState extends State<TambihListScreen> {
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final p = context.read<TambihProvider>();
      if (p.meta == null) p.loadMeta();
      p.load();
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('📝 তাম্বীহ'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () {
              context.read<TambihProvider>().loadMeta();
              context.read<TambihProvider>().load();
            },
          ),
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: 'নতুন এন্ট্রি',
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const TambihNewScreen())),
          ),
        ],
      ),
      body: Consumer<TambihProvider>(
        builder: (context, p, _) {
          if (!p.canConnect) {
            return _emptyState(
                Icons.cloud_off,
                'সার্ভার সংযোগ নেই',
                p.error.isEmpty
                    ? 'সেটিংসে সার্ভার ও অ্যাকাউন্ট সেট করুন'
                    : p.error);
          }
          return Column(
            children: [
              _filterBar(p),
              Expanded(child: _list(p)),
            ],
          );
        },
      ),
    );
  }

  Widget _filterBar(TambihProvider p) {
    final meta = p.meta;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: Column(
        children: [
          TextField(
            controller: _search,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'দাখিলা / নাম / অভিভাবক মোবাইল',
              isDense: true,
            ),
            onSubmitted: (v) {
              p.setFilter(q: v);
              p.load();
            },
          ),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            if (meta != null)
              _chip(
                  'ক্যাটাগরি',
                  meta.categories.isEmpty
                      ? null
                      : _dropdown<int?>(
                          meta.categories
                              .map((c) => DropdownMenuItem<int?>(
                                  value: c.id, child: Text(c.name)))
                              .toList(),
                          p.catId,
                          (v) => setState(() {
                                p.setFilter(clearCat: v == null, catId: v);
                                p.load();
                              }))),
            _chip(
                'তীব্রতা',
                _dropdown<String?>(
                    [
                      const DropdownMenuItem(value: null, child: Text('সব')),
                      for (final e in [
                        ('light', 'হালকা'),
                        ('medium', 'মাঝারি'),
                        ('serious', 'গুরুতর')
                      ])
                        DropdownMenuItem(value: e.$1, child: Text(e.$2)),
                    ],
                    p.sev.isEmpty ? null : p.sev,
                    (v) => setState(() {
                          p.setFilter(sev: v ?? '');
                          p.load();
                        }))),
            _chip(
                'ফলো-আপ',
                _dropdown<String?>(
                    [
                      const DropdownMenuItem(value: null, child: Text('সব')),
                      for (final e in [
                        ('pending', 'বাকি'),
                        ('done', 'সম্পন্ন'),
                        ('cancelled', 'বাতিল')
                      ])
                        DropdownMenuItem(value: e.$1, child: Text(e.$2)),
                    ],
                    p.fu.isEmpty ? null : p.fu,
                    (v) => setState(() {
                          p.setFilter(clearFu: v == null, fu: v ?? '');
                          p.load();
                        }))),
            if (meta != null && meta.classes.isNotEmpty)
              _chip(
                  'ক্লাস',
                  _dropdown<int?>(
                      [
                        const DropdownMenuItem(value: null, child: Text('সব')),
                        for (final c in meta.classes)
                          DropdownMenuItem(value: c.id, child: Text(c.name)),
                      ],
                      p.classId,
                      (v) => setState(() {
                            if (v == null) {
                              p.setFilter(clearClass: true);
                            } else {
                              p.setFilter(classId: v);
                            }
                            p.load();
                          }))),
            if (p.showDeleted)
              _chip(
                  'মুছে ফেলা',
                  const Text('আছে ✓'),
                  () => setState(() {
                        p.showDeleted = false;
                        p.load();
                      })),
          ]),
        ],
      ),
    );
  }

  Widget _dropdown<T>(
      List<DropdownMenuItem<T>> items, T? value, ValueChanged<T?> onChanged) {
    return DropdownButtonHideUnderline(
      child: DropdownButton<T?>(
        value: value,
        isDense: true,
        items: items,
        onChanged: onChanged,
      ),
    );
  }

  Widget _chip(String label, Widget? child, [VoidCallback? onTap]) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.grey.shade400),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text('$label: ', style: const TextStyle(fontSize: 12)),
          child ?? const SizedBox.shrink(),
        ]),
      ),
    );
  }

  Widget _list(TambihProvider p) {
    if (p.loading && p.items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (p.error.isNotEmpty && p.items.isEmpty) {
      return _emptyState(Icons.error_outline, 'ত্রুটি', p.error);
    }
    if (p.items.isEmpty) {
      return _emptyState(Icons.inbox_outlined, 'কোনো তাম্বীহ নেই',
          'নতুন এন্ট্রি যোগ করতে + চাপুন');
    }
    return RefreshIndicator(
      onRefresh: () => p.load(),
      child: ListView.builder(
        itemCount: p.items.length + (p.page < p.pages ? 1 : 0),
        itemBuilder: (context, i) {
          if (i >= p.items.length) {
            if (!p.loading) p.loadMore();
            return const Padding(
              padding: EdgeInsets.all(12),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final w = p.items[i];
          return Card(
            margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: ListTile(
              title: Text('${w.studentName}  ·  ${w.categoryName}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                  '${w.dakhila} · ${w.className} · ${w.warningDate}\n'
                  '${w.description.length > 60 ? '${w.description.substring(0, 60)}…' : w.description}'),
              isThreeLine: true,
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _badge(TambihItem.severityLabel(w.severity),
                      _sevColor(w.severity)),
                  const SizedBox(height: 2),
                  _badge(
                      'WA:${w.waStatus == 'none' ? '—' : w.waStatus == 'shared' ? '✓' : '…'}',
                      w.waStatus == 'shared' ? Colors.green : Colors.grey),
                ],
              ),
              onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => TambihDetailScreen(itemId: w.id))),
            ),
          );
        },
      ),
    );
  }

  Widget _emptyState(IconData icon, String title, String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 48, color: Colors.grey.shade400),
          const SizedBox(height: 12),
          Text(title,
              style:
                  const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
          const SizedBox(height: 6),
          Text(message,
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey.shade600)),
        ]),
      ),
    );
  }

  Color _sevColor(String s) => switch (s) {
        'serious' => Colors.red.shade700,
        'medium' => Colors.orange.shade700,
        _ => Colors.blueGrey.shade600,
      };

  Widget _badge(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(6)),
        child: Text(text,
            style: TextStyle(
                color: color, fontSize: 11, fontWeight: FontWeight.w600)),
      );
}
