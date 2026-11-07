/// অডিও ও ভিডিও কলের অবস্থা-যন্ত্র (P৪ ও P৬) — **খাঁটি Dart**, কোনো প্লাগিন/নেটওয়ার্ক ছাড়া।
///
/// কেন আলাদা: `flutter_webrtc` টেস্ট-VM-এ চালানো যায় না, কিন্তু কলের ঝুঁকির
/// অধিকাংশই স্টেট-লজিক — দেরি-আসা সিগন্যাল, একই ইভেন্ট দুবার, দুই পাশে একই
/// সময়ে হ্যাংআপ, রিং-টাইমআউট। সেগুলো এখানে লিখে ইউনিট-টেস্ট করা হয়, আর
/// `CallService` শুধু প্লাগিন-ইভেন্টগুলো এই যন্ত্রে ঢালে।
library;

enum CallPhase { idle, outgoingRinging, incomingRinging, active, ended }

enum CallMode { audio, video }

enum CallEndReason {
  hangup,        // নিজেকে শেষ
  remoteHangup,  // ওপাশ শেষ করেছে
  declined,      // অস্বীকৃত
  missed,        // কেউ ধরেনি (টাইমআউট)
  canceled,      // ডাকিনী নিজেই ফিরে নিয়েছে
  busy,          // ওপাশ অন্য কলে
  failed,        // মিডিয়া/কানেকশন ব্যর্থ
}

class CallTransition {
  final bool accepted;
  final CallPhase phase;
  final CallEndReason? endReason;
  const CallTransition(this.accepted, this.phase, [this.endReason]);
}

/// গ্রুপ কলে একজন ব্যক্তির অবস্থা (`call_participants.state`-এরই প্রতিরূপ)।
enum PeerState { ringing, active, declined, missed, left }

class CallPeer {
  final String userId;
  final String name;
  final PeerState state;
  final DateTime? joinedAt;
  final DateTime? leftAt;

  /// এই পিয়ারের সঙ্গে নিজের পিয়ার-কানেকশন তৈরি কি না (মিডিয়া-স্তরের তথ্য)
  final bool mediaReady;

  const CallPeer({
    required this.userId,
    this.name = '',
    this.state = PeerState.ringing,
    this.joinedAt,
    this.leftAt,
    this.mediaReady = false,
  });

  bool get present => state == PeerState.active;

  CallPeer copyWith({PeerState? state, DateTime? joinedAt, DateTime? leftAt,
      String? name, bool? mediaReady}) =>
      CallPeer(
        userId: userId,
        name: name ?? this.name,
        state: state ?? this.state,
        joinedAt: joinedAt ?? this.joinedAt,
        leftAt: leftAt ?? this.leftAt,
        mediaReady: mediaReady ?? this.mediaReady,
      );
}

class CallMachine {
  CallPhase phase = CallPhase.idle;
  CallMode mode = CallMode.audio;
  CallEndReason? endReason;

  String? callId;
  String? peerId;      // প্রতিপক্ষের user_id
  bool muted = false;

  /// এই কলে আমরা **ডাকিনী (caller)** কি না — `_begin`-এ রাজ্য থেকেই ঠিক হয়ে
  /// যায়। শেষ-লেখায় `call_state.php`-এ কোন `state` পাঠানো বৈধ তা এটির ওপর
  /// নির্ভর করে (সার্ভারের `CALL_TRANSITIONS`: `ringing → ended` **নেই**)।
  bool? outgoing;

  /// সিগন্যাল টাইমার (সার্ভার-ঘড়ি থেকে আসে না — elapsed শুধু UI-র জন্য)
  DateTime? startedAt;
  DateTime? connectedAt;

  /// যে-সব সিগন্যাল উপেক্ষা হয়েছে (ডিবাগ/মেট্রিক)
  int ignoredSignals = 0;

  /// রিং কতক্ষণ — সার্ভারের `CALL_RING_TIMEOUT`-এর সঙ্গে মেলে (৪০ সে.)
  final Duration ringTimeout;

  CallMachine({this.ringTimeout = const Duration(seconds: 40)});

  bool get inCall => phase == CallPhase.active;
  bool get ringing =>
      phase == CallPhase.outgoingRinging || phase == CallPhase.incomingRinging;
  bool get busy => ringing || inCall;
  bool get finished => phase == CallPhase.ended;
  bool get isVideo => mode == CallMode.video;

