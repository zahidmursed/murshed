/// ওপেনিং পেজের আইকন-মেনু: সেকশন, টাইল, ট্যাপ ও বাস্তব গন্তব্য।
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/providers/accounts_provider.dart';
import 'package:jamiatussunnah_apps/providers/attendance_provider.dart';
import 'package:jamiatussunnah_apps/providers/chat_provider.dart';
import 'package:jamiatussunnah_apps/providers/student_provider.dart';
import 'package:jamiatussunnah_apps/screens/accounts_screen.dart';
import 'package:jamiatussunnah_apps/screens/attendance_screen.dart';
import 'package:jamiatussunnah_apps/screens/bulk_notice_screen.dart';
import 'package:jamiatussunnah_apps/screens/call_history_screen.dart';
import 'package:jamiatussunnah_apps/screens/chat_list_screen.dart';
import 'package:jamiatussunnah_apps/screens/class_routine_screen.dart';
import 'package:jamiatussunnah_apps/screens/export_screen.dart';
import 'package:jamiatussunnah_apps/screens/feedback_screen.dart';
import 'package:jamiatussunnah_apps/screens/gallery_screen.dart';
import 'package:jamiatussunnah_apps/screens/home_screen.dart';
import 'package:jamiatussunnah_apps/screens/list_screen.dart';
import 'package:jamiatussunnah_apps/screens/notice_screen.dart';
import 'package:jamiatussunnah_apps/screens/settings_screen.dart';
import 'package:jamiatussunnah_apps/screens/sync_screen.dart';
import 'package:jamiatussunnah_apps/screens/syllabus_screen.dart';
import 'package:jamiatussunnah_apps/screens/tambih_list_screen.dart';
import 'package:jamiatussunnah_apps/screens/teachers_hub_screen.dart';
import 'package:jamiatussunnah_apps/services/app_boot.dart';
import 'package:jamiatussunnah_apps/services/sync_service.dart';
import 'package:jamiatussunnah_apps/widgets/home_menu_view.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('হোম-মেনুর গন্তব্য', () {
    testWidgets('প্রতিটি টাইল সঠিক পেজ/অ্যাকশনে যায়', (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (c) {
          ctx = c;
          return const SizedBox();
        }),
      ));

      final opened = <Widget>[];
      var batchCalls = 0;
      final sections = buildHomeMenuSections(
        ctx,
        open: opened.add,
        onBatchScan: () => batchCalls++,
      );

      expect(sections.map((s) => s.title).toList(),
          ['দৈনন্দিন কাজ', 'নথি ও যোগাযোগ', 'ব্যবস্থাপনা']);

      final entries = sections.expand((s) => s.entries).toList();
      expect(entries.map((e) => e.label).toList(), [
        'শিক্ষার্থী তালিকা',
        'দৈনিক হাজিরা',
        'হিসাব',
        'ক্লাসের সময়-সূচী',
        'পাঠ্যসূচি',
        'ব্যাচ ডকুমেন্ট স্ক্যান',
        'তোলা ছবি',
        'সার্ভার সিঙ্ক',
        'তাম্বীহ',
        'হোয়াটসঅ্যাপ বাল্ক নোটিশ',
        'এক্সপোর্ট ও আইডি কার্ড',
        'নোটিশ ও অ্যালার্ট',
        'বার্তা',
        'কল হিস্টোরি',
        'অভিযোগ ও পরামর্শ',
        'শিক্ষক তালিকা ও কল',
        'সেটিংস',
      ]);

      for (final e in entries) {
        e.onTap();
      }

      expect(batchCalls, 1);
      expect(opened, hasLength(16));
      expect(opened.whereType<ListScreen>(), hasLength(1));
      expect(opened.whereType<AttendanceScreen>(), hasLength(1));
      expect(opened.whereType<AccountsScreen>(), hasLength(1));
      expect(opened.whereType<ClassRoutineScreen>(), hasLength(1));
      expect(opened.whereType<SyllabusScreen>(), hasLength(1));
      expect(opened.whereType<GalleryScreen>(), hasLength(1));
      expect(opened.whereType<SyncScreen>(), hasLength(1));
      expect(opened.whereType<TambihListScreen>(), hasLength(1));
      expect(opened.whereType<BulkNoticeScreen>(), hasLength(1));
      expect(opened.whereType<ExportScreen>(), hasLength(1));
      expect(opened.whereType<ChatListScreen>(), hasLength(1));
      expect(opened.whereType<NoticeScreen>(), hasLength(1));
      expect(opened.whereType<CallHistoryScreen>(), hasLength(1));
      expect(opened.whereType<FeedbackScreen>(), hasLength(1));
      expect(opened.whereType<TeachersHubScreen>(), hasLength(1));
      expect(opened.whereType<SettingsScreen>(), hasLength(1));
      // প্রধান টাইলটি আলাদা করে চেনা যায়
      expect(entries.first.featured, isTrue);
    });

    testWidgets('শিক্ষক-টাইল সবার জন্য; showTeachers=false-এ কেবল সেটিই লুকায়',
        (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (c) {
          ctx = c;
          return const SizedBox();
        }),
      ));

      List<String> labels({bool showAdminTools = true, bool showTeachers = true}) =>
          buildHomeMenuSections(
            ctx,
            open: (_) {},
            showAdminTools: showAdminTools,
            showTeachers: showTeachers,
          ).expand((s) => s.entries).map((e) => e.label).toList();

      // শিক্ষক-অ্যাকাউন্টেও হাব-টাইল থাকে (আগে adminOnly ছিল)
      final teacher = labels(showAdminTools: false);
      expect(teacher, contains('শিক্ষক তালিকা ও কল'));
      expect(teacher, contains('সেটিংস'));
      expect(teacher, contains('দৈনিক হাজিরা'));
      expect(teacher, contains('হিসাব'));
      expect(teacher, contains('ক্লাসের সময়-সূচী'));
      expect(teacher, contains('পাঠ্যসূচি'));
      expect(teacher, contains('অভিযোগ ও পরামর্শ'));
      expect(teacher, hasLength(17));
      expect(
        buildHomeMenuSections(ctx, open: (_) {}, showAdminTools: false)
            .map((s) => s.title)
            .toList(),
        ['দৈনন্দিন কাজ', 'নথি ও যোগাযোগ', 'ব্যবস্থাপনা'],
        reason: '«ব্যবস্থাপনা» সেকশন সেটিংস-এর জন্য টিকে থাকবে',
      );

      // সেটিংসের টগল বন্ধ: শুধু শিক্ষক-টাইল বাদ, বাকি সব অটুট
      final hidden = labels(showTeachers: false);
      expect(hidden, isNot(contains('শিক্ষক তালিকা ও কল')));
      expect(hidden, hasLength(16));
      expect(hidden, contains('সেটিংস'));
    });

    testWidgets('লাইভ ব্যাজ: বাকি ছবি, আপলোড-বাকি/ব্যর্থ ও আনরেড সঠিক টাইলে বসে',
        (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (c) {
          ctx = c;
          return const SizedBox();
        }),
      ));

      final sections = buildHomeMenuSections(
        ctx,
        open: (_) {},
        badges: const HomeMenuBadges(
          pendingPhotos: 5,
          pendingUploads: 3,
          failedUploads: 2,
          unreadMessages: 9,
          unreadNotices: 3,
          pendingAttendance: 4,
          pendingAccounts: 6,
        ),
      );
      HomeMenuEntry entry(String label) => sections
          .expand((s) => s.entries)
          .firstWhere((e) => e.label == label);

      expect(entry('শিক্ষার্থী তালিকা').badgeCount, 5);
      expect(entry('শিক্ষার্থী তালিকা').badgeColor, Colors.orange.shade800);
      expect(entry('দৈনিক হাজিরা').badgeCount, 4);
      expect(entry('দৈনিক হাজিরা').badgeColor, Colors.orange.shade800);
      expect(entry('হিসাব').badgeCount, 6);
      expect(entry('হিসাব').badgeColor, Colors.orange.shade800);
      // সিঙ্ক-ব্যাজে বাকি + ব্যর্থ একসাথে; ব্যর্থ থাকলে লাল
      expect(entry('সার্ভার সিঙ্ক').badgeCount, 5);
      expect(entry('সার্ভার সিঙ্ক').badgeColor, Colors.red.shade700);
      expect(entry('বার্তা').badgeCount, 9);
      expect(entry('নোটিশ ও অ্যালার্ট').badgeCount, 3);
      expect(entry('সেটিংস').badgeCount, 0);

      // ব্যর্থ না থাকলে কমলা, আর ব্যাজের লেখা বাংলা অঙ্কে
      final clean = buildHomeMenuSections(
        ctx,
        open: (_) {},
        badges: const HomeMenuBadges(pendingUploads: 4),
      );
      final sync = clean
          .expand((s) => s.entries)
          .firstWhere((e) => e.label == 'সার্ভার সিঙ্ক');
      expect(sync.badgeCount, 4);
      expect(sync.badgeColor, Colors.orange.shade800);
      expect(sync.badgeLabel, '৪');
    });
  });

  group('HomeMenuView', () {
    testWidgets('সেকশন-শিরোনাম ও টাইল দেখায়, ট্যাপ কাজ করে', (tester) async {
      var taps = 0;
      final entries = [
        HomeMenuEntry(
          label: 'শিক্ষার্থী তালিকা',
          subtitle: 'খুঁজুন',
          icon: Icons.people,
          color: Colors.teal,
          featured: true,
          onTap: () => taps++,
        ),
        const HomeMenuEntry(
          label: 'সেটিংস',
          icon: Icons.settings,
          color: Colors.blueGrey,
          onTap: _noop,
        ),
      ];

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: HomeMenuView(
            sections: [HomeMenuSection(title: 'দৈনন্দিন কাজ', entries: entries)],
          ),
        ),
      ));

      expect(find.text('দৈনন্দিন কাজ'), findsOneWidget);
      expect(find.text('শিক্ষার্থী তালিকা'), findsOneWidget);
      expect(find.text('খুঁজুন'), findsOneWidget);
      expect(find.text('সেটিংস'), findsOneWidget);

      await tester.tap(find.text('শিক্ষার্থী তালিকা'));
      expect(taps, 1);
    });

    testWidgets('ব্যাজ: বাংলা সংখ্যায় দেখায়, শূন্যে লুকায়, ৯৯+ সীমা', (tester) async {
      const entries = [
        HomeMenuEntry(
          label: 'বাকি',
          icon: Icons.people,
          color: Colors.teal,
          badgeCount: 7,
          onTap: _noop,
        ),
        HomeMenuEntry(
          label: 'শূন্য',
          icon: Icons.settings,
          color: Colors.blueGrey,
          onTap: _noop,
        ),
        HomeMenuEntry(
          label: 'অনেক',
          icon: Icons.chat,
          color: Colors.indigo,
          badgeCount: 120,
          onTap: _noop,
        ),
      ];

      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: HomeMenuView(
            sections: [HomeMenuSection(title: 'সব', entries: entries)],
          ),
        ),
      ));

      expect(find.text('৭'), findsOneWidget);
      expect(find.text('০'), findsNothing);
      expect(find.text('৯৯+'), findsOneWidget);
    });

    testWidgets('ছোট পর্দা ও বড় ফন্টেও overflow হয় না', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: const Scaffold(
          body: HomeMenuView(
            sections: [
              HomeMenuSection(
                title: 'নথি ও যোগাযোগ',
                entries: [
                  HomeMenuEntry(
                    label: 'হোয়াটসঅ্যাপ বাল্ক নোটিশ',
                    subtitle: 'টেমপ্লেট + একাধিক অভিভাবক',
                    icon: Icons.mark_chat_unread_outlined,
                    color: Colors.green,
                    onTap: _noop,
                  ),
                  HomeMenuEntry(
                    label: 'এক্সপোর্ট ও আইডি কার্ড',
                    subtitle: 'Excel / PDF / কার্ড',
                    icon: Icons.badge_outlined,
                    color: Colors.deepPurple,
                    onTap: _noop,
                  ),
                ],
              ),
            ],
          ),
        ),
      ));

      expect(tester.takeException(), isNull);
      expect(find.text('হোয়াটসঅ্যাপ বাল্ক নোটিশ'), findsOneWidget);
    });

    testWidgets('ফোনে ২ কলাম, বড় পর্দায় ৪ কলাম', (tester) async {
      final entries = List.generate(
        4,
        (i) => HomeMenuEntry(
          label: 'টাইল ${i + 1}',
          icon: Icons.circle,
          color: Colors.teal,
          onTap: _noop,
        ),
      );

      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: HomeMenuView(
            sections: [HomeMenuSection(title: 'সব', entries: entries)],
          ),
        ),
      ));
      // প্রথম দুই টাইল একই সারিতে, তৃতীয়টি পরের সারিতে
      expect(tester.getTopLeft(find.text('টাইল 1')).dy,
          tester.getTopLeft(find.text('টাইল 2')).dy);
      expect(tester.getTopLeft(find.text('টাইল 3')).dy,
          greaterThan(tester.getTopLeft(find.text('টাইল 1')).dy));

      tester.view.physicalSize = const Size(820, 800);
      await tester.pumpAndSettle();
      // চারটি টাইলই একই সারিতে
      final y = tester.getTopLeft(find.text('টাইল 1')).dy;
      for (var i = 2; i <= 4; i++) {
        expect(tester.getTopLeft(find.text('টাইল $i')).dy, y);
      }
    });

    // টাস্ক #৯৮: নতুন নোটিশ এলে নোটিশ-আইকনে **বিশেষ অ্যালার্ট** — অ্যাম্বার
    // বর্ডার (+ স্পন্দন)। অ্যানিমেশন বন্ধ থাকলে শুধু বর্ডার, কোনো ঝাঁকুনি নয়।
    testWidgets('স্পেশাল অ্যালার্ট: আনরেড নোটিশ-টাইলে অ্যাম্বার বর্ডার (#৯৮)',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: const Scaffold(
          body: HomeMenuView(
            sections: [
              HomeMenuSection(
                title: 'সব',
                entries: [
                  HomeMenuEntry(
                    label: 'নোটিশ ও অ্যালার্ট',
                    icon: Icons.notifications_active_outlined,
                    color: Colors.amber,
                    badgeCount: 2,
                    specialAlert: true,
                    onTap: _noop,
                  ),
                ],
              ),
            ],
          ),
        ),
      ));

      final shaped = tester
          .widgetList<Material>(find.byType(Material))
          .where((m) => m.shape != null)
          .toList();
      expect(shaped, hasLength(1), reason: 'কেবল অ্যালার্ট-টাইলে বর্ডার');
      final shape = shaped.single.shape! as RoundedRectangleBorder;
      expect(shape.side.color, Colors.amber.shade700);
      expect(shape.side.width, greaterThan(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('স্পেশাল অ্যালার্ট: ব্যাজ-শূন্য বা অ-নোটিশ টাইলে বর্ডার নয়',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: HomeMenuView(
            sections: [
              HomeMenuSection(
                title: 'সব',
                entries: [
                  HomeMenuEntry(
                    label: 'নোটিশ ও অ্যালার্ট',
                    icon: Icons.notifications_active_outlined,
                    color: Colors.amber,
                    specialAlert: true, // ব্যাজ ০ → নতুন কিছু নেই
                    onTap: _noop,
                  ),
                  HomeMenuEntry(
                    label: 'বার্তা',
                    icon: Icons.chat,
                    color: Colors.indigo,
                    badgeCount: 3, // ব্যাজ আছে, কিন্তু স্পেশাল নয়
                    onTap: _noop,
                  ),
                ],
              ),
            ],
          ),
        ),
      ));

      final shaped = tester
          .widgetList<Material>(find.byType(Material))
          .where((m) => m.shape != null)
          .toList();
      expect(shaped, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('HomeScreen — বাস্তব স্ক্রিন', () {
    late Directory tmpDir;
    late SharedPreferences prefs;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('home_menu');
      await databaseFactory.setDatabasesPath(tmpDir.path);
      await DatabaseHelper.instance.markOnboarded('test');

      SharedPreferences.setMockInitialValues({
        'boot_onboarded_v1': true,
        'institutionName': 'টেস্ট মাদ্রাসা',
      });
      prefs = await SharedPreferences.getInstance();
      await AppBoot.load(prefs);
    });

    tearDown(() async {
      await DatabaseHelper.instance.close();
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    testWidgets('হেডার, ঘড়ি-শিরোনাম ও সব মেনু টাইল রেন্ডার করে',
        (tester) async {
      // লম্বা পর্দা: হাজিরা-টাইল যোগে মেনু লম্বা — ListView যেন সব সেকশন
      // গড়ে (ছোট পর্দায় নিচের সেকশন তখনো তৈরি হয় না)
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final provider = StudentProvider(prefs: prefs);

      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: provider),
          ChangeNotifierProvider(create: (_) => SyncService(prefs: prefs)),
          ChangeNotifierProvider(create: (_) => ChatProvider(prefs: prefs)),
          ChangeNotifierProvider(create: (_) => AttendanceProvider(prefs: prefs)),
          ChangeNotifierProvider(create: (_) => AccountsProvider(prefs: prefs)),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ));
      await tester.pump(const Duration(milliseconds: 200));
      // হোম নিজে ব্যাকগ্রাউন্ডে DB থেকে তালিকা/ব্যাজ গোছায় — আসল ঘড়িতে
      // সেই কাজ শেষ হতে দিই, নইলে sqflite-এর ১০-সেকেন্ড টাইমার ঝুলে থাকে।
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 200)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('টেস্ট মাদ্রাসা'), findsOneWidget);
      expect(find.text('দৈনন্দিন কাজ'), findsOneWidget);
      expect(find.text('নথি ও যোগাযোগ'), findsOneWidget);
      expect(find.text('ব্যবস্থাপনা'), findsOneWidget);
      expect(find.text('শিক্ষার্থী তালিকা'), findsOneWidget);
      expect(find.text('সেটিংস'), findsOneWidget);
      // শিক্ষার্থী-তালিকা/সার্চ এখন আলাদা পেজে — হোমে লিস্ট নেই
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('শিক্ষক-অ্যাকাউন্টেও «শিক্ষক তালিকা ও কল» আইকন থাকে',
        (tester) async {
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      // শিক্ষক-সেশন ক্যাশ (token+role) — SyncService সেটিংস এখান থেকেই পড়ে
      await prefs.setString('sync.token', 'test-token');
      await prefs.setString('sync.role', 'teacher');
      final provider = StudentProvider(prefs: prefs);
      final sync = SyncService(prefs: prefs);
      expect(sync.settings.isLoggedIn, isTrue);
      expect(sync.settings.isAdmin, isFalse);

      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: provider),
          ChangeNotifierProvider.value(value: sync),
          ChangeNotifierProvider(create: (_) => ChatProvider(prefs: prefs)),
          ChangeNotifierProvider(create: (_) => AttendanceProvider(prefs: prefs)),
          ChangeNotifierProvider(create: (_) => AccountsProvider(prefs: prefs)),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ));
      await tester.pump(const Duration(milliseconds: 200));
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 200)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('শিক্ষক তালিকা ও কল'), findsOneWidget);
      expect(find.text('সেটিংস'), findsOneWidget);
      expect(find.text('দৈনন্দিন কাজ'), findsOneWidget);
      expect(find.text('ব্যবস্থাপনা'), findsOneWidget);
    });

    testWidgets('সেটিংস-টগল বন্ধ থাকলে হোমে শিক্ষক-টাইল লুকায়',
        (tester) async {
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await prefs.setBool('home.showTeachers', false);
      final provider = StudentProvider(prefs: prefs);
      final sync = SyncService(prefs: prefs);
      expect(sync.settings.showTeachersOnHome, isFalse);

      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: provider),
          ChangeNotifierProvider.value(value: sync),
          ChangeNotifierProvider(create: (_) => ChatProvider(prefs: prefs)),
          ChangeNotifierProvider(create: (_) => AttendanceProvider(prefs: prefs)),
          ChangeNotifierProvider(create: (_) => AccountsProvider(prefs: prefs)),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ));
      await tester.pump(const Duration(milliseconds: 200));
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 200)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('শিক্ষক তালিকা ও কল'), findsNothing);
      expect(find.text('সেটিংস'), findsOneWidget);
    });
  });
}

void _noop() {}
