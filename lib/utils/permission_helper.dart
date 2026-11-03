import 'package:flutter/services.dart';

/// মাইক পারমিশনের ফল — UI তে সঠিক বার্তা দিতে (F৪)।
enum MicResult { granted, denied, permanentlyDenied, unsupported }

/// ক্যামেরা পারমিশনের ফল — P৬ ভিডিও কলের জন্য।
enum CameraResult { granted, denied, permanentlyDenied, unsupported }

/// নেটিভ পারমিশন — **একক MethodChannel** (`MainActivity.kt`)।
///
/// কেন নেটিভ: `permission_handler_android` প্যাকেজ-সংস্করণ **Android SDK 37**
/// চায়, যে SDK এখনো নেই (`Failed to find target with hash string
/// 'android-37'` — পূর্ব-ত্রুটি)। নতুন প্যাকিং ছাড়াই SDK + ব্যবহারকারী-
/// সম্মতির ইন্টারফেস পাওয়া যায়; এখানে চ্যানেল `jamiatussunnah_apps/gallery`
/// ব্যবহার করা হয়: `hasMicPermission`, `requestMicPermission`,
/// `hasCameraPermission`, `requestCameraPermission`, `openAppSettings`।
class PermissionHelper {
  PermissionHelper._();

  static const _channel = MethodChannel('jamiatussunnah_apps/gallery');

  // ─────────────────────────────────────── মাইক্রোফোন ───────────────────────

  /// মাইক অনুমতি আছে কি না (রানটাইম-চেক, UI-তে দেখানোর আগে)।
  static Future<bool> hasMicrophone() async {
    try {
      final v = await _channel.invokeMethod<bool>('hasMicPermission');
      return v ?? false;
    } catch (_) {
      // ডেস্কটপ/টেস্ট-VM-এ চ্যানেল নেই → বিফলতা নয়, শুধু অনুপলব্ধ
      return false;
    }
  }

  /// অনুরোধ-ফলাফল [MicResult.denied] → একবার প্রত্যাখ্যাত;
  /// [MicResult.permanentlyDenied] → স্থায়ী ([openAppSettings])।
  static Future<MicResult> requestMicrophone() async {
    try {
      final v = await _channel.invokeMethod<String>('requestMicPermission');
      return switch (v) {
        'granted' => MicResult.granted,
        'denied' => MicResult.denied,
        'permanentlyDenied' => MicResult.permanentlyDenied,
        _ => MicResult.unsupported,
      };
    } catch (_) {
      return MicResult.unsupported;
    }
  }

  /// UI-তে দেখানো বার্তা (মাইক পারমিশন)।
  static String message(MicResult r) => switch (r) {
        MicResult.granted => '',
        MicResult.denied => 'মাইকের অনুমতি না দিলে কল করা যাবে না',
        MicResult.permanentlyDenied =>
          'মাইক অনুমতি বন্ধ — সেটিংস থেকে চালু করে আসুন',
        MicResult.unsupported => 'এ ডিভাইসে মাইক পাওয়া যায়নি',
      };

  // ─────────────────────────────────────── ক্যামেরা ──────────────────────────

  /// ক্যামেরা অনুমতি আছে কি না (P৬ ভিডিও কল)।
  static Future<bool> hasCamera() async {
    try {
      final v = await _channel.invokeMethod<bool>('hasCameraPermission');
      return v ?? false;
    } catch (_) {
      return false;
    }
  }

  /// ক্যামেরা পারমিশন অনুরোধ (P৬ ভিডিও কল)।
  static Future<CameraResult> requestCamera() async {
    try {
      final v = await _channel.invokeMethod<String>('requestCameraPermission');
      return switch (v) {
        'granted' => CameraResult.granted,
        'denied' => CameraResult.denied,
        'permanentlyDenied' => CameraResult.permanentlyDenied,
        _ => CameraResult.unsupported,
      };
    } catch (_) {
      return CameraResult.unsupported;
    }
  }

  /// UI-তে দেখানো বার্তা (ক্যামেরা পারমিশন)।
  static String cameraMessage(CameraResult r) => switch (r) {
        CameraResult.granted => '',
        CameraResult.denied => 'ক্যামেরার অনুমতি না দিলে ভিডিও কল করা যাবে না',
        CameraResult.permanentlyDenied =>
          'ক্যামেরা অনুমতি বন্ধ — সেটিংস থেকে চালু করে আসুন',
        CameraResult.unsupported => 'এ ডিভাইসে ক্যামেরা পাওয়া যায়নি',
      };

  // ─────────────────────────────────────── সেটিংস ────────────────────────────

  /// অ্যাপ-সেটিংস খোলা — permanentlyDenied-এ দেখানো হয়
  /// (ব্যবহারকারী অনুমতি ম্যানুয়ালি দিতে পারেন)।
  static Future<bool> openAppSettings() async {
    try {
      final v = await _channel.invokeMethod<bool>('openAppSettings');
      return v ?? false;
    } catch (_) {
      return false;
    }
  }
}
