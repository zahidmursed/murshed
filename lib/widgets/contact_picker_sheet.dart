import 'package:flutter/material.dart';

import '../models/chat_models.dart';
import 'online_dot.dart';

/// "কার সাথে / কাকে যোগ করবো" — সার্চসহ অংশগ্রহণকারী-তালিকা।
///
/// `showModalBottomSheet`-এর নিজস্ব সার্চ-প্যারামিটার নেই (Flutter 3.47), তাই
/// সার্চ ফিল্ডটি এই ওইজেটের ভেতরেই — ১০+ অ্যাকাউন্টে দ্রুত খুঁজতে দরকার হয়।
class ContactPickerSheet extends StatefulWidget {
  final String title;
  final List<ChatContact> contacts;
  final void Function(ChatContact c) onPick;

  const ContactPickerSheet({
    super.key,
    required this.title,
    required this.contacts,
    required this.onPick,
  });

  /// সহজ কলার: শীট খুলে একজন বেছে নিন।
  static Future<void> show(BuildContext context,
      {required String title,
      required List<ChatContact> contacts,
      required void Function(ChatContact c) onPick}) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ContactPickerSheet(
        title: title,
        contacts: contacts,
        onPick: (c) {
          Navigator.pop(context);
          onPick(c);
        },
      ),
    );
  }

  @override
  State<ContactPickerSheet> createState() => _ContactPickerSheetState();
}

class _ContactPickerSheetState extends State<ContactPickerSheet> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final list = _q.trim().isEmpty
        ? widget.contacts
        : widget.contacts
            .where((c) => c.name.toLowerCase().contains(_q.toLowerCase()))
            .toList();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.title,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 8),
            TextField(
              autofocus: false,
              onChanged: (v) => setState(() => _q = v),
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18),
                hintText: 'নাম লিখুন…',
              ),
            ),
            const SizedBox(height: 6),
            Flexible(
              child: list.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('মিলে নি',
                          style: TextStyle(color: Colors.grey.shade600)),
                    )
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (final c in list)
                          ListTile(
                            dense: true,
                            leading: OnlineDot(online: c.online),
                            title: Text(c.name),
                            subtitle: Text(c.role == 'admin' ? 'প্রধান' : 'শিক্ষক'),
                            onTap: () => widget.onPick(c),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
