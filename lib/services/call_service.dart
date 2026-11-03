import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../models/call_models.dart';
import '../models/sync_models.dart';
import 'chat_service.dart';
import 'sync_api.dart';
import '../utils/permission_helper.dart';

/// P৪/P৬: অডিও/ভিডিও কল (রাজ্য + মিডিয়া + সিগন্যালিং একসাথে)
///
/// স্তর-বিভাগ:
///  * **রাজ্য** — `CallMachine` (বিশুদ্ধ Dart, `test/call_state_machine_test.dart`-এ পুরো পরীক্ষা)
///  * **সিগন্যাল** — WebSocket `signal` বার্তা (Node সার্ভার রিলে দেয়, PHP পড়ে না)
///  * **রেকর্ড** — PHP (`call_create.php` / `call_state.php`) - SDP/ICE ধরে রাখে না
///
/// LAN-only ICE: `iceServers: []` — শুধু নেটওয়ার্কের host-candidate-ই গ্রহণ,
/// কোনো STUN/TURN সার্ভার ছাড়া (ফিল্ড-সীমাবদ্ধতা)। ভিডিও চাইলে
/// পরিষ্কার LAN দরকার।
class CallService extends ChangeNotifier {
  final CallMachine machine = CallMachine();

  SyncSettings settings;
  MessageSource? _source;
  late SyncApi _api;

  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  MediaStream? _remoteStream;

  /// P৬ ভিডিও রেন্ডারার — শুধু video মোডে ইনিশিয়ালাইজ হয়
  RTCVideoRenderer? localRenderer;
  RTCVideoRenderer? remoteRenderer;

  /// 'offer' আসার আগে 'accept'-এ যায়, offer মুলতুবি থাকলে (ক্যালি রেখে দেয়)
  RTCSessionDescription? _pendingOffer;

  /// `setRemoteDescription`-এর আগে-আসা ICE ক্যান্ডিডেট — WebRTC সিকোয়েন্স
  /// LAN-এ প্রায়ই ভুল ক্রমে আসে; ধরে রেখে পরে বসায়
  final List<RTCIceCandidate> _pendingIce = [];
  bool _remoteReady = false;

  String? lastError;

  /// ভিডিও অন/অফ অবস্থা (P৬)
  bool videoOn = false;

  /// স্পিকার/মিউট (অডিও উভয় মোডে)
  bool speakerOn = false;
  bool muted = false;

  /// UI-তে দেখানো: সংযুক্ত পিয়ারের নাম (যে কোনো দিক থেকে দেখানো)
  String peerName = '';
  String convId = '';

  /// R-৯ ডেলিভারি-নিশ্চিতকরণ (ওপাশের অ্যাপ থেকে `ack` এসেছে কি না)।
  bool ringAcked = false;

  /// প্রেরককে দেখানোর সৎ বার্তা; খালি মানে সমস্যা দেখানোর কিছু নেই।
  /// `unconfirmed` = রিং সকেটে লেখা হয়েছে কিন্তু নিশ্চিতকরণ ফেরেনি —
  /// পুরোনো APK-তে অ্যাক-কোড নেই, তাই এটি কল থামায় না।
  String deliveryNotice = '';

  CallService({required this.settings}) {
    _api = SyncApi(baseUrl: settings.serverUrl, token: settings.token);
  }

  void reconfigure(SyncSettings s) {
    settings = s;
    _api = SyncApi(baseUrl: s.serverUrl, token: s.token);
  }

  /// ChatProvider-এর ws সোর্স সেট করা (signal আদান-প্রদানের পথ)।
  void attachSource(MessageSource? source) {
    _source = source;
  }

  bool get canSignal => _source != null && _source!.connected;
  bool get busy => machine.busy;

  /// ভিডিও কল কি না (P৬)
  bool get isVideo => machine.isVideo;

  /// রিমোট অডিও আছে কি না (P৪ অডিও-অনলি চেক)
  bool get hasRemoteAudio =>
      (_remoteStream?.getAudioTracks().isNotEmpty ?? false);

  CallPhase get phase => machine.phase;
  bool get isRinging => machine.phase == CallPhase.incomingRinging;

  /// চলতি কলের ID — null-safe, খালি স্ট্রিং মানে কল নেই।
  String get callId => machine.callId ?? '';