  Duration elapsed(DateTime now) {
    final from = connectedAt;
    if (from == null) return Duration.zero;
    return now.difference(from);
  }

  /// শেষ-লেখার মুহূর্তে `call_state.php`-এ কোন `state` বৈধ তা ঠিক করে।
  ///
  /// কেন দরকার: সার্ভারের রূপান্তর-মানচিত্র (`_call_lib.php: CALL_TRANSITIONS`)
  /// `ringing → ended` **রাখে না** (ended কেবল `active` থেকে)। আগে সব শেষ-পথেই
  /// `ended` যেত, ফলে ধরা-না-হওয়া কলে প্রতিবার `400 BAD_TRANSITION` — মাপা
  /// ০৭/Nov: ফোনের IP থেকে `call_state.php`-এ **২৫ বার 400** (০৪/Nov ৫,
  /// ০৫/Nov ১৭), গেট K27 এটিই ম্যাপে।
  ///
  /// নিয়ম (তিনটিই মানচিত্রে বৈধ):
  ///  • মিডিয়া একবারও চলেনি + আমরা ডাকিনী → `canceled` (নিজের ডাক বাতিল)
  ///  • মিডিয়া একবারও চলেনি + আমরা ক্যালি  → `missed` (ডাক ধরা হয়নি)
  ///  • মিডিয়া চলেছে (`connectedAt` আছে)     → `ended`
  String endStateForReport() {
    if (connectedAt != null) return 'ended';
    return outgoing == true ? 'canceled' : 'missed';
  }

  /// ১) নিজে ডাকা শুরু
  CallTransition startOutgoing(String id, String peer, DateTime now,
      {CallMode mode = CallMode.audio}) {
    if (busy) {
      ignoredSignals++;
      return CallTransition(false, phase);
    }
    this.mode = mode;
    _begin(id, peer, CallPhase.outgoingRinging, now);
    return CallTransition(true, phase);
  }

  /// ২) অন্যের ডাক পেলে
  CallTransition receiveIncoming(String id, String peer, DateTime now,
      {CallMode mode = CallMode.audio}) {
    if (id == callId && phase == CallPhase.incomingRinging) {
      return CallTransition(true, phase); // ডুপ-ইনভাইট — নতুন কিছু নয়
    }
    if (busy) {
      // ব্যস্ত থাকলে নতুন ডাক গ্রহণ নয় (কল করার অংশ BUSY পাঠাবে)
      ignoredSignals++;
      return CallTransition(false, phase, CallEndReason.busy);
    }
    this.mode = mode;
    _begin(id, peer, CallPhase.incomingRinging, now);
    return CallTransition(true, phase);
  }

  /// ৩) নিজের ডাক ধরা হয়েছে (ওপাশ answer পাঠিয়েছে)
  CallTransition onAnswer(String? id, DateTime now) {
    if (id != null && id != callId) {
      ignoredSignals++;
      return CallTransition(false, phase);
    }
    if (phase != CallPhase.outgoingRinging) {
      ignoredSignals++;
      return CallTransition(false, phase);
    }
    connectedAt = now;
    phase = CallPhase.active;
    return CallTransition(true, phase);
  }

  /// ৪) নিজে ধরা (callee)
  CallTransition accept(DateTime now) {
    if (phase != CallPhase.incomingRinging) {
      ignoredSignals++;
      return CallTransition(false, phase);
    }
    connectedAt = now;
    phase = CallPhase.active;
    return CallTransition(true, phase);
  }

  /// ৫) যে-কোনো দিক থেকে শেষ করা
  CallTransition end(CallEndReason reason, {String? id}) {
    if (id != null && callId != null && id != callId) {
      ignoredSignals++;
      return CallTransition(false, phase);
    }
    if (phase == CallPhase.idle || phase == CallPhase.ended) {
      // ডুপ-হ্যাংআপ: দুই পাশই প্রায় একসাথে বোতাম চেপেছে — স্টেট বদলায় না,
      // কিন্তু **আগের কারণটিই ফেরত যায়**, যাতে UI/লগে "কে আগে কাটে" ঠিক থাকে।
      // (সার্ভারপক্ষেও একই নিশ্চয়তা: চূড়ান্ত-পরে লেখা → ৪০৯ `ENDED`, গেট R৬।)
      return CallTransition(false, phase, endReason);
    }
    endReason = reason;
    phase = CallPhase.ended;
    return CallTransition(true, phase, reason);
  }

