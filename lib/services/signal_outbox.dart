/// ws-বিহীন (পুলিং) অবস্থায় কল-সিগন্যাল পাঠানোর পথ — `SignalOutbox` (টাস্ক #৮৮)।
///
/// **কেন দরকার:** `MessageSource.send()` পোলিং-সোর্সে ফাঁকা ছিল, অর্থাৎ ws
/// বিচ্ছিন্ন ফোনের `ring`/`offer`/`answer`/`ice`/`hangup` **ডিভাইসের ভেতরেই
/// নষ্ট হতো** (মাপা ০৭/Nov: একই ফোন ৫টি ডাক `ring_timeout`, তার পুল-হিট
/// `messages_pull.php`/`call_signals_pull.php` চলছে, অথচ node-লগে তার `AUTH_OK`
/// নেই)। সার্ভারে `api/call_signal_send.php` (+৮২) আসায় এখন একটা HTTP পথ আছে;
/// এই ক্লাসটি সেই পথের **ক্রম, রিট্রাই ও মেয়াদ** সামলায়।
///
/// **নিয়ম যা WebRTC-কে বাঁচায়:**
///  1. **ক্রম অটুট** — একবারে একটিই পাঠানো (single-flight)। offer → answer → ice
///     উল্টোক্রমে পৌঁছালে সাইড কার্যত ডিস্কনেক্ট হয়, তাই প্যারালেল করা যায় না।
///  2. **মেয়াদ** — `ice` ১০ সেকেন্ড, বাকি সব ৩০ সেকেন্ড পর পুরোনো; তখন ফেলে দেয়।
///     দেরি-করা ICE ক্যান্ডিডেট অকেজো (পাস-ওয়ার্ড/পোর্ট বদলায়), আর পুরোনো
///     `ring` দেরিতে পৌঁছালে ভুল-সময়ের ডাক বাজে।
///  3. **লাইন-সীমা** — সর্বোচ্চ ৪০টি; ভরে গেলে **আগের `ice`** মোছে, `ring`/
///     `hangup`/`cancel` সবার শেষে ফেলে (এগুলোই ব্যবহারকারীর দেখার জিনিস)।
///  4. **ব্যর্থতা = মুছে ফেলা নয়** — ব্যর্থ সেন্ড পরের টিকে আবার চেষ্টা; ফেলে
///     দেওয়া হয় শুধু মেয়াদ শেষ হলে (`dropped` কাউন্টার টেস্ট/ডিবাগে দেখা যায়)।
library;

import 'dart:async';

class _Pending {
  final Map<String, dynamic> body;
  final String event;
  final DateTime added;
  int attempts = 0;
  DateTime nextTry;
  _Pending(this.body, this.event, this.added) : nextTry = added;
}

/// সেন্ডারের তিন ফল — "পরে আবার চেষ্টা" বনাম "এই লাইনটি চিরতরে ফেলে দাও"
/// আলাদা করা দরকার, কারণ সার্ভার ৪xx (প্রত্যাখ্যান) রিট্রাই করলেও মঞ্জুর হবে না,
/// অথচ নেট-ব্যর্থতা/৫xx রিট্রাই-যোগ্য।
enum SignalResult { sent, retry, dropped }

typedef SignalSender = Future<SignalResult> Function(Map<String, dynamic> body);

class SignalOutbox {
  SignalOutbox({
    required SignalSender sender,
    this.iceTtl = const Duration(seconds: 10),
    this.frameTtl = const Duration(seconds: 30),
    this.maxPending = 40,
    this.retryEvery = const Duration(seconds: 2),
    DateTime Function()? clock,
  })  : _sender = sender,
        _clock = clock ?? DateTime.now;

  final SignalSender _sender;
  final DateTime Function() _clock;
  final Duration iceTtl;
  final Duration frameTtl;
  final int maxPending;
  final Duration retryEvery;

  final List<_Pending> _q = [];
  Timer? _retryTimer;

  int _sent = 0;
  int _dropped = 0;
  int _failed = 0;

  int get pending => _q.length;
  int get sent => _sent;
  int get dropped => _dropped;
  int get failed => _failed;

