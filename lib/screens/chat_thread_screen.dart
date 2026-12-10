import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';   // কপি-বোর্ড (Clipboard)
import 'package:provider/provider.dart';

import '../models/call_models.dart' show CallPhase;
import '../models/chat_models.dart';
import '../providers/chat_provider.dart';
import '../services/call_service.dart';
import 'call_screen.dart';
import 'group_call_screen.dart';
import 'video_call_screen.dart';
import '../widgets/contact_picker_sheet.dart';
import '../widgets/online_dot.dart';
import '../widgets/recalled_notice.dart';

/// একটি কথোপকথনের ভেতর (P১) — ১-to-১ ও গ্রুপ একই স্ক্রিনে।
///
/// বার্তার ক্রম **সার্ভারের `seq`** অনুযায়ী; ফোনের ঘড়ি কেবল অপেক্ষমাণ
/// (pending) সারির সময়-ছাপাতে ব্যবহার হয়।
class ChatThreadScreen extends StatefulWidget {
  final ChatConversation conversation;
  final Future<void> Function()? onOpen;

  const ChatThreadScreen({super.key, required this.conversation, this.onOpen});

  @override
  State<ChatThreadScreen> createState() => _ChatThreadScreenState();
}

class _ChatThreadScreenState extends State<ChatThreadScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  List<ChatMessage> _messages = const [];

  /// `serverSeq → বার্তা` — উত্তরের উদ্ধৃতি-লাইন এই লোড-থাকা তালিকা থেকেই
  /// লেখাটা নেয় (#৭২); খোঁজা না-গেল স্পষ্ট fallback দেখায়, অনুমান নয়।
  Map<int, ChatMessage> _bySeq = const {};

  ChatProvider? _chat;
  int _seenVersion = -1;

  /// স্ক্রল-অবস্থা: নিচে থাকলে নতুন বার্তা স্বয়ংক্রিয়ভাবে দেখানো হয়, আর
  /// ব্যবহারকারী ওপরে উঠে পড়ছেন [ _newWhileUp ] গুনে 'নতুন বার্তা' পিল দেখায় —
  /// মাঝপথে টেনে নেওয়া পড়া ভাঙে, তাই জোর করা হয় না।
  bool _atBottom = true;
  int _newWhileUp = 0;

  @override
  void initState() {
    super.initState();
    // প্রোভাইডারের নতুন বার্তা (poll tick বা ws-নোটিশ) এই স্ক্রিনেও আসতে হবে —
    // ব্যবহারকারীর ফিডব্যাক: স্ক্রিন খোলা থাকলে বার্তা দেখাত না, বাইরে থেকে
    // আবার ঢুকলে দেখাত (স্ক্রিন নিজের কপি ধরে রেখেছিল)।
    _chat = context.read<ChatProvider>();
    _chat!.addListener(_onChatChanged);
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    _atBottom = p.pixels >= p.maxScrollExtent - 120;
    if (_atBottom && _newWhileUp != 0 && mounted) setState(() => _newWhileUp = 0);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _chat?.removeListener(_onChatChanged);
    _chat?.markOpen(null);
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onChatChanged() {
    final v = _chat?.messageVersion ?? -1;
    if (v == _seenVersion) return;
    _seenVersion = v;
    _reload();
  }

  Future<void> _open() async {
    _chat?.markOpen(widget.conversation.id);
    await widget.onOpen?.call();
    await _reload();
    _scrollToEnd();
  }

  Future<void> _reload() async {
    final before = _messages.length;
    final msgs = await context.read<ChatProvider>().reloadMessages(widget.conversation.id);
    if (!mounted) return;
    final added = msgs.length - before;
    setState(() {
      _messages = msgs;
      _bySeq = {
        for (final m in msgs)
          if (m.serverSeq > 0) m.serverSeq: m
      };
      if (added > 0) {
        if (_atBottom) {
          _newWhileUp = 0;     // নিচে ছিলেন — নতুন বার্তা সঙ্গে সঙ্গে দেখানো হয়
        } else {
          _newWhileUp += added; // ওপরে পড়ছেন — পিলে গুনে রাখি
        }
      }
    });
    if (added > 0 && _atBottom) _scrollToEnd(animate: true);
  }

  void _scrollToEnd({bool animate = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      if (animate) {
        _scroll.animateTo(target,
            duration: const Duration(milliseconds: 260), curve: Curves.easeOut);
        if (_newWhileUp != 0) setState(() => _newWhileUp = 0);
      } else {
        _scroll.jumpTo(target);
      }
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    final provider = context.read<ChatProvider>();
    await provider.send(widget.conversation.id, text);
    await _reload();
    _scrollToEnd();
  }

  /// **কল চলাকালীন আরেকটি কল নয়** — নতুন কল-স্ক্রিন খোলার আগেই থামি।
  ///
  /// আগে `CallService` ভেতরে নীরবে `false` ফেরাত, কিন্তু স্ক্রিন তবু খুলে
  /// যেত — ব্যবহারকারী চলতি কলের অবস্থাই নতুন কলের মতো দেখতেন ("কল চলাকালীন
  /// কল করলে রিং বাজে" অনুরূপ বিভ্রান্তির একটি উৎস)। এখন পরিষ্কার বার্তা,
  /// স্ক্রিন খোলা হয় না।
  bool _callBusyGuard() {
    final calls = context.read<CallService>();
    if (!calls.busy) return false;
    final who = calls.peerName.isEmpty ? '' : ' (${calls.peerName})';
    final msg = calls.phase == CallPhase.incomingRinging
        ? 'একটি কল আসছে$who — আগে ধরুন বা বাতিল করুন'
        : 'আপনি ইতিমধ্যে কলে আছেন$who — আগে সেই কলটি শেষ করুন';
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
    return true;
  }

  /// ১-to-১ অডিও কল — রিয়েলটাইম সোর্স না থাকলে স্ক্রিনই কারণ বলে (§২)
  Future<void> _startCall() async {
    if (_callBusyGuard()) return;
    final provider = context.read<ChatProvider>();
    final conv = provider.conversationOf(widget.conversation.id) ?? widget.conversation;
    if (provider.source == null || !(provider.source?.connected ?? false)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('কলের জন্য রিয়েলটাইম সার্ভার লাগে — '
            'node tool/realtime-server/server.js চালু করুন, নইলে ধীরগতিতে চলে'),
      ));
    }
    if (!mounted) return;
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ChangeNotifierProvider<CallService>.value(
                  value: context.read<CallService>(),
                  child: CallScreen(conversation: conv, outgoing: true),
                )));
    await _reload();
  }

  /// ১-to-১ ভিডিও কল — চ্যাট-হেডার থেকেই সোজা।
  ///
  /// আগে একমাত্র পথ ছিল অডিও-কল স্ক্রিনের AppBar-এর ক্যামেরা-আইকন, কিন্তু
  /// কল শুরু হওয়ামাত্র (`outgoingRinging`) সেটি লুকিয়ে যেত — ফলে ব্যবহারকারীর
  /// কাছে ভিডিও-কলের কোনো দৃশ্যমান পথই থাকত না। ভিডিও-কলের ইতিহাস থেকেও
  /// redial করা যায়, তবে প্রথম কলটা এখান থেকেই।
  Future<void> _startVideoCall() async {
    if (_callBusyGuard()) return;
    final provider = context.read<ChatProvider>();
    final conv = provider.conversationOf(widget.conversation.id) ??
        widget.conversation;
    if (provider.source == null || !(provider.source?.connected ?? false)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('কলের জন্য রিয়েলটাইম সার্ভার লাগে — '
            'node tool/realtime-server/server.js চালু করুন, নইলে ধীরগতিতে চলে'),
      ));
    }
    if (!mounted) return;
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ChangeNotifierProvider<CallService>.value(
                  value: context.read<CallService>(),
                  child: VideoCallScreen(conversation: conv, outgoing: true),
                )));
    await _reload();
  }

  /// গ্রুপ কল (P৯, mesh ≤৪): আগে কাউকে বাছুন — ডাকিনীসহ সর্বোচ্চ ৪ জন।
  ///
  /// **কেন আগে-বাছনি:** সার্ভার এক সেশনেই অংশগ্রহণকারীর সারি বানায়
  /// (`call_create.php` → `call_participants`); কল চলতে থাকলে পরে কাউকে
  /// যোগ করার ইভেন্ট এখনো নেই (P১০)।
  Future<void> _startGroupCall() async {
    if (_callBusyGuard()) return;
    final provider = context.read<ChatProvider>();
    final conv = provider.conversationOf(widget.conversation.id) ??
        widget.conversation;
    if (provider.source == null || !(provider.source?.connected ?? false)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('কলের জন্য রিয়েলটাইম সার্ভার লাগে — '
            'node tool/realtime-server/server.js চালু করুন, নইলে ধীরগতিতে চলে'),
      ));
      return;
    }
    final others =
        conv.peers.where((p) => !p.isMe && p.id.isNotEmpty).toList();
    if (others.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('ডাকার মতো আর কেউ এই গ্রুপে নেই')));
      return;
    }
    const maxInvitees = 3; // ডাকিনীসহ ৪ = সার্ভারের CALL_MAX_PEERS
    final picked = <String, String>{};
    if (!mounted) return;
    final result = await showModalBottomSheet<Map<String, String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('কার কার ফোনে বাজবে?',
                    style: Theme.of(ctx).textTheme.titleMedium),
                const SizedBox(height: 4),
                const Text('সর্বোচ্চ ৩ জন (আপনাসহ ৪) — এক কলে এর বেশি হলে '
                    'ফোন গরম হয় ও LAN-এ সংযোগ ভাঙে',
                    style: TextStyle(fontSize: 12)),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final p in others)
                        CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: picked.containsKey(p.id),
                          // সীমা ছুঁলে বাকিদের চেক বক্সই নিষ্ক্রিয় (409 নয়, আগেই থামে)
                          onChanged: picked.containsKey(p.id) ||
                                  picked.length < maxInvitees
                              ? (on) {
                                  setSheet(() {
                                    if (on == true) {
                                      picked[p.id] = p.name;
                                    } else {
                                      picked.remove(p.id);
                                    }
                                  });
                                }
                              : null,
                          title: Text(p.name.isEmpty ? '—' : p.name),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    onPressed: picked.isEmpty
                        ? null
                        : () => Navigator.of(ctx).pop(Map<String, String>.of(picked)),
                    icon: const Icon(Icons.groups),
                    label: Text('ডাকুন${picked.isEmpty ? '' : ' (${picked.length})'}'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (result == null || result.isEmpty || !mounted) return;
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ChangeNotifierProvider<CallService>.value(
                  value: context.read<CallService>(),
                  child: GroupCallScreen(
                      conversation: conv,
                      outgoing: true,
                      invitees: result),
                )));
    await _reload();
  }

  Future<void> _showMembers() async {
    final provider = context.read<ChatProvider>();
    final conv = provider.conversationOf(widget.conversation.id) ??
        widget.conversation;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(conv.displayName,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final p in conv.peers)
                    ListTile(
                      dense: true,
                      leading: OnlineDot(online: provider.peerOnline(p.id, conv)),
                      title: Text(p.isMe ? '${p.name} (আপনি)' : p.name),
                      subtitle: Text(switch (p.memberRole) {
                        'owner' => 'গ্রুপ মালিক',
                        'admin' => 'অ্যাডমিন',
                        _ => p.role == 'admin' ? 'প্রধান' : 'শিক্ষক',
                      }),
                    ),
                ],
              ),
            ),
            if (conv.isGroup)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.person_add, size: 18),
                        label: const Text('সদস্য যোগ'),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _addMember();
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.exit_to_app, size: 18),
                        label: const Text('গ্রুপ ছাড়ুন'),
                        onPressed: () async {
                          Navigator.pop(ctx);
                          await provider.groupAction(conv.id, 'leave', provider.meId);
                          if (mounted) Navigator.pop(context);
                        },
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _addMember() async {
    final provider = context.read<ChatProvider>();
    final conv = provider.conversationOf(widget.conversation.id) ??
        widget.conversation;
    final contacts = await provider.loadContacts();
    if (!mounted) return;
    final have = conv.peers.map((p) => p.id).toSet();
    final candidates = contacts.where((c) => !have.contains(c.id)).toList();
    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('যোগ করার মতো কেউ বাকি নেই')));
      return;
    }
    await ContactPickerSheet.show(
      context,
      title: 'সদস্য যোগ করুন',
      contacts: candidates,
      onPick: (c) async {
        await provider.groupAction(conv.id, 'add', c.id);
        await _reload();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ChatProvider>();
    final conv = provider.conversationOf(widget.conversation.id) ??
        widget.conversation;
    final meId = provider.meId;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(conv.displayName,
                style: const TextStyle(fontSize: 16), maxLines: 1,
                overflow: TextOverflow.ellipsis),
            Text(
              conv.isGroup
                  ? 'গ্রুপ • ${conv.peers.length} জন'
                  : (provider.typingIn(conv.id) != null
                  ? '${provider.authorName(conv.id, provider.typingIn(conv.id)!)} লিখছেন…'
                  : (provider.anyPeerOnline(conv)
                      ? 'অনলাইন'
                      : (provider.degraded ? 'ধীরগতি' : 'সদ্য দেখা যায়নি'))),
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.normal),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: conv.isGroup
                ? 'গ্রুপ কল (আপনাসহ সর্বোচ্চ ৪ জন)'
                : (provider.anyPeerOnline(conv) ? 'অডিও কল' : 'কল — প্রতিপক্ষ সদ্যসক্রিয় নয়'),
            icon: Icon(conv.isGroup ? Icons.groups : Icons.call),
            onPressed: conv.isGroup ? _startGroupCall : _startCall,
          ),
          // ১-to-১ ভিডিও-কল — আগে অডিও-কল স্ক্রিনে ঢুকে খুঁজতে হতো
          if (!conv.isGroup)
            IconButton(
              tooltip: provider.anyPeerOnline(conv)
                  ? 'ভিডিও কল'
                  : 'ভিডিও কল — প্রতিপক্ষ সদ্যসক্রিয় নয়',
              icon: const Icon(Icons.videocam_outlined),
              onPressed: _startVideoCall,
            ),
          IconButton(
            tooltip: 'সদস্য / তথ্য',
            icon: const Icon(Icons.people_outline),
            onPressed: _showMembers,
          ),
          PopupMenuButton<String>(
            tooltip: 'আরও অপশন',
            onSelected: (val) async {
              if (val == 'clear_mine') {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('চ্যাট হিস্টোরি ক্লিয়ার করবেন?'),
                    content: const Text('এই কথোপকথনের সকল বার্তা আপনার ফোন থেকে মুছে ফেলা হবে।'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('বাতিল')),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        style: FilledButton.styleFrom(backgroundColor: Colors.orange),
                        child: const Text('ক্লিয়ার করুন'),
                      ),
                    ],
                  ),
                );
                if (ok == true && mounted) {
                  final cleared = await provider.clearChat(conv.id, mode: 'mine');
                  if (!mounted) return;
                  if (cleared) {
                    await _reload();
                    _toast('চ্যাট ক্লিয়ার হয়েছে');
                  } else {
                    // আগে নীরবে কিছুই হতো না — সার্ভার-ব্যর্থতাও দেখাই
                    _toast(provider.lastError ?? 'ক্লিয়ার করা যায়নি');
                  }
                }
              } else if (val == 'clear_everyone') {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('সবার জন্য চ্যাট মুছবেন?'),
                    content: const Text('এই কথোপকথনের সকল বার্তা সকলের জন্য স্থায়ীভাবে মুছে যাবে।'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('বাতিল')),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        style: FilledButton.styleFrom(backgroundColor: Colors.red),
                        child: const Text('সবার জন্য মুছুন'),
                      ),
                    ],
                  ),
                );
                if (ok == true && mounted) {
                  final cleared = await provider.clearChat(conv.id, mode: 'everyone');
                  if (!mounted) return;
                  if (cleared) {
                    await _reload();
                    _toast('সবার জন্য সকল বার্তা মুছে ফেলা হয়েছে');
                  } else {
                    _toast(provider.lastError ?? 'মুছে ফেলা যায়নি');
                  }
                }
              } else if (val == 'delete_conv') {
                final nav = Navigator.of(context);
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('কথোপকথন মুছে ফেলবেন?'),
                    content: const Text('এই কথোপকথনটি আপনার তালিকা থেকে মুছে যাবে।'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('বাতিল')),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        style: FilledButton.styleFrom(backgroundColor: Colors.red),
                        child: const Text('মুছে ফেলুন'),
                      ),
                    ],
                  ),
                );
                if (ok == true && mounted) {
                  await provider.deleteConversation(conv.id);
                  if (mounted) nav.pop();
                }
              }
            },
            itemBuilder: (ctx) {
              final isOwnerOrAdmin = conv.peers.any(
                  (p) => p.isMe && (p.role == 'admin' || p.memberRole == 'owner' || p.memberRole == 'admin'));
              return [
                const PopupMenuItem(
                  value: 'clear_mine',
                  child: Row(
                    children: [
                      Icon(Icons.cleaning_services_outlined, size: 20, color: Colors.orange),
                      SizedBox(width: 10),
                      Text('চ্যাট ক্লিয়ার করুন'),
                    ],
                  ),
                ),
                if (isOwnerOrAdmin)
                  const PopupMenuItem(
                    value: 'clear_everyone',
                    child: Row(
                      children: [
                        Icon(Icons.delete_sweep, size: 20, color: Colors.red),
                        SizedBox(width: 10),
                        Text('সবার জন্য সব বার্তা মুছুন'),
                      ],
                    ),
                  ),
                const PopupMenuItem(
                  value: 'delete_conv',
                  child: Row(
                    children: [
                      Icon(Icons.delete_outline, size: 20, color: Colors.red),
                      SizedBox(width: 10),
                      Text('কথোপকথন মুছুন'),
                    ],
                  ),
                ),
              ];
            },
          ),
        ],
      ),
      body: Column(
        children: [
          if (provider.lastError != null)
            Material(
              color: Colors.red.shade50,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Text(provider.lastError!,
                    style: TextStyle(fontSize: 12, color: Colors.red.shade800)),
              ),
            ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: RefreshIndicator(
                    onRefresh: _open,
                    child: _messages.isEmpty
                        ? ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: [
                              const SizedBox(height: 110),
                              Center(
                                child: Text('এখনো কোনো বার্তা নেই\nনিচে লিখে পাঠান',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: Colors.grey.shade600)),
                              ),
                            ],
                          )
                        : ListView.builder(
                            controller: _scroll,
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            itemCount: _messages.length,
                            itemBuilder: (_, i) =>
                                _bubble(_messages[i], conv, meId, provider),
                          ),
                  ),
                ),
                if (_newWhileUp > 0)
                  Positioned(right: 14, bottom: 14, child: _newMessagesPill()),
              ],
            ),
          ),
          _composer(provider),
        ],
      ),
    );
  }

  /// ওপরে উঠে পড়া অবস্থায় নতুন বার্তা এলে এই পিল — চাপলেই সবচেয়ে নতুন
  /// বার্তায় নেমে যায় (জোর করে টানা হয় না, পড়া ভাঙে না)।
  Widget _newMessagesPill() {
    return Material(
      color: Theme.of(context).colorScheme.primary,
      shape: const StadiumBorder(),
      elevation: 3,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () => _scrollToEnd(animate: true),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$_newWhileUpটি নতুন',
                  style: const TextStyle(color: Colors.white, fontSize: 12)),
              const SizedBox(width: 6),
              const Icon(Icons.keyboard_arrow_down, color: Colors.white, size: 18),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bubble(ChatMessage m, ChatConversation conv, String meId,
      ChatProvider provider) {
    if (m.kind == 'system') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.grey.shade200,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(m.body,
                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade800)),
          ),
        ),
      );
    }
    final mine = m.isMineBy(meId);
    // বার্তা-কন্ট্রোল (ধাপ ৩): কখন কোন অপশন দেখাবো — সব শর্তই **সার্ভারেও**
    // যাচাই হয় (403/400); UI শুধু অপ্রয়োজনীয় ট্যাপ কমায়।
    final sent = mine && !m.pending && m.serverSeq > 0;
    final canEdit = sent && m.kind == 'text' && !m.deleted &&
        _withinWindow(m, ChatMessage.editWindowSeconds);
    final canRecall = sent && !m.deleted &&
        _withinWindow(m, ChatMessage.recallWindowSeconds);
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onLongPress: () => _messageMenu(m, conv, provider, canEdit, canRecall),
        child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: const BoxConstraints(maxWidth: 420),
        decoration: BoxDecoration(
          color: mine
              ? Theme.of(context).colorScheme.primaryContainer
              : Colors.grey.shade200,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment:
              mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (!mine && conv.isGroup)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(provider.authorName(conv.id, m.authorId),
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.blueGrey.shade700)),
              ),
            // #৭২: উত্তর দিলে উদ্ধৃত লেখাটি বাবলের **ভেতরেই** দেখানো হয় — আগে
            // শুধু কম্পোজারের চিপে থাকত, গন্তব্যে কী-সঙ্গে যুক্ত তা বোঝা যেত না।
            if (m.replyTo != null) _replyQuote(m.replyTo!),
            // রি-কল (সবার-থেকে ফিরিয়ে নিন): সার্ভারে সারি থাকে (soft), পুলে
            // `deleted=true` আসে, লোকাল কপিতেও `deleted=1` বসে — কিন্তু **লেখা
            // দেখানো হবে না** (টাস্ক #৭৫: আগে বাবল `m.body` অটুট রাখত, ফলে
            // ফিরিয়ে নেওয়া বার্তার লেখা ফোনে পড়া যেত)। ফাইল-টাইল ও ক্যাপশনও
            // একইভাবে ঢাকা — সংযুক্তির নাম/সাইজও একধরনের লেখাই।
            if (m.displayKind == 'recalled')
              const RecalledNotice()
            else if (m.displayKind == 'attachment')
              _attachmentTile(m, provider, mine)
            else
              SelectableText(m.body, style: const TextStyle(fontSize: 14.5)),
            // ফাইলের সঙ্গে টেক্সট থাকলে সেটি ক্যাপশন হিসেবে নিচে দেখানো হয়
            if (m.displayKind == 'attachment' && m.body.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(m.body, style: const TextStyle(fontSize: 13)),
              ),
            const SizedBox(height: 2),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_time(m.createdAt),
                    style: TextStyle(fontSize: 10.5, color: Colors.grey.shade600)),
                // সংশোধিত বার্তা: "সংশোধিত" লেবেল (মেটাডেটা, লেখা নয়)
                if (m.edited) ...[
                  const SizedBox(width: 3),
                  Icon(Icons.edit_note,
                      size: 13, color: Colors.grey.shade600),
                ],
                // ১-to-১: ওপাশ এই seq পর্যন্ত পড়ে থাকলে ✓✓ ( গ্রুপে অর্থহীন)
                if (mine && !m.pending && !conv.isGroup) ...[
                  const SizedBox(width: 3),
                  Icon(
                    m.serverSeq > 0 && m.serverSeq <= conv.peerReadSeq
                        ? Icons.done_all
                        : Icons.done,
                    size: 13,
                    color: m.serverSeq > 0 && m.serverSeq <= conv.peerReadSeq
                        ? Colors.blue.shade600
                        : Colors.grey.shade500,
                  ),
                ],
                if (m.pending) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.access_time, size: 12, color: Colors.grey.shade600),
                ],
                if (m.sendError != null) ...[
                  const SizedBox(width: 6),
                  InkWell(
                    onTap: provider.busy ? null : () => provider.retry(m),
                    child: Row(
                      children: [
                        Icon(Icons.error_outline,
                            size: 13, color: Colors.red.shade700),
                        const SizedBox(width: 2),
                        Text('আবার পাঠান',
                            style:
                                TextStyle(fontSize: 10.5, color: Colors.red.shade700)),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // বার্তা-কন্ট্রোল UI (ধাপ ৩): লং-প্রেস শিট — কপি · উত্তর · এগিয়ে দিন ·
  // সংশোধন · সবার-থেকে ফিরিয়ে নিন · শুধু এই ফোনে লুকান · (কিউতে থাকলে) বাতিল
  // -------------------------------------------------------------------------

  /// সার্ভার-জানালার সঙ্গে মেলে এমন মোটামুটি যাচাই (সার্ভারই আসল সিদ্ধান্ত দেয়)।
  bool _withinWindow(ChatMessage m, int seconds) {
    final at = DateTime.tryParse(m.createdAt ?? '');
    if (at == null) return false;
    return DateTime.now().difference(at).inSeconds <= seconds;
  }

  Future<void> _messageMenu(ChatMessage m, ChatConversation conv,
      ChatProvider provider, bool canEdit, bool canRecall) async {
    final isFile = m.attachment != null;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (m.edited)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Row(children: [
                  Icon(Icons.edit_note, size: 16),
                  SizedBox(width: 6),
                  Text('এই বার্তাটি আগে সংশোধন করা হয়েছে',
                      style: TextStyle(fontSize: 12)),
                ]),
              ),
            ListTile(
              leading: const Icon(Icons.copy, size: 22),
              title: const Text('কপি করুন'),
              onTap: () {
                Navigator.pop(ctx);
                Clipboard.setData(ClipboardData(text: m.body));
                _toast('কপি হয়েছে');
              },
            ),
            ListTile(
              leading: const Icon(Icons.reply, size: 22),
              title: const Text('উত্তর দিন'),
              onTap: () {
                Navigator.pop(ctx);
                provider.setReplyTo(m);
              },
            ),
            if (!isFile && m.body.trim().isNotEmpty)
              ListTile(
                leading: const Icon(Icons.forward, size: 22),
                title: const Text('অন্য কথোপকথনে এগিয়ে দিন'),
                onTap: () {
                  Navigator.pop(ctx);
                  _forwardSheet(m, provider);
                },
              ),
            if (canEdit)
              ListTile(
                leading: const Icon(Icons.edit, size: 22),
                title: const Text('সংশোধন করুন'),
                onTap: () {
                  Navigator.pop(ctx);
                  _editDialog(m, conv, provider);
                },
              ),
            if (canRecall)
              ListTile(
                leading: const Icon(Icons.undo, size: 22),
                title: const Text('সবার কাছ থেকে ফিরিয়ে নিন'),
                onTap: () async {
                  Navigator.pop(ctx);
                  await provider.recallMessage(conv.id, m.serverSeq);
                },
              ),
            if (m.serverSeq > 0)
              ListTile(
                leading: const Icon(Icons.visibility_off_outlined, size: 22),
                title: const Text('শুধু এই ফোন থেকে লুকান'),
                subtitle: const Text('সার্ভারে ও অন্যের ফোনে বার্তাটি থাকবে',
                    style: TextStyle(fontSize: 11.5)),
                onTap: () async {
                  Navigator.pop(ctx);
                  await provider.hideForMe(conv.id, m.serverSeq);
                },
              ),
            if (m.pending)
              ListTile(
                leading: const Icon(Icons.close, size: 22),
                title: const Text('পাঠানো বাতিল করুন'),
                onTap: () {
                  Navigator.pop(ctx);
                  provider.cancelQueued(m);
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _editDialog(
      ChatMessage m, ChatConversation conv, ChatProvider provider) async {
    final c = TextEditingController(text: m.body);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('বার্তা সংশোধন'),
        content: TextField(
          controller: c,
          minLines: 2,
          maxLines: 5,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'নতুন লেখা…',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('বাদ দিন')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('পাঠান')),
        ],
      ),
    );
    if (ok == true && c.text.trim().isNotEmpty) {
      await provider.editMessage(conv.id, m.serverSeq, c.text);
      if (!mounted) return;
      _toast(provider.lastError ?? 'সংশোধন হয়েছে');
    }
  }

  Future<void> _forwardSheet(ChatMessage m, ChatProvider provider) async {
    final others = provider.conversations
        .where((c) => c.id != widget.conversation.id)
        .toList();
    if (others.isEmpty) {
      _toast('এগিয়ে দেওয়ার আর কোনো কথোপকথন নেই');
      return;
    }
    final picked = await showModalBottomSheet<ChatConversation>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text('এগিয়ে দিন…', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            for (final c in others)
              ListTile(
                title: Text(c.title.isEmpty ? '(নাম নেই)' : c.title),
                subtitle: (c.preview ?? '').isEmpty
                    ? null
                    : Text(c.preview!, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(ctx, c),
              ),
          ],
        ),
      ),
    );
    if (picked != null) await provider.send(picked.id, m.body);
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 3)));
  }

  Widget _composer(ChatProvider provider) {
    final rep = provider.replyTo;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // "উত্তর দিন" বাছাই থাকলে কম্পোজারের ওপরে চিপ (X দিয়ে সরানো যায়)
            if (rep != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: InputChip(
                  avatar: const Icon(Icons.reply, size: 16),
                  label: Text('উত্তর: ${rep.body}',
                      overflow: TextOverflow.ellipsis),
                  labelStyle: const TextStyle(fontSize: 12),
                  onDeleted: () => provider.setReplyTo(null),
                ),
              ),
            Row(
              children: [
                IconButton(
                  // P৭: ফাইল সংযুক্তি (📎) — ছবি/ভিডিও/অডিও/ডকুমেন্ট
                  onPressed: provider.busy ? null : _attach,
                  icon: const Icon(Icons.attach_file, size: 22),
                  tooltip: 'ফাইল পাঠান',
                ),
                Expanded(
                  child: TextField(
                    controller: _input,
                    onChanged: (v) {
                      if (v.trim().isNotEmpty) {
                        provider.sendTyping(widget.conversation.id);
                      }
                    },
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: const InputDecoration(
                      hintText: 'বার্তা লিখুন…',
                      isDense: true,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(12))),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: provider.busy ? null : _send,
                  child: provider.busy
                      ? const SizedBox(
                          width: 18, height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.send, size: 18),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// ফাইল বেছে → আপলোদ (প্রগ্রেস বার্তা-ফুলারেই দেখায়)।
  ///
  /// `FileType.any`: অফিসের কাজে ছবি-ভিডিও-পিডি-এক্সেল সবই লাগে। সার্ভার
  /// কিন্ড-সীমা (ছবি ১০ / ভিডিও ৫০ / অডিও-ডকুমেন্ট ২০MB), এক্সটেনশন-ব্লক আর
  /// ম্যাজিক-বাইট নিজেই যাচাই করে — এখানে শুধু বেছে নেওয়া হয়।
  Future<void> _attach() async {
    final provider = context.read<ChatProvider>();
    List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(type: FileType.any);
    } catch (e) {
      debugPrint('Pick file error: $e');
      return;
    }
    final path = files.isEmpty ? null : files.first.path;
    if (path == null || !mounted) return;
    await provider.sendFile(widget.conversation.id, path);
    if (!mounted) return;
    if (provider.lastError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(provider.lastError!), duration: const Duration(seconds: 4)));
    }
    await _reload();
    _scrollToEnd();
  }

  /// ফাইল-বার্তার ফুল-উপযোগী বাবল (নাম, সাইজ, প্রগ্রেস/ডাউনলোড-অবস্থা)।
  /// উত্তরের উদ্ধৃতি-লাইন (বাবলের ভেতরে, বাঁ-প্রান্তে হালকা বর্ডার)।
  /// লেখাটি `replyPreviewOf`-এ — ফিরিয়ে নেওয়া বার্তার লেখা এখানেও বের হয় না।
  Widget _replyQuote(int seq) {
    final label = replyPreviewOf(_bySeq[seq], seq);
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: Colors.blueGrey.shade300, width: 3)),
        color: Colors.black.withValues(alpha: 0.04),
        borderRadius: const BorderRadius.all(Radius.circular(4)),
      ),
      child: Text(
        label,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11.5, color: Colors.blueGrey.shade800),
      ),
    );
  }

  Widget _attachmentTile(ChatMessage m, ChatProvider provider, bool mine) {
    final a = m.attachment!;
    final up = provider.uploadProgressOf(m.clientId);
    final down = provider.downloadProgressOf(m.clientId);
    final icon = switch (a.kind) {
      'image' => Icons.image_outlined,
      'video' => Icons.movie_outlined,
      'audio' => Icons.audiotrack,
      _ => Icons.description_outlined,
    };
    return InkWell(
      onTap: a.isReady && !m.pending ? () => provider.openAttachment(m) : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 26, color: Colors.blueGrey.shade700),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(a.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5)),
                Text(a.sizeLabel,
                    style:
                        TextStyle(fontSize: 11, color: Colors.grey.shade600)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (up > 0 && up < 1)
            SizedBox(
                width: 34,
                height: 34,
                child: CircularProgressIndicator(value: up, strokeWidth: 3))
          else if (down > 0 && down < 1)
            SizedBox(
                width: 34,
                height: 34,
                child: CircularProgressIndicator(value: down, strokeWidth: 3))
          else if (a.isReady && a.hasLocal)
            Icon(Icons.cloud_done, size: 20, color: Colors.green.shade700)
          else if (a.isReady)
            const Icon(Icons.download_for_offline_outlined, size: 20)
          else
            const Icon(Icons.hourglass_bottom, size: 18),
        ],
      ),
    );
  }

  static String _time(String? raw) {
    final dt = DateTime.tryParse(raw ?? '');
    if (dt == null) return '';
    final l = dt.toLocal();
    return '${l.hour.toString().padLeft(2, '0')}:'
        '${l.minute.toString().padLeft(2, '0')}';
  }
}
