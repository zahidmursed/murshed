import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/chat_dao.dart';
import '../models/chat_models.dart';
import '../models/sync_models.dart';
import '../services/chat_service.dart';
import '../services/file_transfer.dart';
import '../services/ws_message_source.dart';
import '../services/pusher_message_source.dart';
import '../services/sync_api.dart';
import '../utils/alert_helper.dart';
import '../utils/gallery_saver.dart';
import '../utils/lan_tls.dart';

/// চ্যাট-স্টেট (P১) — তালিকা, খোলা কথোপকথনের বার্তা, পাঠানো-অবস্থা।
///
/// `TeacherProvider`-এরই মতো `ChangeNotifier`; `SyncService`-এর মতো
/// অফলাইন-ফার্স্ট — লগইন না থাকলে বা সার্ভার না দেখলেও স্ক্রিন খালি-না-হয়ে
/// লোকাল কপি দেখায়।
class ChatProvider extends ChangeNotifier {
  final SharedPreferences prefs;
  final ChatDao dao;

  List<ChatConversation> _conversations = const [];
  final Map<String, List<ChatMessage>> _threads = {};
  String _meId = '';
  bool _loadingList = false;
  bool _busy = false;

  /// সর্বশেষ ব্যর্থতা (সার্ভার/অনুমোদন) — UI-তে ছোট ইনলাইন-বার্তা।
  String? lastError;

  /// রিয়েলটাইম presence (ws সার্ভারের সকেট-টেবিল) — খালি হলে সার্ভার-এসে
  /// আনুমানিক `conv.online`-ই ব্যবহার হয়।
  Set<String> _onlineIds = const {};
  bool _degraded = false;
  final Map<String, DateTime> _typing = {};
  String _transportLabel = '';

  bool get degraded => _degraded;
  String get transportLabel => _transportLabel;

  /// এই ইউজার এখন LAN-এ অনলাইন? (প্রথমে ws, না থাকলে সার্ভার-আনুমানিক)
  bool isOnline(String userId, {Set<String> fallbackFromConv = const {}}) =>
      _onlineIds.isNotEmpty ? _onlineIds.contains(userId) : fallbackFromConv.contains(userId);

  /// ব্যাকগ্রাউন্ড পুলার; P২-এ একই জায়গায় WebSocket বসবে।
  MessageSource? _source;
  PollingMessageSource? get polling => _source is PollingMessageSource
      ? _source as PollingMessageSource
      : null;

  ChatProvider({required this.prefs, ChatDao? dao, ChatService Function()? serviceFactory})
      : dao = dao ?? ChatDao.instance,
        _serviceFactory = serviceFactory {
    // P৫ টগল প্রিফারেন্স থেকে ধরা (ডিফল্ট চালু — ব্যাখ্যা getter-এ)
    _keepAlive = prefs.getBool(kKeepAlivePref) ?? true;
  }

  /// টেস্ট-সিম: নেটওয়ার্ক ছাড়াই `clearAllChats`/`refresh`-এর ক্রম মাপতে।
  final ChatService Function()? _serviceFactory;

  List<ChatConversation> get conversations => _conversations;
  List<ChatContact> get contacts => _contacts;

  /// অংশগ্রহণকারী (`users` অ্যাকাউন্ট) — ১-to-১/গ্রুপ খোলার পাতার জন্য।
  List<ChatContact> _contacts = const [];
  Future<List<ChatContact>> loadContacts() async {
    if (!_settings.isLoggedIn) {
      lastError = 'লগইন প্রয়োজন — সেটিংস → সার্ভার সিঙ্ক';
      notifyListeners();
      return const [];
    }
    try {
      _contacts = await _service().listContacts();
      lastError = null;
    } on SyncApiException catch (e) {
      lastError = e.message;
    }
    notifyListeners();
    return _contacts;
  }
  String get meId => _meId;
  bool get loadingList => _loadingList;
  bool get busy => _busy;

  /// সেশন চালু কি না (টোকেন+ইমেইল দুটোই থাকলে) — ব্যাকগ্রাউন্ড কিপ-অ্যালাইভ
  /// এই মানের ওপরই সিদ্ধান্ত নেয় (লগ-আউটে service থামাতে)।
  bool get loggedIn => _settings.isLoggedIn;

  // ---- P৫: ব্যাকগ্রাউন্ড কল/বার্তা (নেটিভ foreground service-র টগল) ----------
  //
  /// "অ্যাপ পেছনে থাকলেও কল/বার্তা ধরবে" — প্রিফারে `callKeepAlive`।
  ///
  /// **ডিফল্ট চালু**: ফিল্ড-অভিযোগই ছিল "কল আসে না"; বিনিময়ে নোটিফিকেশন-
  /// শেডে একটি শব্দহীন ongoing ব্যাজ থাকে, যেটি এখান থেকেই বন্ধ করা যায়।
  bool get keepAliveInBackground => _keepAlive;
  bool _keepAlive = true;

  /// টগল পাল্টানো — লিসনার (CallHost) শুনিয়ে service চালু/থামায়।
  Future<void> setKeepAliveInBackground(bool on) async {
    if (_keepAlive == on) return;
    _keepAlive = on;
    await prefs.setBool(kKeepAlivePref, on);
    notifyListeners();
  }

  static const String kKeepAlivePref = 'callKeepAlive';
  int get totalUnread =>
      _conversations.fold(0, (sum, c) => sum + (c.unread > 0 ? c.unread : 0));

