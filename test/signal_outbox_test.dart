/// `SignalOutbox` — ws-বিহীন (পুলিং) অবস্থায় কল-সিগন্যাল পাঠানোর পথ (টাস্ক #৮৮)।
///
/// **এই ফাইল যা প্রমাণ করে:**
///  1. `bodyOf()` ফ্রেমের reserve-করা চাবি (`type`/`conv`/`to`/`call_id`/`event`/
///     `from`) বাদ দিয়ে বাকি সব `extra`-তে রাখে — সার্ভার `from`/`conv` নিজে
///     সিদ্ধান্ত নেয় (ক্লায়েন্ট- দেওয়া মান বিশ্বাস নয়)।
///  2. **ক্রম অটুট**: offer → answer → ice উল্টোক্রমে পৌঁছালে WebRTC ভাঙে, তাই
///     একবারে একটিই পাঠায়।
///  3. ব্যর্থতা (retry) লাইন মুছে ফেলে না, ক্রমও ভাঙে না।
///  4. সার্ভার-প্রত্যাখ্যান (4xx → `dropped`) চিরতরে সরিয়ে দেয় — না-হলে একটা
///     ভুল সারি পুরো কিউ আটকে বসে থাকত।
///  5. মেয়াদ: `ice` ১০ সে./বাকি ৩০ সে. পর পুরোনো হলে ফেলে দেয় (দেরি-করা
///     ক্যান্ডিডেট অকেজো, পুরোনো `ring` দেরিতে বাজলে ভুল-সময়ের ডাক)।
///  6. লাইন-সীমা ভরলে **আগের `ice`** মোছে, `ring`/`hangup`/`cancel` শেষে ফেলে।
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/services/chat_service.dart';
import 'package:jamiatussunnah_apps/services/call_service.dart';
import 'package:jamiatussunnah_apps/services/signal_outbox.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'group_fakes.dart';

Map<String, dynamic> frame(String event,
        {String callId = 'C1', String to = 'B', String from = 'A',
         String conv = 'conv-1', Map<String, dynamic>? extra}) =>
    <String, dynamic>{
      'type': 'signal',
      'event': event,
      'call_id': callId,
      'to': to,
      'from': from,
      'conv': conv,
      ...?extra,
    };

