import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/account_models.dart';
import '../models/attendance_models.dart' show isoDate, parseIsoDate, toBnDigits;
import '../providers/accounts_provider.dart';
import '../providers/student_provider.dart';
import '../utils/class_scope.dart';
import '../widgets/account_due_view.dart';
import '../widgets/account_entry_form.dart';
import '../widgets/account_report_view.dart';

/// **হিসাব (ধাপ ২)** — প্যানেলের হুবহু তিন ট্যাব: আদায় · খরচ · রেকর্ড।
///
/// অফলাইন-ফার্স্ট: সেভ আগে ফোনের DB-তে (`pending`), সুযোগ পেলে সার্ভারে
/// (`synced`); নেট না-থাকলেও আদায়/খরচ হারায় না। সারাংশ ও ব্যালেন্স সব সময়
/// লোকাল ক্যাশ+এন্ট্রি থেকেই — কোথাও সংরক্ষিত নয়।
class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key});

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  /// আদায়-ট্যাবে শুধু-বাকি ছাঁকনি।
  bool _onlyDue = false;

  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<AccountsProvider>().open();
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickRange(AccountsProvider a) async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 3),
      lastDate: now,
      initialDateRange: DateTimeRange(
        start: parseIsoDate(a.from) ?? now,
        end: parseIsoDate(a.to) ?? now,
      ),
      helpText: 'হিসাবের তারিখ-সীমা',
      saveText: 'ঠিক আছে',
    );
    if (picked == null) return;
    await a.setRange(isoDate(picked.start), isoDate(picked.end));
  }

  Future<void> _save(AccountsProvider a, AccountEntryDraft draft) async {
    final message = await a.save([draft]);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _collect(
    AccountsProvider a,
    StudentProvider p,
    AccountRosterRow row,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: _CollectSheet(
          provider: a,
          row: row,
          classes: sortedClasses(p.allStudents),
          onSave: (draft) => _save(a, draft),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = context.watch<AccountsProvider>();
    final p = context.watch<StudentProvider>();
    final roster = a.rosterFor(p.allStudents, query: _searchCtrl.text);

    final classes = sortedClasses(p.allStudents);
    final foriks = foriksForClass(p.allStudents, a.className);

    return Scaffold(
      appBar: AppBar(
        title: const Text('হিসাব ও চাঁদা'),
        backgroundColor: Colors.teal,
        actions: [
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
          _ScopeCard(
            a: a,
            classes: classes,
            foriks: foriks,
            onlyDue: _onlyDue,
            queryController: _searchCtrl,
            onToggleDue: () => setState(() => _onlyDue = !_onlyDue),
            onPickRange: () => _pickRange(a),
          ),
          if (a.loading) const LinearProgressIndicator(minHeight: 2),
          Expanded(child: _body(a, p, roster, classes)),
        ],
      ),
      bottomNavigationBar: _BottomBar(a: a),
    );
  }

  Widget _body(
    AccountsProvider a,
    StudentProvider p,
    List<AccountRosterRow> roster,
    List<String> classes,
  ) {
    switch (a.tab) {
      case AccountsTab.income:
        return ListView(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 16),
          children: [
            _EntryCard(
              child: AccountEntryForm(
                key: ValueKey('acc-income-${a.className}-${a.forik}'),
                kind: AccountKind.income,
                categories: a.categoriesFor(AccountKind.income),
                campaigns: [
                  for (final c in a.campaigns)
                    if (!c.isClosed) c,
                ],
                classes: classes,
                initialClass: a.className,
                initialCategoryId: a.categoryId,
                initialCampaignId: a.campaignId,
                saving: a.saving,
                onSave: (d) => _save(a, d),
              ),
            ),
            const SizedBox(height: 8),
            if (a.className.isEmpty && _searchCtrl.text.trim().isEmpty)
              Card(
                color: Colors.teal.shade50,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: Colors.teal.shade200),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  child: Column(
                    children: [
                      Icon(Icons.school_outlined,
                          size: 34, color: Colors.teal.shade700),
                      const SizedBox(height: 6),
                      Text(
                        'শিক্ষার্থীদের চাঁদা ও বকেয়া দেখতে শ্রেণি নির্বাচন করুন',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Colors.teal.shade900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'উপরের «শ্রেণি» ড্রপডাউন থেকে শ্রেণি বাছুন অথবা দাখিলা লিখে তাৎক্ষণিক অনুসন্ধান করুন।',
                        textAlign: TextAlign.center,
                        style:
                            TextStyle(fontSize: 11, color: Colors.teal.shade700),
                      ),
                    ],
                  ),
                ),
              )
            else
              AccountDueView(
                rows: roster,
                campaign: a.campaignById(a.campaignId),
                showDue: _onlyDue,
                embedded: true,
                onCollect: (row) => _collect(a, p, row),
              ),
          ],
        );
      case AccountsTab.expense:
        return ListView(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
          children: [
            _EntryCard(
              child: AccountEntryForm(
                key: ValueKey('acc-expense-${a.className}-${a.forik}'),
                kind: AccountKind.expense,
                categories: a.categoriesFor(AccountKind.expense),
                classes: classes,
                initialClass: a.className,
                initialForik: a.forik,
                initialCategoryId: a.categoryId,
                saving: a.saving,
                onSave: (d) => _save(a, d),
              ),
            ),
          ],
        );
      case AccountsTab.records:
        return AccountReportView(
          summary: a.summary,
          entries: a.entries,
          rangeLabel: accountsRangeLabel(a.from, a.to),
        );
    }
  }
}