  /// ws-ফ্রেম → `call_signal_send.php`-এর বডি।
  ///
  /// reserve-করা চাবি (`type`/`conv`/`to`/`call_id`/`event`/`from`) বডিতে আলাদা
  /// ভাবেই যায় (`to` ছাড়া বাকিগুলো সার্ভার নিজের সেশন-রো থেকে নেয় — ক্লায়েন্ট-
  /// দেওয়া `conv`/`from` বিশ্বাস নয়), আর **বাকি সব** `extra`-তে বসে (`mode`,
  /// `payload` ইত্যাদি)। টাইপ-স্ট্রাকচার ভাঙলে সার্ভার ফ্রেম মার্জ করে হুবহু ws-
  /// ফ্রেম বানায়, তাই ক্লায়েন্টের একই `handleSignal` পথ চলে।
  static Map<String, dynamic> bodyOf(Map<String, dynamic> frame) {
    const reserved = {'type', 'conv', 'to', 'call_id', 'event', 'from'};
    final extra = <String, dynamic>{};
    for (final e in frame.entries) {
      if (reserved.contains(e.key)) continue;
      extra[e.key] = e.value;
    }
    return <String, dynamic>{
      'call_id': frame['call_id'] ?? '',
      'event': frame['event'] ?? '',
      'to': frame['to'] ?? '',
      if (extra.isNotEmpty) 'extra': extra,
    };
  }

  /// ws-ফ্রেম ঢোকানো। `type != 'signal'` হলে উপেক্ষা — `typing`/`read` পোলিংয়ে
  /// অর্থহীন (আগেও সেগুলো নষ্ট হতো, এখনও হবে না), আর `ping` নেটিভ-প্রোটোকল।
  void enqueue(Map<dynamic, dynamic> frame) {
    if (frame['type'] != 'signal') return;
    final callId = (frame['call_id'] ?? '').toString();
    final event = (frame['event'] ?? '').toString();
    final to = (frame['to'] ?? '').toString();
    if (event.isEmpty || to.isEmpty || callId.isEmpty) return;
    if (_q.length >= maxPending && !_evictOne()) return;
    _q.add(_Pending(bodyOf(Map<String, dynamic>.from(frame)), event, _clock()));
    schedule();
  }

  /// লাইন-সীমা চরে গেলে একটি ফেলার জায়গা বের করা: আগে-সবচেয়ে পুরোনো `ice`,
  /// না-পেলে `ice`-এর বাইরের সবচেয়ে পুরোনো অ-সংবেদনশীল ইভেন্ট।
  bool _evictOne() {
    for (var i = 0; i < _q.length; i++) {
      if (_q[i].event == 'ice') {
        _q.removeAt(i);
        _dropped++;
        return true;
      }
    }
    for (var i = 0; i < _q.length; i++) {
      final ev = _q[i].event;
      if (ev == 'ring' || ev == 'hangup' || ev == 'cancel' || ev == 'decline') {
        continue;
      }
      _q.removeAt(i);
      _dropped++;
      return true;
    }
    return false;
  }

  Duration _ttlFor(String event) => event == 'ice' ? iceTtl : frameTtl;

  Future<void>? _running;

  /// একবার চালালো — ইতিমধ্যে চললে **সেই ফিউচারটিই** ফেরত (ক্রম ধরে রাখতে;
  /// আগে তাড়াহুড়ো করে রিটার্ন করত, ফলে `await schedule()` আধা-কাজে শেষ হতো)।
  Future<void> schedule() async {
    if (_q.isEmpty) return;
    final r = _running;
    if (r != null) return r;
    final f = _drain();
    _running = f;
    try {
      await f;
    } finally {
      _running = null;
    }
  }

  Future<void> _drain() async {
    var guard = 0;
    try {
      while (_q.isNotEmpty && guard++ < 200) {
        final head = _q.first;
        final now = _clock();
        if (now.difference(head.added) > _ttlFor(head.event)) {
          _q.removeAt(0);
          _dropped++;
          continue;
        }
        if (now.isBefore(head.nextTry)) break; // রিট্রাই-জানালায় নেই → পরের টিকে
        head.attempts++;
        var res = SignalResult.retry;
        try {
          res = await _sender(head.body);
        } catch (_) {
          res = SignalResult.retry;
        }
        if (res == SignalResult.sent) {
          _q.removeAt(0);
          _sent++;
          continue;
        }
        if (res == SignalResult.dropped) {
          // সার্ভার চিরতরে প্রত্যাখ্যান করেছে (4xx) — রিট্রাই করে লাভ নেই
          _q.removeAt(0);
          _dropped++;
          continue;
        }
        head.nextTry = _clock().add(retryEvery);
        _failed++;
        break; // ব্যর্থ → ক্রম ভাঙে না, এই লাইনটাই আবার চেষ্টা হয়
      }
    } finally {
      _armRetry();
    }
  }

  /// ব্যর্থ/মুলতুবি লাইন থাকলে নিজেই আবার চেষ্টার টাইমার — provider-এর ৪ সে.-টিক
  /// না-এসেও রিং কয়েক সেকেন্ডের মধ্যে পৌঁছায়।
  void _armRetry() {
    _retryTimer?.cancel();
    if (_q.isEmpty) return;
    _retryTimer = Timer(retryEvery, schedule);
  }

  void dispose() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _q.clear();
  }
}