  // --------------------------------------------------------- কল শুরু
  /// অডিও কল শুরু (ডিফল্ট)। ভিডিও কল চাইলে `placeVideo(...)` ডাকুন।
  Future<bool> place(String targetConv, String calleeId, String peerLabel) =>
      _placeCall(targetConv, calleeId, peerLabel, CallMode.audio);

  /// ভিডিও কল শুরু (P৬)।
  Future<bool> placeVideo(
          String targetConv, String calleeId, String peerLabel) =>
      _placeCall(targetConv, calleeId, peerLabel, CallMode.video);

  Future<bool> _placeCall(
    String targetConv,
    String calleeId,
    String peerLabel,
    CallMode mode,
  ) async {
    lastError = null;
    if (!settings.isLoggedIn) {
      lastError = 'সার্ভারে লগইন করুন (সেটিংস → সার্ভার সিঙ্ক)';
      notifyListeners();
      return false;
    }
    if (!canSignal) {
      lastError = 'কলের জন্য রিয়েলটাইম সার্ভার লাগে — চালু নয়';
      notifyListeners();
      return false;
    }
    if (machine.busy) return false;

    // F5: মাইক আগে চেক করো
    final mic = await PermissionHelper.requestMicrophone();
    if (mic != MicResult.granted) {
      lastError = PermissionHelper.message(mic);
      notifyListeners();
      return false;
    }

    // P৬: ভিডিও কলে ক্যামেরাও লাগে
    if (mode == CallMode.video) {
      final cam = await PermissionHelper.requestCamera();
      if (cam != CameraResult.granted) {
        lastError = PermissionHelper.cameraMessage(cam);
        notifyListeners();
        return false;
      }
    }

    // ১) DB রেকর্ড তৈরি করো (PHP)
    String callId;
    try {
      final r = await _api.chatPost('call_create.php', {
        'conversation_id': targetConv,
        'callee_user_id': calleeId,
        'mode': mode.name, // 'audio' | 'video'
      });
      callId = (r['call_id'] ?? '').toString();
      if (callId.isEmpty) {
        lastError = 'কল শুরু করা যায়নি';
        return false;
      }
    } on SyncApiException catch (e) {
      lastError = e.message;
      notifyListeners();
      return false;
    }

    convId = targetConv;
    peerName = peerLabel;
    machine.startOutgoing(callId, calleeId, DateTime.now(), mode: mode);
    if (mode == CallMode.video) videoOn = true;
    notifyListeners();

    // ২) রিং আগে পাঠাও (mode সহ, ক্যালি জানুক ভিডিও কি না)
    _send({'event': 'ring', 'to': calleeId, 'mode': mode.name});

    // ৩) WebRTC + offer
    try {
      await _initPeer(mode: mode);
      await _makeOffer();
    } catch (e) {
      lastError ??= 'মাইক/ক্যামেরা তৈরি করা যায়নি: $e';
      _sendSignalTo(calleeId, {'event': 'cancel', 'call_id': callId});
      await _fail();
      notifyListeners();
      return false;
    }
    return true;
  }