void main() {
  group('bodyOf', () {
    test('reserve-করা চাবি বাদে বাকি সব extra-তে যায়', () {
      final b = SignalOutbox.bodyOf(frame('ring', extra: {'mode': 'video'}));
      expect(b['event'], 'ring');
      expect(b['to'], 'B');
      expect(b['call_id'], 'C1');
      expect(b['extra'], {'mode': 'video'},
          reason: 'mode ফ্রেমের এক্সট্রা — সার্ভার এটি মার্জ করে ws-ফ্রেম বানায়');
      expect(b.containsKey('from'), isFalse,
          reason: 'from সার্ভার-নির্ধারিত (actor); ক্লায়েন্ট-মান যাবে না');
      expect((b['extra'] as Map).containsKey('conv'), isFalse);
      expect((b['extra'] as Map).containsKey('type'), isFalse);
    });

    test('payload-সহ offer/ice ঠিকঠাক নেস্টেড থাকে', () {
      final b = SignalOutbox.bodyOf(
          frame('offer', extra: {'payload': {'sdp': 'v=0', 'type': 'offer'}}));
      expect(((b['extra'] as Map)['payload'] as Map)['sdp'], 'v=0');
    });

    test('এক্সট্রা না-থাকলে extra চাবিটাই বসে না', () {
      final b = SignalOutbox.bodyOf(frame('hangup'));
      expect(b.containsKey('extra'), isFalse);
    });
  });

  group('enqueue', () {
    test('signal নয় এমন ফ্রেম (typing/ping) উপেক্ষা', () async {
      final sent = <Map<String, dynamic>>[];
      final ob = SignalOutbox(sender: (b) async {
        sent.add(b);
        return SignalResult.sent;
      });
      ob.enqueue({'type': 'typing', 'conv': 'x'});
      ob.enqueue({'type': 'ping'});
      await ob.schedule();
      expect(sent, isEmpty);
      expect(ob.pending, 0);
    });

    test('call_id/to/event খালি হলে কিউতে ঢোকে না', () async {
      final ob = SignalOutbox(sender: (b) async => SignalResult.sent);
      ob.enqueue(frame('ring', callId: ''));
      ob.enqueue(frame('ring', to: ''));
      ob.enqueue(<String, dynamic>{'type': 'signal', 'call_id': 'C1', 'to': 'B'});
      expect(ob.pending, 0);
    });
  });

  group('drain', () {
    test('ক্রম ধরে রাখে (ring → offer → answer → ice)', () async {
      final order = <String>[];
      final ob = SignalOutbox(
        sender: (b) async {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          order.add(b['event'] as String);
          return SignalResult.sent;
        },
        retryEvery: const Duration(milliseconds: 20),
      );
      ob.enqueue(frame('ring', extra: {'mode': 'audio'}));
      ob.enqueue(frame('offer', extra: {'payload': {'sdp': 'x'}}));
      ob.enqueue(frame('answer', extra: {'payload': {'sdp': 'y'}}));
      ob.enqueue(frame('ice', extra: {'payload': {'candidate': 'c1'}}));
      await ob.schedule();
      expect(order, ['ring', 'offer', 'answer', 'ice']);
      expect(ob.sent, 4);
      expect(ob.pending, 0);
    });

    test('retry: প্রথম বার ব্যর্থ → দ্বিতীয় বার একই লাইন, ক্রম ঠিক থাকে', () async {
      final seen = <String>[];
      var first = true;
      final ob = SignalOutbox(
        sender: (b) async {
          final ev = b['event'] as String;
          seen.add(ev);
          if (ev == 'offer' && first) {
            first = false;
            return SignalResult.retry;
          }
          return SignalResult.sent;
        },
        retryEvery: const Duration(milliseconds: 10),
      );
      ob.enqueue(frame('ring'));
      ob.enqueue(frame('offer'));
      ob.enqueue(frame('ice'));
      await ob.schedule();               // offer-এ থামে (ক্রম ভাঙে না)
      expect(seen, ['ring', 'offer']);
      expect(ob.pending, 2, reason: 'offer + ice বাকি');
      expect(ob.failed, 1);

      await Future<void>.delayed(const Duration(milliseconds: 40));
      await ob.schedule();               // রিট্রাই-পর
      expect(seen, ['ring', 'offer', 'offer', 'ice'],
          reason: 'ice কখনো offer-এর আগে যায়নি');
      expect(ob.pending, 0);
    });

    test('4xx প্রত্যাখ্যান = লাইন সরে যায়, পেছনেরটা চলে (আটকে যায় না)', () async {
      final seen = <String>[];
      final ob = SignalOutbox(sender: (b) async {
        final ev = b['event'] as String;
        seen.add(ev);
        return ev == 'ring' ? SignalResult.dropped : SignalResult.sent;
      }, retryEvery: const Duration(milliseconds: 10));
      ob.enqueue(frame('ring'));
      ob.enqueue(frame('hangup'));
      await ob.schedule();
      expect(seen, ['ring', 'hangup']);
      expect(ob.dropped, 1);
      expect(ob.sent, 1);
      expect(ob.pending, 0);
    });

    test('মেয়াদ-উত্তীর্ণ ice ফেলে দেয়, তাজা hangup রাখে', () async {
      // আটকে থাকা ICE: নেট ভাঙা অবস্থায় কিউতে পড়ে থাকে, ১০ সেকেন্ড পর
      // অকেজো — তখন সেটি ফেলে দিয়ে নতুন `hangup` পাঠানো হয়
      var t = DateTime(2026, 11, 7, 10, 0, 0);
      final seen = <String>[];
      var netUp = false;
      final ob = SignalOutbox(
        sender: (b) async {
          seen.add(b['event'] as String);
          return netUp ? SignalResult.sent : SignalResult.retry;
        },
        clock: () => t,
        retryEvery: const Duration(milliseconds: 5),
      );
      ob.enqueue(frame('ice'));
      await ob.schedule();
      expect(ob.pending, 1, reason: 'নেট ভাঙা — ICE কিউতে আটকে আছে');

      t = t.add(const Duration(seconds: 11)); // iceTtl = ১০ সে. পার
      netUp = true;
      ob.enqueue(frame('hangup'));
      await ob.schedule();
      expect(seen, ['ice', 'hangup'],
          reason: 'ICE-এর চেষ্টা হয়েছিল, কিন্তু কখনো পাঠানো হয়নি');
      expect(ob.dropped, 1);
      expect(ob.sent, 1);
      expect(ob.pending, 0);
    });

    test('সেন্ডার এক্সপেশন ফেললেও কিউ ভাঙে না (retry হিসেবে ধরা হয়)', () async {
      var n = 0;
      final ob = SignalOutbox(sender: (b) async {
        n++;
        if (n == 1) throw Exception('নেট ভাঙা');
        return SignalResult.sent;
      }, retryEvery: const Duration(milliseconds: 10));
      ob.enqueue(frame('cancel'));
      await ob.schedule();
      expect(ob.pending, 1);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await ob.schedule();
      expect(ob.pending, 0);
      expect(ob.sent, 1);
    });

    test('লাইন-সীমা ভরলে আগে `ice` সরে, `ring`/`hangup` শেষে ফেলে', () async {
      final ob = SignalOutbox(
        // কেউই বের হতে পারছে না (নেট ভাঙা) → কিউ ফুল, এভিকশন দেখা যায়
        sender: (b) async => SignalResult.retry,
        maxPending: 4,
        retryEvery: const Duration(seconds: 30), // এই রানে আর চেষ্টা হবে না
      );
      ob.enqueue(frame('ring'));
      ob.enqueue(frame('ice', callId: 'C1'));
      ob.enqueue(frame('ice', callId: 'C2'));
      ob.enqueue(frame('offer'));
      ob.enqueue(frame('hangup')); // ৫ম লাইন → জায়গা দরকার
      expect(ob.pending, 4);
      expect(ob.dropped, 1, reason: 'সবচেয়ে পুরোনো ICE সরেছে');

      // ICE না-থাকলে `ice`-এর বাইরের অ-সংবেদনশীল লাইন সরে (ring/hangup অক্ষুণ্ণ)
      final ob2 = SignalOutbox(
          sender: (b) async => SignalResult.retry,
          maxPending: 3,
          retryEvery: const Duration(seconds: 30));
      ob2.enqueue(frame('ring'));
      ob2.enqueue(frame('answer'));
      ob2.enqueue(frame('hangup'));
      ob2.enqueue(frame('bye'));
      expect(ob2.dropped, 1);
      expect(ob2.pending, 3);
    });
  });

  group('CallService-জোড়া (টাস্ক #৮৮-এর ওয়্যারিং)', () {
    late SyncSettings settings;
    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      settings = SyncSettings.load(prefs)
        ..serverUrl = 'http://127.0.0.1/Jamiatussunnah_apps'
        ..token = 'TESTTOKEN';
    });

    test('পোলিং-সোর্স লাগালে ring `call_signal_send.php`-এ পোস্ট হয়', () async {
      final api = FakeApi();
      final calls = CallService(settings: settings, api: api)
        ..meId = 'A'
        ..skipPermissions = true;
      final src = PollingMessageSource(
          interval: const Duration(milliseconds: 300)); // টাইমার না-চালানো
      calls.attachSource(src);

      calls.convId = 'conv-1';
      calls.sendSignalForTest(frame('ring', extra: {'mode': 'audio'}));
      await Future<void>.delayed(const Duration(milliseconds: 60));

      final posts = api.to('call_signal_send.php');
      expect(posts, hasLength(1));
      expect(posts.single['event'], 'ring');
      expect(posts.single['to'], 'B');
      expect((posts.single['extra'] as Map)['mode'], 'audio');
      expect(calls.pendingSignals, 0);
    });

    test('ws-সোর্সে কোনো HTTP পোস্ট হয় না (আগের পথই চলতে থাকে)', () async {
      final api = FakeApi();
      final calls = CallService(settings: settings, api: api)
        ..meId = 'A'
        ..skipPermissions = true;
      final ws = FakeSource();
      calls.attachSource(ws);
      calls.convId = 'conv-1';
      calls.sendSignalForTest(frame('ring'));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(api.to('call_signal_send.php'), isEmpty,
          reason: 'ws-তে সিগন্যাল গেলে HTTP-পথ ছোঁয়া উচিত নয়');
      expect(ws.out, hasLength(1));
    });
  });
}
