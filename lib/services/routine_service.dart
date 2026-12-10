import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/routine_models.dart';
import '../models/sync_models.dart';
import 'sync_api.dart';

class RoutineService {
  final SharedPreferences prefs;
  RoutineService(this.prefs);

  static const String _kCachedPeriods = 'routine.cached_periods';
  static const String _kCachedRoutines = 'routine.cached_routines';

  SyncSettings get _settings => SyncSettings.load(prefs);

  SyncApi get _api => SyncApi(
        baseUrl: _settings.serverUrl,
        token: _settings.token,
      );

  bool get canConnect => _settings.serverUrl.trim().isNotEmpty;

  /// লোকাল ক্যাশ থেকে পিরিয়ড লোড
  List<RoutinePeriod> getCachedPeriods() {
    final raw = prefs.getString(_kCachedPeriods);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list.map((e) => RoutinePeriod.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    } catch (_) {
      return [];
    }
  }

  /// লোকাল ক্যাশ থেকে রুটিন লোড
  List<ClassRoutineItem> getCachedRoutines() {
    final raw = prefs.getString(_kCachedRoutines);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list.map((e) => ClassRoutineItem.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    } catch (_) {
      return [];
    }
  }

  /// সার্ভার থেকে রুটিন ও পিরিয়ড সিঙ্ক করে ক্যাশে রাখা
  Future<({bool ok, List<RoutinePeriod> periods, List<ClassRoutineItem> routines, String message})> fetchRoutines({
    String className = '',
    String forik = '',
    String teacher = '',
  }) async {
    if (!canConnect) {
      // অফলাইন মোড — ক্যাশ থেকে রিটার্ন
      return (
        ok: true,
        periods: getCachedPeriods(),
        routines: getCachedRoutines(),
        message: 'অফলাইন মোড (ক্যাশ প্রদর্শিত হচ্ছে)',
      );
    }

    try {
      final query = <String, String>{};
      if (className.isNotEmpty) query['class'] = className;
      if (forik.isNotEmpty) query['forik'] = forik;
      if (teacher.isNotEmpty) query['teacher'] = teacher;

      final res = await _api.chatGet('routine_pull.php', query.isEmpty ? null : query, 8000);

      if (res['ok'] == true) {
        final periodsRaw = res['periods'] as List? ?? [];
        final routinesRaw = res['routines'] as List? ?? [];

        final periods = periodsRaw
            .map((e) => RoutinePeriod.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        final routines = routinesRaw
            .map((e) => ClassRoutineItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();

        // পুরো ডাটা ক্যাশে সেভ (ফিল্টার ছাড়া হলে)
        if (className.isEmpty && forik.isEmpty && teacher.isEmpty) {
          await prefs.setString(_kCachedPeriods, jsonEncode(periodsRaw));
          await prefs.setString(_kCachedRoutines, jsonEncode(routinesRaw));
        }

        return (ok: true, periods: periods, routines: routines, message: 'সফল');
      } else {
        return (
          ok: false,
          periods: getCachedPeriods(),
          routines: getCachedRoutines(),
          message: '${res['error'] ?? 'রুটিন লোড হয়নি'}',
        );
      }
    } catch (e) {
      // নেটওয়ার্ক ত্রুটি হলেও ক্যাশ দেখাবে
      return (
        ok: false,
        periods: getCachedPeriods(),
        routines: getCachedRoutines(),
        message: 'সার্ভার সংযোগ সমস্যা। ক্যাশ দেখানো হচ্ছে।',
      );
    }
  }
}
