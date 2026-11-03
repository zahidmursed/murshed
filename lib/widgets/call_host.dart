import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';


import '../models/call_models.dart';
import '../models/chat_models.dart';
import '../providers/chat_provider.dart';
import '../screens/call_screen.dart';
import '../screens/group_call_screen.dart';
import '../services/call_ring_policy.dart';
import '../services/call_service.dart';
import '../utils/alert_helper.dart';
import '../utils/app_nav.dart';
import '../utils/call_guard.dart';

/// অ্যাপ-স্তরের কল-ওয়ারিং (P৪-সংস্কার + P৫ ব্যাকগ্রাউন্ড রিং)।
///
/// **ফিল্ড-ফিডব্যাক ১ (২০২৬-১১-০২): "কল দিলে অন্য মোবাইলে কোনো একশন হয় না।"**
/// কারণটি ছিল গাঁথনিক: সিগন্যাল-হ্যান্ডলার, ws সোর্স ও নিজের পরিচয়
/// `CallScreen`-এর ভেতরেই বাঁধা থাকত — অর্থাৎ ক্যালির সেই স্ক্রিন খোলা
/// না-হওয়া পর্যন্ত `ring` বার্তা কেউ শুনতেই পেত না। এখন বাঁধাটি এখানে।
///
/// **ফিল্ড-ফিডব্যাক ২ (P৫): "স্ক্রিন অফ করে রাখলে কল আসে না।"**
/// অ্যাপ পেছনে থাকলে `CallScreen` তোলা যায় না (কোনো Activity দৃশ্যমান নয়),
/// আর Doze ws সকেট ঠান্ডা করে। তাই এখানেই লাইফসাইকেল দেখে সিদ্ধান্ত নেওয়া হয়
/// (`CallRingPolicy`): সামনে থাকলে স্ক্রিন, পেছনে থাকলে **full-screen-intent**
/// নোটিফিকেশন + foreground service-এ প্রসেস বাঁচিয়ে রাখা।
///
/// `CallScreen` তাই শুধু উপস্থাপনা (ring UI / কন্ট্রোল / টাইমার) — সিগন্যাল
/// পাইপলাইন এর ওঠা-নামার সঙ্গে ওঠে-নামে না।
class CallHost extends StatefulWidget {
  final Widget child;

  const CallHost({super.key, required this.child});

  @override
  State<CallHost> createState() => _CallHostState();
}

class _CallHostState extends State<CallHost> with WidgetsBindingObserver {
  ChatProvider? _chat;
  CallService? _calls;
  void Function(Map<dynamic, dynamic>)? _handler;

  /// যে ট্রান্সপোর্ট এখন CallService-এ বাঁধা — বদলালেই নতুনটি বসাও
  Object? _wiredSource;
  bool _ringShown = false;

  /// লাইফসাইকেল-ধরা — `CallScreen` তোলা যাবে কি না তা এই মানই ঠিক করে
  AppLifecycleState _lifecycle = AppLifecycleState.resumed;

  /// চলমান রিং-নোটিফিকেশন আছে কি না (ডুপ-কল/ডুপ-মোছা এড়াতে)
  bool _notifShown = false;
  String _notifFor = '';

  /// সেটিংস-টগল ChatProvider-এ (`keepAliveInBackground`) — এই স্টেট নিজের
  /// প্রিফারেন্স ধরে না, কারণ সেটিংস-শিট প্রোভাইডারের মাধ্যমেই বদলায় এবং
  /// `notifyListeners()` → এখানকার `_syncGuard()` চালু/বন্ধ দুটোই ঘুরিয়ে দেয়।

  @override
  void initState() {
    super.initState();
    final chat = context.read<ChatProvider>();
    final calls = context.read<CallService>();
    _chat = chat;
    _calls = calls;
    _handler = (m) => calls.handleSignal(m);
    chat.addSignalHandler(_handler!);
    chat.addListener(_onChatChanged);
    calls.addListener(_onCallChanged);
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _wire();
      _syncGuard();      // টগল-অন + লগইন থাকলে শুরুতেই service চালু
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _chat?.removeListener(_onChatChanged);
    _calls?.removeListener(_onCallChanged);
    final h = _handler;
    if (h != null) _chat?.removeSignalHandler(h);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    // ফোনে ফিরে আসা মানেই লক-স্ক্রিন নোটিফিকেশনের দরকার নেই; স্ক্রিন নিজেই
    // রিং UI দেখাবে (না-দেখলে নোটিফিকেশনটা আবার বসবে `_onCallChanged`-এ)
    if (state == AppLifecycleState.resumed) {
      _clearNotification();
      _wire();
      _reevaluateRing();
    } else {
      _syncGuard();
      _reevaluateRing();
    }
  }

