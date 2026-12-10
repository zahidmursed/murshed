import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../models/call_models.dart';
import '../models/sync_models.dart';
import 'call_ice_restart.dart';
import 'call_peer_link.dart';
import 'call_ring_policy.dart';
import 'chat_service.dart';
import 'pusher_message_source.dart';
import 'remote_video_route.dart';
import 'rtc_peer_engine.dart';
import 'signal_outbox.dart';
import 'sync_api.dart';
import '../utils/permission_helper.dart';

/// P৪/P৬: অডিও/ভিডিও কল (রাজ্য + মিডিয়া + সিগন্যালিং একসাথে)
///
/// স্তর-বিভাগ:
///  * **রাজ্য** — `CallMachine` (বিশুদ্ধ Dart, `test/call_state_machine_test.dart`-এ পুরো পরীক্ষা)
///  * **সিগন্যাল** — WebSocket `signal` বার্তা (Node সার্ভার রিলে দেয়, PHP পড়ে না)
///  * **রেকর্ড** — PHP (`call_create.php` / `call_state.php`) - SDP/ICE ধরে রাখে না
///
/// ICE: সার্ভারের `config.php` → `call_ice.php` থেকে STUN/TURN আনা হয়।
/// LAN-এ কনফিগ খালি (`iceServers: []`) → শুধু host-candidate, আগের আচরণ।
/// ইন্টারনেট/শেয়ার্ড-হোস্টিংয়ে config-এ STUN/TURN বসালে কল সেটি ব্যবহার করে;
/// TURN-ক্রেডেনশিয়াল APK-তে নয়, সার্ভারে থাকে।
class CallService extends ChangeNotifier {
  final CallMachine machine = CallMachine();

  SyncSettings settings;
  MessageSource? _source;
  late SyncApi _api;

  /// ICE (STUN/TURN) সার্ভার থেকে একবার আনা হয় (`call_ice.php`)। TURN-ক্রেডেনশিয়াল
  /// APK-তে নেই — config.php-এ থাকে, বদলালে APK-বিল্ড ছাড়াই সব ফোন পায়।
  /// LAN-এ সার্ভার খালি অ্যারে দেয় → host-only আচরণ অপরিবর্তিত। সার্ভার
  /// পুরোনো/অগম্য হলেও খালি-তে ফিরে যাই (কল ভাঙে না)।
  Future<List<Map<String, dynamic>>>? _iceFuture;

  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  MediaStream? _remoteStream;

  /// #৯৫ — `onTrack`-এ আসা রিমোট স্ট্রিমগুলো (আইডি → স্ট্রিম) এবং কোনটিতে
  /// ভিডিও আছে তার খাঁটি-Dart হিসাব (`RemoteStreamRouter`)।
  final Map<String, MediaStream> _remoteStreams = <String, MediaStream>{};
  final RemoteStreamRouter _videoRouter = RemoteStreamRouter();

  /// P৬ ভিডিও রেন্ডারার — শুধু video মোডে ইনিশিয়ালাইজ হয়
  RTCVideoRenderer? localRenderer;
  RTCVideoRenderer? remoteRenderer;

  /// 'offer' আসার আগে 'accept'-এ যায়, offer মুলতুবি থাকলে (ক্যালি রেখে দেয়)
  RTCSessionDescription? _pendingOffer;

  /// `setRemoteDescription`-এর আগে-আসা ICE ক্যান্ডিডেট — WebRTC সিকোয়েন্স
  /// LAN-এ প্রায়ই ভুল ক্রমে আসে; ধরে রেখে পরে বসায়
  final List<RTCIceCandidate> _pendingIce = [];

  // ---- নেট-হান্ডওভারে ICE পুনঃস্থাপন (১-to-১) -------------------------
  /// UI-তে "সংযোগ পুনঃস্থাপন হচ্ছে…" দেখানোর পতাকা।
  bool reconnecting = false;

  /// এই কলের জন্য শুরু করা পুনঃস্থাপন-চেষ্টার সংখ্যা (UI/ডিবাগ)।
  int _iceRestartAttempts = 0;
  int get iceRestartAttempts => _iceRestartAttempts;
  int get maxIceRestartAttempts => CallIceRestartPolicy.maxAttempts;

  Timer? _iceRestartTimer;
  Timer? _iceRestartWatchdog;

  /// শেষ পুনঃস্থাপন-চেষ্টার সময় — পুরোনো/ডুপ্লিকেট অনুরোধে অকারণ
  /// renegotiation এড়াতে ৮ সে.-র কুলডাউন।
  DateTime? _lastIceRestartAt;
  bool _remoteReady = false;

  String? lastError;

  /// ভিডিও অন/অফ অবস্থা (P৬)
  bool videoOn = false;

  /// স্পিকার/মিউট (অডিও উভয় মোডে)
  bool speakerOn = false;
  bool muted = false;

  /// ব্যবহারকারী নিজে টগল করেছেন কি না — করলে তাঁর ইচ্ছে-ই শেষ কথা, কোনো
  /// ডিফল্ট আর ওপর থেকে লেখে না (গ্রুপে ডিফল্ট চালু, ১-to-১-এ বন্ধ)।
  bool? _speakerUserChoice;

  /// গ্রুপ-রিং "ধরুন" চাপা **ব্যর্থ** হয়েছে কেন — `permission_denied` /
  /// `media_error`, না-থাকলে null। সার্ভারে `end_reason`-এ যায়, তাই পরেরবার
  /// প্যানেল/DB থেকেই বোঝা যায় "যোগ দেয়নি" না "দিয়েও শোনেনি" (টাস্ক #৮১)।
  String? joinBlocked;

  /// UI-তে দেখানো: সংযুক্ত পিয়ারের নাম (যে কোনো দিক থেকে দেখানো)
  String peerName = '';
  String convId = '';

  /// R-৯ ডেলিভারি-নিশ্চিতকরণ (ওপাশের অ্যাপ থেকে `ack` এসেছে কি না)।
  bool ringAcked = false;

  /// প্রেরককে দেখানোর সৎ বার্তা; খালি মানে সমস্যা দেখানোর কিছু নেই।
  /// `unconfirmed` = রিং সকেটে লেখা হয়েছে কিন্তু নিশ্চিতকরণ ফেরেনি —
  /// পুরোনো APK-তে অ্যাক-কোড নেই, তাই এটি কল থামায় না।
  String deliveryNotice = '';

  CallService({required this.settings, @visibleForTesting SyncApi? api}) {
    _api = api ?? SyncApi(baseUrl: settings.serverUrl, token: settings.token);
  }

  void reconfigure(SyncSettings s) {
    settings = s;
    _api = SyncApi(baseUrl: s.serverUrl, token: s.token);
    // নতুন সার্ভার/টোকেন → ICE আবার আনা হবে; লগইনেই প্রিফেচ (কল-সেটআপে দেরি নয়)
    _iceFuture = null;
    if (s.isLoggedIn) unawaited(_loadIceServers());
  }

  /// ICE-সার্ভার লোডার — একবার আনা, পরে ক্যাশ। ব্যর্থ/পুরোনো সার্ভার → খালি
  /// (LAN host-only)। `reconfigure` ক্যাশ মুছে দেয়, তাই সার্ভার বদলালে নতুন করে।
  Future<List<Map<String, dynamic>>> _loadIceServers() {
    return _iceFuture ??= _fetchIceServers();
  }

  /// টেস্ট-সীম: কল-ইঞ্জিন যে ICE-তালিকা ব্যবহার করে তাই ফেরায় (`_initPeer`-এর
  /// `createPeerConnection`-এ এটিই যায়)। টেস্টে ফেক API-তে সার্ভার-মান বসিয়ে
  /// STUN/TURN প্রবাহ ও ক্যাশিং মাপা হয় (`test/call_ice_test.dart`)।
  @visibleForTesting
  Future<List<Map<String, dynamic>>> loadIceServersForTest() => _loadIceServers();

  Future<List<Map<String, dynamic>>> _fetchIceServers() async {
    try {
      final j = await _api.chatGet('call_ice.php', null, 8000);
      final raw = j['ice_servers'];
      if (j['ok'] == true && raw is List) {
        return raw
            .whereType<Map>()
            .map((m) => m.cast<String, dynamic>())
            .toList();
      }
    } catch (_) {
      // সার্ভার পুরোনো (endpoint নেই) বা অগম্য → LAN host-only আচরণে ফিরে যাই
    }
    return <Map<String, dynamic>>[];
  }

  /// ChatProvider-এর ws সোর্স সেট করা (signal আদান-প্রদানের পথ)।
  ///
  /// সোর্স যদি **পোলিং** হয় (ws বারবার ব্যর্থ → ডিগ্রেডেড), তাহলে সিগন্যাল
  /// `SignalOutbox`-এ ঢোকে — সেটি ক্রম রেখে `call_signal_send.php`-এ পাঠায়
  /// (টাস্ক #৮৮)। আগে এই অবস্থায় `send()` ফাঁকা হওয়ায় `ring`/`offer`/`ice`
  /// ডিভাইসের ভেতরেই নষ্ট হতো, অর্থাৎ পুলিং-ফোন থেকে কোনো কলই ঢুকত না।
  void attachSource(MessageSource? source) {
    _source = source;
    final s = source;
    if (s is PollingMessageSource) {
      s.onSend ??= _outboxFor().enqueue;
    } else if (s is PusherMessageSource) {
      s.onSend ??= _outboxFor().enqueue;
    }
  }

  /// আপেক্ষিক আউটবক্স — প্রথম পুলিং-সংযোগের সময়ই তৈরি, ws-চলতি অবস্থায় একটা বাইট
  /// অতিরিক্ত কাজ করে না (`send()` সরাসরি ws-তে যায়)।
  SignalOutbox _outboxFor() {
    final existing = _outbox;
    if (existing != null) return existing;
    return _outbox = SignalOutbox(sender: (body) async {
      try {
        await _api.chatPost('call_signal_send.php', body, 8000);
        return SignalResult.sent;
      } on SyncApiException catch (e) {
        if (e.isAuth) return SignalResult.retry;      // টোকেন তাজা হলে চলে যাবে
        if (e.status >= 400 && e.status < 500) {
          // 403 NOT_PARTICIPANT / 409 SIGNAL_CLOSED / 400 ARGS — রিট্রাই নিস্প্রয়
          lastError ??= 'কল-সিগন্যাল পাঠানো যায়নি: ${e.code}';
          return SignalResult.dropped;
        }
        return SignalResult.retry;                    // নেট/৫xx → পরের টিকে
      }
    });
  }

