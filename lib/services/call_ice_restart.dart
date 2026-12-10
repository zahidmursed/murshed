/// ১-to-১ কলে **নেট-হান্ডওভারে ICE পুনঃস্থাপন** (নতুন নিয়ম, খাঁটি Dart)।
///
/// কেন দরকার: ফোন Wi-Fi ↔ মোবাইল-ডেটা বদলালে, হটস্পট বদলালে বা রাউটার
/// রিস্টার্টে বর্তমান ICE-জোড়া মরে যায় — `flutter_webrtc` তখন
/// `disconnected`/`failed` দেয়, অথচ দুই পাশের অ্যাপ জীবিত। আগে `failed`
/// এলেই কল **শেষ** হয়ে যেত; এখন একই `RTCPeerConnection`-এ নতুন ICE
/// credentials দিয়ে (`restartIce()`) কথা ফিরিয়ে আনা হয় — নতুন কল নয়।
///
/// গ্লেয়ার (দুই পাশে একসাথে offer) এড়াতে ভূমিকা স্থির: **শুধু ডাকিনী**
/// (caller) renegotiation offer পাঠায়। ক্যালি সমস্যা টের পেলে ডাকিনীকে
/// `ice_restart` **অনুরোধ** পাঠায়; ডাকিনীই আসল offer/answer চালায়।
///
/// এখানে শুধু নিয়ম/সময় — প্লাগিন-স্পর্শ [CallService]-এ, তাই এই ফাইলটি
/// `flutter test`-এ সরাসরি পরীক্ষা করা যায়।
library;

class CallIceRestartPolicy {
  /// একই কলের জন্য সর্বোচ্চ কতবার চেষ্টা — তারপর সৎভাবে `failed`।
  static const int maxAttempts = 3;

  /// প্রথম `disconnected`-এর পর কতক্ষণ অপেক্ষা (নিজে সেরে উঠতে পারে)।
  static const Duration firstGrace = Duration(seconds: 3);

  /// ব্যর্থ চেষ্টার পরের চেষ্টার ফাঁক।
  static const Duration retryGap = Duration(seconds: 2);

  /// প্রতি চেষ্টার নজরদারি — এতে সংযোগ না-ফিরলে পরের চেষ্টা/শেষ।
  static const List<Duration> attemptTimeouts = <Duration>[
    Duration(seconds: 6),
    Duration(seconds: 7),
    Duration(seconds: 8),
  ];

  static bool canRetry(int attemptsMade) => attemptsMade < maxAttempts;

  /// [attemptsMade] = এখন পর্যন্ত শুরু করা চেষ্টা (০ = কিছুই হয়নি)।
  static Duration waitBeforeAttempt(int attemptsMade) =>
      attemptsMade == 0 ? firstGrace : retryGap;

  /// [attemptsMade] = এইমাত্র শুরু করা চেষ্টার ক্রম (১-ভিত্তিক)।
  static Duration watchdogFor(int attemptsMade) {
    if (attemptsMade <= 1) return attemptTimeouts[0];
    if (attemptsMade == 2) return attemptTimeouts[1];
    return attemptTimeouts[2];
  }

  /// গ্লেয়ার-মুক্ত ভূমিকা: কেবল ডাকিনী offer করে; শুন্য দিকে ক্যালি অনুরোধ।
  static bool isInitiator({required bool outgoing}) => outgoing;
}