  // ----------------------------------------------------- সিগন্যাল ইনপুট
  /// ws থেকে আসা `signal` বার্তা — ChatProvider এখানে ঢালে।
  Future<void> handleSignal(Map<dynamic, dynamic> raw) async {
    final s = CallSignal.parse(raw);
    if (s == null) return;
    if (meId.isNotEmpty && s.from == meId) return; // নিজের রিলে-করা বার্তা নয়
    final now = DateTime.now();

    switch (s.event) {
      case 'ring':
        // R-৯: অ্যাপটি ডাক *পেয়েছে* — প্রেরককে সেটি জানিয়ে দেওয়া হয় (সার্ভার
        // ৬ সে. নজর রেখেছিল)। ডুপ-রিং হলেও অ্যাক দিই: নিরীহ, আর প্রেরকের UI
        // সঠিক থাকে।
        _sendSignalTo(s.from, {'event': 'ack', 'call_id': s.callId});
        final t = machine.receiveIncoming(s.callId, s.from, now, mode: s.mode);
        if (t.accepted) {
          convId = (raw['conv'] ?? '').toString();
          peerName = s.from;
          notifyListeners();
        } else if (t.endReason == CallEndReason.busy) {
          _sendSignalTo(s.from, {'event': 'busy', 'call_id': s.callId});
        }
        break;

      case 'busy':
        if (machine.callId == s.callId) {
          machine.end(CallEndReason.busy, id: s.callId);
          await _teardown();
          notifyListeners();
        }
        break;

      case 'accept':
        // callee ধরেছে — caller এখন answer পাঠাবে
        if (machine.callId == s.callId &&
            machine.phase == CallPhase.outgoingRinging) {
          await _makeAnswer();
          await _reportState('active');
        }
        break;

      case 'offer':
        final p = s.payload;
        final desc = RTCSessionDescription(
            p is Map ? p['sdp']?.toString() : null,
            p is Map ? p['type']?.toString() : null);
        if (machine.phase == CallPhase.incomingRinging) {
          // ক্যালি এখনো ধরে না — offer মুলতুবি রাখি
          _pendingOffer = desc;
        } else {
          if (_pc == null) await _initPeer(mode: machine.mode);
          await _applyRemote(desc);
        }
        break;

      case 'answer':
        final t = machine.onAnswer(s.callId, now);
        if (!t.accepted) return;
        final p2 = s.payload;
        final desc = RTCSessionDescription(
            p2 is Map ? p2['sdp']?.toString() : null,
            p2 is Map ? p2['type']?.toString() : null);
        try {
          await _applyRemote(desc);
        } catch (e) {
          lastError = 'মিডিয়া সেট করা যায়নি: $e';
          await _fail();
        }
        notifyListeners();
        break;

      case 'ice':
        final c = s.payload;
        if (c is! Map) return;
        final cand = RTCIceCandidate(
          c['candidate']?.toString(),
          (c['sdpMid'] ?? c['id'])?.toString(),
          (c['sdpMLineIndex'] as num?)?.toInt(),
        );
        // রিমোট SDP-এর আগে প্রার্থী এলে ধরে রাখি
        if (_pc == null || !_remoteReady) {
          if (_pendingIce.length < 40) _pendingIce.add(cand);
          return;
        }
        try {
          await _pc!.addCandidate(cand);
        } catch (e) {
          debugPrint('addICECandidate failed: $e');
        }
        break;

      case 'hangup':
        machine.end(CallEndReason.remoteHangup, id: s.callId);
        await _teardown();
        await _reportState('ended', endReason: 'remote_hangup');
        notifyListeners();
        break;

      case 'cancel':
        machine.end(CallEndReason.canceled, id: s.callId);
        await _teardown();
        notifyListeners();
        break;

      case 'undelivered':
        // সার্ভারের নিশ্চয়তা: গন্তব্যে পৌঁছানো যায়নি
        if (machine.phase == CallPhase.outgoingRinging &&
            (s.callId.isEmpty || machine.callId == s.callId)) {
          lastError = 'ওপাশের ফোনে কল পৌঁছায়নি — অ্যাপ খোলা ও রিয়েলটাইম সংযুক্ত কি না দেখুন';
          notifyListeners();
        }
        break;

      case 'ack':
        // ওপাশের অ্যাপ ডাকটি পেয়েছে — নীল "পৌঁছেছে" অবস্থা + পুরোনো নোটিশ সরানো
        if (machine.phase == CallPhase.outgoingRinging &&
            (s.callId.isEmpty || machine.callId == s.callId)) {
          ringAcked = true;
          deliveryNotice = '';
          notifyListeners();
        }
        break;

      case 'unconfirmed':
        // সার্ভার রিং লিখেছিল, নিশ্চিতকরণ ফেরেনি। পুরোনো APK-তে অ্যাক-কোড নেই
        // বলে এটি **কল থামায় না** — কেবল সৎ নোটিশ দেখায় (স্কেপ: R-৯)।
        if (machine.phase == CallPhase.outgoingRinging &&
            (s.callId.isEmpty || machine.callId == s.callId)) {
          deliveryNotice =
              'ডাকটি সার্ভার থেকে ওপাশের ফোনে লেখা হয়েছে, কিন্তু নিশ্চিতকরণ ফেরেনি — '
              'সেখানের অ্যাপ পুরোনো সংস্করণের হতে পারে, বা ফোনের সংযোগ ছিঁড়েছে';
          notifyListeners();
        }
        break;
    }
  }

