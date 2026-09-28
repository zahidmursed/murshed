import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/teacher.dart';
import '../providers/teacher_provider.dart';
import '../services/teacher_directory.dart';
import '../utils/contact_helper.dart';
import '../widgets/teacher_avatar.dart';

/// শিক্ষক-তালিকা থেকে সরাসরি সাধারণ কল ও হোয়াটসঅ্যাপ
/// (Settings → "শিক্ষক তালিকা ও কল")।
///
/// শুধু নম্বরযুক্ত শিক্ষকরা দেখায় — বাকিদের কল করা যায় না, তাই তারা
/// "মোবাইল নেই" বলে চিহ্নিত থাকে।
class TeacherCallScreen extends StatefulWidget {
  const TeacherCallScreen({super.key});

  @override
  State<TeacherCallScreen> createState() => _TeacherCallScreenState();
}

class _TeacherCallScreenState extends State<TeacherCallScreen> {
  final _search = TextEditingController();
  bool _onlyCallable = true;

  @override
  void initState() {
    super.initState();
    // প্রথম খোলায় DB থেকে লোড (idempotent)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<TeacherProvider>().ensureLoaded();
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// নম্বর আছে কি না — না থাকলে কল/হোয়াটসঅ্যাপ অর্থহীন।
  static bool _hasNumber(TeacherInfo t) => t.mobile.trim().isNotEmpty;

  /// সাধারণ কল — সিস্টেম ডায়ালার (CALL_PHONE permission লাগে না,
  /// ব্যবহারকারী নিজে কল বোতাম চাপে)।
  Future<void> _call(TeacherInfo t) async {
    final ok = await ContactHelper.openDialer(t.mobile);
    if (!mounted || ok) return;
    _toast('ডায়ালার খোলা যায়নি', true);
  }

  /// হোয়াটসঅ্যাপ চ্যাট খোলে।
  Future<void> _whatsapp(TeacherInfo t) async {
    final intl = ContactHelper.normalizeBdMobile(t.mobile);
    if (intl == null) {
      _toast('নম্বরটি ঠিক নেই', true);
      return;
    }
    final ok = await ContactHelper.openWhatsAppChat(intl);
    if (!mounted || ok) return;
    _toast('হোয়াটসঅ্যাপ খোলা যায়নি', true);
  }

  void _toast(String msg, [bool bad = false]) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: bad ? Colors.red.shade700 : null,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final tProv = context.watch<TeacherProvider>();
    final q = TeacherDirectory.normText(_search.text).toLowerCase();

    var all = tProv.teachers;
    if (_onlyCallable) {
      all = all.where(_hasNumber).toList();
    }
    if (q.isNotEmpty) {
      all = all
          .where((t) =>
              t.className.toLowerCase().contains(q) ||
              t.nameBn.toLowerCase().contains(q) ||
              t.nameEn.toLowerCase().contains(q) ||
              t.mobile.contains(q) ||
              t.department.toLowerCase().contains(q) ||
              t.designation.toLowerCase().contains(q))
          .toList();
    }
    // ক্লাস অনুযায়ী সাজানো — একই ক্লাসের শিক্ষকরা পাশাপাশি
    all.sort((a, b) {
      final c = a.className.compareTo(b.className);
      return c != 0 ? c : a.forik.compareTo(b.forik);
    });
    final callable = tProv.teachers.where(_hasNumber).length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('শিক্ষক তালিকা ও কল'),
        backgroundColor: Colors.teal,
        actions: [
          IconButton(
            tooltip: _onlyCallable ? 'সব শিক্ষক দেখান' : 'শুধু কলযোগ্য',
            icon: Icon(_onlyCallable ? Icons.filter_alt : Icons.filter_alt_off),
            onPressed: () => setState(() => _onlyCallable = !_onlyCallable),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: TextField(
              controller: _search,
              decoration: InputDecoration(
                hintText: 'ক্লাস/নাম/মোবাইল দিয়ে খুঁজুন',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                tProv.loaded
                    ? 'মোট ${tProv.teachers.length} জন · '
                        'কলযোগ্য $callable জন'
                    : 'লোড হচ্ছে...',
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ),
          ),
          Expanded(child: _body(tProv.loaded, all)),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(12, 4, 12, 10),
        child: Text(
          '📞 সাধারণ কল · 💬 হোয়াটসঅ্যাপ চ্যাট খোলে (সেখান থেকেই কল/মেসেজ)',
          textAlign: TextAlign.center,
          style: TextStyle(
              fontSize: 11, color: Colors.black.withValues(alpha: 0.5)),
        ),
      ),
    );
  }

  Widget _body(bool loaded, List<TeacherInfo> all) {
    if (!loaded) {
      return const Center(child: CircularProgressIndicator());
    }
    if (all.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.school, size: 48, color: Colors.black26),
              const SizedBox(height: 12),
              Text(
                _onlyCallable
                    ? 'মোবাইল নম্বরযুক্ত কোনো শিক্ষক নেই।\n'
                        'সেটিংস → শিক্ষক তালিকা সম্পাদনা থেকে নম্বর যোগ করুন।'
                    : 'কোনো শিক্ষক পাওয়া যায়নি',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.black54),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.separated(
      itemCount: all.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final t = all[i];
        final canCall = _hasNumber(t);
        return ListTile(
          leading: TeacherAvatar(t, radius: 22),
          title: Text(
            t.displayName,
            style:
                const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          ),
          subtitle: Text(
            'ক্লাস: ${t.className}'
            '${t.forik.isEmpty ? '' : ' · ফরিক: ${t.forik}'}'
            // পদবি/বিভাগ থাকলে দেখানো হয় — কাকে কল করা হচ্ছে বোঝাতে
            '${t.designation.isEmpty ? '' : ' · ${t.designation}'}'
            '${t.designation.isNotEmpty || t.department.isEmpty ? '' : ' · ${t.department}'}'
            '${canCall ? '\n📞 ${t.mobile}' : '\nমোবাইল নেই'}',
            style: const TextStyle(fontSize: 12),
          ),
          isThreeLine: true,
          trailing: canCall
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'সাধারণ কল',
                      icon: const Icon(Icons.call, color: Colors.teal),
                      onPressed: () => _call(t),
                    ),
                    IconButton(
                      tooltip: 'হোয়াটসঅ্যাপ (কল/মেসেজ)',
                      icon: const Icon(Icons.chat, color: Colors.green),
                      onPressed: () => _whatsapp(t),
                    ),
                  ],
                )
              : const Text('—', style: TextStyle(color: Colors.black26)),
        );
      },
    );
  }
}