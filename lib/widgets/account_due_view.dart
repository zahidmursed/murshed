import 'package:flutter/material.dart';

import '../models/account_models.dart';
import '../models/attendance_models.dart' show toBnDigits;

/// আদায়-ট্যাবের ছাত্র-তালিকা: নাম · দাখিলা · ফরিক · প্রত্যাশিত · জমা · বাকি।
///
/// বাকি-থাকা সারিতে ট্যাপ করলে টাকার ঘর প্রস্তাবিত মানসহ খুলবে («আদায়» বোতাম)।
class AccountDueView extends StatelessWidget {
  final List<AccountRosterRow> rows;
  final AccountCampaign? campaign;
  final bool showDue;

  /// অন্য স্ক্রল-ভিউয়ের ভিতরে বসানো হলে true — নিজে স্ক্রল করে না।
  final bool embedded;
  final void Function(AccountRosterRow row) onCollect;

  const AccountDueView({
    super.key,
    required this.rows,
    required this.onCollect,
    this.campaign,
    this.showDue = false,
    this.embedded = false,
  });

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'এই শ্রেণি/ফরিকে কোনো শিক্ষার্থী নেই।',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey.shade700),
          ),
        ),
      );
    }
    final list = showDue
        ? [for (final r in rows) if (r.due > 0) r]
        : rows;
    if (list.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            campaign == null
                ? 'কোনো বাকি নেই ✓'
                : '«${campaign!.title}» চাঁদায় কারো বাকি নেই ✓',
            style: TextStyle(color: Colors.green.shade800),
          ),
        ),
      );
    }

    final totalDue = list.where((r) => r.due > 0).length;
    final totalSettled =
        list.where((r) => r.expected > 0 && r.due <= 0).length;

    final header = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Row(
        children: [
          Text(
            'শিক্ষার্থী: ${toBnDigits(list.length)} জন',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const Spacer(),
          if (totalDue > 0)
            Text(
              'বাকি: ${toBnDigits(totalDue)} জন · ',
              style: TextStyle(
                fontSize: 11,
                color: Colors.deepOrange.shade800,
                fontWeight: FontWeight.w600,
              ),
            ),
          Text(
            'পরিশোধ: ${toBnDigits(totalSettled)} জন',
            style: TextStyle(
              fontSize: 11,
              color: Colors.green.shade800,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );

    if (embedded) {
      // স্ক্রল ভিউয়ের ভেতরে নিরাপদ ও ফাস্ট কলাম রেন্ডারিং (হ্যাং ও মেমোরি লিক এড়ায়)
      final visibleList = list.length > 150 ? list.sublist(0, 150) : list;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          ...visibleList
              .map((row) => _RosterTile(row: row, onCollect: onCollect)),
          if (list.length > 150)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Center(
                child: Text(
                  'প্রথম ১৫০ জন শিক্ষার্থী প্রদর্শিত (মোট ${toBnDigits(list.length)} জন)',
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ),
            ),
        ],
      );
    }

    return Column(
      children: [
        header,
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
            itemCount: list.length,
            itemBuilder: (_, i) =>
                _RosterTile(row: list[i], onCollect: onCollect),
          ),
        ),
      ],
    );
  }
}

class _RosterTile extends StatelessWidget {
  final AccountRosterRow row;
  final void Function(AccountRosterRow) onCollect;

  const _RosterTile({required this.row, required this.onCollect});

  @override
  Widget build(BuildContext context) {
    final due = row.due;
    final settled = row.expected > 0 && due <= 0;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 2.5),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(10),
        border: Border(
          left: BorderSide(
            color: settled
                ? Colors.green.shade700
                : (row.expected > 0 ? Colors.orange.shade800 : Colors.transparent),
            width: 4,
          ),
        ),
      ),
      child: ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        title: Text(
          row.stuName.isEmpty ? row.dakhila : row.stuName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '${row.dakhila} · ${row.className}'
          '${row.forikNo.isEmpty ? '' : ' · ফরিক ${row.forikNo}'}'
          '${row.expected > 0 ? ' · জমা ${accMoney(row.paid)}৳' : ''}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 10),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (row.expected > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: (settled ? Colors.green : Colors.deepOrange)
                      .withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  settled
                      ? 'পরিশোধ ✓'
                      : 'বাকি ${toBnDigits(accMoney(due))}৳',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: settled ? Colors.green.shade800 : Colors.deepOrange.shade800,
                  ),
                ),
              ),
            const SizedBox(width: 4),
            TextButton(
              onPressed: () => onCollect(row),
              child: const Text('আদায়', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }
}