  // ---------------------------------------------------- কলার/ক্যালি UI
  /// ক্যালি: ধরা
  Future<void> accept() async {
    if (machine.phase != CallPhase.incomingRinging) return;
    final mic = await PermissionHelper.requestMicrophone();
    if (mic != MicResult.granted) {
      lastError = PermissionHelper.message(mic);
      await decline();
      return;
    }
    // ভিডিও ইনকামিং হলে ক্যামেরাও লাগবে
    if (machine.isVideo) {
      final cam = await PermissionHelper.requestCamera();
      if (cam != CameraResult.granted) {
        lastError = PermissionHelper.cameraMessage(cam);
        await decline();
        return;
      }
      videoOn = true;
    }
    await _initPeer(mode: machine.mode);
    machine.accept(DateTime.now());
    if (_pendingOffer != null) {
      await _applyRemote(_pendingOffer!);
      _pendingOffer = null;
    }
    await _makeAnswer();
    await _reportState('active');
    notifyListeners();
  }

  /// ক্যালি: অস্বীকার
  Future<void> decline() async {
    if (machine.phase != CallPhase.incomingRinging) return;
    final id = machine.callId;
    machine.end(CallEndReason.declined);
    _sendSignalTo(machine.peerId ?? '', {'event': 'hangup', 'call_id': id ?? ''});
    await _teardown();
    await _reportState('declined');
    notifyListeners();
  }

  /// যেকোনো পাশ: শেষ
  Future<void> hangup() async {
    if (machine.phase == CallPhase.idle || machine.phase == CallPhase.ended) return;
    final id = machine.callId;
    machine.end(CallEndReason.hangup);
    _send({'event': 'hangup', 'call_id': id ?? ''});
    await _teardown();
    final q = quality;
    await _reportState(
      'ended',
      endReason: 'hangup',
      avgRttMs: q?.roundTripMs?.round(),
      maxJitterMs: q?.jitterMs?.round(),
      packetLoss: q?.packetsLost,
    );
    notifyListeners();
  }

  Future<void> toggleMute() async {
    muted = !muted;
    for (final t in _localStream?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = !muted; // enabled=false মানে মিউট
    }
    notifyListeners();
  }

  Future<void> toggleSpeaker() async {
    speakerOn = !speakerOn;
    try {
      await Helper.setSpeakerphoneOn(speakerOn);
    } catch (_) {/* পুরোনো ডিভাইসে না চললেও কল চলবে */}
    notifyListeners();
  }

  /// P৬: ভিডিও ট্র্যাক চালু/বন্ধ (ক্যামেরা ফ্রেম পাঠানো থামে, কল ঝরে না)।
  Future<void> toggleVideo() async {
    if (!machine.isVideo) return;
    videoOn = !videoOn;
    for (final t in _localStream?.getVideoTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = videoOn;
    }
    notifyListeners();
  }

  /// P৬: ফ্রন্ট ↔ রিয়ার ক্যামেরা সুইচ।
  Future<void> switchCamera() async {
    if (!machine.isVideo) return;
    final tracks = _localStream?.getVideoTracks() ?? const <MediaStreamTrack>[];
    if (tracks.isEmpty) return;
    try {
      await Helper.switchCamera(tracks.first);
    } catch (e) {
      debugPrint('switchCamera failed: $e');
    }
  }

  /// রিং-টাইমআউট প্রয়োগ (UI টাইমার থেকে কল করা)
  Future<void> tick() async {
    final t = machine.tick(DateTime.now());
    if (t.accepted) {
      await _teardown();
      await _reportState(t.endReason == CallEndReason.missed ? 'missed' : 'canceled');
      notifyListeners();
    }
  }

  // ----------------------------------------------------------- অভ্যন্তরীণ
  /// নিজের user_id — নিজের রিলে-করা সিগন্যাল উপেক্ষা করতে (ChatProvider দেয়)।
  String meId = '';

