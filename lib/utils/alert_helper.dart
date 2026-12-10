import 'package:flutter/services.dart';

/// বার্তার লাইভ অ্যালার্টের নেটিভ দরজা — `MainActivity.kt`-এর একই
/// MethodChannel (`jamiatussunnah_apps/gallery`) ব্যবহার করে, **নতুন প্লাগিন ছাড়া**।
///
/// কেন প্লাগিন নয়: `flutter_local_notifications`/`audioplayers` যোগ করলে
/// Gradle-এ নতুন নির্ভরতা আর Android SDK 37-এর ঝামেলা ফিরে আসে (মাপা
/// অভিজ্ঞতা: `permission_handler_android` বিল্ড ভেঙেছিল)। শব্দ + ভাইব্রেশন +
/// হেড-আপ — তিনটাই ফ্রেমওয়ার্ক API-তে আছে।
///
/// সব কল **নীরবে ব্যর্থ হলেও চলবে** (ফেরত `false`): টেস্ট-VM/ডেস্কটপে
/// প্লেটফর্ম-চ্যানেল নেই, আর সেটিংসে নোটিফিকেশন বন্ধ থাকলে সিস্টেম আটকায় —
/// তখনও অ্যাপের ভেতরের ব্যানার (`MessageAlertBanner`) অ্যালার্ট দেখায়।
class AlertHelper {
  AlertHelper._();

  static const MethodChannel _ch = MethodChannel('jamiatussunnah_apps/gallery');

  /// নোটিফিকেশন চ্যানেল চলবে কি না (অনুমতি + সেটিংস-চালু দুটোই মিলিয়ে)।
  static Future<bool> notificationsAllowed() async {
    try {
      return await _ch.invokeMethod<bool>('notifPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 'granted' | 'denied' | 'permanentlyDenied' — মাইকের প্যাটার্নেরই মতো
  static Future<String> requestNotifications() async {
    try {
      return (await _ch.invokeMethod<String>('requestNotifPermission')) ?? 'denied';
    } catch (_) {
      return 'denied';
    }
  }

  /// হেড-আপ নোটিফিকেশন (সিস্টেম-সুর + ভাইব্রেশন)। [id] একই থাকলে বার্তা
  /// *আপডেট* হয়, নতুন স্ট্যাক জমা হয় না।
  ///
  /// [notice] = নোটিশ-বোর্ডের আলাদা, **নীরব** চ্যানেল। শব্দ ও স্পন্দন তখন
  /// `noticeAlert()` নিজে করে — নোটিশে দুটি শব্দ একসাথে বাজে না, আর ব্যবহারকারী
  /// চ্যাট-চ্যানেলের সুর বদলালেও নোটিশের «টং» একই থাকে।
  static Future<bool> notifyMessage({
    required String id,
    required String title,
    required String body,
    bool notice = false,
  }) async {
    try {
      return await _ch.invokeMethod<bool>('notifyMessage', {
        'id': id,
        'title': title,
        'body': body,
        if (notice) 'notice': true,
      }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// নতুন নোটিশের নিজস্ব «টং» + এক-ঝাপটা স্পন্দন (নেটিভ ToneGenerator)।
  /// নোটিফিকেশন-অনুমতি বন্ধ থাকলেও কাজ করে — অ্যাপ প্রসেস বেঁচে থাকলেই।
  /// নেটিভ পথ না-থাকলে (ডেস্কটপ/পুরোনো বিল্ড) `false`।
  static Future<bool> noticeAlert({int ms = 320}) async {
    try {
      return await _ch.invokeMethod<bool>('noticeAlert', {'ms': ms}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// নোটিফিকেশন বন্ধ থাকা ফোনে অন্তত স্পন্দন — ছোট, ব্যাটারি-বান্ধব
  static Future<void> vibrate([int ms = 220]) async {
    try {
      await _ch.invokeMethod<void>('vibrate', {'ms': ms});
    } catch (_) {/* ভাইব্রেশন ছাড়া ডিভাইসেও চ্যাট চলবে */}
  }
}
