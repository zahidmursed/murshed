import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/sync_models.dart';
import '../utils/alert_helper.dart';
import 'sync_api.dart';

/// **নোটিশ ও অ্যালার্ট** (ধাপ ৩) — অ্যাডমিন-প্যানেলের নোটিশ (`announcements.php`)
/// অ্যাপের ভেতরে তালিকা-আকারে দেখানো, আনরেড-গণনা রাখা, আর নতুন নোটিশ এলে
/// হেড-আপ নোটিফিকেশন/ভাইব্রেশন দেওয়ার ছোট সার্ভিস।
///
/// কেন singleton: হোম-স্ক্রিনে ব্যাজ আর আলাদা নোটিশ-স্ক্রিন — দুজনেরই একই
/// তালিকা/আনরেড-অবস্থা দরকার, কিন্তু প্রোভাইডার-গাছ বদলালে (`main.dart`,
/// সব টেস্ট-হার্নেস) অযথা ভাঙনের ঝুঁকি। `configure(prefs)` + `start()` শুধু
/// `main()`-এ ডাকা হয়; টেস্টে configure না-করলেও বিস্তার-empty, কিছুই ভাঙে না।
///
/// ⚠️ কেন ws নয়: নোটিশ আসে ঘণ্টায়-কয়েকবার, প্রতি-সেকেন্ডের কিছু নয় — তাই
/// ৫ মিনিটের হালকা পুলই যথেষ্ট (প্রতি টান কয়েকশ বাইট, লগইন না-থাকলে শূন্য)।
/// ব্যাকগ্রাউন্ডে অ্যাপ মরে গেলে (recents-swipe) পুল থামে — এই LAN-সংস্করণে
/// FCM/push নেই, তাই সীমাটি আগের মতোই।
class AnnouncementService extends ChangeNotifier {
  AnnouncementService._();

  static final AnnouncementService instance = AnnouncementService._();

  static const String _kLastSeen = 'notice.lastSeenId';
  static const Duration _pollEvery = Duration(minutes: 5);

  SharedPreferences? _prefs;
  List<Map<String, dynamic>> _items = const [];
  int _lastSeenId = 0;

  /// শেষ যেটির জন্য হেড-আপ দেখানো হয়েছে; `-1` = এখনও baseline নেওয়া হয়নি।
  int _alertedId = -1;
  bool _loading = false;
  String? _error;
  Timer? _timer;

  List<Map<String, dynamic>> get items => _items;
  bool get loading => _loading;
  String? get error => _error;
  int get lastSeenId => _lastSeenId;

  /// আনরেড = যে নোটিশগুলোর id শেষ-দেখা id-এর চেয়ে বড়।
  int get unreadCount {
    final last = _lastSeenId;
    var n = 0;
    for (final a in _items) {
      if (_noticeId(a) > last) n++;
    }
    return n;
  }

  /// সার্ভার id — int/string দুটোই আসতে পারে, তাই নিরাপদে int-এ আনি।
  static int _noticeId(Map<String, dynamic> a) {
    final raw = a['id'];
    if (raw is int) return raw;
    return int.tryParse('$raw') ?? 0;
  }

  static DateTime? _createdAt(Map<String, dynamic> a) =>
      DateTime.tryParse('${a['created_at'] ?? ''}');

  /// একবারই ডাকার কথা (`main()`); বারবার ডাকলে পুরোনো টাইমার বাতিল হয়।
  void configure(SharedPreferences prefs) {
    _prefs = prefs;
    _lastSeenId = prefs.getInt(_kLastSeen) ?? 0;
  }

