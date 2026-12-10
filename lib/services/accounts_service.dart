/// অ্যাপ-হিসাবের সার্ভার-সিঙ্ক (ধাপ ২) — `accounts_pull.php` /
/// `account_entry_save.php`-এর ক্লায়েন্ট।
///
/// **অফলাইন-ফার্স্ট:** UI আগে [AccountsDao]-তে লেখে; এই সার্ভিস শুধু অপেক্ষমাণ
/// এন্ট্রি সার্ভারে পাঠায় ও সার্ভারের ক্যাশ/এন্ট্রি নামায়। নেট/লগইন না-থাকলে
/// কোনো ব্যতিক্রম ছোঁড়ে না — ফলাফলে কারণ বলে, লোকাল এন্ট্রি অটুট থাকে।
library;

import '../db/accounts_dao.dart';
import '../models/account_models.dart';
import '../models/sync_models.dart';
import 'sync_api.dart';

/// push-এর ফল।
class AccountsPushResult {
  final int pushed;
  final int failed;
  final String? note;

  const AccountsPushResult({this.pushed = 0, this.failed = 0, this.note});

  bool get ok => failed == 0;
}

/// pull-এর ফল।
class AccountsPullResult {
  final int applied;
  final bool clamped;
  final bool truncated;
  final String? serverNow;
  final String? note;

  const AccountsPullResult({
    this.applied = 0,
    this.clamped = false,
    this.truncated = false,
    this.serverNow,
    this.note,
  });
}

/// এক সিঙ্ক-সেশনের সংক্ষিপ্ত ফল (UI-লাইনে দেখানোর জন্য)।
class AccountsSyncReport {
  final int pushed;
  final int failed;
  final int pulled;
  final String? note;

  const AccountsSyncReport({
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
    return parts.isEmpty ? 'হিসাব সিঙ্ক হয়ে আছে ✓' : parts.join(' · ');
  }
}

class AccountsService {
  final SyncSettings settings;
  final AccountsDao dao;
  final SyncApi Function()? _apiFactory;
  final int timeoutMs;

  SyncApi? _api;

  AccountsService({
    required this.settings,
    this.dao = const AccountsDao(),
    SyncApi Function()? apiFactory,
    this.timeoutMs = 30000,
  }) : _apiFactory = apiFactory;

  SyncApi get api => _api ??=
      _apiFactory?.call() ?? SyncApi(baseUrl: settings.serverUrl, token: settings.token);

  bool get canSync =>
      settings.serverUrl.trim().isNotEmpty && settings.token.trim().isNotEmpty;

  void close() {
    _api?.dispose();
    _api = null;
  }

  /// পাঠানোর টুকরো: এক কলে সর্বোচ্চ ৫০০ সারি (সার্ভারও ৫০০ পর্যন্ত নেয়)।
  static const int _chunk = 500;

