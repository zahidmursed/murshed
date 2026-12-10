import 'package:shared_preferences/shared_preferences.dart';

import '../models/sync_models.dart';
import '../models/tambih_models.dart';
import 'sync_api.dart';

/// তাম্বীহ API ক্লায়েন্ট — api/tambih_*.php (টোকেন-গার্ডেড)।
/// সার্ভার-সাইডে একই স্কোপ-নিয়ম (ustaz=অ্যাসাইনড ক্লাস, ২৪h delete)।
class TambihService {
  final SharedPreferences prefs;
  TambihService(this.prefs);

  SyncSettings get _settings => SyncSettings.load(prefs);
  SyncApi get _api =>
      SyncApi(baseUrl: _settings.serverUrl, token: _settings.token);

  bool get canConnect =>
      _settings.serverUrl.trim().isNotEmpty && _settings.isLoggedIn;

  String _err(Map<String, dynamic> res, String fallback) =>
      '${res['message'] ?? res['error'] ?? fallback}';

  Future<TambihMeta?> fetchMeta() async {
    if (!canConnect) return null;
    try {
      final res = await _api.chatGet('tambih_meta.php', null, 10000);
      if (res['ok'] == true) return TambihMeta.fromJson(res);
    } catch (_) {}
    return null;
  }

  Future<({bool ok, List<TambihItem> rows, int page, int pages, int total,
      String message})> fetchList(Map<String, String> query) async {
    if (!canConnect) {
      return (ok: false, rows: const <TambihItem>[], page: 1, pages: 1, total: 0,
          message: 'সার্ভারে লগইন/সংযোগ নেই');
    }
    try {
      final res = await _api.chatGet('tambih_pull.php', query, 15000);
      if (res['ok'] == true) {
        final List<TambihItem> rows = (res['rows'] as List? ?? const [])
            .map<TambihItem>((e) => TambihItem.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList();
        return (
          ok: true,
          rows: rows,
          page: int.tryParse('${res['page'] ?? 1}') ?? 1,
          pages: int.tryParse('${res['pages'] ?? 1}') ?? 1,
          total: int.tryParse('${res['total'] ?? 0}') ?? 0,
          message: '',
        );
      }
      return (ok: false, rows: const <TambihItem>[], page: 1, pages: 1, total: 0,
          message: _err(res, 'তালিকা আনা যায়নি'));
    } catch (e) {
      return (ok: false, rows: const <TambihItem>[], page: 1, pages: 1, total: 0,
          message: 'সংযোগ সমস্যা: $e');
    }
  }

  Future<List<TambihStudentHit>> searchStudents(String q) async {
    if (!canConnect || q.trim().isEmpty) return const [];
    try {
      final res = await _api.chatGet(
          'tambih_student_search.php', {'q': q.trim()}, 10000);
      if (res['ok'] == true) {
        return (res['rows'] as List? ?? [])
            .map((e) => TambihStudentHit.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  /// SMS/WhatsApp মেসেজ প্রিভিউ — কিছু পাঠায় না।
  Future<({bool ok, String mobile, String message, String waMessage,
      String waLink, String error})> preview({
    required String dakhila,
    int? categoryId,
    int? actionId,
    required String date,
  }) async {
    if (!canConnect) {
      return (ok: false, mobile: '', message: '', waMessage: '', waLink: '',
          error: 'সার্ভারে লগইন/সংযোগ নেই');
    }
    try {
      final res = await _api.chatPost('tambih_preview.php', {
        'dakhila': dakhila,
        'category_id': categoryId ?? 0,
        'action_id': actionId ?? '',
        'date': date,
      }, 10000);
      if (res['ok'] == true) {
        return (
          ok: true,
          mobile: '${res['mobile'] ?? ''}',
          message: '${res['message'] ?? ''}',
          waMessage: '${res['wa_message'] ?? ''}',
          waLink: '${res['wa_link'] ?? ''}',
          error: '',
        );
      }
      return (ok: false, mobile: '', message: '', waMessage: '', waLink: '',
          error: _err(res, 'প্রিভিউ পাওয়া যায়নি'));
    } catch (e) {
      return (ok: false, mobile: '', message: '', waMessage: '', waLink: '',
          error: 'সংযোগ সমস্যা: $e');
    }
  }

  /// নতুন তাম্বীহ সেভ — রিটার্নে WhatsApp লিংক (ম্যানুয়াল পাঠানো)।
  Future<({bool ok, int id, String waLink, String waMessage, bool smsSent,
      String message})> save({
    required String dakhila,
    required int categoryId,
    required String severity,
    required String description,
    int? actionId,
    String actionDetails = '',
    String internalNote = '',
    String date = '',
    bool followupOn = false,
    String followupDate = '',
    bool sendSms = false,
  }) async {
    if (!canConnect) {
      return (ok: false, id: 0, waLink: '', waMessage: '', smsSent: false,
          message: 'সার্ভারে লগইন/সংযোগ নেই');
    }
    try {
      final res = await _api.chatPost('tambih_save.php', {
        'dakhila': dakhila,
        'category_id': categoryId,
        'severity': severity,
        'description': description,
        'action_id': actionId ?? '',
        'action_details': actionDetails,
        'internal_note': internalNote,
        'date': date,
        'followup_on': followupOn ? 1 : 0,
        'followup_date': followupDate,
        'send_sms': sendSms ? 1 : 0,
      }, 20000);
      if (res['ok'] == true) {
        return (
          ok: true,
          id: (res['id'] as num? ?? 0).toInt(),
          waLink: '${res['wa_link'] ?? ''}',
          waMessage: '${res['wa_message'] ?? ''}',
          smsSent: res['sms_sent'] == true,
          message: '',
        );
      }
      return (ok: false, id: 0, waLink: '', waMessage: '', smsSent: false,
          message: _err(res, 'সংরক্ষণ ব্যর্থ'));
    } catch (e) {
      return (ok: false, id: 0, waLink: '', waMessage: '', smsSent: false,
          message: 'সংযোগ সমস্যা: $e');
    }
  }

  Future<TambihDetail?> fetchDetail(int id) async {
    if (!canConnect) return null;
    try {
      final res =
          await _api.chatGet('tambih_detail.php', {'id': '$id'}, 12000);
      if (res['ok'] == true) return TambihDetail.fromJson(res);
    } catch (_) {}
    return null;
  }

  Future<({bool ok, String message})> update(Map<String, dynamic> body) async {
    if (!canConnect) {
      return (ok: false, message: 'সার্ভারে লগইন/সংযোগ নেই');
    }
    try {
      final res = await _api.chatPost('tambih_update.php', body, 12000);
      return res['ok'] == true
          ? (ok: true, message: 'সম্পন্ন')
          : (ok: false, message: _err(res, 'আপডেট ব্যর্থ'));
    } catch (e) {
      return (ok: false, message: 'সংযোগ সমস্যা: $e');
    }
  }

  Future<({bool ok, String message})> delete(int id,
      {String action = 'delete'}) async {
    if (!canConnect) {
      return (ok: false, message: 'সার্ভারে লগইন/সংযোগ নেই');
    }
    try {
      final res = await _api.chatPost('tambih_delete.php',
          {'id': id, 'action': action}, 12000);
      return res['ok'] == true
          ? (ok: true, message: 'সম্পন্ন')
          : (ok: false, message: _err(res, 'ব্যর্থ'));
    } catch (e) {
      return (ok: false, message: 'সংযোগ সমস্যা: $e');
    }
  }
}