/// ফিল্টার-কার্ড — ট্যাব · তারিখ-সীমা · শ্রেণি/ফরিক · খাত/চাঁদা · সার্চ।
class _ScopeCard extends StatelessWidget {
  final AccountsProvider a;
  final List<String> classes;
  final List<String> foriks;
  final bool onlyDue;
  final TextEditingController queryController;
  final VoidCallback onToggleDue;
  final VoidCallback onPickRange;

  const _ScopeCard({
    required this.a,
    required this.classes,
    required this.foriks,
    required this.onlyDue,
    required this.queryController,
    required this.onToggleDue,
    required this.onPickRange,
  });

  @override
  Widget build(BuildContext context) {
    final cats = a.tab == AccountsTab.expense
        ? a.expenseCategories
        : (a.tab == AccountsTab.income
            ? a.incomeCategories
            : [...a.incomeCategories, ...a.expenseCategories]);

    return Card(
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        child: Column(
          children: [
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<AccountsTab>(
                segments: const [
                  ButtonSegment(
                      value: AccountsTab.income, label: Text('আদায়')),
                  ButtonSegment(
                      value: AccountsTab.expense, label: Text('খরচ')),
                  ButtonSegment(
                      value: AccountsTab.records, label: Text('রেকর্ড')),
                ],
                selected: {a.tab},
                showSelectedIcon: false,
                onSelectionChanged: (s) => a.setTab(s.first),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: onPickRange,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.teal.withValues(alpha: 0.07),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.date_range_outlined,
                              size: 16, color: Colors.teal),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              accountsRangeLabel(a.from, a.to),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (a.tab == AccountsTab.income) ...[
                  const SizedBox(width: 6),
                  FilterChip(
                    label: const Text('শুধু বাকি', style: TextStyle(fontSize: 11)),
                    selected: onlyDue,
                    onSelected: (_) => onToggleDue(),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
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
                    onChanged: (v) => a.setScope(className: v ?? ''),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('acc-scope-forik-${a.className}'),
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
                Expanded(
                  child: DropdownButtonFormField<int>(
                    key: ValueKey('acc-cat-${a.tab}'),
                    initialValue: a.categoryId > 0 ? a.categoryId : null,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'খাত',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem(value: 0, child: Text('সব খাত')),
                      for (final c in cats)
                        DropdownMenuItem(value: c.id, child: Text(c.name)),
                    ],
                    onChanged: (v) => a.setCategory(v ?? 0),
                  ),
                ),
                if (a.tab == AccountsTab.income) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: a.campaignId > 0 ? a.campaignId : null,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'চাঁদা',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        const DropdownMenuItem(value: 0, child: Text('চাঁদা নয়')),
                        for (final c in a.campaigns)
                          DropdownMenuItem(
                              value: c.id, child: Text(c.title)),
                      ],
                      onChanged: (v) => a.setCampaign(v ?? 0),
                    ),
                  ),
                ],
              ],
            ),
            if (a.tab == AccountsTab.income) ...[
              const SizedBox(height: 8),
              TextField(
                controller: queryController,
                onChanged: a.setQuery,
                decoration: InputDecoration(
                  labelText: 'শিক্ষার্থীর দাখিলা বা নাম খুঁজুন',
                  hintText: 'দাখিলা বা নাম লিখুন...',
                  prefixIcon:
                      const Icon(Icons.person_search_outlined, size: 18),
                  isDense: true,
                  border: const OutlineInputBorder(),
                  suffixIcon: queryController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 16),
                          onPressed: () {
                            queryController.clear();
                            a.setQuery('');
                          },
                        )
                      : null,
                ),
              ),
            ] else if (a.tab == AccountsTab.records) ...[
              const SizedBox(height: 8),
              TextField(
                controller: queryController,
                onChanged: a.setQuery,
                decoration: InputDecoration(
                  labelText: 'দাখিলা / নোট / বিবরণ খুঁজুন',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  isDense: true,
                  border: const OutlineInputBorder(),
                  suffixIcon: queryController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 16),
                          onPressed: () {
                            queryController.clear();
                            a.setQuery('');
                          },
                        )
                      : null,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EntryCard extends StatelessWidget {
  final Widget child;

  const _EntryCard({required this.child});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
        child: child,
      ),
    );
  }
}

