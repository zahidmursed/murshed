import 'dart:ui' show AppLifecycleState;

import '../models/call_models.dart';

/// **ব্যাকগ্রাউন্ড রিং-নীতি** (P৫ / রোডম্যাপ ধাপ ৫) — খাঁটি ফাংশন, Android ছাড়াই
/// টেস্ট করা যায় (`test/call_ring_policy_test.dart`)।
///
/// সমস্যা (মাপা ফিল্ড-ডেটা): স্ক্রিন অফ/অ্যাপ ব্যাকগ্রাউন্ডে থাকলে Doze ws
/// সকেট ঠান্ডা করে → `ring` হয়তো পৌঁছায়ই না, অথবা পৌঁছালেও স্ক্রিন জ্বলে না।
/// সমাধান তিন স্তরে, আর প্রতিটি স্তরেই **কী দেখানো উচিত** তার সিদ্ধান্ত আলাদা —
/// এই ফাইলটা কেবল সেই সিদ্ধান্তটুকু রাখে:
///
///  * অ্যাপ সামনে (resumed) → `CallScreen`-ই যথেষ্ট; নোটিফিকেশন দ্বৈত শব্দ করত
///  * অ্যাপ পেছনে/স্ক্রিন অফ → **full-screen-intent** নোটিফিকেশন (লক-স্ক্রিনে রিং UI)
///  * কল শেষ → নোটিফিকেশন মোছা + foreground service থামা
///
/// ⚠️ নীতির সীমা (ব্যবহারকারীকে বারবার বলেছি): অ্যাপ **সম্পূর্ণ মেরে ফেলা**
/// (recents-এ swipe) হলে কিছুই পৌঁছাবে না — এই LAN-সংস্করণে FCM/push নেই, তাই
/// কোনো নোটিফিকেশন-টেলগ্রাফ নেই। Foreground service শুধু "ব্যাকগ্রাউন্ডে
/// চলছে"-অবস্থায় সকেট Doze-এ মরা আটকায়।
enum RingAction {
  /// কিছুই দেখানো হবে না।
  none,

  /// `CallScreen`-এ রিং UI দেখাও (অ্যাপ সামনে)।
  showInApp,

  /// নেটিভ full-screen-intent নোটিফিকেশন (অ্যাপ পেছনে/স্ক্রিন অফ)।
  showNotification,
}

class CallRingPolicy {
  const CallRingPolicy._();

  /// অ্যাপ "দৃশ্যমান" কি না — `inactive` (পার্শিয়াল: কল-ডায়ালগ/নোটিফিকেশন-শেড)
  /// ও `paused`/`hidden` (স্ক্রিন অফ) তিনটোতেই `CallScreen` দেখা যায় না,
  /// তাই সেগুলো ব্যাকগ্রাউন্ড ধরা হয়।
  static bool isForeground(AppLifecycleState s) =>
      s == AppLifecycleState.resumed;

  /// নেটিভ **রিংটোন/ভাইব্রেশন** চলবে কি না (#৮২)।
  ///
  ///  * অ্যাপ সামনে + ইনকামিং রিং → হ্যাঁ: এই অবস্থায় নোটিফিকেশন-চ্যানেল বাজে
  ///    না (নীতিতে `showInApp`), তাই শব্দের একমাত্র উৎস এটিই — আগে টোন-ই
  ///    ছিল না, ফলে "কলের স্ক্রিন এলো, শব্দ হলো না" রিপোর্ট আসত
  ///  * অ্যাপ পেছনে/স্ক্রিন অফ → না: সেটি নোটিফিকেশন চ্যানেলই করে (একসঙ্গে
  ///    দুটো চললে দ্বৈত-শব্দ)
  ///  * Accept/Decline/টাইমআউট/আউটগোয়িং → কখনো না (নিজের ডাকের জন্য টোন নয়)
  static bool shouldRing({
    required AppLifecycleState lifecycle,
    required CallPhase phase,
  }) =>
      isForeground(lifecycle) && phase == CallPhase.incomingRinging;

  /// [lifecycle] — অ্যাপের অবস্থা; [phase] — কল-স্টেট-মেশিনের পর্যায়।
  static RingAction actionFor({
    required AppLifecycleState lifecycle,
    required CallPhase phase,
  }) {
    final front = isForeground(lifecycle);
    switch (phase) {
      case CallPhase.incomingRinging:
        return front ? RingAction.showInApp : RingAction.showNotification;

      // ক্যালির নিজের আউটগোয়িং রিং-ও ব্যাকগ্রাউন্ডে হলে জানা দরকার: ফোন লক
      // করে রাখা অবস্থায় কল করলে "কল করছি" না-দেখলে মনে হয় অ্যাপ হ্যাং করেছে
      case CallPhase.outgoingRinging:
        return front ? RingAction.none : RingAction.showNotification;

      // কল চলছে — শব্দ শোনা যাচ্ছে, কিন্তু লক-স্ক্রিন থেকে ফিরে আসার জন্য
      // (মিউট/কাট বোতাম হাতের কাছে) নোটিফিকেশনটা থাকলে কাজে লাগে
      case CallPhase.active:
        return front ? RingAction.none : RingAction.showNotification;

      case CallPhase.idle:
      case CallPhase.ended:
        return RingAction.none;
    }
  }

  /// রিং/কল-নোটিফিকেশন মোছা যাবে কি না — কল আর চলছে না-থাকলেই হ্যাঁ।
  static bool shouldClearNotification(CallPhase phase) =>
      phase == CallPhase.idle || phase == CallPhase.ended;

