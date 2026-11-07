/// অডিও কলের স্টেট-যন্ত্র (P৪) — দেরি/ডুপ/ক্রম-বহির্ভূত সিগন্যালের আচরণ।
///
/// `flutter_webrtc` টেস্টে চালানো যায় না, কিন্তু কলের বগের বড় অংশই এই লজিক —
/// তাই যন্ত্রটি খাঁটি Dart, এখানেই প্রমাণ হয়।
library;

import 'package:jamiatussunnah_apps/models/call_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime.parse('2026-11-02T10:00:00.000');
  // সহায়কের নাম `late` রাখা যায় না (Dart-র reserved word) — `at`
  DateTime at(int s) => t0.add(Duration(seconds: s));

  group('ডাক আনা-নেওয়া', () {
    test('খালি অবস্থায় outgoingRinging, তারপর active', () {
      final m = CallMachine();
      expect(m.startOutgoing('c1', 'u2', t0).accepted, isTrue);
      expect(m.phase, CallPhase.outgoingRinging);
      expect(m.onAnswer('c1', at(3)).accepted, isTrue);
      expect(m.phase, CallPhase.active);
      expect(m.elapsed(at(13)), const Duration(seconds: 10));
    });

    test('incoming → accept → active', () {
      final m = CallMachine();
      expect(m.receiveIncoming('c1', 'u2', t0).accepted, isTrue);
      expect(m.phase, CallPhase.incomingRinging);
      expect(m.accept(at(4)).accepted, isTrue);
      expect(m.inCall, isTrue);
    });

    test('ডুপ ইনভাইট একই কলের — দ্বিতীয়বারেও নতুন স্টেট হয় না', () {
      final m = CallMachine();
      m.receiveIncoming('c1', 'u2', t0);
      final again = m.receiveIncoming('c1', 'u2', at(1));
      expect(again.accepted, isTrue);
      expect(again.phase, CallPhase.incomingRinging);
      expect(m.ignoredSignals, 0, reason: 'ডুপ-নিজস্ব ইনভাইট উপেক্ষা-কাউন্ট বাড়ে না');
    });

    test('ব্যস্ত থাকলে নতুন ডাক → ignored + busy', () {
      final m = CallMachine();
      m.startOutgoing('c1', 'u2', t0);
      final r = m.receiveIncoming('c2', 'u9', at(1));
      expect(r.accepted, isFalse);
      expect(r.endReason, CallEndReason.busy);
      expect(m.callId, 'c1', reason: 'চলমান কল বাতিল হয় না');
      expect(m.ignoredSignals, 1);
    });
  });

  group('ক্রম-বহির্ভূত ও দেরি-আসা সিগন্যাল', () {
    test('answer শুধু outgoingRinging-এ চলে; incoming-অবস্থায় উপেক্ষা', () {
      final m = CallMachine();
      m.receiveIncoming('c1', 'u2', t0);
      expect(m.onAnswer('c1', at(1)).accepted, isFalse);
      expect(m.phase, CallPhase.incomingRinging);
    });

    test('ভুল callId-এর answer উপেক্ষা (পুরোনো কলের দেরি-আসা ইভেন্ট)', () {
      final m = CallMachine();
      m.startOutgoing('c1', 'u2', t0);
      expect(m.onAnswer('OTHER', at(1)).accepted, isFalse);
      expect(m.phase, CallPhase.outgoingRinging);
      expect(m.ignoredSignals, 1);
    });

    test('accept শুধু incomingRinging-এ', () {
      final m = CallMachine();
      m.startOutgoing('c1', 'u2', t0);
      expect(m.accept(at(1)).accepted, isFalse);
    });

    test('দুই পাশ একই সাথে হ্যাংআপ → দ্বিতীয়টি ডিডুপ (reason আগেরটিই)', () {
      final m = CallMachine();
      m.startOutgoing('c1', 'u2', t0);
      m.onAnswer('c1', at(2));
      final first = m.end(CallEndReason.remoteHangup);
      final second = m.end(CallEndReason.hangup);
      expect(first.accepted, isTrue, reason: 'প্রথমটিই স্টেট বদলায়');
      expect(second.accepted, isFalse,
          reason: 'দ্বিতীয়টি ডুপ — স্টেট-ট্রানজিশন নয় (call_service.hangup-ও একই কারণে আগেই ফিরে আসে)');
      expect(second.phase, CallPhase.ended);
      expect(second.endReason, CallEndReason.remoteHangup,
          reason: 'যেটি আগে পৌঁছেছে সেটাই রেকর্ডে থাকে');
      expect(m.endReason, CallEndReason.remoteHangup);
      expect(m.ignoredSignals, 0,
          reason: 'ডুপ-হ্যাংআপ স্বাভাবিক প্রতিযোগিতা, অবৈধ সিগন্যাল নয়');
    });

    test('শেষ-হওয়ার পর অন্য কলের pass-সিগন্যাল উপেক্ষা', () {
      final m = CallMachine();
      m.startOutgoing('c1', 'u2', t0);
      m.end(CallEndReason.hangup);
      expect(m.onAnswer('c1', at(5)).accepted, isFalse);
      expect(m.phase, CallPhase.ended);
    });
  });

  group('রিং-টাইমআউট (সার্ভারের ৪৫ সে.-এর সঙ্গে সঙ্গতি)', () {
    test('outgoing টাইমআউট → canceled', () {
      final m = CallMachine(ringTimeout: const Duration(seconds: 40));
      m.startOutgoing('c1', 'u2', t0);
      final r = m.tick(at(41));
      expect(r.accepted, isTrue);
      expect(r.endReason, CallEndReason.canceled);
    });

    test('incoming টাইমআউট → missed', () {
      final m = CallMachine(ringTimeout: const Duration(seconds: 40));
      m.receiveIncoming('c1', 'u2', t0);
      expect(m.tick(at(41)).endReason, CallEndReason.missed);
    });

    test('সময়ের আগে টিক কিছু করে না', () {
      final m = CallMachine(ringTimeout: const Duration(seconds: 40));
      m.receiveIncoming('c1', 'u2', t0);
      expect(m.tick(at(20)).accepted, isFalse);
      expect(m.phase, CallPhase.incomingRinging);
    });

    test('active-অবস্থায় টাইমআউট নেই (কল কাটে না)', () {
      final m = CallMachine(ringTimeout: const Duration(seconds: 40));
      m.receiveIncoming('c1', 'u2', t0);
      m.accept(at(2));
      expect(m.tick(at(500)).accepted, isFalse);
      expect(m.inCall, isTrue);
    });
  });

  group('CallSignal পার্স/রাউন্ড-ট্রিপ', () {
    test('event না থাকলে null (বিরূপ বার্তা যন্ত্রে ঢোকে না)', () {
      expect(CallSignal.parse({'call_id': 'c1'}), isNull);
      expect(CallSignal.parse(null), isNull);
    });

    test('parse → toMessage একই ইভেন্ট/আইডি রাখে', () {
      final s = CallSignal.parse({
        'event': 'offer',
        'call_id': 'c1',
        'from': 'u2',
        'payload': {'sdp': 'v=0'},
      })!;
      final msg = s.toMessage(conv: 'cv1', to: 'u1');
      expect(msg['type'], 'signal');
      expect(msg['event'], 'offer');
      expect(msg['call_id'], 'c1');
      expect(msg['conv'], 'cv1');
      expect(msg['to'], 'u1');
    });
  });

  test('reset নতুন কলের জন্য পরিষ্কার', () {
    final m = CallMachine();
    m.startOutgoing('c1', 'u2', t0);
    m.onAnswer('c1', at(1));
    m.end(CallEndReason.hangup);
    m.reset();
    expect(m.phase, CallPhase.idle);
    expect(m.callId, isNull);
    expect(m.elapsed(t0), Duration.zero);
    // reset-এর পর আবার ডাকা যায়
    expect(m.startOutgoing('c2', 'u3', t0).accepted, isTrue);
  });

  // টাস্ক #৯৩ (নয়েজ-ফিক্স): সার্ভারের `CALL_TRANSITIONS`-এ `ringing → ended`
  // নেই, অথচ অ্যাপ সব শেষ-পথে `ended` পাঠাত → `call_state.php`-এ 400
  // (মাপা ০৭/Nov: ফোনের IP থেকে ২৫ বার; গেট K27)। যা পাঠাতে হয় সেটি
  // `endStateForReport()` ঠিক করে — এই কেসগুলো সেই চুক্তি ম্যাপে।
  group('শেষ-লেখার মুহূর্তে বৈধ state (endStateForReport)', () {
    test('ডাকিনী, ধরা হয়নি → canceled', () {
      final m = CallMachine();
      m.startOutgoing('c1', 'u2', t0);
      expect(m.outgoing, isTrue);
      expect(m.connectedAt, isNull);
      expect(m.endStateForReport(), 'canceled');
    });

    test('ক্যালি, ধরেনি → missed', () {
      final m = CallMachine();
      m.receiveIncoming('c1', 'u1', t0);
      expect(m.outgoing, isFalse);
      expect(m.endStateForReport(), 'missed');
    });

    test('ক্যালি ধরার পর → ended', () {
      final m = CallMachine();
      m.receiveIncoming('c1', 'u1', t0);
      m.accept(at(5));
      expect(m.connectedAt, isNotNull);
      expect(m.endStateForReport(), 'ended');
    });

    test('ডাকিনী: ওপাশ ধরার পর → ended', () {
      final m = CallMachine();
      m.startOutgoing('c1', 'u2', t0);
      m.onAnswer('c1', at(7));
      expect(m.endStateForReport(), 'ended');
    });

    test('`end()`-এর পরেও হিসাব ঠিক থাকে (phase gone, connectedAt stays)', () {
      final m = CallMachine();
      m.receiveIncoming('c1', 'u1', t0);
      m.end(CallEndReason.remoteHangup, id: 'c1');
      expect(m.phase, CallPhase.ended);
      expect(m.endStateForReport(), 'missed');
    });

    test('reset → outgoing null; নতুন কলে ভুল দিকের লেখা হয় না', () {
      final m = CallMachine();
      m.receiveIncoming('c1', 'u1', t0);
      m.reset();
      expect(m.outgoing, isNull);
      // reset-এর পর `outgoing == null` মানে এখনও দিক অজানা — ডাকা হলে
      // `startOutgoing` সেটি `true` করে
      m.startOutgoing('c2', 'u3', t0);
      expect(m.outgoing, isTrue);
      expect(m.endStateForReport(), 'canceled');
    });
  });
}
