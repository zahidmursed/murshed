/// `CallQuality.fromStats` — WebRTC `getStats()` রো → মাপা সংযোগ-গুণমান।
///
/// ফিল্ড-ফিডব্যাক: "কথা দেরিতে আদান-প্রদান হয়। স্লো। এবং শব্দ হয়।" — এই
/// সংখ্যাগুলো (RTT / জিটার-বাফার / প্যাকেট-হারানো) না মাপলে কারণ ভেদ করা
/// যেত না। ফাংশনটি খাঁটি Dart, `flutter_webrtc` ছাড়াই টেস্ট হয়।
library;

import 'package:jamiatussunnah_apps/models/call_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime.parse('2026-11-02T10:00:00.000');

  Map<dynamic, dynamic> pair(String rttSeconds) => {
        'type': 'candidate-pair',
        'state': 'succeeded',
        'currentRoundTripTime': rttSeconds,
      };

  Map<dynamic, dynamic> audioIn({
    double? jitter,
    double? bufferDelay,
    double? emitted,
    int? lost,
    int? received,
  }) =>
      {
        'type': 'inbound-rtp',
        'kind': 'audio',
        'mediaType': 'audio',
        if (jitter != null) 'jitter': jitter,
        if (bufferDelay != null) 'jitterBufferDelay': bufferDelay,
        if (emitted != null) 'jitterBufferEmittedCount': emitted,
        if (lost != null) 'packetsLost': lost,
        if (received != null) 'packetsReceived': received,
      };

  group('রো → মাপ', () {
    test('candidate-pair RTT সেকেন্ড → মিলিসেকেন্ড', () {
      final q = CallQuality.fromStats([pair('0.031')], now: t0);
      expect(q, isNotNull);
      expect(q!.roundTripMs, closeTo(31, 0.01));
      expect(q.slow, isFalse);
    });

    test('জিটার, জিটার-বাফারের গড় দেরি ও প্যাকেট-হারানো একসাথে পড়া হয়', () {
      final q = CallQuality.fromStats([
        pair('0.024'),
        audioIn(jitter: 0.018, bufferDelay: 42.0, emitted: 100, lost: 7, received: 93),
      ], now: t0);
      expect(q!.jitterMs, closeTo(18, 0.01));
      expect(q.bufferMs, closeTo(420, 0.01)); // 42/100*1000
      expect(q.packetsLost, 7);
      expect(q.packetsReceived, 93);
      expect(q.slow, isTrue, reason: 'বাফার ৪২০ms = ব্যবহারকারীর "স্লো" অনুভব');
    });

    test('ভিডিও/অন্য রো উপেক্ষা — অডিও-কলে শুধু audio inbound-rtp', () {
      final q = CallQuality.fromStats([
        {'type': 'inbound-rtp', 'kind': 'video', 'jitter': 0.5, 'packetsLost': 99},
        {'type': 'outbound-rtp', 'kind': 'audio', 'jitter': 0.9},
      ], now: t0);
      expect(q, isNull);
    });

    test('ফিল্ড সংখ্যা না-থাকলে/স্ট্রিং-হলেও ক্র্যাশ করে না', () {
      final q = CallQuality.fromStats([
        {'type': 'inbound-rtp', 'kind': 'audio', 'packetsLost': '4', 'jitter': null},
      ], now: t0);
      expect(q, isNotNull);
      expect(q!.packetsLost, 4);
      expect(q.jitterMs, isNull);
    });

    test('খালি/অ-প্রাসঙ্গিক লিস্ট → null (UI-তে "মাপা যায়নি" দেখাবে)', () {
      expect(CallQuality.fromStats(const [], now: t0), isNull);
      expect(
          CallQuality.fromStats([
            {'type': 'transport'},
            {'type': 'media-source', 'kind': 'audio'},
          ], now: t0),
          isNull);
    });

    test('জিটার-বাফার শূন্য-নমুনায় ভাগ-ক্র্যাশ হয় না', () {
      final q = CallQuality.fromStats(
          [pair('0.02'), audioIn(bufferDelay: 10, emitted: 0)], now: t0);
      expect(q, isNotNull);
      expect(q!.bufferMs, isNull);   // emitted 0 → গড় বের করা যায় না, বাগ নয়
      expect(q.roundTripMs, closeTo(20, 0.01));
    });
  });

  group('UI-লাইন', () {
    test('label() বাংলা সংক্ষিপ্ত লাইন দেয়', () {
      final q = CallQuality.fromStats([
        pair('0.150'),
        audioIn(jitter: 0.005, lost: 3, received: 400),
      ], now: t0)!;
      final l = q.label();
      expect(l, contains('বিলম্ব ~150ms'));
      expect(l, contains('জিটার 5ms'));
      expect(l, contains('হারানো 3pkt'));
    });

    test('RTT ১৮০ms ছাড়ালে slow, কম হলে নয় (LAN-এ সাধারণত <৩০ms)', () {
      expect(CallQuality.fromStats([pair('0.179')], now: t0)!.slow, isFalse);
      expect(CallQuality.fromStats([pair('0.181')], now: t0)!.slow, isTrue);
    });

    test('কিছুই না-মিললে "গুণমান মাপা যায়নি"', () {
      final q = CallQuality(at: t0);
      expect(q.label(), 'গুণমান মাপা যায়নি');
      expect(q.lostAnything, isFalse);
    });
  });
}