  /// আউটবক্সে প্রমিত লাইন (টেস্ট/ডিবাগের জন্য)।
  int get pendingSignals => _outbox?.pending ?? 0;

  /// টেস্ট-সিম: ট্রান্সপোর্টে একটি ফ্রেম পাঠানো — বাস্তব `_send`-এর হুবহু পথ
  /// (ws → সোর্স, পুলিং → আউটবক্স), যাতে ওয়্যারিং ভেঙে গেলে টেস্ট লাল হয়।
  @visibleForTesting
  void sendSignalForTest(Map<String, dynamic> f) {
    final src = _source;
    if (src == null) return;
    src.send(f);
  }

  // ───────────────────────── সিগন্যাল-পোলিং ফলব্যাক (টাস্ক #৮৩)
  /// ws বিচ্ছিন্ন/ডিগ্রেডেড অবস্থায় **নিজের** কল-সিগন্যাল টানার টাইমার।
  Timer? _sigTimer;
  int _sigCursor = 0;

  /// পুলিং-অবস্থায় পাঠানোর আউটবক্স (টাস্ক #৮৮); ws-চলতি অবস্থায় তৈরি-ই হয় না।
  SignalOutbox? _outbox;

  /// পোলিং চলছে কি না (টেস্ট/ডিবাগের জন্য)।
  bool get signalPolling => _sigTimer != null;

  /// কল চলতে/রিং হতে থাকলে আর ট্রান্সপোর্ট ws না-হলে এটি চালু — না-চালু থাকলে
  /// ওপাশ কাটলে/বাতিল করলেও এই পাশের স্ক্রিন ৪৫ সেকেন্ড পর্যন্ত "রিং হচ্ছে…"
  /// দেখাতেই থাকত (মাপা: পোলিং-পথে আগে সিগন্যালই আসত না)।
  ///
  /// #৮৯ (খ): একই টাইমার **ব্যবধান বদলে** আবার সাজানো যায় — কলে ৫ সে., বেকার
  /// অবস্থায় সামনে ৬ সে./পেছনে ১৫ সে.। আগে `if (_sigTimer != null) return;`
  /// হওয়ায় প্রথম সেট-ই চিরকাল থেকে যেত (ডাক শোনার ৬ সে. → কলে ৫ সে. হতো না)।
  Duration? _sigEvery;

  void startSignalPolling({Duration every = const Duration(seconds: 5)}) {
    if (_sigTimer != null && _sigEvery == every) return;
    _sigTimer?.cancel();
    _sigEvery = every;
    unawaited(pollSignals());
    _sigTimer = Timer.periodic(every, (_) => unawaited(pollSignals()));
  }

  /// বর্তমান টান-ব্যবধান (টেস্ট/ডায়াগনস্টিক)।
  Duration? get signalPollInterval => _sigTimer == null ? null : _sigEvery;

  void stopSignalPolling() {
    _sigTimer?.cancel();
    _sigTimer = null;
    _sigEvery = null;
  }

  /// একবার টানা। ব্যর্থতা নীরব — পরের টিকে আবার চেষ্টা, আর কার্সর এগোয় **শুধু
  /// সফল উত্তরে**, তাই মাঝপথে ব্যর্থ হলে ইভেন্ট হারায় না।
  Future<void> pollSignals() async {
    try {
      final r = await _api.chatGet(
          'call_signals_pull.php', {'after_id': '$_sigCursor'});
      final list = r['signals'];
      if (list is List) {
        for (final s in list) {
          if (s is! Map) continue;
          // একটা সিগন্যাল ব্যর্থ হলেও বাকিগুলো যেন না হারায়। আগে `await`
          // সোজা ছুড়ে দিলে একই ব্যাচের পরের সিগন্যাল (বিশেষত `offer`-এর
          // পরে আসা `answer`) প্রসেস না-হয়ে আটকে যেত — লাইভে মিডিয়া
          // জোড়া না-লাগার অন্যতম কারণ।
          try {
            await handleSignal(s);
          } catch (e) {
            debugPrint('signal handle failed '
                '(${s['event']}#${s['call_id']}): $e');
          }
        }
      }
      final max = (r['max_id'] as num?)?.toInt() ?? _sigCursor;
      if (max > _sigCursor) _sigCursor = max;
    } on SyncApiException catch (e) {
      debugPrint('signal poll failed: ${e.code} ${e.message}');
    } catch (e) {
      debugPrint('signal poll failed: $e');
    }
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
    if (machine.busy) {
      // আগে নীরব `false` — ব্যবহারকারী বুঝতেই পারতেন না কেন কল হচ্ছে না,
      // আর স্ক্রিনটা চলতি কলের অবস্থাই দেখাত।
      lastError = 'আপনি ইতিমধ্যে কলে আছেন — আগে সেই কলটি শেষ করুন';
      notifyListeners();
      return false;
    }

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
      callId = await _createCallRow(targetConv, calleeId, mode);
    } on SyncApiException catch (e) {
      // #১০২ (লাইভ-বাগ ১৪/Nov): পুরোনো/অন্য সার্ভারের conversation id হলে
      // (LAN→লাইভ বদল, বা ক্যাশে-থাকা thread) সার্ভারে সেই conv-এ সদস্যপদ
      // থাকে না → 403 NOT_MEMBER, ফলে কল **শুরুই** হয় না: "আপনি এই
      // কথোপকথনের সদস্য নন — বা থ্রেডটি এখনো সার্ভারে তৈরি হয়নি…"।
      // প্রতিপক্ষের id দিয়ে সার্ভারে direct thread খুলে (conversations_open)
      // একবারই আবার চেষ্টা — সেটাই আসল conv, ring/history-তেও এটি-ই যায়।
      if (e.code == 'NOT_MEMBER' || e.code == 'NOT_FOUND') {
        final fresh = await _openDirectConvId(calleeId);
        if (fresh != null) {
          targetConv = fresh;
          try {
            callId = await _createCallRow(fresh, calleeId, mode);
          } on SyncApiException catch (e2) {
            lastError = e2.message;
            notifyListeners();
            return false;
          }
        } else {
          lastError = e.message;
          notifyListeners();
          return false;
        }
      } else {
        lastError = e.message;
        notifyListeners();
        return false;
      }
    }
    if (callId.isEmpty) {
      lastError = 'কল শুরু করা যায়নি';
      notifyListeners();
      return false;
    }

    convId = targetConv;
    peerName = peerLabel;
    machine.startOutgoing(callId, calleeId, DateTime.now(), mode: mode);
    if (mode == CallMode.video) videoOn = true;
    notifyListeners();

    // ২) রিং আগে পাঠাও (mode সহ, ক্যালি জানুক ভিডিও কি না, conv সহ)
    _send({'event': 'ring', 'to': calleeId, 'mode': mode.name, 'conv': targetConv});