  /// প্রথম টান + ৫-মিনিটের পুল চালু।
  Future<void> start() async {
    _timer?.cancel();
    _timer = Timer.periodic(_pollEvery, (_) => refresh());
    await refresh();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// তালিকা সার্ভার থেকে টানুন। [alert] = নতুন নোটিশে হেড-আপ/ভাইব্রেশন।
  Future<void> refresh({bool alert = true}) async {
    final prefs = _prefs;
    if (prefs == null) return;
    final settings = SyncSettings.load(prefs);
    if (!settings.isLoggedIn || settings.serverUrl.trim().isEmpty) return;

    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final api = SyncApi(baseUrl: settings.serverUrl, token: settings.token);
      // সার্ভার সর্বশেষ ৫টি (জরুরি আগে) ফেরায় — নোটিশ-বোর্ডের জন্য যথেষ্ট,
      // আর পুরোনো-সব টেনে ব্যাটারি/ট্র্যাফিক নষ্ট করার দরকার নেই।
      final res = await api.chatGet('announcements_pull.php', null, 6000);
      if (res['ok'] != true || res['announcements'] is! List) {
        _error = (res['error'] ?? 'নোটিশ আনা যায়নি').toString();
        return;
      }
      final list = List<Map<String, dynamic>>.from(
          (res['announcements'] as List).whereType<Map>());
      _items = list;

      var maxId = 0;
      for (final a in list) {
        final id = _noticeId(a);
        if (id > maxId) maxId = id;
      }
      // প্রথম টানে baseline — নতুন ইনস্টলের পুরোনো নোটিশে বাজ-বাজ শব্দ নয়।
      if (_alertedId < 0) _alertedId = _lastSeenId > 0 ? _lastSeenId : maxId;

      final fresh = [
        for (final a in list)
          if (_noticeId(a) > _alertedId) a,
      ];
      if (fresh.isNotEmpty) {
        _alertedId = fresh.map(_noticeId).reduce((a, b) => a > b ? a : b);
        if (alert) await _headUp(fresh);
      }
    } on SyncApiException catch (e) {
      _error = e.isNetwork ? 'সার্ভারে পৌঁছানো যায়নি' : e.message;
    } catch (_) {
      _error = 'নোটিশ আনা যায়নি';
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// নতুন নোটিশের হেড-আপ — **সবসময়** ভাইব্রেশন + নিজস্ব «টং» (নোটিফিকেশন
  /// অনুমতি না-থাকলেও), আর নোটিফিকেশনটি নীরব চ্যানেলে (দ্বৈত-শব্দ নয়)।
  /// একাধিক নতুন থাকলে সর্বশেষ ১টি দেখাই (স্ট্যাক জমা নয়)।
  Future<void> _headUp(List<Map<String, dynamic>> fresh) async {
    final top = fresh.first; // সার্ভার সবচেয়ে নতুন আগে পাঠায়
    final urgent = top['priority'] == 'urgent';
    final title = (top['title'] ?? 'নতুন নোটিশ').toString().trim();
    final body = (top['body'] ?? '').toString();
    await AlertHelper.notifyMessage(
      id: 'notice-${_noticeId(top)}',
      title: urgent ? 'জরুরি নোটিশ — $title' : 'নতুন নোটিশ — $title',
      body: body.length > 160 ? '${body.substring(0, 160)}…' : body,
      notice: true,
    );
    final pinged = await AlertHelper.noticeAlert();
    if (!pinged) await AlertHelper.vibrate(260);
  }

  /// টেস্ট-হার্নেস: নেটিভ চ্যানেলটি `notifyMessage(notice:true)` + `noticeAlert`
  /// ডাকে কি না মাপার জন্য (আসল পোল ছাড়াই)।
  @visibleForTesting
  Future<void> headUpForTest(List<Map<String, dynamic>> fresh) => _headUp(fresh);

  /// নোটিশ-স্ক্রিন খোলা = সব দেখা হয়েছে; হোম-ব্যাজ শূন্য হবে।
  Future<void> markAllSeen() async {
    var maxId = 0;
    for (final a in _items) {
      final id = _noticeId(a);
      if (id > maxId) maxId = id;
    }
    if (maxId <= _lastSeenId) return;
    _lastSeenId = maxId;
    if (_alertedId < maxId) _alertedId = maxId;
    await _prefs?.setInt(_kLastSeen, maxId);
    notifyListeners();
  }

  /// শুধু টেস্ট-হার্নেসের জন্য — global singleton-এর অবস্থা পরিষ্কার করে।
  @visibleForTesting
  void resetForTest(SharedPreferences prefs) {
    stop();
    _prefs = prefs;
    _items = const [];
    _lastSeenId = prefs.getInt(_kLastSeen) ?? 0;
    _alertedId = -1;
    _loading = false;
    _error = null;
    notifyListeners();
  }

  @visibleForTesting
  void seedForTest({
    required List<Map<String, dynamic>> items,
    int? lastSeenId,
  }) {
    _items = items;
    if (lastSeenId != null) _lastSeenId = lastSeenId;
    notifyListeners();
  }

  /// নোটিশের সময় — তালিকা/ডিটেইলে একই রকম দেখাতে public করে রাখা।
  static String formatTime(Map<String, dynamic> a) {
    final dt = _createdAt(a);
    if (dt == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(dt.day)}/${two(dt.month)}/${dt.year} · ${two(dt.hour)}:${two(dt.minute)}';
  }
}
