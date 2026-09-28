import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../db/database_helper.dart';
import '../models/document.dart';
import '../models/student.dart';
import '../providers/student_provider.dart';
import '../services/sync_service.dart';
import '../utils/contact_helper.dart';
import 'batch_scan_screen.dart';
import 'camera_screen.dart';
import 'document_dashboard_screen.dart';
import 'export_screen.dart';
import 'gallery_screen.dart';
import 'onboarding_screen.dart';
import 'settings_screen.dart';
import 'student_edit_screen.dart';
import 'student_report_screen.dart';
import 'sync_screen.dart';
import '../widgets/whatsapp_notice_dialog.dart';


enum _AppBarAction { autoFillNames, batchScan, gallery, export, settings }

class ListScreen extends StatefulWidget {
  const ListScreen({super.key});
  @override
  State<ListScreen> createState() => _ListScreenState();
}

class _ListScreenState extends State<ListScreen> {
  final _searchCtrl = TextEditingController();

  /// v19: ফ্রেশ ইনস্টলে ওনবোর্ডিং বাকি — তখন এই স্ক্রিনের বদলে
  /// ওনবোর্ডিং দেখানো হয় (ফাইল ইমপোর্ট/ডেমো তথ্য)।
  bool _checkingOnboarding = true;
  bool _needsOnboarding = false;

  @override
  void initState() {
    super.initState();
    // async gap-এর আগেই provider capture — use_build_context_synchronously এড়াতে
    final provider = context.read<StudentProvider>();
    final sync = context.read<SyncService>();
    Future.microtask(provider.load);
    // S2: অ্যাপ খুললেই সুযোগ পেলে নিজে নিজে সিঙ্ক (লগইন না থাকলে নিষ্ক্রিয়)
    Future.microtask(() => sync.maybeAutoSync());
    _checkOnboarding();
  }

