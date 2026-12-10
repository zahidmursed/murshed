import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/document.dart' show DocType, DocTypeLabel;
import '../models/sync_models.dart'
    show DiagCheck, DiagReport, DiagStatus, SyncFix;
import '../providers/chat_provider.dart';
import '../providers/student_provider.dart';
import '../services/sync_api.dart';
import '../services/sync_service.dart';
import '../utils/gallery_saver.dart';
import '../utils/task_controller.dart';
import '../widgets/task_progress_dialog.dart';
import '../widgets/update_flow.dart';
import 'account_screen.dart';
import 'sync_history_screen.dart';

/// S2: ক্লাউড সিঙ্ক স্ক্রিন — লগইন, অবস্থা, ম্যানুয়াল সি্ক ও admin-তালিকা আপলোড।
///
/// অফলাইন-ফার্স্ট নীতি: কখনো লগইন করতে বাধ্য নয়। লগইন না করলে এখানে
/// শুধু ফর্ম দেখায়; অ্যাপের বাকি সব কাজ আগের মতোই চলে।
class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key});

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> with WidgetsBindingObserver {
  final _urlCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();

  bool _obscure = true;
  bool _testing = false;
  bool _loggingIn = false;
  bool _registering = false;
  bool _showRegister = false;
  bool _uploadOld = true;
  bool _replaceStudents = false;

  /// "সব ঠিক করুন" ডায়াগনস্টিক চলছে কি না।
  bool _diagnosing = false;
  DiagReport? _diag;

  /// ইতিহাস-স্ক্রিন খোলা আছে কি না (AppBar ব্যাজ ঘোরানোর জন্য)।
  bool _diagnoseExpanded = true;
  String _message = '';
  bool _messageOk = true;

  @override
  void initState() {
    super.initState();
    // লাইফসাইকেল শুনতে হলে অবজার্ভার রেজিস্টার করতে হয়
    WidgetsBinding.instance.addObserver(this);
    final s = context.read<SyncService>().settings;
    _urlCtrl.text = s.serverUrl;
    // শেষ সফল লগইনের ইমেইল অটো-ফিল (সংরক্ষিত থাকে)
    _emailCtrl.text = s.savedEmail.isNotEmpty ? s.savedEmail : s.email;
    _restorePassword(s.savedPasswordCipher);
  }

  /// পাসওয়ার্ড Keystore-এ এনক্রিপ্ট করা অবস্থায় থাকে — এখানে ডিকোড করে বসানো হয়।
  /// Keystore না থাকলে বা ট্যাগ না মিললে ফাঁকা থাকে (নিরাপদ)।
  Future<void> _restorePassword(String cipher) async {
    if (cipher.isEmpty) return;
    final plain = await GallerySaver.secureRead(cipher);
    if (plain == null || plain.isEmpty) return;
    if (!mounted) return;
    setState(() => _passCtrl.text = plain);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // নিরাপত্তা: অ্যাপ ব্যাকগ্রাউন্ডে গেলে মেমরি থেকে পাসওয়ার্ড মুছে ফেলি —
    // অ্যাপ-সুইচার/মাল্টিটাস্কিং থেকে ফিরে পাসওয়ার্ড দেখা যাবে না।
    // শুধু মুছি; ডিকোড কিন্তু ব্যবহারকারী ফিরে এলে লগইন বাটনে চাপ দিলে
    // (সেখানে `_restorePassword`) আবার বসানো হয়।
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _passCtrl.clear();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _urlCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _usernameCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  void _setMessage(String text, {bool ok = true}) {
    if (!mounted) return;
    setState(() {
      _message = text;
      _messageOk = ok;
    });
  }

  /// সংযোগ পরীক্ষা — ping.php (লগইন ছাড়াই)।
  Future<void> _test() async {
    setState(() {
      _testing = true;
      _message = '';
    });
    try {
      final res =
          await context.read<SyncService>().testConnection(_urlCtrl.text);
      _setMessage(
          'সার্ভার ঠিক আছে ✓ (ডাটাবেজ: ${res.dbOk ? "সচল" : "ত্রুটি"}, '
          'সার্ভারে ${res.students} জন)',
          ok: res.dbOk);
    } on SyncApiException catch (e) {
      _setMessage(e.message, ok: false);
    } catch (e) {
      _setMessage('সংযোগ ব্যর্থ: $e', ok: false);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _login() async {
    // ব্যাকগ্রাউন্ডে গেলে ফিল্ড মুছে গিয়েছিল — চাপ দিলে সাইফার থেকে ফেরাই
    final s = context.read<SyncService>().settings;
    if (_passCtrl.text.isEmpty && s.savedPasswordCipher.isNotEmpty) {
      await _restorePassword(s.savedPasswordCipher);
      if (!mounted) return;
    }
    if (_urlCtrl.text.trim().isEmpty ||
        _emailCtrl.text.trim().isEmpty ||
        _passCtrl.text.isEmpty) {
      _setMessage('সার্ভারের ঠিকানা, ইমেইল ও পাসওয়ার্ড — তিনটিই দিন',
          ok: false);
      return;
    }
    setState(() {
      _loggingIn = true;
      _message = '';
    });
    try {
      final res = await context.read<SyncService>().login(
            rawUrl: _urlCtrl.text,
            email: _emailCtrl.text,
            password: _passCtrl.text,
          );
      _passCtrl.clear();
      _setMessage(
          'লগইন সফল ✓ (${res.name} — ${res.role == 'admin' ? "প্রধান" : "শিক্ষক"})');
      // অস্থায়ী পাসওয়ার্ড দিয়ে ঢুকলে এখনই বদলানোর প্রস্তাব (বাধ্যতামূলক নয় —
      // পুরোনো APK/সার্ভার-মিসম্যাচে কিছুই ভাঙে না)
      if (res.mustChangePassword && mounted) {
        await _promptChangePassword();
      }
    } on SyncApiException catch (e) {
      _setMessage(e.isAuth ? 'ইমেইল বা পাসওয়ার্ড ভুল' : e.message, ok: false);
    } catch (e) {
      _setMessage('লগইন ব্যর্থ: $e', ok: false);
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  /// অস্থায়ী পাসওয়ার্ড-লগইনের পর বদলানোর প্রস্তাব।
  Future<void> _promptChangePassword() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('পাসওয়ার্ড বদলান'),
        content: const Text(
            'অস্থায়ী পাসওয়ার্ড দিয়ে লগইন করেছেন। এখনই নিজের পাসওয়ার্ড '
            'বদলে নিলে অ্যাকাউন্ট নিরাপদ থাকবে।'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('পরে')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('এখনই বদলান')),
        ],
      ),
    );
    if (go == true && mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const AccountScreen()),
      );
    }
  }

  Future<void> _register() async {
    if (_nameCtrl.text.trim().isEmpty ||
        _usernameCtrl.text.trim().isEmpty ||
        _emailCtrl.text.trim().isEmpty ||
        _passCtrl.text.length < 8) {
      _setMessage(
          'নাম, ইউজারনেম, ইমেইল দিন; পাসওয়ার্ড কমপক্ষে ৮ অক্ষরের হতে হবে।',
          ok: false);
      return;
    }
    setState(() {
      _registering = true;
      _message = '';
    });
    try {
      final api = SyncApi(baseUrl: _urlCtrl.text);
      await api.ping();
      final message = await api.register(
        email: _emailCtrl.text,
        username: _usernameCtrl.text,
        fullName: _nameCtrl.text,
        password: _passCtrl.text,
      );
      _passCtrl.clear();
      _setMessage(message);
      setState(() => _showRegister = false);
    } on SyncApiException catch (e) {
      _setMessage(e.message, ok: false);
    } catch (e) {
      _setMessage('আবেদন পাঠানো যায়নি: $e', ok: false);
    } finally {
      if (mounted) setState(() => _registering = false);
    }
  }

  /// "সব ঠিক করুন" — এক ট্যাপে সব সমস্যা খুঁজে বের করে, প্রতিটির জন্য
  /// সমাধান-বোতাম দেখায়।
  Future<void> _diagnose() async {
    setState(() {
      _diagnosing = true;
      _message = '';
    });
    try {
      final r = await context.read<SyncService>().runDiagnostics();
      if (!mounted) return;
      setState(() {
        _diag = r;
        _diagnoseExpanded = !r.allOk;
      });
      if (r.allOk) {
        _setMessage('সব ঠিক আছে ✓ — সিঙ্ক যেকোনো সময় চলবে');
      }
    } catch (e) {
      _setMessage('পরীক্ষা চালাতে সমস্যা: $e', ok: false);
    } finally {
      if (mounted) setState(() => _diagnosing = false);
    }
  }

  /// ডায়াগনস্টিকের প্রস্তাবিত সমাধান এক-ট্যাপে প্রয়োগ।
  Future<void> _applyFix(SyncFix fix) async {
    final svc = context.read<SyncService>();
    switch (fix) {
      case SyncFix.editServer:
        // লগইন কার্ডে ফেরা — ঠিকানা ফোকাস + ইতিহাস-চিপ দেখানো
        setState(() => _diag = null);
        _message = 'নিচে সার্ভারের ঠিকানা দিন';
        break;
      case SyncFix.tryOtherServer:
        final others = svc.settings.otherServers;
        if (others.isEmpty) {
          _setMessage('আগে কোনো ঠিকানা সংরক্ষিত নেই', ok: false);
        } else {
          setState(() {
            _urlCtrl.text = others.first;
            _diag = null;
          });
          _setMessage('আগের ঠিকানাটি বসানো হয়েছে — "সংযোগ পরীক্ষা" চাপুন');
        }
        break;
      case SyncFix.relogin:
        await svc.logout();
        if (!mounted) return;
        setState(() => _diag = null);
        _setMessage('লগআউট হয়েছে — নিচ থেকে আবার লগইন করুন');
        break;
      case SyncFix.disableWifiOnly:
        await svc.setWifiOnly(false);
        if (!mounted) return;
        _setMessage('এখন থেকে মোবাইল ডেটাতেও ছবি যাবে');
        _diagnose();
        break;
      case SyncFix.enableAutoSync:
        await svc.setAutoSync(true);
        if (!mounted) return;
        _setMessage('নিজে-নিজে সিঙ্ক চালু হয়েছে');
        _diagnose();
        break;
      case SyncFix.retryFailed:
        // আগে `setUploadOldPhotos(true)` ব্যবহার হতো — তাতে "বাদ" করা
        // (skipped) ছবিও আবার কিউতে ঢুকে অপ্রয়োজনীয় আপলোড হতো। এখন শুধু
        // ব্যর্থ ডকের ব্যাকঅফ/সীমা ছাড়া হয়।
        final n = await svc.retryFailedDocs();
        if (!mounted) return;
        _setMessage(n > 0
            ? '$n টি ব্যর্থ ছবি আবার চেষ্টার তালিকায় যোগ হয়েছে'
            : 'আবার চেষ্টার মতো ব্যর্থ ছবি নেই');
        _diagnose();
        break;
      case SyncFix.none:
        break;
    }
  }

  Future<void> _runSync({required bool uploadStudents}) async {
    final svc = context.read<SyncService>();
    // S6: সিঙ্ক চলাকালীন প্রগ্রেস-ডায়ালগ + "বাতিল" বাটন। আপলোডের লুপগুলোতে
    // `task.checkpoint()` বসানো আছে, তাই বাতিল সত্যিই কাজ করে — যা আপলোড হয়ে গেছে
    // তা থেকে যায়, পরের সিঙ্কে বাকিটা যাবে।
    final task = TaskController(label: 'সিঙ্ক চলছে...');
    final result = await TaskRunner.run(
      context: context,
      task: task,
      title: 'সার্ভার সিঙ্ক',
      work: () => svc.syncNow(
        uploadStudents: uploadStudents,
        replaceStudents: uploadStudents && _replaceStudents,
        force: true, // ইউজার নিজে চাপ দিয়েছেন — শুধু-ওয়াইফাই নিয়ম শিথিল
        task: task,
      ),
    );
    if (result == null) {
      _setMessage('⏹ বাতিল হয়েছে — যা হয়ে গেছে তা সংরক্ষিত আছে', ok: true);
      return;
    }
    final r = svc.lastReport;
    _setMessage(
      r == null
          ? 'সিঙ্ক হয়েছে'
          : (svc.lastError.isNotEmpty ? svc.lastError : r.summary),
      ok: svc.lastError.isEmpty,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('ক্লাউড সিঙ্ক'),
        backgroundColor: Colors.teal,
      ),
      body: Consumer<SyncService>(
        builder: (context, sync, _) {
          final s = sync.settings;
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              if (_message.isNotEmpty) _messageCard(),
              if (!s.isLoggedIn) _loginCard(sync),
              _diagnoseCard(sync),
              if (s.isLoggedIn) ...[
                _statusCard(sync),
                _uploadCard(sync),
                _importCard(sync),
                const SizedBox(height: 12),
                _logsCard(sync),
              ],
              const SizedBox(height: 12),
              _updateCard(),
              const SizedBox(height: 12),
              _helpCard(),
            ],
          );
        },
      ),
    );
  }

  Widget _messageCard() => Card(
        color: _messageOk ? Colors.teal.shade50 : Colors.red.shade50,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Icon(_messageOk ? Icons.check_circle : Icons.error_outline,
                color: _messageOk ? Colors.teal : Colors.red),
            const SizedBox(width: 8),
            Expanded(
                child: Text(_message, style: const TextStyle(fontSize: 13))),
          ]),
        ),
      );

  /// ডায়াগনস্টিক কার্ড — এক ট্যাপে "সব ঠিক করুন", ফল ও সমাধান-বোতাম সহ।
  Widget _diagnoseCard(SyncService sync) {
    final r = _diag;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: _sectionTitle(
                    Icons.health_and_safety_outlined,
                    'সব ঠিক করুন',
                    r == null
                        ? Colors.blueGrey
                        : (r.allOk ? Colors.teal : Colors.orange),
                  ),
                ),
                if (r != null && !r.allOk)
                  IconButton(
                    tooltip: r.allOk ? 'সব ঠিক' : 'লুকান',
                    icon: Icon(
                      _diagnoseExpanded ? Icons.expand_less : Icons.expand_more,
                    ),
                    onPressed: () =>
                        setState(() => _diagnoseExpanded = !_diagnoseExpanded),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              r == null
                  ? 'সিঙ্ক না হওয়ার কারণ একসাথে দেখুন — কম্পিউটার, ওয়াইফাই, '
                      'লগইন ও ছবি — সব পরীক্ষা করে সমাধানও দেবে।'
                  : r.summary,
              style: const TextStyle(fontSize: 11, color: Colors.black54),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: _diagnosing || sync.isBusy ? null : _diagnose,
                icon: _diagnosing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.auto_fix_high),
                label: Text(_diagnosing ? 'পরীক্ষা চলছে…' : 'সব ঠিক করুন'),
              ),
            ),
            if (r != null && _diagnoseExpanded) ...[
              const SizedBox(height: 8),
              if (r.checks.isEmpty)
                const Row(
                  children: [
                    Icon(Icons.check_circle, color: Colors.teal, size: 16),
                    SizedBox(width: 6),
                    Text('৯টি পরীক্ষার সবকটি ঠিক আছে',
                        style: TextStyle(
                            fontSize: 12,
                            color: Colors.teal,
                            fontWeight: FontWeight.bold)),
                  ],
                )
              else
                for (final c in r.checks) _checkRow(c),
              if (r.passed.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text('ঠিক আছে: ${r.passed.map((e) => e.label).join(', ')}',
                    style: const TextStyle(fontSize: 10, color: Colors.grey)),
              ],
            ],
          ],
        ),
      ),
    );
  }

  /// একটি চেক-এর সারি — অবস্থা-আইকন, বিবরণ ও সমাধান-বোতাম।
  Widget _checkRow(DiagCheck c) {
    final (icon, color) = switch (c.status) {
      DiagStatus.ok => (Icons.check_circle, Colors.teal),
      DiagStatus.warn => (Icons.warning_amber, Colors.orange),
      DiagStatus.fail => (Icons.error, Colors.red),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(c.label,
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600)),
                Text(c.detail, style: TextStyle(fontSize: 11, color: color)),
              ],
            ),
          ),
          if (c.fix != null && c.fix != SyncFix.none)
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: () => _applyFix(c.fix!),
              child: Text(c.fixLabel, style: const TextStyle(fontSize: 11)),
            ),
        ],
      ),
    );
  }

  Widget _sectionTitle(IconData icon, String text, Color color) => Row(
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 8),
          Text(text,
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        ],
      );

  /// লগইন কার্ড — সার্ভারের ঠিকানা + শিক্ষকের ইমেইল/পাসওয়ার্ড।
  Widget _loginCard(SyncService sync) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle(Icons.cloud_outlined, 'সার্ভারে লগইন', Colors.teal),
              const SizedBox(height: 6),
              const Text(
                'স্কুলের কম্পিউটারে XAMPP চালু থাকতে হবে (Apache + MySQL)। '
                'লাইভ সার্ভার ব্যবহার করলে ঠিকানা দিন — যেমন '
                'https://jamiatussunnah.charkamlapurmadrasa.com',
                style: TextStyle(fontSize: 11, color: Colors.black54),
              ),
              const SizedBox(height: 10),
              // আগের কাজ-করা ঠিকানা — সার্ভারের IP বদলে গেলে এখানে চাপ দিলেই হবে
              if (sync.settings.otherServers.isNotEmpty) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final u in sync.settings.otherServers)
                      ActionChip(
                        avatar: const Icon(Icons.history, size: 14),
                        label: Text(
                          u.replaceFirst(RegExp(r'^https?://'), ''),
                          style: const TextStyle(fontSize: 10),
                        ),
                        onPressed: () => setState(() => _urlCtrl.text = u),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
              ],
              TextField(
                controller: _urlCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'সার্ভারের ঠিকানা',
                  hintText: 'https://jamiatussunnah.charkamlapurmadrasa.com',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              if (_showRegister) ...[
                TextField(
                  controller: _nameCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                      labelText: 'পূর্ণ নাম',
                      border: OutlineInputBorder(),
                      isDense: true),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _usernameCtrl,
                  autocorrect: false,
                  decoration: const InputDecoration(
                      labelText: 'ইউজারনেম',
                      hintText: 'ইংরেজি অক্ষর/সংখ্যা',
                      border: OutlineInputBorder(),
                      isDense: true),
                ),
                const SizedBox(height: 8),
              ],
              TextField(
                controller: _emailCtrl,
                keyboardType: _showRegister
                    ? TextInputType.emailAddress
                    : TextInputType.text,
                decoration: InputDecoration(
                  labelText: _showRegister ? 'ইমেইল' : 'ইমেইল বা ইউজারনেম',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _passCtrl,
                obscureText: _obscure,
                onSubmitted: (_) => (_loggingIn || _registering)
                    ? null
                    : (_showRegister ? _register() : _login()),
                decoration: InputDecoration(
                  labelText: 'পাসওয়ার্ড',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: IconButton(
                    icon: Icon(
                        _obscure ? Icons.visibility : Icons.visibility_off),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _testing ? null : _test,
                      icon: _testing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.network_check),
                      label: const Text('সংযোগ পরীক্ষা'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: (_loggingIn || _registering)
                          ? null
                          : (_showRegister ? _register : _login),
                      icon: (_loggingIn || _registering)
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.login),
                      label: Text(_showRegister ? 'আবেদন পাঠান' : 'লগইন'),
                    ),
                  ),
                ],
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: (_loggingIn || _registering)
                      ? null
                      : () => setState(() {
                            _showRegister = !_showRegister;
                            _message = '';
                          }),
                  child: Text(_showRegister
                      ? 'আগে থেকে অ্যাকাউন্ট আছে? লগইন'
                      : 'নতুন শিক্ষক? অ্যাকাউন্টের আবেদন করুন'),
                ),
              ),
              if (!_showRegister)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: (_loggingIn || _registering)
                        ? null
                        : () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => const AccountScreen()),
                            ),
                    icon: const Icon(Icons.help_outline, size: 16),
                    label: const Text('পাসওয়ার্ড ভুলে গেছেন?'),
                  ),
                ),
            ],
          ),
        ),
      );

  /// ব্যর্থ/বাদ-ডকের কারণ-তালিকা — দাখিলা · টাইপ · কারণ · চেষ্টা · পরের সময়।
  ///
  /// কেন দরকার: ব্যাজে শুধু "ব্যর্থ ৪" দেখালে ব্যবহারকারী বুঝতেন না কী করতে
  /// হবে (ফাইল নেই? সার্ভারে ছাত্র নেই? সার্ভার ফাইল নিচ্ছে না?)। এখানে
  /// প্রতিটির নির্দিষ্ট কারণ + "সব আবার চেষ্টা"।
  Future<void> _openProblemSheet(SyncService sync) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        maxChildSize: 0.92,
        builder: (ctx, scroll) => FutureBuilder<List<Map<String, Object?>>>(
          future: sync.problemDocs(),
          builder: (ctx, snap) {
            final rows = snap.data ?? const <Map<String, Object?>>[];
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text('ব্যর্থ ডকের কারণ',
                            style: TextStyle(
                                fontSize: 15, fontWeight: FontWeight.bold)),
                      ),
                      TextButton.icon(
                        onPressed: () async {
                          final n = await sync.retryFailedDocs();
                          if (!sheetCtx.mounted) return;
                          Navigator.pop(sheetCtx);
                          _setMessage(n > 0
                              ? '$n টি ডক আবার চেষ্টার তালিকায় যোগ হয়েছে — এখন সিঙ্ক করুন'
                              : 'আবার চেষ্টার মতো ব্যর্থ ডক নেই');
                        },
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('সব আবার চেষ্টা'),
                      ),
                    ],
                  ),
                ),
                if (snap.connectionState == ConnectionState.waiting)
                  const Expanded(
                      child: Center(child: CircularProgressIndicator()))
                else if (rows.isEmpty)
                  const Expanded(
                      child: Center(child: Text('ব্যর্থ কোনো ডক নেই')))
                else
                  Expanded(
                    child: ListView.separated(
                      controller: scroll,
                      itemCount: rows.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (ctx, i) => _problemTile(rows[i]),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _problemTile(Map<String, Object?> r) {
    final dakhila = '${r['dakhila'] ?? ''}';
    final label = _docTypeLabel('${r['doc_type'] ?? ''}');
    final code = '${r['code'] ?? ''}';
    final reason = '${r['reason'] ?? ''}';
    final attempts = (r['attempts'] as num?)?.toInt() ?? 0;
    final next = r['next_retry_at'] as String?;
    final rejected = '${r['sync_state'] ?? ''}' == 'rejected';
    const maxAttempts = 8;
    final String hint;
    if (rejected) {
      hint = 'স্থায়ীভাবে বাদ — সার্ভার এই ফাইল গ্রহণ করে না';
    } else if (code == 'NO_STUDENT') {
      hint = 'সার্ভারে ছাত্র নেই — তালিকা সিঙ্ক হলে নিজেই আবার চেষ্টা হবে';
    } else if (next != null && next.isNotEmpty) {
      hint = 'পরের চেষ্টা: ${_displayTime(next)}';
    } else if (attempts >= maxAttempts) {
      hint = 'স্বয়ংক্রিয় চেষ্টা থেমেছে — “সব আবার চেষ্টা” চাপুন';
    } else {
      hint = 'পরের সিঙ্কে আবার চেষ্টা হবে';
    }
    return ListTile(
      dense: true,
      leading: Icon(
        rejected ? Icons.block : Icons.schedule,
        color: rejected ? Colors.red.shade400 : Colors.orange.shade700,
        size: 20,
      ),
      title: Text('দাখিলা $dakhila · $label',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (reason.isNotEmpty)
            Text(code == 'FILE_MISSING' ? 'ফাইল নেই — $reason' : reason,
                style: const TextStyle(fontSize: 12)),
          Text('$hint${attempts > 0 ? ' · চেষ্টা $attempts/$maxAttempts' : ''}',
              style: const TextStyle(fontSize: 11, color: Colors.black54)),
        ],
      ),
    );
  }

  static String _docTypeLabel(String name) {
    for (final t in DocType.values) {
      if (t.name == name) return t.label;
    }
    return name;
  }

  /// অবস্থা কার্ড — কে লগইন, কত বাকি, শেষ সিঙ্ক কবে, ম্যানুয়াল বোতাম।
  Widget _statusCard(SyncService sync) {
    final s = sync.settings;
    final pending = sync.pendingDocs;
    final busy = sync.isBusy;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionTitle(Icons.cloud_done, 'সিঙ্ক অবস্থা', Colors.teal),
            const SizedBox(height: 8),
            Text(
              '${s.teacherName.isEmpty ? s.email : s.teacherName} '
              '(${s.isAdmin ? "প্রধান" : "শিক্ষক"})',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
            ),
            Text(s.serverUrl,
                style: const TextStyle(fontSize: 11, color: Colors.black54)),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color:
                    pending > 0 ? Colors.orange.shade50 : Colors.teal.shade50,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                pending > 0
                    ? '$pending টি ছবি Sync বাকি'
                    : (sync.counts['total'] == 0
                        ? 'এখনো কোনো ছবি তোলা হয়নি'
                        : 'সব ছবি Sync হয়ে আছে ✓'),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: pending > 0 ? Colors.orange.shade900 : Colors.teal,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'মোট ${sync.counts['total'] ?? 0} • ফোনের হিসাবে পাঠানো '
              '${sync.counts['synced'] ?? 0} • বাকি $pending • ব্যর্থ '
              '${sync.counts['failed'] ?? 0} • বাদ '
              '${sync.counts['skipped'] ?? 0}',
              style: const TextStyle(fontSize: 11, color: Colors.black54),
            ),
            if ((sync.counts['failed'] ?? 0) > 0) ...[
              const SizedBox(height: 2),
              // ব্যর্থ সংখ্যা আগে "নিঃশব্দ" ছিল — কারণ না জানায় ব্যবহারকারী
              // কিছু করতে পারতেন না। এখন ট্যাপে দাখিলা-ভিত্তিক কারণের তালিকা।
              InkWell(
                onTap: () => _openProblemSheet(sync),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(Icons.error_outline,
                          size: 14, color: Colors.red.shade400),
                      const SizedBox(width: 4),
                      Text(
                        '${sync.counts['failed']} টি ব্যর্থ — কারণ দেখুন',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.red.shade700),
                      ),
                      Icon(Icons.chevron_right,
                          size: 16, color: Colors.red.shade400),
                    ],
                  ),
                ),
              ),
            ],
            if (busy) ...[
              const SizedBox(height: 8),
              // ধাপ-প্রগতি — আগে শুধু অনিশ্চিত বার ছিল, এখন কতটা হয়েছে বোঝা যায়
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: sync.progress.isIdle ? null : sync.progress.fraction,
                  minHeight: 5,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      sync.status.isEmpty ? 'কাজ চলছে…' : sync.status,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  if (!sync.progress.isIdle)
                    Text(
                      sync.progress.counter,
                      style: const TextStyle(
                          fontSize: 11, fontWeight: FontWeight.bold),
                    ),
                ],
              ),
              if (sync.progress.step > 0 && sync.progress.totalSteps > 1)
                Text(
                  'ধাপ ${sync.progress.step}/${sync.progress.totalSteps}'
                  '${sync.progress.label.isEmpty ? '' : ' — ${sync.progress.label}'}',
                  style: const TextStyle(fontSize: 10, color: Colors.black45),
                ),
            ],
            if (sync.lastError.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(sync.lastError,
                  style: TextStyle(fontSize: 12, color: Colors.red.shade700)),
            ],
            if (s.lastSyncAt != null) ...[
              const SizedBox(height: 4),
              Text('শেষ সিঙ্ক: ${_displayTime(s.lastSyncAt!)}',
                  style: const TextStyle(fontSize: 11, color: Colors.black54)),
            ],
            if (s.lastOkAt != null) ...[
              const SizedBox(height: 2),
              Text('সার্ভারের শেষ সাড়া: ${_displayTime(s.lastOkAt!)}',
                  style: const TextStyle(fontSize: 11, color: Colors.black45)),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed:
                        busy ? null : () => _runSync(uploadStudents: false),
                    icon: const Icon(Icons.sync),
                    label: const Text('এখন সিঙ্ক করুন'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : _logout,
                    icon: const Icon(Icons.logout),
                    label: const Text('লগআউট'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: busy
                    ? null
                    : () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const AccountScreen()),
                        ),
                icon: const Icon(Icons.manage_accounts),
                label: Text(s.mustChangePassword
                    ? 'পাসওয়ার্ড বদলান (বাকি আছে)'
                    : 'আমার অ্যাকাউন্ট ও পাসওয়ার্ড'),
              ),
            ),
            if (s.mustChangePassword)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '⚠️ অস্থায়ী পাসওয়ার্ডে চলছে — নিজের পাসওয়ার্ড বদলে নিন',
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Colors.orange.shade800),
                ),
              ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: s.autoSync,
              onChanged: sync.setAutoSync,
              title:
                  const Text('নিজে নিজে সিঙ্ক', style: TextStyle(fontSize: 13)),
              subtitle: const Text('অ্যাপ খুললেই সুযোগ পেলে মিলিয়ে নেবে',
                  style: TextStyle(fontSize: 11)),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: s.wifiOnly,
              onChanged: sync.setWifiOnly,
              title: const Text('শুধু ওয়াইফাইতে ছবি পাঠাও',
                  style: TextStyle(fontSize: 13)),
              subtitle: const Text('মোবাইল ডেটা খরচ বাঁচাতে (সুপারিশ)',
                  style: TextStyle(fontSize: 11)),
            ),
          ],
        ),
      ),
    );
  }

  /// "2026-09-19T10:20:31" → "19/09/2026 10:20"
  static String _displayTime(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    String p(int v) => v.toString().padLeft(2, '0');
    return '${p(d.day)}/${p(d.month)}/${d.year} ${p(d.hour)}:${p(d.minute)}';
  }

  Future<void> _logout() async {
    // `context` await-এর পরে ব্যবহার করা যাবে না — আগেই দুটো রিড নেওয়া
    final sync = context.read<SyncService>();
    final chat = context.read<ChatProvider>();
    await sync.logout();
    // শেয়ার-করা স্কুল-ট্যাবলেটের জন্য: লগআউটে ডাউনলোড-করা চ্যাট ফাইলের
    // লোকাল কপিও মোছে। বার্তার লেখা (SQLite) থাকে, তাই অফলাইন পড়া চলবে;
    // পরে ঢুকে বাবল ট্যাপ করলে ফাইল আবার নেমে আসে।
    final removed = await chat.clearDownloadedFiles();
    if (!mounted) return;
    _setMessage(removed > 0
        ? 'লগআউট হয়েছে — অফলাইন কাজ চলবে, ডাউনলোড-করা $removedটি চ্যাট ফাইলও মোছে গেছে'
        : 'লগআউট হয়েছে — অ্যাপ আগের মতোই অফলাইনে চলবে');
  }

  /// তালিকা/পুরনো ছবি সংক্রান্ত কার্ড (admin-এর জন্য তালিকা পাঠানো)।
  Widget _uploadCard(SyncService sync) {
    final busy = sync.isBusy;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionTitle(Icons.cloud_upload, 'আপলোডের নিয়ম', Colors.indigo),
            const SizedBox(height: 6),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _uploadOld,
              onChanged: busy ? null : (v) => setState(() => _uploadOld = v),
              title: const Text('পুরনো সব ছবিও সার্ভারে যাবে',
                  style: TextStyle(fontSize: 13)),
              subtitle: const Text('বন্ধ রাখলে শুধু নতুন তোলা ছবি যাবে',
                  style: TextStyle(fontSize: 11)),
            ),
            OutlinedButton.icon(
              onPressed: busy
                  ? null
                  : () async {
                      await sync.setUploadOldPhotos(_uploadOld);
                      _setMessage(sync.status);
                    },
              icon: const Icon(Icons.tune),
              label: const Text('এই নিয়ম প্রয়োগ করুন'),
            ),
            if (sync.settings.isAdmin) ...[
              const Divider(),
              _sectionTitle(
                  Icons.groups, 'ছাত্র-তালিকা (প্রধানের জন্য)', Colors.brown),
              const SizedBox(height: 6),
              const Text(
                'ফোনে ইমপোর্ট করা তালিকা সার্ভারে তুলে দিলে সব শিক্ষকের ফোনে '
                'চলে যাবে — phpMyAdmin/CSV-র দরকার নেই। নতুন/খালি সার্ভারে '
                'একবার চাপলেই পুরনো ছবিগুলোও এই সার্ভারে যাওয়ার তালিকায় পড়ে।',
                style: TextStyle(fontSize: 11, color: Colors.black54),
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _replaceStudents,
                onChanged:
                    busy ? null : (v) => setState(() => _replaceStudents = v),
                title: const Text(
                    'সার্ভারের তালিকা এই ফোনের তালিকায় বদলে যাবে',
                    style: TextStyle(fontSize: 13)),
                subtitle: const Text(
                    'বন্ধ রাখলে সার্ভারের তালিকা নামবে ও মিলে যাবে (নিরাপদ)',
                    style: TextStyle(fontSize: 11)),
              ),
              FilledButton.tonalIcon(
                onPressed: busy ? null : () => _runSync(uploadStudents: true),
                icon: const Icon(Icons.upload_file),
                label: const Text('তালিকা সার্ভারে পাঠান + সিঙ্ক'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// সার্ভার থেকে সব ছবি আনুন (সব ছাত্র)। সিঙ্ক-পর্বে শুধু ক্লাউড-রেজিস্ট্রি
  /// আসে — ফাইল আনা আলাদা ধাপ, তাই এটি ম্যানুয়াল বোতাম (সিংকের মতোই স্পষ্ট
  /// ইউজার-চাপ, তাই `force: true` — "শুধু ওয়াইফাই" নিয়ম এখানে শিথিল)।
  Future<void> _importAll(SyncService svc) async {
    // S6: ভুলে চাপলে থামানোর সুযোগ — প্রতি ছবির আগে বাতিল-চেক হয়।
    final task = TaskController(label: 'সার্ভার থেকে ছবি আনা হচ্ছে...');
    final report = await TaskRunner.run(
      context: context,
      task: task,
      title: 'সার্ভার থেকে সব ছবি আনুন',
      work: () => svc.importCloudDocs(force: true, task: task),
    );
    if (report == null) {
      // বাতিল — যা নামানো হয়েছে তা ফোনে বসে গেছে, প্রোভাইডার-ক্যাশ হালনাগাদ
      if (mounted) {
        await context.read<StudentProvider>().load();
        if (mounted) _setMessage('⏹ বাতিল — নামানো ছবি ফোনে সংরক্ষিত আছে');
      }
      return;
    }
    // নামানো ছবি এখন ফোনের ডকুমেন্ট-লিস্টে — প্রোভাইডারের ক্যাশ না
    // হালনাগাদ করলে গ্যালারি/ড্যাশবোর্ড পুরনো তালিকা দেখাতে থাকে
    if (report.imported > 0 && mounted) {
      await context.read<StudentProvider>().load();
    }
    if (!mounted) return;
    _setMessage(report.summary, ok: report.failed == 0 && report.error == null);
  }

  /// "সার্ভার থেকে ছবি আনুন" — ক্লাউডে আছে কিন্তু এই ফোনে নেই এমন ছবি।
  Widget _importCard(SyncService sync) {
    final busy = sync.isBusy;
    final total = sync.cloudDocTotal;
    final parts = <String>[
      for (final e in sync.cloudStats.entries)
        if (e.value > 0) '${e.key} ${e.value}',
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionTitle(
                Icons.cloud_download, 'সার্ভার থেকে ছবি আনুন', Colors.teal),
            const SizedBox(height: 6),
            Text(
              total == 0
                  ? 'সার্ভারের সব ছবি এই ফোনে আছে — আনার কিছু নেই।'
                  : 'সার্ভারে $total টি ছবি আছে যা এই ফোনে নেই'
                      '${parts.isEmpty ? '' : ' (${parts.join(' • ')})'}.\n'
                      'আনলে ছাত্রের নিজের ফোল্ডারে বসবে — এরপর সাধারণভাবে '
                      'দেখা/প্রিন্ট/জিপ করা যাবে।',
              style: const TextStyle(fontSize: 11, color: Colors.black54),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: busy || total == 0 ? null : () => _importAll(sync),
              icon: const Icon(Icons.download),
              label:
                  Text(total == 0 ? 'আনার কিছু নেই' : 'সব ছবি আনুন ($total)'),
            ),
          ],
        ),
      ),
    );
  }

  /// শেষ কয়েকটি সিঙ্ক-সেশনের হিসাব (বিস্তারিত স্ক্রিনে যাওয়া যায়)।
  Widget _logsCard(SyncService sync) {
    final logs = sync.recentLogs;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: _sectionTitle(
                      Icons.history, 'সি্ক-ইতিহাস', Colors.blueGrey),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 30),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const SyncHistoryScreen()),
                  ),
                  child: const Text('সব দেখুন', style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
            if (logs.isEmpty)
              const Text('এখনো কোনো সিঙ্ক হয়নি',
                  style: TextStyle(fontSize: 11, color: Colors.black45))
            else
              for (final l in logs)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text(
                    '${_displayTime('${l['started_at'] ?? ''}')} — '
                    'আপলোড ${l['uploaded'] ?? 0}, নামানো ${l['downloaded'] ?? 0}'
                    '${((l['failed'] as num?)?.toInt() ?? 0) > 0 ? ", ব্যর্থ ${l['failed']}" : ''}',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  /// অ্যাপ-আপডেট কার্ড — লগইন ছাড়াই (শুধু সার্ভার-ঠিকানা থাকলেই চলে)।
  Widget _updateCard() => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle(Icons.system_update, 'অ্যাপ আপডেট', Colors.indigo),
              const SizedBox(height: 6),
              const Text(
                'সার্ভারে নতুন ভার্সন থাকলে সেখান থেকেই নামিয়ে ইনস্টল করা '
                'যাবে — ইন্টারনেট নয়, একই ওয়াইফাই থাকলেই হবে।',
                style: TextStyle(fontSize: 11, color: Colors.black54),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: () => runAppUpdateFlow(context),
                  icon: const Icon(Icons.cloud_download_outlined),
                  label: const Text('আপডেট যাচাই করুন'),
                ),
              ),
            ],
          ),
        ),
      );

  /// সাধারণ ব্যাখ্যা — ইউজার যেন কখনো বিভ্রান্ত না হন।
  Widget _helpCard() => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle(
                  Icons.help_outline, 'কীভাবে কাজ করে', Colors.blueGrey),
              const SizedBox(height: 6),
              const Text(
                '১. ইন্টারনেট না থাকলেও অ্যাপ পুরোপুরি চলে — ছবি ফোনে জমা হয়।\n'
                '২. অফিসের কম্পিউটার/সার্ভারে পৌঁছাতে পারলেই ছবি নিজে নিজে '
                'আপলোড হয়ে যায় (ওয়াইফাই পেলে)।\n'
                '৩. সার্ভারে ছাত্রের নাম/ক্লাস ঠিক করা হলে সব ফোনে তা চলে যায় '
                '— নতুন করে JSON/Excel ইমপোর্টের দরকার নেই।\n'
                '৪. কোন ছবি কার তোলা — সব সার্ভারে আলাদা করে জমা থাকে; '
                'একই দাখিলায় দুইজন একসাথে কাজ করলেও সমস্যা হয় না।',
                style: TextStyle(fontSize: 12, color: Colors.black87),
              ),
            ],
          ),
        ),
      );
}
