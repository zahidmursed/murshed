import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/chat_models.dart';
import '../providers/chat_provider.dart';
import '../screens/chat_thread_screen.dart';
import '../utils/app_nav.dart';

/// নতুন বার্তার **ইন-অ্যাপ লাইভ ব্যানার** — `MaterialApp.builder`-এ বসে, তাই
/// ব্যবহারকারী যে-পাতায়ই থাকেন (তালিকা, থ্রেড, সেটিংস, রিপোর্ট) দেখা যায়।
///
/// নেটিভ হেড-আপ নোটিফিকেশন (`AlertHelper`) শব্দ/ভাইব্রেশন দেয়, আর এই ব্যানার
/// নিশ্চিত করে যে সেটিংসে নোটিফিকেশন বন্ধ থাকলেও অ্যালার্ট চোখে পড়ে —
/// ব্যবহারকারীর চাওয়া: "ম্যাসেস এ্যালার্ট সিস্টেম: লাইভ এলার্ট হবে"।
class MessageAlertBanner extends StatefulWidget {
  final Widget child;

  const MessageAlertBanner({super.key, required this.child});

  @override
  State<MessageAlertBanner> createState() => _MessageAlertBannerState();
}

class _MessageAlertBannerState extends State<MessageAlertBanner> {
  Timer? _hide;
  int _seenVersion = 0;

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<ChatProvider>();
    final alert = chat.alert;
    if (alert == null) {
      _seenVersion = 0;
    } else if (chat.alertVersion != _seenVersion) {
      _seenVersion = chat.alertVersion;
      _hide?.cancel();
      _hide = Timer(const Duration(seconds: 6), () {
        if (!mounted) return;
        _seenVersion = 0;
        chat.dismissAlert();
      });
    }
    return Stack(
      children: [
        widget.child,
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            ignoring: alert == null,
            child: AnimatedSlide(
              offset: alert == null ? const Offset(0, -1.4) : Offset.zero,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              child: AnimatedOpacity(
                opacity: alert == null ? 0 : 1,
                duration: const Duration(milliseconds: 180),
                child: _banner(context, chat, alert),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _banner(BuildContext context, ChatProvider chat, ChatAlert? a) {
    return Material(
      color: Colors.transparent,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
          child: Material(
            color: const Color(0xFF0F3D38),
            borderRadius: BorderRadius.circular(14),
            elevation: 10,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: a == null ? null : () => _open(chat, a),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                child: Row(
                  children: [
                    const Icon(Icons.mark_chat_unread,
                        color: Colors.tealAccent, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            a?.title ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5),
                          ),
                          Text(
                            a?.preview ?? '',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.86),
                                fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      iconSize: 18,
                      color: Colors.white70,
                      tooltip: 'বাড়িয়ে দিন',
                      icon: const Icon(Icons.close),
                      onPressed: chat.dismissAlert,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _open(ChatProvider chat, ChatAlert a) async {
    chat.dismissAlert();
    final conv = await chat.ensureConversation(a.convId);
    if (conv == null) return;
    await pushRoot<void>(
      (_) => ChatThreadScreen(
        conversation: conv,
        onOpen: () => chat.openConversation(conv.id),
      ),
    );
  }
}
