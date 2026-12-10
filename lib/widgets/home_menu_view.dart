import 'package:flutter/material.dart';

import '../utils/solar_times.dart' show bnNum;

/// হোম-মেনুর একটি আইকন টাইল।
class HomeMenuEntry {
  final String label;
  final String subtitle;
  final IconData icon;
  final Color color;

  /// প্রথম/প্রধান টাইল হলে রঙিন ব্যাকগ্রাউন্ডে দেখানো হয়।
  final bool featured;

  /// প্রশাসনিক (admin) টাইল — লগইন-করা **শিক্ষক** অ্যাকাউন্টে লুকানো হয়।
  /// লগইন না থাকলে (অফলাইন/স্ট্যান্ডঅ্যালোন ফোন) সবই দেখানো হয়; এটি
  /// UI-সুবিধা, নিরাপত্তা-সীমা নয় (সার্ভার-API নিজেই admin যাচাই করে)।
  final bool adminOnly;

  /// আইকনের ডান-উপরে দেখানো সংখ্যা-ব্যাজ; `0` = ব্যাজ নেই।
  final int badgeCount;

  /// ব্যাজের রঙ (বাকি-কাজ = কমলা, ব্যর্থ = লাল, আনরেড = লাল)।
  final Color badgeColor;

  /// নতুন কিছু এলে টাইলে **স্পেশাল অ্যালার্ট** — অ্যাম্বার বর্ডার + আইকনের
  /// এক-ঝাপটা স্পন্দন (নোটিশ-টাইলে ব্যবহার হয়)। `badgeCount > 0` হলেই দেখায়।
  final bool specialAlert;

  final VoidCallback onTap;

  const HomeMenuEntry({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
    this.subtitle = '',
    this.featured = false,
    this.adminOnly = false,
    this.badgeCount = 0,
    this.badgeColor = const Color(0xFFD32F2F),
    this.specialAlert = false,
  });

  /// ব্যাজে দেখানোর লেখা — ৯৯-এর বেশি হলে «৯৯+» (টাইল ছোট থাকে)।
  String get badgeLabel => badgeCount > 99 ? '${bnNum(99)}+' : bnNum(badgeCount);
}

/// হোম-টাইলের লাইভ সংখ্যা — প্রোভাইডার থেকে হিসাব করে `buildHomeMenuSections`-এ।
class HomeMenuBadges {
  /// ছবি তোলা বাকি থাকা শিক্ষার্থী।
  final int pendingPhotos;

  /// সার্ভারে আপলোড বাকি ডক (pending)।
  final int pendingUploads;

  /// আপলোড ব্যর্থ/rejected ডক — আলাদা রঙে দেখানো হয়।
  final int failedUploads;

  /// সব কথোপকথনের আনরেড বার্তা।
  final int unreadMessages;

  /// এখনও না-দেখা নোটিশের সংখ্যা (AnnouncementService থেকে)।
  final int unreadNotices;

  /// সার্ভারে পাঠানো-বাকি হাজিরা-মার্ক (অফলাইন-কিউ)।
  final int pendingAttendance;

  /// সার্ভারে পাঠানো-বাকি হিসাব-এন্ট্রি (অফলাইন-কিউ)।
  final int pendingAccounts;

  const HomeMenuBadges({
    this.pendingPhotos = 0,
    this.pendingUploads = 0,
    this.failedUploads = 0,
    this.unreadMessages = 0,
    this.unreadNotices = 0,
    this.pendingAttendance = 0,
    this.pendingAccounts = 0,
  });

  /// সিঙ্ক-টাইলে দেখানো মোট আউটস্ট্যান্ডিং = বাকি + ব্যর্থ।
  int get uploadOutstanding => pendingUploads + failedUploads;

  bool get hasFailedUploads => failedUploads > 0;

  static const HomeMenuBadges none = HomeMenuBadges();
}

/// এক শিরোনামের অধীনে টাইলের গ্রুপ (যেমন «দৈনন্দিন কাজ»)।
class HomeMenuSection {
  final String title;
  final List<HomeMenuEntry> entries;

  const HomeMenuSection({required this.title, required this.entries});
}

/// ওপেনিং পেজের আইকন-মেনু গ্রিড।
///
/// ফোনে ২ কলাম, ট্যাবলেট/বড় পর্দায় ৩–৪ কলাম। দৃশ্য-স্তর আলাদা রাখা
/// হয়েছে যাতে প্রোভাইডার ছাড়াই উইজেট-টেস্টে টাইল/ট্যাপ যাচাই করা যায়।
class HomeMenuView extends StatelessWidget {
  final List<HomeMenuSection> sections;

