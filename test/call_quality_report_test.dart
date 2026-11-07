/// টাস্ক #৯০ — কলের গুণমানের **মাপ সার্ভারে পৌঁছায় কি না**।
///
/// আগে মাপ (বিলম্ব/জিটার/হারানো) কেবল কল-স্ক্রিনে দেখাত, `sampleQuality()`
/// কখনো POST করত না; একমাত্র লেখা-পথ ছিল `hangup()`-এর ট্যাপ। ফলে অ্যাডমিন
/// প্যানেলের মিটার সর্বদা ফাঁকা (মাপা: `call_sessions.avg_rtt_ms` ৯৮/৯৮ NULL)
/// — আর "কথা স্লো/ভাঙে" রিপোর্ট প্রমাণ করার কোনো সংখ্যা-উৎসই ছিল না।
///
/// এখানে যাচাই হয় (plugin-স্পর্শ ফেক, বাকি সব আসল কোড):
///  ১) কল-চলা অবস্থায় মাপ `call_state.php`-এ যায় (`state:'active'`, তিন সংখ্যা)
///  ২) ছন্দ ৫ সেকেন্ড — প্রতি-নমুনায় পোস্ট নয় (থ্রোটল)
///  ৩) কল **ধরা হয়নি** এমন অবস্থায় পোস্ট নয় — নাহলে মাপ-পোস্ট রাজ্য-বদল
///     (`connected_at`) বসিয়ে দিত
///  ৪) শেষ-পথগুলোতে (১-to-১ অস্বীকার, গ্রুপে ডাকিনীর ছাড়া) শেষ মাপটি থাকে
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/call_models.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/services/call_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'group_fakes.dart';