  /// ৬) সময়ের টিক — রিং-টাইমআউট ধরা (সার্ভারের sweep-এর আগেই ক্লায়েন্ট UI বন্ধ)
  CallTransition tick(DateTime now) {
    if (!ringing) return CallTransition(false, phase);
    final from = startedAt ?? now;
    if (now.difference(from) <= ringTimeout) return CallTransition(false, phase);
    return end(phase == CallPhase.outgoingRinging
        ? CallEndReason.canceled
        : CallEndReason.missed);
  }

  // ------------------------------------------------------- P৯: গ্রুপ কল (mesh)
  /// সার্ভারের `CALL_MAX_PEERS`-এর প্রতিরূপ (একই সংখ্যা, দুই পাশেই)।
  static const int maxPeers = 4;

  /// গ্রুপ কলের অংশগ্রহণকারী (creator + আমন্ত্রিতরা)। ১-to-১-এ খালি থাকে —
  /// অর্থাৎ পুরোনো `peerId`-ভিত্তিক পথই চলে, নতুন কোনো আচরণ বসে না।
  final Map<String, CallPeer> peers = <String, CallPeer>{};

  /// নিজের user_id (`CallService.meId` এটি বসায়) — গ্রুপে "আমি কে" জানা না-থাকলে
  /// creator/invited গণনা করা যায় না (১-to-১-এ `peerId` = ওপাশের আইডি)।
  String myId = '';
  String get selfId => myId;

  /// আমন্ত্রিতদের মধ্যে অন্তত একজন ধরেছে কি না (নিজেকে গুনে না — সার্ভারের
  /// `call_resolve_session()`-এর গণনার সঙ্গে হুবহু একই নিয়ম)।
  int get othersActive => peers.values
      .where((p) => p.userId != selfId && p.state == PeerState.active)
      .length;
  int get othersRinging => peers.values
      .where((p) => p.userId != selfId && p.state == PeerState.ringing)
      .length;

  /// গ্রুপ কল? (১-to-১-এ `peers` খালিই থাকে → সব পুরোনো পথি আচরণই চলে)
  bool get isGroup => peers.length > 1;

  /// গ্রুপ কল শুরু (ডাকিনীর পাশ)। সীমা/ব্যস্ততা ভঙ্গ করলে `accepted:false`।
  CallTransition startGroup(String id, Map<String, String> invitees, DateTime now,
      {CallMode mode = CallMode.audio}) {
    final me = selfId;
    if (busy || me.isEmpty || invitees.isEmpty || 1 + invitees.length > maxPeers) {
      ignoredSignals++;
      return CallTransition(false, phase);
    }
    this.mode = mode;
    _begin(id, me, CallPhase.outgoingRinging, now);
    peers
      ..clear()
      ..[me] = CallPeer(userId: me, name: 'আপনি', state: PeerState.active, joinedAt: now);
    invitees.forEach((uid, name) =>
        peers[uid] = CallPeer(userId: uid, name: name, state: PeerState.ringing));
    return CallTransition(true, phase);
  }

  /// গ্রুপ রিং পেলে (আমন্ত্রিত পক্ষ): `from` = ডাকিনী, `others` = সঙ্গে আমন্ত্রিত
  /// বাকিরা ("আর কে আছেন" দেখানোর জন্য)।
  CallTransition receiveGroupIncoming(String id, String from, String fromName, DateTime now,
      {List<String> others = const [], CallMode mode = CallMode.audio}) {
    final me = selfId;
    if (me.isEmpty || from.isEmpty) {
      ignoredSignals++;
      return CallTransition(false, phase);
    }
    if (id == callId && phase == CallPhase.incomingRinging) {
      return CallTransition(true, phase);                  // ডুপ-ইনভাইট
    }
    if (busy) {
      ignoredSignals++;
      return CallTransition(false, phase, CallEndReason.busy);
    }
    this.mode = mode;
    _begin(id, from, CallPhase.incomingRinging, now);
    peers
      ..clear()
      ..[from] = CallPeer(userId: from, name: fromName, state: PeerState.active)
      ..[me] = CallPeer(userId: me, name: 'আপনি', state: PeerState.ringing);
    for (final o in others) {
      if (o.isEmpty || o == from || o == me) continue;
      peers[o] = CallPeer(userId: o, name: '', state: PeerState.ringing);
    }
    return CallTransition(true, phase);
  }

