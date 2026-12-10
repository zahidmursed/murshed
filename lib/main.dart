import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models/sync_models.dart';
import 'providers/accounts_provider.dart';
import 'providers/attendance_provider.dart';
import 'providers/case_notes_provider.dart';
import 'providers/chat_provider.dart';
import 'providers/student_provider.dart';
import 'providers/tambih_provider.dart';
import 'providers/teacher_provider.dart';
import 'screens/home_screen.dart';
import 'screens/trial_expired_screen.dart';
import 'services/app_boot.dart';
import 'services/announcement_service.dart';
import 'services/call_service.dart';
import 'services/sync_service.dart';
import 'services/trial_service.dart';
import 'utils/app_nav.dart';
import 'utils/lan_tls.dart';
import 'widgets/call_host.dart';
import 'widgets/message_alert_banner.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  // S1: প্রথম ফ্রেমেই সঠিক স্ক্রিন আঁকার জন্য হালকা বুট-ক্যাশ (কোনো DB-কল নেই)
  await AppBoot.load(prefs);
  final trialStatus = await TrialService.load(prefs);
  // F1: LAN CA পিন (https/wss ফিচার্ড ব্যাকআপসহ — অ্যাসেট না-মিললে ডিফল্ট)
  await LanTls.warmUp();
  // নোটিশ-সিঙ্গলটন: হোম-ব্যাজ/নোটিশ-স্ক্রিন একই তালিকা পড়বে; প্রথম টান
  // (alert:true) নতুন নোটিশে হেড-আপ দেয়, তারপর ৫ মিনিটের হালকা পুল।
  AnnouncementService.instance.configure(prefs);
  AnnouncementService.instance.start();
  runApp(MyApp(prefs: prefs, trialStatus: trialStatus));
}

class MyApp extends StatelessWidget {
  final SharedPreferences prefs;
  final TrialStatus trialStatus;

  const MyApp({super.key, required this.prefs, required this.trialStatus});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => StudentProvider(prefs: prefs)),
        ChangeNotifierProvider(create: (_) => TeacherProvider()),
        ChangeNotifierProvider(create: (_) => CaseNotesProvider()),
        // P১: চ্যাট (LAN-স্কোপ) — লগইন না থাকলেও খরে, লোকাল কপি দেখায়
        ChangeNotifierProvider(create: (_) => ChatProvider(prefs: prefs)),
        // ধাপ ১: দৈনিক হাজিরা — অফলাইন-কিউ + অভিভাবক-নোটিশ; লগইন/নেট
        // না-থাকলেও টিক-সেভ কাজ করে (ডেটা ফোনে থাকে, পরে সার্ভারে যায়)
        ChangeNotifierProvider(
            create: (_) => AttendanceProvider(prefs: prefs)),
        // ধাপ ২: হিসাব (আদায় · খরচ · ব্যালেন্স) — হাজিরার মতোই অফলাইন-কিউ;
        // লগইন/নেট না-থাকলেও এন্ট্রি ফোনে জমা হয়, পরে সার্ভারে যায়
        ChangeNotifierProvider(
            create: (_) => AccountsProvider(prefs: prefs)),
        // তাম্বীহ (শিক্ষার্থীর শৃঙ্খলা/সংশোধন) — সার্ভার-সাইড স্কোপ;
        // ustaz=অ্যাসাইনড ক্লাস, admin=সব (API-তেই এনফোর্স)
        ChangeNotifierProvider(
            create: (_) => TambihProvider(prefs: prefs)),
        // P৪: অডিও কল — সিগন্যাল ChatProvider-এর ws সোর্স দিয়েই যায়,
        // রেকর্ড PHP-তে (call_create/call_state); তাই settings শেয়ার হয়
        ChangeNotifierProvider(
            create: (_) => CallService(settings: SyncSettings.load(prefs))),
        // S2: অফলাইন-ফার্স্ট সিঙ্ক ইঞ্জিন। লগইন না থাকলেও ক্ষতি নেই —
        // ব্যাজ/হিসাব দেখায়, নেটওয়ার্ক-বাধ্যতা কিছুই তৈরি করে না।
        // `teachers:` দিয়ে শিক্ষক-প্রোভাইডার জুড়ে দেওয়া — pull-এ সার্ভার থেকে
        // শিক্ষক-ছবির তথ্য এলে তালিকা সঙ্গে সঙ্গে হালনাগাদ হয় (v16)।
        ChangeNotifierProvider(
            create: (ctx) => SyncService(
                prefs: prefs, teachers: ctx.read<TeacherProvider>())..init()),
      ],
      child: Consumer<StudentProvider>(
        builder: (_, provider, __) => CallHost(
          // কল-সিগন্যাল অ্যাপ-স্তরে বাঁধা থাকে (CallHost) — না হলে ক্যালির
          // CallScreen খোলা না-পর্যন্ত `ring` কেউ শুনত না
          child: MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: rootNavigatorKey,
          title: 'Jamiatussunnah Apps',
          theme: ThemeData(primarySwatch: Colors.teal, useMaterial3: true),
          darkTheme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.teal,
              brightness: Brightness.dark,
            ),
          ),
          themeMode: provider.themeMode,
          // নতুন বার্তার লাইভ ব্যানার — সব রুটের ওপরে (পাতা-নিরপেক্ষ)
          builder: (ctx, child) => MessageAlertBanner(child: child ?? const SizedBox.shrink()),
          home: trialStatus.isExpired
              ? TrialExpiredScreen(expiresAt: trialStatus.expiresAt!)
              : const HomeScreen(),
        ),
        ),
      ),
    );
  }
}
