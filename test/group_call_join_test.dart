/// গ্রুপ কলে **যোগ-দান ব্যর্থ হলে কী দেখায়** আর **অডিও কোন পাথে বসে** (টাস্ক #৮১)।
///
/// ফোনের রিপোর্ট: «গ্রুপ কলে কল রিসিভ হয় কিন্তু কথা শোনা যায় না»। মাপা সত্য
/// (০৫/Nov ১৩:০৪–০৯): কোনো আমন্ত্রিত ফোন থেকেই `call_peer.php`/`call_state.php`
/// রিকোয়েস্ট যায়নি → দুজনেই `invited`, ৪৫ সে.-এ `ring_timeout`, `connected_at=NULL`
/// — অর্থাৎ মিডিয়া-পথই তৈরি হয়নি। এই টেস্ট দুটি কোড-ত্রুটি ধরে, যেগুলো সেই রানকে
/// অদৃশ্য করেছিল:
///  ১) «ধরুন» চাপলে পারমিশন/মিডিয়া ব্যর্থ হলে অ্যাপ **চুপচাপ `declineGroup()`**
///     ডাকত — স্ক্রিন বন্ধ, কারণ দেখাত না, ক্যালি নিজেও বোঝাত না যে আটকেছে।
///  ২) গ্রুপ-পথে স্পিকার রাউটিং **কখনোই সেট হতো না** (ডিফল্ট `speakerOn=false`
///     = ইয়ারপিস), তাই যোগ দিলেও ছোট ফোন-স্পিকারে কথা প্রায় শোনা যায় না।
///
/// `flutter_webrtc` VM-তে চলে না — ইঞ্জিন/API/ট্রান্সপোর্ট ফেক (`group_fakes.dart`),
/// পারমিশনের ছিটকিনি `denyPermissionsForTest`।
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/call_models.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/services/call_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'group_fakes.dart';

late SyncSettings _settings;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  group('যোগ-দান ব্যর্থ = দৃশ্য কারণ, চুপচাপ অস্বীকার নয়', () {
    test('পারমিশন আটকালে রিং থাকে, কারণ দেখায়, সার্ভারে কিছু লেখে না', () async {
      final api = FakeApi();
      final src = FakeSource();
      final b = mk('B', api, src);
      await b.handleSignal(groupRing());
      b.denyPermissionsForTest = true;

      await b.acceptGroup();

      // 🔴 আগের আচরণ (নেগেটিভ কন্ট্রোল): `declineGroup()` ডাকত → phase `ended`
      //     আর `call_peer.php`-এ `declined` লেখা যেত — এখানে সেটি না-হওয়াই দাবি।
      expect(b.machine.phase, CallPhase.incomingRinging);
      expect(b.joinBlocked, 'permission_denied');
      expect(b.lastError, isNotNull);
      expect(b.lastError, isNotEmpty);
      expect(api.to('call_peer.php'), isEmpty); // নিজেকে অস্বীকৃত ঘোষণা করেনি
      expect(src.out.where((m) => m['event'] == 'decline'), isEmpty);
    });

    test('অনুমতির পর আবার চাপলে যোগ দেয় — কারণের দাগ মুছে যায়', () async {
      final api = FakeApi();
      final src = FakeSource();
      final b = mk('B', api, src);
      await b.handleSignal(groupRing());
      b.denyPermissionsForTest = true;
      await b.acceptGroup();
      expect(b.machine.phase, CallPhase.incomingRinging);

      b.denyPermissionsForTest = false;
      src.out.clear();
      await b.acceptGroup();

      expect(b.joinBlocked, isNull);
      expect(b.machine.peers['B']!.state, PeerState.active);
      final peer = api.to('call_peer.php');
      expect(peer, hasLength(1));
      expect(peer.first['state'], 'active');
      expect(src.out.where((m) => m['event'] == 'accept'), hasLength(1));
    });

    test('ব্যর্থতার পর অস্বীকার করলে কারণ `end_reason`-সহ সার্ভারে যায়', () async {
      final api = FakeApi();
      final b = mk('B', api, FakeSource());
      await b.handleSignal(groupRing());
      b.denyPermissionsForTest = true;
      await b.acceptGroup();

      await b.declineGroup();

      final peer = api.to('call_peer.php');
      expect(peer, hasLength(1));
      expect(peer.first['state'], 'declined');
      // প্যানেল/DB এখান থেকেই বলতে পারবে «যোগ দেয়নি» না «দিয়েও মাইক পায়নি»
      expect(peer.first['end_reason'], 'permission_denied');
    });

    test('ডাকিনীর পাশেও পারমিশন-ব্যর্থতা কারণসহ ধরে (কল খোলে না)', () async {
      final api = FakeApi();
      final a = mk('A', api, FakeSource());
      a.denyPermissionsForTest = true;

      final ok = await a.startGroup('CONV-1', {'B': 'বি'});

      expect(ok, isFalse);
      expect(a.joinBlocked, 'permission_denied');
      expect(api.to('call_create.php'), isEmpty); // সেশনই খোলে না
    });
  });

  group('গ্রুপ কলে অডিও রাউটিং (স্পিকার ডিফল্ট চালু)', () {
    test('ডাকিনী সেশন খোলার সঙ্গে সঙ্গেই স্পিকার-ডিফল্ট পায়', () async {
      final a = mk('A', FakeApi(), FakeSource());
      await a.startGroup('CONV-1', {'B': 'বি'});
      expect(a.speakerOn, isTrue);
    });

    test('আমন্ত্রিত পক্ষ যোগ দেওয়ার সঙ্গে সঙ্গে স্পিকার-ডিফল্ট পায়', () async {
      final b = mk('B', FakeApi(), FakeSource());
      await b.handleSignal(groupRing());
      expect(b.speakerOn, isFalse); // রিং-এ থাকা অবস্থায় এখনো সেট হয়নি
      await b.acceptGroup();
      expect(b.speakerOn, isTrue);
    });

    test('ব্যবহারকারী নিজে বন্ধ করলে সেই কলে বন্ধই থাকে', () async {
      final a = mk('A', FakeApi(), FakeSource());
      await a.startGroup('CONV-1', {'B': 'বি'});
      expect(a.speakerOn, isTrue);
      await a.toggleSpeaker();
      expect(a.speakerOn, isFalse);
      // ইনকামিং সিগন্যাল/টিক রাউটিং ছুঁয়ে না-চলাটাই দাবি — টগল-পর-পর বার্তা
      await a.handleSignal(groupSig('accept', 'B'));
      expect(a.speakerOn, isFalse);
    });

    test('কল শেষ হলে টগল ভুলে যায় — পরের গ্রুপ কলে আবার ডিফল্ট চালু', () async {
      final a = mk('A', FakeApi(), FakeSource());
      await a.startGroup('CONV-1', {'B': 'বি'});
      await a.toggleSpeaker();
      expect(a.speakerOn, isFalse);

      await a.leaveGroup();
      expect(a.machine.phase, CallPhase.ended);

      final a2 = mk('A', FakeApi(), FakeSource());
      await a2.startGroup('CONV-1', {'C': 'সি'});
      expect(a2.speakerOn, isTrue);
    });
  });
}