  const HomeMenuView({super.key, required this.sections});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 720
            ? 4
            : (constraints.maxWidth >= 520 ? 3 : 2);
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
          children: [
            for (var i = 0; i < sections.length; i++) ...[
              if (i > 0) const SizedBox(height: 18),
              _SectionHeader(title: sections[i].title),
              const SizedBox(height: 10),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: sections[i].entries.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  mainAxisExtent: 120,
                ),
                itemBuilder: (_, idx) =>
                    _MenuTile(entry: sections[i].entries[idx]),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;

  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Container(
          width: 3,
          height: 15,
          decoration: BoxDecoration(
            color: scheme.primary,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 7),
        Text(
          title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            color: scheme.primary,
          ),
        ),
      ],
    );
  }
}

class _MenuTile extends StatefulWidget {
  final HomeMenuEntry entry;

  const _MenuTile({required this.entry});

  @override
  State<_MenuTile> createState() => _MenuTileState();
}

class _MenuTileState extends State<_MenuTile>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  late final Animation<double> _scale;

  /// কোন ব্যাজ-সংখ্যার জন্য স্পন্দন দেখানো হয়েছে (একই সংখ্যায় বারবার নয়)।
  int _lastCount = -1;

  HomeMenuEntry get entry => widget.entry;

  /// স্পেশাল অ্যালার্ট কেবল নতুন কিছু থাকলেই (badgeCount > 0)।
  bool get _alerting => entry.specialAlert && entry.badgeCount > 0;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    // এক-ঝাপটা বড় হয়ে ফেরা — অনন্ত অ্যানিমেশন নয় (ব্যাটারি/টেস্ট-বান্ধব)।
    _scale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 1.12)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 42,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.12, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInCubic)),
        weight: 58,
      ),
    ]).animate(_pulse);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _maybePulse();
  }

  @override
  void didUpdateWidget(covariant _MenuTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_alerting && entry.badgeCount != _lastCount) _maybePulse();
  }

  void _maybePulse() {
    if (!_alerting || entry.badgeCount == _lastCount) return;
    _lastCount = entry.badgeCount;
    // অ্যাক্সেসিবিলিটি: সিস্টেমে অ্যানিমেশন বন্ধ থাকলে স্পন্দন নয়, শুধু বর্ডার।
    final noMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (!noMotion) _pulse.forward(from: 0);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = entry.featured ? Colors.white : scheme.onSurface;
    final alerting = _alerting;
    final radius = BorderRadius.circular(16);

    return Material(
      color: entry.featured ? Colors.teal.shade600 : Theme.of(context).cardColor,
      elevation: entry.featured ? 2 : (alerting ? 2 : 1),
      shadowColor:
          alerting ? Colors.amber.shade700.withValues(alpha: 0.40) : Colors.black26,
      shape: alerting
          ? RoundedRectangleBorder(
              borderRadius: radius,
              side: BorderSide(color: Colors.amber.shade700, width: 1.6),
            )
          : null,
      borderRadius: alerting ? null : radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: entry.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          // বড় ফন্ট-স্কেলে টাইল-উচ্চতা ছোট হয়ে গেলে পুরো বিষয়বস্তু
          // অনুপাতে ছোট হয় — লেখা কাটা পড়ে না, overflow-ও হয় না।
          child: LayoutBuilder(
            builder: (context, constraints) => FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox(
                width: constraints.maxWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ScaleTransition(
                      scale: _scale,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: entry.featured
                                  ? Colors.white.withValues(alpha: 0.22)
                                  : entry.color.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              entry.icon,
                              size: 24,
                              color: entry.featured ? Colors.white : entry.color,
                            ),
                          ),
                          if (entry.badgeCount > 0)
                            Positioned(
                              top: -6,
                              right: -10,
                              child: Container(
                                constraints: const BoxConstraints(minWidth: 18),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 5, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: entry.badgeColor,
                                  borderRadius: BorderRadius.circular(999),
                                  border:
                                      Border.all(color: Colors.white, width: 1),
                                ),
                                child: Text(
                                  entry.badgeLabel,
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 9,
                                    fontWeight: FontWeight.w800,
                                    height: 1.2,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      entry.label,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        height: 1.15,
                        color: fg,
                      ),
                    ),
                    if (entry.subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        entry.subtitle,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 9.5,
                          color: entry.featured
                              ? Colors.white70
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
