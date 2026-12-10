import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/call_models.dart';
import '../models/chat_models.dart';
import '../providers/chat_provider.dart';
import '../services/call_service.dart';
import 'video_call_screen.dart';

/// অডিও কলের স্ক্রিন (P৪) — আউটগোয়িং, ইনকামিং ও চালু—তিনই এক জায়গায়।
///
/// P৬ ভিডিও কলের জন্য `VideoCallScreen` দেখুন। এখানে শুধু অডিও।
/// ⚠️ LAN-স্কোপ: কলের সিগন্যালিং WebSocket-এ যায়, তাই **রিয়েলটাইম সার্ভার চালু
/// থাকতে হবে**; না থাকলে স্ক্রিনটি কারণটা বলে, নীরবে ব্যর্থ হয় না (§২-এর UI-নীতি)।
/// ফোন **বন্ধ** থাকলে কল-ইনভাইট শোনা যায় না (P৫ ব্যাকগ্রাউন্ড রিং) — এটি
/// জানা-সীমাবদ্ধতা, বাগ নয়।
class CallScreen extends StatefulWidget {
  final ChatConversation conversation;
  final bool outgoing;

  const CallScreen({super.key, required this.conversation, this.outgoing = false});

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  Timer? _ticker;
  ChatProvider? _chat;
  CallService? _calls;

  /// ১ সেকেন্ডের টিক গুনে প্রতি দ্বিতীয় টিকে `getStats()` নমুনা নেওয়া হয়
  int _tickCount = 0;

