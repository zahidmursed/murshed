import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:provider/provider.dart';

import '../models/call_models.dart';
import '../models/chat_models.dart';
import '../providers/chat_provider.dart';
import '../services/call_service.dart';

/// P৬: ১-to-১ ভিডিও কল স্ক্রিন
///
/// লেআউট:
///  • ফুল-স্ক্রিন ব্যাকগ্রাউন্ড — রিমোট ভিডিও (RTCVideoView)
///  • নীচে-ডানে PiP ওভারলে — লোকাল ক্যামেরা (১২০×১৬০)
///  • নীচে বাটন-বার — শেষ করুন, ক্যামেরা সুইচ, মাইক, ভিডিও টগল
///
/// ⚠️ LAN-only: কোনো STUN/TURN নেই, রাউটার একই থাকতে হবে।
class VideoCallScreen extends StatefulWidget {
  final ChatConversation conversation;
  /// true = caller শুরু করছে; false = callee ধরছে
  final bool outgoing;

  const VideoCallScreen({
    super.key,
    required this.conversation,
    this.outgoing = false,
  });

  @override
  State<VideoCallScreen> createState() => _VideoCallScreenState();
}

class _VideoCallScreenState extends State<VideoCallScreen> {
  Timer? _ticker;
  ChatProvider? _chat;
  CallService? _calls;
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
    calls.attachSource(chat.source);
    calls.meId = chat.meId;
    // চলতি/রিং-অবস্থায় নতুন আউটগোয়িং ভিডিও-স্ক্রিন নয় — পুরোনো কলের UI
    // দেখানোই বিভ্রান্তির কারণ ছিল।
    if (widget.outgoing && calls.busy) {
      _say('আপনি ইতিমধ্যে কলে আছেন — আগে সেই কলটি শেষ করুন');
      Navigator.of(context).maybePop();
      return;
    }
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!mounted) return;
      await calls.tick();
      _tickCount++;
      if (calls.phase == CallPhase.active && _tickCount.isEven) {
        await calls.sampleQuality();
      }
      if (mounted) setState(() {});
    });
    if (widget.outgoing) {
      final peer = widget.conversation.peers.firstWhere(
          (p) => !p.isMe,
          orElse: () => const ChatPeer(id: '', name: ''));
      if (peer.id.isEmpty) {
        _say('প্রতিপক্ষ পাওয়া যায়নি');
        return;
      }
      final ok = await calls.placeVideo(
          widget.conversation.id, peer.id, peer.name);
      if (!ok && mounted && calls.lastError != null) _say(calls.lastError!);
    } else {
      calls.lastError = null;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    final calls = _calls;
    if (calls != null && calls.phase == CallPhase.outgoingRinging) {
      calls.hangup();
    }
    super.dispose();
  }

  void _say(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 3)));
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
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // ── রিমোট ভিডিও (ফুল-স্ক্রিন ব্যাকগ্রাউন্ড) ──────────────────────
          _remoteVideoWidget(calls),

          // ── লোকাল ক্যামেরা PiP (নীচে-ডানে) ─────────────────────────────────
          if (!ended) _localPip(calls),

          // ── উপরে: নাম + অবস্থা ───────────────────────────────────────────────
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Column(
                children: [
                  const SizedBox(height: 8),
                  Text(
                    _peerLabel.isEmpty ? 'ভিডিও কল' : _peerLabel,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        shadows: [Shadow(blurRadius: 4)]),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _statusFor(phase, calls),
                    style: const TextStyle(
                        color: Colors.white70, fontSize: 13,
                        shadows: [Shadow(blurRadius: 2)]),
                  ),
                  if (calls.quality != null && phase == CallPhase.active)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 2),
                      child: Text(
                        calls.quality!.label(),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          color: calls.quality!.slow
                              ? Colors.orange.shade300
                              : Colors.white60,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),

          // ── ত্রুটি বার্তা ──────────────────────────────────────────────────
          if (calls.lastError != null)
            Positioned(
              top: 90,
              left: 16,
              right: 16,
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                    color: Colors.red.shade900.withAlpha(200),
                    borderRadius: BorderRadius.circular(8)),
                child: Text(calls.lastError!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 12)),
              ),
            ),

          // ── নীচে: বাটন-বার ────────────────────────────────────────────────
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _controls(calls, phase),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── রিমোট ভিডিও ─────────────────────────────────────────────────────────
  Widget _remoteVideoWidget(CallService calls) {
    final renderer = calls.remoteRenderer;
    if (renderer == null || calls.phase != CallPhase.active) {
      // কল চালু না বা renderer নেই → অন্ধকার ব্যাকগ্রাউন্ড + আইকন
      return Container(
        color: Colors.black87,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.videocam_off, size: 64, color: Colors.white24),
              const SizedBox(height: 12),
              Text(
                _statusFor(calls.phase, calls),
                style: const TextStyle(color: Colors.white38),
              ),
            ],
          ),
        ),
      );
    }
    return RTCVideoView(
      renderer,
      objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
    );
  }

  // ── লোকাল PiP ────────────────────────────────────────────────────────────
  Widget _localPip(CallService calls) {
    final renderer = calls.localRenderer;
    if (renderer == null) return const SizedBox.shrink();
    return Positioned(
      bottom: 90,
      right: 16,
      child: GestureDetector(
        onTap: () => calls.switchCamera(),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            width: 120,
            height: 160,
            child: calls.videoOn
                ? RTCVideoView(renderer, mirror: true)
                : Container(
                    color: Colors.grey.shade900,
                    child: const Center(
                      child: Icon(Icons.videocam_off,
                          color: Colors.white38, size: 32),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  // ── কনট্রোল বাটন ──────────────────────────────────────────────────────
  Widget _controls(CallService calls, CallPhase p) {
    // ইনকামিং: ধরুন / অস্বীকার
    if (p == CallPhase.incomingRinging) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _circleBtn(
            icon: Icons.videocam,
            color: Colors.green.shade700,
            label: 'ধরুন',
            onTap: () => calls.accept(),
          ),
          const SizedBox(width: 24),
          _circleBtn(
            icon: Icons.call_end,
            color: Colors.red.shade700,
            label: 'অস্বীকার',
            onTap: () => calls.decline(),
          ),
        ],
      );
    }

    // চালু: সব বাটন
    if (p == CallPhase.active) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _circleBtn(
            icon: calls.muted ? Icons.mic_off : Icons.mic,
            color: calls.muted ? Colors.grey.shade700 : Colors.white24,
            label: calls.muted ? 'মাইক বন্ধ' : 'মাইক',
            onTap: () => calls.toggleMute(),
          ),
          _circleBtn(
            icon: calls.videoOn ? Icons.videocam : Icons.videocam_off,
            color: calls.videoOn ? Colors.white24 : Colors.grey.shade700,
            label: calls.videoOn ? 'ভিডিও' : 'ভিডিও বন্ধ',
            onTap: () => calls.toggleVideo(),
          ),
          _circleBtn(
            icon: Icons.call_end,
            color: Colors.red.shade700,
            label: 'শেষ করুন',
            size: 64,
            onTap: () => calls.hangup(),
          ),
          _circleBtn(
            icon: Icons.flip_camera_android,
            color: Colors.white24,
            label: 'ক্যামেরা',
            onTap: () => calls.switchCamera(),
          ),
          _circleBtn(
            icon: Icons.volume_up,
            color: calls.speakerOn ? Colors.white24 : Colors.grey.shade700,
            label: 'স্পিকার',
            onTap: () => calls.toggleSpeaker(),
          ),
        ],
      );
    }

    // রিং করছে (outgoing)
    if (p == CallPhase.outgoingRinging) {
      return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        _circleBtn(
          icon: Icons.call_end,
          color: Colors.red.shade700,
          label: 'বাতিল',
          onTap: () => calls.hangup(),
        ),
      ]);
    }

    // শেষ / idle
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FilledButton.icon(
          icon: const Icon(Icons.videocam),
          label: const Text('আবার কল করুন'),
          onPressed: () async {
            calls.startFresh();
            final peer = widget.conversation.peers.firstWhere((p) => !p.isMe,
                orElse: () => const ChatPeer(id: '', name: ''));
            if (peer.id.isEmpty) return;
            final ok = await calls.placeVideo(
                widget.conversation.id, peer.id, peer.name);
            if (!ok && mounted && calls.lastError != null) {
              _say(calls.lastError!);
            }
          },
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('বন্ধ করুন',
              style: TextStyle(color: Colors.white70)),
        ),
      ],
    );
  }

  // ── গোলাকার বাটন হেল্পার ────────────────────────────────────────────────
  Widget _circleBtn({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
    double size = 52,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(size),
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: Icon(icon, color: Colors.white, size: size * 0.48),
          ),
        ),
        const SizedBox(height: 4),
        Text(label,
            style: const TextStyle(color: Colors.white70, fontSize: 10)),
      ],
    );
  }

  String _statusFor(CallPhase p, CallService c) {
    switch (p) {
      case CallPhase.outgoingRinging:
        return 'ডাকা হচ্ছে…';
      case CallPhase.incomingRinging:
        return '📹 ভিডিও কল incoming';
      case CallPhase.active:
        if (c.reconnecting) {
          return 'নেটওয়ার্ক বদলেছে — সংযোগ পুনঃস্থাপন হচ্ছে… '
              '(${c.iceRestartAttempts}/${c.maxIceRestartAttempts})';
        }
        final e = c.machine.elapsed(DateTime.now());
        return '${e.inMinutes.toString().padLeft(2, '0')}:'
            '${(e.inSeconds % 60).toString().padLeft(2, '0')} · ভিডিও সক্রিয়';
      case CallPhase.ended:
        return 'কল শেষ';
      case CallPhase.idle:
        return 'কল করুন';
    }
  }
}
