import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/account_models.dart';

/// হিসাবের এক এন্ট্রি-ফর্ম (জমা বা খরচ) — প্যানেলের §৬.৩ ধাপের সরল রূপ।
///
/// অটো-সুবিধা: খাত/চাঁদা বাছলে টাকার ঘর প্রস্তাবিত মানসহ ভরে ওঠে; বাছা
/// শ্রেণি-ফরিক ধরে রাখা হয়; ইউজার-অনুমতি থাকলে স্কোপ লক থাকে।
class AccountEntryForm extends StatefulWidget {
  final AccountKind kind;
  final List<AccountCategory> categories;
  final List<AccountCampaign> campaigns; // income-এ খোলা চাঁদা
  final List<String> classes;
  final List<String> foriks;
  final String initialClass;
  final String initialForik;
  final int initialCategoryId;
  final int initialCampaignId;
  final double presetAmount;
  final bool saving;

  /// নির্দিষ্ট ছাত্রের আদায় (রোস্টার-সারি থেকে) — ফাঁকা হলে সাধারণ এন্ট্রি।
  final String dakhila;
  final void Function(AccountEntryDraft draft) onSave;

  const AccountEntryForm({
    super.key,
    required this.kind,
    required this.categories,
    required this.onSave,
    this.campaigns = const [],
    this.classes = const [],
    this.foriks = const [],
    this.initialClass = '',
    this.initialForik = '',
    this.initialCategoryId = 0,
    this.initialCampaignId = 0,
    this.presetAmount = 0,
    this.saving = false,
    this.dakhila = '',
  });

  @override
  State<AccountEntryForm> createState() => _AccountEntryFormState();
}

class _AccountEntryFormState extends State<AccountEntryForm> {
  late int _categoryId = widget.initialCategoryId;
  late int _campaignId = widget.initialCampaignId;
  late String _className = widget.initialClass;
  late String _forik = widget.initialForik;
  final _amount = TextEditingController();
  final _note = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.presetAmount > 0) _amount.text = accMoney(widget.presetAmount);
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  bool get _isIncome => widget.kind == AccountKind.income;

  void _submit() {
    final amount = accParseAmount(_amount.text);
    if (_categoryId <= 0) {
      _snack('আগে খাত বাছুন');
      return;
    }
    if (amount <= 0) {
      _snack('টাকার পরিমাণ দিন');
      return;
    }
    widget.onSave(AccountEntryDraft(
      kind: widget.kind,
      categoryId: _categoryId,
      campaignId: _campaignId,
      dakhila: widget.dakhila,
      className: _className,
      forikNo: _forik,
      amount: amount,
      note: _note.text.trim(),
    ));
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(m)));

  @override
  Widget build(BuildContext context) {
    final amount = accParseAmount(_amount.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<int>(
          initialValue: _categoryId > 0 ? _categoryId : null,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: _isIncome ? 'জমার খাত' : 'খরচের খাত',
            isDense: true,
            border: const OutlineInputBorder(),
          ),
          items: [
            for (final c in widget.categories)
              DropdownMenuItem(value: c.id, child: Text(c.name)),
          ],
          onChanged: widget.saving
              ? null
              : (v) {
                  setState(() => _categoryId = v ?? 0);
                },
        ),
        if (_isIncome && widget.campaigns.isNotEmpty) ...[
          const SizedBox(height: 8),
          DropdownButtonFormField<int>(
            initialValue: _campaignId > 0 ? _campaignId : null,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'চাঁদা (ঐচ্ছিক)',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            items: [
              const DropdownMenuItem(value: 0, child: Text('চাঁদা ছাড়া')),
              for (final c in widget.campaigns)
                DropdownMenuItem(
                  value: c.id,
                  child: Text('${c.title} · ${accMoney(c.defaultAmount)}৳'),
                ),
            ],
            onChanged: widget.saving
                ? null
                : (v) => setState(() {
                      _campaignId = v ?? 0;
                      for (final c in widget.campaigns) {
                        if (c.id == _campaignId && c.defaultAmount > 0) {
                          _amount.text = accMoney(c.defaultAmount);
                          break;
                        }
                      }
                    }),
          ),
        ],
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _className.isEmpty ? null : _className,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'শ্রেণি',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                items: [
                  DropdownMenuItem(
                      value: '',
                      child: Text(_isIncome ? 'সব শ্রেণি' : 'কেন্দ্রীয় তহবিল')),
                  for (final c in widget.classes)
                    DropdownMenuItem(value: c, child: Text(c)),
                ],
                onChanged: widget.saving
                    ? null
                    : (v) => setState(() {
                          _className = v ?? '';
                          _forik = '';
                        }),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButtonFormField<String>(
                key: ValueKey('acc-forik-$_className'),
                initialValue: _forik.isEmpty ? null : _forik,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'ফরিক',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(value: '', child: Text('সব ফরিক')),
                  for (final f in widget.foriks)
                    DropdownMenuItem(value: f, child: Text('ফরিক $f')),
                ],
                onChanged: widget.saving || _className.isEmpty
                    ? null
                    : (v) => setState(() => _forik = v ?? ''),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            // শুধু অঙ্ক/দশমিক/কমা — Backspace/Delete স্বাভাবিকভাবে কাজ করে
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.০-৯,]')),
          ],
          decoration: const InputDecoration(
            labelText: 'টাকা',
            prefixText: '৳ ',
            isDense: true,
            border: OutlineInputBorder(),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _note,
          maxLength: 190,
          decoration: const InputDecoration(
            labelText: 'নোট (ঐচ্ছিক)',
            isDense: true,
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: Text(
                amount > 0 ? '${accMoney(amount)} টাকা' : '',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: _isIncome ? Colors.green.shade800 : Colors.red.shade800,
                ),
              ),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor:
                    _isIncome ? Colors.teal.shade700 : Colors.deepOrange.shade700,
              ),
              onPressed: widget.saving ? null : _submit,
              icon: widget.saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.save_outlined, size: 18),
              label: Text(_isIncome ? 'জমা সংরক্ষণ' : 'খরচ সংরক্ষণ'),
            ),
          ],
        ),
      ],
    );
  }
}