  Future<void> _checkOnboarding() async {
    var need = false;
    try {
      need = !(await DatabaseHelper.instance.isOnboarded());
    } catch (_) {
      need = false; // DB না থাকলে সাধারণ তালিকাই দেখাও
    }
    if (!mounted) return;
    setState(() {
      _needsOnboarding = need;
      _checkingOnboarding = false;
    });
    if (!need) return;
    // ব্যবহারকারী ইমপোর্ট/ডেমো না করা পর্যন্ত এই স্ক্রিনেই থাকবে
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => const OnboardingScreen(),
      ),
    );
    if (mounted) await context.read<StudentProvider>().load();
  }

  @override
  Widget build(BuildContext context) {
    if (_checkingOnboarding) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (_needsOnboarding) {
      return const OnboardingScreen();
    }
    return Scaffold(
      appBar: AppBar(
        title: Consumer<StudentProvider>(
          builder: (_, p, __) {
            final logo = p.institutionLogoPath;
            final hasLogo = logo != null && File(logo).existsSync();
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasLogo) ...[
                  Image.file(File(logo),
                      width: 30, height: 30, fit: BoxFit.contain),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    p.institutionName.isEmpty
                        ? 'Dakhila Camera'
                        : p.institutionName,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            );
          },
        ),
        backgroundColor: Colors.teal,
        actions: [
          Consumer<StudentProvider>(
              builder: (_, p, __) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Passport'),
                      Switch(
                          value: p.isPassportMode,
                          onChanged: (v) => p.togglePassport(v)),
                    ],
                  )),
          Consumer<SyncService>(builder: (_, sync, __) {
            final pending = sync.pendingDocs;
            // সিঙ্ক চলাকালীন ব্যাজে বাস্তব ধাপ-প্রগতি (`৩/২৫`) দেখানো হয়;
            // শেষে কতটি বাকি তা-ই দেখায়।
            final running = sync.isBusy && !sync.progress.isIdle;
            final label = running ? sync.progress.counter : '$pending';
            return IconButton(
              tooltip: !sync.isConfigured
                  ? 'সার্ভার সিঙ্ক (লগইন)'
                  : (running
                      ? 'সিঙ্ক চলছে: ${sync.progress.label}'
                          '${sync.progress.counter.isEmpty ? '' : ' (${sync.progress.counter})'}'
                      : (pending > 0
                          ? '$pending টি ছবি সিঙ্ক বাকি'
                          : 'সিঙ্ক চালু')),
              icon: Badge(
                isLabelVisible: pending > 0 || running,
                label: Text(label),
                backgroundColor: running
                    ? Colors.blue.shade700
                    : Colors.orange.shade700,
                child: running
                    // determinate রিং — কতটা হয়েছে বোঝা যায়
                    ? SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          value: sync.progress.fraction,
                          strokeWidth: 2.4,
                        ),
                      )
                    : Icon(
                        sync.isBusy
                            ? Icons.sync
                            : (!sync.isConfigured
                                ? Icons.cloud_off
                                : (pending > 0
                                    ? Icons.cloud_upload
                                    : Icons.cloud_done)),
                        color: sync.isBusy ? Colors.amber : null,
                      ),
              ),
              onPressed: () {
                Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const SyncScreen()));
              },
            );
          }),
          // বাকি সব এখানে — AppBar actions-এ জায়গা শেষ হলে ডান প্রান্ত থেকে
          // clip হয়ে যায় (সেটিংস বাটন অদৃশ্য হয়ে পড়েছিল), তাই overflow মেনু।
          PopupMenuButton<_AppBarAction>(
            tooltip: 'আরও',
            icon: const Icon(Icons.more_vert),
            onSelected: _onAppBarAction,
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: _AppBarAction.autoFillNames,
                child: Text('নাম অটো-ফিল (ইংরেজি/আরবী — নির্বাচিত স্কোপে)'),
              ),
              PopupMenuItem(
                value: _AppBarAction.batchScan,
                child: Text('ব্যাচ ডকুমেন্ট স্ক্যান'),
              ),
              PopupMenuItem(
                value: _AppBarAction.gallery,
                child: Text('তোলা ছবি'),
              ),
              PopupMenuItem(
                value: _AppBarAction.export,
                child: Text('এক্সপোর্ট'),
              ),
              PopupMenuItem(
                value: _AppBarAction.settings,
                child: Text('সেটিংস'),
              ),
            ],
          ),
        ],
      ),
      body: Consumer<StudentProvider>(builder: (context, provider, _) {
        if (provider.isLoading) {
          return const Center(child: CircularProgressIndicator());
        }
        return Column(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              color: Colors.teal.shade50,
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _stat('মোট', provider.total.toString()),
                      _stat('তোলা', provider.captured.toString(),
                          color: Colors.green),
                      _stat('বাকি', provider.remaining.toString(),
                          color: Colors.red),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (provider.selectedForik.isEmpty &&
                      provider.forikStats.isNotEmpty)
                    SizedBox(
                      height: 44,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        itemCount: provider.forikStats.length,
                        itemBuilder: (context, i) {
                          final st = provider.forikStats[i];
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ActionChip(
                              label: Text(
                                  'ফরিক ${st.forik}: ${st.captured}/${st.total}'),
                              backgroundColor: st.isComplete
                                  ? Colors.green.shade100
                                  : (st.captured > 0
                                      ? Colors.orange.shade100
                                      : null),
                              onPressed: () => provider.setForik(st.forik),
                            ),
                          );
                        },
                      ),
                    ),
                  TextField(
                    controller: _searchCtrl,
                    decoration: const InputDecoration(
                        hintText: 'দাখিলা বা নাম দিয়ে সার্চ...',
                        prefixIcon: Icon(Icons.search),
                        border: OutlineInputBorder(),
                        isDense: true),
                    onChanged: (v) => provider.search(v),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                          child: DropdownButtonFormField<String>(
                        initialValue: provider.selectedClass.isEmpty
                            ? null
                            : provider.selectedClass,
                        hint: const Text('ক্লাস'),
                        items: provider.classes
                            .map((c) =>
                                DropdownMenuItem(value: c, child: Text(c)))
                            .toList(),
                        onChanged: (v) => provider.setClass(v ?? ''),
                        decoration: const InputDecoration(
                            border: OutlineInputBorder(), isDense: true),
                      )),
                      const SizedBox(width: 8),
                      Expanded(
                          child: DropdownButtonFormField<String>(
                        initialValue: provider.selectedForik.isEmpty
                            ? null
                            : provider.selectedForik,
                        hint: const Text('ফরিক'),
                        items: provider.foriks
                            .map((f) => DropdownMenuItem(
                                value: f, child: Text('ফরিক $f')))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) provider.setForik(v);
                        },
                        decoration: const InputDecoration(
                            border: OutlineInputBorder(), isDense: true),
                      )),
                      const SizedBox(width: 8),
                      ElevatedButton(
                          onPressed: () => provider.resetFilters(),
                          child: const Text('All')),
                    ],
                  ),
                  Row(children: [
                    const Text('Serial'),
                    Switch(
                        value: provider.isSerialMode,
                        onChanged: (v) => provider.toggleSerial(v))
                  ])
                ],
              ),
            ),
            Expanded(
              child: ListView.separated(
                itemCount: provider.students.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, idx) {
                  final s = provider.students[idx];
                  // সিঙ্ক IO নেই (৪২৩৮+ রো-তে jank রোধ): imagePath না থাকলে
                  // PHOTO ডকুমেন্টের পাথ — ফাইল-মিসিং হলে FileImage-এর
                  // onBackgroundImageError ধূসর বৃত্ত দেখায় (সেটাই placeholder)।
                  final photoPath = s.imagePath ??
                      provider.docOf(s.dakhila, DocType.PHOTO)?.filePath;
                  final captured = photoPath != null;
                  final withDocs = provider.withDocs(s);
                  // ফেজ B: দ্রুত-অ্যাকশন — ডানে টানলে রিপোর্ট, বামে এডিট
                  return Dismissible(
                    key: ValueKey('stu-${s.dakhila}'),
                    direction: DismissDirection.horizontal,
                    background: _swipeBg(
                        alignment: Alignment.centerLeft,
                        color: Colors.teal,
                        icon: Icons.assignment,
                        label: 'রিপোর্ট'),
                    secondaryBackground: _swipeBg(
                        alignment: Alignment.centerRight,
                        color: Colors.indigo,
                        icon: Icons.edit,
                        label: 'এডিট'),
                    resizeDuration: null,
                    confirmDismiss: (direction) async {
                      if (direction == DismissDirection.startToEnd) {
                        await Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) =>
                                    StudentReportScreen(student: s)));
                      } else {
                        await Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) =>
                                    StudentEditScreen(student: s)));
                      }
                      return false; // টানলেই অ্যাকশন — তালিকা থেকে বাদ যায় না
                    },
                    child: ListTile(
                    leading: captured
                        ? CircleAvatar(
                            // পারফরম্যান্স ফিক্স: থাম্বনেইলে পুরো রেজোলিউশন
                            // ডিকোড নয় — 128px-এ (বড় লিস্টে মেমোরি ও jank কমায়)
                            backgroundImage: ResizeImage(
                              FileImage(File(photoPath)),
                              width: 128,
                            ),
                            onBackgroundImageError: (_, __) {},
                            backgroundColor: Colors.grey,
                          )
                        : const CircleAvatar(
                            backgroundColor: Colors.grey,
                            child: Icon(Icons.person, color: Colors.white),
                          ),
                    title: Text('${s.dakhila} - ${s.stuName} | ${s.fatherName}',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${s.className} | ফরিক ${s.forikNo}'),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            for (final t in DocType.values)
                              Container(
                                width: 10,
                                height: 10,
                                margin: const EdgeInsets.only(right: 4),
                                decoration: BoxDecoration(
                                  color: withDocs.hasDoc(t)
                                      ? Colors.green
                                      : Colors.grey.shade400,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            const SizedBox(width: 2),
                            Text(
                              '${withDocs.completedCount}/3 ডক',
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.black54),
                            ),
                            const Spacer(),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints:
                                  const BoxConstraints(minWidth: 28),
                              tooltip: 'রিপোর্ট ফরম',
                              icon: const Icon(Icons.assignment,
                                  size: 18, color: Colors.teal),
                              onPressed: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          StudentReportScreen(student: s))),
                            ),
                          ],
                        ),
                        if (s.guardianMobile.trim().isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Row(children: [
                            const Icon(Icons.phone,
                                size: 12, color: Colors.black45),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text('মোবাইল: ${s.guardianMobile.trim()}',
                                  style: const TextStyle(
                                      fontSize: 11, color: Colors.black54)),
                            ),
                            _contactIcon(
                                context,
                                Icons.call,
                                'সাধারণ কল',
                                () => ContactHelper.openDialer(
                                    s.guardianMobile.trim())),
                            _contactIcon(
                                context,
                                Icons.chat,
                                'হোয়াটসঅ্যাপ নোটিশ / চ্যাট',
                                () {
                                  WhatsAppNoticeDialog.show(context, s);
                                  return Future.value(true);
                                }),
                          ]),
                        ],
                      ],
                    ),
                    onTap: () {
                      Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) =>
                                  DocumentDashboardScreen(student: s)));
                    },
                    onLongPress: () => _studentMenu(context, provider, s),
                    trailing: IconButton(
                      icon: const Icon(Icons.camera_alt, color: Colors.teal),
                      onPressed: () {
                        Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => CameraScreen(student: s)));
                      },
                    ),
                  ),
                );
              },
              ),
            )
          ],
        );
      }),
    );
  }

  void _onAppBarAction(_AppBarAction action) {
    switch (action) {
      case _AppBarAction.autoFillNames:
        _batchAutoFillNames(context);
        break;
      case _AppBarAction.batchScan:
        _pickBatchType();
        break;
      case _AppBarAction.gallery:
        Navigator.push(context,
            MaterialPageRoute(builder: (_) => const GalleryScreen()));
        break;
      case _AppBarAction.export:
        Navigator.push(context,
            MaterialPageRoute(builder: (_) => const ExportScreen()));
        break;
      case _AppBarAction.settings:
        Navigator.push(context,
            MaterialPageRoute(builder: (_) => const SettingsScreen()));
        break;
    }
  }

  /// ব্যাচ স্ক্যান — ধরন (BIRTH/FORM) বাছাই করে ব্যাচ-স্ক্রিনে যায়।
  Future<void> _pickBatchType() async {
    final type = await showDialog<DocType>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('ব্যাচ ডকুমেন্ট স্ক্যান'),
        content: const Text(
            'কোন ধরনের ডকুমেন্ট স্ক্যান করবেন?\n'
            'লিস্টে শুধু যাদের এই ডকুমেন্ট এখনো নেই তারাই দেখাবে।'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('বাতিল'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, DocType.BIRTH),
            child: const Text('জন্মসনদ'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, DocType.FORM),
            child: const Text('নিবন্ধন ফরম'),
          ),
        ],
      ),
    );
    if (type == null || !mounted) return;
    Navigator.push(
        context, MaterialPageRoute(builder: (_) => BatchScanScreen(type: type)));
  }

  Widget _stat(String label, String value, {Color? color}) {
    return Column(children: [
      Text(value,
          style: TextStyle(
              fontSize: 22, fontWeight: FontWeight.bold, color: color)),
      Text(label)
    ]);
  }

  /// ছোট অ্যাকশন আইকন (কল/হোয়াটসঅ্যাপ) — ব্যর্থ হলে snackbar।
  Widget _contactIcon(
      BuildContext context, IconData icon, String tooltip,
      Future<bool> Function() open) {
    return IconButton(
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28),
      tooltip: tooltip,
      icon: Icon(icon, size: 18, color: Colors.teal),
      onPressed: () async {
        final ok = await open();
        if (context.mounted && !ok) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('অ্যাপটি খোলা যায়নি')),
          );
        }
      },
    );
  }

  /// সোয়াইপের পেছনের রঙিন পটভূমি।
  Widget _swipeBg({
    required Alignment alignment,
    required Color color,
    required IconData icon,
    required String label,
  }) {
    return Container(
      color: color,
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white),
          const SizedBox(width: 8),
          Text(label,
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  /// লং-প্রেস মেনু — ঘন-ঘন ব্যবহৃত অ্যাকশন এক জায়গায়।
  void _studentMenu(BuildContext context, StudentProvider provider, Student s) {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.dashboard, color: Colors.teal),
              title: const Text('ডকুমেন্ট ড্যাশবোর্ড'),
              subtitle: Text('${s.dakhila} — ${s.stuName}'),
              onTap: () {
                Navigator.pop(sheet);
                Navigator.push(context,
                    MaterialPageRoute(builder: (_) => DocumentDashboardScreen(student: s)));
              },
            ),
            ListTile(
              leading: const Icon(Icons.assignment, color: Colors.teal),
              title: const Text('রিপোর্ট ফরম'),
              onTap: () {
                Navigator.pop(sheet);
                Navigator.push(context,
                    MaterialPageRoute(builder: (_) => StudentReportScreen(student: s)));
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit, color: Colors.indigo),
              title: const Text('তথ্য সম্পাদনা'),
              onTap: () {
                Navigator.pop(sheet);
                Navigator.push(context,
                    MaterialPageRoute(builder: (_) => StudentEditScreen(student: s)));
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('ছবি মুছুন (ট্র্যাশে — Undo সুবিধা)'),
              onTap: () {
                Navigator.pop(sheet);
                _confirmDeletePhoto(context, provider, s);
              },
            ),
            if (s.guardianMobile.trim().isNotEmpty)
              ListTile(
                leading: const Icon(Icons.mark_chat_unread, color: Colors.green),
                title: const Text('হোয়াটসঅ্যাপ নোটিশ পাঠান'),
                subtitle: Text(s.guardianMobile.trim()),
                onTap: () {
                  Navigator.pop(sheet);
                  WhatsAppNoticeDialog.show(context, s);
                },
              ),

          ],
        ),
      ),
    );
  }

  /// ছবি-মুছা নিশ্চিতকরণ + Undo snackbar (ট্র্যাশ থেকে ফেরানো যায়)।
  Future<void> _confirmDeletePhoto(
      BuildContext context, StudentProvider provider, Student s) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('ছবি মুছবেন?'),
        content: Text('${s.dakhila} — ${s.stuName}\n\nছবিটি ট্র্যাশে যাবে; '
            'কিছুক্ষণের মধ্যে পূর্বাবস্থায় ফেরানো যাবে।'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('বাতিল')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('মুছুন')),
        ],
      ),
    );
    if (ok != true) return;
    final trash = await provider.clearCaptured(s.dakhila);
    messenger.showSnackBar(SnackBar(
      content: Text(trash == null ? 'ছবি ছিল না' : 'ছবি ট্র্যাশে গেছে ✓'),
      action: trash == null
          ? null
          : SnackBarAction(
              label: 'পূর্বাবস্থা',
              onPressed: () => provider.restoreFromTrash(s.dakhila, trash),
            ),
    ));
  }

  /// ব্যাচ নাম-অটো-ফিল — ফিল্টার-স্কোপের সব ছাত্রের খালি En/Ar নাম ভরা।
  Future<void> _batchAutoFillNames(BuildContext context) async {
    final provider = context.read<StudentProvider>();
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    final progress =
        ValueNotifier<({int done, int total})?>((done: 0, total: 0));
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => ValueListenableBuilder<({int done, int total})?>(
        valueListenable: progress,
        builder: (_, p, __) => Center(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(color: Colors.teal),
                  const SizedBox(height: 12),
                  Text(p == null
                      ? 'শুরু হচ্ছে...'
                      : 'নাম পূরণ হচ্ছে... ${p.done}/${p.total}'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    try {
      final res = await provider.batchAutoFillNames(
          onProgress: (done, total) =>
              progress.value = (done: done, total: total));
      nav.pop();
      if (res.filled == 0) {
        messenger.showSnackBar(const SnackBar(
            content: Text('এই স্কোপে সবার ইংরেজি/আরবী নাম আগেই আছে ✓')));
        return;
      }
      messenger.showSnackBar(SnackBar(
        content: Text('✨ ${res.filled} জনের নাম পূরণ — '
            '${res.cacheHits} জন ক্যাশ থেকে'
            '${res.repaired > 0 ? '; 🔧 ${res.repaired} জনের ভাঙা নাম নতুন করে পূরণ' : ''}'
            '${res.unknownTokens > 0 ? '; ⚠️ ${res.unknownTokens} টোকেন অনুমিত (যাচাই করুন)' : ''}'),
      ));
    } catch (e) {
      nav.pop();
      debugPrint('Batch name autofill failed: $e');
      messenger.showSnackBar(SnackBar(content: Text('ব্যর্থ: $e')));
    }
  }
}