/// রোস্টার-সারি থেকে আদায় — চাঁদার প্রস্তাবিত টাকা ও ক্লাস/ফরিক আগেই বসানো।
class _CollectSheet extends StatelessWidget {
  final AccountsProvider provider;
  final AccountRosterRow row;
  final List<String> classes;
  final void Function(AccountEntryDraft) onSave;

  const _CollectSheet({
    required this.provider,
    required this.row,
    required this.classes,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    final campaign = provider.campaignById(provider.campaignId);
    final categoryId =
        provider.categoryId > 0 ? provider.categoryId : (campaign?.categoryId ?? 0);
    final preset = row.due > 0 ? row.due : row.expected;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${row.stuName.isEmpty ? row.dakhila : row.stuName}'
                    ' · দাখিলা ${toBnDigits(row.dakhila)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close, size: 20),
                ),
              ],
            ),
            if (campaign != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  '«${campaign.title}» · প্রত্যাশিত '
                  '${toBnDigits(accMoney(row.expected))}৳ · জমা '
                  '${toBnDigits(accMoney(row.paid))}৳',
                  style: const TextStyle(fontSize: 11, color: Colors.black54),
                ),
              ),
            AccountEntryForm(
              kind: AccountKind.income,
              categories: provider.categoriesFor(AccountKind.income),
              campaigns: [
                for (final c in provider.campaigns)
                  if (!c.isClosed) c,
              ],
              classes: classes,
              initialClass: row.className,
              initialForik: row.forikNo,
              initialCategoryId: categoryId,
              initialCampaignId: provider.campaignId,
              presetAmount: preset,
              saving: provider.saving,
              dakhila: row.dakhila,
              onSave: (draft) {
                onSave(draft);
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// নিচের স্টিকি বার — অপেক্ষমাণ-সংখ্যা · শেষ-সিঙ্ক · «আবার চেষ্টা»।
class _BottomBar extends StatelessWidget {
  final AccountsProvider a;

  const _BottomBar({required this.a});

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
                        'পাঠানো-বাকি ${toBnDigits(a.pending)}',
                        style: const TextStyle(
                            fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                      Text(
                        a.lastSyncLabel ??
                            (a.pending > 0
                                ? 'নেট পেলে সার্ভারে যাবে — ফোনে সংরক্ষিত'
                                : 'সার্ভারে মিলে আছে ✓'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 9.5, color: Colors.grey.shade700),
                      ),
                    ],
                  ),
                ),
                if (a.pending > 0)
                  TextButton.icon(
                    onPressed: a.retryFailed,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('আবার চেষ্টা',
                        style: TextStyle(fontSize: 11)),
                  ),
                const SizedBox(width: 4),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: Colors.teal.shade700),
                  onPressed: a.syncing ? null : () => a.sync(),
                  icon: a.syncing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.cloud_sync_outlined, size: 18),
                  label: const Text('সিঙ্ক'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
