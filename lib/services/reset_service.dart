/// **S2 — নতুন মাদ্রাসার সেটআপ (রিসেট)**: ডেটাবেস + (চাইলে) ডিস্কের ফাইল +
/// (চাইলে) প্রিফস — তিনটিই এক জায়গা থেকে, নিরাপদ ক্রমে।
///
/// ## ক্রম কেন এইরকম
/// 1. **DB আগে, ফাইল পরে** — উল্টো করলে DB ব্যর্থ হলে ফাইল-হীন রেকর্ড পড়ে থাকত
///    (ছবি নেই অথচ "তোলা" দেখায়)। ফাইল-হীন ফাইল (orphan) নিরীহ।
/// 2. **প্রিফস সবশেষে** — ট্রায়াল-স্ট্যাম্প কখনো মুছে যায় না, নইলে রিসেট করে
///    ট্রায়াল আবার শুরু হয়ে যেত।
/// 3. **অটো-ব্যাকআপ কলারের দায়িত্ব** (`settings_screen`) — নীতি ২ দেখুন।
library;

import 'package:shared_preferences/shared_preferences.dart';

import '../db/database_helper.dart';
import '../utils/task_controller.dart';
import 'app_boot.dart';
import 'storage_service.dart';

/// রিসেটের ফলাফল (UI-তে দেখানোর জন্য)।
class ResetResult {
  const ResetResult({
    required this.scope,
    required this.filesDeleted,
    required this.filesRemoved,
    required this.prefsCleared,
    required this.needsOnboarding,
  });

  final ResetScope scope;

  /// ডিস্কের ছবি/ডক ফাইলও মুছে ফেলা হয়েছে কি না।
  final bool filesDeleted;

  /// মুছে ফেলা ফাইলের সংখ্যা (ফাইল-ডিলিট না করলে ০)।
  final int filesRemoved;

  /// কতটি প্রিফস-কী মুছে ফেলা হলো (ট্রায়াল-কী বাদে)।
  final int prefsCleared;

  /// রিসেটের পর ওনবোর্ডিং আবার দেখা দরকার কি না।
  final bool needsOnboarding;
}

class ResetService {
  ResetService._();

  /// রিসেটের পরেও যে প্রিফস-কী **কখনো** মুছবে না (ট্রায়াল/লাইসেন্স)।
  static const Set<String> keepPrefs = {
    'trial_started_at_v1',
    'trial_last_seen_at_v1',
  };

  /// স্তরভেদে রিসেট চালায়।
  ///
  /// * [deleteFiles] — `true` হলে ডিস্কের ছবি/ডক/লোগো ফাইলও মুছে যায়
  ///   (UI-তে আলাদা চেকবক্স; শুধু `everything`/`freshMadrasa`-এ অর্থবহ)
  /// * [task] — S6 ক্যানসেল/প্রগ্রেস: DB-লেখা শুরুর **আগে** বাতিল করা যায়
  static Future<ResetResult> reset({
    required SharedPreferences? prefs,
    ResetScope scope = ResetScope.freshMadrasa,
    bool deleteFiles = false,
    TaskController? task,
  }) async {
    task?.setTotal(3);
    task?.checkpoint();

    // ১) ডেটাবেস (এক ট্রানজ্যাকশন)
    await DatabaseHelper.instance.resetAllData(scope, task: task);
    task?.progress(2);

    // ২) ডিস্কের ফাইল — DB রিসেট সফল হওয়ার পরেই (নিরাপদ ক্রম)
    var removed = 0;
    if (deleteFiles && scope != ResetScope.listsOnly) {
      removed = await StorageService.purgeAllFiles();
    }

    // ৩) প্রিফস — কেবল সম্পূর্ণ রিসেটে (ট্রায়াল-কী অটুট)
    var cleared = 0;
    if (scope == ResetScope.everything) {
      cleared = await _clearPrefs(prefs);
    }

    // ওনবোর্ডিং আবার দেখাতে হবে (listsOnly-তে নয়)
    final needOnboarding = scope != ResetScope.listsOnly;
    if (needOnboarding) await AppBoot.setOnboarded(false);
    task?.progress(3);

    return ResetResult(
      scope: scope,
      filesDeleted: deleteFiles && scope != ResetScope.listsOnly,
      filesRemoved: removed,
      prefsCleared: cleared,
      needsOnboarding: needOnboarding,
    );
  }

  /// প্রিফস-কী মুছে ফেলা — ট্রায়াল-স্ট্যাম্প বাদে (`everything`-এর জন্য)।
  static Future<int> _clearPrefs(SharedPreferences? prefs) async {
    if (prefs == null) return 0;
    var n = 0;
    for (final k in prefs.getKeys().toList()) {
      if (keepPrefs.contains(k)) continue;
      await prefs.remove(k);
      n++;
    }
    return n;
  }
}
