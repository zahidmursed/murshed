import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/student.dart';
import '../providers/student_provider.dart';
import '../providers/teacher_provider.dart';
import '../services/whatsapp_template_service.dart';
import '../utils/contact_helper.dart';

/// শিক্ষার্থীর অভিভাবককে হোয়াটসঅ্যাপে বিভিন্ন ফরম্যাটে নোটিশ পাঠানোর বটম-শিট।
class WhatsAppNoticeDialog extends StatefulWidget {
  final Student student;
  final String? overrideMobile;

  const WhatsAppNoticeDialog({
    super.key,
    required this.student,
    this.overrideMobile,
  });

  static Future<void> show(BuildContext context, Student student, {String? overrideMobile}) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => WhatsAppNoticeDialog(
        student: student,
        overrideMobile: overrideMobile,
      ),
    );
  }

  @override
  State<WhatsAppNoticeDialog> createState() => _WhatsAppNoticeDialogState();
}

class _WhatsAppNoticeDialogState extends State<WhatsAppNoticeDialog> {
  late final TextEditingController _msgController;
  WhatsAppNoticeType _selectedType = WhatsAppNoticeType.absence;

  @override
  void initState() {
    super.initState();
    _msgController = TextEditingController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _applyTemplate(_selectedType);
    });
  }

  @override
  void dispose() {
    _msgController.dispose();
    super.dispose();
  }

  void _applyTemplate(WhatsAppNoticeType type) {
    _selectedType = type;
    final s = widget.student;
    final inst = context.read<StudentProvider>().institutionName;
    final tProv = context.read<TeacherProvider>();
    final teacher = tProv.find(s.className, s.forikNo);

    final tmpl = WhatsAppNoticeTemplate.defaults.firstWhere(
      (t) => t.type == type,
      orElse: () => WhatsAppNoticeTemplate.defaults.first,
    );

    final text = tmpl.buildMessage(
      student: s,
      institutionName: inst,
      teacherName: teacher?.displayName,
      teacherMobile: teacher?.mobile,
    );

    setState(() {
      _msgController.text = text;
    });
  }

  Future<void> _send() async {
    final rawMobile = widget.overrideMobile ?? widget.student.guardianMobile;
    final intl = ContactHelper.normalizeBdMobile(rawMobile.trim());
    if (intl == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('সঠিক মোবাইল নম্বর নেই')),
      );
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    final ok = await ContactHelper.openWhatsAppChat(intl, text: _msgController.text);
    if (!ok) {
      messenger.showSnackBar(
        const SnackBar(content: Text('হোয়াটসঅ্যাপ খোলা যায়নি')),
      );
    } else {
      nav.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.student;
    final rawMobile = widget.overrideMobile ?? s.guardianMobile;
    final viewInsets = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: viewInsets + 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.mark_chat_unread, color: Colors.green, size: 26),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'হোয়াটসঅ্যাপ নোটিশ: ${s.stuName}',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'নম্বর: $rawMobile · শ্রেণি: ${s.className}',
                      style: const TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const Divider(),
          const SizedBox(height: 4),
          const Text(
            'টেমপ্লেট নির্বাচন করুন:',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: WhatsAppNoticeTemplate.defaults.map((tmpl) {
                final isSelected = _selectedType == tmpl.type;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(tmpl.title),
                    selected: isSelected,
                    selectedColor: Colors.green.shade100,
                    labelStyle: TextStyle(
                      color: isSelected ? Colors.green.shade900 : Colors.black87,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                      fontSize: 12,
                    ),
                    onSelected: (val) {
                      if (val) _applyTemplate(tmpl.type);
                    },
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _msgController,
            maxLines: 6,
            minLines: 4,
            style: const TextStyle(fontSize: 13, height: 1.4),
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              contentPadding: const EdgeInsets.all(10),
              labelText: 'বার্তা সম্পাদনা করুন',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.chat_bubble_outline, size: 18),
                  label: const Text('ফাঁকা চ্যাট'),
                  onPressed: () async {
                    final raw = widget.overrideMobile ?? widget.student.guardianMobile;
                    final intl = ContactHelper.normalizeBdMobile(raw.trim());
                    if (intl == null) return;
                    Navigator.pop(context);
                    await ContactHelper.openWhatsAppChat(intl);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: const Icon(Icons.send, size: 18),
                  label: const Text(
                    'হোয়াটসঅ্যাপে পাঠান',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  onPressed: _send,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
