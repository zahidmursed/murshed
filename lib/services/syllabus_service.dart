import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/sync_models.dart';
import '../models/syllabus_models.dart';
import 'sync_api.dart';

/// **পাঠ্যসূচি সার্ভিস** — অ্যাডমিন-আপলোড করা ক্লাসভিত্তিক সিলেবাস PDF।
///
/// দুটি কাজ: (১) সার্ভার থেকে তালিকা আনা (ফোনে ক্যাশ রাখা — নেট না থাকলেও
/// শেষ দেখা তালিকা খোলে), (২) নির্দিষ্ট PDF নামিয়ে ডিস্কে রাখা।
///
/// ডিজাইনে ইচ্ছাকৃত সাদাসিধা: কোনো অফলাইন-লেখা নেই (সিলেবাস শুধু-পাঠ্য,
/// অ্যাডমিন একক লেখক), তাই SyncService-এর কিউ-যন্ত্র এখানে লাগে না।
class SyllabusService {
  final SharedPreferences prefs;
  SyllabusService(this.prefs);

  static const String _kCacheList = 'syllabus.cached_list';

  /// নামানো ফাইলগুলোর পথ (`item.id` → absolute path) — শুধু এই সেশনে।
  ///
  /// কেন শুধু মেমোরিতে: `getApplicationDocumentsDirectory()` অ্যাসিঙ্ক্রোনাস,
  /// আর `ListTile`-এ প্রতি ফ্রেমে await করা যায় না। নামানোর সঙ্গে সঙ্গে
  /// পথ এখানে জমা হয়, তাই "নামানো ✓" ব্যাজ সঙ্গে সঙ্গে দেখায়।
  final Map<int, String> _paths = <int, String>{};

  SyncSettings get _settings => SyncSettings.load(prefs);

  SyncApi get _api => SyncApi(
        baseUrl: _settings.serverUrl,
        token: _settings.token,
      );

  /// সার্ভার-ঠিকানা সেট আছে কি না (নেট-কল করার আগে যাচাই)।
  bool get canConnect => _settings.serverUrl.trim().isNotEmpty;