  /// ট্রান্সপোর্ট বদলালে (polling↔ws, resume-পর `retryRealtime`) পুরোনো সকেটে
  /// সিগন্যাল আটকে যাওয়া ঠেকায়; নিজের পরিচয় (`meId`)ও সঙ্গে সঙ্গে বসে।
  void _wire() {
    final chat = _chat, calls = _calls;
    if (chat == null || calls == null) return;
    final src = chat.source;
    if (!identical(src, _wiredSource)) {
      calls.attachSource(src);
      _wiredSource = src;
    }
    if (chat.meId.isNotEmpty) calls.meId = chat.meId;
  }

  /// প্রোভাইডার বদলালে (টগল/লগইন/ট্রান্সপোর্ট) — কিপ-অ্যালাইভ সিদ্ধান্তও নতুন করে
  void _onChatChanged() {
    _wire();
    _syncGuard();
  }

  void _onCallChanged() {
    _wire();
    _reevaluateRing();
    _syncGuard();
  }

  /// নীতি-টেবিল ([CallRingPolicy]) থেকে UI/নোটিফিকেশন সিদ্ধান্ত
  void _reevaluateRing() {
    final calls = _calls;
    if (calls == null) return;
    final phase = calls.phase;

    if (CallRingPolicy.shouldClearNotification(phase)) {
      _ringShown = false;
      _clearNotification();
      return;
    }

    switch (CallRingPolicy.actionFor(lifecycle: _lifecycle, phase: phase)) {
      case RingAction.showInApp:
        _showCallScreen(calls);
        break;
      case RingAction.showNotification:
        _showNotification(calls, phase);
        break;
      case RingAction.none:
        break;
    }
  }

  /// রিং এলে স্ক্রিন ওঠে — তালিকা-পাতা, থ্রেড, সেটিংস যেকোনো জায়গায় বসে থাকলেও
  void _showCallScreen(CallService calls) {
    if (calls.phase != CallPhase.incomingRinging || _ringShown) return;
    _ringShown = true;
    // নতুন কথোপকথন লোকাল তালিকায় এখনো না-ও থাকতে পারে (কল-ই-প্রথম সংযোগ)
    final known = calls.convId.isEmpty ? null : _chat?.conversationOf(calls.convId);
    final conv = known ?? ChatConversation(id: calls.convId, title: calls.peerName);
    // P৯: গ্রুপ ডাক → টাইল-স্ক্রিন (১-to-১-এর CallScreen ভাঙে না)
    final screen = calls.isGroup
        ? GroupCallScreen(conversation: conv, outgoing: false)
        : CallScreen(conversation: conv, outgoing: false);
    pushRoot<void>((_) => screen).then((_) => _ringShown = false);
  }

  /// অ্যাপ পেছনে — নেটিভ full-screen-intent নোটিফিকেশন (লক-স্ক্রিনে রিং UI)।
  ///
  /// নেটিভ ব্যর্থ হলে (পারমিশন/ROM) অন্তত ভাইব্রেশন — ব্যবহারকারী টের পান
  /// যে কল এসেছে; `AlertHelper.vibrate`-এর মতোই নীরব-ফলব্যাক।
  Future<void> _showNotification(CallService calls, CallPhase phase) async {
    final callId = calls.callId;
    if (_notifShown && _notifFor == callId) return;
    final title = phase == CallPhase.active
        ? 'কল চলছে'
        : (phase == CallPhase.outgoingRinging
            ? 'কল করা হচ্ছে…'
            : (calls.isGroup ? 'গ্রুপ কলে ডাকা হয়েছে' : 'ইনকামিং কল'));
    final body = phase == CallPhase.active
        ? 'চাপ দিয়ে কলে ফিরুন'
        : '${calls.peerName.isEmpty ? 'নতুন কল' : calls.peerName} · চাপুন';
    final ok = await CallGuard.ringNotify(callId: callId, title: title, body: body);
    if (!mounted) return;
    setState(() {
      _notifShown = ok;
      _notifFor = callId;
    });
    if (!ok) {
      guardLog('ringNotify ব্যর্থ → শুধু ভাইব্রেশন (rom/পারমিশন দেখুন)');
      await AlertHelper.vibrate(400);
    }
  }

  Future<void> _clearNotification() async {
    if (!_notifShown && _notifFor.isEmpty) return;
    _notifShown = false;
    _notifFor = '';
    await CallGuard.ringCancel();
  }

  /// Foreground service (প্রসেস-কিপার) চালু/থামানো — নীতি: [CallRingPolicy]।
  ///
  /// কল চললে **টগল-নিরপেক্ষে** `call` মোডে চালায় (এই অবস্থায় service থামলে
  /// Android কল-সেশন নিজেরই কেটে দেয়), আর টগল-অন + লগইনে `keepalive` মোডে।
  Future<void> _syncGuard() async {
    final calls = _calls, chat = _chat;
    if (calls == null || chat == null) return;
    final want = CallRingPolicy.shouldRunKeepAlive(
      enabled: chat.keepAliveInBackground,
      loggedIn: chat.loggedIn,
      phase: calls.phase,
    );
    if (!want) {
      await CallGuard.stop();
      return;
    }
    await CallGuard.start(call: CallRingPolicy.isInCall(calls.phase));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
