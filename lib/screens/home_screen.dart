import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../db/database_helper.dart';
import '../providers/accounts_provider.dart';
import '../providers/attendance_provider.dart';
import '../providers/chat_provider.dart';
import '../providers/student_provider.dart';
import '../services/announcement_service.dart';
import '../services/sync_service.dart';
import '../utils/solar_times.dart' show bnNum;
import '../widgets/app_bar_clock.dart';
import '../widgets/batch_scan_launcher.dart';
import '../widgets/home_menu_view.dart';
import '../widgets/institution_app_bar_title.dart';
import 'bulk_notice_screen.dart';
import 'call_history_screen.dart';
import 'chat_list_screen.dart';
import 'class_routine_screen.dart';
import 'export_screen.dart';
import 'feedback_screen.dart';
import 'gallery_screen.dart';
import 'accounts_screen.dart';
import 'attendance_screen.dart';
import 'list_screen.dart';
import 'notice_screen.dart';
import 'onboarding_screen.dart';
import 'settings_screen.dart';
import 'sync_screen.dart';
import 'syllabus_screen.dart';
import 'tambih_list_screen.dart';
import 'teachers_hub_screen.dart';

/// ওপেনিং পেজ — শুধু আইকন-ভিত্তিক মেনু।
///
/// প্রতিটি টাইল সংশ্লিষ্ট পেজ খোলে; শিক্ষার্থী-তালিকা ও সার্চ এখন
/// [ListScreen]-এ। আগে এই স্ক্রিনেই যে ওনবোর্ডিং-গেট ও অটো-সিঙ্ক ছিল,
/// সেগুলো এখানে সরানো হয়েছে যাতে প্রথম পর্দা হালকা থাকে।
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final SyncService _sync;
  int _syncRev = 0;
  Timer? _autoSyncTimer;

  @override
  void initState() {
    super.initState();
    _sync = context.read<SyncService>();
    _syncRev = _sync.studentsRev;
    _sync.addListener(_onSyncChanged);
    // প্রথম ফ্রেম আঁকার পরে — ওপেনিং পেজ আটকে না রেখে সুযোগ পেলে অটো-সিঙ্ক।
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // ব্যাজ (বাকি ছবি/আনরেড) ও পরে তালিকা খোলার জন্য ডেটা আগেই গুছিয়ে রাখি।
      // প্রথম ফ্রেম আটকায় না — তালিকা আসে ব্যাকগ্রাউন্ডে (`loadFast`)।
      final provider = context.read<StudentProvider>();
      if (!provider.needsOnboarding) provider.loadFast();
      context.read<ChatProvider>().refreshUnreadLocal();
      // হাজিরার অফলাইন-কিউ-সংখ্যা (হোম-ব্যাজ) — DB পড়া, নেট নয়
      unawaited(context.read<AttendanceProvider>().refreshPending());
      // হিসাবের অফলাইন-কিউ-সংখ্যা (হোম-ব্যাজ) — DB পড়া, নেট নয়
      unawaited(context.read<AccountsProvider>().refreshPending());
      if (!_sync.isConfigured) return;
      // টাইমার-রেফারেন্স রাখি যাতে dispose-এ বাতিল হয় (স্ক্রিন বন্ধের পরে
      // অটো-সিঙ্ক ডাকা/টেস্টে ঝুলে-থাকা টাইমার — দুটোই এড়ায়)।
      _autoSyncTimer?.cancel();
      _autoSyncTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) _sync.maybeAutoSync();
      });
    });
    _verifyOnboarding();
  }

  /// pull-এ ছাত্র-তালিকা বদলালে হোমের «বাকি ছবি»-ব্যাজও হালনাগাদ হয়।
  void _onSyncChanged() {
    if (!mounted || _sync.studentsRev == _syncRev) return;
    _syncRev = _sync.studentsRev;
    context.read<StudentProvider>().loadFast();
  }

  @override
  void dispose() {
    _autoSyncTimer?.cancel();
    _sync.removeListener(_onSyncChanged);
    super.dispose();
  }

  /// DB-র সত্য (`app_meta.onboarding_done`) ক্যাশের সঙ্গে মিলিয়ে দেখি।
  Future<void> _verifyOnboarding() async {
    bool need;
    try {
      need = !(await DatabaseHelper.instance.isOnboarded());
    } catch (_) {
      return; // DB সমস্যা হলে ক্যাশ-সিদ্ধান্তই থাকুক
    }
    if (!mounted) return;
    final provider = context.read<StudentProvider>();
    final changed = provider.needsOnboarding != need;
    provider.setNeedsOnboarding(need);
    if (changed && !need) {
      await provider.loadFast();
    }
  }

  void _onOnboarded() {
    if (!mounted) return;
    final provider = context.read<StudentProvider>();
    provider.setNeedsOnboarding(false);
    provider.loadFast();
  }

  void _push(Widget page) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final students = context.watch<StudentProvider>();
    if (students.needsOnboarding) {
      return OnboardingScreen(onDone: _onOnboarded);
    }
    final sync = context.watch<SyncService>();
    final chat = context.watch<ChatProvider>();
    final attendance = context.watch<AttendanceProvider>();
    final accounts = context.watch<AccountsProvider>();
    // রোল-নীতি: লগইন না থাকলে সব (অফলাইন-প্রথম), লগইন-করা শিক্ষকে প্রশাসনিক
    // টাইল বাদ, admin-এ সব। শিক্ষক/প্রধান বদলালে SyncService-এর notify-এ
    // হোম আবার আঁকা হয় — লগইন/লগআউটের সঙ্গে সঙ্গে মেনু বদলায়।
    final settings = sync.settings;
    final showAdminTools = !settings.isLoggedIn || settings.isAdmin;
    return Scaffold(
      appBar: AppBar(
        leadingWidth: 96,
        leading: const AppBarClock(),
        title: const InstitutionAppBarTitle(),
        backgroundColor: Colors.teal,
        actions: [
          IconButton(
            tooltip: 'ছাত্র খুঁজুন',
            icon: const Icon(Icons.search),
            onPressed: () => _push(const ListScreen(focusSearch: true)),
          ),
        ],
      ),
      // নোটিশ-ব্যাজ ছোট সার্ভিস-সিঙ্গলটন থেকে; তালিকা/আনরেড বদলালেই
      // AnimatedBuilder শুধু মেনু-অংশটি আবার আঁকে (পুরো স্ক্রিন নয়)।
      body: AnimatedBuilder(
        animation: AnnouncementService.instance,
        builder: (context, _) => HomeMenuView(
          sections: buildHomeMenuSections(
            context,
            open: _push,
            badges: HomeMenuBadges(
              pendingPhotos: students.remainingAll,
              pendingUploads: sync.pendingDocs,
              failedUploads: sync.counts['failed'] ?? 0,
              unreadMessages: chat.totalUnread,
              unreadNotices: AnnouncementService.instance.unreadCount,
              pendingAttendance: attendance.pending,
              pendingAccounts: accounts.pending,
            ),
            showAdminTools: showAdminTools,
            showTeachers: settings.showTeachersOnHome,
          ),
        ),
      ),
    );
  }
}

