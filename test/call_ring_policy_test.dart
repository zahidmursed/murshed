import 'dart:ui' show AppLifecycleState;

import 'package:jamiatussunnah_apps/models/call_models.dart';
import 'package:jamiatussunnah_apps/services/call_ring_policy.dart';
import 'package:flutter_test/flutter_test.dart';

/// P৫ ব্যাকগ্রাউন্ড রিং-নীতি: **কোনো Android/নেটওয়ার্ক ছাড়াই** সিদ্ধান্তের টেবিল।
///
/// এখানেই ফিল্ড-জুকে ভুল হয় ("স্ক্রিন অফে রিং আসে না"), তাই প্রতিটি
/// (লাইফসাইকেল × ফেজ) জোড়ার সিদ্ধান্ত দৃঢ়ভাবে পিন করা — পরে কেউ UI
/// বদলালে ভাঙা সিদ্ধান্ত টেস্টে ধরা পড়বে।
void main() {
  const back = [
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
  ];

  group('ইনকামিং রিং', () {
    test('অ্যাপ সামনে → CallScreen (নোটিফিকেশন দ্বৈত শব্দ করত)', () {
      expect(
        CallRingPolicy.actionFor(
            lifecycle: AppLifecycleState.resumed,
            phase: CallPhase.incomingRinging),
        RingAction.showInApp,
      );
    });

    for (final b in back) {
      test('$b → full-screen-intent নোটিফিকেশন', () {
        expect(
          CallRingPolicy.actionFor(lifecycle: b, phase: CallPhase.incomingRinging),
          RingAction.showNotification,
        );
      });
    }
  });

  group('নেটিভ রিংটোন (#৮২)', () {
    test('অ্যাপ সামনে + ইনকামিং রিং → টোন চলবে (নোটিফিকেশন তখন চুপ)', () {
      expect(
        CallRingPolicy.shouldRing(
            lifecycle: AppLifecycleState.resumed,
            phase: CallPhase.incomingRinging),
        isTrue,
      );
    });

    for (final b in back) {
      test('$b → টোন নয়, নোটিফিকেশন-চ্যানেলই বাজে (দ্বৈত শব্দ এড়াতে)', () {
        expect(
          CallRingPolicy.shouldRing(
              lifecycle: b, phase: CallPhase.incomingRinging),
          isFalse,
        );
      });
    }

    test('নিজের ডাক, চলমান কল আর শেষ — কোনো টোন নয়', () {
      for (final p in [
        CallPhase.outgoingRinging,
        CallPhase.active,
        CallPhase.ended,
        CallPhase.idle,
      ]) {
        expect(
          CallRingPolicy.shouldRing(
              lifecycle: AppLifecycleState.resumed, phase: p),
          isFalse,
          reason: '$p অবস্থায় টোন চললে নিজেই নিজের কলে শব্দ',
        );
      }
    });
  });

  group('আউটগোয়িং রিং ও চলমান কল', () {
    test('ডায়াল আউট সামনে — নোটিফিকেশন নয় (স্ক্রিন তো দেখাচ্ছেই)', () {
      expect(
        CallRingPolicy.actionFor(
            lifecycle: AppLifecycleState.resumed,
            phase: CallPhase.outgoingRinging),
        RingAction.none,
      );
    });

    test('ডায়াল আউট ব্যাকগ্রাউন্ডে — "কল করছি" জানাতে হবে', () {
      expect(
        CallRingPolicy.actionFor(
            lifecycle: AppLifecycleState.paused,
            phase: CallPhase.outgoingRinging),
        RingAction.showNotification,
      );
    });

    test('চলমান কল ব্যাকগ্রাউন্ডে — নোটিফিকেশন (লক-স্ক্রিনে ফিরবার রুট)', () {
      expect(
        CallRingPolicy.actionFor(lifecycle: AppLifecycleState.paused, phase: CallPhase.active),
        RingAction.showNotification,
      );
      expect(
        CallRingPolicy.actionFor(lifecycle: AppLifecycleState.resumed, phase: CallPhase.active),
        RingAction.none,
      );
    });
  });

  group('ক্লিয়ার ও কিপ-অ্যালাইভ', () {
    test('idle/ended → নোটিফিকেশন মোছা; রিং/চলমান → রাখা', () {
      expect(CallRingPolicy.shouldClearNotification(CallPhase.idle), isTrue);
      expect(CallRingPolicy.shouldClearNotification(CallPhase.ended), isTrue);
      expect(CallRingPolicy.shouldClearNotification(CallPhase.incomingRinging), isFalse);
      expect(CallRingPolicy.shouldClearNotification(CallPhase.active), isFalse);
    });

    test('idle/ended-এর অ্যাকশন সবসময় none (যেকোনো লাইফসাইকেলে)', () {
      for (final s in AppLifecycleState.values) {
        expect(CallRingPolicy.actionFor(lifecycle: s, phase: CallPhase.idle),
            RingAction.none);
        expect(CallRingPolicy.actionFor(lifecycle: s, phase: CallPhase.ended),
            RingAction.none);
      }
    });

    test('কল চললে টগল-নিরপেক্ষে service চালাতে হবে (মাঝপথে থামালে কল ভাঙে)', () {
      for (final p in [CallPhase.incomingRinging, CallPhase.outgoingRinging, CallPhase.active]) {
        expect(
          CallRingPolicy.shouldRunKeepAlive(
              enabled: false, loggedIn: false, phase: p),
          isTrue,
          reason: '$p অবস্থায় service থামা ঠিক নয়',
        );
      }
    });

    test('টগল-অন + লগইন → service; টগল-অফ বা লগ-আউট → থামে', () {
      expect(
        CallRingPolicy.shouldRunKeepAlive(
            enabled: true, loggedIn: true, phase: CallPhase.idle),
        isTrue,
      );
      expect(
        CallRingPolicy.shouldRunKeepAlive(
            enabled: false, loggedIn: true, phase: CallPhase.idle),
        isFalse,
      );
      expect(
        CallRingPolicy.shouldRunKeepAlive(
            enabled: true, loggedIn: false, phase: CallPhase.idle),
        isFalse,
        reason: 'লগ-আউটে ব্যাকগ্রাউন্ড-কিপার চলবে না (টোকেন-মুক্ত প্রসেস)',
      );
    });

    test('isInCall — শুধু রিং/ডায়াল/চলমান তিনটোই', () {
      expect(CallRingPolicy.isInCall(CallPhase.idle), isFalse);
      expect(CallRingPolicy.isInCall(CallPhase.ended), isFalse);
      expect(CallRingPolicy.isInCall(CallPhase.active), isTrue);
    });

    test('#৮৯ signalPollInterval — ws-চলতি/লগ-আউটে টান একেবারেই না', () {
      for (final phase in CallPhase.values) {
        expect(
            CallRingPolicy.signalPollInterval(
                degraded: false,
                loggedIn: true,
                lifecycle: AppLifecycleState.resumed,
                phase: phase),
            isNull,
            reason: 'ws ঠিক থাকলে HTTP টান অর্থহীন ($phase)');
        expect(
            CallRingPolicy.signalPollInterval(
                degraded: true,
                loggedIn: false,
                lifecycle: AppLifecycleState.resumed,
                phase: phase),
            isNull,
            reason: 'লগ-আউটে টান মানে প্রতি বারেই ৪০১ ($phase)');
      }
    });

    test('#৮৯ signalPollInterval — কলে ৫ সে., বেকার+সামনে ৬ সে., পেছনে ১৫ সে.',
        () {
      Duration got(CallPhase p, AppLifecycleState l) =>
          CallRingPolicy.signalPollInterval(
              degraded: true, loggedIn: true, lifecycle: l, phase: p)!;

      for (final p in [
        CallPhase.incomingRinging,
        CallPhase.outgoingRinging,
        CallPhase.active
      ]) {
        expect(got(p, AppLifecycleState.resumed), const Duration(seconds: 5),
            reason: 'কল চলছে — দেরি করলে কল ভাঙে ($p)');
        expect(got(p, AppLifecycleState.paused), const Duration(seconds: 5));
      }
      expect(got(CallPhase.idle, AppLifecycleState.resumed),
          const Duration(seconds: 6));
      expect(got(CallPhase.ended, AppLifecycleState.resumed),
          const Duration(seconds: 6));
      expect(got(CallPhase.idle, AppLifecycleState.paused),
          const Duration(seconds: 15));
      expect(got(CallPhase.idle, AppLifecycleState.inactive),
          const Duration(seconds: 15),
          reason: 'inactive-ও ব্যাকগ্রাউন্ড — দ্বৈত শব্দ/ব্যাটারি একই নিয়ম');
    });

    test('isForeground — শুধু resumed; inactive-ও ব্যাকগ্রাউন্ড (কল-ডায়ালগ ঢাকে)', () {
      expect(CallRingPolicy.isForeground(AppLifecycleState.resumed), isTrue);
      expect(CallRingPolicy.isForeground(AppLifecycleState.inactive), isFalse);
      expect(CallRingPolicy.isForeground(AppLifecycleState.paused), isFalse);
    });
  });

  // টাস্ক #৯৪ — ভিডিও `getUserMedia` ব্যর্থতার পুনরায়-চেষ্টার নীতি।
  // ঐতিহাসিক প্রমাণ (০৭/Nov, `call_events`-এর ক্রম মেপে): ৩টি ভিডিও ডাক
  // `create → ringing`-এর ১ সেকেন্ডের মধ্যেই `ringing → failed` হয়েছে,
  // লেখক **ডাকিনী** (মানে ক্যালি কিছুই করেনি → ব্যর্থতা `getUserMedia`-তে,
  // ICE-তে নয়); আর ১৫ সে. বিরতির পরের ভিডিও ডাকটি ৩৮ সে. চলেছিল।
  // অর্থাৎ আগের কলের ক্যামেরা ছাড়তে ~১ সে. লেগে যায় — তাই ভিডিতে ১ বার
  // বিলম্বিত চেষ্টা, অডিওতে নয়।
  group('ক্যামেরা পুনরায়-চেষ্টা (shouldRetryCameraOpen)', () {
    test('ভিডিও, প্রথম ব্যর্থতা → হ্যাঁ (একবারই)', () {
      expect(CallRingPolicy.shouldRetryCameraOpen(
          mode: CallMode.video, attempt: 0), isTrue);
      expect(CallRingPolicy.shouldRetryCameraOpen(
          mode: CallMode.video, attempt: 1), isFalse,
          reason: 'অনেক চেষ্টা = ব্যবহারকারী অপেক্ষা করে, আর কল ভাঙে');
    });

    test('অডিও → কখনো না (পথটি ফোনে যাচাই-করা, দেরি করানোর দরকার নেই)', () {
      for (final a in [0, 1, 2]) {
        expect(CallRingPolicy.shouldRetryCameraOpen(
            mode: CallMode.audio, attempt: a), isFalse);
      }
    });

    test('maxAttempts=0 দিলে পুরো পথ বন্ধ (ডিবাগ-কিল সুইচ)', () {
      expect(CallRingPolicy.shouldRetryCameraOpen(
          mode: CallMode.video, attempt: 0, maxAttempts: 0), isFalse);
    });
  });
}
