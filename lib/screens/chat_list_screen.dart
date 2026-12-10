import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../widgets/background_call_sheet.dart';
import '../models/chat_models.dart';
import '../providers/chat_provider.dart';
import '../widgets/contact_picker_sheet.dart';
import '../widgets/online_dot.dart';
import 'call_history_screen.dart';
import 'chat_thread_screen.dart';

/// বার্তা-তালিকা (P১) — আমার সব কথোপকথন, ১-to-১ ও গ্রুপ।
///
/// স্কোপ-সীমা UI: এই অ্যাপ শুধু **অফিসের Wi-Fi/LAN**-এর ভেতরে কাজ করে
/// (পরিকল্পনা: PLAN-MESSAGING-CALL.md §২) — তাই লগইন/সার্ভার না থাকলে খালি
/// লিস্টের বদলে কারণটা দেখানো হয়, নইলে সেটিকে "বাগ" ধরা হবে।
class ChatListScreen extends StatefulWidget {
  const ChatListScreen({super.key});

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen>
    with WidgetsBindingObserver {
  ChatProvider? _chat;

  // --- লোকাল সার্চ (ধাপ ৩c) — ফোনের কপি থেকেই, নেটওয়ার্ক ছাড়াও চলে ---
  bool _searching = false;
  bool _searchBusy = false;
  List<ChatMessage> _results = const [];
  final TextEditingController _searchCtl = TextEditingController();
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _chat = context.read<ChatProvider>();
    // স্ক্রিন অফ/অন বা অ্যাপে ফেরার পর ws আবার সংযোগ (Doze-তে সকেট পড়ে যায়)
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<ChatProvider>().ensureLoaded();
      // Android 13+ (API 33): নোটিফিকেশন-অনুমতি না দিলে শব্দ/ভাইব্রেশন হবে না —
      // বার্তা-পাতায় ঢুকবার সময় একবারই চাওয়া হয় (pin-নাগ, ব্যাখ্যাসহ)
      context.read<ChatProvider>().ensureAlertPermission();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _searchCtl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String v) {
    final q = v.trim();
    _debounce?.cancel();
    if (q.isEmpty) {
      setState(() {
        _results = const [];
        _searchBusy = false;
      });
      return;
    }
    setState(() => _searchBusy = true);
    // প্রতি কী-স্ট্রোকে DB ছোঁড়া হয় না - ২৫০ মি.সে. থেমে একবার
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      final list =
          await (_chat?.search(q) ?? Future<List<ChatMessage>>.value(const []));
      if (!mounted) return;
      setState(() {
        _results = list;
        _searchBusy = false;
      });
    });
  }

  void _openSearch() => setState(() => _searching = true);

  void _closeSearch() {
    _debounce?.cancel();
    _searchCtl.clear();
    setState(() {
      _searching = false;
      _results = const [];
      _searchBusy = false;
    });
  }

  Future<void> _openHit(ChatMessage m) async {
    final chat = _chat;
    if (chat == null) return;
    final conv = await chat.ensureConversation(m.convId);
    if (conv == null || !mounted) return;
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ChatThreadScreen(
                conversation: conv, onOpen: () => chat.openConversation(conv.id))));
  }

  /// সার্চ-স্ক্রিন: প্রথমে নাম-মিল কথোপকথন, তারপর বার্তার ভেতরের মিল
  /// চ্যাট-তালিকার «সব চ্যাট ক্লিয়ার» — প্রতিটি কথোপকথনের নিজের-ইতিহাস মুছে।
  Future<void> _confirmClearAll() async {
    final chat = _chat;
    if (chat == null) return;
    if (chat.conversations.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('মুছতে কোনো বার্তা নেই')));
      return;
    }
    final hasDirect = chat.conversations.any((c) => !c.isGroup);
    var removeConvs = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('সব চ্যাট ক্লিয়ার করবেন?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                  'আপনার সব কথোপকথনের বার্তা-ইতিহাস এই ফোন থেকে এবং সার্ভার-অ্যাকাউন্ট '
                  'থেকে মুছে যাবে। অন্যদের ফোনে কিছুই মুছবে না।'),
              if (hasDirect)
                CheckboxListTile(
                  value: removeConvs,
                  onChanged: (v) => setDlg(() => removeConvs = v == true),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('১-to-১ কথোপকথন তালিকা থেকেও সরান'),
                  subtitle: const Text(
                      'পুরোনো সদস্যদের নাম আর «বার্তা» তালিকায় থাকবে না; '
                      'গ্রুপগুলো অক্ষত থাকবে'),
                ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('বাতিল')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(backgroundColor: Colors.orange.shade800),
              child: const Text('সব ক্লিয়ার'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final done = await chat.clearAllChats(removeConversations: removeConvs);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(done == 0
          ? (chat.lastError ?? 'কিছুই ক্লিয়ার হয়নি')
          : '$doneটি কথোপকথনের চ্যাট ক্লিয়ার হয়েছে ✓'),
    ));
  }

  Widget _searchResults() {
    final chat = _chat;
    final q = _searchCtl.text.trim().toLowerCase();
    final byName = <ChatConversation>[
      for (final c in (chat?.conversations ?? const <ChatConversation>[]))
        if (q.isNotEmpty && c.displayName.toLowerCase().contains(q)) c
    ];
    Widget header(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(t,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
        );
    if (_searchBusy && _results.isEmpty && byName.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(28),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2.4)),
      );
    }
    if (byName.isEmpty && _results.isEmpty) {
      return ListView(
        children: [
          const SizedBox(height: 90),
          Icon(Icons.search_off, size: 46, color: Colors.grey.shade400),
          const SizedBox(height: 10),
          Center(
            child: Text(q.isEmpty ? 'লিখতে শুরু করুন' : 'কিছু পাওয়া যায়নি',
                style: TextStyle(color: Colors.grey.shade600)),
          ),
        ],
      );
    }
    return ListView(
      children: [
        if (byName.isNotEmpty) ...[
          header('কথোপকথন'),
          for (final c in byName)
            ListTile(
              dense: true,
              leading: const Icon(Icons.forum_outlined, size: 20),
              title: Text(c.displayName),
              onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => ChatThreadScreen(
                          conversation: c,
                          onOpen: () async {
                            await chat?.openConversation(c.id);
                          }))),
            ),
        ],
        if (_results.isNotEmpty) ...[
          header('বার্তা'),
          for (final m in _results)
            ListTile(
              dense: true,
              leading: const Icon(Icons.chat_bubble_outline, size: 18),
              title: Text(m.body, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                  '${chat?.titleOf(m.convId) ?? ''} · ${_shortTime(m.createdAt ?? '')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              onTap: () => _openHit(m),
            ),
        ],
      ],
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // ফিরে এসে: সংযোগ + নতুন বার্তা দুটোই টানি
      _chat?.retryRealtime();
      _chat?.refresh();
    }
  }

  Future<void> _refresh() async {
    await context.read<ChatProvider>().refresh();
  }

  Future<void> _startDirect() async {
    final provider = context.read<ChatProvider>();
    final contacts = await provider.loadContacts();
    if (!mounted) return;
    if (contacts.isEmpty) {
      _say(provider.lastError ?? 'তালিকা পাওয়া যায়নি');
      return;
    }
    await ContactPickerSheet.show(
      context,
      title: 'কার সাথে কথা বলবেন',
      contacts: contacts.where((c) => !c.isMe).toList(),
      onPick: (c) async {
        final conv = await provider.openDirect(c.id);
        if (conv == null || !mounted) return;
        if (provider.lastError != null) {
          _say(provider.lastError!);
          return;
        }
        if (!mounted) return;
        await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => ChatThreadScreen(conversation: conv)));
      },
    );
  }

  Future<void> _createGroup() async {
    final provider = context.read<ChatProvider>();
    final contacts = await provider.loadContacts();
    if (!mounted) return;
    if (contacts.isEmpty) {
      _say(provider.lastError ?? 'তালিকা পাওয়া যায়নি');
      return;
    }
    final selected = <String>{};
    final nameCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setLocal) => AlertDialog(
          title: const Text('নতুন গ্রুপ'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                      labelText: 'গ্রুপের নাম', hintText: 'যেমন: হিফয পরীক্ষা কমিটি'),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 240,
                  child: ListView(
                    children: [
                      for (final c in contacts.where((c) => !c.isMe))
                        CheckboxListTile(
                          dense: true,
                          title: Text(c.name),
                          value: selected.contains(c.id),
                          onChanged: (v) => setLocal(() {
                            if (v == true) {
                              selected.add(c.id);
                            } else {
                              selected.remove(c.id);
                            }
                          }),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('বাতিল')),
            FilledButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty || selected.isEmpty) {
                  _say('নাম দিন ও কমপক্ষে একজন সদস্য বেছে নিন');
                  return;
                }
                Navigator.pop(ctx);
                final conv =
                    await provider.createGroup(nameCtrl.text.trim(), selected.toList());
                if (conv != null && mounted) {
                  await Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => ChatThreadScreen(conversation: conv)));
                }
              },
              child: const Text('খুলুন'),
            ),
          ],
        ),
      ),
    );
  }

  void _say(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 3)));
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ChatProvider>();
    final list = provider.conversations;
    final err = provider.lastError;

    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                controller: _searchCtl,
                autofocus: true,
                onChanged: _onSearchChanged,
                decoration: const InputDecoration(
                  hintText: 'বার্তা ও কথোপকথন খুঁজুন…',
                  border: InputBorder.none,
                  hintStyle: TextStyle(fontSize: 15),
                ),
              )
            : Text(list.isEmpty ? 'বার্তা' : 'বার্তা (${list.length})'),
        actions: [
          if (_searching)
            IconButton(
              tooltip: 'সার্চ বন্ধ করুন',
              icon: const Icon(Icons.close),
              onPressed: _closeSearch,
            )
          else ...[
            IconButton(
              tooltip: 'খুঁজুন (ফোনের কপি থেকেই)',
              icon: const Icon(Icons.search),
              onPressed: _openSearch,
            ),
          IconButton(
            tooltip: 'কল হিস্টোরি',
            icon: const Icon(Icons.phone_callback_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CallHistoryScreen()),
            ),
          ),
          IconButton(
            tooltip: 'নতুন ১-to-১ বার্তা',
            icon: const Icon(Icons.person_add_alt),
            onPressed: _startDirect,
          ),
          IconButton(
            tooltip: 'নতুন গ্রুপ',
            icon: const Icon(Icons.group_add),
            onPressed: _createGroup,
          ),
          IconButton(
            // P৫: কল/বার্তা ব্যাকগ্রাউন্ডে ধরে রাখার সেটিংস + ফোন-সেটিংস গাইড
            tooltip: 'ব্যাকগ্রাউন্ড কল ও বার্তা',
            icon: const Icon(Icons.notifications_active_outlined),
            onPressed: () => BackgroundCallSheet.show(context),
          ),
          PopupMenuButton<String>(
            tooltip: 'আরও অপশন',
            icon: const Icon(Icons.more_vert),
            onSelected: (val) {
              if (val == 'clear_all') _confirmClearAll();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'clear_all',
                child: Row(
                  children: [
                    Icon(Icons.cleaning_services_outlined,
                        size: 20, color: Colors.orange),
                    SizedBox(width: 10),
                    Text('সব চ্যাট ক্লিয়ার'),
                  ],
                ),
              ),
            ],
          ),
          ],
        ],
      ),
      body: _searching
          ? _searchResults()
          : Column(
        children: [
          if (err != null)
            Material(
              color: Colors.orange.shade50,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    Icon(Icons.wifi_off, size: 18, color: Colors.orange.shade800),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(err,
                          style: TextStyle(color: Colors.orange.shade900, fontSize: 12.5)),
                    ),
                  ],
                ),
              ),
            ),
          const _LanScopeNote(),
          if (provider.degraded || provider.transportLabel.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Row(
                children: [
                  Icon(
                    provider.degraded ? Icons.speed_rounded : Icons.bolt,
                    size: 14,
                    color: provider.degraded
                        ? Colors.orange.shade800
                        : Colors.green.shade700,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    provider.degraded
                        ? 'রিয়েলটাইম সার্ভার নেই — ধীরগতি (৪ সে. পরপর)'
                        : provider.transportLabel,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: provider.degraded
                          ? Colors.orange.shade900
                          : Colors.green.shade800,
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: list.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        const SizedBox(height: 90),
                        Icon(Icons.chat_bubble_outline,
                            size: 54, color: Colors.grey.shade400),
                        const SizedBox(height: 12),
                        Center(
                          child: Text(
                            provider.loadingList
                                ? 'লোড হচ্ছে…'
                                : 'এখনো কোনো কথোপকথন নেই\nউপরের দুইটি আইকন থেকে শুরু করুন',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.grey.shade700),
                          ),
                        ),
                      ],
                    )
                  : ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: list.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) => _tile(list[i], provider),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  ListTile _tile(ChatConversation c, ChatProvider provider) {
    return ListTile(
      leading: CircleAvatar(
        child: c.isGroup
            ? const Icon(Icons.groups, size: 20)
            : OnlineDot(online: provider.anyPeerOnline(c), size: 12),
      ),
      title: Text(c.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        c.preview == null
            ? 'কোনো বার্তা নেই'
            : (c.preview!.length > 70
                ? '${c.preview!.substring(0, 70)}…'
                : c.preview!),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (c.unread > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text('${c.unread}',
                  style: const TextStyle(color: Colors.white, fontSize: 11)),
            ),
          if (c.previewAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(_shortTime(c.previewAt!),
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
            ),
        ],
      ),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ChatThreadScreen(
                conversation: c,
                onOpen: () => provider.openConversation(c.id))),
      ),
      onLongPress: () => _showConversationMenu(c, provider),
    );
  }

  Future<void> _showConversationMenu(ChatConversation c, ChatProvider provider) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                c.displayName,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.cleaning_services_outlined, color: Colors.orange),
              title: const Text('চ্যাট হিস্টোরি ক্লিয়ার করুন'),
              subtitle: const Text('আপনার ডিভাইস থেকে সব পুরোনো বার্তা মুছে যাবে'),
              onTap: () async {
                Navigator.pop(ctx);
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    title: const Text('চ্যাট ক্লিয়ার করবেন?'),
                    content: const Text('এই কথোপকথনের সকল বার্তা আপনার ডিভাইস থেকে সাফ হয়ে যাবে।'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dCtx, false),
                        child: const Text('বাতিল'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(dCtx, true),
                        style: FilledButton.styleFrom(backgroundColor: Colors.orange),
                        child: const Text('ক্লিয়ার করুন'),
                      ),
                    ],
                  ),
                );
                if (ok == true && mounted) {
                  final cleared = await provider.clearChat(c.id);
                  _say(cleared ? 'চ্যাট সফলভাবে ক্লিয়ার হয়েছে' : (provider.lastError ?? 'ব্যর্থ হয়েছে'));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('কথোপকথন মুছুন'),
              subtitle: const Text('তালিকা থেকে এই চ্যাটটি মুছে ফেলুন'),
              onTap: () async {
                Navigator.pop(ctx);
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    title: const Text('কথোপকথন মুছবেন?'),
                    content: const Text('এই কথোপকথন এবং এর সকল বার্তা তালিকা থেকে মুছে ফেলা হবে।'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dCtx, false),
                        child: const Text('বাতিল'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(dCtx, true),
                        style: FilledButton.styleFrom(backgroundColor: Colors.red),
                        child: const Text('মুছে ফেলুন'),
                      ),
                    ],
                  ),
                );
                if (ok == true && mounted) {
                  final deleted = await provider.deleteConversation(c.id);
                  _say(deleted ? 'কথোপকথন মুছে ফেলা হয়েছে' : (provider.lastError ?? 'ব্যর্থ হয়েছে'));
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  static String _shortTime(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return '';
    final now = DateTime.now();
    final local = dt.toLocal();
    if (local.year == now.year && local.month == now.month && local.day == now.day) {
      return '${local.hour.toString().padLeft(2, '0')}:'
          '${local.minute.toString().padLeft(2, '0')}';
    }
    return '${local.day}/${local.month}';
  }
}

/// LAN-স্কোপের কথা মনে করিয়ে দেওয়া এক লাইন — না দেখালে "কেন আসছে না"
/// প্রশ্নটি বাগ রিপোর্টে পরিণত হয় (§২ সীমার UI-রূপ)।
class _LanScopeNote extends StatelessWidget {
  const _LanScopeNote();

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.blueGrey.shade50,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              Icon(Icons.info_outline, size: 15, color: Colors.blueGrey.shade700),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'শুধু অফিসের Wi-Fi/হটস্পটে থাকা ফোনের মধ্যে — '
                  'অ্যাপ বন্ধ থাকলে নতুন বার্তা আসে না (P৫)',
                  style: TextStyle(fontSize: 11.5, color: Colors.blueGrey.shade800),
                ),
              ),
            ],
          ),
        ),
      );
}
