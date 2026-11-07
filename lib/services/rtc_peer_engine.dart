import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'remote_video_route.dart';

/// গ্রুপ কলের (P৯ মেশ) **একটি পিয়ার-সংযোগের** ন্যূনতম চুক্তি।
///
/// কেন অ্যাবস্ট্রাকশন দরকার: SDP/ICE-এর ক্রম-লজিক (কে অফার দেয়, অ্যাংসারের
/// আগে-পরে ICE, মুলতুবি অফার) খাঁটি Dart-তে টেস্ট করতে হয় — `flutter test`-এ
/// `flutter_webrtc` চলে না। তাই লজিক `CallPeerLink`-এ, প্লাগিন-স্পর্শ শুধু
/// [WebRtcPeerEngine]-এ। টেস্টে [RtcPeerEngine]-এর ফেক বসে।
///
/// মেশ-নিয়ম (ডিজাইন §৫): প্রতি পিয়ারের নিজস্ব `RTCPeerConnection`, নিজস্ব
/// ICE-বাফার, নিজস্ব রেন্ডারার; নিজের একটাই লোকাল স্ট্রিম সব PC-তে যোগ হয়
/// (প্রতি লিংকে আলাদা এনকোড = ≤৪ জনে LAN-ে চলার সীমা, CPU ঝুঁকি ডকে লেখা)।
abstract class RtcPeerEngine {
  /// PC তৈরি + নিজের অডিও (ভিডিও হলে সেটিও) ট্র্যাক যোগ।
  Future<void> start();

  Future<RtcSdp?> createOffer({bool video = false});
  Future<RtcSdp?> createAnswer();
  Future<void> setRemoteDescription(RtcSdp sdp);
  Future<void> addIceCandidate(RtcIce ice);

  /// রিমোট মিডিয়া এই রেন্ডারে বাঁধে (গ্রুপ-টাইলের ভিডিও)। অডিও প্লাগিন
  /// নিজেই চালু করে — রেন্ডারার না-থাকলেও শোনা যায়।
  Future<void> bindRenderer(RTCVideoRenderer? renderer);

  /// গুণমান-নমুনা; ডেটা না-মিললে null।
  Future<RtcLinkStats?> sampleStats();

  Future<void> close();

  /// নতুন স্থানীয় ICE প্রার্থী (সিগন্যাল হিসেবে ওপাশে পাঠাতে হয়)।
  void setOnLocalIce(void Function(RtcIce ice)? cb);

  /// রিমোট স্ট্রিম এসেছে — টাইলে "কথা চলছে" দেখাতে।
  void setOnRemoteMedia(void Function()? cb);

  /// ICE কানেকশন ব্যর্থ (লিংক ভাঙা — টাইলে লাল দেখানোর ইঙ্গিত)।
  void setOnFailed(void Function()? cb);

  bool get started;
}

/// SDP এক জোড়া (type + sdp) — সিগন্যাল-ফ্রেমের `payload`-এর সঙ্গে হুবহু মেলে।
class RtcSdp {
  final String type; // 'offer' | 'answer'
  final String sdp;
  const RtcSdp(this.type, this.sdp);

  static RtcSdp? fromPayload(Object? p) {
    if (p is! Map) return null;
    final s = p['sdp']?.toString();
    final t = p['type']?.toString();
    if (s == null || s.isEmpty || t == null || t.isEmpty) return null;
    return RtcSdp(t, s);
  }

  Map<String, dynamic> toJson() => {'sdp': sdp, 'type': type};
}

/// ICE প্রার্থী — সিগন্যাল-ফ্রেমের `payload` ফর্মেই আসে/যায়।
class RtcIce {
  final String? candidate;
  final String? mid;
  final int? index;
  const RtcIce(this.candidate, this.mid, this.index);

  static RtcIce? fromPayload(Object? p) {
    if (p is! Map) return null;
    final c = p['candidate']?.toString();
    if (c == null || c.isEmpty) return null;
    return RtcIce(c,
        (p['sdpMid'] ?? p['id'])?.toString(),
        (p['sdpMLineIndex'] as num?)?.toInt());
  }

  Map<String, dynamic> toJson() =>
      {'candidate': candidate, 'sdpMid': mid, 'sdpMLineIndex': index};
}

class RtcLinkStats {
  final int? roundTripMs;
  final int? jitterMs;
  final int? packetsLost;
  const RtcLinkStats({this.roundTripMs, this.jitterMs, this.packetsLost});
}