  SyncSettings get _settings => SyncSettings.load(prefs);

  ChatService _service() =>
      _serviceFactory?.call() ??
      (ChatService(settings: _settings, dao: dao)..reconfigure());

  /// স্ক্রিন প্রথম খোলা হলে: লোকাল তালিকা সঙ্গে সঙ্গে, তারপর নেট থেকে হালনাগাদ।
  Future<void> ensureLoaded({bool startPolling = true}) async {
    _conversations = await dao.loadConversations();
    _meId = await dao.meId();
    _conversations = _sorted(_conversations);
    notifyListeners();
    await refresh();
    if (startPolling && _source == null && _settings.isLoggedIn) {
      await _startTransport();
    }
  }

  /// **হোম-স্ক্রিনের আনরেড-ব্যাজ** — শুধু লোকাল DB থেকে তালিকা পড়ে, কোনো
  /// নেটওয়ার্ক-কল বা পোলিং শুরু করে না। শেষ-জানা আনরেড-সংখ্যাই দেখায়;
  /// চ্যাট স্ক্রিন খুললে/রিয়েলটাইম ইভেন্টে আগের মতোই হালনাগাদ হয়।
  Future<void> refreshUnreadLocal() async {
    try {
      _conversations = _sorted(await dao.loadConversations());
      _meId = await dao.meId();
    } catch (e) {
      debugPrint('refreshUnreadLocal: $e');
      return;
    }
    notifyListeners();
  }

  /// **Pusher আগে (লাইভ HTTPS), তারপর ws, পোলিং ফলব্যাক** (PLAN §৪.৫ + Pusher মাইগ্রেশন):
  ///  1. সার্ভার URL যদি `https://` হয় → Pusher মোড চেষ্টা (শেয়ার্ড হোস্টিং)
  ///  2. অন্যথায় → ws মোড (LAN)
  ///  3. উভয়ই ব্যর্থ → পোলিং ফলব্যাক
  Future<void> _startTransport() async {
    final s = _settings;
    if (s.token.isEmpty) {
      await _startPolling();
      return;
    }

    // ── Pusher মোড: HTTPS সার্ভারে Pusher credentials থাকলে ──────────────
    // `SyncSettings.pusherKey` ও `SyncSettings.pusherCluster` সার্ভার থেকে
    // আসে — `api/ping.php`-এ এই তথ্য যোগ করা হবে। এখন hardcoded fallback।
    // লাইভ সার্ভার চেনার নিয়ম: https + জানা হোস্ট।
    final isLiveServer = s.serverUrl.startsWith('https://');
    if (isLiveServer) {
      await _startPusher(s);
      return;
    }

    // ── ws মোড: LAN/HTTP সার্ভারে ──────────────────────────────────────────
    final url = WebSocketMessageSource.urlForServer(s.serverUrl,
        secure: s.serverUrl.startsWith('https://'));
    if (url.isEmpty) {
      await _startPolling();
      return;
    }
    final ws = WebSocketMessageSource(
        url: url,
        token: s.token,
        context: url.startsWith('wss://') ? LanTls.context : null);
    ws.onTick(_tick);
    ws.onTyping((conv, from) => noteTyping(conv, from));
    ws.myUserId = _meId;
    ws.onSignal(_dispatchSignal);
    ws.onRead((_, __) {
      if (!_loadingList) refresh();
    });
    ws.onMessageChanged((conv, seq, what) {
      if (conv.isEmpty || seq < 1) return;
      unawaited(_applyRemoteChange(conv, seq, what));
    });
    ws.onPresence(applyRealtimePresence);
    ws.onUnavailable(() {
      _degraded = true;
      _source = null;
      ws.stop();
      _startPolling();
      notifyListeners();
    });
    await ws.start();
    _source = ws;
    _transportLabel = ws.transportLabel;
    notifyListeners();
  }

  /// Pusher ট্রান্সপোর্ট শুরু — লাইভ সার্ভারের জন্য।
  Future<void> _startPusher(SyncSettings s) async {
    // Pusher credentials — লাইভ deployে এই মান hardcoded।
    // ভবিষ্যতে api/ping.php-এ এনে dynamic করা যাবে।
    const pusherKey     = '959cbba5e3902e92f00e';
    const pusherCluster = 'ap1';

    final pusher = PusherMessageSource(
      serverUrl: s.serverUrl,
      token: s.token,
      pusherKey: pusherKey,
      pusherCluster: pusherCluster,
    );
    pusher.onTick(_tick);
    pusher.onTyping((conv, from) => noteTyping(conv, from));
    pusher.onRead((_, __) {
      if (!_loadingList) refresh();
    });
    pusher.onMessageChanged((conv, seq, what) {
      if (conv.isEmpty || seq < 1) return;
      unawaited(_applyRemoteChange(conv, seq, what));
    });
    pusher.onUnavailable(() {
      _degraded = true;
      _source = null;
      pusher.stop();
      _startPolling();
      notifyListeners();
    });

    // CONNECTED হলে লেবেল আপডেট করি এবং চ্যানেলে সাবস্ক্রাইব করি
    pusher.onConnected(() {
      _transportLabel = pusher.transportLabel; // 'Pusher লাইভ ⚡'
      _subscribePusherChannels(pusher);
      unawaited(_service().touch());
      notifyListeners();
    });

    await pusher.start();
    _source = pusher;
    _transportLabel = pusher.transportLabel; // এখন 'Pusher সংযোগ হচ্ছে…' — CONNECTED-এ আপডেট হবে
    _startHeartbeat();
    notifyListeners();

    // CONNECTED-এর আগে subscribe করা হয় না — onConnected callback-এ হবে
  }

