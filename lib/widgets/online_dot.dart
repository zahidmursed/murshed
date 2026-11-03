import 'package:flutter/material.dart';

/// "সে LAN-এ আছে কি না" দেখানোর ছোট চিহ্ন।
///
/// ⚠️ P১-এ এটি **আনুমানিক** (`auth_tokens.last_seen_at`, ৫ মিনিট) — প্রকৃত
/// presence P২-এর WebSocket থেকে আসবে। তাই টুলটিপে স্কোপ-সীমা লেখা বাধ্যতামূলক:
/// ব্যবহারকারী যেন "অফলাইন" দেখে ভুল সিদ্ধান্ত না নেন।
class OnlineDot extends StatelessWidget {
  final bool online;
  final double size;
  final String? tooltip;

  const OnlineDot({super.key, required this.online, this.size = 10, this.tooltip});

  @override
  Widget build(BuildContext context) {
    final dot = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: online ? Colors.green.shade600 : Colors.grey.shade400,
        border: Border.all(color: Colors.white, width: 1.4),
      ),
    );
    return Tooltip(
      message: tooltip ??
          (online
              ? 'সদ্যসক্রিয় (আনুমানিক — অফিস নেটওয়ার্কে চ্যাট/সিঙ্ক করেছে)'
              : 'সদ্য দেখা যায়নি — অফিস নেটওয়ার্কে চ্যাট খোলা নাও থাকতে পারে'),
      child: dot,
    );
  }
}