  /// সব অপেক্ষমাণ এন্ট্রি তারিখ ধরে সার্ভারে পাঠায়।
  Future<AccountsPushResult> pushPending() async {
    if (!canSync) {
      return const AccountsPushResult(note: 'লগইন নেই — এন্ট্রি ফোনে জমা আছে');
    }
    final pending = await dao.pendingEntries();
    if (pending.isEmpty) return const AccountsPushResult();

    final byDate = <String, List<AccountEntryLocal>>{};
    for (final e in pending) {
      byDate.putIfAbsent(e.entryDate, () => []).add(e);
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
        try {
          final res = await api.chatPost(
            'account_entry_save.php',
            {
              'date': entry.key,
              'rows': [for (final e in part) e.draft.toApiJson()],
            },
            timeoutMs,
          );
          final ids = res['ids'];
          final errors = res['errors'];
          final done = <String, int?>{};
          final failedUuids = <String>[];
          for (var k = 0; k < part.length; k++) {
            final id = ids is Map ? ids['$k'] ?? ids[k] : null;
            if (id is num && id > 0) {
              done[part[k].clientUuid] = id.toInt();
              pushed++;
            } else {
              failedUuids.add(part[k].clientUuid);
              failed++;
            }
          }
          if (done.isNotEmpty) await dao.markPushed(done);
          if (failedUuids.isNotEmpty) {
            final why = errors is Map
                ? '${errors['0'] ?? errors[0] ?? res['skipped'] ?? ''}'
                : 'সার্ভারে বসেনি';
            note = why.trim().isEmpty ? 'কিছু সারি সার্ভারে বসেনি' : why;
            await dao.markPushFailed(failedUuids, note);
          }
        } on SyncApiException catch (e) {
          final why = e.message.trim().isEmpty ? e.code : e.message;
          await dao.markPushFailed(
              [for (final e2 in part) e2.clientUuid], why);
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
    return AccountsPushResult(pushed: pushed, failed: failed, note: note);
  }

  /// সার্ভারের ক্যাশ (খাত/রুম/চাঁদা) ও এন্ট্রি নামিয়ে লোকালে বসায়।
  ///
  /// ডিফল্ট: চলতি মাস (সার্ভারে ৩৬৫ দিনের ক্ল্যাম্প আছে)।
  Future<AccountsPullResult> pull({
    String? from,
    String? to,
    String className = '',
    String forik = '',
    String kind = '',
    int category = 0,
    int campaign = 0,
  }) async {
    if (!canSync) {
      return const AccountsPullResult(note: 'লগইন নেই — শুধু ফোনের কপি');
    }
    final range = accountsMonthRange();
    final start = from ?? range.from;
    final end = to ?? range.to;
    final query = <String, String>{
      'from': start,
      'to': end,
      if (className.trim().isNotEmpty) 'class': className.trim(),
      if (forik.trim().isNotEmpty) 'forik': forik.trim(),
      if (kind == 'income' || kind == 'expense') 'kind': kind,
      if (category > 0) 'category': '$category',
      if (campaign > 0) 'campaign': '$campaign',
    };
    try {
      final m = await api.chatGet('accounts_pull.php', query, timeoutMs);
      final data = AccountsPullData.fromJson(m);
      final rawEntries = (m['entries'] as List?)
              ?.whereType<Map>()
              .map((r) => r.cast<String, dynamic>())
              .toList() ??
          const <Map<String, dynamic>>[];
      final applied = await dao.applyServerEntries(
        from: data.from.isEmpty ? start : data.from,
        to: data.to.isEmpty ? end : data.to,
        rows: rawEntries,
        className: className,
        forik: forik,
      );
      await dao.replaceCatalog(
        categories: data.categories,
        rooms: data.rooms,
        campaigns: data.campaigns,
        campaignStudents: data.campaignStudents,
      );
      if (data.serverNow.isNotEmpty) {
        await dao.setState('server_now', data.serverNow);
        await dao.setState('last_pull_at', DateTime.now().toIso8601String());
      }
      String? note;
      if (data.truncated) note = 'বেশি এন্ট্রি — প্রথম অংশ দেখানো হলো';
      return AccountsPullResult(
        applied: applied,
        clamped: data.clamped,
        truncated: data.truncated,
        serverNow: data.serverNow.isEmpty ? null : data.serverNow,
        note: note,
      );
    } on SyncApiException catch (e) {
      return AccountsPullResult(
        note: e.isNetwork
            ? 'নেট নেই — ফোনের হিসাবই দেখানো হচ্ছে'
            : (e.message.trim().isEmpty ? e.code : e.message),
      );
    }
  }

  /// push → pull (সার্ভারে এবং ফোনে একই অবস্থা)।
  Future<AccountsSyncReport> sync({
    String? from,
    String? to,
    String className = '',
    String forik = '',
    String kind = '',
    int category = 0,
    int campaign = 0,
  }) async {
    if (!canSync) {
      return const AccountsSyncReport(note: 'লগইন নেই — শুধু ফোনের কপি');
    }
    final push = await pushPending();
    final pullRes = await pull(
      from: from,
      to: to,
      className: className,
      forik: forik,
      kind: kind,
      category: category,
      campaign: campaign,
    );
    return AccountsSyncReport(
      pushed: push.pushed,
      failed: push.failed,
      pulled: pullRes.applied,
      note: push.note ?? pullRes.note,
    );
  }
}
