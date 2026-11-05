import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/call_models.dart';
import '../models/chat_models.dart';
import '../providers/chat_provider.dart';
import '../services/call_service.dart';

/// গ্রুপ কলের স্ক্রিন (P৯, mesh ≤৪)।
///
/// `CallScreen`-এর (P৪) বড়-ভাই শুধু টাইল-গ্রিডে — কন্ট্রোল, টাইমার আর
/// "কে ডেকেছে/কে ধরেছে" একই ভাষায় দেখানো হয়, কারণ একই `CallService`/
/// `CallMachine` দুটোই চালায়।
///
/// ⚠️ **যা এখনো ফোনে মাপা নয়:** ৩+ জনে একসাথে কথা (প্রতি ফোনে ≤৩টি ডাউনলিংক
/// স্ট্রিম), প্রতিধ্বনি, CPU/গরম। ল্যাবে ২টি ফোন থাকায় এই স্ক্রিনের **মিডিয়া**
/// অংশ ডিভাইস-টেস্ট ছাড়া "সম্পন্ন" বলা হয়নি — `PLAN-GROUP-CALL-MESH.md` §৬/§৯।
/// যা মাপা হয়েছে: রাজ্য ও সিগন্যাল-ক্রম (`test/group_call_service_test.dart` ১৭টি,
/// `test/group_call_machine_test.dart` ১৫টি) ও সার্ভার-পক্ষ (G1–G17)।
class GroupCallScreen extends StatefulWidget {
  final ChatConversation conversation;
  final bool outgoing;

  /// যাকে ডাকা হচ্ছে (user_id → নাম) — `outgoing: true` হলে এই স্ক্রিনই
  /// `call_create.php`-এ গ্রুপ সেশন খুলে সবার `ring` পাঠায়।
  final Map<String, String> invitees;

  const GroupCallScreen(
      {super.key,
      required this.conversation,
      this.outgoing = false,
      this.invitees = const {}});

  @override
  State<GroupCallScreen> createState() => _GroupCallScreenState();
}

class _GroupCallScreenState extends State<GroupCallScreen> {
  Timer? _ticker;
  ChatProvider? _chat;
  CallService? _calls;
  int _tickCount = 0;