  /// ধরা-পরে নিজেকে active করা (গ্রুপে)
  CallTransition selfJoined(DateTime now) {
    if (phase != CallPhase.incomingRinging) {
      ignoredSignals++;
      return CallTransition(false, phase);
    }
    connectedAt = now;
    if (selfId.isNotEmpty) {
      peers[selfId] = (peers[selfId] ?? CallPeer(userId: selfId, name: 'আপনি'))
          .copyWith(state: PeerState.active, joinedAt: now);
    }
    phase = CallPhase.active;
    return CallTransition(true, phase);
  }

  /// প্রতি-অংশগ্রহণকারীর রাজ্য-ইভেন্ট (সার্ভার/সিগন্যাল থেকে) — অজানা আইডি উপেক্ষা।
  CallTransition peerEvent(String uid, PeerState to, DateTime now) {
    final p = peers[uid];
    if (p == null) {
      ignoredSignals++;
      return CallTransition(false, phase);
    }
    if (!peerTransitionOk(p.state, to)) {
      ignoredSignals++;
      return CallTransition(false, phase);
    }
    peers[uid] = p.copyWith(
        state: to,
        joinedAt: to == PeerState.active ? now : p.joinedAt,
        leftAt: to == PeerState.left ? now : p.leftAt);
    final end = resolveEndReason();
    _applyResolution(now, end);
    return CallTransition(true, phase, end);
  }

  /// সামগ্রিক অবস্থা রাজ্যে বসানো (`peerEvent`/`groupTick` দুটোতেই একই নিয়ম,
  /// যাতে টাইমআউটেও UI "কেউ ধরেনি" দেখায় — সার্ভারও একই মুহূর্তে `missed` করে)।
  void _applyResolution(DateTime now, CallEndReason? end) {
    if (end != null && phase != CallPhase.ended) {
      phase = CallPhase.ended;
      endReason = end;
      return;
    }
    if (resolveSessionState() == 'active' && phase != CallPhase.active) {
      connectedAt ??= now;
      phase = CallPhase.active;
    }
  }

  /// সামগ্রিক অবস্থা — সার্ভারের §৩-এর নিয়মেরই ক্লায়েন্ট-প্রতিরূপ (UI আগেই বন্ধ হয়)
  String resolveSessionState() {
    final creator = peers[selfId];
    if (creator != null && creator.state == PeerState.left) return 'ended';
    if (othersActive > 0) return 'active';
    if (othersRinging > 0) {
      // সার্ভারের মতোই: কল একবার কারো কাছে পৌঁছলে অপেক্ষমাণ রিং-এ ফিরে যায় না
      return phase == CallPhase.active ? 'active' : 'ringing';
    }
    final others = peers.values.where((p) => p.userId != selfId).toList(growable: false);
    if (others.isEmpty) return 'ringing';
    final declined = others.where((p) => p.state == PeerState.declined).length;
    final missed = others.where((p) => p.state == PeerState.missed).length;
    final left = others.where((p) => p.state == PeerState.left).length;
    if (declined > 0 && missed == 0 && left == 0) return 'declined';
    if (missed > 0 && declined == 0) return 'missed';
    if (left > 0 || declined > 0 || missed > 0) return 'ended';
    return 'ringing';
  }

  /// সামগ্রিক অবস্থা চূড়ান্ত হলে নিজের রাজ্যও বন্ধ করা হয় (UI-তে "কল শেষ" দেখাতে)
  CallEndReason? resolveEndReason() {
    switch (resolveSessionState()) {
      case 'declined':
        return CallEndReason.declined;
      case 'missed':
        return CallEndReason.missed;
      case 'ended':
        return selfId.isNotEmpty && peers[selfId]?.state == PeerState.left
            ? CallEndReason.hangup
            : CallEndReason.remoteHangup;
      default:
        return null;
    }
  }

  /// গ্রুপ রিং-টাইমআউট: পুরোনো ringing সারিগুলো `missed` — ফেরত: বদলানো আইডি
  List<String> groupTick(DateTime now) {
    final changed = <String>[];
    final from = startedAt ?? now;
    if (now.difference(from) <= ringTimeout) return changed;
    peers.forEach((uid, p) {
      if (p.state == PeerState.ringing) {
        peers[uid] = p.copyWith(state: PeerState.missed, leftAt: now);
        changed.add(uid);
      }
    });
    if (changed.isNotEmpty) _applyResolution(now, resolveEndReason());
    return changed;
  }