    // ৩) WebRTC + offer
    try {
      await _initPeer(mode: mode);
      await _makeOffer();
    } catch (e) {
      lastError ??= 'মাইক/ক্যামেরা তৈরি করা যায়নি: $e';
      _sendSignalTo(calleeId, {'event': 'cancel', 'call_id': callId});
      await _fail(cause: 'media_init_failed');
      notifyListeners();
      return false;
    }
    return true;
  }

  /// একবারের কল-সারি তৈরি (`call_create.php`) — `call_id` ফেরায়, ব্যর্থতায়
  /// `SyncApiException` ছোড়ে (NOT_MEMBER সেল্ফ-হিলের জন্য, #১০২)।
  Future<String> _createCallRow(
      String conv, String callee, CallMode mode) async {
    final r = await _api.chatPost('call_create.php', {
      'conversation_id': conv,
      'callee_user_id': callee,
      'mode': mode.name, // 'audio' | 'video'
    });
    return (r['call_id'] ?? '').toString();
  }

  /// প্রতিপক্ষের id দিয়ে সার্ভারে direct thread খুলে তার id ফেরায় (#১০২)।
  /// ব্যর্থ হলে null — তখন কলের আসল ত্রুটিই ব্যবহারকারীকে দেখানো হবে।
  Future<String?> _openDirectConvId(String peerId) async {
    if (peerId.isEmpty) return null;
    try {
      final r = await _api.chatPost(
          'conversations_open.php', {'peer_user_id': peerId});
      final c = r['conversation'];
      if (c is Map) {
        final id = (c['id'] ?? '').toString();
        if (id.isNotEmpty) return id;
      }
    } on SyncApiException catch (e) {
      debugPrint('call: conversations_open ব্যর্থ (${e.code})');
    }
    return null;
  }

  // ----------------------------------------------------- সিগন্যাল ইনপুট
  /// ws থেকে আসা `signal` বার্তা — ChatProvider এখানে ঢালে।
  Future<void> handleSignal(Map<dynamic, dynamic> raw) async {
    final s = CallSignal.parse(raw);
    if (s == null) return;
    if (meId.isNotEmpty && s.from == meId) return; // নিজের রিলে-করা বার্তা নয়
    final now = DateTime.now();

    // P৯: গ্রুপ-সিগন্যাল আলাদা পথে (ring শাখাটি নিচেই দেখে নেয়)। ১-to-১-এর
    // রাজ্য-যন্ত্র এতে মোটেই ছোয়া যায় না — সেটি ফোনে যাচাই-করা।
    if (s.event != 'ring' && await _handleGroupSignal(s, raw, now)) return;

    switch (s.event) {
      case 'ring':
        // R-৯: অ্যাপটি ডাক *পেয়েছে* — প্রেরককে সেটি জানিয়ে দেওয়া হয় (সার্ভার
        // ৬ সে. নজর রেখেছিল)। ডুপ-রিং হলেও অ্যাক দিই: নিরীহ, আর প্রেরকের UI
        // সঠিক থাকে।
        _sendSignalTo(s.from, {'event': 'ack', 'call_id': s.callId});
        if (raw['group'] == 1 || raw['group'] == true) {
          // মেশে নজর `call_id:to`-ধরে — তাই প্রতি-পিয়ারের নিজস্ব অ্যাক দরকার
          await _handleGroupSignal(s, raw, now);
          notifyListeners();
          break;
        }
        final t = machine.receiveIncoming(s.callId, s.from, now, mode: s.mode);
        if (t.accepted) {
          lastError = null;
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
        // ক্যালি ধরেছে — **অ্যানসার ক্যালিই পাঠায়** (`accept()` → `_makeAnswer`:
        // accept তারপর answer)। আগে ডাকিনী-পক্ষও এখানে `_makeAnswer()` ডাকত;
        // তখন `createAnswer()` "have-local-offer" অবস্থায় ব্যর্থ হয়ে ব্যতিক্রম
        // ছুড়ত। ws-এ ফ্রেম আলাদা আসায় দোষটা চাপা পড়ত, কিন্তু লাইভের
        // HTTP-পোলিংয়ে accept আর answer একই ব্যাচে আসে — ব্যতিক্রমে পুরো
        // ব্যাচ থেমে যেত, answer কখনো বসত না → মিডিয়া জোড়া লাগত না,
        // কিছুক্ষণ পর কল কেটে যেত। (লাইভ: «রিসিভ হয়ে কেটে যায়, কথা শোনা যায় না»)
        if (machine.callId == s.callId &&
            machine.phase == CallPhase.outgoingRinging) {
          await _reportState('active');
        }
        break;

      case 'offer':
        final p = s.payload;
        final desc = RTCSessionDescription(
            p is Map ? p['sdp']?.toString() : null,
            p is Map ? p['type']?.toString() : null);
        final isRestart =
            p is Map && (p['restart'] == 1 || p['restart'] == true);
        if (machine.phase == CallPhase.incomingRinging) {
          // ক্যালি এখনো ধরে না — offer মুলতুবি রাখি
          _pendingOffer = desc;
        } else if (isRestart &&
            machine.phase == CallPhase.active &&
            machine.callId == s.callId) {
          // ICE-পুনঃস্থাপনের renegotiation (ডাকিনীর নতুন credentials) —
          // কল আগেই সক্রিয়, তাই `accept`-রাজ্য বদল নয়; শুধু SDP বসিয়ে
          // নতুন answer ফেরত। ব্যর্থ হলে watchdog পরের চেষ্টা করবে।
          // ওপাশ ইতিমধ্যে শুরু করেছে — নিজের অপেক্ষমাণ অনুরোধ বাতিল করি
          // (দুই পাশে পরপর renegotiation = অকারণ SDP-চক্র)।
          _iceRestartTimer?.cancel();
          _iceRestartTimer = null;
          try {
            await _applyRemote(desc);
            await _makeRenegotiationAnswer();
          } catch (e) {
            debugPrint('ICE-restart offer প্রয়োগ ব্যর্থ: $e');
          }
        } else if (!isRestart) {
          if (_pc == null) await _initPeer(mode: machine.mode);
          await _applyRemote(desc);
        }
        break;

      case 'answer': {
        final p2 = s.payload;
        final desc = RTCSessionDescription(
            p2 is Map ? p2['sdp']?.toString() : null,
            p2 is Map ? p2['type']?.toString() : null);
        final isRestart =
            p2 is Map && (p2['restart'] == 1 || p2['restart'] == true);
        if (isRestart &&
            machine.phase == CallPhase.active &&
            machine.callId == s.callId) {
          // পুনঃস্থাপনের অ্যাংসার — `machine.onAnswer` শুধু ringing-এ বৈধ;
          // সক্রিয় কলে এলে সেটি হেলাফেলা উপেক্ষা করত (ICE কখনো ফিরত না)
          try {
            await _applyRemote(desc);
          } catch (e) {
            debugPrint('ICE-restart answer প্রয়োগ ব্যর্থ: $e');
          }
          notifyListeners();
          return;
        }
        final t = machine.onAnswer(s.callId, now);
        if (!t.accepted) return;
        try {
          await _applyRemote(desc);
        } catch (e) {
          lastError = 'মিডিয়া সেট করা যায়নি: $e';
          // `end_reason`-এ কারণের ধরনও যায় (সার্ভার ৪০ অক্ষরে কাটে) — #৯৪
          await _fail(cause: 'sdp_failed:${e.runtimeType}');
        }
        notifyListeners();
        break;
      }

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

      case 'ice_restart':
        // ক্যালি নেট-সমস্যা টের পেয়ে অনুরোধ পাঠিয়েছে। গ্লেয়ার এড়াতে offer
        // কেবল ডাকিনীই করে (CallIceRestartPolicy) — তাই এখানে কেবল ডাকিনী
        // সাড়া দেয়; গ্রুপ-কলে প্রতি-লিংক আলাদা পথ (এখন ১-to-১-স্কোপ)।
        if (machine.isGroup) break;
        if (machine.outgoing != true) break;
        if (machine.phase != CallPhase.active ||
            (s.callId.isNotEmpty && machine.callId != s.callId)) {
          break;
        }
        // ইতিমধ্যে পুনঃস্থাপন চলছে বা এইমাত্র শেষ হয়েছে — ডুপ্লিকেট অনুরোধে
        // আরেকটি SDP-চক্র নয় (ক্যালির ব্যাকঅফ-রিট্রাইও এখানে শান্ত হয়)
        if (reconnecting) break;
        final last = _lastIceRestartAt;
        if (last != null &&
            DateTime.now().difference(last) < const Duration(seconds: 8)) {
          break;
        }
        _scheduleIceRestart(immediate: true);
        break;

      case 'hangup':
        machine.end(CallEndReason.remoteHangup, id: s.callId);
        await _teardown();
        // #৯৩ (নয়েজ-ফিক্স): আগে সর্বদা `ended` যেত, কিন্তু ডাক **ধরা হয়নি**
        // এমন কলে সার্ভারের মানচিত্র সেটি নেয় না (`ringing → ended` নেই) →
        // `400 BAD_TRANSITION` (মাপা ০৭/Nov: ফোন থেকে ২৫ বার; গেট K27)।
        await _reportState(machine.endStateForReport(),
            endReason: 'remote_hangup');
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
    // P৯: গ্রুপ রিং হলে mesh-পথ (offer পরে `roster`-এর পর নিজেই শুরু হবে)
    if (machine.isGroup) {
      await acceptGroup();
      return;
    }
    final mic = await PermissionHelper.requestMicrophone();
    if (mic != MicResult.granted) {
      lastError = PermissionHelper.message(mic);
      joinBlocked = 'permission_denied';
      await decline();
      return;
    }
    // ভিডিও ইনকামিং হলে ক্যামেরাও লাগবে
    if (machine.isVideo) {
      final cam = await PermissionHelper.requestCamera();
      if (cam != CameraResult.granted) {
        lastError = PermissionHelper.cameraMessage(cam);
        // #৮১-এর নিয়ম ১-to-১-এও: কারণটি সার্ভারে `end_reason`-এ লেখে, নাহলে
        // প্যানেলে শুধু «অস্বীকার» দেখাত — «ক্যামেরা দেননি» বনাম «ধরেননি» এক
        // জায়গায় পড়ত
        joinBlocked = 'permission_denied';
        await decline();
        return;
      }
      videoOn = true;
    }
    // #৯৪: ক্যামেরা-অনুমতি থাকলেও `getUserMedia`/SDP ব্যর্থ হতে পারে (ক্যামেরা
    // অন্য অ্যাপ ধরে রেখেছে, কোডেক নেই)। আগে এই এক্সপ্লেশনটি `accept()`-এর
    // বাইরে যেত — ফলে স্ক্রিন «রিং হচ্ছে…»-এ আটকে যেত আর সার্ভারে কোনো
    // কারণই বসত না। এখন ধরা-ব্যর্থ = `failed` + ছোট কারণ।
    try {
      await _initPeer(mode: machine.mode);
      machine.accept(DateTime.now());
      // রিসিভ-মুহূর্তেই CallHost টোন বন্ধ করবে। আগে notifyListeners() ছিল
      // কেবল `_reportState('active')`-এর পরে — দুর্বল নেটে সেই HTTP দেরি হলে
      // কল ধরা-অবস্থাতেও রিংটোন বাজত (ভিডিও-কলে বেশি চোখে পড়া অভিযোগ)।
      notifyListeners();
      // #১০২: ring আর offer আলাদা ফ্রেমে/টানে আসে। ব্যবহারকারী খুব দ্রুত
      // "ধরুন" চাপলে offer তখনো `_pendingOffer`-এ না-পৌঁছেও হতে পারে — তখন
      // `createAnswer()` "stable" অবস্থায় ব্যর্থ হয়ে "কল ধরা যায়নি: …
      // PeerConnection cannot create an answer…" দেখাত (মাপা: APK ৮৯)।
      // অল্পক্ষণ (সর্বোচ্চ ১.৫ সে.) offer-এর জন্য অপেক্ষা করি।
      final offer =
          _pendingOffer ?? await _waitPendingOffer(const Duration(milliseconds: 1500));
      if (offer == null) {
        // offer একেবারেই আসেনি — createAnswer() "stable"-এ ব্যর্থ হতো, তার
        // চেয়ে স্পষ্ট কারণ; প্রেরককে নিচের catch-এই hangup জানিয়ে দেওয়া হয়
        throw StateError('ওপাশ থেকে কল-বিবরণ (offer) আসেনি');
      }
      await _applyRemote(offer);
      _pendingOffer = null;
      await _makeAnswer();
    } catch (e) {
      lastError = 'কল ধরা যায়নি: $e';
      // ডাকিনীকে জানিয়ে দিই — নাহলে তার স্ক্রিন ৪৫ সেকেন্ড রিং-টাইমআউটের
      // অপেক্ষায় বসে থাকত (এই রাউন্ডেই #৯০-এর নীতি: কারণ দেরিতে জানা মানে
      // ব্যবহারকারীকে অপেক্ষা করানো)
      _sendSignalTo(machine.peerId ?? '', {
        'event': 'hangup', 'call_id': machine.callId ?? '',
      });
      await _fail(cause: 'callee_media_failed:${e.runtimeType}');
      return;
    }
    await _reportState('active');
    notifyListeners();
  }

  /// ক্যালি: অস্বীকার। [reason] দিলে সেটি, না-দিলে আগে-ধরা `joinBlocked`
  /// সার্ভারে `end_reason`-এ লেখে — "ধরেনি" আর "দিয়েও মিডিয়া খোলেনি" আলাদা
  /// করার জন্য (টাস্ক #৮১); প্যানেল/DB থেকেই দেখা যায়।
  Future<void> decline({String? reason}) async {
    if (machine.phase != CallPhase.incomingRinging) return;
    if (machine.isGroup) {
      await declineGroup(reason: reason);
      return;
    }
    final id = machine.callId;
    machine.end(CallEndReason.declined);
    _sendSignalTo(machine.peerId ?? '', {'event': 'hangup', 'call_id': id ?? ''});
    await _teardown();
    await _reportState('declined', endReason: reason ?? joinBlocked);
    notifyListeners();
  }

  /// যেকোনো পাশ: শেষ
  Future<void> hangup() async {
    if (machine.phase == CallPhase.idle || machine.phase == CallPhase.ended) return;
    // P৯: গ্রুপে নিজে বের হওয়া মানে `call_peer.php`-এ নিজের সারি `left` —
    // `call_state.php`-এ `ended` পাঠালে **পুরো সেশন** শেষ হয়ে যেত, বাকিদের
    // কথা চলতে থাকা অবস্থাতেই (সার্ভারের নিয়ম: শেষ অংশগ্রহণকারী/ডাকিনীই বন্ধ করে)।
    if (machine.isGroup) {
      await leaveGroup();
      return;
    }
    final id = machine.callId;
    machine.end(CallEndReason.hangup);
    _send({'event': 'hangup', 'call_id': id ?? ''});
    await _teardown();
    // মাপ (`quality`) `_reportState`-এর স্বয়ংক্রিয় অংশ — এখানে আলাদা করে
    // পাঠানো পুরোনো পথ, দুই জায়গায় একই হিসাব রাখার দরকার নেই (#৯০)।
    // #৯৩: `state` রাজ্য-অনুসারে — ধরা না-হলে `canceled`/`missed` (`ended`
    // পাঠালে সার্ভার 400 দিত, গেট K27)।
    await _reportState(machine.endStateForReport(), endReason: 'hangup');
    notifyListeners();
  }

  /// যে লোকাল স্ট্রিম এখন চালু (১-to-১: `_localStream`, গ্রুপ: `_groupLocal`) —
  /// মিউট/ক্যামেরা-টগল দুই পাথেই একই সূত্রে কাজ করে।
  MediaStream? get _activeLocal => _groupLocal ?? _localStream;

  Future<void> toggleMute() async {
    muted = !muted;
    for (final t in _activeLocal?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = !muted; // enabled=false মানে মিউট
    }
    notifyListeners();
  }

  Future<void> toggleSpeaker() async {
    speakerOn = !speakerOn;
    _speakerUserChoice = speakerOn;
    await _setSpeakerRoute();
  }

  /// অডিও রাউটিং বসানো — **গ্রুপ কলে ডিফল্ট স্পিকার চালু**।
  ///
  /// কেন দরকার: গ্রুপ-পথে (`_ensureGroupLocalStream` + প্রতি-পিয়ার লিংক) স্পিকার
  /// কখনোই সেট হতো না, আর `speakerOn`-এর ডিফল্ট `false` = ইয়ারপিস। ফোনে
  /// "কল রিসিভ হয় কিন্তু কথা শোনা যায় না" রিপোর্টের সঙ্গে এটিই মেলে (টাস্ক #৮১);
  /// ১-to-১-এ ইয়ারপিস-ডিফল্ট রাখা হয়েছে, কারণ দুই ফোন এক ঘরে স্পিকারে থাকলে
  /// প্রতিধ্বনি + AEC-চার্ন হয়।
  Future<void> _applySpeaker({required bool defaultOn}) async {
    speakerOn = _speakerUserChoice ?? defaultOn;
    await _setSpeakerRoute();
  }

  /// নেটিভ রাউটিং ডাক। ফেক-ইঞ্জিন বসানো টেস্টে প্লাগিন ছোঁয়া হয় না — `Helper`-এর
  /// EventChannel binding-ছাড়া VM-তে আনক্যাচড-এরর দেয় (মাপা: পিওর-ডার্ট
  /// `group_call_service_test.dart`), আর `_ensureGroupLocalStream`-ও একই নিয়ম মানে।
  Future<void> _setSpeakerRoute() async {
    if (peerEngineFactory == null) {
      try {
        await Helper.setSpeakerphoneOn(speakerOn);
      } catch (_) {/* পুরোনো ডিভাইসে না চললেও কল চলবে */}
    }
    notifyListeners();
  }

  /// P৬: ভিডিও ট্র্যাক চালু/বন্ধ (ক্যামেরা ফ্রেম পাঠানো থামে, কল ঝরে না)।
  Future<void> toggleVideo() async {
    if (!machine.isVideo) return;
    videoOn = !videoOn;
    for (final t in _activeLocal?.getVideoTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = videoOn;
    }
    notifyListeners();
  }

  /// P৬: ফ্রন্ট ↔ রিয়ার ক্যামেরা সুইচ।
  Future<void> switchCamera() async {
    if (!machine.isVideo) return;
    final tracks = _activeLocal?.getVideoTracks() ?? const <MediaStreamTrack>[];
    if (tracks.isEmpty) return;
    try {
      await Helper.switchCamera(tracks.first);
    } catch (e) {
      debugPrint('switchCamera failed: $e');
    }
  }

  /// রিং-টাইমআউট প্রয়োগ (UI টাইমার থেকে কল করা)
  Future<void> tick() async {
    final wasGroup = machine.isGroup || creatorId.isNotEmpty;
    final t = machine.tick(DateTime.now());
    if (!t.accepted) return;
    if (wasGroup) {
      // গ্রুপে নিজের টাইমআউট `call_state.php`-এ পাঠালে **পুরো সেশন** `missed`
      // হয়ে যেত, বাকিরা কথা বলছে থাকা অবস্থায়। সার্ভার নিজেই অ-ধরা সারিগুলো
      // `missed` করে (গেট G15) → এখানে শুধু লোকাল পরিষ্কার।
      await _teardownGroup();
      notifyListeners();
      return;
    }
    await _teardown();
    await _reportState(t.endReason == CallEndReason.missed ? 'missed' : 'canceled');
    notifyListeners();
  }

  // ============================================ P৯: গ্রুপ কল (mesh ≤৪)
  //
  // **১-to-১ পথ (`_pc`-ভিত্তিক) এখানে ছোয়া হয়নি** — সেটি দুই ফোনে যাচাই
  // হয়েছে (P৪/P৬), আর mesh-এর জন্য সেটি ভাঙার ঝুঁকি নেওয়া অনাবশ্যক। গ্রুপ পথ
  // প্রতি-পিয়ার [CallPeerLink] ব্যবহার করে; ইঞ্জিন টেস্টে ফেক বসে
  // ([peerEngineFactory]) — `flutter test`-এ প্লাগিন চলে না।
  //
  // **mesh-নিয়ম (glare-বিহীন একটিই পথ):** *যে পরে যোগ দেয়, সেই offer করে*।
  //  ১) ডাকিনী `call_create.php`-এ সবার সারি বানায় → প্রত্যেককে `ring` (`group:1`)
  //  ২) যে ধরে, সে ডাকিনীকে `accept` পাঠায়; ডাকিনী উল্টো `roster` পাঠায়
  //     (যারা এখনো active তাদের তালিকা) — **পরিচয় করিয়ে দেওয়াটাই ডাকিনীর কাজ**
  //  ৩) নতুন যোগদানকারী roster-এর প্রত্যেকের লিংক খুলে `offer` পাঠায়, ওপাশ
  //     `answer` দেয় → সরাসরি P2P (ডাকিনীর ফোন মাধ্যম নয়, SFU-ও নয় — D-৫)
  //  ৪) কেউ ছাড়লে `bye`: সাধারণ পিয়ার হলে শুধু তার টাইল, **ডাকিনী ছাড়লে পুরো
  //     কল শেষ** (সার্ভারের গেট G13b-এরই প্রতিরূপ)
  final Map<String, CallPeerLink> _links = <String, CallPeerLink>{};
  MediaStream? _groupLocal;
  String creatorId = '';

  /// DB-তে নিজের সারির অবস্থা (`call_peer.php`): active / declined / left
  String _peerReported = '';

  /// টেস্ট-সিম: ফেক ইঞ্জিন বসালে `getUserMedia`-ই হয় না (প্লাগিন VM-তে চলে না)।
  @visibleForTesting
  RtcPeerEngine Function(String peerId, MediaStream? local, bool video)?
      peerEngineFactory;

  /// টেস্টে মাইক/ক্যামেরা-পারমিশন প্লাগিন-কল — ফেক-ইঞ্জিনের পরীক্ষায় এটি বন্ধ করা হয়
  @visibleForTesting
  bool skipPermissions = false;

  /// টেস্টে পারমিশন **ব্যর্থ** দেখানোর ছিটকিনি (টাস্ক #৮১: "ধরুন" চাপলেও
  /// চুপচাপ অস্বীকৃত হয়ে যাওয়ার পথটি মাপার জন্য)।
  @visibleForTesting
  bool denyPermissionsForTest = false;

  /// #৯৪ — ক্যামেরা খোলা ব্যর্থ হলে কতবার আবার চেষ্টা ও কতক্ষণ বিরতি।
  /// টেস্টে ছোট করে ধরা যায় (আসল ফোনে ১ বার / ১.২ সে.)।
  @visibleForTesting
  int cameraRetryAttempts = 1;

  @visibleForTesting
  Duration cameraRetryDelay = const Duration(milliseconds: 1200);

  bool get isGroup => machine.isGroup;
  List<CallPeer> get groupPeers => machine.peers.values.toList();

  /// অন্তত একটি পিয়ার-লিংকে রিমোট মিডিয়া এসেছে কি না (টাইলের "কথা চলছে")
  bool get groupHasMedia => _links.values.any((l) => l.hasRemoteMedia);

  /// গ্রুপ কল ডাকা। [invitees] = user_id → নাম (সর্বোচ্চ ৩ জন, ডাকিনীসহ ৪)।
  Future<bool> startGroup(String targetConv, Map<String, String> invitees,
      {CallMode mode = CallMode.audio}) async {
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
    if (meId.isEmpty) {
      lastError = 'নিজের পরিচয় পাওয়া যায়নি — একবার সিঙ্ক চালান';
      notifyListeners();
      return false;
    }
    if (machine.busy) {
      lastError = 'আপনি ইতিমধ্যে কলে আছেন — আগে সেই কলটি শেষ করুন';
      notifyListeners();
      return false;
    }
    if (invitees.isEmpty) {
      lastError = 'কমপক্ষে একজনকে ডাকুন';
      notifyListeners();
      return false;
    }
    if (1 + invitees.length > CallMachine.maxPeers) {
      lastError = 'এক কলে সর্বোচ্চ ${CallMachine.maxPeers} জন';
      notifyListeners();
      return false;
    }
    if (!await _ensurePermissions(mode)) {
      joinBlocked = 'permission_denied';
      return false;
    }

    final String callId;
    try {
      final r = await _api.chatPost('call_create.php', {
        'conversation_id': targetConv,
        'callee_user_ids': invitees.keys.toList(),
        'mode': mode.name,
      });
      final id = (r['call_id'] ?? '').toString();
      if (id.isEmpty) {
        lastError = 'কল শুরু করা যায়নি';
        notifyListeners();
        return false;
      }
      callId = id;
    } on SyncApiException catch (e) {
      lastError = e.message;
      notifyListeners();
      return false;
    }

    convId = targetConv;
    creatorId = meId;
    peerName = 'গ্রুপ কল';
    final t = machine.startGroup(callId, invitees, DateTime.now(), mode: mode);
    if (!t.accepted) {
      lastError = 'গ্রুপ কল খোলা যায়নি';
      await _reportState('failed', endReason: 'group_start_rejected');
      notifyListeners();
      return false;
    }
    if (mode == CallMode.video) videoOn = true;
    notifyListeners();

    // রিং আগে (ডাকিনীর নজর/অ্যাক-লজিক ১-to-১-এরই মতো), তারপর মিডিয়া
    for (final uid in invitees.keys) {
      _sendGroupSignal(uid, {
        'event': 'ring',
        'mode': mode.name,
        'invited': invitees.keys.toList(),
      });
    }
    try {
      await _ensureGroupLocalStream(mode);
    } catch (e) {
      lastError = 'মাইক/ক্যামেরা তৈরি করা যায়নি: $e';
      joinBlocked = 'media_error';
      for (final uid in invitees.keys) {
        _sendGroupSignal(uid, {'event': 'cancel'});
      }
      await _fail(cause: 'media_init_failed');
      notifyListeners();
      return false;
    }
    // গ্রুপ কলে স্পিকার ডিফল্ট চালু (#৮১) — ইয়ারপিসে ৩–৪ জনের কল প্রায়
    // শোনা যায় না, আর গ্রুপ-পথে আগে কখনোই রাউটিং সেট হতো না।
    await _applySpeaker(defaultOn: true);
    return true;
  }

  /// গ্রুপ রিং ধরা (আমন্ত্রিত পক্ষ)। offer-গুলো এর পর `roster` এলে নিজেই শুরু করি।
  ///
  /// 🔴 আগের আচরণ: পারমিশন/মিডিয়া ব্যর্থ হলে চুপচাপ `declineGroup()` → স্ক্রিন
  /// বন্ধ হয়ে যেত, ক্যালি **কারণই দেখত না**, ওপাশের প্যানেলেও "অনুমতি আটকেছে"
  /// ধরত না (টাস্ক #৮১)। এখন রিং-এই থাকে, `lastError`-এ কারণ দেখায়, "ধরুন"
  /// আবার চাপা যায়; ব্যবহারকারী নিজে অস্বীকার করলে কারণটি `end_reason`-এ যায়।
  Future<void> acceptGroup() async {
    if (machine.phase != CallPhase.incomingRinging || !machine.isGroup) return;
    if (!await _ensurePermissions(machine.mode)) {
      joinBlocked = 'permission_denied';
      notifyListeners();
      return;
    }
    final now = DateTime.now();
    try {
      await _ensureGroupLocalStream(machine.mode);
    } catch (e) {
      lastError = 'মাইক/ক্যামেরা খোলা যায়নি: $e';
      joinBlocked = 'media_error';
      notifyListeners();
      return;
    }
    joinBlocked = null;
    machine.selfJoined(now);
    // গ্রুপেও টোন এখনই বন্ধ — নেট-আপডেটের অপেক্ষা নয়
    notifyListeners();
    _sendGroupSignal(creatorId, {'event': 'accept'});
    await _reportPeer('active');
    // গ্রুপে স্পিকার ডিফল্ট চালু (#৮১) — যোগ দেওয়ার মুহূর্তেই রাউটিং সেট হয়
    await _applySpeaker(defaultOn: true);
    notifyListeners();
  }

  /// গ্রুপ রিং অস্বীকার। [reason] দিলে সেটি, না-দিলে আগে-ধরা `joinBlocked`
  /// সার্ভারে `end_reason`-এ লেখে — যাতে "যোগ দেয়নি" আর "দিয়েও মিডিয়া খোলেনি"
  /// প্যানেল/DB থেকেই আলাদা করা যায়।
  Future<void> declineGroup({String? reason}) async {
    if (machine.phase != CallPhase.incomingRinging) return;
    _sendGroupSignal(creatorId, {'event': 'decline'});
    machine.end(CallEndReason.declined);
    await _reportPeer('declined', endReason: reason ?? joinBlocked);
    await _teardownGroup();
    notifyListeners();
  }

  /// নিজে বেরিয়ে আসা (সবার টাইল আপডেট হয়; ডাকিনী হলে সার্ভার সেশন শেষ করে)
  Future<void> leaveGroup() async {
    if (machine.phase == CallPhase.idle || machine.phase == CallPhase.ended) return;
    // লিংক নয়, **peer-তালিকা**ই সত্য — যোগদানকারীর লিংক এখনো না-খোলা
    // অবস্থায় ছাড়লেও ওপাশের টাইল 'ছেড়েছে' দেখানো দরকার
    for (final p in machine.peers.values) {
      if (p.userId == meId) continue;
      _sendGroupSignal(p.userId, {'event': 'bye'});
    }
    machine.end(CallEndReason.hangup);
    await _reportPeer('left');
    if (creatorId == meId) await _reportState('ended', endReason: 'hangup');
    await _teardownGroup();
    notifyListeners();
  }

  /// টাইল-ভিত্তিক ভিডিও রেন্ডারার বাঁধা (গ্রুপ ভিডিও হলে)
  Future<void> bindPeerRenderer(String uid, RTCVideoRenderer r) async {
    final l = await _linkFor(uid, create: true);
    await l?.bindRenderer(r);
  }

  /// সব লিংকের স্ট্যাটস একসাথে — UI-তে সবচেয়ে খারাপ পাশটাই দেখানো ঠিক
  Future<void> sampleGroupQuality() async {
    if (_links.isEmpty) return;
    int worstRtt = -1;
    int worstJitter = -1;
    int lost = 0;
    for (final l in _links.values) {
      final s = await l.sampleStats();
      if (s == null) continue;
      final r = s.roundTripMs;
      final j = s.jitterMs;
      if (r != null && r > worstRtt) worstRtt = r;
      if (j != null && j > worstJitter) worstJitter = j;
      lost += s.packetsLost ?? 0;
    }
    if (worstRtt < 0 && worstJitter < 0) return;
    quality = CallQuality(
      roundTripMs: worstRtt < 0 ? null : worstRtt.toDouble(),
      jitterMs: worstJitter < 0 ? null : worstJitter.toDouble(),
      bufferMs: 0,
      packetsLost: lost,
      at: DateTime.now(),
    );
    notifyListeners();
    // গ্রুপেও একই নিয়ম: **সবচেয়ে খারাপ পাশটির** মাপই সেশনে বসে (প্যানেলে
    // "গ্রুপ কলের কথা ভাঙছে" প্রমাণ করার একমাত্র সংখ্যা-উৎস)
    await _pushQuality();
  }

  void _sendGroupSignal(String to, Map<String, dynamic> part) {
    _sendSignalTo(to, {
      'group': 1,
      'creator': creatorId.isEmpty ? meId : creatorId,
      ...part,
    });
  }

  Future<CallPeerLink?> _linkFor(String uid, {bool create = false}) async {
    final exist = _links[uid];
    if (exist != null) return exist;
    if (!create) return null;
    final local = _groupLocal;
    final factory = peerEngineFactory;
    if (local == null && factory == null) return null; // প্রোডাকশনে স্ট্রিম বাধ্য
    final wantVideo = machine.isVideo;
    final engine = factory?.call(uid, local, wantVideo) ??
        WebRtcPeerEngine(localStream: local!, wantVideo: wantVideo);
    final link = CallPeerLink(
      peerId: uid,
      engine: engine,
      send: (p) => _sendGroupSignal(uid, p),
    );
    link.onRemoteMedia = notifyListeners;
    link.onFailed = () => notifyListeners();
    _links[uid] = link;
    return link;
  }

  /// গ্রুপের নিজস্ব লোকাল স্ট্রিম (১-to-১-এর `_localStream`- থেকে আলাদা —
  /// দুই পাশ একসাথে চলবে না, তবু আলাদা রাখার কারণ: dispose-এর ক্রম)।
  Future<void> _ensureGroupLocalStream(CallMode mode) async {
    if (_groupLocal != null) return;
    // টেস্ট-সিম: ফেক ইঞ্জিন বসানো থাকলে প্লাগিন ডাকা হয় না (VM-তে চলে না)
    if (peerEngineFactory != null) return;
    try {
      _groupLocal = await navigator.mediaDevices
          .getUserMedia(_mediaConstraints(mode));
    } catch (e) {
      lastError = 'মাইক খোলা যায়নি: $e';
      rethrow;
    }
  }

  Future<bool> _ensurePermissions(CallMode mode) async {
    // টেস্ট-সিম: "অনুমতি আটকেছে" পথটি আসল প্লাগিন ছাড়াই মাপা যায় (#৮১)
    if (denyPermissionsForTest) {
      lastError = PermissionHelper.message(MicResult.permanentlyDenied);
      notifyListeners();
      return false;
    }
    if (skipPermissions) return true;
    final mic = await PermissionHelper.requestMicrophone();
    if (mic != MicResult.granted) {
      lastError = PermissionHelper.message(mic);
      notifyListeners();
      return false;
    }
    if (mode == CallMode.video) {
      final cam = await PermissionHelper.requestCamera();
      if (cam != CameraResult.granted) {
        lastError = PermissionHelper.cameraMessage(cam);
        notifyListeners();
        return false;
      }
    }
    return true;
  }

  Future<void> _reportPeer(String state, {String? endReason}) async {
    final id = machine.callId;
    if (id == null || id.isEmpty) return;
    if (_peerReported == state) return; // ডুপ-লেখা সার্ভারে 200 deduped, তবু কমাই
    try {
      final body = <String, dynamic>{'call_id': id, 'state': state};
      // কারণ ছাড়া লেখা পুরোনো সার্ভারও অস্বীকার করে না (`end_reason` ঐচ্ছিক)
      final why = (endReason ?? joinBlocked)?.trim();
      if (why != null && why.isNotEmpty) body['end_reason'] = why;
      await _api.chatPost('call_peer.php', body);
      _peerReported = state;
    } on SyncApiException catch (e) {
      debugPrint('call_peer failed: ${e.code} ${e.message}');
    }
  }

  Future<void> _teardownGroup() async {
    for (final l in _links.values) {
      await l.stop();
    }
    _links.clear();
    final ls = _groupLocal;
    _groupLocal = null;
    creatorId = '';
    _peerReported = '';
    _speakerUserChoice = null;
    joinBlocked = null;
    // #৯৪: গ্রুপেও একই নিয়ম — ট্র্যাক stop না-করলে ক্যামেরা ধরা থাকে
    await _stopTracks(ls);
    try {
      await ls?.dispose();
    } catch (_) {}
  }

  /// গ্রুপ সিগন্যালের রাজ্য-অংশ — `true` হলে ১-to-১ শাখাটি চলবে না।
  Future<bool> _handleGroupSignal(CallSignal s, Map<dynamic, dynamic> raw,
      DateTime now) async {
    final group = raw['group'] == 1 || raw['group'] == true;
    if (!group && !machine.isGroup) return false;

    switch (s.event) {
      case 'ring':
        final invited = (raw['invited'] as List?)
                ?.map((e) => e.toString())
                .where((e) => e.isNotEmpty && e != meId)
                .toList() ??
            const <String>[];
        final t = machine.receiveGroupIncoming(s.callId, s.from, s.from, now,
            others: invited, mode: s.mode);
        if (t.accepted) {
          lastError = null;
          // ডাকিনীর পরিচয় **শুধু গ্রহণের পরেই** বসে — ব্যস্ত অবস্থায় উপেক্ষিত
          // ডাক আগের কলের ডাকিনীকে নড়ালে বাকি সিগন্যাল ভুল পাশে যেত
          creatorId = s.from;
          convId = (raw['conv'] ?? '').toString();
          peerName = s.from;
          notifyListeners();
        } else if (t.endReason == CallEndReason.busy) {
          _sendGroupSignal(s.from, {'event': 'busy'});
        }
        return true;

      case 'accept':
        machine.peerEvent(s.from, PeerState.active, now);
        if (creatorId == meId) {
          // পরিচয়: যারা active তাদের তালিকা (যোগদানকারী বাদে)
          final others = machine.peers.values
              .where((p) =>
                  p.userId != s.from && p.state == PeerState.active)
              .map((p) => p.userId)
              .toList();
          _sendGroupSignal(s.from, {
            'event': 'roster',
            'payload': {'peers': others},
          });
        }
        notifyListeners();
        return true;

      case 'decline':
        machine.peerEvent(s.from, PeerState.declined, now);
        notifyListeners();
        return true;

      case 'roster': {
        final p = s.payload;
        final ids = (p is Map ? p['peers'] : null);
        if (ids is! List) return true;
        for (final e in ids.map((x) => x.toString())) {
          if (e.isEmpty || e == meId) continue;
          final l = await _linkFor(e, create: true);
          await l?.makeOffer(video: machine.isVideo);
        }
        notifyListeners();
        return true;
      }

      case 'offer': {
        final d = RtcSdp.fromPayload(s.payload);
        if (d == null) return true;
        final l = await _linkFor(s.from, create: true);
        if (l != null) await l.handleOffer(d);
        return true;
      }

      case 'answer': {
        final d = RtcSdp.fromPayload(s.payload);
        if (d == null) return true;
        final l = await _linkFor(s.from);
        if (l != null) await l.handleAnswer(d);
        machine.peerEvent(s.from, PeerState.active, now);
        return true;
      }

      case 'ice': {
        final c = RtcIce.fromPayload(s.payload);
        if (c == null) return true;
        final l = await _linkFor(s.from, create: true);
        if (l != null) await l.handleIce(c);
        return true;
      }

      case 'bye':
      case 'hangup':
      case 'cancel':
        if (s.from == creatorId && creatorId != meId) {
          // ডাকিনী গেছে → সেশন শেষ (সার্ভারও একই নিয়ম: গেট G13b)
          machine.end(CallEndReason.remoteHangup, id: s.callId);
          await _teardownGroup();
          notifyListeners();
          return true;
        }
        machine.peerEvent(s.from, PeerState.left, now);
        final l = _links[s.from];
        if (l != null) {
          await l.stop();
          _links.remove(s.from);
        }
        notifyListeners();
        return true;

      case 'busy':
        machine.peerEvent(s.from, PeerState.declined, now);
        notifyListeners();
        return true;

      default:
        return false; // ack/unconfirmed/undelivered ১-to-১ শাখায় সামলায়
    }
  }

  // ----------------------------------------------------------- অভ্যন্তরীণ
  /// নিজের user_id — নিজের রিলে-করা সিগন্যাল উপেক্ষা করতে (ChatProvider দেয়)।
  /// গ্রুপ কলে `CallMachine.myId`-ও এখান থেকেই বসে: "আমি কে" না-জানলে
  /// creator/invited গণনাই করা যায় না (১-to-১-এ `peerId`-ই যথেষ্ট ছিল)।
  String _meId = '';
  String get meId => _meId;
  set meId(String v) {
    _meId = v;
    machine.myId = v;
  }

  /// getUserMedia-এর কনস্ট্রেইন্ট — ১-to-১ (P৪/P৬, ফোনে যাচাইকরা) ও গ্রুপ (P৯)
  /// **একই** মান ব্যবহার করে, যাতে AEC/NS-র আচরণ দুই পথে এক থাকে।
  static Map<String, dynamic> _mediaConstraints(CallMode mode) =>
      <String, dynamic>{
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

  Future<void> _initPeer({CallMode mode = CallMode.audio}) async {
    if (_pc != null) return;
    // #৯৪: ভিডিওতে `getUserMedia` ব্যর্থ হলে একবার (বিলম্বসহ) আবার চেষ্টা —
    // আগের কলের ক্যামেরা ছাড়তে Android-এ ~১ সে. লাগে, মাপা ইভেন্ট-ক্রমে
    // `ringing → failed` ১ সে.-এর মধ্যেই ডাকিনীর পক্ষ থেকে লেখা হচ্ছিল
    var attempt = 0;
    while (true) {
      try {
        _localStream =
            await navigator.mediaDevices.getUserMedia(_mediaConstraints(mode));
        break;
      } catch (e) {
        if (!CallRingPolicy.shouldRetryCameraOpen(
            mode: mode, attempt: attempt, maxAttempts: cameraRetryAttempts)) {
          lastError = mode == CallMode.video
              ? 'মাইক/ক্যামেরা খোলা যায়নি: $e'
              : 'মাইক খোলা যায়নি: $e';
          notifyListeners();
          rethrow;
        }
        attempt++;
        debugPrint('getUserMedia ব্যর্থ — আবার চেষ্টা ($attempt/$cameraRetryAttempts, '
            '${cameraRetryDelay.inMilliseconds}মি.সে.): $e');
        await Future<void>.delayed(cameraRetryDelay);
      }
    }

    // P৬: ভিডিও রেন্ডারার ইনিট
    if (mode == CallMode.video) {
      localRenderer = RTCVideoRenderer();
      remoteRenderer = RTCVideoRenderer();
      await localRenderer!.initialize();
      await remoteRenderer!.initialize();
      localRenderer!.srcObject = _localStream;
    }

    // ICE সার্ভার থেকে (STUN/TURN); LAN-এ খালি → host candidate-ই যথেষ্ট।
    // ক্যাশ করা থাকে (reconfigure-এ প্রিফেচ), তাই কল-সেটআপে সাধারণত অপেক্ষা নেই।
    final ice = await _loadIceServers();
    _pc = await createPeerConnection(
        {'iceServers': ice},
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
    // #৯৫: **unified-plan-এ (Android/iOS) `onAddStream` ফায়ার হয় না** — রিমোট
    // মিডিয়া আসে `onTrack`-এ, প্রতি ট্র্যাকে। আগে কেবল `onAddStream`-এ
    // `remoteRenderer.srcObject` বাঁধা হতো, তাই ভিডিও কলে **অডিও শোনা যেত,
    // ছবি কালো** (ব্যবহারকারীর বর্ণনা ০৭/Nov)। দুটোই রাখা হয়েছে: `onTrack`
    // আসল পথ, `onAddStream` পুরোনো plan-B/ডেস্কটপ ফলব্যাক।
    _pc!.onTrack = (RTCTrackEvent ev) {
      if (ev.streams.isEmpty) {
        // স্ট্রিমবিহীন ট্র্যাক (plan-B-সাদৃশ্য) — অডিও প্লাগিন নিজেই চালায়,
        // কিন্তু রেন্ডারারে বাঁধার মতো স্ট্রিম নেই; ধরা পড়লে লগে কারণ থাকে
        debugPrint('onTrack without stream: kind=${ev.track.kind}');
        return;
      }
      for (final s in ev.streams) {
        _attachRemote(s, trackKind: ev.track.kind);
      }
    };
    _pc!.onAddStream = (s) => _attachRemote(s);
    // নেট-হান্ডওভার (Wi-Fi ↔ ডেটা, রাউটার রিস্টার্ট): আগে `failed` এলেই কল
    // শেষ — ব্যবহারকারীর অভিজ্ঞতা "হঠাৎ কেটে যায়"। এখন আগে **একই
    // PeerConnection-এ ICE পুনঃস্থাপন** চেষ্টা হয়; কেবল সর্বোচ্চ ৩ চেষ্টাও
    // ব্যর্থ হলে কল শেষ, কারণ `ice_restart_failed` সার্ভারে লেখা হয় (#৯৪)।
    _pc!.onIceConnectionState = (st) => _onIceState(st);
    // ভিডিওতে স্পিকার-ডিফল্ট চালু (দৃশ্যমান মুখ), অডিও ১-to-১-এ ইয়ারপিস
    await _applySpeaker(defaultOn: mode == CallMode.video);
  }

  /// ICE-অবস্থার সিদ্ধান্ত — কে কখন পুনঃস্থাপন শুরু করবে।
  ///
  /// * `connected`/`completed` → সব টাইমার বাতিল, UI-পতাকা নামে
  /// * `disconnected` → সাধারণত ক্ষণিক; ৩ সে. ছাড় দিয়ে তারপর চেষ্টা
  /// * `failed` → দেরি না করে এখনই চেষ্টা
  ///
  /// কেবল **চলা কল**-এ (`active`) — রিং-পর্যায়ে ICE ব্যর্থ হলে সেটি আলাদা
  /// সমস্যা (SDP/মিডিয়া), সেখানে পুনঃস্থাপনের অর্থ নেই।
  void _onIceState(RTCIceConnectionState st) {
    // রিং-পর্যায়ে `failed` = SDP/মিডিয়া-সমস্যা (পুনঃস্থাপনের বিষয় নয়) —
    // পুরোনো আচরণই রাখা হলো, নাহলে কল ৪০ সে. রিং-টাইমআউট পর্যন্ত ঝুলে থাকত
    if (st == RTCIceConnectionState.RTCIceConnectionStateFailed &&
        machine.phase != CallPhase.active) {
      if (machine.phase != CallPhase.idle && machine.phase != CallPhase.ended) {
        _fail(cause: 'ice_failed');
      }
      return;
    }
    if (machine.phase != CallPhase.active) return;
    if (st == RTCIceConnectionState.RTCIceConnectionStateConnected ||
        st == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
      final wasReconnecting = reconnecting;
      _stopIceRecovery(resetAttempts: true);
      if (wasReconnecting) {
        lastError = null;
        notifyListeners();
      }
      return;
    }
    if (st == RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
      _scheduleIceRestart();
    } else if (st == RTCIceConnectionState.RTCIceConnectionStateFailed) {
      _scheduleIceRestart(immediate: true);
    }
  }

  /// পুনঃস্থাপনের সময়-নিয়ন্ত্রণ — একই সময়ে একটির বেশি চেষ্টা নয়।
  void _scheduleIceRestart({bool immediate = false}) {
    if (machine.phase != CallPhase.active || _pc == null) return;
    if (_iceRestartTimer != null) return; // ইতিমধ্যে অপেক্ষমাণ
    if (!CallIceRestartPolicy.canRetry(_iceRestartAttempts)) {
      _abortIceRecovery();
      return;
    }
    reconnecting = true;
    notifyListeners();
    final wait = immediate
        ? Duration.zero
        : CallIceRestartPolicy.waitBeforeAttempt(_iceRestartAttempts);
    _iceRestartTimer = Timer(wait, () {
      _iceRestartTimer = null;
      _runIceRestart();
    });
  }

  /// এক চেষ্টা: ডাকিনী নতুন ICE-credentials দিয়ে offer, ক্যালি অনুরোধ।
  Future<void> _runIceRestart() async {
    if (machine.phase != CallPhase.active || _pc == null) return;
    _iceRestartAttempts++;
    _lastIceRestartAt = DateTime.now();
    reconnecting = true;
    notifyListeners();
    debugPrint('ICE পুনঃস্থাপন চেষ্টা $_iceRestartAttempts/'
        '${CallIceRestartPolicy.maxAttempts}');
    try {
      if (CallIceRestartPolicy.isInitiator(outgoing: machine.outgoing == true)) {
        await _makeOffer(iceRestart: true);
      } else {
        // গ্লেয়ার-মুক্ত নিয়ম: ক্যালি নিজে offer দেয় না — ডাকিনীকে অনুরোধ
        _sendSignalTo(machine.peerId ?? '', {
          'event': 'ice_restart',
          'call_id': machine.callId ?? '',
        });
      }
    } catch (e) {
      debugPrint('ICE পুনঃস্থাপন শুরু করা যায়নি: $e');
    }
    _armIceWatchdog();
  }

  /// চেষ্টার ফল না এলে (এখনো ICE কানেক্টেড নয়) পরের চেষ্টা বা শেষ।
  void _armIceWatchdog() {
    _iceRestartWatchdog?.cancel();
    if (machine.phase != CallPhase.active) return;
    _iceRestartWatchdog = Timer(
        CallIceRestartPolicy.watchdogFor(_iceRestartAttempts), () {
      _iceRestartWatchdog = null;
      if (machine.phase != CallPhase.active || !reconnecting) return;
      if (CallIceRestartPolicy.canRetry(_iceRestartAttempts)) {
        _scheduleIceRestart(immediate: true);
      } else {
        _abortIceRecovery();
      }
    });
  }

  /// সব চেষ্টা শেষ — এখন সৎভাবে কল ব্যর্থ (কারণ সার্ভারে যায়)।
  Future<void> _abortIceRecovery() async {
    _stopIceRecovery(resetAttempts: false);
    lastError = 'নেটওয়ার্ক বদলেছে — সংযোগ ফেরানো যায়নি';
    notifyListeners();
    // #৯৪: কারণটি `end_reason`-এ — প্যানেলে «কেন কেটেছে» দৃশ্যমান
    await _fail(cause: 'ice_restart_failed');
  }

  void _stopIceRecovery({required bool resetAttempts}) {
    _iceRestartTimer?.cancel();
    _iceRestartTimer = null;
    _iceRestartWatchdog?.cancel();
    _iceRestartWatchdog = null;
    reconnecting = false;
    if (resetAttempts) _iceRestartAttempts = 0;
  }

  /// রিমোট স্ট্রিম/ট্র্যাক মিলিয়ে **ভিডিও-সহ স্ট্রিমটি** রেন্ডারারে বাঁধে (#৯৫)।
  ///
  /// সাধারণ ক্রম: অডিও-ট্র্যাক (স্ট্রিম #১) আগে, ভিডিও-ট্র্যাক পরে — কখনো একই
  /// স্ট্রিমে, কখনো আলাদা স্ট্রিমে। তাই প্রতিবার ম্যাপে যোগ করে রাউটার থেকে
  /// ভিডিও-সহ আইডিটি নিয়ে বাঁধা হয়; ভিডিও না-আসা পর্যন্ত রেন্ডারার অবাঁধাই থাকে
  /// (কালো নয় — স্ক্রিন «ভিডিও আসছে…» দেখায়)।
  void _attachRemote(MediaStream s, {String? trackKind}) {
    _remoteStreams[s.id] = s;
    _videoRouter.addStream(s.id, <String>[
      if (s.getAudioTracks().isNotEmpty) 'audio',
      if (s.getVideoTracks().isNotEmpty) 'video',
      if (trackKind != null && trackKind.isNotEmpty) trackKind,
    ]);
    final pick = _remoteStreams[_videoRouter.videoStreamId ?? s.id] ?? s;
    _remoteStream = pick;
    final r = remoteRenderer;
    // **ভিডিও-সহ স্ট্রিম এলেই** বাঁধি — `machine.isVideo`-এর ওপর দ্বিতীয়বার
    // নির্ভর করা হয়নি, কারণ সেই `mode` রিং-ফ্রেম থেকে আসে (একটি স্তর ভাঙলে
    // পুরো ছবি অদৃশ্য হতো — ঠিক যা #৯৫-তে ঘটেছিল)
    if (r != null && _videoRouter.hasVideo) r.srcObject = pick;
    notifyListeners();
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

  /// মাপ সার্ভারে পাঠানোর ছন্দ (টাস্ক #৯০)।
  ///
  /// কেন ৫ সে.: কল-স্ক্রিনের নমুনা-টাইমার ২ সে., অথচ প্রতি-নমুনা পোস্ট করলে
  /// এক ঘণ্টার কলে ১৮০০টি অনুরোধ — LAN-ও ভরায়, `call_sessions`-এর সারিও
  /// বারবার লেখা হয়। ৫ সে. মানে অ্যাডমিন প্যানেলের বিলম্ব/জিটার/হারানো মিটার
  /// প্রায়-তাৎক্ষণিক থাকে (প্যানেলের নিজ রিফ্রেশ ৬/১৫ সে.), অথচ গড় ১২টি
  /// রিকোয়েস্ট/মিনিট — বার্তা-পুলিং (৪ সে.)-এর পাশে নগণ্য।
  @visibleForTesting
  static const Duration qualityReportEvery = Duration(seconds: 5);

  /// টেস্টে ঘড়ি কৃত্রিম করে থ্রোটল মাপা যায় (আসল ৫ সে. অপেক্ষা নয়)।
  @visibleForTesting
  DateTime Function()? qualityClockForTest;

  DateTime? _lastQualityPost;

  DateTime get _qualityNow =>
      qualityClockForTest?.call() ?? DateTime.now();

  /// শেষ অবধি যে-মাপটি আছে সেটি বর্তমান অবস্থার (`active`) সঙ্গে পাঠানো।
  /// সার্ভারের ডিডিউপ-শাখা (#৯০-এর পর) অবস্থা-অপরিবর্তিত রেখে শুধু মাপ লেখে,
  /// তাই `call_events`-এ অতিরিক্ত অডিট সারি জমে না।
  Future<void> _pushQuality() async {
    // কেবল কল-চলা অবস্থাতেই: অন্য রাজ্যে `state:'active'` পাঠালে সার্ভার সেটি
    // **রূপান্তর** ধরে `connected_at` বসিয়ে দিত (মাপ-পোস্ট অর্থাৎ রাজ্য-বদল নয়)
    if (quality == null || machine.phase != CallPhase.active) return;
    final now = _qualityNow;
    if (_lastQualityPost != null &&
        now.difference(_lastQualityPost!) < qualityReportEvery) {
      return;
    }
    _lastQualityPost = now;
    await _reportState('active');
  }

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
      // প্যানেল/DB-তে মাপ না-পৌঁছালে সংখ্যাটি শুধু ঐ ফোনেই দেখা যায় — সেটিই
      // «কথা স্লো» রিপোর্টের যাচাই-অযোগ্য অর্ধ ছিল (#৯০)।
      await _pushQuality();
    } catch (e) {
      debugPrint('getStats failed: $e');
    }
  }

  /// [iceRestart] = true হলে **একই PC-তে নতুন ICE-credentials** — `restartIce()`
  /// পরের `createOffer()`-কে নতুন ufrag/pwd.generate করতে বলে (WebRTC-নির্দিষ্ট
  /// নিয়ম; শুধু `createOffer` আবার ডাকলে পুরোনো জোড়াই আসে)। পেলোডে
  /// `restart:1` যায়, যাতে ওপাশে এটিকে renegotiation হিসেবে চেনা যায়।
  Future<void> _makeOffer({bool iceRestart = false}) async {
    final pc = _pc;
    if (pc == null) return;
    if (iceRestart) {
      try {
        await pc.restartIce();
      } catch (e) {
        // পুরোনো প্লাগিনে `restartIce` না-থাকলেও offer পরে যাবে — তবে ICE
        // নতুন হবে না; watchdog পরের চেষ্টা/শেষ ঠিক করবে
        debugPrint('restartIce() ব্যর্থ: $e');
      }
    }
    final offer = await pc.createOffer({
      'offerToReceiveAudio': 1,
      if (machine.isVideo) 'offerToReceiveVideo': 1,
    });
    await pc.setLocalDescription(offer);
    _send({'event': 'offer',
        'call_id': machine.callId ?? '',
        'payload': {
          'sdp': offer.sdp,
          'type': offer.type,
          if (iceRestart) 'restart': 1,
        }});
  }

  /// পুনঃস্থাপন-offer-এর উত্তর (ক্যালি) — `accept`-সংকেত নয়, কারণ কল
  /// ইতিমধ্যে সক্রিয়; শুধু নতুন SDP-অ্যাংসার।
  Future<void> _makeRenegotiationAnswer() async {
    final pc = _pc;
    if (pc == null) return;
    final answer = await pc.createAnswer();
    await pc.setLocalDescription(answer);
    _send({'event': 'answer',
        'call_id': machine.callId ?? '',
        'payload': {'sdp': answer.sdp, 'type': answer.type, 'restart': 1}});
  }

  /// `_pendingOffer` এলে (বা [max] সময় শেষ হলে) সেটিই ফেরায়।
  /// accept-এর দৌড়-শর্ত কমানোর জন্য (#১০২) — ১০০ মি.সে. ধাপে দেখে।
  Future<RTCSessionDescription?> _waitPendingOffer(Duration max) async {
    final until = DateTime.now().add(max);
    while (_pendingOffer == null && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return _pendingOffer;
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

  /// কল ব্যর্থ — **কারণটিও** সার্ভারে `end_reason`-এ যায় (#৯৪)।
  ///
  /// আগে সব জায়গায় খালি হাতে `failed` যেত, ফলে প্যানেল/DB-তে দেখা যেত
  /// «কল ভেঙেছে», কিন্তু «কেন» (মাইক/ক্যামেরা খোলা যায়নি vs SDP বসেনি vs ICE
  /// ফেল) অদৃশ্য — মাপা ০৭/Nov: Mushfik→murshed ৩টি ভিডিও কল `failed`,
  /// `connected_at=NULL`, কোনো কারণ লগ নেই। সার্ভার `end_reason` ৪০ অক্ষরে
  /// কাটে (`call_state.php`), তাই সংকেত ছোট রাখা হয়েছে।
  Future<void> _fail({String cause = 'failed'}) async {
    machine.end(CallEndReason.failed);
    await _teardown();
    await _reportState('failed', endReason: cause);
    notifyListeners();
  }

  /// সব সিগন্যাল একই conv-এ ব্রডকাস্ট হয়; `to` থাকলে নির্দিষ্ট পিয়ারকে
  void _send(Map<String, dynamic> part) {
    final src = _source;
    if (src == null || convId.isEmpty) return;
    final to = (part['to'] ?? machine.peerId ?? '').toString();
    src.send({
      'type': 'signal',
      'conv': convId,
      'call_id': machine.callId ?? '',
      if (to.isNotEmpty) 'to': to,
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
    // টাস্ক #৯০: **প্রতিটি** অবস্থা-লেখায় বর্তমান মাপ সংযুক্ত হয়। আগে কেবল
    // `hangup()`-ই পাঠাত — ফলে "ধরা"/"কাটা"/"ব্যর্থ"-এ শেষ নমুনাটি কখনো বসত না,
    // আর মাপা ফল: `call_sessions.avg_rtt_ms` ৯৮/৯৮ NULL (প্যানেলের মিটার ফাঁকা)।
    final q = quality;
    avgRttMs ??= q?.roundTripMs?.round();
    maxJitterMs ??= q?.jitterMs?.round();
    packetLoss ??= q?.packetsLost;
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

  /// সব ট্র্যাক (ভিডিও আগে) বন্ধ — Android-এ ক্যামেরা **ট্র্যাক stop না-করলে**
  /// রিলিজ হয় না, আর তাতে পরের ভিডিও ডাকের `getUserMedia` ব্যর্থ হতো (#৯৪)।
  Future<void> _stopTracks(MediaStream? s) async {
    if (s == null) return;
    for (final t in <MediaStreamTrack>[
      ...s.getVideoTracks(),
      ...s.getAudioTracks(),
    ]) {
      try {
        await t.stop();
      } catch (e) {
        debugPrint('track stop failed (হারানো নয়, পরের ডাকে আবার চেষ্টা হবে): $e');
      }
    }
  }

  Future<void> _teardown() async {
    // ICE-পুনঃস্থাপনের টাইমার/পতাকা — কল শেষে অবশ্যই বাতিল, নইলে পুরোনো
    // টাইমার পরের কলে offer পাঠাত
    _stopIceRecovery(resetAttempts: true);
    // #৯৪: ট্র্যাক **আলাদা করে `stop()`** দরকার — `MediaStream.dispose()`
    // Android-এ ক্যামেরা/মাইক ছেড়ে দেয় না, ফলে পরের ডাকে `getUserMedia`
    // ব্যর্থ হতো (মাপা: `ringing → failed` ১ সে.-এর মধ্যে, ডাকিনীর পক্ষ থেকে)
    await _stopTracks(_localStream);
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
    // #৯৫: রিমোট স্ট্রিমের হিসাবও পরিষ্কার — নাহলে আগের কলের ভিডিও-স্ট্রিম
    // পরের কলের রেন্ডারারে লেগে ভুল ছবি/কালো টাইল দেখাত
    _remoteStreams.clear();
    _videoRouter.clear();
    _pc = null;
    _pendingOffer = null;
    _pendingIce.clear();
    _remoteReady = false;
    localRenderer = null;
    remoteRenderer = null;
    videoOn = false;
    // স্পিকার-টগল **ঐ কলের** জন্য — পরের কলে মোড-ডিফল্ট থেকে আবার শুরু
    // (গ্রুপে চালু, ১-to-১-এ ইয়ারপিস), না-হলে একবারের টগল চিরকলে লেগে থাকত
    _speakerUserChoice = null;
    joinBlocked = null;
    // P৯: গ্রুপ লিংকগুলোও একই সঙ্গে বন্ধ (১-to-১-এ খালি → অক্ষুণ্ণ আচরণ)
    await _teardownGroup();
  }

  /// স্ক্রিন বন্ধ হলে/নতুন কলের জন্য
  void startFresh() {
    machine.reset();
    _stopIceRecovery(resetAttempts: true);
    _lastIceRestartAt = null;
    peerName = '';
    convId = '';
    lastError = null;
    quality = null;
    _lastQualityPost = null; // পরের কলের প্রথম নমুনা সঙ্গে সঙ্গে পোস্ট হবে
    videoOn = false;
    ringAcked = false;
    deliveryNotice = '';
    // P৯: গ্রুপ-অবস্থাও নতুন কলের জন্য পরিষ্কার (ইঞ্জিন বন্ধ `_teardown`-এ হয়;
    // এখানে শুধু রেফারেন্স, যাতে আগের কলের টাইল নতুন কলে ঢুকে না দেখায়)
    creatorId = '';
    _links.clear();
    _peerReported = '';
    notifyListeners();
  }

  @override
  void dispose() {
    _teardown();
    // টাইমার দুটোও — আগে শুধু `_teardown()` চলত, পুলিং-টাইমার/আউটবক্স বেঁচে
    // থাকত (প্রোভাইডার ডিসপোজেও নেট-ট্র্যাফিক চালু = লিক)
    stopSignalPolling();
    _outbox?.dispose();
    _outbox = null;
    super.dispose();
  }
}