  @override
  void initState() {
    super.initState();
    _chat = context.read<ChatProvider>();
    _calls = context.read<CallService>();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  Future<void> _bootstrap() async {
    final chat = _chat, calls = _calls;
    if (chat == null || calls == null || !mounted) return;
    // সিগন্যাল পাইপলাইন `CallHost` (অ্যাপ-স্তর) আগেই বাঁধে — এখানে শুধু
    // বর্তমান ট্রান্সপোর্ট/পরিচয় নিশ্চিত করা (দ্বৈত-হ্যান্ডলার এড়ানো)
    calls.attachSource(chat.source);
    calls.meId = chat.meId;
    // **কল-ব্যস্ত নীতি**: চলতি/রিং-অবস্থায় আউটগোয়িং স্ক্রিন খুললে সেটি পুরোনো
    // কলের অবস্থাই দেখাত — বিভ্রান্তিকর; তাই সাফ বার্তা দিয়ে ফিরে যাই।
    if (widget.outgoing && calls.busy) {
      _say('আপনি ইতিমধ্যে কলে আছেন — আগে সেই কলটি শেষ করুন');
      Navigator.of(context).maybePop();
      return;
    }
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!mounted) return;
      await calls.tick();
      // `getStats()` সস্তা নয় — প্রতি ২ সেকেন্ডে একবার মাপা হয়
      _tickCount++;
      if (calls.phase == CallPhase.active && _tickCount.isEven) {
        await calls.sampleQuality();
      }
      if (mounted) setState(() {});
    });
    if (widget.outgoing) {
      // `is_me` ভুল/অনুপস্থিত থাকলেও `meId` দিয়ে নিজেকে বাদ পড়ে (মাপা: গেট K20)
      final peer =
          widget.conversation.calleeFor(chat.meId) ?? const ChatPeer(id: '', name: '');
      if (peer.id.isEmpty) {
        _say('প্রতিপক্ষ খুঁজে পাওয়া যায়নি — বার্তা-তালিকা টেনে আবার চেষ্টা করুন');
        return;
      }
      final ok = await calls.place(widget.conversation.id, peer.id, peer.name);
      if (!ok && mounted && calls.lastError != null) _say(calls.lastError!);
    } else {
      calls.lastError = null;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    final calls = _calls;
    // স্ক্রিন বন্ধ হওয়ার আগে কল থামানো হয় না (কল চলতে পারে) — শুধু রিং থামে
    if (calls != null && calls.phase == CallPhase.outgoingRinging) {
      calls.hangup();
    }
    super.dispose();
  }

  void _say(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 3)));
  }

  String get _peerLabel {
    final calls = _calls;
    final chat = _chat;
    if (calls == null) return widget.conversation.displayName;
    if (calls.peerName.isNotEmpty && chat != null) {
      final name = chat.authorName(widget.conversation.id, calls.peerName);
      if (name.isNotEmpty && name != 'অজ্ঞাত') return name;
    }
    return calls.peerName.isNotEmpty
        ? calls.peerName
        : widget.conversation.displayName;
  }

  @override
  Widget build(BuildContext context) {
    final calls = context.watch<CallService>();
    final phase = calls.phase;
    final ended = phase == CallPhase.ended || phase == CallPhase.idle;

    return Scaffold(
      appBar: AppBar(
        title: Text(ended ? 'কল' : 'অডিও কল'),
        actions: [
          // P৬: ভিডিও কলে যাওয়ার শর্টকাট (কল না চললেই দেখায়)
          if (phase == CallPhase.idle || phase == CallPhase.ended)
            IconButton(
              tooltip: 'ভিডিও কল',
              icon: const Icon(Icons.videocam),
              onPressed: () {
                final c = _calls;
                if (c != null && c.busy) {
                  _say('এখন আরেকটি কল চলছে');
                  return;
                }
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(
                    builder: (_) => VideoCallScreen(
                      conversation: widget.conversation,
                      outgoing: true,
                    ),
                  ),
                );
              },
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            const Spacer(),
            CircleAvatar(radius: 46, child: Text(_peerLabel.isEmpty ? '؟' : _peerLabel.substring(0, 1),
                style: const TextStyle(fontSize: 34))),
            const SizedBox(height: 14),
            Text(_peerLabel.isEmpty ? 'প্রতিপক্ষ' : _peerLabel,
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(_statusFor(phase, calls),
                style: TextStyle(color: Colors.grey.shade700)),
            if (phase == CallPhase.active)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                child: Text(
                  _qualityLine(calls),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: calls.quality?.slow == true
                        ? Colors.orange.shade900
                        : Colors.blueGrey.shade700,
                  ),
                ),
              ),
            if (calls.lastError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
                child: Text(calls.lastError!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.red.shade700, fontSize: 12.5)),
              ),
            const Spacer(),
            _controls(calls, phase),
            const SizedBox(height: 26),
          ],
        ),
      ),
    );
  }

  /// মাপা সংযোগ-গুণমান + তার অর্থ-পরামর্শ। ব্যবহারকারীর ফিডব্যাক ছিল "কথা
  /// দেরিতে হয়, স্লো, শব্দ হয়" — সংখ্যা ছাড়া সেটি অনুমানই থাকত।
  String _qualityLine(CallService calls) {
    final q = calls.quality;
    final head = q?.label() ?? 'গুণমান মাপা হচ্ছে…';
    if (q == null) return head;
    final hint = <String>[];
    if (q.slow) hint.add('নেটওয়ার্ক ধীর — দুই ফোনই রাউটার/হটস্পটের কাছে নিন');
    if (calls.speakerOn && !q.slow) {
      hint.add('স্পিকারে কথা আসছে অথচ শব্দ/প্রতিধ্বনি লাগছে → “স্পিকার বন্ধ” '
          'চাপলে ইয়ারপিসে পরিষ্কার শোনা যায়');
    }
    if (q.lostAnything && q.packetsReceived > 0 && q.packetsLost * 50 > q.packetsReceived) {
      hint.add('প্যাকেট হারানো বেশি — ওয়াইফাই ইন্টারফেরেন্স/AP-আইসোলেশন সন্দেহ');
    }
    return hint.isEmpty ? head : '$head\n${hint.join(' · ')}';
  }

  String _statusFor(CallPhase p, CallService c) {
    switch (p) {
      case CallPhase.outgoingRinging:
        // R-৯: অ্যাক/নন-কনফার্মড দুটোই এখানে দেখায় — "পৌঁছেছে ✓" = ওপাশের
        // অ্যাপ নিশ্চিত করেছে; নোটিশ = সার্ভার লিখেছে কিন্তু নিশ্চিতকরণ ফেরেনি
        // (পুরোনো APK-তে অ্যাক-কোড নেই, তাই এটি ভয়-পড়ার বিষয় নয়)
        if (c.ringAcked) return 'ডাকা হচ্ছে… · ওপাশের ফোনে পৌঁছেছে ✓';
        if (c.deliveryNotice.isNotEmpty) return 'ডাকা হচ্ছে… · ${c.deliveryNotice}';
        return 'ডাকা হচ্ছে…';
      case CallPhase.incomingRinging:
        return 'কল incoming — $_peerLabel ডাকছেন';
      case CallPhase.active:
        // নেট-হান্ডওভার: ICE পুনঃস্থাপন চলছে — ব্যবহারকারী যেন না ভাবেন কল কেটে গেছে
        if (c.reconnecting) {
          return 'নেটওয়ার্ক বদলেছে — সংযোগ পুনঃস্থাপন হচ্ছে… '
              '(${c.iceRestartAttempts}/${c.maxIceRestartAttempts})';
        }
        final e = c.machine.elapsed(DateTime.now());
        return '${e.inMinutes.toString().padLeft(2, '0')}:'
            '${(e.inSeconds % 60).toString().padLeft(2, '0')} · '
            '${c.hasRemoteAudio ? 'অডিও সংযুক্ত' : 'সংযোগ তৈরি হচ্ছে…'}'
            '${c.machine.ignoredSignals > 0 ? ' · ${c.machine.ignoredSignals} দেরি-সিগন্যাল উপেক্ষা' : ''}';
      case CallPhase.ended:
        return 'কল শেষ · ${_reasonLabel(c.machine.endReason)}';
      case CallPhase.idle:
        return 'কল শুরু করুন';
    }
  }

  String _reasonLabel(CallEndReason? r) => switch (r) {
        null => '',
        CallEndReason.hangup => 'নতুন করে শেষ করুন',
        CallEndReason.remoteHangup => 'ওপাশ শেষ করেছে',
        CallEndReason.declined => 'অস্বীকৃত',
        CallEndReason.missed => 'কেউ ধরেনি',
        CallEndReason.canceled => 'ডাক বাতিল',
        CallEndReason.busy => 'ওপাশ ব্যস্ত',
        CallEndReason.failed => 'মিডিয়া সংযোগ ব্যর্থ',
      };

  Widget _controls(CallService calls, CallPhase p) {
    if (p == CallPhase.incomingRinging) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Colors.green.shade700),
            icon: const Icon(Icons.call),
            label: const Text('ধরুন'),
            onPressed: () => calls.accept(),
          ),
          const SizedBox(width: 18),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            icon: const Icon(Icons.call_end),
            label: const Text('অস্বীকার'),
            onPressed: () => calls.decline(),
          ),
        ],
      );
    }
    if (p == CallPhase.active) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton.filledTonal(
            tooltip: calls.muted ? 'মাইক চালু' : 'মাইক বন্ধ',
            icon: Icon(calls.muted ? Icons.mic_off : Icons.mic),
            onPressed: () => calls.toggleMute(),
          ),
          const SizedBox(width: 18),
          IconButton.filledTonal(
            tooltip: calls.speakerOn ? 'স্পিকার বন্ধ' : 'স্পিকার চালু',
            icon: const Icon(Icons.volume_up),
            onPressed: () => calls.toggleSpeaker(),
          ),
          const SizedBox(width: 18),
          IconButton.filled(
            tooltip: 'কল শেষ',
            style: IconButton.styleFrom(backgroundColor: Colors.red.shade700),
            icon: const Icon(Icons.call_end),
            onPressed: () => calls.hangup(),
          ),
        ],
      );
    }
    if (p == CallPhase.outgoingRinging) {
      return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton.filled(
          tooltip: 'বাতিল',
          style: IconButton.styleFrom(backgroundColor: Colors.red.shade700),
          icon: const Icon(Icons.call_end),
          onPressed: () => calls.hangup(),
        ),
      ]);
    }
    // ended/idle
    return Column(
      children: [
        FilledButton.icon(
          icon: const Icon(Icons.call),
          label: const Text('আবার ডাকুন'),
          onPressed: () async {
            calls.startFresh();
            final peer = widget.conversation.calleeFor(_chat?.meId ?? '');
            if (peer == null) {
              _say('প্রতিপক্ষ খুঁজে পাওয়া যায়নি — বার্তা-তালিকা টেনে আবার চেষ্টা করুন');
              return;
            }
            final ok = await calls.place(
                widget.conversation.id, peer.id, peer.name);
            if (!ok && mounted && calls.lastError != null) _say(calls.lastError!);
          },
        ),
        const SizedBox(height: 8),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('বন্ধ করুন')),
      ],
    );
  }
}
