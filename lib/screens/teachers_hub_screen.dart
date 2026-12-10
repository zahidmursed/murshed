import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/teacher_provider.dart';
import 'teacher_call_screen.dart';
import 'teacher_manage_screen.dart';

/// **শিক্ষক তালিকা ও কল — এক আইকনের হাব** (সংস্করণ ৯৮)।
///
/// আগে দুই কাজ দুই জায়গায় ছিল (সেটিংসে আলাদা দুই এন্ট্রি; হোমে আলাদা
/// প্রশাসনিক টাইল)। এখন হোমের এক টাইল থেকেই:
///  • **কল / হোয়াটসঅ্যাপ** — নাম/ক্লাস ধরে খুঁজে সরাসরি ডায়াল বা চ্যাট
///  • **সম্পাদনা** — রিপোর্ট-ফরমের শিক্ষক (নাম/মোবাইল/ছবি) যোগ-বদল-মুছা
///
/// দুটোই নিজের Scaffold-সহ পূর্ণ পেজ, তাই হাব শুধু গন্তব্য বাছায়।
class TeachersHubScreen extends StatelessWidget {
  const TeachersHubScreen({super.key});

  void _open(BuildContext context, Widget page) => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => page),
      );

  @override
  Widget build(BuildContext context) {
    final tp = context.watch<TeacherProvider>();
    final total = tp.teachers.length;
    final callable =
        tp.teachers.where((t) => t.mobile.trim().isNotEmpty).length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('শিক্ষক তালিকা ও কল'),
        backgroundColor: Colors.teal,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.teal.shade50,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.teal.shade100),
            ),
            child: Row(
              children: [
                const Icon(Icons.school_outlined,
                    size: 30, color: Colors.teal),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    tp.loaded
                        ? 'মোট শিক্ষক: $total · নম্বরসহ: $callable\n'
                            'যেকোনো একটি কাজ বেছে নিন।'
                        : 'শিক্ষক-তালিকা লোড হচ্ছে…',
                    style: TextStyle(
                        fontSize: 13, color: Colors.teal.shade900, height: 1.35),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _HubCard(
            icon: Icons.call,
            color: Colors.green.shade700,
            title: 'কল ও হোয়াটসঅ্যাপ',
            subtitle: 'ক্লাস/নাম/মোবাইল দিয়ে খুঁজে সরাসরি ডায়াল বা চ্যাট — '
                'রিপোর্ট ফরম খোলার দরকার নেই',
            onTap: () => _open(context, const TeacherCallScreen()),
          ),
          const SizedBox(height: 12),
          _HubCard(
            icon: Icons.edit_note,
            color: Colors.brown.shade600,
            title: 'তালিকা সম্পাদনা',
            subtitle: 'নাম, মোবাইল, দায়িত্ব, ছবি — নতুন যোগ, সংশোধন, '
                'মুছে ফেলা; রিপোর্ট ফরমে সঙ্গে সঙ্গে প্রতিফলিত হয়',
            onTap: () => _open(context, const TeacherManageScreen()),
          ),
        ],
      ),
    );
  }
}

class _HubCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _HubCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 1.5,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: color, size: 26),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontSize: 15.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text(subtitle,
                        style: TextStyle(
                            fontSize: 12.5,
                            color: Colors.grey.shade700,
                            height: 1.35)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: Colors.grey),
            ],
          ),
        ),
      ),
    );
  }
}