  /// বিদ্যমান ও নতুন কথোপকথনের Pusher চ্যানেলে সাবস্ক্রাইব।
  void _subscribePusherChannels(PusherMessageSource src) {
    for (final c in _conversations) {
      src.subscribeConversation(c.id);
    }
  }

  Future<void> _startPolling() async {
    final src = PollingMessageSource();
    src.onTick(_tick);
    await src.start();
    _source = src;
    _transportLabel = src.transportLabel;
  }

  /// রিয়েলটাইম সংযোগ বন্ধ থাকলে (যেমন অ্যাপ ফোরগ্রাউন্ডে ফিরে) আবার চেষ্টা।
  Future<void> retryRealtime() async {
    if (_source != null && _source!.connected) return;
    final old = _source;
    _source = null;
    await old?.stop();   // পুরোনো পোলিং টাইমারও বন্ধ — নাহলে দুইটিই চলতে থাকে
    _degraded = false;
    if (_settings.isLoggedIn) await _startTransport();
    notifyListeners();
  }

  /// প্রতিপক্ষ কেউ অনলাইন? — ws presence থাকলে সেটাই, না থাকলে সার্ভার-আনুমানিক
  bool anyPeerOnline(ChatConversation c) {
    final ids = c.peers.where((p) => !p.isMe).map((p) => p.id).toSet();
    if (_onlineIds.isNotEmpty) return ids.any(_onlineIds.contains);
    return c.online.any(ids.contains);
  }

  /// নির্দিষ্ট ইউজার অনলাইন? (ws প্রথমে, নইলে সেই conv-এর সার্ভার-আনুমানিক)
  bool peerOnline(String userId, ChatConversation? c) {
    if (_onlineIds.isNotEmpty) return _onlineIds.contains(userId);
    return c?.online.contains(userId) ?? false;
  }

  final List<void Function(Map<dynamic, dynamic>)> _signalHandlers = [];

  /// CallService এই হুকারে কল-সিগন্যাল পায় (UI-স্তরে provider-জোড়া বাঁধা)।
  void addSignalHandler(void Function(Map<dynamic, dynamic>) h) {
    if (!_signalHandlers.contains(h)) _signalHandlers.add(h);
  }

  void removeSignalHandler(void Function(Map<dynamic, dynamic>) h) =>
      _signalHandlers.remove(h);

  void _dispatchSignal(Map<dynamic, dynamic> m) {
    for (final h in _signalHandlers.toList()) {
      h(m);
    }
  }

  /// টেস্ট-সীম: ws-এর `signal` ফ্রেমের জায়গা — `test/call_host_test.dart`
  /// প্রমাণ করে যে CallScreen না-খোলা অবস্থাতেই রিং CallService-তে পৌঁছায়।
  void emitSignalForTest(Map<dynamic, dynamic> m) => _dispatchSignal(m);

  /// টেস্ট-সীম: `refresh()` সার্ভার-ডাক ছাড়াই নিজের পরিচয় বসানো
  /// (CallHost সেটি CallService-তে ঢালায় কি না মাপার জন্য)।
  void setMeIdForTest(String id) {
    _meId = id;
    notifyListeners();
  }

  /// টেস্ট-সীম: ট্রান্সপোর্ট হিসেবে পুলিং-সোর্স বসানো (#৮৯) — CallHost বেকার
  /// অবস্থায় সিগন্যাল-টান চালু করে কি না মাপার জন্য; টাইমার চালানো হয় না।
  void attachPollingForTest(PollingMessageSource src) {
    _source = src;
    notifyListeners();
  }

  /// টেস্ট-সীম: ট্রান্সপোর্ট খুলে দেওয়া (ws-তে ফেরার ভাব) — টান থামে কি না
  /// দেখার জন্য।
  void detachTransportForTest() {
    _source = null;
    notifyListeners();
  }

  /// বর্তমান ট্রান্সপোর্ট (কল সিগন্যালিং এখান দিয়েই যায়)
  MessageSource? get source => _source;

  void sendTyping(String convId) => _source?.send({'type': 'typing', 'conv': convId});

  /// ws সার্ভারের presence-স্ন্যাপশট — UI-তে সবুজ চিহ্ন এখান থেকেই আসে।
  void applyRealtimePresence(List<String> ids) {
    _onlineIds = ids.toSet();
    _degraded = false;
    notifyListeners();
  }

  /// "কে লিখছেন" নোট (নিজের বার্তা উপেক্ষা)। [at] টেস্ট/ডিবাগের জন্য।
  void noteTyping(String convId, String fromUserId, {DateTime? at}) {
    if (convId.isEmpty || fromUserId.isEmpty || fromUserId == _meId) return;
    _typing[convId] = at ?? DateTime.now();
    _typingBy[convId] = fromUserId;
    notifyListeners();
  }

  /// এই কথোপকথনে কেউ এখন লিখছেন? (৩ সেকেন্ডের বেশি পুরোনো সংকেত ধরা হয় না)
  String? typingIn(String convId) {
    final at = _typing[convId];
    if (at == null) return null;
    if (DateTime.now().difference(at) > const Duration(seconds: 3)) {
      _typing.remove(convId);
      return null;
    }
    return _typingBy[convId];
  }

  final Map<String, String> _typingBy = {};

