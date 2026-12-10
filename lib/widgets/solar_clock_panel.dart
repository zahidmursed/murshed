/// সময় + বাংলা/আরবী তারিখ + বাংলা বার + সামনের সূর্যোদয়/সূর্যাস্ত —
/// ওপেন পেজের (ছাত্র-তালিকা) উপরের সরু কার্ড।
///
/// একসঙ্গে দুই সৌর-ঘটনা দেখানো হয় না: এখনকার পরে যেটি আগে, শুধু সেটিই
/// (সময় + কত সময় বাকি) দেখায়।
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../utils/solar_times.dart';

class SolarClockPanel extends StatefulWidget {
  const SolarClockPanel({super.key, this.now});

  /// টেস্টে স্থির সময় দিতে; null হলে ঘড়ি নিজে চলবে।
  final DateTime? now;

  @override
  State<SolarClockPanel> createState() => _SolarClockPanelState();
}

class _SolarClockPanelState extends State<SolarClockPanel> {
  late DateTime _now = widget.now ?? DateTime.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.now == null) {
      // মিনিট বদলালেই কেবল আঁকা হয় — প্রতি সেকেন্ডে অযথা rebuild নয়।
      _timer = Timer.periodic(const Duration(seconds: 5), (_) {
        final n = DateTime.now();
        if (n.minute != _now.minute ||
            n.hour != _now.hour ||
            n.day != _now.day) {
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

  String _remaining(Duration d) {
    if (d.isNegative) return 'এখনই';
    final h = d.inHours;
    final m = d.inMinutes % 60;
    if (h == 0) return m <= 0 ? 'এখনই' : 'আর ${bnNum(m)} মিনিট';
    return 'আর ${bnNum(h)} ঘ ${bnNum(m)} মি';
  }

  @override
  Widget build(BuildContext context) {
    final nowUtc = _now.toUtc();
    final bd = bdWallClock(nowUtc);
    final ev = nextSolarEvent(nowUtc);
    final hijri = hijriFromGregorian(bd.year, bd.month, bd.day);

    final eventChip = ev == null
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                ev.event == SolarEvent.sunrise
                    ? Icons.wb_twilight
                    : Icons.nights_stay_outlined,
                size: 15,
                color: Colors.orange.shade800,
              ),
              const SizedBox(width: 4),
              Text(
                '${ev.event.labelBn} ${formatBanglaTime(bdWallClock(ev.utc))}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Colors.orange.shade900,
                ),
              ),
            ],
          );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.teal.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                formatBanglaTime(bd),
                style: TextStyle(
                  fontSize: 22,
                  height: 1.1,
                  fontWeight: FontWeight.w800,
                  color: Colors.teal.shade800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                banglaWeekday(bd),
                style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  formatHijriArabic(hijri),
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.rtl,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.teal.shade900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                formatBanglaDate(bd),
                style: TextStyle(fontSize: 13, color: Colors.grey.shade800),
              ),
              Text(
                formatHijri(hijri),
                style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700),
              ),
              if (eventChip != null) eventChip,
              if (ev != null)
                Text(
                  _remaining(ev.utc.difference(nowUtc)),
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
