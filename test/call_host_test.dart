/// অ্যাপ-স্তরের কল-ওয়ারিং (CallHost) — **রিগ্রেশন প্রমাণ**।
///
/// ফিল্ড-ফিডব্যাক (২০২৬-১১-০২): "কল দিলে অন্য মোবাইলে কোনো একশন হয় না।"
/// কারণ: সিগন্যাল-হ্যান্ডলার `CallScreen`-এর ভেতরে বাঁধা ছিল, তাই ক্যালির
/// স্ক্রিন খোলা না-পর্যন্ত `ring` কেউ শুনত না। এই টেস্টগুলো সেই অবস্থাই
/// বানায় (কোনো CallScreen আগে খোলা নয়) ও দেখায় রিং পৌঁছায় ও UI ওঠে।
library;

import 'package:jamiatussunnah_apps/models/call_models.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/providers/chat_provider.dart';
import 'package:jamiatussunnah_apps/screens/call_screen.dart';
import 'package:jamiatussunnah_apps/screens/video_call_screen.dart';
import 'package:jamiatussunnah_apps/services/chat_service.dart';
import 'package:jamiatussunnah_apps/services/call_service.dart';
import 'package:jamiatussunnah_apps/utils/app_nav.dart';
import 'package:jamiatussunnah_apps/widgets/call_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'group_fakes.dart';

