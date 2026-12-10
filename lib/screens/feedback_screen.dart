import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/feedback_models.dart';
import '../services/feedback_service.dart';

/// **অভিযোগ ও পরামর্শ স্ক্রিন** — মতামত জমাদান ও ট্র্যাকিং।
class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key});

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  FeedbackService? _service;

  // ফর্ম ফিল্ড
  FeedbackType _selectedType = FeedbackType.complaint;
  FeedbackCategory _selectedCategory = FeedbackCategory.general;
  bool _isAnonymous = false;
  final _titleController = TextEditingController();
  final _descController = TextEditingController();
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _trackSearchController = TextEditingController();

  bool _submitting = false;
  bool _loadingList = false;
  List<FeedbackItem> _submissions = [];
  String _listMessage = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _initService();
  }

  Future<void> _initService() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _service = FeedbackService(prefs);
    });
    _loadSubmissions();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _titleController.dispose();
    _descController.dispose();
    _nameController.dispose();
    _phoneController.dispose();
    _trackSearchController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final title = _titleController.text.trim();
    final desc = _descController.text.trim();

    if (title.isEmpty) {
      _showSnack('বিষয় বা শিরোনাম লিখুন');
      return;
    }
    if (desc.isEmpty) {
      _showSnack('বিস্তারিত বিবরণ লিখুন');
      return;
    }

    setState(() => _submitting = true);

    final res = await _service?.submitFeedback(
      type: _selectedType,
      category: _selectedCategory,
      isAnonymous: _isAnonymous,
      title: title,
      description: desc,
      userName: _nameController.text.trim(),
      userPhone: _phoneController.text.trim(),
    );

    setState(() => _submitting = false);

    if (!mounted) return;

    if (res?.ok == true) {
      _titleController.clear();
      _descController.clear();
      _nameController.clear();
      _phoneController.clear();

      _showSuccessDialog(res!.trackingCode);
      _loadSubmissions();
    } else {
      _showSnack(res?.message ?? 'জমা দেওয়া সম্ভব হয়নি');
    }
  }

  Future<void> _loadSubmissions({String trackingCode = ''}) async {
    if (_service == null) return;
    setState(() => _loadingList = true);

    final res = await _service!.fetchFeedbacks(trackingCode: trackingCode);
    if (!mounted) return;

    setState(() {
      _loadingList = false;
      _submissions = res.items;
      _listMessage = res.message;
    });
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _showSuccessDialog(String code) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.check_circle, color: Colors.green),
            SizedBox(width: 8),
            Text('সফলভাবে জমা হয়েছে', style: TextStyle(fontSize: 16)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('আপনার আবেদনটি কর্তৃপক্ষের নিকট সফলভাবে পৌঁছেছে।'),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.green.shade200),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('ট্র্যাকিং কোড:', style: TextStyle(fontSize: 11, color: Colors.black54)),
                        SelectableText(
                          code,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.teal),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy, size: 20),
                    tooltip: 'কপি',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: code));
                      _showSnack('ট্র্যাকিং কোড কপি হয়েছে');
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'এই কোডটি দিয়ে পরবর্তীতে আবেদনের অগ্রগতি দেখতে পারবেন।',
              style: TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              _tabController.animateTo(1);
            },
            child: const Text('ঠিক আছে'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('অভিযোগ ও পরামর্শ'),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.edit_note), text: 'মতামত দিন'),
            Tab(icon: Icon(Icons.history), text: 'আমার আবেদনসমূহ'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildSubmitTab(),
          _buildHistoryTab(),
        ],
      ),
    );
  }

  Widget _buildSubmitTab() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          color: Colors.amber.shade50,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: Colors.amber.shade200),
          ),
          child: const Padding(
            padding: EdgeInsets.all(12),
            child: Row(
              children: [
                Icon(Icons.info_outline, color: Colors.amber, size: 22),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'আপনার যেকোনো অভিযোগ বা মূল্যবান পরামর্শ সরাসরি মাদ্রাসার দায়িত্বশীল কর্তৃপক্ষের নিকট পৌঁছাবে। প্রয়োজনে পরিচয় গোপন রাখতে পারেন।',
                    style: TextStyle(fontSize: 12, color: Colors.black87),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        // ধরন বাছাই
        const Text('আবেদনের ধরন', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        const SizedBox(height: 6),
        SegmentedButton<FeedbackType>(
          segments: [
            for (final t in FeedbackType.values)
              ButtonSegment(
                value: t,
                label: Text('${t.icon} ${t.label}'),
              ),
          ],
          selected: {_selectedType},
          onSelectionChanged: (s) => setState(() => _selectedType = s.first),
        ),
        const SizedBox(height: 14),

        // খাত / ক্যাটাগরি
        const Text('বিভাগ / বিষয়শ্রেণি', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        const SizedBox(height: 6),
        DropdownButtonFormField<FeedbackCategory>(
          initialValue: _selectedCategory,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          ),
          items: [
            for (final c in FeedbackCategory.values)
              DropdownMenuItem(value: c, child: Text(c.label)),
          ],
          onChanged: (v) => setState(() => _selectedCategory = v ?? FeedbackCategory.general),
        ),
        const SizedBox(height: 14),

        // পরিচয় গোপন
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('পরিচয় গোপন রাখুন (বেনামী আবেদন)', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
          subtitle: const Text('আপনার নাম, ফোন বা আইডি কোনোটিই প্রকাশ পাবে না', style: TextStyle(fontSize: 11, color: Colors.black54)),
          value: _isAnonymous,
          onChanged: (v) => setState(() => _isAnonymous = v),
        ),
        if (!_isAnonymous) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'নাম (ঐচ্ছিক)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _phoneController,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'মোবাইল (ঐচ্ছিক)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),

        // শিরোনাম
        TextField(
          controller: _titleController,
          decoration: const InputDecoration(
            labelText: 'শিরোনাম বা মূল বিষয় *',
            hintText: 'সংক্ষেপে বিষয় লিখুন...',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 14),

        // বিস্তারিত
        TextField(
          controller: _descController,
          maxLines: 5,
          decoration: const InputDecoration(
            labelText: 'বিস্তারিত বিবরণ *',
            hintText: 'আপনার অভিযোগ বা পরামর্শের পূর্ণাঙ্গ বিবরণ লিখুন...',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 18),

        FilledButton.icon(
          onPressed: _submitting ? null : _submit,
          style: FilledButton.styleFrom(
            backgroundColor: Colors.teal,
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
          icon: _submitting
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.send_rounded),
          label: Text(_submitting ? 'পাঠানো হচ্ছে...' : 'জমা দিন', style: const TextStyle(fontSize: 15)),
        ),
      ],
    );
  }

  Widget _buildHistoryTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _trackSearchController,
                  decoration: const InputDecoration(
                    hintText: 'ট্র্যাকিং কোড দিয়ে খুঁজুন...',
                    prefixIcon: Icon(Icons.search, size: 20),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => _loadSubmissions(trackingCode: _trackSearchController.text.trim()),
                child: const Text('খুঁজুন'),
              ),
            ],
          ),
        ),
        Expanded(
          child: _loadingList
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: () => _loadSubmissions(),
                  child: _submissions.isEmpty
                      ? ListView(
                          padding: const EdgeInsets.all(32),
                          children: [
                            const Icon(Icons.inbox_outlined, size: 48, color: Colors.grey),
                            const SizedBox(height: 12),
                            Text(
                              _listMessage.isNotEmpty ? _listMessage : 'এখনো কোনো আবেদন পাওয়া যায়নি।',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.grey),
                            ),
                          ],
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _submissions.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (ctx, i) => _buildFeedbackCard(_submissions[i]),
                        ),
                ),
        ),
      ],
    );
  }

  Widget _buildFeedbackCard(FeedbackItem item) {
    final statusColor = switch (item.status) {
      FeedbackStatus.pending => Colors.orange,
      FeedbackStatus.inReview => Colors.blue,
      FeedbackStatus.resolved => Colors.green,
      FeedbackStatus.closed => Colors.grey,
    };

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: Colors.grey.shade300),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(
                    color: item.type == FeedbackType.complaint ? Colors.red.shade50 : Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${item.type.icon} ${item.type.label}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: item.type == FeedbackType.complaint ? Colors.red.shade800 : Colors.blue.shade800,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(item.category.label, style: const TextStyle(fontSize: 11.5, color: Colors.black54)),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: statusColor.withValues(alpha: 0.4)),
                  ),
                  child: Text(
                    item.status.label,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: statusColor),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(item.title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(item.description, style: const TextStyle(fontSize: 12.5, color: Colors.black87)),
            if (item.adminNote.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.green.shade50,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: Colors.green.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('কর্তৃপক্ষের উত্তর:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.green)),
                    const SizedBox(height: 2),
                    Text(item.adminNote, style: const TextStyle(fontSize: 12, color: Colors.black87)),
                  ],
                ),
              ),
            ],
            const Divider(height: 18),
            Row(
              children: [
                Text('কোড: ${item.trackingCode}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.black54)),
                const Spacer(),
                Text(item.createdAt.length >= 10 ? item.createdAt.substring(0, 10) : '', style: const TextStyle(fontSize: 10.5, color: Colors.black45)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