late SyncSettings _settings;
final DateTime _t0 = DateTime(2026, 11, 7, 5, 30);

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    _settings = SyncSettings.load(prefs)
      ..serverUrl = 'http://127.0.0.1/Jamiatussunnah_apps'
      ..token = 'TESTTOKEN';
  });

  setUp(() => engines.clear());

  /// B: গ্রুপ ডাক → ধরা → `roster` (লিংক খোলে) → নমুনা-যোগ্য অবস্থা।
  /// লিংক-খোলা অবস্থায় `sampleGroupQuality()` আসল পথেই চলে (ফেক ইঞ্জিন
  /// প্রতি লিংকে rtt ৪২ / জিটার ৭ / হারানো ১ দেয়)।
  Future<CallService> joinedGroup(FakeApi api, FakeSource src,
      DateTime Function() clock) async {
    final b = mkGroupService('B', _settings, api, src)
      ..qualityClockForTest = clock;
    await b.handleSignal(groupRing());
    await b.acceptGroup();
    src.out.clear();
    await b.handleSignal(groupSig('roster', 'A', payload: {
      'peers': ['A', 'C']
    }));
    api.posts.clear();
    return b;
  }

  group('মাপ সার্ভারে পৌঁছানো', () {
    test('কল চলাকালীন নমুনা `call_state.php`-এ যায় (state:active)', () async {
      final api = FakeApi();
      final b = await joinedGroup(api, FakeSource(), () => _t0);
      expect(b.machine.phase, CallPhase.active);

      await b.sampleGroupQuality();

      final posts = api.to('call_state.php');
      expect(posts, hasLength(1));
      expect(posts.first['state'], 'active');
      expect(posts.first['call_id'], 'CALL-1');
      expect(posts.first['avg_rtt_ms'], 42, reason: 'দুই লিংকের সবচেয়ে খারাপটি');
      expect(posts.first['max_jitter_ms'], 7);
      expect(posts.first['packet_loss'], 2, reason: 'প্রতি লিংকে ১ → যোগ ২');
    });

    test('৫ সেকেন্ডের মধ্যে দ্বিতীয় নমুনা পোস্ট করে না; পেরোলে করে', () async {
      final api = FakeApi();
      var now = _t0;
      final b = await joinedGroup(api, FakeSource(), () => now);

      await b.sampleGroupQuality(); // প্রথম → পোস্ট
      await b.sampleGroupQuality(); // ০ সে. পরে → থ্রোটলে আটকায়
      await b.sampleGroupQuality();
      expect(api.to('call_state.php'), hasLength(1),
          reason: 'প্রতি-২-সেকেন্ডের নমুনা প্রতি-পোস্ট হলে ১ ঘণ্টায় ১৮০০টি');

      now = _t0.add(const Duration(seconds: 6));
      await b.sampleGroupQuality();
      expect(api.to('call_state.php'), hasLength(2));
    });

    test('কল ধরা-না-হওয়া অবস্থায় পোস্ট নয় (মাপ-পোস্ট রাজ্য-বদল হতে পারে না)',
        () async {
      final api = FakeApi();
      final src = FakeSource();
      final b = mkGroupService('B', _settings, api, src)
        ..qualityClockForTest = () => _t0;
      await b.handleSignal(groupRing()); // এখনো incomingRinging
      await b.handleSignal(groupSig('roster', 'A', payload: {
        'peers': ['A']
      })); // লিংক খোলে, তবু ধরা হয়নি
      api.posts.clear();

      await b.sampleGroupQuality();

      expect(b.quality, isNotNull, reason: 'মাপ তোলা হয়েছে');
      expect(b.machine.phase, CallPhase.incomingRinging);
      expect(api.to('call_state.php'), isEmpty,
          reason: '`active` না-ধরা অবস্থায় পাঠালে সার্ভার connected_at বসাত');
    });

    test('মাপ না-থাকলে কোনো পোস্ট হয় না (ফাঁকা সংখ্যা পাঠানো অর্থহীন)',
        () async {
      final api = FakeApi();
      // লিংকই খোলা নয় → `sampleGroupQuality()` নমুনার আগেই ফেরে
      final c = mkGroupService('C', _settings, api, FakeSource())
        ..qualityClockForTest = () => _t0;
      await c.handleSignal(groupRing());
      api.posts.clear();

      await c.sampleGroupQuality();

      expect(c.quality, isNull);
      expect(api.to('call_state.php'), isEmpty);
    });
  });

  group('শেষ-পথে মাপ সংযুক্ত', () {
    test('১-to-১ অস্বীকারের লেখায়ও শেষ মাপ থাকে', () async {
      final api = FakeApi();
      final b = CallService(settings: _settings, api: api)
        ..meId = 'B'
        ..skipPermissions = true;
      b.attachSource(FakeSource());
      await b.handleSignal(groupRing(group: false));
      expect(b.machine.phase, CallPhase.incomingRinging);

      b.quality = CallQuality(
          roundTripMs: 210, jitterMs: 15, packetsLost: 3, at: _t0);
      await b.decline();

      final posts = api.to('call_state.php');
      expect(posts, hasLength(1));
      expect(posts.first['state'], 'declined');
      expect(posts.first['avg_rtt_ms'], 210);
      expect(posts.first['max_jitter_ms'], 15);
      expect(posts.first['packet_loss'], 3);
    });

    test('গ্রুপে ডাকিনী ছাড়লে `ended`-লেখায়ও শেষ মাপ থাকে', () async {
      final api = FakeApi();
      final a = mkGroupService('A', _settings, api, FakeSource());
      await a.startGroup('CONV-1', {'B': 'বি'});

      a.quality = CallQuality(roundTripMs: 95, jitterMs: 6, packetsLost: 1, at: _t0);
      await a.leaveGroup();

      final ended = api.to('call_state.php');
      expect(ended, hasLength(1));
      expect(ended.first['state'], 'ended');
      expect(ended.first['end_reason'], 'hangup');
      expect(ended.first['avg_rtt_ms'], 95);
    });

    test('ডাকিনী নন এমন অংশগ্রহণকারী ছাড়লে সেশন-লেখা হয় না (পুরোনো নিয়ম)',
        () async {
      final api = FakeApi();
      final b = await joinedGroup(api, FakeSource(), () => _t0);
      b.quality = CallQuality(roundTripMs: 60, at: _t0);

      await b.leaveGroup();

      expect(api.to('call_peer.php').last['state'], 'left');
      expect(api.to('call_state.php'), isEmpty,
          reason: 'গ্রুপে `call_state.php`-এ `ended` পাঠালে বাকিদের কথা ভাঙত');
    });
  });
}
