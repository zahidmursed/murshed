import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../db/chat_dao.dart';
import '../models/chat_models.dart';
import '../models/sync_models.dart';
import 'file_transfer.dart';
import 'sync_api.dart';

/// ট্রান্সপোর্টের বিমূর্ত স্তর — P১ `PollingMessageSource`, P২
/// `WebSocketMessageSource` (ws_message_source.dart)। UI/DB একই থাকে।
abstract class MessageSource {
  /// নতুন বার্তা/তালিকা টানার জন্য কলার — টাইমার বা ws-ইভেন্ট যাই হোক না কেন।
  void onTick(Future<void> Function() handler);

  /// (ws-only) কে এখন অনলাইন — সার্ভারের সকেট-টেবিল থেকে, তাই প্রকৃত presence।
  void onPresence(void Function(List<String> onlineUserIds) handler) {}

  /// (ws-only) সংযোগ বারবার ব্যর্থ → provider পোলিংয়ে ফিরে যাবে।
  void onUnavailable(void Function() handler) {}

  /// (ws-only) কে বার্তা লিখছেন — (conv, userId)। পোলিংয়ে কোনো ট্রিগার নেই।
  void onTyping(void Function(String convId, String fromUserId) handler) {}

  /// (ws-only) কল-সিগন্যাল (ring/offer/answer/ice/hangup/busy) incoming।
  void onSignal(void Function(Map<dynamic, dynamic> m) handler) {}

  /// (ws-only) কেউ বার্তা পড়েছে — ধরন: (conv, userId)। "দেখা হয়েছে ✓✓"
  /// তাজা করতে provider এই নোটিশে তালিকা টানে ([ChatProvider.refresh])।
  void onRead(void Function(String convId, String byUserId) handler) {}

  /// (ws-only) বার্তা সংশোধন/রি-কল: (conv, seq, `edited`|`deleted`)।
  /// সেগুলো ইন-প্লেস UPDATE (seq বাড়ে না), তাই [ChatService.pullChanged] ছাড়া
  /// অন্য ডিভাইসে পরিবর্তন দেখাত না — পোলিং-মোডে সেটি পরের পূর্ণ-সিঙ্কে ধরে।
  void onMessageChanged(
      void Function(String convId, int seq, String what) handler) {}

  /// (ws-only) typing/read/কল-সিগন্যাল পাঠানো।
  void send(Map<String, dynamic> message) {}

  Future<void> start();
  Future<void> stop();

  /// সংযোগ সক্রিয় কি না (polling সর্বদা true)।
  bool get connected => true;

  /// UI-তে "রিয়েলটাইম / ধীরগতি" ব্যাজ দেখানোর জন্য।
  String get transportLabel;
}

/// P১: [interval] পরপর পুল। কোনো অতিরিক্ত সার্ভার লাগে না — আজকের
/// Apache+PHP-এই চলবে; ws-ভিত্তিক রিয়েলটাইম P২।
class PollingMessageSource implements MessageSource {
  final Duration interval;
  Future<void> Function()? _handler;
  Timer? _timer;

  PollingMessageSource({this.interval = const Duration(seconds: 4)});

  @override
  void onTick(Future<void> Function() handler) => _handler = handler;

  // পোলিংয়ে এই তিনটি অর্থহীন — তবু `implements`-এর জন্য দিতে হয় (নো-অপ)
  @override
  void onPresence(void Function(List<String> onlineUserIds) handler) {}

  @override
  void onUnavailable(void Function() handler) {}

  @override
  void onTyping(void Function(String convId, String fromUserId) handler) {}

  @override
  void onSignal(void Function(Map<dynamic, dynamic> m) handler) {}

  // পোলিংয়ে ৪ সে.-পরপরই পূর্ণ-সিঙ্ক হয় — সংশোধন/রি-কল সেখানেই ধরে, নোটিশ লাগে না
  @override
  void onMessageChanged(
      void Function(String convId, int seq, String what) handler) {}

  // পোলিংয়ে পুল-টাইম নিজেই সব ধরে নেয় — আলাদা read-নোটিশ নেই
  @override
  void onRead(void Function(String convId, String byUserId) handler) {}