  static bool peerTransitionOk(PeerState from, PeerState to) {
    switch (from) {
      case PeerState.ringing:
        return to == PeerState.active || to == PeerState.declined ||
            to == PeerState.missed || to == PeerState.left;
      case PeerState.active:
        return to == PeerState.left;
      case PeerState.declined:
      case PeerState.missed:
      case PeerState.left:
        return false;
    }
  }

  void _begin(String id, String peer, CallPhase p, DateTime now) {
    callId = id;
    peerId = peer;
    phase = p;
    endReason = null;
    muted = false;
    startedAt = now;
    connectedAt = null;
    outgoing = p == CallPhase.outgoingRinging;
  }

  /// নতুন কলের জন্য পরিষ্কার অবস্থা (UI স্ক্রিন বন্ধ করার পর)
  void reset() {
    phase = CallPhase.idle;
    mode = CallMode.audio;
    endReason = null;
    callId = null;
    peerId = null;
    connectedAt = null;
    startedAt = null;
    muted = false;
    outgoing = null;
    // গ্রুপ-সারিও পরিষ্কার (`myId` পরিচয় — সেটি থাকে)
    peers.clear();
  }
}

/// ws-এর `signal` বার্তার ছোট ব্যাখ্যাকারী — প্লাগিন-মুক্ত, টেস্টযোগ্য।
class CallSignal {
  final String event;      // ring | accept | answer | offer | ice | hangup | cancel | busy
  final String callId;
  final String from;
  final CallMode mode;
  final Object? payload;

  const CallSignal({
    required this.event,
    required this.callId,
    required this.from,
    this.mode = CallMode.audio,
    this.payload,
  });

  static CallSignal? parse(Map<dynamic, dynamic>? m) {
    if (m == null) return null;
    final event = (m['event'] ?? '').toString();
    if (event.isEmpty) return null;
    final modeStr = (m['mode'] ?? '').toString().toLowerCase();
    return CallSignal(
      event: event,
      callId: (m['call_id'] ?? '').toString(),
      from: (m['from'] ?? '').toString(),
      mode: modeStr == 'video' ? CallMode.video : CallMode.audio,
      payload: m['payload'],
    );
  }

  Map<String, dynamic> toMessage({String? conv, String? to}) => {
        'type': 'signal',
        if (conv != null) 'conv': conv,
        if (to != null) 'to': to,
        'event': event,
        'call_id': callId,
        'mode': mode.name,
        if (payload != null) 'payload': payload,
      };
}

/// কলের সংযোগ-গুণমানের এক স্ন্যাপশট — `RTCPeerConnection.getStats()`-এর
/// `StatsReport` লিস্ট থেকে **খাঁটি Dart** হিসেবে (প্লাগিন ছাড়া টেস্টযোগ্য)।
///
/// ব্যবহারকারীর ফিডব্যাক: "কথা দেরিতে আদান-প্রদান হয়, স্লো, শব্দ হয়"। এই
/// সংখ্যাগুলো ছাড়া সেটি অনুমানই থাকত — এখন স্ক্রিনে দেখা যায় কোনটি দায়ী:
///  * **বিলম্ব (RTT)** বেশি → নেটওয়ার্ক/হটস্পট-লাটেন্সি
///  * **জিটার-বাফার** বড় → ওয়াইফাই অস্থিরতা (বাফার নিজেই দেরি তৈরি করে)
///  * **প্যাকেট হারানো** → ইন্টারফেরেন্স/AP-আইসোলেশন
///  * RTT কম অথচ শোনা যাচ্ছে না/প্রতিধ্বনি → অডিও-রাউটিং (স্পিকার বনাম ইয়ারপিস)
///  * **ভিডিও ড্রপ** → দুর্বল সংকেতে ফ্রেম ড্রপ
class CallQuality {
  final double? roundTripMs;
  final double? jitterMs;

  /// রিসিভারের জিটার-বাফারের গড় দেরি (মিলিসেকেন্ড) — 'স্লো' অনুভবের প্রধান উৎস
  final double? bufferMs;
  final int packetsLost;
  final int packetsReceived;

  // P৬ ভিডিও মেট্রিক্স
  final int? videoWidth;
  final int? videoHeight;
  final double? videoFps;
  final int framesDropped;
  final int framesDecoded;

  final DateTime at;

