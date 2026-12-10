import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pusher_channels_flutter/pusher_channels_flutter.dart';

import 'chat_service.dart';

/// Pusher Channels ট্রান্সপোর্ট — লাইভ শেয়ার্ড হোস্টিংয়ের জন্য (Node.js ছাড়া)।
///
/// আর্কিটেকচার (ws_message_source.dart-এর মতোই):
///  - Pusher শুধু নোটিশ পাঠায় (conv_id, event_type); কনটেন্ট REST থেকে আসে।
///  - private চ্যানেল: "private-conv-{uuid}" — সার্ভার-সাইড auth (pusher_auth.php)
///    প্রতিটি সংযোগের আগে সদস্যপদ যাচাই করে, তাই অনুমোদন PHP-তেই থাকে।
///  - সংযোগ ব্যর্থ হলে [onUnavailable] → provider পোলিংয়ে ফিরে যাবে।
///
/// চ্যানেল ইভেন্ট:
///   message:new          → টিক ট্রিগার (পুল নেওয়া হয়)
///   message:edited       → লক্ষ্য-পুল (conv, seq)
///   message:deleted      → লক্ষ্য-পুল (conv, seq)
///   typing               → typing handler (conv, from)
///   read                 → read handler (conv, by, seq)
///
/// typing পাঠানো: Pusher client-event নয় (private+ channel লাগে) — বরং
/// [ChatProvider] `api/pusher_typing.php`-এ POST করে; এখানে শুধু শোনা হয়।
class PusherMessageSource implements MessageSource {
  final String serverUrl;
  final String token;
  final String pusherKey;
  final String pusherCluster;

  Future<void> Function()? _tick;
  void Function()? _unavailable;
  void Function()? _onConnectedCallback;
  void Function()? _onSignalNotice;
  void Function(String convId, String fromUserId)? _typing;
  void Function(String convId, String byUserId)? _read;
  void Function(String convId, int seq, String what)? _changed;

  /// SignalOutbox বা কল-সার্ভিস থেকে পাঠানো হ্যান্ডলার (call_signal_send.php)
  void Function(Map<String, dynamic> body)? onSend;

  PusherChannelsFlutter? _pusher;
  final Set<String> _subscribed = {};
  bool _stopped = false;
  bool _connected = false;

  /// auth endpoint — সার্ভার URL থেকে গণনা করা
  String get _authEndpoint {
    final base = serverUrl.trim().replaceAll(RegExp(r'/+$'), '');
    return '$base/api/pusher_auth.php';
  }

  PusherMessageSource({
    required this.serverUrl,
    required this.token,
    required this.pusherKey,
    required this.pusherCluster,
  });

  @override
  void onTick(Future<void> Function() handler) => _tick = handler;

  @override
  void onPresence(void Function(List<String> ids) handler) {
    // নো-অপ: Pusher presence channel ভবিষ্যতের কাজ
  }

  @override
  void onUnavailable(void Function() handler) => _unavailable = handler;

  /// Pusher সফলভাবে CONNECTED হলে জানানো — provider UI আপডেটের জন্য।
  void onConnected(void Function() handler) => _onConnectedCallback = handler;

  /// কল-সিগন্যাল নোটিশ এলে জানানো — সাথে সাথে pollSignals() টানার জন্য।
  void onSignalNotice(void Function() handler) => _onSignalNotice = handler;

  @override
  void onTyping(void Function(String convId, String fromUserId) handler) =>
      _typing = handler;

  @override
  void onSignal(void Function(Map<dynamic, dynamic> m) handler) {
    // নো-অপ: কল-সিগন্যাল HTTP outbox-এ (call_signal_send.php)
  }

  @override
  void onRead(void Function(String convId, String byUserId) handler) =>
      _read = handler;

  @override
  void onMessageChanged(
          void Function(String convId, int seq, String what) handler) =>
      _changed = handler;

  @override
  bool get connected => _connected;

  @override
  String get transportLabel => _connected ? 'Pusher লাইভ ⚡' : 'Pusher সংযোগ হচ্ছে…';

  @override
  Future<void> start() async {
    _stopped = false;
    await _connect();
  }

