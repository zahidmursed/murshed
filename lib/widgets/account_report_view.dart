import 'package:flutter/material.dart';

import '../models/account_models.dart';
import '../models/attendance_models.dart' show toBnDigits;

/// হিসাবের সারাংশ-পর্দা: জমা/খরচ/ব্যালেন্স KPI + খাত ও রুম-ভিত্তিক ভাঙা।
///
/// সব সংখ্যা বাংলা-অঙ্কে ও `accMoney()`-এর হুবহু ফরম্যাটে (প্যানেল/রিপোর্ট/API
/// একই রকম দেখায়)। ডাটা লোকাল ক্যাশ+এন্ট্রি থেকে — নেট ছাড়াও কাজ করে।
class AccountReportView extends StatefulWidget {
  final AccountSummary summary;
  final List<AccountEntryLocal> entries;
  final String rangeLabel;

  const AccountReportView({
    super.key,
    required this.summary,
    this.entries = const [],
    required this.rangeLabel,
  });

  @override
  State<AccountReportView> createState() => _AccountReportViewState();
}

class _AccountReportViewState extends State<AccountReportView> {
  int _viewMode = 0; // 0 = এন্ট্রি তালিকা, 1 = খাতভিত্তিক সারাংশ

  @override
  Widget build(BuildContext context) {
    final cats = [...widget.summary.byCategory]
      ..sort((a, b) => b.total.compareTo(a.total));
    final rooms = [...widget.summary.byRoom]
      ..sort((a, b) => b.balance.compareTo(a.balance));

    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
      children: [
        Text(
          widget.rangeLabel,
          style: const TextStyle(fontSize: 11, color: Colors.black54),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            _Kpi(
                label: 'জমা',
                value: widget.summary.income,
                color: Colors.green.shade700),
            const SizedBox(width: 6),
            _Kpi(
                label: 'খরচ',
                value: widget.summary.expense,
                color: Colors.deepOrange.shade700),
            const SizedBox(width: 6),
            _Kpi(
                label: 'ব্যালেন্স',
                value: widget.summary.balance,
                color: widget.summary.balance >= 0
                    ? Colors.teal.shade700
                    : Colors.red.shade700),
          ],
        ),
        const SizedBox(height: 10),

        // মোড টগল: এন্ট্রি তালিকা vs সারাংশ
        Row(
          children: [
            ChoiceChip(
              label: Text('এন্ট্রি তালিকা (${toBnDigits(widget.entries.length)})',
                  style: const TextStyle(fontSize: 12)),
              selected: _viewMode == 0,
              onSelected: (_) => setState(() => _viewMode = 0),
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              label: const Text('খাত ও রুম সারাংশ',
                  style: TextStyle(fontSize: 12)),
              selected: _viewMode == 1,
              onSelected: (_) => setState(() => _viewMode = 1),
            ),
          ],
        ),
        const SizedBox(height: 8),

        if (_viewMode == 0) ...[
          // এন্ট্রি তালিকা
          if (widget.entries.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  'এই ফিল্টার বা রেঞ্জে কোনো রেকর্ড পাওয়া যায়নি।',
                  style: TextStyle(color: Colors.grey),
                ),
              ),
            )
          else
            ...widget.entries.map((e) => _EntryTile(entry: e)),
        ] else ...[
          // খাত ও রুম সারাংশ
          const _SectionTitle('খাত-ভিত্তিক'),
          if (cats.isEmpty)
            const _Empty('এই রেঞ্জে কোনো এন্ট্রি নেই।')
          else
            for (final c in cats)
              _Bar(
                label: c.name.isEmpty ? 'খাত #${c.id}' : c.name,
                value: c.total,
                max: cats.first.total,
                count: c.count,
                color: c.kind == AccountKind.income
                    ? Colors.green.shade600
                    : Colors.deepOrange.shade600,
              ),
          const SizedBox(height: 14),
          const _SectionTitle('রুম / তহবিল'),
          if (rooms.isEmpty)
            const _Empty('এই রেঞ্জে কোনো রুম-খাতা নেই।')
          else
            for (final r in rooms) _RoomRow(balance: r.balance, room: r),
        ],
      ],
    );
  }
}

