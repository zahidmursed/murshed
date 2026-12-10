/// নোটিশ-সার্ভিস (আনরেড-গণনা/পার্সিস্ট) ও নোটিশ-স্ক্রিনের আচরণ।
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/screens/notice_screen.dart';
import 'package:jamiatussunnah_apps/services/announcement_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _n(int id,
        {String title = '', String body = '', String priority = 'normal'}) =>
    {
      'id': id,
      'title': title,
      'body': body,
      'priority': priority,
      'author': 'অ্যাডমিন',
      'created_at': '2026-11-16 09:30:00',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'notice.lastSeenId': 1});
    prefs = await SharedPreferences.getInstance();
    AnnouncementService.instance.resetForTest(prefs);
  });

  test('আনরেড = শেষ-দেখার চেয়ে বড় id; markAllSeen পার্সিস্ট করে', () async {
    expect(prefs.getInt('notice.lastSeenId'), 1);
    expect(AnnouncementService.instance.lastSeenId, 1);
    final svc = AnnouncementService.instance
      ..seedForTest(items: [
        _n(5, title: 'নতুন'),
        _n(3, title: 'মাঝারি'),
        _n(2, title: 'পুরোনো'),
      ], lastSeenId: 2);

    expect(svc.unreadCount, 2, reason: 'id ৫ ও ৩ আনরেড, id ২ পর্যন্ত দেখা');
    await svc.markAllSeen();
    expect(svc.unreadCount, 0);
    expect(prefs.getInt('notice.lastSeenId'), 5);
    expect(svc.lastSeenId, 5);

    // আবার markAllSeen — কিছু বদলায় না (নেতিবাচক নয়)
    await svc.markAllSeen();
    expect(prefs.getInt('notice.lastSeenId'), 5);
  });

  test('string id-ও নিরাপদে পড়া যায়; সময় ফরম্যাট মিলে যায়', () {
    AnnouncementService.instance.seedForTest(items: [
      {..._n(0, title: 'স্ট্রিং'), 'id': '9'},
    ]);
    expect(AnnouncementService.instance.unreadCount, 1);
    expect(AnnouncementService.formatTime(_n(1)), '16/11/2026 · 09:30');
    expect(AnnouncementService.formatTime({'created_at': 'ভুল'}), '');
  });

  // টাস্ক #৯৮: নতুন নোটিশ = **নীরব** নোটিফিকেশন (দ্বৈত-সুর নয়) + নেটিভ «টং»
  // + এক-ঝাপটা স্পন্দন। আগে `_headUp` কেবল notifyMessage ডাকত; এখন টং-পথও
  // আছে, আর টং না-বাজলে ডার্ট-পাশ থেকে ভাইব্রেশন-ফলব্যাক হয়।
  test('নতুন নোটিশ → notice:true নোটিফিকেশন + নেটিভ টং (ভাইব্রেশন duplicate নয়)',
      () async {
    const ch = MethodChannel('jamiatussunnah_apps/gallery');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (call) async {
      calls.add(call);
      return true; // noticeAlert সফল → Dart-ফলব্যাক ভাইব্রেশন চলবে না
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance
        .defaultBinaryMessenger
        .setMockMethodCallHandler(ch, null));

    await AnnouncementService.instance.headUpForTest([
      _n(9, title: 'অর্ধবার্ষিক পরীক্ষা', body: 'কাল থেকে শুরু', priority: 'urgent'),
    ]);

    final notify = calls.firstWhere((c) => c.method == 'notifyMessage');
    final args = notify.arguments as Map<dynamic, dynamic>;
    expect(args['notice'], isTrue, reason: 'notice:true ছাড়া চ্যাট-চ্যানেলে বাজবে');
    expect(args['title'], contains('জরুরি নোটিশ'));
    expect(args['id'], 'notice-9');
    expect(calls.map((c) => c.method), contains('noticeAlert'));
    expect(calls.map((c) => c.method), isNot(contains('vibrate')),
        reason: 'নেটিভ টং নিজেই স্পন্দন দেয় — দ্বৈত স্পন্দন এড়াতে হবে');
  });

  test('নেটিভ টং ব্যর্থ (পুরোনো বিল্ড/ডেস্কটপ) → vibrate ফলব্যাক', () async {
    const ch = MethodChannel('jamiatussunnah_apps/gallery');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (call) async {
      calls.add(call);
      return call.method == 'noticeAlert' ? false : true;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance
        .defaultBinaryMessenger
        .setMockMethodCallHandler(ch, null));

    await AnnouncementService.instance
        .headUpForTest([_n(10, title: 'সাধারণ নোটিশ', body: 'ছুটি')]);

    final vibrate = calls.firstWhere((c) => c.method == 'vibrate');
    expect((vibrate.arguments as Map)['ms'], 260);
  });

  testWidgets('স্ক্রিন: জরুরি চিহ্ন, লেখা, ডিটেইল-ডায়ালগ; খুললেই আনরেড শূন্য',
      (tester) async {
    final svc = AnnouncementService.instance
      ..seedForTest(items: [
        _n(7,
            title: 'অর্ধবার্ষিক পরীক্ষা',
            body: 'আগামী বৃহস্পতিবার থেকে শুরু।',
            priority: 'urgent'),
        _n(6, title: 'সাধারণ নোটিশ', body: 'ছুটির তালিকা দেওয়া হলো।'),
      ]);
    expect(svc.unreadCount, 2);

    await tester.pumpWidget(
        const MaterialApp(home: NoticeScreen()));
    await tester.pump();

    expect(find.text('নোটিশ ও অ্যালার্ট'), findsOneWidget);
    expect(find.text('অর্ধবার্ষিক পরীক্ষা'), findsOneWidget);
    expect(find.text('সাধারণ নোটিশ'), findsOneWidget);
    expect(find.text('জরুরি'), findsOneWidget);
    // স্ক্রিন-খোলা = সব দেখা
    expect(svc.unreadCount, 0);
    expect(prefs.getInt('notice.lastSeenId'), 7);

    await tester.tap(find.text('অর্ধবার্ষিক পরীক্ষা'));
    await tester.pumpAndSettle();
    expect(find.text('আগামী বৃহস্পতিবার থেকে শুরু।'), findsNWidgets(2));
    expect(find.textContaining('অ্যাডমিন'), findsWidgets);
    expect(find.text('বন্ধ করুন'), findsOneWidget);
  });
}
