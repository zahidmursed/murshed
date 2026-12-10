/// অ্যাপ-হাজিরার সার্ভার-সিঙ্ক (ধাপ ১) — `attendance_save.php` /
/// `attendance_pull.php`-এর ক্লায়েন্ট।
///
/// **অফলাইন-ফার্স্ট:** UI আগে [AttendanceDao]-তে লেখে; এই সার্ভিস শুধু
/// অপেক্ষমাণ সারি সার্ভারে পাঠায় ও সার্ভারের মার্ক নামায়। নেট/লগইন না-থাকলে
/// কোনো ব্যতিক্রম ছোঁড়ে না — ফলাফলে কারণ বলে, লোকাল মার্ক অটুট থাকে।
library;

import '../db/attendance_dao.dart';
import '../models/attendance_models.dart';
import '../models/sync_models.dart';
import 'sync_api.dart';

/// push-এর ফল।
class AttendancePushResult {
  final int pushed;
  final int failed;
  final String? note;

  const AttendancePushResult({
    this.pushed = 0,
    this.failed = 0,
    this.note,
  });

  bool get ok => failed == 0;
}

/// pull-এর ফল।
class AttendancePullResult {
  final int applied;
  final bool clamped;
  final bool truncated;
  final String? serverNow;
  final String? note;

  const AttendancePullResult({
    this.applied = 0,
    this.clamped = false,
    this.truncated = false,
    this.serverNow,
    this.note,
  });
}

/// এক সিঙ্ক-সেশনের সংক্ষিপ্ত ফল (UI-লাইনে দেখানোর জন্য)।
class AttendanceSyncReport {
  final int pushed;
  final int failed;
  final int pulled;
  final String? note;

  const AttendanceSyncReport({
    this.pushed = 0,
    this.failed = 0,
    this.pulled = 0,
    this.note,
  });

  bool get changed => pushed > 0 || pulled > 0;

  String get summary {
    final parts = <String>[];
    if (pushed > 0) parts.add('পাঠানো $pushed');
    if (pulled > 0) parts.add('আনা $pulled');
    if (failed > 0) parts.add('ব্যর্থ $failed');
    if (note != null && note!.isNotEmpty) parts.add(note!);
    return parts.isEmpty ? 'হাজিরা সিঙ্ক হয়ে আছে ✓' : parts.join(' · ');
  }
}

class AttendanceService {
  final SyncSettings settings;
  final AttendanceDao dao;
  final SyncApi Function()? _apiFactory;
  final int timeoutMs;

  SyncApi? _api;

  AttendanceService({
    required this.settings,
    this.dao = const AttendanceDao(),
    SyncApi Function()? apiFactory,
    this.timeoutMs = 30000,
  }) : _apiFactory = apiFactory;

  SyncApi get api => _api ??= _apiFactory?.call() ??
      SyncApi(baseUrl: settings.serverUrl, token: settings.token);

  /// লগইন/ঠিকানা দুটোই আছে কি না।
  bool get canSync => settings.serverUrl.trim().isNotEmpty &&
      settings.token.trim().isNotEmpty;

  void close() {
    _api?.dispose();
    _api = null;
  }

  /// পাঠানোর টুকরো: এক কলে সর্বোচ্চ ৩০০ সারি (সার্ভার ১০০০ পর্যন্ত নেয়)।
  static const int _chunk = 300;

