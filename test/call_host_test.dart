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
import 'package:jamiatussunnah_apps/services/call_service.dart';
import 'package:jamiatussunnah_apps/utils/app_nav.dart';
import 'package:jamiatussunnah_apps/widgets/call_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    String callId = 'call-1', String to = 'user-a'}) =>
      {
        'type': 'signal',
        'event': 'ring',
        'conv': conv,
        'from': from,
        'to': to,
        'call_id': callId,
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
}
