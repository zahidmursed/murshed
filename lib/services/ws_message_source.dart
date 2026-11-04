import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'chat_service.dart';

/// P২: WebSocket ট্রান্সপোর্ট — `tool/realtime-server/server.js`-এর ক্লায়েন্ট।
///
/// কোনো প্যাকেজ যোগ করা হয়নি: `dart:io`-তেই `WebSocket.connect` আছে
/// (`sync_api.dart`-ও একই নীতি মানে — `dart:io` HttpClient)।
///
/// ⚠️ নিরাপত্তা-নীতি: সার্ভার **শুধু নোটিফিকেশন** পাঠায় (`conv`, `seq`) —
/// বার্তার ভেতরের কথা এই সকেটে আসে না। নোটিশ পেলেই provider টোকেনসহ
/// `messages_pull.php` ডাকে, তাই অনুমোদন সবসময় PHP-তেই থাকে (§৪.১)।
class WebSocketMessageSource implements MessageSource {
  final String url;
  final String token;

  /// F1: `wss://` হলে LAN CA-পিন করা context (LanTls) — না-দিলে Dart নিজের
  /// রুট-স্টোরে self-signed সার্টিফিকেট প্রত্যাখ্যান করবে। `null` = ডিফল্ট।
  final SecurityContext? context;

  /// নিজের user_id — নির্দিষ্ট-গন্তব্য (`to`) সিগন্যাল ছাঁটাই করতে
  String myUserId = '';

  /// ব্যর্থ পুনঃসংযোগের বিরতি (ক্রমানুসারে); শেষ হলে [onUnavailable] → পোলিং
  final List<Duration> backoff;

  WebSocket? _sock;
  StreamSubscription<dynamic>? _sub;
  Timer? _debounce;
  Timer? _retry;

  /// P২.৩/রিয়েলটাইম-চার্ন ফিক্স (মাপা ২০২৬-১১-০৪): Apache `mod_proxy_wstunnel`
  /// দিয়ে চললে সার্ভারের ws-স্তরের PING-এর PONG ফিরে না-ও আসতে পারে (ফোনের
  /// Doze-এ ইভেন্ট-লুপ স্থগিত থাকলে তো বটেই) — ফলে নিষ্ক্রিয় সকেট
  /// `alive-timeout`-এ কাটা যায় (~১৫-২০ সে. পরপর) আর ফোন বারবার রি-কানেক্ট
  /// করে (সেই ফাঁকে রিং হারায়)। তাই ক্লায়েন্ট নিজেই **অ্যাপ্লিকেশন-স্তরের**
  /// `{"type":"ping"}` পাঠায়; সার্ভার সেই ইনবাউন্ড ফ্রেমেই `isAlive` বসায়
  /// (`server.js`-এর `type:'ping'` শাখা + `onMessage`-এর লাইভনেস-স্পর্শ)।
  static const Duration _beatEvery = Duration(seconds: 20);
  Timer? _beat;
  int _attempt = 0;
  bool _stopped = false;

  /// রিট্রাই-বিরতির jitter (নিরাপত্তা-প্রয়োজন নেই, তাই র‍্যান্ডম যথেষ্ট)
  final Random _rng = Random();

  /// `wss://` হলে CA-পিন করা HttpClient (Dart-র `WebSocket.connect` সরাসরি
  /// `SecurityContext` নেয় না — ট্রাস্ট-অপশন ক্লায়েন্টের ভেতরেই থাকে)
  HttpClient? _httpClient;

  Future<void> Function()? _tick;
  void Function(List<String> ids)? _presence;
  void Function(String convId, String fromUserId)? _typing;
  void Function(Map<dynamic, dynamic> m)? _signal;
  void Function(String convId, String byUserId)? _read;

  /// সংশোধন/রি-কল: (conv, seq, 'edited'|'deleted')
  void Function(String convId, int seq, String what)? _changed;
  void Function()? _unavailable;

