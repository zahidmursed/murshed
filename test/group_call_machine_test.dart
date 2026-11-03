/// P৯ গ্রুপ কল (mesh ≤৪) — ক্লায়েন্ট-পক্ষের রাজ্য-যন্ত্র, সার্ভারের §৩ নিয়মের প্রতিরূপ।
///
/// সার্ভার-পক্ষ `tool/group-call-check.php`-এ (G1–G17) প্রমাণিত; এখানে সেই **একই
/// রূপান্তর-টেবিল** ডার্টে মাপা হয়, যাতে ফোনের UI সার্ভারের সঙ্গে দ্বন্দ্ব না করে
/// (যেমন: একজন ছাড়লেই কল শেষ নয়, অথবা সেশন `active` থেকে আবার `ringing`-এ নামে না)।
library;

import 'package:jamiatussunnah_apps/models/call_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime.parse('2026-11-03T10:00:00.000');
  DateTime at(int s) => t0.add(Duration(seconds: s));

  CallMachine machine(String me) => CallMachine()..myId = me;
  const me = 'u-self', b = 'u-b', c = 'u-c', d = 'u-d';

  group('গ্রুপ কল শুরু (ডাকিনীর পাশ)', () {
    test('স্রোতা active, আমন্ত্রিতেরা ringing; সামগ্রিক = ringing', () {
      final m = machine(me);
      final t = m.startGroup('g1', {b: 'বি', c: 'সি', d: 'ডি'}, t0);
      expect(t.accepted, isTrue);
      expect(m.phase, CallPhase.outgoingRinging);
      expect(m.isGroup, isTrue);
      expect(m.peers.length, 4);
      expect(m.peers[me]!.state, PeerState.active);
      expect(m.peers[b]!.state, PeerState.ringing);
      expect(m.othersActive, 0);
      expect(m.othersRinging, 3);
      expect(m.resolveSessionState(), 'ringing');
    });

    test('সীমা: ডাকিনীসহ ৫ জন গ্রহণ নয় (maxPeers = ৪)', () {
      final m = machine(me);
      final t = m.startGroup('g1', {b: 'বি', c: 'সি', d: 'ডি', 'u-e': 'ই'}, t0);
      expect(t.accepted, isFalse, reason: 'সার্ভারও CALL_FULL দেয় (গেট G8b)');
      expect(m.phase, CallPhase.idle);
      expect(m.ignoredSignals, 1);
    });

    test('ব্যস্ত থাকলে নতুন গ্রুপ কল শুরু হয় না', () {
      final m = machine(me);
      expect(m.startGroup('g1', {b: 'বি'}, t0).accepted, isTrue);
      expect(m.startGroup('g2', {c: 'সি'}, at(5)).accepted, isFalse);
      expect(m.callId, 'g1', reason: 'চলমান কল বাতিল হয় না');
    });

    test('myId না-থাকলে শুরু হয় না (পরিচয় ছাড়া গণনা অসম্ভব)', () {
      final m = CallMachine();
      expect(m.startGroup('g1', {b: 'বি'}, t0).accepted, isFalse);
    });
  });

  group('সামগ্রিক অবস্থা — সার্ভারের §৩-এর সঙ্গে মিল', () {
    test('প্রথম আমন্ত্রিত ধরলে → active (প্রেরকের পাশেও কল চালু)', () {
      final m = machine(me)..startGroup('g1', {b: 'বি', c: 'সি'}, t0);
      final t = m.peerEvent(b, PeerState.active, at(4));
      expect(t.accepted, isTrue);
      expect(m.phase, CallPhase.active);
      expect(m.connectedAt, at(4));
      expect(m.resolveSessionState(), 'active');
    });

    test('একজন অস্বীকার করলেও active কল active-ই থাকে', () {
      final m = machine(me)..startGroup('g1', {b: 'বি', c: 'সি'}, t0);
      m.peerEvent(b, PeerState.active, at(4));
      m.peerEvent(c, PeerState.declined, at(6));
      expect(m.resolveSessionState(), 'active');
      expect(m.phase, CallPhase.active);
    });

    test('একজন ছেড়ে দিলেও বাকিরা থাকলে কল চলতে থাকে', () {
      final m = machine(me)..startGroup('g1', {b: 'বি', c: 'সি'}, t0);
      m.peerEvent(b, PeerState.active, at(4));
      m.peerEvent(b, PeerState.left, at(20));
      expect(m.resolveSessionState(), 'active');
      expect(m.othersActive, 0);
    });

    test('active-এ যাওয়ার পর বাকিরা রিং-এ থাকলে সেশন `ringing`-এ ফেরে না', () {
      final m = machine(me)..startGroup('g1', {b: 'বি', c: 'সি'}, t0);
      m.peerEvent(b, PeerState.active, at(4));
      m.peerEvent(b, PeerState.left, at(9)); // সিংহ একা ছেড়ে দিল, সি এখনো রিং-এ
      expect(m.resolveSessionState(), 'active',
          reason: 'গেট G6-এর সার্ভার-আচরণেরই প্রতিরূপ');
    });

    test('সবার শেষ → ended (`all_left`) + endReason', () {
      final m = machine(me)..startGroup('g1', {b: 'বি', c: 'সি'}, t0);
      m.peerEvent(b, PeerState.active, at(4));
      m.peerEvent(b, PeerState.left, at(20));
      m.peerEvent(c, PeerState.left, at(25));
      expect(m.resolveSessionState(), 'ended');
      expect(m.phase, CallPhase.ended);
      expect(m.endReason, CallEndReason.remoteHangup);
    });

    test('সব আমন্ত্রিত অস্বীকার → declined', () {
      final m = machine(me)..startGroup('g1', {b: 'বি', c: 'সি'}, t0);
      m.peerEvent(b, PeerState.declined, at(5));
      m.peerEvent(c, PeerState.declined, at(6));
      expect(m.resolveSessionState(), 'declined');
      expect(m.endReason, CallEndReason.declined);
    });

    test('ডাকিনী নিজে ছেড়ে দিলে পুরো কল ended (`hangup`)', () {
      final m = machine(me)..startGroup('g1', {b: 'বি', c: 'সি'}, t0);
      m.peerEvent(b, PeerState.active, at(4));
      m.peerEvent(me, PeerState.left, at(30));
      expect(m.resolveSessionState(), 'ended');
      expect(m.endReason, CallEndReason.hangup);
    });
  });

  group('আমন্ত্রিত পক্ষ (ইনকামিং গ্রুপ রিং)', () {
    test('রিং পেলে নিজেকে ringing, ডাকিনীকে active ধরে', () {
      final m = machine(b);
      final t = m.receiveGroupIncoming('g1', me, 'আমি', t0, others: [c]);
      expect(t.accepted, isTrue);
      expect(m.phase, CallPhase.incomingRinging);
      expect(m.peers[me]!.state, PeerState.active);
      expect(m.peers[b]!.state, PeerState.ringing);
      expect(m.peers[c]!.state, PeerState.ringing);
    });

    test('ধরলে নিজের সারি active + কল চালু', () {
      final m = machine(b)..receiveGroupIncoming('g1', me, 'আমি', t0);
      final t = m.selfJoined(at(3));
      expect(t.accepted, isTrue);
      expect(m.phase, CallPhase.active);
      expect(m.peers[b]!.state, PeerState.active);
    });

    test('ডুপ-ইনভাইট: নতুন স্টেট নয়, উপেক্ষা-গণনাও বাড়ে না', () {
      final m = machine(b)..receiveGroupIncoming('g1', me, 'আমি', t0);
      final again = m.receiveGroupIncoming('g1', me, 'আমি', at(1));
      expect(again.accepted, isTrue);
      expect(m.phase, CallPhase.incomingRinging);
      expect(m.ignoredSignals, 0);
    });

    test('ব্যস্ত থাকলে গ্রুপ রিং → busy', () {
      final m = machine(b)..startGroup('g0', {c: 'সি'}, t0);
      final t = m.receiveGroupIncoming('g1', me, 'আমি', at(2));
      expect(t.accepted, isFalse);
      expect(t.endReason, CallEndReason.busy);
    });
  });

  group('দূষণ রোধ (অজানা/ভুল ইভেন্ট)', () {
    test('অজানা পিয়ার-আইডি উপেক্ষিত', () {
      final m = machine(me)..startGroup('g1', {b: 'বি'}, t0);
      expect(m.peerEvent('unknown', PeerState.active, at(3)).accepted, isFalse);
      expect(m.ignoredSignals, 1);
      expect(m.peers.length, 2);
    });

    test('ভুল রূপান্তর (left → active) গ্রহণ নয়', () {
      final m = machine(me)..startGroup('g1', {b: 'বি'}, t0);
      m.peerEvent(b, PeerState.left, at(3));
      expect(m.peerEvent(b, PeerState.active, at(4)).accepted, isFalse);
      expect(m.peers[b]!.state, PeerState.left);
    });

    test('রিং-টাইমআউট: বাকি ringing সারি missed, তারপর সেশন missed', () {
      final m = CallMachine(ringTimeout: const Duration(seconds: 40))
        ..myId = me
        ..startGroup('g1', {b: 'বি', c: 'সি'}, t0);
      expect(m.groupTick(at(39)), isEmpty, reason: 'সময়ের আগে কিছুই নয়');
      final changed = m.groupTick(at(41));
      expect(changed, containsAll(<String>[b, c]));
      expect(m.resolveSessionState(), 'missed');
      expect(m.endReason, CallEndReason.missed);
    });
  });

  group('১-to-১ পথ অক্ষুণ্ণ (রিগ্রেশন)', () {
    test('peers খালি থাকলে isGroup false, পুরোনো রূপান্তরই চলে', () {
      final m = machine(me);
      expect(m.startOutgoing('c1', b, t0).accepted, isTrue);
      expect(m.isGroup, isFalse);
      expect(m.peers, isEmpty);
      expect(m.onAnswer('c1', at(3)).accepted, isTrue);
      expect(m.phase, CallPhase.active);
      expect(m.elapsed(at(13)), const Duration(seconds: 10));
      m.reset();
      expect(m.phase, CallPhase.idle);
      expect(m.myId, me, reason: 'পরিচ্য রিসেটে মোছে না');
    });
  });
}
