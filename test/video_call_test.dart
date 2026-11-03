/// P৬ ভিডিও কল ইউনিট পরীক্ষা — বিশুদ্ধ Dart, flutter_webrtc ছাড়া।
///
/// পরীক্ষা করা হয়:
///  • CallMachine ভিডিও মোড (startOutgoing/receiveIncoming mode: video)
///  • reset() এর পরে মোড audio-তে ফেরে
///  • CallSignal.parse() ভিডিও মোড চেনে
///  • CallQuality.fromStats() ভিডিও মেট্রিক্স পার্স করে
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/call_models.dart';

void main() {
  final t0 = DateTime.parse('2026-11-03T09:00:00.000');

  // ─── CallMachine ভিডিও মোড ─────────────────────────────────────────────────
  group('CallMachine ভিডিও মোড', () {
    test('startOutgoing video → isVideo=true', () {
      final m = CallMachine();
      final t = m.startOutgoing('c1', 'u2', t0, mode: CallMode.video);
      expect(t.accepted, isTrue);
      expect(m.isVideo, isTrue);
      expect(m.mode, CallMode.video);
      expect(m.phase, CallPhase.outgoingRinging);
    });

    test('receiveIncoming video → isVideo=true', () {
      final m = CallMachine();
      final t = m.receiveIncoming('c2', 'u3', t0, mode: CallMode.video);
      expect(t.accepted, isTrue);
      expect(m.isVideo, isTrue);
    });

    test('startOutgoing audio → isVideo=false (ডিফল্ট)', () {
      final m = CallMachine();
      m.startOutgoing('c3', 'u4', t0);
      expect(m.isVideo, isFalse);
      expect(m.mode, CallMode.audio);
    });

    test('reset() এর পরে মোড audio-তে ফেরে', () {
      final m = CallMachine();
      m.startOutgoing('c4', 'u5', t0, mode: CallMode.video);
      expect(m.isVideo, isTrue);
      m.reset();
      expect(m.mode, CallMode.audio);
      expect(m.isVideo, isFalse);
      expect(m.phase, CallPhase.idle);
    });

    test('ভিডিও কল accept করার পর active', () {
      final m = CallMachine();
      m.receiveIncoming('c5', 'u6', t0, mode: CallMode.video);
      expect(m.accept(t0.add(const Duration(seconds: 5))).accepted, isTrue);
      expect(m.phase, CallPhase.active);
      expect(m.isVideo, isTrue);
    });

    test('ভিডিও কলে end(hangup) → ended', () {
      final m = CallMachine();
      m.startOutgoing('c6', 'u7', t0, mode: CallMode.video);
      m.onAnswer('c6', t0.add(const Duration(seconds: 3)));
      final t = m.end(CallEndReason.hangup, id: 'c6');
      expect(t.accepted, isTrue);
      expect(m.phase, CallPhase.ended);
    });

    test('ব্যস্ত থাকলে ভিডিও receiveIncoming → busy endReason', () {
      final m = CallMachine();
      m.startOutgoing('c7', 'u8', t0, mode: CallMode.video);
      final t = m.receiveIncoming('c8', 'u9', t0, mode: CallMode.video);
      expect(t.accepted, isFalse);
      expect(t.endReason, CallEndReason.busy);
    });
  });

  // ─── CallSignal.parse() ভিডিও মোড ─────────────────────────────────────────
  group('CallSignal ভিডিও মোড', () {
    test("parse() mode='video' → CallMode.video", () {
      final raw = {
        'type': 'signal',
        'event': 'ring',
        'call_id': 'cid1',
        'from': 'u1',
        'mode': 'video',
      };
      final s = CallSignal.parse(raw);
      expect(s, isNotNull);
      expect(s!.mode, CallMode.video);
    });

    test("parse() mode='audio' → CallMode.audio", () {
      final raw = {
        'type': 'signal',
        'event': 'ring',
        'call_id': 'cid2',
        'from': 'u1',
        'mode': 'audio',
      };
      final s = CallSignal.parse(raw);
      expect(s!.mode, CallMode.audio);
    });

    test("parse() mode অনুপস্থিত → CallMode.audio (ডিফল্ট)", () {
      final raw = {
        'type': 'signal',
        'event': 'ring',
        'call_id': 'cid3',
        'from': 'u1',
      };
      final s = CallSignal.parse(raw);
      expect(s!.mode, CallMode.audio);
    });

    test("parse() অবৈধ mode → CallMode.audio (fallback)", () {
      final raw = {
        'type': 'signal',
        'event': 'ring',
        'call_id': 'cid4',
        'from': 'u1',
        'mode': 'hologram',
      };
      final s = CallSignal.parse(raw);
      expect(s!.mode, CallMode.audio);
    });
  });

  // ─── CallQuality.fromStats() ভিডিও মেট্রিক্স ──────────────────────────────
  group('CallQuality ভিডিও মেট্রিক্স', () {
    test('ভিডিও inbound-rtp থেকে মেট্রিক্স পার্স হয়', () {
      final now = DateTime.now();
      final rows = [
        // অডিও রিমোট
        {
          'type': 'inbound-rtp',
          'kind': 'audio',
          'jitter': 0.012,
          'packetsLost': 0,
          'packetsReceived': 200,
          'bytesReceived': 5000,
        },
        // ভিডিও রিমোট
        {
          'type': 'inbound-rtp',
          'kind': 'video',
          'frameWidth': 480,
          'frameHeight': 360,
          'framesPerSecond': 24.0,
          'framesDropped': 2,
          'framesDecoded': 120,
        },
        // candidate-pair RTT
        {
          'type': 'candidate-pair',
          'state': 'succeeded',
          'currentRoundTripTime': 0.025,
        },
      ];
      final q = CallQuality.fromStats(rows, now: now);
      expect(q, isNotNull);
      expect(q!.videoWidth, 480);
      expect(q.videoHeight, 360);
      expect(q.videoFps, 24);
      expect(q.framesDropped, 2);
      expect(q.roundTripMs, 25);
    });

    test('ভিডিও label() রেজোলিউশন দেখায়', () {
      final now = DateTime.now();
      final rows = [
        {
          'type': 'inbound-rtp',
          'kind': 'video',
          'frameWidth': 480,
          'frameHeight': 360,
          'framesPerSecond': 24.0,
          'framesDropped': 0,
          'framesDecoded': 100,
        },
        {
          'type': 'candidate-pair',
          'state': 'succeeded',
          'currentRoundTripTime': 0.040,
        },
      ];
      final q = CallQuality.fromStats(rows, now: now);
      expect(q, isNotNull);
      final label = q!.label();
      expect(label, contains('360p'));
      expect(label, contains('~24fps'));
    });

    test('framesDropped>15 → slow=true', () {
      final now = DateTime.now();
      final rows = [
        {
          'type': 'inbound-rtp',
          'kind': 'video',
          'frameWidth': 240,
          'frameHeight': 180,
          'framesPerSecond': 10.0,
          'framesDropped': 20,
          'framesDecoded': 40,
        },
        {
          'type': 'candidate-pair',
          'state': 'succeeded',
          'currentRoundTripTime': 0.100,
        },
      ];
      final q = CallQuality.fromStats(rows, now: now);
      expect(q, isNotNull);
      expect(q!.slow, isTrue);
    });

    test('অডিও-অনলি stats → hasVideo=false ও videoWidth=null', () {
      final now = DateTime.now();
      final rows = [
        {
          'type': 'inbound-rtp',
          'kind': 'audio',
          'jitter': 0.005,
          'packetsLost': 1,
          'packetsReceived': 300,
          'bytesReceived': 6000,
        },
        {
          'type': 'candidate-pair',
          'state': 'succeeded',
          'currentRoundTripTime': 0.030,
        },
      ];
      final q = CallQuality.fromStats(rows, now: now);
      expect(q, isNotNull);
      expect(q!.hasVideo, isFalse);
      expect(q.videoWidth, isNull);
      expect(q.videoHeight, isNull);
    });
  });
}

