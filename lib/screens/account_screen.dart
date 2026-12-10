import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/sync_models.dart';
import '../services/sync_api.dart';
import '../services/sync_service.dart';

/// `AccountScreen` — নিজের নাম, পাসওয়ার্ড, সেশন ও রিসেট-আবেদন (২০২৬-১১-১৮)।
///
/// সব কাজ সার্ভার-টোকেন-সুরক্ষিত API-তে যায়; সেশন-তালিকায় পূর্ণ টোকেন
/// কখনো আসে না (কেবল ১২-অক্ষরের key)। অফলাইনে খোলা গেলে একটি বন্ধুত্বপূর্ণ
/// বার্তা দেখিয়ে আগের স্ক্রিনেই থাকা যায় — অ্যাপের বাকি অংশ অফলাইনেই চলে।
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final _name = TextEditingController();
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  final _resetEmail = TextEditingController();

  AccountProfile? _profile;
  List<AccountSession> _sessions = const [];
  bool _loading = true;
  bool _busy = false;
  String _msg = '';
  bool _msgErr = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    _resetEmail.dispose();
    super.dispose();
  }

  SyncService get _sync => context.read<SyncService>();

  void _say(String m, {bool err = false}) {
    if (!mounted) return;
    setState(() {
      _msg = m;
      _msgErr = err;
    });
  }

  Future<void> _load() async {
    final sync = _sync;
    if (!sync.settings.isLoggedIn) {
      setState(() => _loading = false);
      _resetEmail.text = sync.settings.savedEmail.isNotEmpty
          ? sync.settings.savedEmail
          : sync.settings.email;
      return;
    }
    setState(() => _loading = true);
    try {
      final p = await sync.loadAccount();
      final sessions = await sync.loadAccountSessions();
      if (!mounted) return;
      setState(() {
        _profile = p;
        _sessions = sessions;
        _name.text = p.fullName;
        _loading = false;
      });
    } on SyncApiException catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _say(e.message, err: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _say('অ্যাকাউন্ট-তথ্য আনা যায়নি: $e', err: true);
    }
  }

  Future<void> _saveName() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      _say('নাম খালি রাখা যাবে না', err: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await _sync.updateAccountName(name);
      _say('নাম সংরক্ষণ হয়েছে ✓');
    } on SyncApiException catch (e) {
      _say(e.message, err: true);
    } catch (e) {
      _say('সংরক্ষণ ব্যর্থ: $e', err: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePassword() async {
    final cur = _current.text;
    final next = _next.text;
    final cfm = _confirm.text;
    if (cur.isEmpty || next.isEmpty || cfm.isEmpty) {
      _say('তিনটি ঘরই পূরণ করুন', err: true);
      return;
    }
    if (next.length < 8) {
      _say('নতুন পাসওয়ার্ড কমপক্ষে ৮ অক্ষরের হতে হবে', err: true);
      return;
    }
    if (next != cfm) {
      _say('নতুন পাসওয়ার্ড দুইবার একই দিন', err: true);
      return;
    }
    if (next == cur) {
      _say('নতুন পাসওয়ার্ড পুরনোটির মতোই — অন্য কিছু দিন', err: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final revoked = await _sync.changeAccountPassword(
        current: cur,
        next: next,
      );
      _current.clear();
      _next.clear();
      _confirm.clear();
      if (mounted) setState(() => _busy = false);
      await _load();
      _say('পাসওয়ার্ড বদলানো হয়েছে ✓ — অন্য $revokedটি সেশন বাতিল হয়েছে');
    } on SyncApiException catch (e) {
      if (mounted) setState(() => _busy = false);
      _say(e.message, err: true);
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      _say('বদলানো যায়নি: $e', err: true);
    }
  }

  Future<void> _revoke(AccountSession s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('সেশন বাতিল'),
        content: Text('${s.label} — এই সেশন থেকে লগআউট করবেন? '
            'ওই ডিভাইসে আবার লগইন করতে হবে।'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('না')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('বাতিল করুন')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await _sync.revokeAccountSession(
        key: s.key,
        deviceId: s.deviceId,
      );
      await _load();
      _say('সেশন বাতিল হয়েছে ✓');
    } on SyncApiException catch (e) {
      _say(e.message, err: true);
    } catch (e) {
      _say('সেশন বাতিল ব্যর্থ: $e', err: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _requestReset() async {
    final email = _resetEmail.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      _say('সঠিক ইমেইল দিন', err: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final msg = await _sync.requestPasswordReset(email);
      _say(msg);
    } on SyncApiException catch (e) {
      _say(e.message, err: true);
    } catch (e) {
      _say('আবেদন পাঠানো যায়নি: $e', err: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _when(String iso) {
    if (iso.isEmpty) return '—';
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return iso;
    String p(int v) => v.toString().padLeft(2, '0');
    return '${p(d.day)}/${p(d.month)}/${d.year} ${p(d.hour)}:${p(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn =
        context.select<SyncService, bool>((s) => s.settings.isLoggedIn);
    return Scaffold(
      appBar: AppBar(
        title: const Text('আমার অ্যাকাউন্ট'),
        backgroundColor: Colors.teal,
        actions: [
          IconButton(
            tooltip: 'রিফ্রেশ',
            onPressed: _loading || _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (_msg.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _msgErr ? Colors.red.shade50 : Colors.teal.shade50,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _msg,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: _msgErr
                            ? Colors.red.shade800
                            : Colors.teal.shade900,
                      ),
                    ),
                  ),
                if (!loggedIn) ...[
                  _resetCard(),
                ] else ...[
                  if (_profile?.mustChangePassword == true) _mustChangeBanner(),
                  _profileCard(),
                  const SizedBox(height: 12),
                  _passwordCard(),
                  const SizedBox(height: 12),
                  _sessionsCard(),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('পাসওয়ার্ড ভুলে গেছেন?',
                              style: TextStyle(
                                  fontSize: 14, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 6),
                          const Text(
                            'অফিস থেকে রিসেটের জন্য আবেদন পাঠান। admin অনুমোদন '
                            'করলে এক-বারের অস্থায়ী পাসওয়ার্ড জানানো হবে।',
                            style:
                                TextStyle(fontSize: 11, color: Colors.black54),
                          ),
                          const SizedBox(height: 8),
                          _resetCard(embedded: true),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _mustChangeBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        border: Border.all(color: Colors.orange.shade200),
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Row(
        children: [
          Icon(Icons.key_outlined, color: Colors.orange),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'এক-বারের অস্থায়ী পাসওয়ার্ড দিয়ে লগইন করেছেন — নিচ থেকে '
              'নিজের পাসওয়ার্ড বদলে নিন।',
              style: TextStyle(fontSize: 12.5, color: Colors.black87),
            ),
          ),
        ],
      ),
    );
  }

  Widget _profileCard() {
    final p = _profile;
    if (p == null) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.person_outline, color: Colors.teal),
                const SizedBox(width: 8),
                Text(p.isAdmin ? 'প্রোফাইল · প্রধান' : 'প্রোফাইল · শিক্ষক',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 4),
            Text(
                '${p.email}'
                '${p.username.isNotEmpty ? ' · @${p.username}' : ''}',
                style: const TextStyle(fontSize: 11, color: Colors.black54)),
            Text('শেষ লগইন: ${_when(p.lastLoginAt)}',
                style: const TextStyle(fontSize: 11, color: Colors.black54)),
            const SizedBox(height: 10),
            TextField(
              controller: _name,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'পূর্ণ নাম',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _busy ? null : _saveName,
                icon: const Icon(Icons.save_outlined, size: 18),
                label: const Text('নাম সংরক্ষণ'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _passwordCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.lock_outline, color: Colors.indigo),
                SizedBox(width: 8),
                Text('পাসওয়ার্ড বদলান',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'বদলালে অন্য সব ডিভাইসের সেশন বাতিল হবে — এই ফোনটি লগইন থাকবে।',
              style: TextStyle(fontSize: 11, color: Colors.black54),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _current,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'বর্তমান পাসওয়ার্ড',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _next,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'নতুন পাসওয়ার্ড (৮+ অক্ষর)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _confirm,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'নতুন পাসওয়ার্ড আবার',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _busy ? null : _changePassword,
                icon: const Icon(Icons.key, size: 18),
                label: const Text('পাসওয়ার্ড বদলান'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sessionsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.devices, color: Colors.deepPurple),
                const SizedBox(width: 8),
                Text('সক্রিয় সেশন (${_sessions.length})',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 4),
            if (_sessions.isEmpty)
              const Text('কোনো সক্রিয় সেশন নেই',
                  style: TextStyle(fontSize: 12, color: Colors.black54)),
            for (final s in _sessions)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  s.online ? Icons.smartphone : Icons.phone_android,
                  color: s.online ? Colors.green : Colors.grey,
                ),
                title: Text(s.label,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600)),
                subtitle: Text(
                  'Android ${s.android.isEmpty ? '?' : s.android} · '
                  'অ্যাপ ${s.appVersion.isEmpty ? '?' : s.appVersion}\n'
                  'শেষ সক্রিয়: ${_when(s.lastSeenAt)}'
                  '${s.current ? ' · এই ফোন' : ''}',
                  style: const TextStyle(fontSize: 11),
                ),
                isThreeLine: true,
                trailing: s.current
                    ? const Chip(
                        label: Text('এই সেশন', style: TextStyle(fontSize: 10)),
                        visualDensity: VisualDensity.compact,
                      )
                    : TextButton(
                        onPressed: _busy ? null : () => _revoke(s),
                        child: const Text('বাতিল'),
                      ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _resetCard({bool embedded = false}) {
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!embedded) ...[
          const Row(
            children: [
              Icon(Icons.help_outline, color: Colors.deepOrange),
              SizedBox(width: 8),
              Text('পাসওয়ার্ড ভুলে গেছেন?',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'ইমেইল দিন — admin প্যানেলের রিসেট-কিউতে আবেদন জমা হবে। '
            'অনুমোদনের পর এক-বারের অস্থায়ী পাসওয়ার্ড জানানো হবে।',
            style: TextStyle(fontSize: 11, color: Colors.black54),
          ),
          const SizedBox(height: 8),
        ],
        TextField(
          controller: _resetEmail,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          decoration: const InputDecoration(
            labelText: 'ইমেইল',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.tonalIcon(
            onPressed: _busy ? null : _requestReset,
            icon: const Icon(Icons.send_outlined, size: 18),
            label: const Text('রিসেট-আবেদন পাঠান'),
          ),
        ),
      ],
    );
    if (embedded) return body;
    return Card(
      child: Padding(padding: const EdgeInsets.all(12), child: body),
    );
  }
}
