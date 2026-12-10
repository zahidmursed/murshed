/// AppBar-এর বাম কোণে চলমান ঘড়ি (১২-ঘণ্টা, AM/PM) — প্রতি মিনিটে বদলায়।
/// সময়ের নিচে শুধু বার ও বাংলা তারিখ দেখায়।
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../utils/solar_times.dart';

class AppBarClock extends StatefulWidget {
  const AppBarClock({super.key, this.now});

  /// টেস্টে স্থির সময়; null হলে নিজে চলবে।
  final DateTime? now;

  @override
  State<AppBarClock> createState() => _AppBarClockState();
}

class _AppBarClockState extends State<AppBarClock> {
  late DateTime _now = widget.now ?? DateTime.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.now == null) {
      _timer = Timer.periodic(const Duration(seconds: 5), (_) {
        final n = DateTime.now();
        if (n.minute != _now.minute || n.day != _now.day) {
          if (mounted) setState(() => _now = n);
        }
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bd = bdWallClock(_now.toUtc());
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              formatBanglaTime(bd),
              maxLines: 1,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 1),
            Text(
              banglaWeekday(bd),
              maxLines: 1,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 9,
                fontWeight: FontWeight.w600,
                height: 1.1,
              ),
            ),
            Text(
              formatBanglaDate(bd),
              maxLines: 1,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 8,
                height: 1.1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
