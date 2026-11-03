/// প্রথম ফ্রেমের জন্য **হালকা বুট-ক্যাশ** — DB খোলার আগেই স্ক্রিন-সিদ্ধান্ত।
///
/// কেন দরকার: আগে `ListScreen` প্রথমে একটি পূর্ণ-স্ক্রিন স্পিনার দেখিয়ে DB-র
/// `app_meta` পড়ত (`isOnboarded()`), তারপর হয় ওনবোর্ডিং নয় তালিকা দেখাত — ফলে
/// অ্যাপ খুললেই ফাঁকা স্পিনার। এখন `main()`-এ শুধু প্রিফস থেকে দুটি মান পড়া হয়
/// (কোনো DB-কল নেই), তাই **প্রথম ফ্রেমেই** সঠিক স্ক্রিন আঁকা যায়; আর আসল
/// DB-যাচাই চলে ব্যাকগ্রাউন্ডে (`ListScreen._verifyOnboarding`) — অমিল হলে স্ক্রিন
/// বদলে যায়।
///
/// ⚠️ এখানকার মান **ক্যাশ**, সত্য নয় — সত্য সবসময় DB (`app_meta.onboarding_done`
/// ও `institute_name`)।
library;

import 'package:shared_preferences/shared_preferences.dart';

class AppBoot {
  AppBoot._();

  static const String _kOnboarded = 'boot_onboarded_v1';
  static const String _kInstitute = 'boot_institute_v1';

  static SharedPreferences? _prefs;

  /// ওনবোর্ডিং হয়ে গেছে কি না (ক্যাশ) — ফ্রেশ ইনস্টলে `false`।
  static bool onboarded = false;

  /// প্রতিষ্ঠানের নাম (ক্যাশ) — AppBar-এ প্রথম ফ্রেমেই দেখানো যায়।
  static String instituteName = '';

  /// `main()`-এ `runApp`-এর আগে একবার ডাকতে হয়।
  static Future<void> load(SharedPreferences prefs) async {
    _prefs = prefs;
    onboarded = prefs.getBool(_kOnboarded) ?? false;
    instituteName = prefs.getString(_kInstitute) ?? '';
  }

  /// ওনবোর্ডিং-অবস্থা ক্যাশে লেখা (DB-র সত্য জানার পরপরই)।
  static Future<void> setOnboarded(bool value) async {
    onboarded = value;
    await _prefs?.setBool(_kOnboarded, value);
  }

  /// প্রতিষ্ঠানের নাম ক্যাশে লেখা।
  static Future<void> setInstituteName(String value) async {
    instituteName = value;
    await _prefs?.setString(_kInstitute, value);
  }
}
