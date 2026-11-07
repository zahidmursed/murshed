/// খাঁটি Dart (প্লাগিন-মুক্ত, টেস্টযোগ্য): রিমোট মিডিয়া-স্ট্রিমের রাউটিং-তথ্য।
///
/// কেন আলাদা ফাইল: `flutter test`-এ `flutter_webrtc`-এর `MediaStream` বস্তু
/// তৈরি/পরীক্ষা করা যায় না, অথচ **কোন স্ট্রিমটি ভিডিও রেন্ডারারে বাঁধা হবে**
/// সেটিই ভিডিও-কালো-স্ক্রিনের (টাস্ক #৯৫) মূল সিদ্ধান্ত। তাই সিদ্ধান্তটি
/// প্লাগিন-টাইপের বাইরে রেখেছি: এখানে থাকে শুধু `স্ট্রিম-আইডি → ট্র্যাক-কিন্ড`
/// তালিকা; `CallService`/`WebRtcPeerEngine` নিজেদের `MediaStream` ম্যাপ আলাদা
/// রাখে এবং এই রাউটার শুধু বলে কোন আইডিটি বেছে নিতে হবে।
///
/// মূল কারণ যা এটি ঠিক করে: Android/unified-plan-এ `RTCPeerConnection`-এর
/// `onAddStream` **ফায়ার হয় না** — রিমোট মিডিয়া আসে `onTrack`-এ, প্রতি ট্র্যাকে
/// (সাধারণত অডিও আগে, ভিডিও পরে, প্রায়ই দুটি আলাদা `MediaStream`-এ)। আগের
/// কোড কেবল `onAddStream`-এ `remoteRenderer.srcObject` বাঁধত → অডিও শোনা
/// যেত (প্লাগিন নিজেই অডিও চালায়), ভিডিও কালো থাকত।
class RemoteStreamRouter {
  /// স্ট্রিম-আইডি → সেই স্ট্রিমে দেখা ট্র্যাক-কিন্ড (`'audio'`/`'video'`)।
  final Map<String, List<String>> _kinds = <String, List<String>>{};

  /// `onTrack`-এর প্রতিবারে নতুন স্ট্রিম/কিন্ড **মার্জ** হয় (প্রতিস্থাপন নয়) —
  /// একই স্ট্রিমের অডিও আগে, ভিডিও পরে আসা স্বাভাবিক।
  void addStream(String id, List<String> trackKinds) {
    if (id.isEmpty) return;
    final merged = <String>{...(_kinds[id] ?? const <String>[]), ...trackKinds}.toList()
      ..sort();
    _kinds[id] = merged;
  }

  List<String> kindsOf(String id) =>
      List<String>.unmodifiable(_kinds[id] ?? const <String>[]);

  /// যে-স্ট্রিমে ভিডিও ট্র্যাক আছে তার আইডি (ঢুকাক্রমে প্রথম); না-মিললে `null`।
  ///
  /// `null` মানে **ভিডিও-বিহীন** কল — তখন রেন্ডারার বাঁধার দরকার নেই, অডিও
  /// প্লাগিন নিজেই চালায় (এটিই কারণ অডিও-কল কখনো এই বাগে ধরা পড়েনি)।
  String? get videoStreamId {
    for (final e in _kinds.entries) {
      if (e.value.contains('video')) return e.key;
    }
    return null;
  }

  bool get hasVideo => videoStreamId != null;
  bool get hasAny => _kinds.isNotEmpty;
  Iterable<String> get streamIds => _kinds.keys;

  /// নতুন কলের জন্য (আর `_teardown`-এ) — আগের কলের স্ট্রিম যেন পরের কলে
  /// রেন্ডারারে লেগে না থাকে।
  void clear() => _kinds.clear();
}
