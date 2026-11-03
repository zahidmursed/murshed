import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// ছবি ফোনের গ্যালারিতে (Pictures/DakhilaCamera) সেভ/ডিলিট —
/// native MediaStore ব্যবহার করে (android/.../MainActivity.kt)।
/// Android 10+ এ নিজের সেভ করা ফাইলে কোনো permission লাগে না;
/// Android 9-এ WRITE_EXTERNAL_STORAGE (best-effort)।
class GallerySaver {
  static const MethodChannel _channel = MethodChannel('jamiatussunnah_apps/gallery');
  static const String album = 'DakhilaCamera';

  /// ছবিটি গ্যালারিতে সেভ/আপডেট করে (একই নামের আগের এন্ট্রি replace হয়)।
  /// Native side URI (String) ফেরত দেয়। ব্যর্থ হলে false —
  /// অ্যাপ-ফোল্ডারের কপি নিরাপদ থাকে।
  static Future<bool> saveToGallery({
    required String filePath,
    required String fileName,
  }) async {
    try {
      final uri = await _channel.invokeMethod<String>('saveToGallery', {
        'path': filePath,
        'fileName': fileName,
        'album': album,
      });
      return uri != null && uri.isNotEmpty;
    } catch (e) {
      // PlatformException/TypeError — যেকোনো ব্যর্থতায় ক্যাপচার ফ্লো চলবে
      debugPrint('Gallery save failed: $e');
      return false;
    }
  }

  /// গ্যালারি থেকে এই দাখিলার ছবি মুছে দেয় (নিজের সেভ করা এন্ট্রি)।
  /// Native side মোছা এন্ট্রির সংখ্যা (int) ফেরত দেয় — exception না হলেই সফল।
  static Future<bool> deleteFromGallery({required String fileName}) async {
    try {
      await _channel.invokeMethod<dynamic>('deleteFromGallery', {
        'fileName': fileName,
        'album': album,
      });
      return true;
    } catch (e) {
      debugPrint('Gallery delete failed: $e');
      return false;
    }
  }

  /// গ্যালারির Pictures/DakhilaCamera-তে থাকা ফাইলনামগুলো (পুরনো ছবি রিকভারি)।
  /// PlatformException (PERMISSION_DENIED) propagate হয় — UI দেখাবে।
  static Future<List<String>> listGalleryPhotos() async {
    try {
      final names =
          await _channel.invokeMethod<List<dynamic>>('listGalleryPhotos');
      return names?.cast<String>() ?? const [];
    } on PlatformException {
      rethrow; // PERMISSION_DENIED — settings-এ দেখানো হয়
    } on MissingPluginException {
      debugPrint('GallerySaver: platform channel not available');
      return const [];
    }
  }

  /// গ্যালারির কপি থেকে অ্যাপ ডিরেক্টরিতে ফাইল ফেরত আনে (রিকভারি)।
  static Future<bool> copyGalleryPhoto({
    required String fileName,
    required String destPath,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>('copyGalleryPhoto', {
        'fileName': fileName,
        'destPath': destPath,
      });
      return ok ?? false;
    } on PlatformException catch (e) {
      debugPrint('Gallery copy failed: ${e.code} ${e.message}');
      return false;
    } on MissingPluginException {
      debugPrint('GallerySaver: platform channel not available');
      return false;
    }
  }

  /// যেকোনো এক্সপোর্ট ফাইল (ZIP/PDF/CSV) সিস্টেম শেয়ার শিটে পাঠায়
  /// (native FileProvider intent — MainActivity.kt)।
  /// সিস্টেম ভিউয়ারে ফাইল খোলে (PDF/ইমেজ — native ACTION_VIEW)।
  static Future<bool> viewFile({
    required String path,
    String mime = '*/*',
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>('viewFile', {
        'path': path,
        'mime': mime,
      });
      return ok ?? false;
    } on PlatformException catch (e) {
      debugPrint('View file failed: ${e.code} ${e.message}');
      return false;
    } on MissingPluginException {
      debugPrint('GallerySaver: platform channel not available');
      return false;
    }
  }