/// হোম-মেনুর সেকশন/টাইল-তালিকা।
///
/// [open] দিয়ে পেজ-খোলার কাজ ইনজেক্ট করা যায়, তাই প্রোভাইডার/নেভিগেশন
/// ছাড়াই টেস্টে প্রতিটি টাইলের গন্তব্য যাচাই করা সম্ভব।
List<HomeMenuSection> buildHomeMenuSections(
  BuildContext context, {
  required void Function(Widget page) open,
  VoidCallback? onBatchScan,
  HomeMenuBadges badges = HomeMenuBadges.none,
  bool showAdminTools = true,
  bool showTeachers = true,
}) {
  void push(Widget page) => open(page);
  void batchScan() => onBatchScan != null
      ? onBatchScan()
      : launchBatchScan(context);

  final sections = [
    HomeMenuSection(
      title: 'দৈনন্দিন কাজ',
      entries: [
        HomeMenuEntry(
          label: 'শিক্ষার্থী তালিকা',
          subtitle: 'খুঁজুন · ছবি তুলুন',
          icon: Icons.people_alt_rounded,
          color: Colors.teal,
          featured: true,
          badgeCount: badges.pendingPhotos,
          badgeColor: Colors.orange.shade800,
          onTap: () => push(const ListScreen()),
        ),
        HomeMenuEntry(
          label: 'দৈনিক হাজিরা',
          subtitle: badges.pendingAttendance > 0
              ? '${bnNum(badges.pendingAttendance)} মার্ক পাঠানো-বাকি'
              : 'উপস্থিতি · অভিভাবক নোটিশ',
          icon: Icons.fact_check_outlined,
          color: Colors.cyan.shade700,
          badgeCount: badges.pendingAttendance,
          badgeColor: Colors.orange.shade800,
          onTap: () => push(const AttendanceScreen()),
        ),
        HomeMenuEntry(
          label: 'হিসাব',
          subtitle: badges.pendingAccounts > 0
              ? '${bnNum(badges.pendingAccounts)} এন্ট্রি পাঠানো-বাকি'
              : 'আদায় · খরচ · ব্যালেন্স',
          icon: Icons.account_balance_wallet_outlined,
          color: Colors.teal.shade800,
          badgeCount: badges.pendingAccounts,
          badgeColor: Colors.orange.shade800,
          onTap: () => push(const AccountsScreen()),
        ),
        HomeMenuEntry(
          label: 'ক্লাসের সময়-সূচী',
          subtitle: 'আজকের ক্লাস · সাপ্তাহিক রুটিন',
          icon: Icons.calendar_month_outlined,
          color: Colors.blue.shade800,
          onTap: () => push(const ClassRoutineScreen()),
        ),
        HomeMenuEntry(
          label: 'পাঠ্যসূচি',
          subtitle: 'ক্লাসভিত্তিক সিলেবাস PDF',
          icon: Icons.menu_book_outlined,
          color: Colors.indigo.shade600,
          onTap: () => push(const SyllabusScreen()),
        ),
        HomeMenuEntry(
          label: 'ব্যাচ ডকুমেন্ট স্ক্যান',
          subtitle: 'জন্মসনদ / নিবন্ধন ফরম',
          icon: Icons.document_scanner_outlined,
          color: Colors.orange.shade800,
          onTap: batchScan,
        ),
        HomeMenuEntry(
          label: 'তোলা ছবি',
          subtitle: 'সংরক্ষিত সব ডকুমেন্ট',
          icon: Icons.photo_library_outlined,
          color: Colors.blue.shade700,
          onTap: () => push(const GalleryScreen()),
        ),
        HomeMenuEntry(
          label: 'সার্ভার সিঙ্ক',
          subtitle: badges.hasFailedUploads
              ? '${bnNum(badges.pendingUploads)} বাকি · ${bnNum(badges.failedUploads)} ব্যর্থ'
              : 'আপলোড ও হালনাগাদ',
          icon: Icons.cloud_sync_outlined,
          color: Colors.green.shade700,
          badgeCount: badges.uploadOutstanding,
          badgeColor:
              badges.hasFailedUploads ? Colors.red.shade700 : Colors.orange.shade800,
          onTap: () => push(const SyncScreen()),
        ),
        HomeMenuEntry(
          label: 'তাম্বীহ',
          subtitle: 'শিক্ষার্থীর শৃঙ্খলা ও সংশোধন',
          icon: Icons.assignment_outlined,
          color: Colors.deepOrange.shade700,
          onTap: () => push(const TambihListScreen()),
        ),
      ],
    ),
    HomeMenuSection(
      title: 'নথি ও যোগাযোগ',
      entries: [
        HomeMenuEntry(
          label: 'হোয়াটসঅ্যাপ বাল্ক নোটিশ',
          subtitle: 'টেমপ্লেট + একাধিক অভিভাবক',
          icon: Icons.mark_chat_unread_outlined,
          color: Colors.green.shade600,
          onTap: () => push(const BulkNoticeScreen()),
        ),
        HomeMenuEntry(
          label: 'এক্সপোর্ট ও আইডি কার্ড',
          subtitle: 'Excel / PDF / কার্ড',
          icon: Icons.badge_outlined,
          color: Colors.deepPurple,
          onTap: () => push(const ExportScreen()),
        ),
        HomeMenuEntry(
          label: 'নোটিশ ও অ্যালার্ট',
          subtitle: 'অ্যাডমিন-নোটিশ · নতুন এলে ব্যাজ',
          icon: Icons.notifications_active_outlined,
          color: Colors.amber.shade800,
          badgeCount: badges.unreadNotices,
          specialAlert: true,
          onTap: () => push(const NoticeScreen()),
        ),
        HomeMenuEntry(
          label: 'বার্তা',
          subtitle: 'সহকর্মীদের সাথে চ্যাট',
          icon: Icons.chat_bubble_outline,
          color: Colors.indigo,
          badgeCount: badges.unreadMessages,
          onTap: () => push(const ChatListScreen()),
        ),
        HomeMenuEntry(
          label: 'কল হিস্টোরি',
          subtitle: 'পুরোনো কলের তালিকা',
          icon: Icons.call_outlined,
          color: Colors.pink.shade600,
          onTap: () => push(const CallHistoryScreen()),
        ),
        HomeMenuEntry(
          label: 'অভিযোগ ও পরামর্শ',
          subtitle: 'মতামত দিন · গোপনীয় বক্স',
          icon: Icons.rate_review_outlined,
          color: Colors.amber.shade900,
          onTap: () => push(const FeedbackScreen()),
        ),
      ],
    ),
    HomeMenuSection(
      title: 'ব্যবস্থাপনা',
      entries: [
        if (showTeachers)
          HomeMenuEntry(
            label: 'শিক্ষক তালিকা ও কল',
            subtitle: 'কল · সম্পাদনা · ছবি',
            icon: Icons.contact_phone_outlined,
            color: Colors.brown.shade600,
            onTap: () => push(const TeachersHubScreen()),
          ),
        HomeMenuEntry(
          label: 'সেটিংস',
          subtitle: 'ইমপোর্ট, ব্যাকআপ, থিম',
          icon: Icons.settings_outlined,
          color: Colors.blueGrey,
          onTap: () => push(const SettingsScreen()),
        ),
      ],
    ),
  ];

  if (showAdminTools) return sections;
  // শিক্ষক-অ্যাকাউন্ট: প্রশাসনিক টাইল বাদ; যে সেকশন পুরো খালি হয়ে যায় সেটিও বাদ।
  return [
    for (final s in sections)
      if (s.entries.any((e) => !e.adminOnly))
        HomeMenuSection(
          title: s.title,
          entries: s.entries.where((e) => !e.adminOnly).toList(),
        ),
  ];
}