  /// Foreground service (প্রসেস-কিপার) চলবে কি না।
  ///
  /// [enabled] = ব্যবহারকারীর সেটিংস-টগল, [loggedIn] = সেশন আছে,
  /// [inCall] = কোনো কল রিং/চলছে।
  ///
  /// কেন টগল: সবসময় চালু থাকলে নোটিফিকেশন-শেডে স্থায়ী "চলছে" ব্যাজ থাকে —
  /// অফিসে সেটি সবাই চান না। টগল-অন থাকলেও শুধু লগ-ইন অবস্থায় চালাই
  /// (লগ-আউটে বন্ধ), আর কল চললে টগল-নিরপেক্ষে চালাই (মাঝপথে থেমে গেলে
  /// কল ভাঙবে)।
  static bool shouldRunKeepAlive({
    required bool enabled,
    required bool loggedIn,
    required CallPhase phase,
  }) =>
      isInCall(phase) || (enabled && loggedIn);

  /// রিং/ডায়াল/চলমান — "কল আছে" বলে গণ্য।
  /// **#৯৪ — ক্যামেরা খোলা ব্যর্থ হলে আরেকবার চেষ্টা** (কতবার)।
  ///
  /// কেন: ০৭/Nov-এর ৩টি ব্যর্থ ভিডিও ডাকের ইভেন্ট-ক্রম মেপে দেখা যায়
  /// `create → ringing`-এর **১ সেকেন্ডের মধ্যেই** `ringing → failed`, আর সেটি
  /// লেখে **ডাকিনী** (ক্যালি কিছুই করে না) — অর্থাৎ ব্যর্থতা `getUserMedia`
  /// (ভিডিও)-তে, ICE-তে নয়। সেই তিনটি ডাকের ঠিক আগে আগের কল শেষ হয়েছিল,
  /// আর ১৫ সে. বিরতির পরের ভিডিও ডাকটি (cb3c1900) **৩৮ সেকেন্ড** চলেছিল —
  /// অর্থাৎ Android-এ ক্যামেরা ছাড়তে ~১ সে. লেগে যায়, পরপর ডাকে সেটি ধরা
  /// ছাড়াই ব্যর্থ হয়। তাই ভিডিওতে একটি বিলম্বিত পুনরায়-চেষ্টা; অডিওতে নয়
  /// (সেটি ফোনে বারবার যাচাই-করা ও ব্যর্থ হলে দেরি করানোর দরকার নেই)।
  static bool shouldRetryCameraOpen({
    required CallMode mode,
    required int attempt,
    int maxAttempts = 1,
  }) =>
      mode == CallMode.video && attempt < maxAttempts;

  static bool isInCall(CallPhase phase) =>
      phase == CallPhase.incomingRinging ||
      phase == CallPhase.outgoingRinging ||
      phase == CallPhase.active;

  /// **#৮৯ (খ): বেকার অবস্থাতেই সিগন্যাল-টানার ছন্দ** — কত অন্তর
  /// `call_signals_pull.php` টানবে (null = একবারও না)।
  ///
  /// কেন দরকার: +৮১-এর পুলিং ছিল কেবল `isInCall()`-এ, মানে **যে ফোন ডাক
  /// শুনবে সে কলে নেই, তাই সে টানে না** — ডাকিনী পুলিং-পথে সার্ভারে সিগন্যাল
  /// লেখার ব্যবস্থা (+৮২ ধাপ ১) করেও গন্তব্য সেটি পড়ত না। ws-এর বিকল্প হতে
  /// হলে বেকার অবস্থাতেও টান দরকার।
  ///
  /// ছন্দ বাছাই (ব্যবহার + ব্যাটারি/ট্র্যাফিকের মাঝে):
  ///  * ws ঠিক আছে (`!degraded`) → **null**: একটাও রিকোয়েস্ট নয় (সব ws-তেই আসে)
  ///  * লগ-আউট → null (টোকেন-বিহীন টান মানে প্রতি বারেই ৪০১)
  ///  * কল চলছে → ৫ সে. (কাটা/রুজ/ICE দেরি করলে কল ভাঙে)
  ///  * বেকার + সামনে → ৬ সে. (ডাক ঢুকতে সর্বোচ্চ ~৬ সে. দেরি — মানুষ ধরার
  ///    আগে রিং-স্ক্রিন আসলেই চলবে)
  ///  * বেকার + পেছনে/স্ক্রিন অফ → ১৫ সে. (Doze-বান্ধব; CallGuard চললে প্রসেস
  ///    বাঁচে, তবু ব্যাটারি খরচ কমাতে ছন্দ কম)
  ///
  /// মাপা ট্র্যাফিক: প্রতি টান ~৭৭–৯০ বাইট JSON (ফাঁকা আউটবক্স), ১৫ সে. ছন্দে
  /// ≈ ৪ রিকোয়েস্ট/মিনিট — বার্তা-পুলিং (৪ সে.)-এর পাশে নগণ্য।
  static Duration? signalPollInterval({
    required bool degraded,
    required bool loggedIn,
    required AppLifecycleState lifecycle,
    required CallPhase phase,
  }) {
    if (!degraded || !loggedIn) return null;
    if (isInCall(phase)) return const Duration(seconds: 5);
    return isForeground(lifecycle)
        ? const Duration(seconds: 6)
        : const Duration(seconds: 15);
  }
}