  const CallQuality({
    this.roundTripMs,
    this.jitterMs,
    this.bufferMs,
    this.packetsLost = 0,
    this.packetsReceived = 0,
    this.videoWidth,
    this.videoHeight,
    this.videoFps,
    this.framesDropped = 0,
    this.framesDecoded = 0,
    required this.at,
  });

  bool get lostAnything => packetsLost > 0;
  bool get hasVideo => videoHeight != null && videoHeight! > 0;

  /// "এটি সত্যিই ধীর" — UI-তে সতর্কতা দেখানোর মান (LAN-এ সাধারণত RTT <৩০ms)
  bool get slow =>
      (roundTripMs != null && roundTripMs! > 180) ||
      (bufferMs != null && bufferMs! > 200) ||
      (jitterMs != null && jitterMs! > 60) ||
      (framesDropped > 15);

  /// সংক্ষিপ্ত বাংলা লাইন (কল স্ক্রিনে দেখানো)
  String label() {
    final parts = <String>[];
    if (roundTripMs != null) parts.add('বিলম্ব ~${roundTripMs!.round()}ms');
    if (bufferMs != null) parts.add('বাফার ${bufferMs!.round()}ms');
    if (jitterMs != null) parts.add('জিটার ${jitterMs!.round()}ms');
    if (lostAnything) parts.add('হারানো ${packetsLost}pkt');
    if (hasVideo) {
      parts.add('${videoHeight}p');
      if (videoFps != null) parts.add('~${videoFps!.round()}fps');
      if (framesDropped > 0) parts.add('ড্রপ $framesDropped');
    }
    return parts.isEmpty ? 'গুণমান মাপা যায়নি' : parts.join(' · ');
  }

  /// `getStats()`-এর রো-লিস্ট (map আকারে) → স্ন্যাপশট।
  ///
  /// Android/iOS/ডেস্কটপে ফিল্ডের নাম একই (WebRTC স্ট্যান্ডার্ড), তবে সব রোতে
  /// সব ফিল্ড না-ও থাকতে পারে — তাই প্রতিটি `num?` রূপান্তর নিরাপদ।
  static CallQuality? fromStats(List<Map<dynamic, dynamic>> rows, {DateTime? now}) {
    if (rows.isEmpty) return null;
    double? rtt, jitter, buffer;
    var lost = 0, received = 0;
    int? vW, vH;
    double? vFps;
    var vDropped = 0, vDecoded = 0;
    var hasValidVideo = false;

    for (final r in rows) {
      final type = (r['type'] ?? '').toString();
      if (type == 'candidate-pair') {
        final v = _num(r['currentRoundTripTime']);
        if (v != null) rtt = v * 1000;
      } else if (type == 'inbound-rtp') {
        final kind = (r['kind'] ?? r['mediaType']).toString().toLowerCase();
        if (kind == 'audio') {
          final j = _num(r['jitter']);
          if (j != null) jitter = j * 1000;
          final d = _num(r['jitterBufferDelay']);
          final c = _num(r['jitterBufferEmittedCount']);
          if (d != null && c != null && c > 0) buffer = d / c * 1000;
          lost += (_num(r['packetsLost']) ?? 0).round();
          received += (_num(r['packetsReceived']) ??
                  _num(r['packetsCount']) ??
                  0)
              .round();
        } else if (kind == 'video') {
          final w = _num(r['frameWidth']);
          final h = _num(r['frameHeight']);
          if (w != null && h != null) {
            vW = w.round();
            vH = h.round();
            hasValidVideo = true;
          }
          final fps = _num(r['framesPerSecond']);
          if (fps != null) {
            vFps = fps;
            hasValidVideo = true;
          }
          final dropped = _num(r['framesDropped']);
          if (dropped != null) {
            vDropped = dropped.round();
          }
          final decoded = _num(r['framesDecoded']);
          if (decoded != null) {
            vDecoded = decoded.round();
          }
        }
      }
    }

    if (rtt == null && jitter == null && buffer == null && lost == 0 && !hasValidVideo) {
      return null;
    }

    return CallQuality(
      roundTripMs: rtt,
      jitterMs: jitter,
      bufferMs: buffer,
      packetsLost: lost,
      packetsReceived: received,
      videoWidth: vW,
      videoHeight: vH,
      videoFps: vFps,
      framesDropped: vDropped,
      framesDecoded: vDecoded,
      at: now ?? DateTime.now(),
    );
  }

  static double? _num(Object? v) =>
      v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);
}