/// [RtcPeerEngine]-এর বাস্তব ইমপ্লিমেন্টেশন — LAN-only (কোনো STUN/TURN নেই),
/// ঠিক ১-to-১ পথের (`call_service.dart`) মতোই কনফিগ, কারণ P৪/P৬ সেটিই
/// ফোনে যাচাই হয়েছে।
class WebRtcPeerEngine implements RtcPeerEngine {
  final MediaStream localStream;
  final bool wantVideo;

  RTCPeerConnection? _pc;
  RTCVideoRenderer? _renderer;
  MediaStream? _remoteStream;

  /// #৯৫: `onTrack`-এ আসা স্ট্রিমগুলো (আইডি → স্ট্রিম) + কোনটিতে ভিডিও আছে
  /// তার খাঁটি-Dart হিসাব। টাইল-রিফ্রেশে/পুনরায়-বাঁধায় (`bindRenderer`) এটিই
  /// ঠিক করে কোন স্ট্রিমটি বসবে।
  final Map<String, MediaStream> _streams = <String, MediaStream>{};
  final RemoteStreamRouter _router = RemoteStreamRouter();

  void Function(RtcIce ice)? _onIce;
  void Function()? _onRemote;
  void Function()? _onFailed;

  WebRtcPeerEngine({required this.localStream, this.wantVideo = false});

  @override
  bool get started => _pc != null;

  @override
  Future<void> start() async {
    if (_pc != null) return;
    _pc = await createPeerConnection(
        // LAN: host candidate-ই যথেষ্ট — internet-এ কখনো যাবে না (স্কোপ সিদ্ধান্ত)
        {'iceServers': <Map<String, dynamic>>[]},
        {'optional': [
          {'DtlsSrtpKeyAgreement': true},
        ]});

    for (final t in localStream.getAudioTracks()) {
      await _pc!.addTrack(t, localStream);
    }
    if (wantVideo) {
      for (final t in localStream.getVideoTracks()) {
        await _pc!.addTrack(t, localStream);
      }
    }
    await _tuneAudio();

    _pc!.onIceCandidate = (c) {
      _onIce?.call(RtcIce(c.candidate, c.sdpMid, c.sdpMLineIndex));
    };
    // #৯৫: unified-plan-এ (Android/iOS) `onAddStream` ফায়ার হয় না — ট্র্যাক
    // আসে `onTrack`-এ (অডিও আগে, ভিডিও পরে; দুটি আলাদা স্ট্রিমও হতে পারে)।
    // গ্রুপের টাইল তাই কালো থাকত, আর `hasRemoteMedia`-ও ধরত না। `onAddStream`
    // রাখা হয়েছে পুরোনো plan-B/ডেস্কটপ ফলব্যাক হিসেবে।
    _pc!.onTrack = (RTCTrackEvent ev) {
      if (ev.streams.isEmpty) {
        debugPrint('engine onTrack without stream: kind=${ev.track.kind}');
        return;
      }
      for (final s in ev.streams) {
        _attach(s, trackKind: ev.track.kind);
      }
    };
    _pc!.onAddStream = (s) => _attach(s);
    _pc!.onIceConnectionState = (st) {
      if (st == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        _onFailed?.call();
      }
    };
  }

  /// স্ট্রিম ম্যাপ + [RemoteStreamRouter]-এ ভিডিও-সহ স্ট্রিমটি বেছে নিয়ে
  /// রেন্ডারারে বাঁধে; ভিডিও না-আসা পর্যন্ত অডিও-স্ট্রিমই বাঁধা থাকে (অডিও
  /// প্লাগিন নিজেই চালায়, তাই শোনার ওপর এটির প্রভাব নেই)।
  void _attach(MediaStream s, {String? trackKind}) {
    _streams[s.id] = s;
    _router.addStream(s.id, <String>[
      if (s.getAudioTracks().isNotEmpty) 'audio',
      if (s.getVideoTracks().isNotEmpty) 'video',
      if (trackKind != null && trackKind.isNotEmpty) trackKind,
    ]);
    final pick = _streams[_router.videoStreamId ?? s.id] ?? s;
    _remoteStream = pick;
    final r = _renderer;
    if (r != null) r.srcObject = pick;
    // ভিডিও-বিহীন গ্রুপ-টাইলেও রিমোট স্ট্রিম "ধরা পড়ে" — টাইলের স্ট্যাটাসের জন্য
    _onRemote?.call();
  }