  Future<void> _initPeer({CallMode mode = CallMode.audio}) async {
    if (_pc != null) return;
    try {
      final Map<String, dynamic> constraints = {
        'audio': <String, dynamic>{
          'optional': <Map<String, dynamic>>[
            <String, dynamic>{
              'googNoiseSuppression': 'true',
              'googEchoCancellation': 'true',
              'googEchoCancellation2': 'true',
              'googDAEchoCancellation': 'true',
              'echoCancellation': 'true',
              'noiseSuppression': 'true',
              'autoGainControl': 'true',
              'highPerformanceMode': 'true',
              'channelCount': '1',
            },
          ],
          'mandatory': <String, dynamic>{},
        },
        // P৬: ভিডিও কলে 480p (LAN-এ যথেষ্ট, ব্যাটারি কম খায়)
        'video': mode == CallMode.video
            ? <String, dynamic>{
                'facingMode': 'user',
                'width': {'ideal': 480},
                'height': {'ideal': 360},
                'frameRate': {'ideal': 24, 'max': 30},
              }
            : false,
      };
      _localStream = await navigator.mediaDevices.getUserMedia(constraints);
    } catch (e) {
      lastError = mode == CallMode.video
          ? 'মাইক/ক্যামেরা খোলা যায়নি: $e'
          : 'মাইক খোলা যায়নি: $e';
      notifyListeners();
      rethrow;
    }

    // P৬: ভিডিও রেন্ডারার ইনিট
    if (mode == CallMode.video) {
      localRenderer = RTCVideoRenderer();
      remoteRenderer = RTCVideoRenderer();
      await localRenderer!.initialize();
      await remoteRenderer!.initialize();
      localRenderer!.srcObject = _localStream;
    }

    _pc = await createPeerConnection(
        // LAN: কোনো STUN/TURN নেই — host candidate-ই যথেষ্ট
        {'iceServers': <Map<String, dynamic>>[]},
        {'optional': [
          {'DtlsSrtpKeyAgreement': true},
        ]});

    final ls = _localStream!;
    for (final t in ls.getAudioTracks()) {
      await _pc!.addTrack(t, ls);
    }
    // P৬: ভিডিও ট্র্যাকও যোগ করো
    if (mode == CallMode.video) {
      for (final t in ls.getVideoTracks()) {
        await _pc!.addTrack(t, ls);
      }
    }
    await _tuneSenders();

    _pc!.onIceCandidate = (c) {
      _send({'event': 'ice',
          'call_id': machine.callId ?? '',
          'payload': {
            'candidate': c.candidate,
            'sdpMid': c.sdpMid,
            'sdpMLineIndex': c.sdpMLineIndex,
          }});
    };
    _pc!.onAddStream = (s) {
      _remoteStream = s;
      // P৬: রিমোট ভিডিও রেন্ডারারে বাঁধো
      if (mode == CallMode.video && remoteRenderer != null) {
        remoteRenderer!.srcObject = s;
      }
      notifyListeners();
    };
    _pc!.onIceConnectionState = (st) {
      if (st == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        _fail();
      }
    };
    try {
      await Helper.setSpeakerphoneOn(mode == CallMode.video ? true : speakerOn);
      if (mode == CallMode.video) speakerOn = true;
    } catch (_) {}
  }

  /// রিমোট SDP বসানো + আগে ধরা ICE প্রার্থী ছাড়া।
  ///
  /// WebRTC `setRemoteDescription`-এর আগে `addCandidate` করলে ব্যর্থ হয়, অথচ
  /// LAN-এ প্রার্থী প্রায়ই রিমোট SDP-এর আগেই চলে আসে — তাই এক জায়গাতেই ক্রম ঠিক।
  Future<void> _applyRemote(RTCSessionDescription desc) async {
    final pc = _pc;
    if (pc == null) return;
    await pc.setRemoteDescription(desc);
    _remoteReady = true;
    final waiting = List<RTCIceCandidate>.from(_pendingIce);
    _pendingIce.clear();
    for (final c in waiting) {
      try {
        await pc.addCandidate(c);
      } catch (e) {
        debugPrint('flush ICE failed: $e');
      }
    }
  }

