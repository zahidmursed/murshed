/// P৫ (ধাপ ৫) — **ব্যাকগ্রাউন্ড রিং-ওয়ারিং**: CallHost লাইফসাইকেল দেখে ঠিক
/// `CallScreen` তুলবে না নেটিভ রিং-নোটিফিকেশন পাঠাবে, সেটির রিগ্রেশন প্রমাণ।
///
/// ফিল্ড-অভিযোগ: "স্ক্রিন অফ করে রাখলে কল আসে না"। সমাধান দুই স্তরে —
///  * অ্যাপ সামনে → `CallScreen` (পুরনো পথ, অপরিবর্তিত)
///  * অ্যাপ পেছনে → `ringNotify` (full-screen intent) + `guardStart(call)`
///
/// নেটিভ MethodChannel মক করা হয়েছে — Kotlin নয়, তাই এই টেস্ট ভার্চুয়াল
/// মেশিনেই চলে; ফোনে ম্যানুয়াল ম্যাট্রিক্স (`PLAN-MESSAGING-CALL.md` §১১.১৩)।
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jamiatussunnah_apps/models/call_models.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/providers/chat_provider.dart';
import 'package:jamiatussunnah_apps/screens/call_screen.dart';
import 'package:jamiatussunnah_apps/services/call_service.dart';
import 'package:jamiatussunnah_apps/utils/app_nav.dart';
import 'package:jamiatussunnah_apps/widgets/call_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ch = MethodChannel('jamiatussunnah_apps/gallery');
  final calls_ = <String>[];
  final args = <String, dynamic>{};

  setUp(() async {
    calls_.clear();
    args.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (call) async {
      calls_.add(call.method);
      final a = call.arguments;
      if (a is Map) args[call.method] = a;
      if (call.method == 'guardStatus') {
        return <String, dynamic>{
          'running': true,
          'mode': 'call',
          'notificationsEnabled': true,
          'fullScreenAllowed': true,
          'batteryIgnoring': true,
          'rom': 'huawei',
        };
      }
      return true;
    });
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, null);
  });

  Future<(ChatProvider, CallService)> pumpHost(WidgetTester tester) async {
    final prefs = await SharedPreferences.getInstance();
    final chat = ChatProvider(prefs: prefs);
    final calls = CallService(settings: SyncSettings.load(prefs));
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<ChatProvider>.value(value: chat),
        ChangeNotifierProvider<CallService>.value(value: calls),
      ],
      child: CallHost(
        child: MaterialApp(
          navigatorKey: rootNavigatorKey,
          home: const Scaffold(body: Text('মূল পাতা')),
        ),
      ),
    ));
    await tester.pump(); // postFrame ওয়্যারিং + কিপ-অ্যালাইভ সিঙ্ক
    return (chat, calls);
  }

  Map<dynamic, dynamic> ring({String callId = 'call-1'}) => {
        'type': 'signal',
        'event': 'ring',
        'conv': 'conv-1',
        'from': 'user-b',
        'to': 'user-a',
        'call_id': callId,
      };

  testWidgets('অ্যাপ সামনে: ring → CallScreen, নেটিভ নোটিফিকেশন নয়',
      (tester) async {
    final (chat, _) = await pumpHost(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    chat.emitSignalForTest(ring());
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(CallScreen), findsOneWidget);
    expect(calls_, isNot(contains('ringNotify')),
        reason: 'সামনে থাকলে দ্বৈত-শব্দ হয়, তাই নোটিফিকেশন পাঠানো যাবে না');
  });

  testWidgets('অ্যাপ পেছনে: ring → ringNotify + guardStart(call), স্ক্রিন ওঠে না',
      (tester) async {
    final (chat, _) = await pumpHost(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();

    chat.emitSignalForTest(ring());
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    expect(find.byType(CallScreen), findsNothing,
        reason: 'ব্যাকগ্রাউন্ডে Activity-তে UI তোলা যায় না — নোটিফিকেশনই পথ');
    expect(calls_, contains('ringNotify'));
    final a = args['ringNotify'];
    expect(a, isNotNull);
    a as Map;
    expect(a['callId'], 'call-1');
    expect('${a['title']}', contains('ইনকামিং'));
    // service-ও কল-মোডে উঠেছে (নাহলে Doze মাঝপথে সকেট মারে)
    final g = args['guardStart'] as Map?;
    expect(g?['mode'], 'call');
  });

  testWidgets('ফোনে ফেরা: নোটিফিকেশন মোছা + CallScreen তোলা হয়',
      (tester) async {
    final (chat, _) = await pumpHost(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    chat.emitSignalForTest(ring());
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(calls_, contains('ringNotify'));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(calls_, contains('ringCancel'),
        reason: 'স্ক্রিন দেখাচ্ছে — লক-স্ক্রিনের নোটিফিকেশন থেকে গেছে চলে');
    expect(find.byType(CallScreen), findsOneWidget);
  });

  testWidgets('কল শেষ → নোটিফিকেশন মোছা ও service থামে (টগল-অন হলে কিপ-অ্যালাইভে ফেরে)',
      (tester) async {
    final (chat, calls) = await pumpHost(tester);
    chat.setMeIdForTest('user-a');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    chat.emitSignalForTest(ring());
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(calls.phase, CallPhase.incomingRinging);

    await calls.decline();
    await tester.pump();
    await tester.pump();

    expect(calls.phase, CallPhase.ended);
    expect(calls_, contains('ringCancel'));
    expect(calls_, contains('guardStop'));
  });

  testWidgets('টগল-বন্ধ + কল নেই → service থামানো হয় (চাপানো-দেওয়া হয় না)',
      (tester) async {
    final (chat, _) = await pumpHost(tester);
    calls_.clear();
    await chat.setKeepAliveInBackground(false);
    await tester.pump();

    expect(calls_, contains('guardStop'));
    expect(calls_, isNot(contains('guardStart')));
  });

  test('প্রিফারেন্স: ডিফল্ট চালু, বদলালে প্রিফারে লেখে', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final chat = ChatProvider(prefs: prefs);
    expect(chat.keepAliveInBackground, isTrue,
        reason: 'ডিফল্ট চালু — নাহলে পুরনো ইনস্টলে অভিযোগটা ফিরে আসে');
    await chat.setKeepAliveInBackground(false);
    expect(prefs.getBool('callKeepAlive'), isFalse);
    expect(ChatProvider(prefs: prefs).keepAliveInBackground, isFalse);
  });
}
