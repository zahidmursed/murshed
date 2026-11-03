import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../db/database_helper.dart';
import '../models/document.dart';
import '../models/student.dart';
import '../providers/chat_provider.dart';
import '../providers/student_provider.dart';
import '../services/sync_service.dart';
import '../utils/contact_helper.dart';
import 'batch_scan_screen.dart';
import 'call_screen.dart';
import 'camera_screen.dart';
import 'chat_list_screen.dart';
import 'chat_thread_screen.dart';
import 'document_dashboard_screen.dart';
import 'export_screen.dart';
import 'gallery_screen.dart';
import 'onboarding_screen.dart';
import 'settings_screen.dart';
import 'student_edit_screen.dart';
import 'student_report_screen.dart';
import 'sync_screen.dart';
import 'video_call_screen.dart';
import '../models/chat_models.dart';
import '../widgets/contact_picker_sheet.dart';
import '../widgets/online_dot.dart';
import '../widgets/whatsapp_notice_dialog.dart';


enum _AppBarAction { autoFillNames, batchScan, gallery, export, chat, settings }

class ListScreen extends StatefulWidget {
  const ListScreen({super.key});
  @override
  State<ListScreen> createState() => _ListScreenState();
}

class _ListScreenState extends State<ListScreen> {
  final _searchCtrl = TextEditingController();

  /// DB v19/v20: ওনবোর্ডিং বাকি থাকলে এই স্ক্রিনের বদলে ওনবোর্ডিং দেখানো হয়।
  ///
  /// S1/S2: সিদ্ধান্তটি **প্রথম ফ্রেমেই** নেওয়া হয় প্রিফস-ক্যাশ থেকে (`AppBoot` →
  /// `StudentProvider.needsOnboarding`) — তাই কোনো পূর্ণ-স্ক্রিন লোডিং নেই; আসল
  /// DB-যাচাই চলে ব্যাকগ্রাউন্ডে (`_verifyOnboarding`), আর রিসেটের পর প্রোভাইডার
  /// নিজেই ওনবোর্ডিং-অবস্থা true করে দেয় (রিস্টার্ট ছাড়াই)।