  /// লাইভ হোস্টিংয়ে ব্যবহারকারীকে সক্রিয়/অনলাইন রাখা ও স্ট্যাটাস রিফ্রেশ করার টাইমার
  Timer? _heartbeatTimer;

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 40), (_) async {
      if (!_settings.isLoggedIn) return;
      await _service().touch();
      if (!_loadingList) await refresh();
    });
  }

  void _stopHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  Future<void> stopPolling() async {
    _stopHeartbeat();
    await _source?.stop();
    _source = null;
  }

  /// টাইমার/ ws-ইভেন্টের শেয়ার্ড কাজ: নতুন বার্তা + কিউ ফ্লাশ (নীরব)।
  Future<void> _tick() async {
    if (_busy) return;
    _busy = true; // দুটি টিক একসাথে চললে কার্সার দৌড়ে যেত
    try {
      final incoming = await _service().sync();
      if (incoming.isNotEmpty) {
        _messageVersion++;
        raiseAlerts(incoming);   // লাইভ অ্যালার্ট: ব্যানার + শব্দ/ভাইব্রেশন
        final touched = incoming.map((m) => m.convId).toSet();
        final open = openConvId;
        // খোলা থ্রেডে বার্তা এলে সঙ্গে সঙ্গে দেখানো + পড়া হিসেবে চিহ্নিত
        // (ফিল্ড-ফিডব্যাক: স্ক্রিন খোলা থাকলে নতুন বার্তা আসেনি বলে মনে হতো)
        if (open != null && touched.contains(open)) {
          final list = await dao.loadMessages(open);
          _threads[open] = list;
          var maxSeq = 0;
          for (final m in list) {
            if (m.serverSeq > maxSeq) maxSeq = m.serverSeq;
          }
          final c = conversationOf(open);
          if (maxSeq > 0 && (c == null || c.readSeq < maxSeq)) {
            await _service().markRead(open, maxSeq);
          }
        }
      }
      _conversations = _sorted(await dao.loadConversations());
      for (final id in _threads.keys.toList()) {
        if (id != openConvId) _threads[id] = await dao.loadMessages(id);
      }
      notifyListeners();
    } on SyncApiException catch (e) {
      lastError = e.message;
      notifyListeners();
    } catch (e) {
      debugPrint('chat tick failed: $e');
    } finally {
      _busy = false;
    }
  }

  /// কোন কথোপকথন স্ক্রিনে খোলা — খোলা থাকা অবস্থায় নতুন বার্তা live দেখানো
  /// এবং unread বাড়াতে না থাকার জন্য। স্ক্রিন initState/dispose-এ সেট করে।
  String? openConvId;
  int _messageVersion = 0;

  /// খোলা থ্রেডের বার্তা live দেখানোর কাউন্ট (স্ক্রিন এটি দেখে রিলোড করে)
  int get messageVersion => _messageVersion;

  // ------------------------------------------------------- লাইভ অ্যালার্ট
  /// সবচেয়ে নতুন অ্যালার্ট (খালি = দেখানোর কিছু নেই)। ব্যানার এটিই পড়ে।
  ChatAlert? get alert => _alert;

  /// প্রতি নতুন অ্যালার্টে বাড়ে — ব্যানার একই বার্তা বারবার না দেখাতে এটি মিলিয়ে দেখে
  int get alertVersion => _alertVersion;
  ChatAlert? _alert;
  int _alertVersion = 0;
  DateTime? _mergeUntil;

  void dismissAlert() {
    _alert = null;
    notifyListeners();
  }

  /// নতুন বার্তা এসেছে — এমনগুলো যা **নিজের পাঠানো নয়, মোছা/সিস্টেম নয়, আর
  /// যে-কথোপকথন এখন খোলা** (সেটিতে ব্যানারের দরকার নেই — স্ক্রিনেই দেখা যায়)।
  /// ২ সেকেন্ডের জানালার ভেতরের একই কথোপকথনের বার্তা একটি অ্যালার্টে মিশে যায়।
  @visibleForTesting
  void raiseAlerts(List<ChatMessage> incoming) {
    final open = openConvId;
    final fresh = incoming.where((m) =>
        !m.deleted &&
        !m.pending &&
        m.kind != 'system' &&
        !m.isMineBy(_meId) &&
        m.convId.isNotEmpty &&
        m.convId != open).toList();
    if (fresh.isEmpty) return;
    final last = fresh.last; // sync() seq-ক্রমে ফেরায়
    final conv = conversationOf(last.convId);
    final author = last.authorName.isNotEmpty
        ? last.authorName
        : authorName(last.convId, last.authorId);
    final title = conv != null && conv.displayName.isNotEmpty
        ? conv.displayName
        : (author.isEmpty ? 'নতুন বার্তা' : author);
    // ফাইল-বার্তায় `body` ক্যাপশন (খালি হতেই পারে) — নাহলে নামই দেখানো হয়
    final text = last.body.trim();
    final body = text.isNotEmpty
        ? text
        : (last.attachment != null
            ? '📎 ${last.attachment!.name}'
            : '(সংযুক্তি)');
    final sameBurst = _alert != null &&
        _mergeUntil != null &&
        DateTime.now().isBefore(_mergeUntil!) &&
        _alert!.convId == last.convId;
    _mergeUntil = DateTime.now().add(const Duration(seconds: 2));
    _alert = ChatAlert(
      convId: last.convId,
      title: title,
      author: author,
      body: body,
      count: sameBurst ? _alert!.count + 1 : 1,
      at: DateTime.now(),
    );
    _alertVersion++;
    notifyListeners();
    if (!sameBurst) {
      // বার্স্টে একবারই শব্দ/ভাইব্রেশন — নাহলে প্রতি বার্তায় ঝাঁকুনি (ফিডব্যাক)
      AlertHelper.notifyMessage(id: last.convId, title: title, body: _alert!.preview)
          .then((shown) {
        if (shown) return;
        AlertHelper.vibrate();   // নোটিফিকেশন বন্ধ/অ-অনুমতি: অন্তত স্পন্দন
      });
    }
  }

  /// বার্তা-পাতা খোলার সঙ্গে সঙ্গে একবারই নোটিফিকেশন-অনুমতি চাওয়া (না চাওয়া
  /// পর্যন্ত Android 13+-এ কোনো শব্দই হবে না)।
  Future<void> ensureAlertPermission() async {
    if (prefs.getBool('chatAlertAsked') == true) return;
    if (await AlertHelper.notificationsAllowed()) return;
    await prefs.setBool('chatAlertAsked', true);
    await AlertHelper.requestNotifications();
  }

  /// অ্যালার্ট/নোটিফিকেশন থেকে ট্যাপ করলে: লোকাল তালিকায় না-থাকলে একবার
  /// সার্ভার থেকে টেনে কথোপকথনটি বের করে আনে।
  Future<ChatConversation?> ensureConversation(String convId) async {
    final local = conversationOf(convId);
    if (local != null) return local;
    await refresh();
    return conversationOf(convId);
  }

  void markOpen(String? convId) {
    openConvId = convId;
    if (convId != null) _threads.putIfAbsent(convId, () => const []);
  }

  Future<void> refresh() async {
    if (!_settings.isLoggedIn) return;
    // ফিল্ড-ফিডব্যাক (২০২৬-১১-০২): রিয়েলটাইম সার্ভার পরে চালু হলেও অ্যাপ
    // চিরকাল পোলিংয়ে আটকে থাকত — এখন প্রতি রিফ্রেশেই সংযোগ আবার চেষ্টা হয়
    if (_degraded) await retryRealtime();
    _loadingList = true;
    lastError = null;
    notifyListeners();
    final svc = _service();
    try {
      _conversations = _sorted(await svc.loadConversations());
      _meId = svc.meId;
      if (_meId.isEmpty) _meId = await dao.meId();
      await svc.sync();
      // অন্য ডিভাইস/প্যানেল থেকে ক্লিয়ার হলে লোকাল হিস্টোরি এখানেই সাফ —
      // খোলা থ্রেডও সঙ্গে সঙ্গে রিফ্রেশ করি (কার্সর পুরোনো সারি আনে না)।
      if (svc.lastPrunedCount > 0) {
        final open = openConvId;
        if (open != null) _threads[open] = const [];
        _messageVersion++;
      }
      final convs2 = await dao.loadConversations();
      if (convs2.isNotEmpty) _conversations = _sorted(convs2);
      lastError = null;
      // Pusher মোডে নতুন কথোপকথনের চ্যানেলে সাবস্ক্রাইব করি
      if (_source is PusherMessageSource) {
        _subscribePusherChannels(_source as PusherMessageSource);
      }
    } on SyncApiException catch (e) {
      lastError = e.isAuth ? 'সেশন শেষ — আবার লগইন করুন' : e.message;
    } finally {
      _loadingList = false;
      _busy = false;
      notifyListeners();
    }
  }

  Future<List<ChatMessage>> messagesOf(String convId) async {
    final list = _threads[convId] ?? await dao.loadMessages(convId);
    _threads[convId] = list;
    return list;
  }

  /// থ্রেড-স্ক্রিনের লোড — **ক্যাশে না দেখে সর্বদা DAO থেকে পড়ে**।
  ///
  /// কেন আলাদা: `markOpen()` ক্যাশে `const []` বসিয়ে দেয় (যাতে অ্যালার্ট/টাইমার
  /// খালি তালিকায় ভাঙে না)। `messagesOf()` ক্যাশে-প্রিয়, তাই সেই মুহূর্তে
  /// স্ক্রিন ডিবাগে "এখনো কোনো বার্তা নেই" দেখাতে পারে — প্রোডাকশনে তালিকা-থেকে
  /// ঢোকার আগে `openConversation()` ক্যাশ ভরে দেয় বলে এটি ধরা পড়েনি (মাপা:
  /// `test/thread_recall_test.dart`-এ সরাসরি স্ক্রিন পাম্প করলে ৩টি সারি থাকা
  /// সত্ত্বেও ০ দেখাত)। লোকাল SQLite-র একটি ইনডেক্স-কুয়েরি — প্রতি পরিবর্তনে সস্তা।
  Future<List<ChatMessage>> reloadMessages(String convId) async {
    final list = await dao.loadMessages(convId);
    _threads[convId] = list;
    return list;
  }

  /// লোকাল সার্চ (ধাপ ৩c) — বার্তার ভেতরে `LIKE`; সব ফোনে-copy করা ডেটাতেই,
  /// তাই নেটওয়ার্ক ছাড়াও চলে। খালি কোয়েরিতে খালি ফেরত।
  Future<List<ChatMessage>> search(String query) async =>
      dao.searchMessages(query, limit: 50);

  /// সার্চ-ফলাফলে দেখানোর কথোপকথনের নাম (থ্রেডে ঢোকার আগেই প্রস্তুত থাকে)
  String titleOf(String convId) =>
      conversationOf(convId)?.displayName ?? 'কথোপকথন';

  ChatConversation? conversationOf(String convId) {
    for (final c in _conversations) {
      if (c.id == convId) return c;
    }
    return null;
  }

  /// বার্তা পাঠানো — লোকালে সঙ্গে সঙ্গে দেখা যায় (pending), ব্যর্থ হলে
  /// সারিতে `send_error` থাকে তাই "আবার পাঠান" দেখানো যায়।
  Future<void> send(String convId, String text) async {
    if (text.trim().isEmpty) return;
    final svc = _service();
    _busy = true;
    lastError = null;
    try {
      final draft = await svc.draft(convId, text,
          // "উত্তর দিন" বাছাই থাকলে সেটি সংশ্লিষ্ট-বার্তার seq-এর সঙ্গে যায়
          replyTo: replyTo == null ? null : '${replyTo!.serverSeq}');
      replyTo = null;                      // একবারই প্রয়োগ হয়
      // পাঠানোর আগেই তালিকায় বসাও — সার্ভার ব্যর্থ হলেও ব্যবহারকারী দেখবেন
      _threads[convId] = [...?_threads[convId], draft];
      notifyListeners();
      final sent = await svc.deliver(draft);
      if (sent == null) {
        lastError = 'বার্তা পাঠানো যায়নি — ইন্টারনেট/সার্ভার দেখুন';
      }
    } on SyncApiException catch (e) {
      lastError = e.message;
    } finally {
      _busy = false;
      _threads[convId] = await dao.loadMessages(convId);
      _conversations = _sorted(await dao.loadConversations());
      notifyListeners();
    }
  }

  /// ফাইল-বার্তা (P৭) — বেছে নেওয়া ফাইল লোকালে খসড়া হয়, তারপর টুকরো-টুকরো
  /// আপলোদ + `file_send.php`। [onProgress]-এর মাধ্যমে প্রতি টুকরোর পর
  /// `_uploads`-এ ০..১ বসে → থ্রেড-স্ক্রিন প্রগ্রেস-বার দেখায়।
  Future<void> sendFile(String convId, String localPath,
      {String? caption}) async {
    final svc = _service();
    ChatMessage? draft;
    _busy = true;
    lastError = null;
    try {
      draft = await svc.draftFile(convId, localPath, caption: caption);
      _uploads[draft.clientId] = 0;
      _threads[convId] = [...?_threads[convId], draft];
      notifyListeners();
      final sent = await svc.deliverFile(draft, onProgress: (m) {
        _uploads[m.clientId] = m.attachment?.progress ?? 0;
        notifyListeners();
      });
      if (sent == null) {
        lastError = 'ফাইল পাঠানো যায়নি — ইন্টারনেট/সার্ভার দেখুন';
      }
    } on SyncApiException catch (e) {
      lastError = e.message;
    } finally {
      if (draft != null) _uploads.remove(draft.clientId);
      _busy = false;
      _threads[convId] = await dao.loadMessages(convId);
      _conversations = _sorted(await dao.loadConversations());
      notifyListeners();
    }
  }

  /// চলমান আপলোদের অগ্রগতি (clientId → ০..১; শেষ হলে ০)।
  double uploadProgressOf(String clientId) => _uploads[clientId] ?? 0;
  final Map<String, double> _uploads = {};

  /// সংযুক্তি ফোনে নামিয়ে সিস্টেম ভিউয়ারে খোলে (গ্যালারি/PDF অ্যাপ)।
  ///
  /// আগে-নেওয়া ফাইল [ChatAttachment.localPath]-এ লেখা থাকলে ডাউনলোড নয়,
  /// সরাসরি খোলে। ব্যর্থতার কারণ ইনলাইন-বার্তায় ([lastError]) দেখানো হয়।
  Future<void> openAttachment(ChatMessage msg) async {
    final att = msg.attachment;
    if (att == null || att.id.isEmpty) return;
    lastError = null;
    try {
      var path = att.localPath;
      if (path.isEmpty || !await File(path).exists()) {
        final dir = await _chatFilesDir();
        _downloads[msg.clientId] = 0;
        notifyListeners();
        path = await _service().downloadFile(msg, dir, onProgress: (p) {
          _downloads[msg.clientId] = p;
          notifyListeners();
        });
        _threads[msg.convId] = await dao.loadMessages(msg.convId);
      }
      _downloads.remove(msg.clientId);
      notifyListeners();
      final ok = await GallerySaver.viewFile(path: path, mime: att.mime);
      if (!ok) lastError = 'ফাইলটি খোলা যায়নি: $path';
    } on SyncApiException catch (e) {
      _downloads.remove(msg.clientId);
      lastError = e.message;
    } finally {
      notifyListeners();
    }
  }

  /// নামানো ফাইলের ফোল্ডার: `<app docs>/chat_files`
  /// (লগআউটে `clearDownloadedFiles()` এখানকার কপিগুলো মোছে)।
  Future<String> _chatFilesDir() async {
    final base = await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/chat_files');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir.path;
  }

  /// লগআউটের সময় ডাউনলোড-করা ফাইলের **লোকাল কপি** মোছে — স্কুলের শেয়ার-
  /// করা ট্যাবলেটে পরের ব্যবহারকারী আগের মানুষের ছবি/PDF পাচ্ছে না।
  ///
  /// ইচ্ছাকৃতভাবেই SQLite-র বার্তা/মেটাডেটা থাকে (অফলাইন পড়ার অঙ্গীকার ভাঙে
  /// না), আর অ্যাকাউন্ট-বদলে ফের ঢুকে বাবল ট্যাপ করলে `openAttachment`-এর
  /// `exists()` চেক থেকে ফাইল **আবার নেমে আসে** (সার্ভারে `ready`-অবস্থায় আছে)।
  /// ফেরত: মোছা ফাইলের সংখ্যা (লজিক `FileTransfer.purgeFiles`-এ — টেস্টকৃত)।
  Future<int> clearDownloadedFiles() async =>
      await FileTransfer.purgeFiles(await _chatFilesDir());

  /// ফাইল নামানোর অগ্রগতি (clientId → ০..১)।
  double downloadProgressOf(String clientId) => _downloads[clientId] ?? 0;
  final Map<String, double> _downloads = {};

  /// ব্যর্থ বার্তা আবার পাঠানো — একই `client_msg_id`, তাই সার্ভার-ডুপ হয় না।
  Future<void> retry(ChatMessage msg) async {
    _busy = true;
    lastError = null;
    // স্বয়ংক্রিয় ব্যাকঅফ ভেঙে এখনই চেষ্টা (ব্যবহারকারী নিজে চেপেছেন)
    await dao.retryNow(msg.clientId);
    notifyListeners();
    try {
      final sent = await _service().deliver(msg);
      if (sent == null) lastError = 'আবারও পাঠানো যায়নি';
    } on SyncApiException catch (e) {
      lastError = e.message;
    } finally {
      _busy = false;
      _threads[msg.convId] = await dao.loadMessages(msg.convId);
      notifyListeners();
    }
  }

  // -------------------------------------------------------------------------
  // বার্তা-কন্ট্রোল (ধাপ ৩) — সংশোধন · রি-কল · শুধু এই ফোনে লুকানো · কিউ-বাতিল
  // সিদ্ধান্ত সার্ভারেই (নিজের-বার্তা/জানালা/N-১৩); এখানে শুধু অনুরোধ + ফল
  // -------------------------------------------------------------------------

  /// ws-নোটিশ (`message:edited`/`message:deleted`) → লক্ষ্য-পুল → থ্রেড/তালিকা
  /// তাজা। পুল ব্যর্থ হলেও (নেট নেই) লোকাল কপি আগের অবস্থায়ই থাকে — পরের
  /// সিঙ্কে ঠিক হয়ে যাবে (pull Changed-ই truth)।
  Future<void> _applyRemoteChange(String conv, int seq, String what) async {
    await _service().pullChanged(conv, [seq]);
    if (_threads.containsKey(conv)) {
      _threads[conv] = await dao.loadMessages(conv);
    }
    _conversations = _sorted(await dao.loadConversations());
    notifyListeners();
  }

  /// বার্তা সংশোধন। ব্যর্থ হলে কারণ [lastError]-এ (সার্ভার-কোড অনুবাদসহ)।
  Future<bool> editMessage(String convId, int seq, String body) =>
      _control(() => _service().editMessage(convId, seq, body), convId);

  /// সবার-থেকে ফিরিয়ে নেওয়া (২ মিনিটের ভেতরে)।
  Future<bool> recallMessage(String convId, int seq) =>
      _control(() => _service().recallMessage(convId, seq), convId);

  /// শুধু এই ফোন থেকে লুকানো (সার্ভারে/ওপাশের ফোনে কিছুই বদলায় না)।
  Future<bool> hideForMe(String convId, int seq) =>
      _control(() => _service().hideForMe(convId, seq), convId);

  /// চ্যাটের সব বার্তা ক্লিয়ার করা ('mine' = নিজের জন্য, 'everyone' = সবার জন্য)
  Future<bool> clearChat(String convId, {String mode = 'mine'}) async {
    _busy = true;
    lastError = null;
    notifyListeners();
    var ok = false;
    try {
      ok = await _service().clearConversation(convId, mode: mode);
      // **মূল বাগ (ফিল্ড: «চ্যাট ক্লিয়ার হয় না»)**: সার্ভার শুধু
      // `visible_from_seq` এগিয়ে দিত, কিন্তু এই ফোনের SQLite-এ পুরোনো সারি
      // থেকে যেত — থ্রেড-স্ক্রিন DAO থেকেই পড়ে, তাই ক্লিয়ারের পরেও সব বার্তা
      // ফিরে আসত। এখন সফল ক্লিয়ারে লোকাল কপিও মুছি।
      if (ok) await dao.clearConversation(convId);
      if (!ok) lastError = 'চ্যাট ক্লিয়ার করা যায়নি';
    } on SyncApiException catch (e) {
      lastError = e.message;
    } finally {
      _threads[convId] = const [];
      _conversations = _sorted(await dao.loadConversations());
      _messageVersion++;
      _busy = false;
      notifyListeners();
    }
    return ok;
  }

  /// সম্পূর্ণ কথোপকথন মুছে ফেলা
  /// **সব কথোপকথনের ইতিহাস ক্লিয়ার** (প্রতিটির জন্য «নিজের» মোড)।
  ///
  /// চ্যাট-তালিকার ⋮ মেনু থেকে ডাকা হয়। প্রতিটি কথোপকথন আলাদা সার্ভার-কল,
  /// তাই একটির ব্যর্থতা বাকিগুলোকে থামায় না; শেষে সফল-সংখ্যা ফেরে।
  ///
  /// [removeConversations] = true হলে ১-to-১ কথোপকথনগুলো **তালিকা থেকেও**
  /// সরানো হয় (`conversation_delete.php` → নিজের `left_at`; বার্তা সার্ভারে
  /// হাইড)। গ্রুপ অক্ষত থাকে — শুধু বার্তা ক্লিয়ার হয়, যেন ভুলে গ্রুপ-সদস্যতা
  /// না ভাঙে। পুরোনো ইউজার/নাম তালিকায় পড়ে থাকার অভিযোগের সমাধান এটি।
  Future<int> clearAllChats({bool removeConversations = false}) async {
    final convs = _conversations.toList(growable: false);
    var done = 0;
    for (final c in convs) {
      final ok = removeConversations && !c.isGroup
          ? await deleteConversation(c.id)
          : await clearChat(c.id, mode: 'mine');
      if (ok) done++;
    }
    return done;
  }

  Future<bool> deleteConversation(String convId, {bool purge = false}) async {
    _busy = true;
    lastError = null;
    notifyListeners();
    var ok = false;
    try {
      ok = await _service().deleteConversation(convId, purge: purge);
      if (!ok) lastError = 'কথোপকথন মোছা যায়নি';
    } on SyncApiException catch (e) {
      lastError = e.message;
    } finally {
      _threads.remove(convId);
      _conversations = _conversations.where((c) => c.id != convId).toList();
      _messageVersion++;
      _busy = false;
      notifyListeners();
    }
    return ok;
  }

  Future<bool> _control(Future<bool> Function() call, String convId) async {
    _busy = true;
    lastError = null;
    notifyListeners();
    var ok = false;
    try {
      ok = await call();
      if (!ok) lastError = 'সার্ভার এটি মানতে করেনি (সময় পার? নিজের বার্তা?)';
    } on SyncApiException catch (e) {
      lastError = e.message;
    } finally {
      if (_threads.containsKey(convId)) {
        _threads[convId] = await dao.loadMessages(convId);
      }
      _conversations = _sorted(await dao.loadConversations());
      _busy = false;
      notifyListeners();
    }
    return ok;
  }

  /// এখনো পাঠানো-হয়নি এমন কিউ-সারি বাতিল (সার্ভারে কিছু যায়নি)।
  Future<void> cancelQueued(ChatMessage msg) async {
    await dao.discardQueued(msg.clientId);
    if (_threads.containsKey(msg.convId)) {
      _threads[msg.convId] = await dao.loadMessages(msg.convId);
    }
    notifyListeners();
  }

  /// "উত্তর দিন" বাছাই (থ্রেডের কম্পোজারের ওপর চিপ দেখায়)।
  ChatMessage? replyTo;
  void setReplyTo(ChatMessage? m) {
    replyTo = m;
    notifyListeners();
  }

  Future<void> openConversation(String convId) async {
    _threads[convId] = await dao.loadMessages(convId);
    final c = conversationOf(convId);
    if (c != null && c.lastSeq > c.readSeq) {
      await _service().markRead(convId, c.lastSeq);
      _conversations = _sorted(await dao.loadConversations());
    }
    notifyListeners();
  }

  /// ১-to-১ কথোপকথন খোলে (তালিকায় না থাকলেও) — শিক্ষক-তালিকা/রিপোর্ট থেকে।
  Future<ChatConversation?> openDirect(String peerUserId) async {
    final conv = await _service().openDirect(peerUserId);
    if (conv != null) {
      if (_source is PusherMessageSource) {
        (_source as PusherMessageSource).subscribeConversation(conv.id);
      }
      _conversations = _sorted(await dao.loadConversations());
      notifyListeners();
    }
    return conv;
  }

  Future<ChatConversation?> createGroup(String title, List<String> memberIds) async {
    lastError = null;
    try {
      final conv = await _service().createGroup(title, memberIds);
      if (conv != null) {
        if (_source is PusherMessageSource) {
          (_source as PusherMessageSource).subscribeConversation(conv.id);
        }
        _conversations = _sorted(await dao.loadConversations());
        notifyListeners();
      }
      return conv;
    } on SyncApiException catch (e) {
      lastError = e.message;
      notifyListeners();
      return null;
    }
  }

  Future<void> groupAction(String convId, String action, String userId) async {
    try {
      await _service().groupAction(convId, action, userId);
      _conversations = _sorted(await dao.loadConversations());
    } on SyncApiException catch (e) {
      lastError = e.message;
    }
    notifyListeners();
  }

  /// প্রেরকের দেখানো নাম (বার্তায় নাম আসে না — কথোপকথনের সদস্য-তালিকা থেকে)।
  String authorName(String convId, String authorId) {
    if (authorId.isNotEmpty && authorId == _meId) return 'আপনি';
    final c = conversationOf(convId);
    for (final p in c?.peers ?? const <ChatPeer>[]) {
      if (p.id == authorId) return p.name;
    }
    return authorId.isEmpty ? 'সিস্টেম' : 'অজ্ঞাত';
  }

  static List<ChatConversation> _sorted(List<ChatConversation> l) {
    final copy = [...l];
    copy.sort((a, b) {
      final bySeq = b.lastSeq.compareTo(a.lastSeq);
      if (bySeq != 0) return bySeq;
      return (b.previewAt ?? '').compareTo(a.previewAt ?? '');
    });
    return copy;
  }

  @override
  void dispose() {
    _source?.stop();
    super.dispose();
  }
}
