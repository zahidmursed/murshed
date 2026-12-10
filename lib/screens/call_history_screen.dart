import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/chat_provider.dart';
import '../services/sync_api.dart';
import '../services/sync_service.dart';
import 'call_screen.dart';
import 'video_call_screen.dart';

/// ব্যবহারকারীর সাম্প্রতিক অডিও ও ভিডিও কলের ইতিহাস তালিকা।
/// এখান থেকে সরাসরি কল ব্যাক করা, নির্দিষ্ট কল ডিলিট এবং সব কল ক্লিয়ার করা যায়।
class CallHistoryScreen extends StatefulWidget {
  const CallHistoryScreen({super.key});

  @override
  State<CallHistoryScreen> createState() => _CallHistoryScreenState();
}

class _CallHistoryScreenState extends State<CallHistoryScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _calls = [];

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final sync = context.read<SyncService>();
    final api = SyncApi(
      baseUrl: sync.settings.serverUrl,
      token: sync.settings.token,
    );

    try {
      final res = await api.chatGet('call_history.php');
      if (!mounted) return;
      if (res['ok'] == true && res['calls'] is List) {
        setState(() {
          _calls = List<Map<String, dynamic>>.from(res['calls'] as List);
          _loading = false;
        });
      } else {
        setState(() {
          _error = res['message']?.toString() ?? 'কল হিস্টোরি লোড করা যায়নি';
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'সার্ভার সংযোগ সমস্যা: $e';
        _loading = false;
      });
    }
  }

  Future<void> _deleteCall(String callId, int index) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('কল রেকর্ড মুছবেন?'),
        content: const Text('এই কল রেকর্ডটি আপনার হিস্টোরি থেকে মুছে ফেলা হবে।'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('বাতিল'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('মুছুন'),
          ),
        ],
      ),
    );

    if (ok != true || !mounted) return;

    final sync = context.read<SyncService>();
    final api = SyncApi(
      baseUrl: sync.settings.serverUrl,
      token: sync.settings.token,
    );

    try {
      final res = await api.chatPost('call_history.php', {
        'act': 'delete',
        'call_id': callId,
      });
      if (res['ok'] == true && mounted) {
        setState(() {
          _calls.removeAt(index);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('কল রেকর্ড মুছে ফেলা হয়েছে')),
        );
      } else if (mounted) {
        // আগে ব্যর্থতায় কিছুই দেখাত না — ব্যবহারকারী ভাবতেন «চাপ কাজ করছে না»।
        final why = res['message']?.toString() ??
            res['error']?.toString() ??
            'সার্ভার মুছতে রাজি হয়নি';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('মুছতে ব্যর্থ: $why')),
        );
        await _loadHistory();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('মুছতে ব্যর্থ: $e')),
      );
    }
  }

  Future<void> _clearAllCalls() async {
    if (_calls.isEmpty) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('সব কল হিস্টোরি মুছবেন?'),
        content: const Text('আপনার সকল আগের অডিও ও ভিডিও কলের রেকর্ড মুছে ফেলা হবে।'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('বাতিল'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('সব মুছুন'),
          ),
        ],
      ),
    );

    if (ok != true || !mounted) return;

    final sync = context.read<SyncService>();
    final api = SyncApi(
      baseUrl: sync.settings.serverUrl,
      token: sync.settings.token,
    );

    try {
      final res = await api.chatPost('call_history.php', {
        'act': 'clear_all',
      });
      if (res['ok'] == true && mounted) {
        setState(() {
          _calls.clear();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('সব কলের হিস্টোরি সফলভাবে সাফ করা হয়েছে')),
        );
        // সার্ভার সত্যিই সব লুকিয়েছে কি না দেখে নিই — এতে কোনো ডিভাইসে
        // পুরোনো সারি ফিরে এলে সঙ্গে সঙ্গে ধরা পড়ে।
        await _loadHistory();
      } else if (mounted) {
        final why = res['message']?.toString() ??
            res['error']?.toString() ??
            'সার্ভার সাফ করতে রাজি হয়নি';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('সাফ করতে ব্যর্থ: $why')),
        );
        await _loadHistory();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('সাফ করতে ব্যর্থ: $e')),
      );
    }
  }

  Future<void> _redial(String peerId, bool isVideo) async {
    final chat = context.read<ChatProvider>();
    final conv = await chat.openDirect(peerId);
    if (conv != null && mounted) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => isVideo
              ? VideoCallScreen(conversation: conv, outgoing: true)
              : CallScreen(conversation: conv, outgoing: true),
        ),
      );
    }
  }

  String _formatDuration(int sec) {
    if (sec <= 0) return '';
    final m = sec ~/ 60;
    final s = sec % 60;
    return ' (${m > 0 ? '$m মি. ' : ''}$s সে.)';
  }

  String _formatDate(String? dtStr) {
    if (dtStr == null) return '';
    final dt = DateTime.tryParse(dtStr);
    if (dt == null) return dtStr;
    final local = dt.toLocal();
    final now = DateTime.now();
    final hour = local.hour > 12 ? local.hour - 12 : (local.hour == 0 ? 12 : local.hour);
    final ampm = local.hour >= 12 ? 'PM' : 'AM';
    final minute = local.minute.toString().padLeft(2, '0');
    final timeStr = '$hour:$minute $ampm';

    if (local.year == now.year && local.month == now.month && local.day == now.day) {
      return 'আজ $timeStr';
    }
    return '${local.day}/${local.month} $timeStr';
  }

  Widget _buildStateBadge(String state, bool isCaller) {
    Color bg;
    Color fg;
    String label;

    switch (state) {
      case 'active':
      case 'ended':
        bg = Colors.green.shade50;
        fg = Colors.green.shade800;
        label = 'সম্পন্ন';
        break;
      case 'missed':
        bg = Colors.red.shade50;
        fg = Colors.red.shade800;
        label = isCaller ? 'উত্তর নেই' : 'মিসড কল';
        break;
      case 'declined':
        bg = Colors.orange.shade50;
        fg = Colors.orange.shade800;
        label = 'প্রত্যাখ্যাত';
        break;
      case 'canceled':
        bg = Colors.grey.shade100;
        fg = Colors.grey.shade700;
        label = 'বাতিল';
        break;
      default:
        bg = Colors.grey.shade100;
        fg = Colors.grey.shade700;
        label = state;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(label, style: TextStyle(color: fg, fontSize: 11)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('কল হিস্টোরি'),
        actions: [
          if (_calls.isNotEmpty)
            IconButton(
              tooltip: 'সব মুছুন',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: _clearAllCalls,
            ),
          IconButton(
            tooltip: 'রিফ্রেশ',
            icon: const Icon(Icons.refresh),
            onPressed: _loadHistory,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.error_outline, size: 48, color: Colors.red.shade400),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _loadHistory,
                          icon: const Icon(Icons.refresh),
                          label: const Text('আবার চেষ্টা করুন'),
                        ),
                      ],
                    ),
                  ),
                )
              : _calls.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.call_end_outlined, size: 54, color: Colors.grey.shade400),
                          const SizedBox(height: 12),
                          Text(
                            'কোনো কলের ইতিহাস নেই',
                            style: TextStyle(color: Colors.grey.shade600, fontSize: 15),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      itemCount: _calls.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (ctx, i) {
                        final c = _calls[i];
                        final callId = (c['id'] ?? '').toString();
                        final mode = (c['mode'] ?? 'audio').toString();
                        final state = (c['state'] ?? '').toString();
                        final isCaller = c['is_caller'] == true;
                        final isGroup = c['is_group'] == true;
                        final peerName = (c['peer_name'] ?? 'সহকর্মী').toString();
                        final peerId = c['peer_id']?.toString();
                        final durationSec = (c['duration_s'] as num?)?.toInt() ?? 0;
                        final startedAt = c['started_at']?.toString();
                        final isMissed = state == 'missed';

                        IconData dirIcon;
                        Color dirColor;
                        if (isMissed) {
                          dirIcon = isCaller ? Icons.call_made : Icons.call_missed;
                          dirColor = Colors.red.shade700;
                        } else if (isCaller) {
                          dirIcon = Icons.call_made;
                          dirColor = Colors.green.shade700;
                        } else {
                          dirIcon = Icons.call_received;
                          dirColor = Colors.blue.shade700;
                        }

                        return ListTile(
                          leading: CircleAvatar(
                            backgroundColor: isMissed
                                ? Colors.red.shade50
                                : (mode == 'video'
                                    ? Colors.purple.shade50
                                    : Colors.green.shade50),
                            child: Icon(
                              mode == 'video' ? Icons.videocam : Icons.call,
                              color: isMissed
                                  ? Colors.red.shade700
                                  : (mode == 'video'
                                      ? Colors.purple.shade700
                                      : Colors.green.shade700),
                              size: 22,
                            ),
                          ),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  peerName,
                                  style: TextStyle(
                                    fontWeight: isMissed ? FontWeight.bold : FontWeight.w500,
                                    color: isMissed ? Colors.red.shade900 : null,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              _buildStateBadge(state, isCaller),
                            ],
                          ),
                          subtitle: Row(
                            children: [
                              Icon(dirIcon, size: 14, color: dirColor),
                              const SizedBox(width: 4),
                              Text(
                                '${_formatDate(startedAt)}${_formatDuration(durationSec)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey.shade600,
                                ),
                              ),
                            ],
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!isGroup && peerId != null && peerId.isNotEmpty) ...[
                                IconButton(
                                  tooltip: 'অডিও কল',
                                  icon: const Icon(Icons.call, size: 20, color: Colors.green),
                                  onPressed: () => _redial(peerId, false),
                                ),
                                IconButton(
                                  tooltip: 'ভিডিও কল',
                                  icon: const Icon(Icons.videocam, size: 20, color: Colors.teal),
                                  onPressed: () => _redial(peerId, true),
                                ),
                              ],
                              IconButton(
                                tooltip: 'মুছুন',
                                icon: Icon(Icons.delete_outline, size: 20, color: Colors.grey.shade500),
                                onPressed: () => _deleteCall(callId, i),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
    );
  }
}
