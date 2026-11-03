import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'rtc_peer_engine.dart';

/// গ্রুপ কলে **একজন পিয়ারের** সংযোগ-লজিক (খাঁটি Dart — প্লাগিন ছুঁয়ে না)।
///
/// কেন আলাদা: মেশে প্রতি জোড়ার নিজস্ব SDP-ক্রম আছে, আর ঠিক সেই ক্রমটাই
/// ১-to-১-এ বগ ধরে ফেলেছিল (রিমোট SDP-এর আগে ICE এলে `addCandidate` ব্যর্থ;
/// ক্যালি ধরার আগে offer এলে `setRemoteDescription`-এর জায়গা থাকে না)।
/// প্রতি-পিয়ার স্টেট আলাদা বস্তু না-হলে এই নিয়মগুলো চার-পাশে মিশে যেত।
///
/// ভূমিকা-নিয়ম (glare এড়ানোর একটাই নিয়ম): **যে পরে যোগ দেয়, সেই offer করে**।
/// অতএব এই লিংকে `handleOffer()` এলে অ্যাংসার, আর `makeOffer()` নিজে শুরু
/// করলে অফার — দুটোই একই লিংকে কখনো ঘটে না।
class CallPeerLink {
  final String peerId;
  final RtcPeerEngine engine;

  /// সিগন্যাল পাঠানোর হুক (`to` বসানোর দায় CallService-এর)।
  final void Function(Map<String, dynamic> signal) send;

  /// ICE প্রার্থী রিমোট SDP-এর আগে এলে ধরে রাখা হয় — ৪০-এর বেশি নয় (ফোনের
  /// মেমোরি; ১-to-১-এর `_pendingIce`-এর একই সীমা)।
  static const int maxPendingIce = 40;

  final List<RtcIce> _pendingIce = <RtcIce>[];
  bool remoteReady = false;
  bool hasRemoteMedia = false;
  bool failed = false;

  /// টাইল/ডিবাগের জন্য: কতগুলো ICE মুলতুবি ছিল
  int get bufferedIce => _pendingIce.length;

  CallPeerLink({
    required this.peerId,
    required this.engine,
    required this.send,
  }) {
    engine.setOnLocalIce((ice) => send({
          'event': 'ice',
          'payload': ice.toJson(),
        }));
    engine.setOnRemoteMedia(() {
      hasRemoteMedia = true;
      onRemoteMedia?.call();
    });
    engine.setOnFailed(() {
      failed = true;
      onFailed?.call();
    });
  }

  // UI-তে notifyListeners-এর জন্য হুক (CallService বসায়)
  void Function()? onRemoteMedia;
  void Function()? onFailed;

  bool get started => engine.started;

  Future<void> ensureStarted() async {
    if (!engine.started) await engine.start();
  }

  /// নিজের offer তৈরি করে পাঠাই (আমি পরে যোগ দিয়েছি / আমন্ত্রণের পর)।
  ///
  /// দ্রষ্টব্য: `createOffer()` ই ইঞ্জিনের ভেতর `setLocalDescription` সারে
  /// (`WebRtcPeerEngine`-এ মাপা আচরণ), তাই এখানে আলাদা setLocalDescription লাগে না।
  Future<void> makeOffer({bool video = false}) async {
    await ensureStarted();
    final offer = await engine.createOffer(video: video);
    if (offer == null) return;
    send({'event': 'offer', 'payload': offer.toJson()});
  }

  /// ওপাশের offer: অ্যাংসার তৈরি করে পাঠাই।
  ///
  /// লিংক এখনো তৈরি না-হলেও চলে — offer-ই নতুন লিংকের সংকেত।
  Future<void> handleOffer(RtcSdp offer) async {
    await ensureStarted();
    if (!remoteReady) {
      await engine.setRemoteDescription(offer);
      remoteReady = true;
      await _flushIce();
    }
    final answer = await engine.createAnswer();
    if (answer == null) return;
    send({'event': 'answer', 'payload': answer.toJson()});
  }

  Future<void> handleAnswer(RtcSdp answer) async {
    await ensureStarted();
    await engine.setRemoteDescription(answer);
    remoteReady = true;
    await _flushIce();
  }

  Future<void> handleIce(RtcIce ice) async {
    if (!remoteReady) {
      if (_pendingIce.length < maxPendingIce) _pendingIce.add(ice);
      return;
    }
    try {
      await engine.addIceCandidate(ice);
    } catch (_) {
      // একটা প্রার্থী না-বসলে WebRTC বাকিগুলো দিয়েই চালু হয়
    }
  }

  Future<void> _flushIce() async {
    final waiting = List<RtcIce>.from(_pendingIce);
    _pendingIce.clear();
    for (final c in waiting) {
      try {
        await engine.addIceCandidate(c);
      } catch (_) {}
    }
  }

  /// রেন্ডারার বাঁধা (ভিডিও টাইল) — অডিও প্লাগিন নিজেই চালায়
  Future<void> bindRenderer(RTCVideoRenderer? renderer) =>
      engine.bindRenderer(renderer);

  Future<RtcLinkStats?> sampleStats() => engine.sampleStats();

  Future<void> stop() async {
    _pendingIce.clear();
    remoteReady = false;
    hasRemoteMedia = false;
    await engine.close();
  }
}