  Future<void> _connect() async {
    if (_stopped) return;
    try {
      final pusher = PusherChannelsFlutter.getInstance();
      _pusher = pusher;

      await pusher.init(
        apiKey: pusherKey,
        cluster: pusherCluster,
        authEndpoint: _authEndpoint,
        // authParams Android/iOS-এ কাজ করে না (শুধু Web-এ); তাই onAuthorizer ব্যবহার
        onAuthorizer: _authorize,
        onConnectionStateChange: (currentState, previousState) {
          debugPrint('Pusher: $previousState → $currentState');
          if (currentState == 'CONNECTED') {
            _connected = true;
            _failCount = 0;
            // সংযুক্ত হলে provider-কে জানাই (UI লেবেল + চ্যানেল সাবস্ক্রিপশন)
            _onConnectedCallback?.call();
            // সংযুক্ত হলে একবার পুল করি (অনুপস্থিতিতে আসা বার্তা)
            _notifyTickSoon();
          } else if (currentState == 'DISCONNECTED') {
            _connected = false;
            // DISCONNECTED: হয় সংযোগ ব্যর্থ হয়েছে, বা প্রথম init-এ আসে।
            // init-এর পরে সরাসরি connect() ডাকা হয়, তাই প্রথম DISCONNECTED-টা
            // স্বাভাবিক। কিছুবার ব্যর্থ হলেই unavailable → polling।
            if (!_stopped && _connectionAttempted) {
              _failCount++;
              if (_failCount >= 3) {
                _unavailable?.call();
              }
            }
          } else if (currentState == 'FAILED') {
            _connected = false;
            if (!_stopped) {
              _unavailable?.call();
            }
          }
        },
        onError: (message, code, e) {
          debugPrint('Pusher error [$code]: $message $e');
        },
        onSubscriptionError: (message, e) {
          debugPrint('Pusher subscription error: $message $e');
        },
      );

      _connectionAttempted = true;
      await pusher.connect();
    } catch (e) {
      debugPrint('Pusher connect failed: $e');
      if (!_stopped) _unavailable?.call();
    }
  }

  int _failCount = 0;
  bool _connectionAttempted = false;

  /// Android/iOS-এ private চ্যানেলের server-side auth — onAuthorizer callback।
  /// authParams Android-এ কাজ করে না (শুধু Web), তাই HTTP manually করতে হয়।
  Future<dynamic> _authorize(String channelName, String socketId, dynamic options) async {
    try {
      final uri = Uri.parse(_authEndpoint);
      final client = HttpClient();
      final req = await client.postUrl(uri);
      req.headers.set('Content-Type', 'application/x-www-form-urlencoded');
      req.headers.set('Authorization', 'Bearer $token');
      final body = 'socket_id=${Uri.encodeQueryComponent(socketId)}'
          '&channel_name=${Uri.encodeQueryComponent(channelName)}';
      req.contentLength = body.length;
      req.write(body);
      final res = await req.close();
      final responseBody = await res.transform(const Utf8Decoder()).join();
      client.close();
      if (res.statusCode == 200) {
        final json = jsonDecode(responseBody);
        return json; // {'auth': 'key:sig'}
      }
      debugPrint('Pusher auth failed: HTTP ${res.statusCode} $responseBody');
      return null;
    } catch (e) {
      debugPrint('Pusher auth error: $e');
      return null;
    }
  }

  /// কথোপকথনের private চ্যানেলে সাবস্ক্রাইব করে — ইভেন্ট handler বাঁধে।
  /// provider `loadConversations()` ডাকলে নতুন conv-গুলো এখানে পাঠায়।
  void subscribeConversation(String convId) {
    if (_pusher == null || _subscribed.contains(convId)) return;
    _subscribed.add(convId);
    final channelName = 'private-conv-$convId';
    _pusher!.subscribe(
      channelName: channelName,
      onEvent: (event) => _handleEvent(convId, event),
    );
  }

  void _handleEvent(String convId, PusherEvent event) {
    if (_stopped) return;
    Map<String, dynamic>? data;
    try {
      final raw = event.data;
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        data = decoded is Map ? decoded.cast<String, dynamic>() : null;
      }
    } catch (_) {
      data = null;
    }

    switch (event.eventName) {
      case 'message:new':
        _notifyTickSoon();
        break;

      case 'message:edited':
      case 'message:deleted':
        final seq = (data?['seq'] as num?)?.toInt() ?? 0;
        if (seq > 0) {
          final what = event.eventName == 'message:deleted' ? 'deleted' : 'edited';
          _changed?.call(convId, seq, what);
        } else {
          // seq না থাকলে সাধারণ পুল
          _notifyTickSoon();
        }
        break;

      case 'typing':
        final from = (data?['from'] ?? '').toString();
        if (from.isNotEmpty) {
          _typing?.call(convId, from);
        }
        break;

      case 'read':
        final by = (data?['by'] ?? '').toString();
        if (by.isNotEmpty) {
          _read?.call(convId, by);
        }
        break;

      case 'signal:new':
        _onSignalNotice?.call();
        break;
    }
  }

  /// বার্স্টে একটিই পুল
  Timer? _debounce;
  void _notifyTickSoon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 80), () async {
      try {
        await _tick?.call();
      } catch (e) {
        debugPrint('Pusher tick failed: $e');
      }
    });
  }

  /// কল-সিগন্যাল পাঠানো — `SignalOutbox`-এ জমা হয় এবং `call_signal_send.php`-এ POST হয়।
  @override
  void send(Map<String, dynamic> message) {
    onSend?.call(message);
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    _connected = false;
    _connectionAttempted = false;
    _failCount = 0;
    _debounce?.cancel();
    _subscribed.clear();
    try {
      await _pusher?.disconnect();
    } catch (_) {}
    _pusher = null;
  }
}
