import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/chat_provider.dart';
import '../utils/alert_helper.dart';
import '../utils/call_guard.dart';

/// P৫ — **"অ্যাপ পেছনে থাকলেও কল/বার্তা ধরবে"** পাতা (স্ট্যাটাস + টগল + গাইড)।
///
/// কেন স্ক্রিন-ভিত্তিক লেখা: এই সমস্যাটির সমাধান অ্যাপের ভেতরে একা হয় না —
/// Doze/ROM অটো-স্টার্ট ফোন-নির্ভর। তাই যা **মাপা যায়** (service চলছে কি না,
/// ফুল-স্ক্রিন ইন্টেন্ট চালু কি না, ব্যাটারি-এক্সেম্পশন দেওয়া হয়েছে কি না)
/// সেগুলো সত্যি-সত্যি নেটিভ থেকে দেখানো হয়, আর যা বাকি থাকে তার জন্য
/// ROM-ভিত্তিক ম্যানুয়াল পথ লেখা থাকে।
class BackgroundCallSheet extends StatefulWidget {
  const BackgroundCallSheet({super.key});

  static Future<void> show(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => const BackgroundCallSheet(),
      );

  @override
  State<BackgroundCallSheet> createState() => _BackgroundCallSheetState();
}

class _BackgroundCallSheetState extends State<BackgroundCallSheet> {
  Map<String, dynamic> _st = const {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await CallGuard.status();
    if (!mounted) return;
    setState(() {
      _st = s;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<ChatProvider>();
    final rom = '${_st['rom'] ?? 'other'}';
    final running = _st['running'] == true;
    final fsi = _st['fullScreenAllowed'] != false;
    final battery = _st['batteryIgnoring'] == true;
    final notif = _st['notificationsEnabled'] != false;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.notifications_active_outlined, size: 20),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('ব্যাকগ্রাউন্ড কল ও বার্তা',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  ),
                  IconButton(
                    tooltip: 'আবার যাচাই করুন',
                    icon: const Icon(Icons.refresh, size: 20),
                    onPressed: _loading ? null : _load,
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: chat.keepAliveInBackground,
                title: const Text('অ্যাপ পেছনে থাকলেও সংযোগ ধরে রাখুন'),
                subtitle: Text(running
                    ? 'চলছে (মোড: ${_st['mode'] ?? 'keepalive'})'
                    : 'বন্ধ — শুধু অ্যাপ খোলা থাকা অবস্থায় কল/বার্তা আসবে'),
                onChanged: (v) async {
                  await chat.setKeepAliveInBackground(v);
                  await _load();
                },
              ),
              const SizedBox(height: 6),
              _row('নোটিফিকেশন', notif ? 'চালু' : 'বন্ধ — শব্দ/লক-স্ক্রিন UI হবে না',
                  ok: notif),
              if (!notif)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.notifications_active_outlined,
                        size: 18),
                    label: const Text('নোটিফিকেশন-অনুমতি দিন'),
                    onPressed: _askNotifications,
                  ),
                ),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                icon: const Icon(Icons.play_circle_outline, size: 18),
                label: const Text('পরীক্ষামূলক অ্যালার্ট দেখুন'),
                onPressed: _testNotification,
              ),
              _row('লক-স্ক্রিনে রিং UI (full-screen intent)',
                  fsi ? 'চালু' : 'আনুমতি দেওয়া নেই — নিচের পাতা থেকে দিন', ok: fsi),
              _row('ব্যাটারি অপ্টিমাইজেশন থেকে ছাড়পত্র',
                  battery ? 'নেওয়া হয়েছে' : 'নেওয়া হয়নি (Doze সকেট মেরে দেয়)',
                  ok: battery),
              if (!battery)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.battery_charging_full, size: 18),
                    label: const Text('ছাড়পত্র চান'),
                    onPressed: () async {
                      await CallGuard.requestIgnoreBattery();
                      await Future.delayed(const Duration(milliseconds: 400));
                      await _load();
                    },
                  ),
                ),
              if (!fsi || rom == 'huawei' || rom == 'miui')
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.settings_applications_outlined, size: 18),
                    label: const Text('ফোনের অটো-স্টার্ট / ইন্টেন্ট পাতা খুলুন'),
                    onPressed: () async {
                      await CallGuard.openAutostart();
                      await Future.delayed(const Duration(milliseconds: 400));
                      await _load();
                    },
                  ),
                ),
              const Divider(height: 24),
              Text('আপনার ফোনে যেভাবে করবেন',
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(romGuideText(rom),
                  style: const TextStyle(fontSize: 13, height: 1.45)),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.orange.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.orange.shade200),
                ),
                child: const Text(
                  '⚠️ অ্যাপটি recents-তালিকা থেকে সোয়াইপ করে বন্ধ করলে কিছুই '
                  'আর আসবে না — এই সংস্করণে Google-এর push (FCM) নেই, ইচ্ছা'
                  'করেই নেই (পুরো কাজই LAN-এর ভেতরে)। তাই অ্যাপ "পেছনে" থাকলে '
                  'ঠিক আছে, সম্পূর্ণ "মারা" থাকলে নয়।',
                  style: TextStyle(fontSize: 12.5, height: 1.4),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// নোটিফিকেশন-অনুমতি — একবারই সিস্টেম-ডায়ালগ আসবে; তারপর আবার
  /// যাচাই করে স্ট্যাটাস হালনাগাদ।
  Future<void> _askNotifications() async {
    final r = await AlertHelper.requestNotifications();
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(r == 'granted'
          ? 'নোটিফিকেশন-অনুমতি দেওয়া হয়েছে ✓'
          : 'অনুমতি দেওয়া হয়নি — কল/বার্তার শব্দ ও লক-স্ক্রিন UI আসবে না'),
    ));
  }

  /// ব্যবহারকারী নিজেই যাচাই করুন — চ্যানেল/অনুমতি/ভাইব্রেশন ঠিক আছে কি না।
  Future<void> _testNotification() async {
    final shown = await AlertHelper.notifyMessage(
      id: 'bg-self-test',
      title: 'পরীক্ষা সফল ✓',
      body: 'নোটিফিকেশন ও শব্দ ঠিকমতো কাজ করছে — কল/বার্তা এখন ব্যাকগ্রাউন্ডেও দেখাবে।',
    );
    if (!shown) await AlertHelper.vibrate();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(shown
          ? 'নোটিফিকেশন পাঠানো হয়েছে — শেড/হেড-আপ দেখুন'
          : 'নোটিফিকেশন অনুমতি নেই — অন্তত ভাইব্রেশন পাঠানো হলো'),
    ));
  }

  Widget _row(String label, String value, {required bool ok}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(ok ? Icons.check_circle_outline : Icons.error_outline,
                size: 18, color: ok ? Colors.green.shade700 : Colors.orange.shade800),
            const SizedBox(width: 8),
            Expanded(
              child: Text('$label: ', style: const TextStyle(fontSize: 13)),
            ),
            Flexible(
              child: Text(value,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: ok ? null : Colors.orange.shade900)),
            ),
          ],
        ),
      );
}
