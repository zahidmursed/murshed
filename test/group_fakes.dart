/// গ্রুপ কলের (P৯) টেস্ট-ফেক — `flutter test`-এ `flutter_webrtc`/নেটওয়ার্ক চলে না,
/// তাই ইঞ্জিন, API ও ট্রান্সপোর্ট তিনটাই এখানে নকল করা। স্টেট-লজিক ও সিগন্যাল-ক্রম
/// আসল `CallService`/`CallPeerLink`-এরই চলে; শুধু প্লাগিন-স্পর্শ প্রতিস্থাপিত।
library;

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/services/call_service.dart';
import 'package:jamiatussunnah_apps/services/chat_service.dart';
import 'package:jamiatussunnah_apps/services/rtc_peer_engine.dart';
import 'package:jamiatussunnah_apps/services/sync_api.dart';

class FakeEngine implements RtcPeerEngine {
  final String peerId;
  final List<String> log = <String>[];
  final List<RtcIce> addedIce = <RtcIce>[];
  RtcSdp? remote;
  bool startedFlag = false;
  bool closed = false;
  void Function(RtcIce ice)? iceCb;
  void Function()? remoteCb;
  void Function()? failedCb;

  FakeEngine(this.peerId);

  @override
  bool get started => startedFlag;

  @override
  Future<void> start() async {
    startedFlag = true;
    log.add('start');
  }

  @override
  Future<RtcSdp?> createOffer({bool video = false}) async {
    log.add('offer${video ? '/video' : ''}');
    return RtcSdp('offer', 'sdp-offer-$peerId');
  }

  @override
  Future<RtcSdp?> createAnswer() async {
    log.add('answer');
    return RtcSdp('answer', 'sdp-answer-$peerId');
  }

  @override
  Future<void> setRemoteDescription(RtcSdp sdp) async {
    log.add('setRemote/${sdp.type}');
    remote = sdp;
  }

  @override
  Future<void> addIceCandidate(RtcIce ice) async {
    log.add('ice');
    addedIce.add(ice);
  }

  @override
  Future<void> bindRenderer(RTCVideoRenderer? renderer) async => log.add('bind');

  @override
  Future<RtcLinkStats?> sampleStats() async =>
      const RtcLinkStats(roundTripMs: 42, jitterMs: 7, packetsLost: 1);

  @override
  Future<void> close() async {
    closed = true;
    log.add('close');
  }

  @override
  void setOnLocalIce(void Function(RtcIce ice)? cb) => iceCb = cb;
  @override
  void setOnRemoteMedia(void Function()? cb) => remoteCb = cb;
  @override
  void setOnFailed(void Function()? cb) => failedCb = cb;

  void emitIce(String c) => iceCb?.call(RtcIce(c, '0', 0));
  void emitRemote() => remoteCb?.call();
}

class FakeApi extends SyncApi {
  final List<Map<String, dynamic>> posts = <Map<String, dynamic>>[];

  /// #৮৩ — `chatGet` কল (সিগন্যাল-পোলিং) ও স্ক্রিপ্টেড ফেরত
  final List<Map<String, dynamic>> gets = <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> getReplies = <Map<String, dynamic>>[];

  String callId = 'CALL-1';

  FakeApi() : super(baseUrl: 'http://127.0.0.1/Jamiatussunnah_apps');

  @override
  Future<Map<String, dynamic>> chatGet(String file,
      [Map<String, String>? query, int timeoutMs = 20000]) async {
    gets.add(<String, dynamic>{'file': file, ...?query});
    if (getReplies.isNotEmpty) return getReplies.removeAt(0);
    return <String, dynamic>{'ok': true};
  }

  @override
  Future<Map<String, dynamic>> chatPost(
      String file, Map<String, dynamic> body,
      [int timeoutMs = 20000]) async {
    posts.add(<String, dynamic>{'file': file, ...body});
    return <String, dynamic>{'ok': true, 'call_id': callId};
  }

  List<Map<String, dynamic>> to(String file) =>
      posts.where((p) => p['file'] == file).toList();

  List<Map<String, dynamic>> getTo(String file) =>
      gets.where((p) => p['file'] == file).toList();
}

class FakeSource extends MessageSource {
  final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];

  @override
  void send(Map<String, dynamic> message) => out.add(message);

  @override
  void onTick(Future<void> Function() handler) {}

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  String get transportLabel => 'test';
}

/// সিগন্যাল-ফ্রেম তৈরির ছোট হেল্পার (দুই টেস্ট-ফাইলেই দরকার)
Map<String, dynamic> groupRing({
  String from = 'A',
  String callId = 'CALL-1',
  String conv = 'CONV-1',
  List<String> invited = const ['B', 'C'],
  bool group = true,
  String mode = 'audio',
}) =>
    <String, dynamic>{
      'type': 'signal',
      'event': 'ring',
      'from': from,
      'call_id': callId,
      'conv': conv,
      'mode': mode,
      'group': group ? 1 : 0,
      'invited': invited,
    };

Map<String, dynamic> groupSig(String event, String from,
        {Object? payload, String conv = 'CONV-1'}) =>
    <String, dynamic>{
      'type': 'signal',
      'event': event,
      'from': from,
      'call_id': 'CALL-1',
      'conv': conv,
      'group': 1,
      if (payload != null) 'payload': payload,
    };

final Map<String, FakeEngine> engines = <String, FakeEngine>{};

/// গ্রুপ-টেস্টের CallService: ফেক API + ফেক ট্রান্সপোর্ট + ফেক ইঞ্জিন,
/// পারমিশন-ডায়ালগ বন্ধ — বাকি সব (রাজ্য, সিগন্যাল-ক্রম, mesh-লজিক) আসল কোড।
CallService mkGroupService(String meId, SyncSettings settings, FakeApi api,
    FakeSource src,
    {String conv = 'CONV-1'}) {
  final s = CallService(settings: settings, api: api)
    ..meId = meId
    ..skipPermissions = true;
  s.attachSource(src);
  s.convId = conv;
  s.peerEngineFactory = (peerId, local, video) =>
      engines.putIfAbsent('$meId→$peerId', () => FakeEngine('$meId→$peerId'));
  return s;
}
