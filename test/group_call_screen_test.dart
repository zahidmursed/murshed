/// P৯ গ্রুপ কলের **UI ও রুটিং** পরীক্ষা (GroupCallScreen + CallHost)।
///
/// প্রমাণ হয় যা কোড-রিভিউতে বোঝা যায় না:
///  * গ্রুপ রিং এলে `CallScreen`-এর বদলে `GroupCallScreen` ওঠে (CallHost-এর
///    শাখা-সিদ্ধান্ত), আর **১-to-১ রিং আগের মতোই** `CallScreen` তোলে
///  * অ্যাপ-স্তরের ওয়ারিং: কোনো স্ক্রিন খোলা না-থাকলেও ডাক ধরা পড়ে (P৪-সংস্কার
///    ও P৫-এর নীতি mesh-েও বহাল)
///  * টাইলে প্রতি-ব্যক্তির অবস্থা (রিং/কথায়/ছেড়েছে) ও "ধরুন/অস্বীকার" বোতাম
///  * মাইক আটকালে **স্ক্রিন খোলা থাকে + কারণ দেখায়** (#৮১) — চুপচাপ অস্বীকৃত
///    হওয়া বাগের প্রতিরোধ; `call_peer.php`-এ তখন কিছুই লেখে না
///
/// ⚠️ এখানে **আসল অডিও মাপা হয় না** (প্লাগিন VM-তে চলে না) — ৩+ ফোনে
/// একসাথে কথা/প্রতিধ্বনি/CPU এখনো অ-যাচাই, `PLAN-GROUP-CALL-MESH.md` §৬।
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/call_models.dart';
import 'package:jamiatussunnah_apps/models/chat_models.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/providers/chat_provider.dart';
import 'package:jamiatussunnah_apps/screens/call_screen.dart';
import 'package:jamiatussunnah_apps/screens/group_call_screen.dart';
import 'package:jamiatussunnah_apps/services/call_service.dart';
import 'package:jamiatussunnah_apps/utils/app_nav.dart';
import 'package:jamiatussunnah_apps/widgets/call_host.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'group_fakes.dart';

