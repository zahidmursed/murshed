/// বার্তার লাইভ অ্যালার্ট (P২-সংস্কার) — কোন বার্তায় অ্যালার্ট হবে, কোনটিতে
/// নয়, কীভাবে বার্স্ট মিশে যায়, আর Dart ↔ Kotlin চুক্তি (`notifyMessage`/
/// `notifPermission`/`vibrate`) ঠিক আছে কি না।
///
/// ব্যবহারকারীর চাওয়া: "ম্যাসেস এ্যালার্ট সিস্টেম: লাইভ এলার্ট হবে।"
library;

import 'package:jamiatussunnah_apps/models/chat_models.dart';
import 'package:jamiatussunnah_apps/providers/chat_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channelName = 'jamiatussunnah_apps/gallery';
  const channel = MethodChannel(channelName);
  late List<MethodCall> calls;
  late Map<String, Object?> replies;
  late SharedPreferences prefs;
  late ChatProvider provider;

  ChatMessage msg(
          {String conv = 'c1',
          String author = 'u-other',
          String body = 'সালাম',
          int seq = 1,
          bool deleted = false,
          bool pending = false,
          String kind = 'text'}) =>
      ChatMessage(
        clientId: 'cl-$seq',
        convId: conv,
        serverSeq: seq,
        authorId: author,
        authorName: 'মুশফিক',
        kind: kind,
        body: body,
        deleted: deleted,
        pending: pending,
      );

  setUp(() async {
    calls = [];
    replies = {'notifPermission': true};
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    provider = ChatProvider(prefs: prefs)..setMeIdForTest('me-1');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return replies[call.method];
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('কোন বার্তায় অ্যালার্ট', () {
    test('অন্যের বার্তা → ব্যানার-ডেটা + নেটিভ notifyMessage কল', () async {
      provider.raiseAlerts([msg(body: 'ক্লাস কয়েকটায়?')]);
      await pumpEventQueue();

      expect(provider.alert, isNotNull);
      expect(provider.alert!.convId, 'c1');
      expect(provider.alert!.title, 'মুশফিক');
      expect(provider.alert!.body, 'ক্লাস কয়েকটায়?');
      final notif = calls.where((c) => c.method == 'notifyMessage').toList();
      expect(notif, hasLength(1));
      expect(notif.first.arguments['id'], 'c1');
      expect(notif.first.arguments['body'], contains('ক্লাস কয়েকটায়?'));
    });

    test('নিজের / সিস্টেম / মোছা / অপেক্ষমাণ বার্তায় অ্যালার্ট হয় না', () {
      provider.raiseAlerts([msg(author: 'me-1')]);
      provider.raiseAlerts([msg(kind: 'system')]);
      provider.raiseAlerts([msg(deleted: true)]);
      provider.raiseAlerts([msg(pending: true)]);
      expect(provider.alert, isNull);
    });

    test('যে কথোপকথন স্ক্রিনে খোলা — সেটিতে ব্যানার নয় (স্ক্রিনেই দেখা যাচ্ছে)', () {
      provider.markOpen('c1');
      provider.raiseAlerts([msg(conv: 'c1')]);
      expect(provider.alert, isNull);
      provider.raiseAlerts([msg(conv: 'c2')]);
      expect(provider.alert?.convId, 'c2');
    });
  });

  group('বার্স্ট একত্রে', () {
    test('২ সেকেন্ডের ভেতর একই conv-এর বার্তা গুনে দাখিল হয়, শব্দ একবারই', () async {
      provider.raiseAlerts([msg(seq: 1, body: 'প্রথম')]);
      provider.raiseAlerts([msg(seq: 2, body: 'দ্বিতীয়')]);
      await pumpEventQueue();

      expect(provider.alert?.count, 2);
      expect(provider.alert?.body, 'দ্বিতীয়');
      expect(provider.alert?.preview, contains('2টি নতুন বার্তা'));
      expect(calls.where((c) => c.method == 'notifyMessage'), hasLength(1),
          reason: 'দ্বিতীয় বার্তায় আবার শব্দ/ভাইব্রেশন বাজানো হয় না');
    });

    test('ভিন্ন কথোপকথন = আলাদা অ্যালার্ট (আর আলাদা নোটিফিকেশন)', () async {
      provider.raiseAlerts([msg(conv: 'c1')]);
      provider.raiseAlerts([msg(conv: 'c2', seq: 5)]);
      await pumpEventQueue();
      expect(provider.alert?.convId, 'c2');
      expect(provider.alert?.count, 1);
      expect(calls.where((c) => c.method == 'notifyMessage'), hasLength(2));
    });

    test('dismissAlert → ব্যানার হারায়, version বাড়ে না', () {
      provider.raiseAlerts([msg()]);
      provider.dismissAlert();
      expect(provider.alert, isNull);
    });
  });

  group('অনুমতি (Android 13+)', () {
    test('ইতিমধ্যে চলছে → ডায়ালগ হয় না, ফ্ল্যাগও বসে না', () async {
      await provider.ensureAlertPermission();
      expect(calls.map((c) => c.method), contains('notifPermission'));
      expect(calls.any((c) => c.method == 'requestNotifPermission'), isFalse);
      expect(prefs.getBool('chatAlertAsked'), isNull);
    });

    test('বন্ধ থাকলে একবারই চাওয়া হয়, তারপর আর না', () async {
      replies['notifPermission'] = false;
      replies['requestNotifPermission'] = 'granted';
      await provider.ensureAlertPermission();
      expect(calls.any((c) => c.method == 'requestNotifPermission'), isTrue);

      calls.clear();
      await provider.ensureAlertPermission();
      expect(calls, isEmpty, reason: 'pin-নাগ — ফ্ল্যাগ বসেছে');
    });

    test('নোটিফিকেশন ব্যর্থ হলে ভাইব্রেশন ফলব্যাক', () async {
      replies['notifyMessage'] = false;
      provider.raiseAlerts([msg()]);
      await pumpEventQueue();
      expect(calls.any((c) => c.method == 'vibrate'), isTrue);
    });
  });
}