  /// এক্সপোর্ট ফাইল (ZIP/PDF/CSV) সিস্টেম শেয়ার শিটে পাঠায়।
  static Future<bool> shareFile({
    required String path,
    String mime = '*/*',
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>('shareFile', {
        'path': path,
        'mime': mime,
      });
      return ok ?? false;
    } catch (e) {
      debugPrint('Share file failed: $e');
      return false;
    }
  }

  /// রিপোর্ট ফরমের মতো টেক্সট সিস্টেম শেয়ার শিটে পাঠায় (WhatsApp/SMS ইত্যাদি)।
  static Future<bool> shareText({required String text}) async {
    try {
      final ok = await _channel.invokeMethod<bool>('shareText', {'text': text});
      return ok ?? false;
    } catch (e) {
      debugPrint('Share text failed: $e');
      return false;
    }
  }

  /// অ্যাপের প্যাকেজ তথ্য (সংস্করণ নাম ও বিল্ড কোড)
  static Future<Map<String, dynamic>?> getAppVersion() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getAppVersion');
      return res;
    } catch (e) {
      debugPrint('Get app version failed: $e');
      return null;
    }
  }

  /// সংবেদনশীল মান Android Keystore-তে এনক্রিপ্ট করে দেয় (AES-256/GCM)।
  ///
  /// কী হার্ডওয়্যার-ব্যাকড Keystore-এ থাকে, অ্যাপের বাইরে আসে না — তাই
  /// SharedPreferences-এ ফাইল/ডাম্প চুরি হলেও পাসওয়ার্ড পড়া যায় না।
  /// Keystore অনুপলব্ধ না হলে (টেস্ট/ডেস্কটপ) null — তখন কলার প্লেইনটেক্সটে
  /// লেখা হয় না, বরং কলার নিজে সিদ্ধান্ত নেয়।
  static Future<String?> secureStore(String value) async {
    try {
      return await _channel.invokeMethod<String>('secureStore', {'value': value});
    } catch (e) {
      debugPrint('secureStore unavailable: $e');
      return null;
    }
  }

  /// Keystore-এ রাখা সাইফারটেক্সট আবার পড়ে।
  /// কী না থাকলে/বদলে গেলে/ট্যাগ না মিললে null (ত্রুটি ছোঁড়ে না)।
  static Future<String?> secureRead(String payload) async {
    try {
      return await _channel.invokeMethod<String>('secureRead', {'value': payload});
    } catch (e) {
      debugPrint('secureRead unavailable: $e');
      return null;
    }
  }

  /// ডাউনলোড করা APK ইনস্টলার চালু করে।
  static Future<bool> installApk({required String path}) async {
    try {
      final ok = await _channel.invokeMethod<bool>('installApk', {'path': path});
      return ok ?? false;
    } on PlatformException catch (e) {
      debugPrint('Install APK failed: ${e.code} ${e.message}');
      return false;
    } on MissingPluginException {
      debugPrint('GallerySaver: platform channel not available');
      return false;
    } catch (e) {
      debugPrint('Install APK failed: $e');
      return false;
    }
  }

  /// ইউজার একটি ফোল্ডার বাছে (SAF) — নেটিভ সাইড সেই ফোল্ডারের ফাইলগুলো
  /// অ্যাপ ক্যাশের folder_import/ ডিরেক্টরিতে কপি (স্টেজ) করে।
  /// রিটার্ন: null = বাতিল, -1 = ব্যর্থ, অন্যথায় স্টেজ হওয়া ফাইলসংখ্যা।
  static Future<int?> pickAndStageFolder() async {
    try {
      return await _channel.invokeMethod<int>('pickAndStageFolder');
    } on PlatformException catch (e) {
      debugPrint('Folder stage failed: ${e.code} ${e.message}');
      return -1;
    } on MissingPluginException {
      debugPrint('GallerySaver: platform channel not available');
      return -1;
    }
  }
}