  @override
  void initState() {
    super.initState();
    _chat = context.read<ChatProvider>();
    _calls = context.read<CallService>();
    // রাজ্য বদলালে (পিয়ার যোগ/ছেড়া/সমাপ্তি) টাইল সঙ্গে সঙ্গে তাজা হতে হবে —
    // টিকার ১ সে.-এর অপেক্ষায় বসে থাকলে "কে ছেড়েছে" দেরিতে দেখাত
    _calls?.addListener(_onCallsChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  void _onCallsChanged() {
    if (!mounted) return;
    final calls = _calls;
    if (calls != null && calls.phase == CallPhase.ended) {
      _ticker?.cancel();
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {});
  }

  Future<void> _bootstrap() async {
    final chat = _chat, calls = _calls;
    if (chat == null || calls == null || !mounted) return;
    // null-সোর্সে আগের ভালো ট্রান্সপোর্ট মুছে ফেলা হয় না (CallHost-ই মূল ওয়্যারার)
    final src = chat.source;
    if (src != null) calls.attachSource(src);
    // CallHost-এর মতোই: provider পরিচয় না-জানলে আগের মানই রাখি
    if (chat.meId.isNotEmpty) calls.meId = chat.meId;

    // ডাকিনীর পাশ: এই স্ক্রিনই সেশন খোলে ও সবার রিং পাঠায়
    if (widget.outgoing) {
      if (widget.invitees.isEmpty) {
        _say('ডাকার মতো কাউকে বাছনি করেননি');
        Navigator.of(context).maybePop();
        return;
      }
      final ok = await calls.startGroup(widget.conversation.id, widget.invitees);
      if (!mounted) return;
      if (!ok) {
        if (calls.lastError != null && calls.lastError!.isNotEmpty) {
          _say(calls.lastError!);
        }
        Navigator.of(context).maybePop();
        return;
      }
      setState(() {});
    }

    _ticker = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!mounted) return;
      await calls.tick();
      _tickCount++;
      if (calls.phase == CallPhase.active && _tickCount.isEven) {
        await calls.sampleGroupQuality();
      }
      if (calls.phase == CallPhase.ended) {
        _ticker?.cancel();
        if (!mounted) return; // await-এর পর context — টিকার বন্ধ হওয়ার দৌড়
        Navigator.of(context).maybePop();
        return;
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    final calls = _calls;
    calls?.removeListener(_onCallsChanged);
    // কল চলতে থাকলে স্ক্রিন বন্ধ করে থামানো হয় না (P৫-এর নীতিই অনুসরণ)
    if (calls != null && calls.phase == CallPhase.outgoingRinging) {
      calls.leaveGroup();
    }
    super.dispose();
  }

  void _say(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg), duration: const Duration(seconds: 3)));
  }

  String get _status {
    final c = _calls;
    if (c == null) return '';
    final ringing = c.machine.othersRinging;
    final active = c.machine.othersActive;
    switch (c.phase) {
      case CallPhase.incomingRinging:
        // #৮১: "ধরুন" ব্যর্থ হলে রিং থাকে — রি-ট্রাই সম্ভব বলে স্ক্রিনেই লেখা
        return c.joinBlocked == null
            ? '${c.peerName} আপনাকে ডেকেছেন'
            : '${c.peerName} আপনাকে ডেকেছেন · আবার চেষ্টা করুন';
      case CallPhase.outgoingRinging:
        return active == 0
            ? 'ডাকা হচ্ছে… · $ringing জনের ফোনে'
            : '$active জন কথা বলছেন · $ringing জন রিং-এ';
      case CallPhase.active:
        final el = c.machine.elapsed(DateTime.now());
        final m = (el.inSeconds ~/ 60).toString().padLeft(2, '0');
        final s = (el.inSeconds % 60).toString().padLeft(2, '0');
        final q = c.quality;
        final extra = q == null
            ? ''
            : ' · ${q.roundTripMs?.toStringAsFixed(0) ?? '?'}মি.সে.'
                '${q.lostAnything ? ' · হারানো ${q.packetsLost}' : ''}';
        return 'চলছে $m:$s$extra';
      case CallPhase.ended:
        return _endText(c.machine.endReason);
      case CallPhase.idle:
        return '';
    }
  }

  static String _endText(CallEndReason? r) => switch (r) {
        CallEndReason.hangup => 'আপনি কল ছেড়ে দিয়েছেন',
        CallEndReason.remoteHangup => 'ডাকিনী কল শেষ করেছেন',
        CallEndReason.declined => 'অস্বীকৃত',
        CallEndReason.missed => 'কেউ ধরেনি',
        CallEndReason.canceled => 'ডাক ফিরে নেওয়া হয়েছে',
        CallEndReason.busy => 'ওপাশ ব্যস্ত',
        CallEndReason.failed => 'সংযোগ ব্যর্থ',
        null => 'কল শেষ',
      };

  @override
  Widget build(BuildContext context) {
    final calls = _calls;
    final peers = calls?.groupPeers ?? const <CallPeer>[];
    final incoming = calls?.phase == CallPhase.incomingRinging;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.conversation.title.isEmpty
            ? 'গ্রুপ কল'
            : widget.conversation.title),
        automaticallyImplyLeading: false,
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(_status,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 15)),
            ),
            if (calls?.lastError != null && calls!.lastError!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(calls.lastError!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.orangeAccent)),
              ),
            Expanded(
              child: GridView.count(
                padding: const EdgeInsets.all(12),
                crossAxisCount: peers.length <= 1 ? 1 : 2,
                childAspectRatio: 1.15,
                children: [
                  for (final p in peers) _tile(p, calls!),
                ],
              ),
            ),
            _controls(calls, incoming),
          ],
        ),
      ),
    );
  }

  Widget _tile(CallPeer p, CallService calls) {
    final self = p.userId == calls.machine.selfId;
    final color = switch (p.state) {
      PeerState.active => Colors.green,
      PeerState.ringing => Colors.amber,
      PeerState.declined => Colors.blueGrey,
      PeerState.missed => Colors.blueGrey,
      PeerState.left => Colors.red,
    };
    final label = switch (p.state) {
      PeerState.active => 'কথায় আছে',
      PeerState.ringing => 'রিং হচ্ছে…',
      PeerState.declined => 'অস্বীকার করেছে',
      PeerState.missed => 'ধরেনি',
      PeerState.left => 'ছেড়ে দিয়েছে',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircleAvatar(
              radius: 26,
              backgroundColor: color.withValues(alpha: 0.25),
              child: Text((p.name.isEmpty ? p.userId : p.name).characters.first,
                  style: TextStyle(color: color, fontSize: 20)),
            ),
            const SizedBox(height: 8),
            Text(self ? '${p.name.isEmpty ? 'আপনি' : p.name} (আপনি)'
                : (p.name.isEmpty ? '—' : p.name),
                maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            Text(label,
                style: TextStyle(fontSize: 12, color: color)),
            if (self && calls.muted)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('মিউট 🔇', style: TextStyle(fontSize: 12)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _controls(CallService? calls, bool incoming) {
    if (calls == null) return const SizedBox.shrink();
    if (incoming) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            FloatingActionButton.extended(
              // একই স্ক্রিনে দুটি FAB → Hero ট্যাগ আলাদা করতেই হবে, নইলে
              // নেভিগেশনে "multiple heroes share the same tag" অ্যাসার্শন
              // (টেস্টে ধরা পড়েছে: test/group_call_screen_test.dart)
              heroTag: 'group-decline',
              backgroundColor: Colors.red.shade700,
              onPressed: () async {
                await calls.declineGroup();
                if (mounted) Navigator.of(context).maybePop();
              },
              icon: const Icon(Icons.call_end),
              label: const Text('অস্বীকার'),
            ),
            FloatingActionButton.extended(
              heroTag: 'group-accept',
              backgroundColor: Colors.green.shade700,
              onPressed: () async {
                await calls.acceptGroup();
                // ব্যর্থ হলে (পারমিশন/মিডিয়া) রিং-এই থাকে — কারণ স্ন্যাকবারেও
                // দেখাতে হবে, নইলে উপরের সরু ব্যানার নজর এড়ায় (#৮১)
                if (!mounted) return;
                if (calls.joinBlocked != null) {
                  _say(calls.lastError ??
                      'মাইক চালু করা যায়নি — অনুমতি দিয়ে আবার চাপুন');
                }
              },
              icon: const Icon(Icons.call),
              label: const Text('ধরুন'),
            ),
          ],
        ),
      );
    }
    final active = calls.phase == CallPhase.active;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          IconButton(
            tooltip: calls.muted ? 'মিউট খুলুন' : 'মিউট করুন',
            icon: Icon(calls.muted ? Icons.mic_off : Icons.mic),
            onPressed: () async {
              await calls.toggleMute();
              if (mounted) setState(() {});
            },
          ),
          IconButton(
            tooltip: calls.speakerOn ? 'স্পিকার বন্ধ' : 'স্পিকার চালু',
            icon: Icon(calls.speakerOn
                ? Icons.volume_up
                : Icons.hearing_disabled),
            onPressed: () async {
              await calls.toggleSpeaker();
              if (mounted) setState(() {});
            },
          ),
          FloatingActionButton(
            heroTag: 'group-leave',
            backgroundColor: active ? Colors.red.shade700 : Colors.blueGrey,
            onPressed: () async {
              await calls.leaveGroup();
              if (mounted) Navigator.of(context).maybePop();
            },
            child: const Icon(Icons.call_end),
          ),
        ],
      ),
    );
  }
}