  @override
  void initState() {
    super.initState();
    // async gap-এর আগেই provider capture — use_build_context_synchronously এড়াতে
    final provider = context.read<StudentProvider>();
    final sync = context.read<SyncService>();
    // S1: প্রথম ফ্রেম আঁকা হয়ে যাওয়ার **পরে** ডেটা আনি — খোলার মুহূর্তে
    // পর্দা আটকে থাকে না (আগে microtask ব্লক করত)।
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      provider.loadFast();
      // S2: অ্যাপ খুললেই সুযোগ পেলে নিজে নিজে সিঙ্ক — তবে প্রথম ফ্রেম ও ডেটা-পাঠ
      // শেষ হওয়ার পরে, যাতে খোলার মুহূর্তে I/O প্রতিযোগিতা না হয়।
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) sync.maybeAutoSync();
      });
    });
    _verifyOnboarding();
  }

  /// DB-র সত্য (`app_meta.onboarding_done`) ক্যাশের সঙ্গে মিলিয়ে দেখি — UI আটকায় না।
  Future<void> _verifyOnboarding() async {
    bool need;
    try {
      need = !(await DatabaseHelper.instance.isOnboarded());
    } catch (_) {
      return; // DB সমস্যা হলে ক্যাশ-সিদ্ধান্তই থাকুক — ব্যবহারকারী আটকে যাবেন না
    }
    if (!mounted) return;
    final provider = context.read<StudentProvider>();
    final changed = provider.needsOnboarding != need;
    provider.setNeedsOnboarding(need); // ক্যাশ সিঙ্ক + (দরকারে) পর্দা বদল
    if (changed && !need) {
      // ক্যাশ ভুল ছিল (ডেটা আছে) — এখনই তালিকা আনুন
      await provider.loadFast();
    }
  }

  /// ওনবোর্ডিং সফল (ইমপোর্ট/ডেমো) — ক্যাশ লিখে তালিকায় ফিরি। এই কলব্যাক না
  /// থাকলে পুরনো কোডে ওনবোর্ডিং স্ক্রিনটি সফল হওয়ার পরেও আবার দেখা যেত।
  void _onOnboarded() {
    if (!mounted) return;
    final provider = context.read<StudentProvider>();
    provider.setNeedsOnboarding(false);
    provider.loadFast();
  }

  @override
  Widget build(BuildContext context) {
    // S1/S2: ওনবোর্ডিং-সিদ্ধান্ত প্রোভাইডারে — রিসেটের পর রিস্টার্ট ছাড়াই বদলায়
    if (context.watch<StudentProvider>().needsOnboarding) {
      return OnboardingScreen(onDone: _onOnboarded);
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
                        ? 'Jamiatussunnah Apps'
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
          // 💬 বার্তা — সরাসরি চ্যাট তালিকা ও ইনবক্স (লাইভ আনরেড ব্যাজসহ)
          Consumer<ChatProvider>(
            builder: (context, chat, _) {
              final unread = chat.totalUnread;
              return IconButton(
                tooltip: 'বার্তা',
                icon: Badge(
                  isLabelVisible: unread > 0,
                  label: Text('$unread'),
                  backgroundColor: Colors.red.shade700,
                  child: const Icon(Icons.chat_bubble_outline),
                ),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ChatListScreen()),
                  );
                },
              );
            },
          ),
          // 📞 কল — সহকর্মীদের দ্রুত অডিও/ভিডিও কল
          IconButton(
            tooltip: 'কল করুন',
            icon: const Icon(Icons.call_outlined),
            onPressed: _startQuickCall,
          ),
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
                value: _AppBarAction.chat,
                child: Text('বার্তা ও কল (অফিস নেটওয়ার্ক)'),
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
        // S1: ডেটা আসার সময় পুরো পর্দা ঢাকা পড়ে না — তালিকা-কাঠামো আগেই আঁকা হয়,
        // উপরে শুধু একটি সরু প্রগ্রেস-রেখা (আর কোনো পূর্ণ-স্ক্রিন স্পিনার নেই)।
        return Column(
          children: [
            if (provider.isLoading) const LinearProgressIndicator(minHeight: 2),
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
              child: provider.students.isEmpty
                  ? Center(
                      child: Text(
                        provider.isLoading
                            ? 'তালিকা আনা হচ্ছে...'
                            : 'কোনো ছাত্র পাওয়া যায়নি',
                        style: TextStyle(color: Colors.grey.shade600),
                      ),
                    )
                  : ListView.separated(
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

  /// S5: ডাবল-ট্যাপ গার্ড — এক সেকেন্ডের মধ্যে দ্বিতীয়বার চাপলে কাজ হচ্ছে-এমন
  /// ভান করে উপেক্ষা করা হয় (নইলে একই স্ক্রিন দুইবার খুলে যেত)।
  DateTime? _lastActionAt;

  void _onAppBarAction(_AppBarAction action) {
    final now = DateTime.now();
    final last = _lastActionAt;
    if (last != null && now.difference(last) < const Duration(seconds: 1)) {
      return;
    }
    _lastActionAt = now;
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
      case _AppBarAction.chat:
        Navigator.push(context,
            MaterialPageRoute(builder: (_) => const ChatListScreen()));
        break;
      case _AppBarAction.settings:
        Navigator.push(context,
            MaterialPageRoute(builder: (_) => const SettingsScreen()));
        break;
    }
  }

  /// 📞 ফ্রন্ট পেজের কল আইকন ট্যাপ — সহকর্মীদের তালিকা ও কল অপশন
  Future<void> _startQuickCall() async {
    final chat = context.read<ChatProvider>();
    final contacts = await chat.loadContacts();
    if (!mounted) return;
    if (contacts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(chat.lastError ?? 'কোনো সহকর্মী পাওয়া যায়নি')),
      );
      return;
    }
    final peers = contacts.where((c) => !c.isMe).toList();
    if (peers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('কল করার মতো অন্য কোনো সহকর্মী নেই')),
      );
      return;
    }
    await ContactPickerSheet.show(
      context,
      title: 'কাকে কল করতে চান?',
      contacts: peers,
      onPick: (c) => _showCallActionDialog(c),
    );
  }

  void _showCallActionDialog(ChatContact c) {
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: OnlineDot(online: c.online),
                title: Text(c.name,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                subtitle: Text(
                  c.online ? 'অনলাইনে আছেন (কল করা যাবে)' : 'অফলাইনে আছেন',
                  style: TextStyle(
                    color: c.online ? Colors.green.shade700 : Colors.grey.shade600,
                  ),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.call, color: Colors.green.shade700),
                ),
                title: const Text('📞 অডিও কল'),
                subtitle: const Text('সহকর্মীর সাথে অডিওতে কথা বলুন'),
                onTap: () async {
                  Navigator.pop(ctx);
                  final chat = context.read<ChatProvider>();
                  final conv = await chat.openDirect(c.id);
                  if (conv != null && mounted) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => CallScreen(conversation: conv, outgoing: true),
                      ),
                    );
                  }
                },
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.teal.shade50,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.videocam, color: Colors.teal.shade700),
                ),
                title: const Text('📹 ভিডিও কল'),
                subtitle: const Text('সহকর্মীর সাথে ভিডিওতে কথা বলুন'),
                onTap: () async {
                  Navigator.pop(ctx);
                  final chat = context.read<ChatProvider>();
                  final conv = await chat.openDirect(c.id);
                  if (conv != null && mounted) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => VideoCallScreen(conversation: conv, outgoing: true),
                      ),
                    );
                  }
                },
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.chat_bubble_outline, color: Colors.blue.shade700),
                ),
                title: const Text('💬 বার্তা পাঠান'),
                subtitle: const Text('চ্যাট থ্রেড খুলুন'),
                onTap: () async {
                  Navigator.pop(ctx);
                  final chat = context.read<ChatProvider>();
                  final conv = await chat.openDirect(c.id);
                  if (conv != null && mounted) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => ChatThreadScreen(conversation: conv),
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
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