class _EntryTile extends StatelessWidget {
  final AccountEntryLocal entry;
  const _EntryTile({required this.entry});

  @override
  Widget build(BuildContext context) {
    final isIncome = entry.kind == AccountKind.income;
    final color = isIncome ? Colors.green.shade700 : Colors.deepOrange.shade700;
    final isSynced = entry.syncState == 'synced';

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: color.withValues(alpha: 0.25)),
      ),
      child: ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        leading: CircleAvatar(
          radius: 16,
          backgroundColor: color.withValues(alpha: 0.12),
          child: Icon(
            isIncome ? Icons.arrow_downward : Icons.arrow_upward,
            size: 18,
            color: color,
          ),
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(
                entry.dakhila.isNotEmpty
                    ? 'দাখিলা: ${entry.dakhila}${entry.className.isNotEmpty ? ' (${entry.className})' : ''}'
                    : (entry.note.isNotEmpty ? entry.note : (isIncome ? 'জমা' : 'খরচ')),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ),
            Text(
              '${isIncome ? '+' : '-'}${toBnDigits(accMoney(entry.amount))}৳',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 13.5,
                color: color,
              ),
            ),
          ],
        ),
        subtitle: Row(
          children: [
            Text(
              toBnDigits(entry.entryDate),
              style: const TextStyle(fontSize: 10, color: Colors.black54),
            ),
            if (entry.note.isNotEmpty && entry.dakhila.isNotEmpty) ...[
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '· ${entry.note}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10, color: Colors.black54),
                ),
              ),
            ] else
              const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: (isSynced ? Colors.teal : Colors.orange).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                isSynced ? 'সার্ভারে ✓' : 'ফোনে ⏳',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                  color: isSynced ? Colors.teal.shade800 : Colors.orange.shade800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Kpi extends StatelessWidget {
  final String label;
  final double value;
  final Color color;

  const _Kpi({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: [
            Text(
              '${toBnDigits(accMoney(value))}৳',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w800, color: color),
            ),
            Text(label,
                style: TextStyle(
                    fontSize: 10, color: color.withValues(alpha: 0.9))),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String title;

  const _SectionTitle(this.title);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        title,
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final String text;

  const _Empty(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(text,
            style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700)),
      );
}

class _Bar extends StatelessWidget {
  final String label;
  final double value;
  final double max;
  final int count;
  final Color color;

  const _Bar({
    required this.label,
    required this.value,
    required this.max,
    required this.count,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final frac = max <= 0 ? 0.0 : (value / max).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12)),
              ),
              Text(
                '${toBnDigits(accMoney(value))}৳ · ${toBnDigits(count)}x',
                style: TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w700, color: color),
              ),
            ],
          ),
          const SizedBox(height: 3),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: frac,
              minHeight: 6,
              backgroundColor: color.withValues(alpha: 0.12),
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }
}

class _RoomRow extends StatelessWidget {
  final AccountRoomTotal room;
  final double balance;

  const _RoomRow({required this.room, required this.balance});

  @override
  Widget build(BuildContext context) {
    final name = room.name.isEmpty ? 'ফোনে-অপেক্ষমাণ' : room.name;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2.5),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5)),
          ),
          Text(
            'জমা ${toBnDigits(accMoney(room.income))} · '
            'খরচ ${toBnDigits(accMoney(room.expense))}',
            style: const TextStyle(fontSize: 10, color: Colors.black54),
          ),
          const SizedBox(width: 8),
          Text(
            '${toBnDigits(accMoney(balance))}৳',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: balance >= 0 ? Colors.teal.shade700 : Colors.red.shade700,
            ),
          ),
        ],
      ),
    );
  }
}