  WebSocketMessageSource({
    required this.url,
    required this.token,
    this.context,
    this.backoff = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 20),
    ],
  });

  @override
  void onTick(Future<void> Function() handler) => _tick = handler;

  @override
  void onPresence(void Function(List<String> ids) handler) => _presence = handler;

  @override
  void onUnavailable(void Function() handler) => _unavailable = handler;

  @override
  void onTyping(void Function(String convId, String fromUserId) handler) =>
      _typing = handler;

  @override
  void onSignal(void Function(Map<dynamic, dynamic> m) handler) => _signal = handler;

  @override
  void onRead(void Function(String convId, String byUserId) handler) => _read = handler;

  @override
  void onMessageChanged(
          void Function(String convId, int seq, String what) handler) =>
      _changed = handler;

  @override
  bool get connected => _sock != null;

  @override
  String get transportLabel => _sock != null ? 'রিয়েলটাইম' : 'রিয়েলটাইম সংযোগ হচ্ছে…';

  /// `http://192.168.100.119/Jamiatussunnah_apps` → `ws://192.168.100.119:8090/`
  /// `https://192.168.100.119/Jamiatussunnah_apps` → `wss://192.168.100.119/Jamiatussunnah_apps/ws/`
  ///
  /// **F1:** HTTPS-এর ক্ষেত্রে সংযোগ Apache-র `mod_proxy_wstunnel` টানেল দিয়ে
  /// যায় (`ProxyPass /Jamiatussunnah_apps/ws/ → ws://127.0.0.1:8090/`), তাই
  /// ফোনে ৮০৯০ খোলা লাগে না এবং ট্রাফিক TLS-এর ভেতরে থাকে। HTTP-তে আগের
  /// সরাসরি পোর্টই ব্যবহার হয় — পুরোনো ইনস্টল করা অ্যাপগুলো ভাঙে না।
  static String urlForServer(String serverUrl, {int port = 8090, bool secure = false}) {
    final s = serverUrl.trim();
    if (s.isEmpty) return '';
    final uri = Uri.tryParse(s.contains('://') ? s : 'http://$s');
    final host = uri?.host ?? '';
    // হোস্টে স্পেস/অ-ছাপার অক্ষর থাকলে (ভুল টাইপ) খালি → provider পোলিংয়ে ফিরে
    if (host.isEmpty || !RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(host)) return '';
    final isSecure = secure || uri?.scheme == 'https';
    if (isSecure) {
      final base = (uri?.path ?? '').replaceAll(RegExp(r'/+$'), '');
      // বিকল্প পোর্টে চালালে (টেস্টিং :8443 ইত্যাদি) সেটিও বহন করি
      final p = uri?.port;
      final portPart = (p != null && p != 0 && p != 443) ? ':$p' : '';
      return 'wss://$host$portPart$base/ws/';
    }
    return 'ws://$host:$port/';
  }

  @override
  Future<void> start() async {
    _stopped = false;
    await _open();
  }

  Future<void> _open() async {
    if (_stopped || token.isEmpty) return;
    try {
      // HttpClient.close() void — পুরোনো রিট্রাই-এর ক্লায়েন্ট ফেলে দিই
      try { _httpClient?.close(force: true); } catch (_) { }
      _httpClient = context == null
          ? null
          : (HttpClient(context: context)..idleTimeout = const Duration(seconds: 30));

      // ── Token delivery: header + URL query param (fallback) ────────────────
      // `dart:io` WebSocket.connect() কিছু Android build-এ `Authorization`
      // header HttpClient upgrade request-এ পাঠায় না — server-এ `no-token`
      // দেখা যায় (মাপা ২০২৬-১১-০৪)।
      // সমাধান: token URL-এও জুড়ে দেওয়া হচ্ছে (`?token=xxx`) যাতে যেকোনো
      // একটিতে পৌঁছালেই server অনুমোদন করতে পারে।
      // LAN-only HTTP (ws://) স্কোপে এটি নিরাপদ — WSS/TLS হলে TLS-ই রক্ষা করে।
      final uri = Uri.parse(url);
      final urlWithToken = uri.replace(
        queryParameters: {
          ...uri.queryParameters,
          'token': token,
        },
      ).toString();

      final sock = await WebSocket.connect(urlWithToken,
          headers: {'Authorization': 'Bearer $token'},
          customClient: _httpClient)
          .timeout(const Duration(seconds: 6));
      _sock = sock;
      _attempt = 0;
      _sub = sock.listen(_onData, onDone: _onClosed, onError: (e) {
        debugPrint('ws error: $e');
        _onClosed();
      }, cancelOnError: false);
      // ── Post-connect auth message (fallback) ──────────────────────────────
      // Header-এ token না পৌঁছালেও (Android header-strip bug) এই message-এ
      // server auth করতে পারবে। server.js `type:'auth'` handler দেখুন।
      try {
        sock.add(jsonEncode({'type': 'auth', 'token': token}));
      } catch (_) { /* sock close হয়ে গেলে পরের retry-তে ঠিক হবে */ }
      // সার্ভার ready পাঠায় (user_id + conversations) — সেটি পেলেই চলবে
      _notifyTickSoon();
    } catch (e) {
      debugPrint('ws connect failed ($url): $e');
      await _scheduleRetry();
    }
  }

  Future<void> _scheduleRetry() async {
    _sock = null;
    if (_stopped) return;
    if (_attempt >= backoff.length) {
      _unavailable?.call();      // provider পোলিংয়ে ফিরে যাবে
      return;
    }
    // P২.৩: একই AP-এর অনেক ফোন একই সেকেন্ডে রিট্রাই শুরু করলে সার্ভারে
    // "থান্ডার্ডার" হয় — ±১৫% ছিটকে (jitter) সময়টা ছড়িয়ে দিই; শেষ ধাপে ৩০ সে.।
    final base = _attempt < backoff.length
        ? backoff[_attempt]
        : const Duration(seconds: 30);
    final ms = (base.inMilliseconds * (0.85 + _rng.nextDouble() * 0.3)).round();
    _attempt++;
    _retry?.cancel();
    _retry = Timer(Duration(milliseconds: ms), _open);
  }

  void _onClosed() {
    _sock = null;
    _sub = null;
    if (!_stopped) _scheduleRetry();
  }

  void _onData(dynamic raw) {
    Map<String, dynamic>? m;
    try {
      final decoded = jsonDecode(raw.toString());
      m = decoded is Map ? decoded.cast<String, dynamic>() : null;
    } catch (_) {
      return; // অ-JSON ফ্রেম উপেক্ষা (সার্ভার সবসময় JSON পাঠায়)
    }
    if (m == null) return;
    switch (m['type']) {
      case 'ready':
        // সার্ভার নিজের পরিচয় + কথোপকথনের তালিকা পাঠিয়েছে — সংযোগ সত্যিই
        // তৈরি। P২.৩: সঙ্গে সঙ্গে একবার টানি (বন্ধ থাকা অবস্থার বার্তা ফাঁক না থাকে)
        _startBeat();
        _notifyTickSoon();
        break;
      case 'message:new':
        _notifyTickSoon();       // টানুন — কনটেন্ট REST পুল থেকেই আসবে
        break;
      case 'message:edited':
      case 'message:deleted':
        // সংশোধন/রি-কল ইন-প্লেস UPDATE — seq বাড়ে না, তাই সাধারণ কার্সর-পুলে
        // ধরা পড়ে না। conv+seq হাতে পেলে প্রোভাইডার **লক্ষ্য-পুল**
        // ([ChatService.pullChanged]) নেয় (কনটেন্ট তখনও সদস্যপদ-যাচাই পেরিয়ে আসে)।
        _changed?.call((m['conv'] ?? '').toString(),
            (m['seq'] as num?)?.toInt() ?? 0,
            m['type'] == 'message:deleted' ? 'deleted' : 'edited');
        break;
      case 'read':
        // "সে পড়েছে" — বার্তা বদলায় না, তাই শুধু প্রেরককে জানানো হয়
        _read?.call((m['conv'] ?? '').toString(), (m['by'] ?? '').toString());
        break;
      case 'presence':
        final ids = (m['online'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => (e['user_id'] ?? '').toString())
            .where((v) => v.isNotEmpty)
            .toList();
        _presence?.call(ids);
        break;
      case 'typing':
        _typing?.call((m['conv'] ?? '').toString(), (m['from'] ?? '').toString());
        break;
      case 'signal':
        // কল-সিগন্যাল: সার্ভার এখন গন্তব্য-ভিত্তিক পাঠায়, তবু দ্বৈত-ছাঁকনি।
        // `myUserId` এখনো খালি হলে বার্তা ফেলে দেওয়া হয় না — হারানোর তুলনায়
        // ডুপ-প্রসেস নিরাপদ (CallMachine ডুপ-ইনভাইট ইতিমধ্যেই সামলায়)।
        final to = (m['to'] ?? '').toString();
        if (to.isEmpty || myUserId.isEmpty || to == myUserId) {
          _signal?.call(m);
        }
        break;
      case 'signal:undelivered':
        // সার্ভারের নিশ্চয়তা: গন্তব্যের কোনো সকেট নেই → কল UI কারণটা বলে
        _signal?.call({
          'type': 'signal',
          'event': 'undelivered',
          'conv': m['conv'],
          'to': m['to'],
          'call_id': m['call_id'],
        });
        break;
      case 'signal:unconfirmed':
        // R-৯: সার্ভার রিং *পাঠিয়েছিল* (সকেট ছিল), কিন্তু ক্যালি-অ্যাপ থেকে
        // ৬ সে.-এর ভেতর নিশ্চিতকরণ (`ack`) ফিরে আসেনি। পুরোনো APK অ্যাক পাঠায়
        // না, তাই এটি কল থামায় না — শুধু প্রেরককে সৎভাবে জানায়।
        _signal?.call({
          'type': 'signal',
          'event': 'unconfirmed',
          'conv': m['conv'],
          'to': m['to'],
          'call_id': m['call_id'],
        });
        break;
      case 'error':
        debugPrint('ws server error: ${m['error']}');
        break;
    }
  }

  /// বার্স্ট (একসাথে ১০ বার্তা) হলেও একটিই পুল হয় — সার্ভারে চাপ কমে
  void _notifyTickSoon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 60), () async {
      try {
        await _tick?.call();
      } catch (e) {
        debugPrint('ws tick failed: $e');
      }
    });
  }

  /// [_beatEvery] পরপর অ্যাপ-স্তরের `{"type":"ping"}` — সার্ভার এটি শুনলে
  /// সকেটকে জীবিত ধরে (ws-স্তরের PONG টানেলে ফিরে আসে না, মাপা)।
  void _startBeat() {
    if (_stopped || _sock == null) return;
    _beat?.cancel();
    _beat = Timer.periodic(_beatEvery, (_) {
      if (_stopped || _sock == null) {
        _beat?.cancel();
        _beat = null;
        return;
      }
      send(const <String, dynamic>{'type': 'ping'});
    });
  }

  @override
  void send(Map<String, dynamic> message) {
    final sock = _sock;
    if (sock == null) return;
    try {
      sock.add(jsonEncode(message));
    } catch (e) {
      debugPrint('ws send failed: $e');
    }
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    _debounce?.cancel();
    _retry?.cancel();
    _beat?.cancel();
    _beat = null;
    final sub = _sub;
    final sock = _sock;
    _sub = null;
    _sock = null;
    await sub?.cancel();
    try {
      await sock?.close();
    } catch (_) {}
    final client = _httpClient;
    _httpClient = null;
    try {
      client?.close(force: true);   // void — await করা যাবে না
    } catch (_) {}
  }
}