  /// শেষ সফল টান থেকে সংরক্ষিত তালিকা (নেট ছাড়াই)।
  List<SyllabusItem> getCached() {
    final raw = prefs.getString(_kCacheList);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => SyllabusItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// সার্ভার থেকে তালিকা আনে; সফল হলে ক্যাশে রাখে।
  ///
  /// ব্যর্থ হলে (নেট নেই / সার্ভার সমস্যা) ক্যাশ ফেরত দেয় এবং [message]-এ
  /// কারণ জানায় — স্ক্রিন খালি না-দেখিয়ে "পুরনো তালিকা" দেখাতে পারে।
  Future<({List<SyllabusItem> items, bool ok, String message})> fetchList({
    String className = '',
    String forik = '',
  }) async {
    if (!canConnect) {
      final cached = getCached();
      return (
        items: cached,
        ok: false,
        message: cached.isEmpty
            ? 'সার্ভারের ঠিকানা দেওয়া হয়নি — সেটিংসে গিয়ে দিন'
            : 'অফলাইন — সংরক্ষিত তালিকা দেখানো হচ্ছে',
      );
    }
    try {
      final query = <String, String>{};
      if (className.isNotEmpty) query['class'] = className;
      if (forik.isNotEmpty) query['forik'] = forik;

      final res = await _api.chatGet(
          'syllabus_list.php', query.isEmpty ? null : query, 15000);

      if (res['ok'] != true) {
        final cached = getCached();
        return (
          items: cached,
          ok: false,
          message: '${res['message'] ?? res['error'] ?? 'তালিকা আনা যায়নি'}',
        );
      }
      final raw = (res['items'] as List?) ?? const [];
      final items = raw
          .map((e) => SyllabusItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();

      // পুরো তালিকাই ক্যাশ করি (ফিল্টার করা নয়) — পরে অফলাইনে সব দেখানো যায়
      if (className.isEmpty && forik.isEmpty) {
        await prefs.setString(_kCacheList, jsonEncode(raw));
      }
      return (items: items, ok: true, message: '');
    } on SyncApiException catch (e) {
      final cached = getCached();
      return (
        items: cached,
        ok: false,
        message: e.isNetwork
            ? 'সার্ভারে পৌঁছানো যায়নি — সংরক্ষিত তালিকা দেখানো হচ্ছে'
            : e.message,
      );
    } catch (_) {
      return (
        items: getCached(),
        ok: false,
        message: 'অপ্রত্যাশিত সমস্যা — সংরক্ষিত তালিকা দেখানো হচ্ছে',
      );
    }
  }

  /// ফাইল-নাম: `syllabus_<id>_<class>.pdf` — `id` থাকায় প্রতিটি আইটেমের
  /// আলাদা কপি, আর ক্লাস-নাম রাখা হয়েছে যাতে ফাইল-ম্যানেজারে চেনা যায়।
  String _fileName(SyllabusItem item) {
    final safeClass =
        item.className.replaceAll(RegExp(r'[^\w\u0980-\u09FF]+'), '_');
    return 'syllabus_${item.id}_$safeClass.pdf';
  }

  /// নির্দিষ্ট আইটেমের PDF আগেই নামানো আছে কি না (UI-তে "নামানো ✓")।
  ///
  /// ডিস্ক-পথ না জানা অবস্থায় [download]-এর সঙ্গে একই নাম-নিয়ম ব্যবহার
  /// করা হয়, কিন্তু ডকুমেন্ট-ফোল্ডার **সিঙ্ক্রোনাসে** পাওয়া যায় না — তাই
  /// স্ক্রিন প্রথম নামানোর পরে [rememberPath] দিয়ে পথ জমা রাখে; ততক্ষণ
  /// শুধুই false ফেরে (কোনো ভুল ইঙ্গিত নয়)।
  bool isDownloaded(SyllabusItem item) {
    final p = _paths[item.id];
    if (p == null) return false;
    try {
      final f = File(p);
      return f.existsSync() && f.lengthSync() > 0;
    } catch (_) {
      return false;
    }
  }

  /// সফল ডাউনলোডের পথ মনে রাখি (UI-র "নামানো ✓" ব্যাজের জন্য)।
  void rememberPath(SyllabusItem item, String path) {
    _paths[item.id] = path;
  }

  /// নামানো PDF-এর পথ (আগে না-থাকলে null)।
  String? downloadedPath(SyllabusItem item) =>
      isDownloaded(item) ? _paths[item.id] : null;

  /// PDF নামিয়ে ফোনের ডকুমেন্ট-ফোল্ডারে রাখে; পথ ফেরত দেয়।
  ///
  /// ফাইল-নামে `id` থাকে, তাই প্রতিবার নতুন নামায় না-থাকলে আগের কপি
  /// ব্যবহার করা যায় ([force] দিয়ে জোর করে আবার নামানো যায়)।
  Future<({String? path, String message})> download(
    SyllabusItem item, {
    void Function(int received, int total)? onProgress,
    bool force = false,
  }) async {
    if (!canConnect) {
      return (path: null, message: 'সার্ভারের ঠিকানা দেওয়া হয়নি');
    }
    try {
      final dir = await getApplicationDocumentsDirectory();
      final savePath = '${dir.path}/syllabus/${_fileName(item)}';

      if (!force) {
        final existing = _existingFile(savePath);
        if (existing != null) {
          _paths[item.id] = existing;
          return (path: existing, message: '');
        }
      }

      final file = await _api.downloadSyllabus(
        id: item.id,
        savePath: savePath,
        sha256: item.fileSha256.isEmpty ? null : item.fileSha256,
        onProgress: onProgress,
      );
      _paths[item.id] = file.path;
      return (path: file.path, message: '');
    } on SyncApiException catch (e) {
      return (path: null, message: e.message);
    } catch (e) {
      return (path: null, message: 'ডাউনলোড ব্যর্থ: $e');
    }
  }

  /// ফাইল আগেই নামানো আছে কি না (ডিস্কে থাকলে পথ)।
  String? _existingFile(String savePath) {
    try {
      final f = File(savePath);
      if (f.existsSync() && f.lengthSync() > 0) return f.path;
    } catch (_) {
      // ডিস্ক-ত্রুটি হলে নতুন করে নামানোর চেষ্টাই ভালো
    }
    return null;
  }
}
