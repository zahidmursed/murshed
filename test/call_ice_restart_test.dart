import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/services/call_ice_restart.dart';

/// নেট-হান্ডওভারে ICE-পুনঃস্থাপনের নিয়ম (খাঁটি Dart)।
///
/// কেন গুরুত্বপূর্ণ: ভুল নিয়মে দুই পাশ একসাথে offer দিলে (glare) SDP-রাজ্য
/// আটকে গিয়ে কল আরও নষ্ট হয়; আবার সীমাহীন চেষ্টা করলে কল কখনোই সৎভাবে
/// `failed` হয় না। এই পরীক্ষা দুটোই পাহারা দেয়।
void main() {
  test('গ্লেয়ার-মুক্ত ভূমিকা: কেবল ডাকিনীই offer শুরু করে', () {
    expect(CallIceRestartPolicy.isInitiator(outgoing: true), isTrue);
    expect(CallIceRestartPolicy.isInitiator(outgoing: false), isFalse);
  });

  test('প্রথমে ৩ সে. ছাড়, তারপর ছোট ফাঁক — অকারণ renegotiation নয়', () {
    expect(CallIceRestartPolicy.waitBeforeAttempt(0),
        CallIceRestartPolicy.firstGrace);
    expect(CallIceRestartPolicy.firstGrace, const Duration(seconds: 3));
    expect(CallIceRestartPolicy.waitBeforeAttempt(1),
        CallIceRestartPolicy.retryGap);
    expect(CallIceRestartPolicy.waitBeforeAttempt(2),
        CallIceRestartPolicy.retryGap);
  });

  test('সর্বোচ্চ ৩ চেষ্টা — তারপর সৎভাবে কল শেষ', () {
    expect(CallIceRestartPolicy.maxAttempts, 3);
    expect(CallIceRestartPolicy.canRetry(0), isTrue);
    expect(CallIceRestartPolicy.canRetry(1), isTrue);
    expect(CallIceRestartPolicy.canRetry(2), isTrue);
    expect(CallIceRestartPolicy.canRetry(3), isFalse);
    expect(CallIceRestartPolicy.canRetry(4), isFalse);
  });

  test('নজরদারি-সময় চেষ্টা-ক্রমে বাড়ে; সীমার বাইরে শেষ মানটিই', () {
    expect(CallIceRestartPolicy.watchdogFor(1), const Duration(seconds: 6));
    expect(CallIceRestartPolicy.watchdogFor(2), const Duration(seconds: 7));
    expect(CallIceRestartPolicy.watchdogFor(3), const Duration(seconds: 8));
    expect(CallIceRestartPolicy.watchdogFor(0), const Duration(seconds: 6));
    expect(CallIceRestartPolicy.watchdogFor(9), const Duration(seconds: 8));
  });
}