  /// Opus বিটরেট/প্রায়োরিটি ঠিক করা। LAN-এ ৩২–৪০ kbps-ই স্পষ্ট কণ্ঠ দেয়।
  Future<void> _tuneSenders() async {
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
          e.maxBitrate = _audioMaxBitrate;
          e.priority = RTCPriorityType.high;
        }
        params.encodings = enc;
        await s.setParameters(params);
      }
    } catch (e) {
      debugPrint('audio tune skipped (ডিফল্ট রেটে চলবে): $e');
    }
  }

  /// UI-তে দেখানো সংযোগ-গুণমান; কল স্ক্রিনের টাইমার প্রতি ২ সেকেন্ডে [sampleQuality]
  /// ডাকে। "দেরি/শব্দ" কোনটির ফল — অনুমান নয়, মাপা সংখ্যা।
  CallQuality? quality;

  static const int _audioMaxBitrate = 40000;

  Future<void> sampleQuality() async {
    final pc = _pc;
    if (pc == null || machine.phase != CallPhase.active) return;
    try {
      final reports = await pc.getStats();
      final q = CallQuality.fromStats(
        reports.map((r) => r.values).toList(),
        now: DateTime.now(),
      );
      if (q == null) return;
      final changed = quality == null ||
          quality!.roundTripMs != q.roundTripMs ||
          quality!.bufferMs != q.bufferMs ||
          quality!.packetsLost != q.packetsLost;
      quality = q;
      if (changed) notifyListeners();
    } catch (e) {
      debugPrint('getStats failed: $e');
    }
  }

  Future<void> _makeOffer() async {
    final pc = _pc;
    if (pc == null) return;
    final offer = await pc.createOffer({
      'offerToReceiveAudio': 1,
      if (machine.isVideo) 'offerToReceiveVideo': 1,
    });
    await pc.setLocalDescription(offer);
    _send({'event': 'offer',
        'call_id': machine.callId ?? '',
        'payload': {'sdp': offer.sdp, 'type': offer.type}});
  }

  Future<void> _makeAnswer() async {
    final pc = _pc;
    if (pc == null) return;
    final answer = await pc.createAnswer();
    await pc.setLocalDescription(answer);
    _sendSignalTo(machine.peerId ?? '', {
      'event': 'accept',
      'call_id': machine.callId ?? '',
    });
    _send({'event': 'answer',
        'call_id': machine.callId ?? '',
        'payload': {'sdp': answer.sdp, 'type': answer.type}});
  }

  Future<void> _fail() async {
    machine.end(CallEndReason.failed);
    await _teardown();
    await _reportState('failed');
    notifyListeners();
  }

  /// সব সিগন্যাল একই conv-এ ব্রডকাস্ট হয়; `to` থাকলে নির্দিষ্ট পিয়ারকে
  void _send(Map<String, dynamic> part) {
    final src = _source;
    if (src == null || convId.isEmpty) return;
    src.send({
      'type': 'signal',
      'conv': convId,
      'call_id': machine.callId ?? '',
      ...part,
    });
  }

  void _sendSignalTo(String toUser, Map<String, dynamic> part) {
    final src = _source;
    if (src == null || convId.isEmpty || toUser.isEmpty) return;
    src.send({
      'type': 'signal',
      'conv': convId,
      'to': toUser,
      'call_id': machine.callId ?? '',
      ...part,
    });
  }

  Future<void> _reportState(
    String state, {
    String? endReason,
    int? avgRttMs,
    int? maxJitterMs,
    int? packetLoss,
  }) async {
    final id = machine.callId;
    if (id == null || id.isEmpty) return;
    try {
      final body = <String, dynamic>{
        'call_id': id,
        'state': state,
        if (endReason != null) 'end_reason': endReason,
        if (avgRttMs != null) 'avg_rtt_ms': avgRttMs,
        if (maxJitterMs != null) 'max_jitter_ms': maxJitterMs,
        if (packetLoss != null) 'packet_loss': packetLoss,
      };
      await _api.chatPost('call_state.php', body);
    } on SyncApiException catch (e) {
      debugPrint('call_state failed: ${e.code} ${e.message}');
    }
  }

  Future<void> _teardown() async {
    try {
      await _localStream?.dispose();
    } catch (_) {}
    try {
      await _pc?.close();
    } catch (_) {}
    // P৬: ভিডিও রেন্ডারার ডিসপোজ
    try {
      await localRenderer?.dispose();
    } catch (_) {}
    try {
      await remoteRenderer?.dispose();
    } catch (_) {}
    _localStream = null;
    _remoteStream = null;
    _pc = null;
    _pendingOffer = null;
    _pendingIce.clear();
    _remoteReady = false;
    localRenderer = null;
    remoteRenderer = null;
    videoOn = false;
  }

  /// স্ক্রিন বন্ধ হলে/নতুন কলের জন্য
  void startFresh() {
    machine.reset();
    peerName = '';
    convId = '';
    lastError = null;
    quality = null;
    videoOn = false;
    ringAcked = false;
    deliveryNotice = '';
    notifyListeners();
  }

  @override
  void dispose() {
    _teardown();
    super.dispose();
  }
}