void main() {
  late SharedPreferences prefs;
  late SyncSettings settings;
  late ChatProvider chat;
  late CallService calls;
  late FakeApi api;
  late FakeSource src;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    settings = SyncSettings.load(prefs)
      ..serverUrl = 'http://127.0.0.1/Jamiatussunnah_apps'
      ..token = 'TESTTOKEN';
    chat = ChatProvider(prefs: prefs);
    api = FakeApi();
    src = FakeSource();
    engines.clear();
    // ফেক ইঞ্জিন/API ছাড়া UI টেস্টে গ্রুপ-লজিক চালানো যায় না (প্লাগিন VM-তে নয়)
    calls = mkGroupService('B', settings, api, src);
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

  Future<void> ringAndSettle(WidgetTester tester,
      {Map<String, dynamic>? frame}) async {
    chat.setMeIdForTest('B');
    await tester.pumpWidget(host());
    await tester.pump(); // CallHost-এর postFrame ওয়্যারিং
    chat.emitSignalForTest(frame ?? groupRing());
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('গ্রুপ রিং → GroupCallScreen (CallScreen নয়), "ধরুন" বোতামসহ',
      (tester) async {
    await ringAndSettle(tester);

    expect(calls.machine.phase, CallPhase.incomingRinging);
    expect(calls.isGroup, isTrue);
    expect(find.byType(GroupCallScreen), findsOneWidget);
    expect(find.byType(CallScreen), findsNothing);
    expect(find.text('ধরুন'), findsOneWidget);
    expect(find.text('অস্বীকার'), findsOneWidget);
    expect(find.textContaining('আপনাকে ডেকেছেন'), findsOneWidget);
  });

  testWidgets('ধরলে নিজের টাইল "কথায় আছে" + call_peer active', (tester) async {
    await ringAndSettle(tester);

    await tester.tap(find.text('ধরুন'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(api.to('call_peer.php').last['state'], 'active');
    expect(calls.machine.phase, CallPhase.active);
    expect(find.text('কথায় আছে'), findsWidgets);
  });

  testWidgets('মাইক আটকালে স্ক্রিন খোলা থাকে + কারণ দেখায় (চুপচাপ অস্বীকার নয়)',
      (tester) async {
    // #৮১: আগের আচরণে `acceptGroup()` ব্যর্থ হলে `declineGroup()` ডাকত →
    // স্ক্রিন পপ, কারণ অদৃশ্য, ওপাশের প্যানেলে শুধু "অস্বীকার" ধরা দিত
    await ringAndSettle(tester);
    calls.denyPermissionsForTest = true;

    await tester.tap(find.text('ধরুন'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(GroupCallScreen), findsOneWidget);
    expect(find.textContaining('আবার চেষ্টা করুন'), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(api.to('call_peer.php'), isEmpty); // 'declined' লেখা হয়নি
    expect(calls.machine.phase, CallPhase.incomingRinging);
  });

  testWidgets('roster → টাইলে বাকিরা; একজন `bye` দিলে শুধু তার টাইল বদলায়',
      (tester) async {
    await ringAndSettle(tester);
    await tester.tap(find.text('ধরুন'));
    await tester.pump(const Duration(milliseconds: 300));

    chat.emitSignalForTest(groupSig('roster', 'A', payload: {
      'peers': ['A', 'C']
    }));
    await tester.pump(const Duration(milliseconds: 300));
    // B (নিজে) + A + C = ৩টি টাইল
    expect(find.byType(Card), findsNWidgets(3));

    chat.emitSignalForTest(groupSig('bye', 'C'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('ছেড়ে দিয়েছে'), findsOneWidget);
    expect(calls.phase, CallPhase.active, reason: 'বাকিদের কল চলতেই থাকবে');
    expect(find.byType(GroupCallScreen), findsOneWidget);
  });

  testWidgets('ডাকিনী ছাড়লে স্ক্রিন বন্ধ (সেশন শেষ)', (tester) async {
    await ringAndSettle(tester);
    await tester.tap(find.text('ধরুন'));
    await tester.pump(const Duration(milliseconds: 300));

    var notified = 0;
    void count() => notified++;
    calls.addListener(count);
    chat.emitSignalForTest(groupSig('bye', 'A'));
    await tester.pump(const Duration(milliseconds: 120));
    calls.removeListener(count);

    expect(notified, greaterThan(0), reason: 'service notify-ই করেনি');
    expect(calls.machine.endReason, CallEndReason.remoteHangup);
    // রুট-পপ অ্যানিমেশন শেষ হতে দিলে স্ক্রিন সত্যিই উঠে যায়
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(calls.phase, CallPhase.ended);
    expect(find.byType(GroupCallScreen), findsNothing);
    expect(find.text('মূল পাতা'), findsOneWidget);
  });

  testWidgets('রিগ্রেশন: গ্রুপ-ফ্ল্যাগ-বিহীন রিং-ে আগের CallScreen-ই ওঠে',
      (tester) async {
    await ringAndSettle(
        tester, frame: groupRing(group: false, invited: const []));

    expect(find.byType(CallScreen), findsOneWidget);
    expect(find.byType(GroupCallScreen), findsNothing);
    expect(calls.isGroup, isFalse);
  });

  testWidgets('outgoing গ্রুপ কলে টাইল "রিং হচ্ছে…" ও ডাকিনীর নিজের টাইল',
      (tester) async {
    chat.setMeIdForTest('A');
    // CallHost/_bootstrap provider-এর meId বসায় — টেস্টেও তাই আগেরটি দরকার
    final a = mkGroupService('A', settings, FakeApi(), FakeSource());
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<ChatProvider>.value(value: chat),
        ChangeNotifierProvider<CallService>.value(value: a),
      ],
      child: const MaterialApp(
        home: GroupCallScreen(
          conversation: ChatConversation(id: 'CONV-1', title: 'টিউটর গ্রুপ'),
          outgoing: true,
          invitees: <String, String>{'B': 'বি', 'C': 'সি'},
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(a.phase, CallPhase.outgoingRinging);
    expect(find.text('রিং হচ্ছে…'), findsNWidgets(2));
    expect(find.textContaining('ডাকা হচ্ছে… · 2 জনের ফোনে'), findsOneWidget);
  });
}