  /// সব অপেক্ষমাণ মার্ক তারিখ ধরে পাঠায়।
  ///
  /// তারিখ একসাথে পাঠানো হয় কারণ সার্ভার এক-কলেই ওই দিনের মার্ক upsert করে;
  /// চাইলে `"D"` দিয়ে মোছাও যায় (এখন UI-তে নেই, ভবিষ্যতে একই কল)।
  Future<AttendancePushResult> pushPending() async {
    if (!canSync) {
      return const AttendancePushResult(
          failed: 0, note: 'লগইন নেই — মার্ক ফোনে জমা আছে');
    }
    final pending = await dao.pendingMarks();
    if (pending.isEmpty) return const AttendancePushResult();

    final byDate = <String, List<AttendanceMark>>{};
    for (final m in pending) {
      byDate.putIfAbsent(m.attDate, () => []).add(m);
    }

    var pushed = 0;
    var failed = 0;
    String? note;
    var stop = false;

    for (final entry in byDate.entries) {
      if (stop) break;
      final list = entry.value;
      for (var i = 0; i < list.length; i += _chunk) {
        final part = list.sublist(i, (i + _chunk).clamp(0, list.length));
        final keys = [
          for (final m in part) (date: m.attDate, dakhila: m.dakhila),
        ];
        try {
          await api.chatPost(
            'attendance_save.php',
            {
              'date': entry.key,
              'rows': [
                for (final m in part)
                  {'dakhila': m.dakhila, 'status': m.status.code},
              ],
            },
            timeoutMs,
          );
          await dao.markSynced(keys);
          pushed += part.length;
        } on SyncApiException catch (e) {
          final why = e.message.trim().isEmpty ? e.code : e.message;
          await dao.markPushFailed(keys, why);
          failed += part.length;
          note = why;
          // টোকেন ভুল/নেট নেই — বাকিগুলোও একই ভাবে ব্যর্থ হবে, তাই থামি
          if (e.isAuth || e.isNetwork) {
            stop = true;
            break;
          }
        }
      }
    }
    return AttendancePushResult(pushed: pushed, failed: failed, note: note);
  }

  /// সার্ভারের মার্ক নামিয়ে লোকালে বসায় (pending কখনো ঢেকে যায় না)।
  ///
  /// ডিফল্ট: শেষ ৩০ দিন (সার্ভার-রেঞ্জে ৩৬৫ দিনের ক্ল্যাম্প আছে)।
  Future<AttendancePullResult> pull({
    String? from,
    String? to,
    String className = '',
    String forik = '',
  }) async {
    if (!canSync) {
      return const AttendancePullResult(note: 'লগইন নেই — শুধু ফোনের কপি');
    }
    final today = isoDate(DateTime.now());
    final start = from ??
        isoDate(DateTime.now().subtract(const Duration(days: 29)));
    final end = to ?? today;
    final query = <String, String>{
      'from': start,
      'to': end,
      if (className.trim().isNotEmpty) 'class': className.trim(),
      if (forik.trim().isNotEmpty) 'forik': forik.trim(),
    };
    try {
      final m = await api.chatGet('attendance_pull.php', query, timeoutMs);
      final applied = await dao.applyServerMarks(
          (m['marks'] as List?)?.whereType<Map>().map((r) => r.cast<String, dynamic>()).toList() ??
              const []);
      final serverNow = '${m['now'] ?? ''}';
      if (serverNow.isNotEmpty) {
        await dao.setState('server_now', serverNow);
        await dao.setState('last_pull_at', DateTime.now().toIso8601String());
      }
      final clamped = m['clamped'] == true;
      final truncated = m['truncated'] == true;
      String? note;
      if (truncated) note = 'বেশি মার্ক — প্রথম অংশ দেখানো হলো';
      return AttendancePullResult(
        applied: applied,
        clamped: clamped,
        truncated: truncated,
        serverNow: serverNow.isEmpty ? null : serverNow,
        note: note,
      );
    } on SyncApiException catch (e) {
      return AttendancePullResult(
        note: e.isNetwork
            ? 'নেট নেই — ফোনের মার্কই দেখানো হচ্ছে'
            : (e.message.trim().isEmpty ? e.code : e.message),
      );
    }
  }

  /// push → pull (সার্ভারে এবং ফোনে একই অবস্থা)।
  Future<AttendanceSyncReport> sync({
    String? from,
    String? to,
    String className = '',
    String forik = '',
  }) async {
    if (!canSync) {
      return const AttendanceSyncReport(note: 'লগইন নেই — শুধু ফোনের কপি');
    }
    final push = await pushPending();
    final pullRes = await pull(
      from: from,
      to: to,
      className: className,
      forik: forik,
    );
    return AttendanceSyncReport(
      pushed: push.pushed,
      failed: push.failed,
      pulled: pullRes.applied,
      note: push.note ?? pullRes.note,
    );
  }
}