void main() {
  late SharedPreferences prefs;
  late ChatProvider chat;
  late CallService calls;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    chat = ChatProvider(prefs: prefs);
    calls = CallService(settings: SyncSettings.load(prefs));
  });

  Widget host() => MultiProvider(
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
      );

  Map<dynamic, dynamic> ring({String conv = 'conv-1', String from = 'user-b',
    String callId = 'call-1', String to = 'user-a', String? mode}) =>
      {
        'type': 'signal',
        'event': 'ring',
        'conv': conv,
        'from': from,
        'to': to,
        'call_id': callId,
        if (mode != null) 'mode': mode,
      };

  testWidgets('CallScreen না-খোলা অবস্থাতেই ring → incomingRinging + রিং UI',
      (tester) async {
    await tester.pumpWidget(host());
    await tester.pump(); // CallHost-এর postFrame ওয়্যারিং

    expect(find.byType(CallScreen), findsNothing); // আগের অবস্থা
    chat.emitSignalForTest(ring());
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(calls.phase, CallPhase.incomingRinging);
    expect(calls.convId, 'conv-1');
    expect(calls.peerName, 'user-b');
    // রিং স্ক্রিন অ্যাপ-স্তর থেকেই উঠেছে (ক্যালি যে-পাতায়ই থাকুক)
    expect(find.byType(CallScreen), findsOneWidget);
    expect(find.text('ধরুন'), findsOneWidget);
  });

  // টাস্ক #৯৫ (ভিডিও দেখায় না — অর্ধ ১): `CallHost` ইনকামিং ডাকে `mode` দেখত
  // না, তাই **ভিডিও ডাক ধরলেও অডিও-স্ক্রিনে** পৌঁছাত — সেখানে কোনো
  // `RTCVideoView` নেই, ফলে কথা শোনা যেত কিন্তু ছবি দেখাত না।
  testWidgets('ভিডিও রিং → VideoCallScreen ওঠে (অডিও স্ক্রিনে নয়) (#৯৫)',
      (tester) async {
    await tester.pumpWidget(host());
    await tester.pump();

    chat.emitSignalForTest(ring(mode: 'video'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(calls.phase, CallPhase.incomingRinging);
    expect(calls.machine.isVideo, isTrue, reason: 'ring-এর mode যন্ত্রে বসেনি');
    expect(find.byType(VideoCallScreen), findsOneWidget);
    expect(find.byType(CallScreen), findsNothing);
    // এই লেখাটি ভিডিও-স্ক্রিনে দুই জায়গায় আসে (হেডারের স্ট্যাটাস + কালো
    // ব্যাকগ্রাউন্ডের প্লেসহোল্ডার), তাই `findsWidgets` — দাবিটি স্ক্রিন-ধরনে,
    // সেটি উপরে-ই মেপেছি
    expect(find.text('📹 ভিডিও কল incoming'), findsWidgets);
  });

  testWidgets('অডিও রিং (mode বাদে/অন্য মান) → আগের মতোই CallScreen',
      (tester) async {
    await tester.pumpWidget(host());
    await tester.pump();

    chat.emitSignalForTest(ring(mode: 'audio'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(CallScreen), findsOneWidget);
    expect(find.byType(VideoCallScreen), findsNothing);
  });

  testWidgets('নিজের রিলে-করা সিগন্যাল উপেক্ষা — meId provider থেকে বসে',
      (tester) async {
    await tester.pumpWidget(host());
    await tester.pump();

    chat.setMeIdForTest('user-a');
    await tester.pump();
    expect(calls.meId, 'user-a', reason: 'CallHost-এ meId বসেনি');

    chat.emitSignalForTest(ring(from: 'user-a')); // নিজের থেকে এসেছে বলে বাতিল
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls.phase, CallPhase.idle);
    expect(find.byType(CallScreen), findsNothing);
  });

  testWidgets('গন্তব্য অফলাইন → সার্ভারের undelivered নোটিশ বাংলায় দেখায়',
      (tester) async {
    await tester.pumpWidget(host());
    await tester.pump();

    calls.machine.startOutgoing('call-1', 'user-b', DateTime.now());
    chat.emitSignalForTest({
      'type': 'signal',
      'event': 'undelivered',
      'conv': 'conv-1',
      'call_id': 'call-1',
      'to': 'user-b',
    });
    await tester.pump();

    expect(calls.lastError, contains('কল পৌঁছায়নি'));
    expect(calls.phase, CallPhase.outgoingRinging,
        reason: 'নোটিশ শুধু কারণ বলে — রিং টাইমআউটই কল থামায়');
  });

  testWidgets('ব্যস্ত থাকলে নতুন ডাক busy পায় (দুইটি রিং স্ক্রিন ওঠে না)',
      (tester) async {
    await tester.pumpWidget(host());
    await tester.pump();

    chat.emitSignalForTest(ring(callId: 'call-1'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    chat.emitSignalForTest(ring(callId: 'call-2', conv: 'conv-2'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(calls.machine.callId, 'call-1', reason: 'দ্বিতীয় ডাক যন্ত্রে ঢোকেনি');
    expect(find.byType(CallScreen), findsOneWidget);
  });
  testWidgets('অ্যাপ সামনে ইনকামিং রিং → নেটিভ টোন চলে, ওপাশ কাটলে থামে (#৮২)',
      (tester) async {
    // নেটিভ চ্যানেল মক: `ringStart`/`ringStop` কতবার হলো সেটাই এখানে প্রমাণ
    const guard = MethodChannel('jamiatussunnah_apps/gallery');
    final seen = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(guard, (call) async {
      if (call.method == 'ringStart' || call.method == 'ringStop') {
        seen.add(call.method);
      }
      return true;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance
        .defaultBinaryMessenger
        .setMockMethodCallHandler(guard, null));

    await tester.pumpWidget(host());
    await tester.pump();
    expect(seen, isNot(contains('ringStart'))); // কল নেই → টোন নেই

    chat.emitSignalForTest(ring());
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls.phase, CallPhase.incomingRinging);
    expect(seen, contains('ringStart'),
        reason: 'অ্যাপ সামনে রিং-এ এখনো টোন না-বাজানোই #৮২-এর অভিযোগ');

    chat.emitSignalForTest(<dynamic, dynamic>{
      'type': 'signal',
      'event': 'hangup',
      'conv': 'conv-1',
      'call_id': 'call-1',
      'from': 'user-b',
      'to': 'user-a',
    });
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls.phase, CallPhase.ended);
    expect(seen, contains('ringStop'), reason: 'কল শেষেও টোন বাজতে থাকলে বিপদ');
  });

  testWidgets('অ্যাপ পেছনে গেলে টোন নয়, নোটিফিকেশন-পথ (দ্বৈত শব্দ এড়াতে)',
      (tester) async {
    const guard = MethodChannel('jamiatussunnah_apps/gallery');
    final seen = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(guard, (call) async {
      if (call.method == 'ringStart' || call.method == 'ringStop') {
        seen.add(call.method);
      }
      return true;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance
        .defaultBinaryMessenger
        .setMockMethodCallHandler(guard, null));

    await tester.pumpWidget(host());
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();

    chat.emitSignalForTest(ring());
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(calls.phase, CallPhase.incomingRinging);
    expect(seen, isNot(contains('ringStart')),
        reason: 'পেছনে থাকলে নোটিফিকেশন চ্যানেল বাজে — দুটোই হলে দ্বৈত শব্দ');
    expect(find.byType(CallScreen), findsNothing);
  });

  // টাস্ক #৯৮: "ভিডিও কল রিসিভের পরও রিংটোন বাজে।"
  // কারণ: CallHost phase বদলালেই টোন থামায়, কিন্তু `accept()`-এ
  // `notifyListeners()` ছিল `_reportState('active')` HTTP-এর **পরে** — দুর্বল
  // নেটে ধরা-অবস্থায়ও রিং বাজত। এখন phase বদলানোর সঙ্গে সঙ্গেই জানানো হয়;
  // এখানে সেই চুক্তিটি (নেটওয়ার্ক ছাড়াই) মাপা হচ্ছে।
  testWidgets('ধরা-মুহূর্তে রিংটোন সঙ্গে সঙ্গে বন্ধ — অডিও ও ভিডিও (#৯৮)',
      (tester) async {
    const guard = MethodChannel('jamiatussunnah_apps/gallery');
    final seen = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(guard, (call) async {
      if (call.method == 'ringStart' || call.method == 'ringStop') {
        seen.add(call.method);
      }
      return true;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance
        .defaultBinaryMessenger
        .setMockMethodCallHandler(guard, null));

    for (final mode in ['audio', 'video']) {
      // আগের গাছ পুরো সরিয়ে নিই — provider নতুন CallService পাবে
      await tester.pumpWidget(const SizedBox());
      final c = _InstantAcceptCalls(settings: SyncSettings.load(prefs));
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<ChatProvider>.value(value: chat),
          ChangeNotifierProvider<CallService>.value(value: c),
        ],
        child: CallHost(
          child: MaterialApp(
              navigatorKey: rootNavigatorKey,
              home: const Scaffold(body: Text('মূল পাতা'))),
        ),
      ));
      await tester.pump();

      chat.emitSignalForTest(ring(callId: 'call-$mode', mode: mode));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(c.phase, CallPhase.incomingRinging, reason: mode);
      expect(seen, contains('ringStart'), reason: '$mode — রিং শুরু হয়নি');

      await c.accept(); // ব্যবহারকারী «ধরুন» চেপেছেন
      await tester.pump();
      expect(c.phase, CallPhase.active, reason: '$mode — ধরা পড়েনি');
      expect(seen.last, 'ringStop',
          reason: '$mode — কল ধরা-অবস্থাতেও রিংটোন বাজছে (#৯৮)');
    }
  });

  testWidgets('#৮৯ বেকার + পুলিং-ট্রান্সপোর্ট → সিগন্যাল-টান নিজে থেকেই চলে',
      (tester) async {
    // লগ-ইন করা সেটিংস + নকল API (নেট-অনুমতি ছাড়াই টান রেকর্ড হয়)
    SharedPreferences.setMockInitialValues({'sync.token': 'TESTTOKEN'});
    final p = await SharedPreferences.getInstance();
    final c2 = ChatProvider(prefs: p);
    final calls2 = CallService(settings: SyncSettings.load(p), api: FakeApi())
      ..meId = 'user-a';

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<ChatProvider>.value(value: c2),
        ChangeNotifierProvider<CallService>.value(value: calls2),
      ],
      child: CallHost(
        child: MaterialApp(
            navigatorKey: rootNavigatorKey,
            home: const Scaffold(body: Text('মূল পাতা'))),
      ),
    ));
    await tester.pump();

    // ১) ws-ট্রান্সপোর্ট (এখানে এখনো কিছুই বাঁধা নয়) → টান নেই
    expect(calls2.signalPolling, isFalse,
        reason: 'পুলিং-সোর্স না-লাগা অবস্থায় কোনো টান চলবে না');

    // ২) ট্রান্সপোর্ট পুলিং-এ নামল → বেকার অবস্থাতেই ৬ সে. টান শুরু (+৮১-এ এটি
    //    `isInCall()`-এর ভেতরে সীমাবদ্ধ ছিল, তাই বেকার ফোন ডাকই শুনত না)
    c2.attachPollingForTest(PollingMessageSource());
    await tester.pump();
    expect(calls2.signalPolling, isTrue);
    expect(calls2.signalPollInterval, const Duration(seconds: 6));

    // ৩) স্ক্রিন অফ → বিরল টান (১৫ সে.), টাইমার বদলায় না-তালার ভয় নেই
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(calls2.signalPollInterval, const Duration(seconds: 15));

    // ৪) ডাক এলে ( পুলিং-পথেই আসুক) ৫ সে.-তে ফেরে — দেরি করলে কল ভাঙে
    c2.emitSignalForTest(ring(callId: 'call-9', to: 'user-a'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls2.phase, CallPhase.incomingRinging);
    expect(calls2.signalPollInterval, const Duration(seconds: 5));

    // ৫) পুলিং-সোর্স সরিয়ে ws ফিরলে টান বন্ধ (অতিরিক্ত রিকোয়েস্ট নয়)
    c2.attachPollingForTest(PollingMessageSource());
    c2.detachTransportForTest();
    await tester.pump();
    expect(calls2.signalPolling, isFalse);
  });
}

/// #৯৮-এর চুক্তি: প্রোডাকশন `accept()`-ও `machine.accept(...)`-এর **পরেই**
/// `notifyListeners()` ডাকে (মিডিয়া-অংশের আগে)। এখানে WebRTC/নেটওয়ার্ক
/// ছাড়াই ঠিক সেই ক্রমটুকু করা হচ্ছে, যাতে CallHost-এর টোন-বন্ধ প্রতিক্রিয়া
/// আলাদাভাবে মাপা যায়।
class _InstantAcceptCalls extends CallService {
  _InstantAcceptCalls({required super.settings});

  @override
  Future<void> accept() async {
    if (machine.phase != CallPhase.incomingRinging) return;
    machine.accept(DateTime.now());
    notifyListeners();
  }
}
