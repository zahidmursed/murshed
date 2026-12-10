import 'package:flutter/material.dart';

import '../services/announcement_service.dart';

/// **নোটিশ ও অ্যালার্ট** — অ্যাডমিন-প্যানেলে দেওয়া নোটিশগুলোর পূর্ণ তালিকা
/// (`announcements.php` → `announcements_pull.php`)। হোম-টাইলের আনরেড-ব্যাজ
/// আর নতুন-নোটিশের হেড-আপ — দুটোই [AnnouncementService] সামলায়।
///
/// স্ক্রিন খোলা = সব নোটিশ দেখা হয়েছে (ব্যাজ শূন্য)। উপরে টানা = সার্ভার থেকে
/// নতুন তালিকা; এই স্ক্রিন থেকেই হেড-আপ বন্ধ (`alert: false`) — কারণ
/// ব্যবহারকারী তখন তো চোখেই দেখছেন।
class NoticeScreen extends StatefulWidget {
  const NoticeScreen({super.key});

  @override
  State<NoticeScreen> createState() => _NoticeScreenState();
}

class _NoticeScreenState extends State<NoticeScreen> {
  final AnnouncementService _svc = AnnouncementService.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      _svc.markAllSeen();
      await _svc.refresh(alert: false);
      // টান শেষে নতুন কিছু এলেও স্ক্রিন খোলা মানেই দেখা — আবার সিল
      if (mounted) await _svc.markAllSeen();
    });
  }

  Future<void> _reload() => _svc.refresh(alert: false);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('নোটিশ ও অ্যালার্ট'),
        backgroundColor: Colors.teal,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'রিফ্রেশ',
            icon: const Icon(Icons.refresh),
            onPressed: _reload,
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: _svc,
        builder: (context, _) {
          if (_svc.items.isEmpty) {
            return RefreshIndicator(
              onRefresh: _reload,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  const SizedBox(height: 90),
                  Icon(Icons.notifications_none_rounded,
                      size: 56, color: Colors.grey.shade400),
                  const SizedBox(height: 12),
                  Center(
                    child: Text(
                      _svc.loading
                          ? 'নোটিশ আনা হচ্ছে…'
                          : (_svc.error ?? 'এখন কোনো নোটিশ নেই'),
                      style: TextStyle(color: Colors.grey.shade700),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: Text(
                      'নতুন নোটিশ এলে এখানেই দেখা যাবে',
                      style:
                          TextStyle(fontSize: 12, color: Colors.grey.shade500),
                    ),
                  ),
                ],
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 24),
              itemCount: _svc.items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final a = _svc.items[i];
                return _NoticeCard(
                  notice: a,
                  onTap: () => _showDetail(a),
                );
              },
            ),
          );
        },
      ),
    );
  }

  void _showDetail(Map<String, dynamic> a) {
    final urgent = a['priority'] == 'urgent';
    final title = (a['title'] ?? 'নোটিশ').toString();
    final body = (a['body'] ?? '').toString();
    final author = (a['author'] ?? 'অ্যাডমিন').toString();
    final when = AnnouncementService.formatTime(a);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              urgent ? Icons.campaign_rounded : Icons.notifications_active,
              color: urgent ? const Color(0xFFDC2626) : const Color(0xFF0F766E),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(title, style: const TextStyle(fontSize: 17)),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(body, style: const TextStyle(fontSize: 14.5, height: 1.55)),
              const SizedBox(height: 14),
              Text(
                '$author${when.isEmpty ? '' : ' · $when'}',
                style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey.shade600,
                    fontStyle: FontStyle.italic),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('বন্ধ করুন'),
          ),
        ],
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  final Map<String, dynamic> notice;
  final VoidCallback onTap;

  const _NoticeCard({required this.notice, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final urgent = notice['priority'] == 'urgent';
    final title = (notice['title'] ?? '').toString();
    final body = (notice['body'] ?? '').toString();
    final author = (notice['author'] ?? 'অ্যাডমিন').toString();
    final when = AnnouncementService.formatTime(notice);
    final accent =
        urgent ? const Color(0xFFDC2626) : const Color(0xFF0F766E);

    return Material(
      color: urgent ? const Color(0xFFFFF1F1) : Colors.white,
      borderRadius: BorderRadius.circular(12),
      elevation: 0.6,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border(
              left: BorderSide(color: accent, width: 4),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (urgent) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEE2E2),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text('জরুরি',
                          style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFFB91C1C))),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Icon(Icons.campaign_outlined, size: 17, color: accent),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.bold,
                        color: urgent
                            ? const Color(0xFF991B1B)
                            : const Color(0xFF134E4A),
                      ),
                    ),
                  ),
                ],
              ),
              if (body.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  body,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: Colors.grey.shade800),
                ),
              ],
              const SizedBox(height: 6),
              Text(
                '$author${when.isEmpty ? '' : ' · $when'}',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