  /// (+৮২, টাস্ক #৮৮) কল-সিগন্যাল পাঠানোর একমাত্র পথ এই মোডে — provider/
  /// CallService এটি `SignalOutbox.enqueue`-এ বাঁধে। আগে `send()` ফাঁকা থাকায়
  /// ws-বিহীন ফোনের ডাক/SDP ডিভাইসের ভেতরেই নষ্ট হতো।
  void Function(Map<String, dynamic> frame)? onSend;

  @override
  void send(Map<String, dynamic> message) {
    if (message['type'] != 'signal') return; // typing/read পুলে ধরা যায় না
    onSend?.call(message);
  }

  @override
  bool get connected => _timer != null;

  @override
  Future<void> start() async {
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) async {
      try {
        await _handler?.call();
      } catch (e) {
        debugPrint('chat poll failed: $e');
      }
    });
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
  }

  @override
  String get transportLabel => 'পোলিং ${interval.inSeconds}s';
}

/// চ্যাটের সার্ভিস লেয়ার — সার্ভার (source of truth) + লোকাল স্টোর (ফাস্ট)।
///
/// লেখার ক্রম সর্বদা: **লোকালে `pending` → সার্ভারে পাঠানো → সার্ভার-seq দিয়ে
/// লোকাল আপডেট**। ফলে নেটওয়ার্ক না থাকলেও বার্তা হারায় না, আর রিট্রাইতে
/// ডুপ হয় না (`client_msg_id` সার্ভার-ইউনিক)।
class ChatService {
  final SyncSettings settings;
  final ChatDao dao;
  final bool enabled;

  late SyncApi _api;

  ChatService({
    required this.settings,
    ChatDao? dao,
    this.enabled = true,
    @visibleForTesting SyncApi? api,
  }) : dao = dao ?? ChatDao.instance {
    _api = api ?? SyncApi(baseUrl: settings.serverUrl, token: settings.token);
  }

  /// লগইন/সার্ভার-বদল হলে ক্লায়েন্ট নতুন টোকেন দিয়ে সাজানো।
  void reconfigure() {
    _api = SyncApi(baseUrl: settings.serverUrl, token: settings.token);
  }

  bool get ready => enabled && settings.isLoggedIn;

  /// `me_id` — কথোপকথন তালিকা টানলেই সার্ভার থেকে জানা যায় (এর আগে ফাঁকা)।
  String _meId = '';
  String get meId => _meId;

  /// শেষ তালিকা-সিঙ্কে `visible_from_seq`-এর নিচে থাকা কতটি লোকাল বার্তা
  /// মুছে গেল — খোলা থ্রেড-স্ক্রিনকে তাৎক্ষণিক রিফ্রেশ করাতে ব্যবহার হয়।
  int _lastPruned = 0;
  int get lastPrunedCount => _lastPruned;

  // --- রিড ---------------------------------------------------------------

