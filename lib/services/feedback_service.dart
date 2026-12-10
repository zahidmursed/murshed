import 'package:shared_preferences/shared_preferences.dart';

import '../models/feedback_models.dart';
import '../models/sync_models.dart';
import 'sync_api.dart';

class FeedbackService {
  final SharedPreferences prefs;
  FeedbackService(this.prefs);

  SyncSettings get _settings => SyncSettings.load(prefs);

  SyncApi get _api => SyncApi(
        baseUrl: _settings.serverUrl,
        token: _settings.token,
      );

  bool get canConnect =>
      _settings.serverUrl.trim().isNotEmpty;

  /// নতুন অভিযোগ বা পরামর্শ জমা দেওয়া।
  Future<({bool ok, String trackingCode, String message})> submitFeedback({
    required FeedbackType type,
    required FeedbackCategory category,
    required bool isAnonymous,
    required String title,
    required String description,
    String userName = '',
    String userPhone = '',
  }) async {
    if (!canConnect) {
      return (ok: false, trackingCode: '', message: 'সার্ভার অ্যাড্রেস সেট করা নেই। সেটিংসে চেক করুন।');
    }

    try {
      final res = await _api.chatPost('feedback_save.php', {
        'type': type.code,
        'category': category.code,
        'is_anonymous': isAnonymous ? 1 : 0,
        'title': title.trim(),
        'description': description.trim(),
        'user_name': userName.trim(),
        'user_phone': userPhone.trim(),
      }, 8000);

      if (res['ok'] == true) {
        final code = '${res['tracking_code'] ?? ''}';
        // নিজের ট্র্যাকিং কোডগুলো লোকাল ক্যাশে রেখে দেওয়া যায়
        final savedCodes = prefs.getStringList('my_feedback_codes') ?? [];
        if (code.isNotEmpty && !savedCodes.contains(code)) {
          savedCodes.insert(0, code);
          await prefs.setStringList('my_feedback_codes', savedCodes);
        }
        return (ok: true, trackingCode: code, message: 'সফলভাবে জমা হয়েছে। ট্র্যাকিং কোড: $code');
      } else {
        return (ok: false, trackingCode: '', message: '${res['message'] ?? res['error'] ?? 'জমা দেওয়া যায়নি'}');
      }
    } catch (e) {
      return (ok: false, trackingCode: '', message: 'সংযোগ ব্যর্থ হয়েছে: $e');
    }
  }

  /// জমাকৃত অভিযোগ ও পরামর্শের তালিকা নামানো।
  Future<({bool ok, List<FeedbackItem> items, String message})> fetchFeedbacks({String trackingCode = ''}) async {
    if (!canConnect) {
      return (ok: false, items: <FeedbackItem>[], message: 'সার্ভার সংযোগ নেই');
    }

    try {
      final query = trackingCode.trim().isNotEmpty ? {'tracking_code': trackingCode.trim()} : null;
      final res = await _api.chatGet('feedback_pull.php', query, 8000);

      if (res['ok'] == true && res['feedbacks'] is List) {
        final list = (res['feedbacks'] as List)
            .map((e) => FeedbackItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        return (ok: true, items: list, message: 'সফল');
      } else {
        return (ok: false, items: <FeedbackItem>[], message: '${res['error'] ?? 'তালিকা আনা যায়নি'}');
      }
    } catch (e) {
      return (ok: false, items: <FeedbackItem>[], message: 'সংযোগ সমস্যা: $e');
    }
  }
}
