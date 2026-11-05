import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// P৫ ব্যাকগ্রাউন্ড কল-গার্ডের নেটিভ দরজা (`MainActivity.kt` + `CallGuardService.kt`)।
///
/// একই MethodChannel (`jamiatussunnah_apps/gallery`) — **নতুন প্লাগিন নয়**,
/// কারণ `flutter_foreground_task`/`firebase_messaging` জাতীয় প্যাকেজ যোগ করলে
/// Gradle + Android SDK 37-এর ঝামেলা ফিরে আসে (মাপা: `permission_handler`)।
///
/// সব মেথড **নীরবে ফলব্যাক** (ফেরত `false`/খালি map): টেস্ট-VM/ডেস্কটপে
/// প্লেটফর্ম-চ্যানেল নেই, আর পুরনো Android-ে (API < 26) service-টাই দরকার নেই —
/// চ্যাট/কল তবু চলবে, শুধু "ব্যাকগ্রাউন্ডে ধরে রাখা" গ্যারান্টিটি কমবে।
class CallGuard {
  CallGuard._();

  static const MethodChannel _ch = MethodChannel('jamiatussunnah_apps/gallery');

  /// স্ট্যাটাস — UI-তে কী দেখাবে ঠিক করার জন্য (দেখা মানগুলোই প্রমাণ, ধারণা নয়)।
  ///
  /// `running`/`mode`/`notificationsEnabled`/`fullScreenAllowed`/
  /// `batteryIgnoring`/`rom` — সার্ভার-সাইডে নয়, **ফোনেই** যা সত্য সেটি।
  static Future<Map<String, dynamic>> status() async {
    try {
      final m = await _ch.invokeMapMethod<String, dynamic>('guardStatus');
      return m ?? const {};
    } catch (_) {
      return const {};
    }
  }

  /// service চালু — [call] মডেলে রিংটোন-চ্যানেল + full-screen intent,
  /// [keepalive]-এ শব্দহীন ongoing ব্যাজ।
  static Future<bool> start({required bool call}) async {
    try {
      return await _ch.invokeMethod<bool>('guardStart',
              {'mode': call ? 'call' : 'keepalive'}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stop() async {
    try {
      await _ch.invokeMethod<bool>('guardStop');
    } catch (_) {/* থামানো না-গেলেও অ্যাপ ঠিক আছে */}
  }

  /// লক-স্ক্রিনে রিং UI (অ্যাপ ব্যাকগ্রাউন্ডে থাকলে)।
  static Future<bool> ringNotify({
    required String callId,
    required String title,
    required String body,
  }) async {
    try {
      return await _ch.invokeMethod<bool>('ringNotify',
              {'callId': callId, 'title': title, 'body': body}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> ringCancel() async {
    try {
      await _ch.invokeMethod<bool>('ringCancel');
    } catch (_) {/* নোটিফিকেশন থেকে গেলেও কল-স্টেট মেশিনই ঠিক */}
  }

  /// নেটিভ রিংটোন + লুপ-ভাইব্রেশন (#৮২) — **অ্যাপ সামনে থাকলে** এটিই শব্দ করে
  /// (নোটিফিকেশন-চ্যানেল তখন বাজে না)। ব্যর্থ হলে `false` (ROM/অডিও ফোকাস);
  /// কল-UI তবু দেখাবে। নেটিভে ৪৫ সে.-এর সময়-ক্যাপ আছে, তাই Dart-ই মরে গেলেও
  /// ফোন চিরকাল বাজে না।
  static Future<bool> ringStart() async {
    try {
      return await _ch.invokeMethod<bool>('ringStart') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> ringStop() async {
    try {
      await _ch.invokeMethod<bool>('ringStop');
    } catch (_) {/* থামানো না-গেলেও নেটিভ ক্যাপটি একসময় থামাবে */}
  }

  /// "এই অ্যাপকে ব্যাটারি-অপ্টিমাইজেশন থেকে বাদ দিন?" — সিস্টেম-ডায়ালগ/পাতা।
  static Future<bool> requestIgnoreBattery() async {
    try {
      return await _ch.invokeMethod<bool>('requestIgnoreBattery') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// হুয়াওয়ে/রেডমি অটো-স্টার্ট পাতা (ROM বন্ধ রাখলে রিং-ই আসে না)।
  static Future<bool> openAutostart() async {
    try {
      return await _ch.invokeMethod<bool>('openAutostartSettings') ?? false;
    } catch (_) {
      return false;
    }
  }
}

/// ROM-ভিত্তিক ম্যানুয়াল পথ — সেটিংস-পাতায় দেখানোর টেক্সট।
///
/// কেন হার্ডকোডেড: প্রতিটি নির্মাতা ব্যাটারি-অটোস্টার্ট-কন্ট্রোল আলাদা পাতায়
/// রাখে, আর সেগুলোর Intent-নাম ROM-অনুযায়ী বদলায়। অ্যাপ পাতা খোলার চেষ্টা
/// করে, না-খুললে **যে পথে নিজে খুলতে হবে** সেটি লিখে দেখায় — ব্যবহারকারী
/// যেন "কোনো কিছু হয় না" ভেবে আটকে না থাকেন।
String romGuideText(String rom) {
  switch (rom) {
    case 'huawei':
      return 'হুয়াওয়ে/অনার: সেটিংস → ব্যাটারি → অ্যাপ লঞ্চ ম্যানেজমেন্ট → "ম্য্যানুয়াল" '
          '→ এই অ্যাপের তিনটি সুইচই (অটো-লঞ্চ / সেকেন্ডারি লঞ্চ / হাই-বেটারি-ইউসেজ) '
          'চালু করুন; আর সেটিংস → অ্যাপস → এই অ্যাপ → ব্যাটারি → "অপ্টিমাইজ না"।';
    case 'miui':
      return 'শাওমি/রেডমি: সেটিংস → অ্যাপস → Manage apps → এই অ্যাপ → "Allow '
          'auto-start" চালু; ব্যাটারি → "No restrictions"; আর সিকিউরিটি অ্যাপের '
          'Battery saver-তে এই অ্যাপ বাদ দিন।';
    case 'coloros':
      return 'Oppo/Realme/OnePlus: সেটিংস → Battery → App optimization → এই অ্যাপ '
          '→ "Allow background activity" + Auto-start Management → অন।';
    case 'vivo':
      return 'Vivo: iManager → App Launch management → এই অ্যাপ ম্যানুয়াল-লঞ্চ '
          'চালু; Power saving mode → "Allow background running"।';
    case 'samsung':
      return 'Samsung: Settings → Battery → Background usage limits → "Never '
          'sleeping apps"-এ এই অ্যাপ যোগ করুন।';
    default:
      return 'সেটিংস → অ্যাপস → এই অ্যাপ → ব্যাটারি → "Unrestricted / অপ্টিমাইজ '
          'না" নির্বাচন করুন; থাকলে "Auto-start allow"-ও চালু করুন।';
  }
}

/// ডিবাগ-লগ (কেবল ডিবাগ বিল্ডে) — "রিং এলেও নোটিফিকেশন হয়নি" ধরার জন্য।
void guardLog(String what) {
  if (kDebugMode) debugPrint('call-guard: $what');
}