  Future<List<ChatConversation>> loadConversations() async {
    if (!ready) return dao.loadConversations();
    try {
      final m = await _api.chatGet('conversations_list.php');
      final list = (m['conversations'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => ChatConversation.fromServer(e.cast<String, dynamic>()))
          .toList();
      await dao.saveConversations(list);
      // সার্ভার-তালিকায় নেই এমন পুরোনো কথোপকথন (অ্যাকাউন্ট বদল/গ্রুপ-ত্যাগ/
      // অন্য ডিভাইস থেকে মোছা) লোকাল থেকে সরিয়ে দিই — নাহলে পুরোনো ইউজার/
      // সদস্য তালিকায় চিরকাল পড়ে থাকে। সার্ভার স্পষ্ট `conversations` দিলে ও
      // ১০০-সীমায় না-কাটা হলে তবেই; নেট-ব্যর্থতা/পুরোনো সার্ভারে অফলাইন-কপি
      // অক্ষত থাকে।
      if (m['conversations'] is List && list.length < 100) {
        await dao.pruneConversationsExcept(list.map((c) => c.id).toSet());
      }
      // ক্লিয়ার-সীমা (visible_from_seq) সব ডিভাইসে প্রয়োগ — নাহলে অন্য
      // ফোনে/প্যানেলে ক্লিয়ার করলে এখানে পুরোনো হিস্টোরি পড়ে থাকত।
      _lastPruned = await dao.pruneBelowVisible(list);
      // "আমি কে" — বার্তা বাম/ডান পাশে দেখাতে; লগইন-পাইপলাইন ছোঁয়া হয় না
      final me = m['me'];
      if (me is Map) {
        await dao.saveMe('${me['id'] ?? ''}', '${me['name'] ?? ''}');
      }
      _meId = await dao.meId();
      return list;
    } on SyncApiException catch (e) {
      debugPrint('chat list failed: ${e.code} ${e.message}');
      rethrow;
    }
  }

  /// নতুন বার্তা টানে: কার্সর-ভিত্তিক পুল + আউটগোয়িং কিউ ফ্লাশ।
  ///
  /// **দুই কার্সর পাঠানো হয়** (#৮০): `after_id` (`messages.id` — গ্লোবাল
  /// মনোটোনিক, সঠিক পথ) ও `since_seq` (পুরোনো সার্ভারের জন্য ফলব্যাক)।
  /// সার্ভার `after_id` পেলে সেটিই মানে; তাই পুরোনো সার্ভারেও আগের আচরণই
  /// থাকে, আর নতুন সার্ভারে ছোট-seq কথোপকথনের বার্তা বাদ পড়ে না।
  ///
  /// FUTURE: P২-এ এই মেথডটি ws-ইভেন্টে পরিণত হবে; একই সিগনেচার রাখা হবে।
  Future<List<ChatMessage>> sync({bool flush = true}) async {
    if (!ready) return const [];
    if (flush) await flushQueue();
    final since = await dao.cursor();
    final sinceId = await dao.cursorId();
    final m = await _api.chatGet('messages_pull.php',
        {'since_seq': '$since', 'after_id': '$sinceId'});
    final incoming = (m['messages'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => ChatMessage.fromServer(e.cast<String, dynamic>()))
        .toList();
    if (incoming.isNotEmpty) {
      await dao.saveMessages(incoming);
      final max = (m['max_seq'] as num?)?.toInt() ?? since;
      if (max > since) await dao.setCursor(max);
      // id-কার্সর: সার্ভার সারি না-পেলেও বর্তমান মানই ফেরত দেয়, তাই এটি
      // কখনো পিছোবে না
      await dao.setCursorId((m['max_id'] as num?)?.toInt() ?? sinceId);
    }
    return incoming;
  }

  Future<List<ChatMessage>> messagesOf(String convId) => dao.loadMessages(convId);

  /// অংশগ্রহণকারীর তালিকা (`users` অ্যাকাউন্ট) — ১-to-১ ও গ্রুপ খোলার জন্য।
  Future<List<ChatContact>> listContacts() async {
    final m = await _api.chatGet('chat_users.php');
    final me = m['me'];
    if (me is Map) {
      await dao.saveMe('${me['id'] ?? ''}', '${me['name'] ?? ''}');
      _meId = '${me['id'] ?? ''}';
    }
    return (m['users'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => ChatContact.fromServer(e.cast<String, dynamic>()))
        .toList();
  }

  /// সার্ভার-সাইড সেশন তাজা রাখা (`auth_tokens.last_seen_at = NOW()`)
  /// যাতে ব্যবহারকারীকে presence/অনলাইনে সবুজ চিহ্নে সক্রিয় দেখায়।
  Future<void> touch() async {
    try {
      await _api.chatPost('ws_touch.php', const {});
    } catch (_) {}
  }

  // --- রাইট --------------------------------------------------------------

  /// ১) [draft] — লোকালে `pending` সারি (UI সঙ্গে সঙ্গে দেখায়)
  /// ২) [deliver] — সার্ভারে পাঠায়; ব্যর্থ হলে `send_error` বসে, সারি থেকে যায়
  ///
  /// দুই ভাগে ভাগ করার কারণ: provider লোকাল সারিটা **পাঠানোর আগেই** দেখাতে
  /// চায়, কিন্তু `client_msg_id` সার্ভিসের ভেতরেই জন্মায়।
  Future<ChatMessage> draft(String convId, String text, {String? replyTo}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('খালি বার্তা পাঠানো যায় না');
    }
    final meId = _meId.isNotEmpty ? _meId : await dao.meId();
    final msg = ChatMessage(
      clientId: _uuid(),
      convId: convId,
      serverSeq: 0,
      authorId: meId,
      body: trimmed,
      replyTo: replyTo == null ? null : int.tryParse(replyTo),
      createdAt: DateTime.now().toIso8601String(),
      pending: true,
    );
    await dao.insertOutgoing(msg);
    return msg;
  }

  /// ব্যাকঅফ: চেষ্টার ক্রম অনুযায়ী বিরতি (১ → ৫ → ১৫ → ৬০ → ৩০০ সেকেন্ড)।
  /// খুব দুর্বল নেটওয়ার্কে অসীম তাড়াতাড়ি চেষ্টা ব্যাটারি/ডেটা খায় আর UI-র
  /// REST কলকেও ধীর করে (ফিল্ড-ফিডব্যাক: "বার্তা ধীরগতি")।
  static Duration backoffFor(int attempt) {
    const steps = [
      Duration(seconds: 1),
      Duration(seconds: 5),
      Duration(seconds: 15),
      Duration(seconds: 60),
      Duration(seconds: 300),
    ];
    final i = attempt <= 0 ? 0 : (attempt - 1).clamp(0, steps.length - 1);
    return steps[i];
  }

  /// ব্যর্থতা লেখা: চেষ্টা-সংখ্যা + পরের চেষ্টার সময় (সার্ভিসের একমাত্র জায়গা)।
  Future<void> _fail(ChatMessage msg, SyncApiException e) async {
    final attempts = msg.attempts + 1;
    await dao.markFailed(
      msg.clientId,
      attempts >= ChatDao.maxAttempts
          ? 'ইন্টারনেট নেই — $attempts বার চেষ্টা করেছি। সংযোগ হলে নিজে থেকে যাবে, নইলে "আবার পাঠান" চাপুন'
          : e.message,
      attempts: attempts,
      // সীমা ছাড়ানো বার্তা কিউ থেকেই বাদ পড়ে (pendingQueue attempts < maxAttempts)
      nextRetryAt: attempts >= ChatDao.maxAttempts
          ? null
          : DateTime.now().add(backoffFor(attempts)),
    );
  }

  Future<ChatMessage?> deliver(ChatMessage msg) async {
    // ফাইল-বার্তা (P৭) — টোকেন/নেট-ব্যর্থতা নাহলে আপলোদ-পথেই যায়
    if (msg.kind == 'attachment' && msg.attachment != null) {
      return deliverFile(msg);
    }
    try {
      final r = await _api.chatPost('messages_send.php', {
        'conversation_id': msg.convId,
        'client_msg_id': msg.clientId,
        'body': msg.body,
        if (msg.replyTo != null) 'reply_to_seq': msg.replyTo,
      });
      final seq = (r['seq'] as num?)?.toInt() ?? 0;
      final at = r['created_at']?.toString();
      await dao.markSent(msg.clientId, seq, at);
      return ChatMessage(
        clientId: msg.clientId,
        convId: msg.convId,
        serverSeq: seq,
        authorId: msg.authorId,
        body: msg.body,
        replyTo: msg.replyTo,
        createdAt: at ?? msg.createdAt,
      );
    } on SyncApiException catch (e) {
      await _fail(msg, e);
      return null;
    }
  }

  /// সরলতা/টেস্টের জন্য: draft + deliver এক কলে।
  Future<ChatMessage?> send(String convId, String text, {String? replyTo}) async =>
      deliver(await draft(convId, text, replyTo: replyTo));

  // ---------------------------------------------------------------------------
  // বার্তা-কন্ট্রোল (ধাপ ৩): সংশোধন · রি-কল · শুধু এই ফোনে লুকানো · লক্ষ্য-পুল
  //
  // নীতি: সিদ্ধান্ত **সার্ভারেই** (নিজের-বারণা/জানালা/N-১৩), অ্যাপ শুধু অনুরোধ
  // করে ও ফল দেখায়। তাই ব্যর্থ হলে `SyncApiException`-এর `error` কোডই UI-তে
  // যায় (`EDIT_WINDOW`, `RECALL_WINDOW`, `NOT_AUTHOR`…)।
  // ---------------------------------------------------------------------------

  /// নিজের পাঠানো বার্তা সংশোধন (`messages_edit.php`)। সার্ভার অনুমোদিত হলে
  /// লোকাল সারিতেও নতুন লেখা + "সংশোধিত" চিহ্ন বসে।
  Future<bool> editMessage(String convId, int seq, String body) async {
    if (!ready || seq < 1 || body.trim().isEmpty) return false;
    try {
      final r = await _api.chatPost('messages_edit.php',
          {'conversation_id': convId, 'seq': seq, 'body': body});
      if (r['ok'] != true) return false;
      await dao.applyEdit(convId, seq, body.trim());
      return true;
    } on SyncApiException {
      return false;
    }
  }

  /// সবার-থেকে রি-কল (`messages_delete.php`, ডিফল্ট মোড)। সার্ভার soft-delete
  /// করে, তাই সব ডিভাইসেই "মোছা" ছায়া আসে (এই ফোনেও — নোটিশ/পুলে)।
  Future<bool> recallMessage(String convId, int seq) =>
      _deleteMessage(convId, seq, 'everyone');

  /// শুধু এই ফোনে লুকানো — সার্ভারে বার্তা অক্ষত, অন্যের কিছু বদলায় না।
  /// লোকাল সারিতে সঙ্গে সঙ্গে `hidden_at` বসে (পুল-এ না-আসা পর্যন্ত ছায়া)।
  Future<bool> hideForMe(String convId, int seq) async {
    if (await _deleteMessage(convId, seq, 'mine')) {
      await dao.hideLocally(convId, seq);
      return true;
    }
    return false;
  }

  /// চ্যাটের বার্তা ইতিহাস ক্লিয়ার করা ('mine' = নিজের জন্য, 'everyone' = সবার জন্য)
  Future<bool> clearConversation(String convId, {String mode = 'mine'}) async {
    if (!ready || convId.isEmpty) return false;
    try {
      final r = await _api.chatPost('conversation_clear.php', {
        'conversation_id': convId,
        'mode': mode,
      });
      if (r['ok'] == true) {
        await dao.clearConversation(convId);
        return true;
      }
      return false;
    } on SyncApiException {
      return false;
    }
  }

  /// কথোপকথন মুছে ফেলা (কিংবা ত্যাগ করা)
  Future<bool> deleteConversation(String convId, {bool purge = false}) async {
    if (!ready || convId.isEmpty) return false;
    try {
      final r = await _api.chatPost('conversation_delete.php', {
        'conversation_id': convId,
        'purge': purge,
      });
      if (r['ok'] == true) {
        await dao.deleteConversation(convId);
        return true;
      }
      return false;
    } on SyncApiException {
      return false;
    }
  }

  Future<bool> _deleteMessage(String convId, int seq, String mode) async {
    if (!ready || seq < 1) return false;
    try {
      final r = await _api.chatPost('messages_delete.php',
          {'conversation_id': convId, 'seq': seq, 'mode': mode});
      return r['ok'] == true;
    } on SyncApiException {
      return false;
    }
  }

  /// এডিট/মোছার নোটিশ পেলে **লক্ষ্য-পুল**: ওই seq-গুলোর তাজা অবস্থা (লেখা/
  /// `deleted`/`edited`) নিয়ে আসে — সাধারণ কার্সর-পুল সেগুলো ফেরত দেয় না,
  /// কারণ seq-এর মান কমেনি। সার্ভার আবার সদস্যপদ-যাচাই করে (N-৯/N-১৩)।
  Future<List<ChatMessage>> pullChanged(String convId, List<int> seqs) async {
    if (!ready || convId.isEmpty || seqs.isEmpty) return const [];
    try {
      final m = await _api.chatGet('messages_pull.php', {
        'conversation_id': convId,
        'since_seq': '0',
        'seqs': seqs.take(50).join(','),
      });
      final rows = (m['messages'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => ChatMessage.fromServer(e.cast<String, dynamic>()))
          .toList();
      if (rows.isNotEmpty) await dao.saveMessages(rows);
      return rows;
    } on SyncApiException {
      return const [];
    }
  }

  // ---------------------------------------------------------------------
  // ফাইল-বার্তা (P৭ / F৯) — লোকালে খসড়া → টুকরো-আপলোদ → commit → বার্তা
  // ---------------------------------------------------------------------

  /// [FileTransfer] প্রতি বারেই নতুন করে ধরা হয়: `_api` লগইন/সার্ভার-বদলে
  /// বদলায়, পুরনো টোকেন-ভরা ক্লায়েন্ট ধরে রাখা ঠিক নয়।
  FileTransfer get files => FileTransfer(api: _api);

  /// ফাইল বেছে নেওয়ার পরপরই লোকাল সারি — UI সঙ্গে দেখে "আপলোদ হচ্ছে"।
  ///
  /// [localPath] লোকাল-ONLY (সার্ভারে যায় না) ও [attachment]-এর ভেতরে থাকে,
  /// তাই অ্যাপ রিস্টার্ট হলেও কিউ থেকে একই `attachment_id`-তে বাকি টুকরো
  /// চালিয়ে দেওয়া যায় ([FileTransfer.upload]।resume)।
  Future<ChatMessage> draftFile(String convId, String localPath,
      {String? caption}) async {
    final size = await File(localPath).length();
    final why = FileTransfer.reject(localPath, size);
    if (why != null) throw SyncApiException(0, 'LOCAL_REJECT', why);
    final meId = _meId.isNotEmpty ? _meId : await dao.meId();
    final msg = ChatMessage(
      clientId: _uuid(),
      convId: convId,
      serverSeq: 0,
      authorId: meId,
      kind: 'attachment',
      body: (caption ?? '').trim(),
      createdAt: DateTime.now().toIso8601String(),
      pending: true,
      attachment: ChatAttachment(
        name: FileTransfer.fileNameOf(localPath),
        mime: FileTransfer.mimeOf(localPath),
        kind: FileTransfer.kindOf(FileTransfer.mimeOf(localPath)),
        size: size,
        localPath: localPath,
      ),
    );
    await dao.insertOutgoing(msg);
    return msg;
  }

  /// আপলোদ (resume-সহ) + `file_send.php` — ব্যর্থ হলে ব্যাকঅফ-সহ `send_error`।
  ///
  /// ক্রম কেন এই রকম: প্রতি টুকরোর পর [dao.saveAttachment] **await** করা হয়,
  /// যাতে ক্র্যাশ/রিমুটের পরও কতটুকু গেছে তা ডেটাবেজে থাকে। সার্ভার যাইহোক
  /// ডিস্ক দেখেই `uploaded[]` ফেরত দেয় — লোকাল নম্বর শুধু প্রগ্রেস-বারের জন্য।
  Future<ChatMessage?> deliverFile(ChatMessage msg,
      {void Function(ChatMessage m)? onProgress}) async {
    final att = msg.attachment;
    if (att == null || att.localPath.isEmpty) {
      await dao.markFailed(msg.clientId, 'ফাইলটি ফোনে আর নেই — আবার বেছে নিন',
          attempts: ChatDao.maxAttempts);
      return null;
    }
    try {
      final ready = await files.upload(
        conversationId: msg.convId,
        localPath: att.localPath,
        existing: att.id.isEmpty ? null : att,
        onProgress: (a) async {
          await dao.saveAttachment(msg.clientId, a);
          onProgress?.call(msg.copyWith(attachment: a));
        },
      );
      await dao.saveAttachment(msg.clientId, ready);
      final r = await files.send(
          attachmentId: ready.id,
          clientMsgId: msg.clientId,
          caption: msg.body);
      final seq = (r['seq'] as num?)?.toInt() ?? 0;
      final at = r['created_at']?.toString();
      await dao.markSent(msg.clientId, seq, at);
      return msg.copyWith(serverSeq: seq, pending: false, attachment: ready);
    } on SyncApiException catch (e) {
      await _fail(msg, e);
      return null;
    }
  }

  /// ফাইল-বার্তা পাঠানো (draft → upload → send) এক কলে।
  Future<ChatMessage?> sendFile(String convId, String localPath,
          {String? caption, void Function(ChatMessage m)? onProgress}) async =>
      deliverFile(await draftFile(convId, localPath, caption: caption),
          onProgress: onProgress);

  /// সংযুক্তি নামিয়ে ফোনের [dir]-এ রাখে, পথ লোকাল সারিতে লেখে।
  ///
  /// আগে-নেওয়া ফাইল (সাইজ মিললে) আবার নামানো হয় না — গ্রুপের একই ফাইল
  /// বারবার ট্যাপ করলে ব্যান্ডউইথ/ব্যাটারি বাঁচে।
  Future<String> downloadFile(ChatMessage msg, String dir,
      {void Function(double p)? onProgress}) async {
    final att = msg.attachment;
    if (att == null || att.id.isEmpty) {
      throw const SyncApiException(0, 'NO_FILE', 'এই বার্তায় ফাইল নেই');
    }
    final path = await files.download(
        att: att, dir: dir,
        onProgress: onProgress == null
            ? null
            : (p) => onProgress(p));
    await dao.saveAttachment(msg.clientId, att.copyWith(localPath: path));
    return path;
  }

  /// কিউ ফ্লাশ — পুরনো আগে (FIFO), যাতে সার্ভার-ক্রম আলাদা হয়ে যায় না।
  /// [max] সীমা রাখা হয়েছে: এক লগইনে হাজারো কিউ থাকলে UI আটকে যাবে না।
  Future<int> flushQueue({int max = 20}) async {
    if (!ready) return 0;
    final queue = await dao.pendingQueue();
    var sent = 0;
    for (final m in queue.take(max)) {
      // ফাইল-বার্তা আলাদা পথ: আগে টুকরো-আপলোদ, তারপর বার্তা (`file_send.php`)
      if (m.kind == 'attachment' && m.attachment != null) {
        final r = await deliverFile(m);
        if (r != null) {
          sent++;
          continue;
        }
        // আপলোদ ব্যর্থ মানেই নেট/সার্ভার দুর্বল — বাকি কিউ এই টিকে থামে
        // (লম্বা আপলোদ-চেষ্টা বারবার চালিয়ে ব্যান্ডউইথ নষ্ট করার চেয়ে, পরের
        // টিকে ব্যাকঅফ-অনুযায়ী আবার চেষ্টা হবে)
        break;
      }
      try {
        final r = await _api.chatPost('messages_send.php', {
          'conversation_id': m.convId,
          'client_msg_id': m.clientId,
          'body': m.body,
          if (m.replyTo != null) 'reply_to_seq': m.replyTo,
        });
        await dao.markSent(m.clientId, (r['seq'] as num?)?.toInt() ?? 0,
            r['created_at']?.toString());
        sent++;
      } on SyncApiException catch (e) {
        // টোকেন/অনুমোদন ভঙ্গিল হলে বাকি কিউ চেষ্টা বৃথা — থেমে যাওয়া ভালো
        await _fail(m, e);
        if (e.isAuth) break;
      }
    }
    return sent;
  }

  Future<void> markRead(String convId, int readSeq) async {
    await dao.saveRead(convId, readSeq);
    if (!ready) return;
    try {
      await _api.chatPost('messages_read.php',
          {'conversation_id': convId, 'read_seq': readSeq});
    } on SyncApiException catch (e) {
      debugPrint('chat read failed: ${e.code}');
    }
  }

  /// ১-to-১ কথোপকথন খোলে (আগে থেকে থাকলে সেটিই ফেরত আসে)।
  Future<ChatConversation?> openDirect(String peerUserId) async {
    final r = await _api.chatPost(
        'conversations_open.php', {'peer_user_id': peerUserId});
    final c = r['conversation'];
    if (c is! Map) return null;
    final conv = ChatConversation.fromServer(c.cast<String, dynamic>());
    await dao.saveConversations([conv]);
    return conv;
  }

  Future<ChatConversation?> createGroup(String title, List<String> memberIds) async {
    final r = await _api.chatPost('group_create.php',
        {'title': title, 'member_ids': memberIds});
    final c = r['conversation'];
    if (c is! Map) return null;
    final conv = ChatConversation.fromServer(c.cast<String, dynamic>());
    await dao.saveConversations([conv]);
    return conv;
  }

  Future<void> groupAction(String convId, String action, String userId) async {
    await _api.chatPost('group_members.php',
        {'conversation_id': convId, 'action': action, 'user_id': userId});
    await loadConversations();
  }

  /// `client_msg_id`-এর UUID — সার্ভার ফরম্যাট `/^[0-9a-f-]{36}$/` যাচাই করে।
  /// `Random.secure()` ব্যবহার হয় কারণ দুই ফোন একই সাথে পাঠালেও ID ধাক্কা
  /// খেতে নেই (ধাক্কা খেলে বার্তা `deduped` হয়ে হারিয়ে যেত)।
  static final Random _rng = Random.secure();

  /// টেস্ট থেকে ফরম্যাট যাচাইয়ের জন্য (সার্ভার এই আকার না মিললে 400 ARGS দেয়)।
  @visibleForTesting
  static String newUuidForTest() => _uuid();

  static String _uuid() {
    final rnd = List<int>.generate(16, (_) => _rng.nextInt(256));
    rnd[6] = (rnd[6] & 0x0f) | 0x40;
    rnd[8] = (rnd[8] & 0x3f) | 0x80;
    final h = rnd.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}'
        '-${h.substring(16, 20)}-${h.substring(20)}';
  }
}