  /// Opus ৪০ kbps + high priority — ১-to-১-এর টিউনিংেরই অনুরূপ (মাপা: LAN-এ স্পষ্ট কণ্ঠ)।
  Future<void> _tuneAudio() async {
    final pc = _pc;
    if (pc == null) return;
    try {
      for (final s in await pc.getSenders()) {
        final t = s.track;
        if (t == null || t.kind != 'audio') continue;
        final params = s.parameters;
        final enc = params.encodings ?? <RTCRtpEncoding>[];
        if (enc.isEmpty) enc.add(RTCRtpEncoding());
        for (final e in enc) {
          e.maxBitrate = 40000;
          e.priority = RTCPriorityType.high;
        }
        params.encodings = enc;
        await s.setParameters(params);
      }
    } catch (_) {
      // প্লাগিন/প্লাটফর্ম ভেদে parameters না-মিললে ডিফল্ট রেটেই চলবে
    }
  }

  @override
  Future<RtcSdp?> createOffer({bool video = false}) async {
    final pc = _pc;
    if (pc == null) return null;
    final offer = await pc.createOffer({
      'offerToReceiveAudio': 1,
      if (video) 'offerToReceiveVideo': 1,
    });
    await pc.setLocalDescription(offer);
    final s = offer.sdp;
    final t = offer.type;
    if (s == null || t == null) return null;
    return RtcSdp(t, s);
  }

  @override
  Future<RtcSdp?> createAnswer() async {
    final pc = _pc;
    if (pc == null) return null;
    final a = await pc.createAnswer();
    await pc.setLocalDescription(a);
    final s = a.sdp;
    final t = a.type;
    if (s == null || t == null) return null;
    return RtcSdp(t, s);
  }

  @override
  Future<void> setRemoteDescription(RtcSdp sdp) async {
    final pc = _pc;
    if (pc == null) return;
    await pc.setRemoteDescription(RTCSessionDescription(sdp.sdp, sdp.type));
  }

  @override
  Future<void> addIceCandidate(RtcIce ice) async {
    final pc = _pc;
    if (pc == null) return;
    await pc.addCandidate(RTCIceCandidate(ice.candidate, ice.mid, ice.index));
  }

  @override
  Future<void> bindRenderer(RTCVideoRenderer? renderer) async {
    // রেন্ডারারের জীবনচক্র টাইল-স্ক্রিনের (initialize/dispose এখানে নয়)।
    // ক্রম যেকোনো হতে পারে — স্ট্রিম আগে এসে থাকলে **#৯৫-নিয়মে ভিডিও-সহ
    // স্ট্রিমটি** এখনই বাঁধি (না-হলে অডিও-স্ট্রিম বেঁধে ভিডিও কালো থাকত),
    // না-আসলে পরে onTrack-এ বাঁধবে।
    _renderer = renderer;
    final pick = _streams[_router.videoStreamId ?? ''] ?? _remoteStream;
    if (renderer != null && pick != null) renderer.srcObject = pick;
  }

  @override
  Future<RtcLinkStats?> sampleStats() async {
    final pc = _pc;
    if (pc == null) return null;
    try {
      final reports = await pc.getStats();
      int? rtt;
      int? jitter;
      int? lost;
      for (final r in reports) {
        final v = r.values;
        if (v['type'] == 'inbound-rtp' ||
            (v['mediaType'] == 'audio' && v['packetsLost'] != null)) {
          final j = (v['jitterBufferDelay'] ?? v['jitter']) as num?;
          if (j != null) jitter = (j.toDouble() * (j.toDouble() < 10 ? 1000 : 1)).round();
          lost = (v['packetsLost'] as num?)?.toInt() ?? lost;
        }
        final c = (v['currentRoundTripTime'] ?? v['roundTripTime']) as num?;
        if (c != null) rtt = (c.toDouble() * 1000).round();
      }
      if (rtt == null && jitter == null && lost == null) return null;
      return RtcLinkStats(roundTripMs: rtt, jitterMs: jitter, packetsLost: lost);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> close() async {
    final pc = _pc;
    _pc = null;
    // #৯৫: লিংক বন্ধ হলে রিমোট স্ট্রিমের হিসাবও শেষ — নাহলে পরের লিংকে
    // আগের পিয়ারের স্ট্রিম বেঁধে ভুল মুখ দেখাত
    _streams.clear();
    _router.clear();
    _remoteStream = null;
    try {
      await pc?.close();
    } catch (_) {}
  }

  @override
  void setOnLocalIce(void Function(RtcIce ice)? cb) => _onIce = cb;
  @override
  void setOnRemoteMedia(void Function()? cb) => _onRemote = cb;
  @override
  void setOnFailed(void Function()? cb) => _onFailed = cb;
}
