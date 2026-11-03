/// P৯ গ্রুপ কল (mesh ≤৪) — **সার্ভিস-স্তরের রাজ্য ও সিগন্যাল-ক্রম** পরীক্ষা।
///
/// `flutter test`-এ `flutter_webrtc` চলে না, তাই ইঞ্জিন/API/ট্রান্সপোর্ট ফেক
/// (`group_fakes.dart`) — যাচাই হয় ঠিক সেই জিনিসগুলো যা ফোনে দেখা কঠিন:
/// offer/answer-এর **ক্রম**, রিমোট SDP-এর আগে-আসা ICE **মুলতুবি→ফ্লাশ**,
/// পরিচয়-করিয়ে-দেওয়া (`roster`), এক পিয়ার ছাড়লে বাকিদের কল টিকে থাকা,
/// ডাকিনী ছাড়লে সেশন শেষ, আর **গ্রুপে `call_state.php`-এ `ended`/`missed`
/// না-পাঠানো** (পাঠালে বাকিদের কথা ভাঙত — সার্ভারের G13b/G15-এর
/// ক্লায়েন্ট-প্রতিরূপ)।
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/call_models.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/services/call_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'group_fakes.dart';

late SyncSettings _settings;

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    _settings = SyncSettings.load(prefs)
      ..serverUrl = 'http://127.0.0.1/Jamiatussunnah_apps'
      ..token = 'TESTTOKEN';
  });

  setUp(() => engines.clear());

  CallService mk(String me, FakeApi api, FakeSource src) =>
      mkGroupService(me, _settings, api, src);

  group('ডাকিনী (creator)', () {
    test('startGroup → call_create-এ callee_user_ids + প্রত্যেককে group ring',
        () async {
      final api = FakeApi();
      final src = FakeSource();
      final a = mk('A', api, src);

      final ok = await a.startGroup('CONV-1', {'B': 'বি', 'C': 'সি'});
      expect(ok, isTrue);

      final created = api.to('call_create.php');
      expect(created, hasLength(1));
      expect((created.first['callee_user_ids'] as List).toSet(), {'B', 'C'});
      expect(a.machine.phase, CallPhase.outgoingRinging);
      expect(a.machine.peers['A']!.state, PeerState.active);
      expect(a.machine.peers['B']!.state, PeerState.ringing);
      expect(a.machine.isGroup, isTrue);

      final rings = src.out.where((m) => m['event'] == 'ring').toList();
      expect(rings, hasLength(2));
      expect(rings.map((r) => r['to']).toSet(), {'B', 'C'});
      // গ্রুপ-রিং-ে group ফ্ল্যাগ + আমন্ত্রিতদের তালিকা থাকতে হবে (ক্যালি
      // "আর কে আছেন" দেখাতে এটিই ব্যবহার করে)
      expect(rings.first['group'], 1);
      expect((rings.first['invited'] as List).toSet(), {'B', 'C'});
    });

    test('ডাকিনীসহ ৫ জন → অ্যাপ-পক্ষেই থেমে যায় (সার্ভারের CALL_FULL-এর আগে)',
        () async {
      final api = FakeApi();
      final a = mk('A', api, FakeSource());
      final ok =
          await a.startGroup('CONV-1', {'B': 'বি', 'C': 'সি', 'D': 'ডি', 'E': 'ই'});
      expect(ok, isFalse);
      expect(api.posts, isEmpty); // সার্ভারে কিছুই লেখা হলো না
      expect(a.machine.phase, CallPhase.idle);
    });

    test('নিজের পরিচয় না-জানলে ডাকে না (peer-গণনা ভুল হতো)', () async {
      final api = FakeApi();
      final s = CallService(settings: _settings, api: api)
        ..skipPermissions = true;
      s.attachSource(FakeSource());
      s.peerEngineFactory = (p, l, v) => FakeEngine(p);
      final ok = await s.startGroup('CONV-1', {'B': 'বি'});
      expect(ok, isFalse);
      expect(api.posts, isEmpty);
    });

    test('accept পেলে roster পাঠায় (যোগদানকারী বাদে active-দের)', () async {
      final src = FakeSource();
      final a = mk('A', FakeApi(), src);
      await a.startGroup('CONV-1', {'B': 'বি', 'C': 'সি'});
      src.out.clear();

      await a.handleSignal(groupSig('accept', 'B'));
      final roster = src.out.firstWhere((m) => m['event'] == 'roster');
      expect(roster['to'], 'B');
      // roster-এ ডাকিনীও নিজেকে লেখে — নাহলে B কেবল C-র সঙ্গে যুক্ত হতো
      expect(((roster['payload'] as Map)['peers'] as List), contains('A'));
      expect(a.machine.peers['B']!.state, PeerState.active);
    });
  });

  group('আমন্ত্রিত (callee) পক্ষ', () {
    test('group ring → incomingRinging, ডাকিনী active, বাকিরা ringing', () async {
      final b = mk('B', FakeApi(), FakeSource());
      await b.handleSignal(groupRing());
      expect(b.machine.phase, CallPhase.incomingRinging);
      expect(b.creatorId, 'A');
      expect(b.machine.peers['A']!.state, PeerState.active);
      expect(b.machine.peers['B']!.state, PeerState.ringing);
      expect(b.machine.peers['C']!.state, PeerState.ringing);
      expect(b.machine.isGroup, isTrue);
    });

    test('ধরলে call_peer active + ডাকিনীকে accept (call_state নয়)', () async {
      final api = FakeApi();
      final src = FakeSource();
      final b = mk('B', api, src);
      await b.handleSignal(groupRing());
      src.out.clear();

      await b.acceptGroup();
      final peer = api.to('call_peer.php');
      expect(peer, hasLength(1));
      expect(peer.first['state'], 'active');
      expect(api.to('call_state.php'), isEmpty); // পুরো সেশন নড়াচ্ছে না
      expect(b.machine.phase, CallPhase.active);
      expect(b.machine.peers['B']!.state, PeerState.active);
      expect(src.out.firstWhere((m) => m['event'] == 'accept')['to'], 'A');
    });

    test('অস্বীকার → call_peer declined + decline সিগন্যাল, কল শেষ', () async {
      final api = FakeApi();
      final src = FakeSource();
      final b = mk('B', api, src);
      await b.handleSignal(groupRing());
      await b.declineGroup();
      expect(api.to('call_peer.php').first['state'], 'declined');
      expect(src.out.firstWhere((m) => m['event'] == 'decline')['to'], 'A');
      expect(b.machine.phase, CallPhase.ended);
      expect(b.machine.endReason, CallEndReason.declined);
    });

    test('roster পেলে প্রত্যেকের লিংক খুলে **নিজে** offer করে', () async {
      final src = FakeSource();
      final b = mk('B', FakeApi(), src);
      await b.handleSignal(groupRing());
      await b.acceptGroup();
      src.out.clear();

      await b.handleSignal(groupSig('roster', 'A', payload: {
        'peers': ['A', 'C']
      }));

      final offers = src.out.where((m) => m['event'] == 'offer').toList();
      expect(offers.map((o) => o['to']).toSet(), {'A', 'C'});
      expect(engines.containsKey('B→A'), isTrue);
      expect(engines['B→A']!.log.first, 'start');
      expect(engines['B→A']!.log, contains('offer'));
    });

    test('offer পেলে অ্যাংসার, আর রিমোট SDP-এর **পরে** মুলতুবি ICE ফ্লাশ', () async {
      final b = mk('B', FakeApi(), FakeSource());
      await b.handleSignal(groupRing());
      await b.acceptGroup();

      // ১) অ্যাংসার-পক্ষ হিসেবে আগে ICE এসে গেল (LAN-এ স্বাভাবিক)
      await b.handleSignal(
          groupSig('ice', 'A', payload: {'candidate': 'c1', 'sdpMid': '0'}));
      await b.handleSignal(
          groupSig('ice', 'A', payload: {'candidate': 'c2', 'sdpMid': '0'}));
      final early = engines['B→A'];
      expect(early, isNotNull);
      expect(early!.addedIce, isEmpty); // এখনো বসানো যায়নি — বাফারে

      // ২) তারপর offer → setRemoteDescription → answer → ফ্লাশ
      await b.handleSignal(
          groupSig('offer', 'A', payload: {'sdp': 'x', 'type': 'offer'}));
      expect(early.log.indexOf('setRemote/offer'),
          lessThan(early.log.indexOf('ice')));
      expect(early.addedIce.map((i) => i.candidate), ['c1', 'c2']);
    });

    test('ব্যস্ত থাকলে নতুন গ্রুপ রিং-ে busy, চলতি কল বদলায় না', () async {
      final api = FakeApi();
      final src = FakeSource();
      final b = mk('B', api, src);
      await b.startGroup('CONV-1', {'C': 'সি'}); // B নিজেই ডাকিনী
      src.out.clear();

      await b.handleSignal(groupRing(from: 'A'));
      expect(src.out.where((m) => m['event'] == 'busy'), hasLength(1));
      expect(b.creatorId, 'B', reason: 'উপেক্ষিত ডাক ডাকিনীকে বদলে দিয়েছে');
      expect(b.machine.callId, api.callId);
      expect(b.machine.peers.containsKey('A'), isFalse);
    });
  });

  group('ছেড়া-ও-সমাপ্তি (mesh-এর প্রাণ)', () {
    test('সাধারণ পিয়ার `bye` → শুধু তার টাইল left, বাকিদের কল চলে', () async {
      final a = mk('A', FakeApi(), FakeSource());
      await a.startGroup('CONV-1', {'B': 'বি', 'C': 'সি'});
      await a.handleSignal(groupSig('accept', 'B'));
      await a.handleSignal(groupSig('accept', 'C'));
      // B-র offer → A অ্যাংসার করে (লিংক সক্রিয়); C এখনো রিং-এ
      await a.handleSignal(
          groupSig('offer', 'B', payload: {'sdp': 'b', 'type': 'offer'}));
      expect(engines.containsKey('A→B'), isTrue);

      await a.handleSignal(groupSig('bye', 'B'));
      expect(a.machine.peers['B']!.state, PeerState.left);
      expect(a.machine.peers['C']!.state, PeerState.active);
      expect(a.machine.phase, CallPhase.active);
      expect(engines['A→B']!.closed, isTrue); // সেই লিংকটাই বন্ধ
      expect(engines.containsKey('A→C'), isFalse); // অন্য লিংক ছোয়া হয়নি
    });

    test('ডাকিনী `bye` পাঠালে বাকি সবার কল শেষ (সার্ভার G13b-এর প্রতিরূপ)',
        () async {
      final b = mk('B', FakeApi(), FakeSource());
      await b.handleSignal(groupRing());
      await b.acceptGroup();
      await b.handleSignal(groupSig('roster', 'A', payload: {
        'peers': ['A']
      }));
      expect(b.machine.phase, CallPhase.active);

      await b.handleSignal(groupSig('bye', 'A'));
      expect(b.machine.phase, CallPhase.ended);
      expect(b.machine.endReason, CallEndReason.remoteHangup);
      expect(b.isGroup, isTrue); // টাইল দেখানোর জন্য peers থাকে (reset নয়)
      expect(engines['B→A']!.closed, isTrue);
    });

    test('নিজে ছাড়লে: call_peer left, **call_state ended নয়** (সাধারণ পিয়ার)',
        () async {
      final api = FakeApi();
      final src = FakeSource();
      final b = mk('B', api, src);
      await b.handleSignal(groupRing());
      await b.acceptGroup();
      src.out.clear();

      await b.hangup(); // UI-র একই বোতাম — গ্রুপে leaveGroup-এ রুট হয়
      expect(api.to('call_peer.php').last['state'], 'left');
      expect(api.to('call_state.php'), isEmpty);
      expect(src.out.where((m) => m['event'] == 'bye'), isNotEmpty);
      expect(b.machine.phase, CallPhase.ended);
    });

    test('ডাকিনী নিজে ছাড়লে সার্ভারে সেশনও শেষ (call_state ended)', () async {
      final api = FakeApi();
      final a = mk('A', api, FakeSource());
      await a.startGroup('CONV-1', {'B': 'বি'});
      await a.handleSignal(groupSig('accept', 'B'));
      await a.leaveGroup();
      expect(api.to('call_peer.php').last['state'], 'left');
      expect(api.to('call_state.php').first['state'], 'ended');
    });
  });

  group('সীমা-ও-রিগ্রেশন', () {
    test('গ্রুপে নিজের রিং-টাইমআউট → লোকাল শেষ, সার্ভারে কিছু লেখা হয় না',
        () async {
      final api = FakeApi();
      final b = mk('B', api, FakeSource());
      await b.handleSignal(groupRing());
      // সার্ভার-ঘড়ি না-একে ক্লায়েন্ট-টাইমার: ৪১ সে. পুরোনো রিং
      b.machine.startedAt =
          DateTime.now().subtract(const Duration(seconds: 41));

      await b.tick();
      expect(b.machine.phase, CallPhase.ended);
      expect(b.machine.endReason, CallEndReason.missed);
      // `call_state.php`-এ `missed` পাঠালে **পুরো সেশন** শেষ হত (বাকিরা কথা
      // বলছে থাকা অবস্থায়) — সার্ভার নিজেই participant সারি missed করে (G15)
      expect(api.to('call_state.php'), isEmpty);
      expect(api.to('call_peer.php'), isEmpty);
    });

    test('১-to-১ রিগ্রেশন: group ফ্ল্যাগ-বিহীন ring-ে কোনো লিংক/peer তৈরি নয়',
        () async {
      final src = FakeSource();
      final b = mk('B', FakeApi(), src);
      await b.handleSignal(groupRing(group: false, invited: const []));
      expect(b.machine.isGroup, isFalse);
      expect(b.machine.peers, isEmpty);
      expect(b.machine.peerId, 'A');
      expect(b.machine.phase, CallPhase.incomingRinging);
      // অ্যাক এখনো যায় (R-৯), এবং সেটি group ফ্ল্যাগ ছাড়াই
      final ack = src.out.firstWhere((m) => m['event'] == 'ack');
      expect(ack.containsKey('group'), isFalse);
    });

    test('সিগন্যাল কখনো ব্রডকাস্ট নয় — প্রতিটি গ্রুপ-ফ্রেমেই `to`', () async {
      final src = FakeSource();
      final a = mk('A', FakeApi(), src);
      await a.startGroup('CONV-1', {'B': 'বি', 'C': 'সি'});
      await a.handleSignal(groupSig('accept', 'B'));
      for (final m in src.out) {
        expect(m['to'], isNotNull, reason: m['event'].toString());
      }
    });
  });
}
