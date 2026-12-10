import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/sync_api.dart';
import '../services/sync_service.dart';

class AnnouncementBanner extends StatefulWidget {
  const AnnouncementBanner({super.key});

  @override
  State<AnnouncementBanner> createState() => _AnnouncementBannerState();
}

class _AnnouncementBannerState extends State<AnnouncementBanner> {
  List<Map<String, dynamic>> _announcements = [];
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final sync = context.read<SyncService>();
      final baseUrl = sync.settings.serverUrl;
      final token = sync.settings.token;
      if (baseUrl.isEmpty || token.isEmpty) return;

      final api = SyncApi(baseUrl: baseUrl, token: token);
      final res = await api.chatGet('announcements_pull.php', null, 5000);

      if (res['ok'] == true && res['announcements'] is List) {
        if (!mounted) return;
        setState(() {
          _announcements = List<Map<String, dynamic>>.from(res['announcements'] as List);
        });
      }
    } catch (_) {
      // অফলাইন বা নেটওয়ার্ক না থাকলে শান্তভাবে উপেক্ষা
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed || _announcements.isEmpty) return const SizedBox.shrink();

    final top = _announcements.first;
    final isUrgent = top['priority'] == 'urgent';
    final title = (top['title'] ?? '').toString();
    final body = (top['body'] ?? '').toString();

    return Container(
      margin: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      decoration: BoxDecoration(
        color: isUrgent ? const Color(0xFFFEF2F2) : const Color(0xFFF0FDF4),
        border: Border.all(
          color: isUrgent ? const Color(0xFFFCA5A5) : const Color(0xFF86EFAC),
          width: 1.2,
        ),
        borderRadius: BorderRadius.circular(10),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0F000000),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _showDetailDialog(context, title, body, isUrgent, (top['author'] ?? 'অ্যাডমিন').toString()),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(
                  isUrgent ? Icons.campaign_rounded : Icons.notifications_active_outlined,
                  color: isUrgent ? const Color(0xFFDC2626) : const Color(0xFF16A34A),
                  size: 24,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.bold,
                          color: isUrgent ? const Color(0xFF991B1B) : const Color(0xFF166534),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (body.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          body,
                          style: TextStyle(
                            fontSize: 12,
                            color: isUrgent ? const Color(0xFFB91C1C) : const Color(0xFF15803D),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  color: Colors.grey.shade600,
                  tooltip: 'লুকান',
                  onPressed: () => setState(() => _dismissed = true),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showDetailDialog(BuildContext context, String title, String body, bool isUrgent, String author) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(
              isUrgent ? Icons.campaign_rounded : Icons.notifications_active_outlined,
              color: isUrgent ? const Color(0xFFDC2626) : const Color(0xFF16A34A),
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: const TextStyle(fontSize: 16))),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(body, style: const TextStyle(fontSize: 14, height: 1.5)),
              const SizedBox(height: 14),
              Text(
                'প্রেরক: $author',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600, fontStyle: FontStyle.italic),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('ঠিক আছে'),
          ),
        ],
      ),
    );
  }
}
