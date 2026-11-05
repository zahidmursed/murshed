import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart'
    show ChangeNotifier, debugPrint;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/database_helper.dart';
import '../models/document.dart';
import '../models/sync_models.dart';
import '../models/teacher.dart';
import '../models/teacher_document.dart';
import '../providers/teacher_provider.dart';
import '../utils/gallery_saver.dart';
import '../utils/task_controller.dart';
import 'storage_service.dart';
import 'sync_api.dart';
import 'sync_diagnostics.dart';

/// সিঙ্ক-ইঞ্জিনের অবস্থা (UI-তে দেখানোর জন্য)।
enum SyncPhase { notConfigured, offline, idle, pulling, downloading, uploading }

/// S2: অফলাইন-ফার্স্ট সিঙ্ক ইঞ্জিন।
///
/// নীতি: **অ্যাপ কখনো নেটওয়ার্ক-বাধ্য নয়**। লগইন না থাকলে/সার্ভার না মিললে
/// সব কাজ আগের মতোই ফোনে হয়; সুযোগ পেলেই (ওয়াইফাই + অ্যাপ চালু) সার্ভারের
/// সাথে মিলিয়ে নেয়।
///
/// * **pull** — সার্ভারের ছাত্র-তালিকা/ডক-রেজিস্ট্রি নামায় (delta: `lastSyncAt`),
///   এখন সঙ্গে **শিক্ষক-তালিকা ও তাঁদের ছবির মেটাডেটাও** (v16)
/// * **push** — `sync_state != 'synced'` ছবিগুলো সার্ভারে ওঠায় (sha256 dedup),
///   একইভাবে ক্যামেরায় তোলা **শিক্ষক-ছবি** (`pending`) ওঠে
/// * **pushStudents** — admin চাইলে পুরো তালিকা সার্ভারে বসায়
class SyncService extends ChangeNotifier {
  SyncService({
    required SharedPreferences prefs,
    DatabaseHelper? db,
    TeacherProvider? teachers,
  })  : _prefs = prefs,
        _db = db ?? DatabaseHelper.instance,
        _teachers = teachers {
    _settings = SyncSettings.load(prefs);
  }

  final SharedPreferences _prefs;
  final DatabaseHelper _db;

  /// শিক্ষক-তালিকার প্রোভাইডার (ঐচ্ছিক) — pull-এ শিক্ষক-ছবির তথ্য এলে
  /// ইন-মেমরি তালিকা সঙ্গে সঙ্গে হালনাগাদ হয়, নইলে ডক-লেভেলেই কাজ হয়
  /// (আগের ফোনে প্রোভাইডার না থাকলেও সিঙ্ক ভাঙবে না)।
  final TeacherProvider? _teachers;

  late SyncSettings _settings;
  SyncSettings get settings => _settings;

  SyncPhase _phase = SyncPhase.notConfigured;
  SyncPhase get phase => _phase;

  bool _busy = false;
  bool get isBusy => _busy;

  String _status = '';
  String get status => _status;

  String _lastError = '';
  String get lastError => _lastError;

  /// বর্তমান ধাপের প্রগতি (AppBar ব্যাজ + determinate বার)।
  SyncProgress _progress = SyncProgress.empty;
  SyncProgress get progress => _progress;

  /// সিঙ্ক-সেশন শুরুতে ধাপ-গণনা রিসেট করে (মোট ধাপ ধাপে ধাপে বাড়ে)।
  void _beginSteps() {
    _progress = const SyncProgress(step: 0, totalSteps: 0);
    notifyListeners();
  }

  /// একটি ধাপ শুরু (মোট ধাপ এক বাড়ে)। [total] = এই ধাপে কতটি কাজ।
  void _step(String label, {int done = 0, int total = 0}) {
    _progress = SyncProgress(
      step: _progress.step + 1,
      totalSteps: _progress.totalSteps + 1,
      done: done,
      total: total,
      label: label,
    );
    notifyListeners();
  }

  /// চলমান ধাপের অগ্রগতি আপডেট (মোট ধাপ অপরিবর্তিত থাকে)।
  void _tick(int done, int total, {String? label}) {
    _progress = SyncProgress(
      step: _progress.step,
      totalSteps: _progress.totalSteps,
      done: done,
      total: total,
      label: label ?? _progress.label,
    );
    notifyListeners();
  }

  SyncReport? _lastReport;
  SyncReport? get lastReport => _lastReport;

  final Map<String, int> _counts = {
    'pending': 0,
    'synced': 0,
    'failed': 0,
    'skipped': 0,
    'total': 0,
  };
  Map<String, int> get counts => Map.unmodifiable(_counts);

  int get pendingDocs => _counts['pending'] ?? 0;
  int get syncedDocs => _counts['synced'] ?? 0;

  /// সার্ভারে আছে কিন্তু এই ফোনে নেই — আমদানি-বাটন/ব্যাজের হিসাব।
  int get cloudDocTotal => _cloud.values.fold<int>(0, (a, b) => a + b);

  Map<String, int> _cloud = {};
  Map<String, int> get cloudStats => Map.unmodifiable(_cloud);

  int _studentCount = 0;
  int get studentCount => _studentCount;

  List<Map<String, dynamic>> _logs = [];
  List<Map<String, dynamic>> get recentLogs => List.unmodifiable(_logs);

  DateTime? _lastAutoAttempt;

  SyncApi get _api =>
      SyncApi(baseUrl: _settings.serverUrl, token: _settings.token);

  bool get isConfigured => _settings.isLoggedIn;

  /// অ্যাপ চালুতে একবার — ডিভাইস-আইডি নিশ্চিত + হিসাব লোড।
  Future<void> init() async {
    _settings.deviceId = await SyncSettings.ensureDeviceId(_prefs);
    await refresh();
    _phase = isConfigured ? SyncPhase.idle : SyncPhase.notConfigured;
    notifyListeners();
  }

  /// DB থেকে ব্যাজ/হিসাব হালনাগাদ (কোনো নেটওয়ার্ক কল নয়)।
  Future<void> refresh() async {
    try {
      final counts = await _db.docSyncCounts();
      _counts
        ..['pending'] = counts['pending'] ?? 0
        ..['synced'] = counts['synced'] ?? 0
        ..['failed'] = counts['failed'] ?? 0
        ..['skipped'] = counts['skipped'] ?? 0
        ..['total'] = counts['total'] ?? 0;
      _cloud = await _db.cloudDocStats();
      _studentCount = (await _db.getStudentsForUpload()).length;
      _logs = await _db.recentSyncLogs(limit: 5);
    } catch (e) {
      debugPrint('SyncService.refresh: $e');
    }
    notifyListeners();
  }

  /// তালিকা/পছন্দ বদল।
  Future<void> setAutoSync(bool value) async {
    _settings.autoSync = value;
    await _settings.save(_prefs);
    notifyListeners();
  }

  Future<void> setWifiOnly(bool value) async {
    _settings.wifiOnly = value;
    await _settings.save(_prefs);
    notifyListeners();
  }

  /// সংযোগ পরীক্ষা (লগইন ছাড়াও চলে — ping.php)।
  /// সফল হলে ঠিকানাটি ইতিহাসে মনে রাখা হয় (সার্ভারের IP বদলালে সাহায্য করে)।
  Future<PingResult> testConnection(String rawUrl) async {
    final api = SyncApi(baseUrl: rawUrl);
    final res = await api.ping();
    await _rememberServer(res.ok ? rawUrl : null, res.stamp());
    return res;
  }

  /// সার্ভার সফল হলে ঠিকানা ইতিহাসে বসানো + `lastOkAt` হালনাগাদ।
  Future<void> _rememberServer(String? url, String stamp) async {
    _settings.lastOkAt = stamp;
    if (url != null) _settings.rememberServer(url);
    await _settings.save(_prefs);
    notifyListeners();
  }

  /// সিঙ্ক-সেশন শেষে সার্ভার "জীবিত" — শুধু `lastOkAt` হালনাগাদ (ঠিকানা বদলায় না)।
  Future<void> markServerOk() async {
    _settings.lastOkAt = DateTime.now().toIso8601String();
    _settings.rememberServer(_settings.serverUrl);
    await _settings.save(_prefs);
  }

  /// পুরো ডায়াগনস্টিক — সিঙ্ক স্ক্রিনের "সব ঠিক করুন" বোতাম।
  ///
  /// প্রতিটি ধাপ আলাদা ধরে হয়, তাই একটি ব্যর্থ হলেও বাকিগুলোর ফলও পাওয়া
  /// যায় (নাহলে শুধু প্রথম সমস্যাটি দেখে ভুল সিদ্ধান্ত হতো)।
  Future<DiagReport> runDiagnostics() async {
    final s = _settings;
    await refresh();

    // ডিভাইস-পর্যায়ের পরীক্ষাগুলো সমান্তরালে — সময় বাঁচে
    final results = await Future.wait(<Future<Object?>>[
      onWifi(),
      serverReachable(),
      SyncDiagnostics.storageWritable(),
      onMobileData(),
    ]);
    final wifi = results[0] as bool;
    final reachable = results[1] as bool;
    final storageOk = results[2] as bool;
    final mobile = results[3] as bool;

    // সার্ভারের উত্তর (ping) — কেবল ঠিকানা থাকলে
    PingResult? ping;
    String? pingError;
    if (s.serverUrl.trim().isNotEmpty) {
      try {
        ping = await SyncApi(baseUrl: s.serverUrl).ping();
        await _rememberServer(s.serverUrl, ping.stamp());
      } on SyncApiException catch (e) {
        pingError = e.message;
      } catch (e) {
        pingError = 'সংযোগ ব্যর্থ: $e';
      }
    }

    final report = await SyncDiagnostics.run(
      serverUrl: s.serverUrl,
      loggedIn: s.isLoggedIn,
      email: s.email,
      autoSync: s.autoSync,
      wifiOnly: s.wifiOnly,
      pending: _counts['pending'] ?? 0,
      failed: _counts['failed'] ?? 0,
      total: _counts['total'] ?? 0,
      onWifi: wifi,
      reachable: reachable,
      ping: ping,
      pingError: pingError,
      storageOk: storageOk,
      onMobile: mobile,
    );
    notifyListeners();
    return report;
  }

  /// ইতিহাস-স্ক্রিনের জন্য পুরো সিঙ্ক-লগ (নতুন → পুরোনো)।
  Future<List<Map<String, dynamic>>> loadHistory() async {
    try {
      return await _db.allSyncLogs();
    } catch (e) {
      debugPrint('ইতিহাস লোড: $e');
      return const [];
    }
  }

  /// ইতিহাস মুছে ফেলা — শুধু হিসাব-রেকর্ড, ছবি/ডেটা অক্ষত থাকে।
  Future<int> clearHistory() async {
    final n = await _db.clearSyncLogs();
    await refresh();
    return n;
  }

  /// লগইন — সফল হলে সেটিংস সংরক্ষণ করে হিসাব হালনাগাদ।
  /// [rawUrl] ইউজারের লেখা হোক (`192.168.0.5/dakhila`)।
  Future<LoginResult> login({
    required String rawUrl,
    required String email,
    required String password,
  }) async {
    final base = SyncApi.normalizeBase(rawUrl);
    if (base.isEmpty) {
      throw const SyncApiException(0, 'NO_SERVER', 'সার্ভারের ঠিকানা দিন');
    }
    final api = SyncApi(baseUrl: base);
    // আগে ping — লগইনের ভুল কেন ব্যর্থ হলো তা স্পষ্ট হয়
    await api.ping();
    // device_id যোগ করা হয়েছে যাতে অ্যাডমিন-প্যানেলে কোন ফোন থেকে
    // লগইন করেছে তা দেখা যায় (সার্ভার ডিভাইস-তথ্যও লগইনের সাথে যায়)।
    final res = await api.login(email.trim(), password,
        deviceId: _settings.deviceId);
    _settings.serverUrl = base;
    _settings.email = email.trim();
    _settings.token = res.token;
    _settings.teacherName = res.name;
    _settings.role = res.role;
    // লগইন সফল — এই ঠিকানা ভবিষ্যতের জন্য মনে রাখা হল (IP বদলালে কাজে লাগবে)
    _settings.rememberServer(base);
    _settings.lastOkAt = DateTime.now().toIso8601String();
    // পরে অটো-ফিলের জন্য পরিচয় সংরক্ষণ (লগআউটেও থাকে)।
    // পাসওয়ার্ড কখনো প্লেইনটেক্সটে থাকে না — Keystore-তে এনক্রিপ্ট করে রাখা হয়।
    // Keystore না থাকলে (টেস্ট/ডেস্কটপ) ফাঁকা রাখি — প্লেইনটেক্সট লেখার চেয়ে
    // "মনে রাখা হয়নি" নিরাপদ।
    _settings.savedEmail = email.trim();
    _settings.savedPasswordCipher =
        await GallerySaver.secureStore(password) ?? '';
    _settings.lastSyncAt = null; // নতুন লগইন = পূর্ণ pull
    await _settings.save(_prefs);
    _lastError = '';
    _phase = SyncPhase.idle;
    await refresh();
    return res;
  }

  /// লগআউট — টোকেন বাদ। ছবি/ডেটা কিছুই মোছে না (অফলাইন অ্যাপ আগের মতো চলে)।
  Future<void> logout() async {
    await _settings.clearSession(_prefs);
    _phase = SyncPhase.notConfigured;
    _status = '';
    _lastError = '';
    notifyListeners();
  }

  // ---------------------------------------------------------------------
  // ইন-অ্যাপ APK আপডেট (server/api/version.php + download_apk.php)
  // ---------------------------------------------------------------------

  /// বর্তমান ইনস্টল করা অ্যাপের সংস্করণ — `{versionName, versionCode}`।
  /// চ্যানেল অনুপলব্ধ হলে খালি map (আপডেট অফার করা হবে না — পুনরাবৃত্তি লুপ এড়াতে)।
  Future<Map<String, dynamic>> currentAppVersion() async =>
      await GallerySaver.getAppVersion() ?? const <String, dynamic>{};

  /// শুধু তুলনা — সার্ভারের বিল্ড ফোনের বিল্ডের চেয়ে বড় হলেই আপডেট।
  ///
  /// **[currentBuild] কাঁচা Android versionCode** হতে হবে (ABI-অফসেটসহ) —
  /// অফসেট খুঁজে বাদ দিয়ে তুলনা হয়, নইতে split-per-abi বিল্ডে আপডেট কখনোই
  /// দেখায় না। (পিওর ফাংশন — টেস্ট থেকে সরাসরি ডাকা যায়)।
  static bool isUpdateAvailable({
    required int currentBuild,
    required AppUpdateInfo info,
  }) {
    if (!info.ok) return false;
    final local = AppUpdateInfo.normalizeBuildCode(currentBuild);
    final remote = AppUpdateInfo.normalizeBuildCode(info.buildNumber);
    return remote > local;
  }

  /// সার্ভারে নতুন সংস্করণ আছে কি না যাচাই — আপডেট না থাকলে null।
  ///
  /// ফোনের **ABI** সার্ভারে পাঠানো হয় (`?abi=`), তাই সার্ভার সেই ভ্যারিয়েন্টের
  /// ফাইল বেছে দেয়: split-per-abi বিল্ডে ~৩৫MB (universal ~১০৪MB-এর বদলে),
  /// আর ৩২-বিট ফোন ৬৪-বিট ফাইল নামিয়ে ইনস্টল-ব্যর্থ হওয়া আটকায়।
  /// `download_path`-এ সেই abi-ই ফিরে আসে, তাই ডাউনলোডও একই ফাইল হয়।
  Future<AppUpdateInfo?> checkAppUpdate() async {
    final dev = await DeviceInfo.read();
    final info = await _api.checkVersion(abi: '${dev['abi'] ?? ''}');
    final current = await currentAppVersion();
    if (current.isEmpty) return null; // বর্তমান সংস্করণ অজানা — অফার নয়
    final build = (current['versionCode'] as num?)?.toInt() ?? 0;
    return isUpdateAvailable(currentBuild: build, info: info) ? info : null;
  }

  /// APK ডাউনলোড (অ্যাপ-ক্যাশে) + sha256 যাচাই। মিললে না ফাইল মুছে
  /// [SyncApiException] ছোঁড়ে। [onProgress] = (received, total) বাইট।
  Future<File> downloadAppUpdate(
    AppUpdateInfo info, {
    void Function(int received, int total)? onProgress,
  }) async {
    final dir = await getTemporaryDirectory();
    final file = await _api.downloadApk(
      downloadPath: info.downloadPath,
      savePath: '${dir.path}/jamiatussunnah-apps-update.apk',
      onProgress: onProgress,
    );
    if (info.sha256.isNotEmpty) {
      final digest = await sha256.bind(file.openRead()).first;
      if (digest.toString().toLowerCase() != info.sha256.toLowerCase()) {
        try {
          await file.delete();
        } catch (_) {/* মুছতে না পারলেও ইনস্টল হবে না */}
        throw const SyncApiException(
            0, 'SHA_MISMATCH', 'ডাউনলোড করা ফাইল নষ্ট — আবার চেষ্টা করুন');
      }
    }
    return file;
  }

  /// ডাউনলোড করা APK সিস্টেম ইনস্টলারে পাঠায় (FileProvider)।
  Future<bool> installAppUpdate(File apk) =>
      GallerySaver.installApk(path: apk.path);

  /// আগের সব ছবি সার্ভারে যাবে কি না (সংযোগ-স্থাপনের সিদ্ধান্ত)।
  /// [uploadAll] true → সব আপলোড হবে; false → শুধু নতুন ছবি।
  Future<void> setUploadOldPhotos(bool uploadAll) async {
    final n = await _db.setAllDocsSyncState(uploadAll);
    _status = uploadAll
        ? '$n টি পুরনো ছবি আপলোড-তালিকায় যোগ হয়েছে'
        : '$n টি পুরনো ছবি বাদ — এখন থেকে শুধু নতুন ছবি যাবে';
    await refresh();
  }

  /// সার্ভারে পৌঁছানো যায় কি না (TCP-সংযোগ পরীক্ষা, ৪ সেকেন্ড)।
  Future<bool> serverReachable() async {
    if (_settings.serverUrl.isEmpty) return false;
    final uri = Uri.tryParse(_settings.serverUrl);
    final host = uri?.host ?? '';
    if (host.isEmpty) return false;
    final port = uri?.hasPort == true
        ? uri!.port
        : (uri?.scheme == 'https' ? 443 : 80);
    try {
      final socket = await Socket.connect(host, port,
          timeout: const Duration(seconds: 4));
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// ওয়াইফাইতে আছি কি না — প্লাগইন ছাড়াই নেটওয়ার্ক-ইন্টারফেসের নাম থেকে
  /// (Android-এ `wlan0`)। নিশ্চিত না হলে false — কিন্তু ম্যানুয়াল সিঙ্ক
  /// তখনও চলে (ইউজার নিজেই চাপ দিয়েছেন)।
  Future<bool> onWifi() async {
    try {
      final ifaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4, includeLoopback: false);
      return ifaces.any((i) => i.name.toLowerCase().startsWith('wlan'));
    } catch (_) {
      return false;
    }
  }

  /// মোবাইল ডেটা-ইন্টারফেসে ঠিকানা আছে কি না (Android: `rmnet*`, `ccmni*`,
  /// `pdp*`, `mobile*`, `wwan*`)।
  ///
  /// **কেন দরকার:** ওয়াইফাই সংযুক্ত থাকা সত্ত্বেও ফোনে মোবাইল ডেটা চালু থাকলে
  /// Android LAN ঠিকানা (`192.168.x.x`) মোবাইল রুটে পাঠাতে পারে — সেখানে সেই
  /// ঠিকানা অর্থহীন, তাই TCP প্রোব ও HTTP দুটোই হ্যাং হয়, অথচ সার্ভার/Apache
  /// ঠিক থাকে (মাপা ২০২৬-১১-০৪: ১১ মিনিট আগে ফোন একই ঠিকানায় 200 পেয়েছিল)।
  /// ডায়াগনস্টিক এই পার্থক্যটি ব্যবহারকারীকে বলে দিতে পারে।
  Future<bool> onMobileData() async {
    try {
      final ifaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4, includeLoopback: false);
      const prefixes = [
        'rmnet', 'r_rmnet', 'ccmni', 'ccnxi', 'pdp', 'mobile', 'wwan', 'gbr',
      ];
      return ifaces.any((i) {
        final n = i.name.toLowerCase();
        return prefixes.any((p) => n.startsWith(p));
      });
    } catch (_) {
      return false;
    }
  }

  /// অ্যাপ চালু/তালিকায় ফেরার সময় নিজে নিজে সিঙ্ক (ব্যর্থ হলে চুপ)।
  Future<void> maybeAutoSync(
      {Duration minInterval = const Duration(minutes: 2)}) async {
    if (!isConfigured || !_settings.autoSync || _busy) return;
    final now = DateTime.now();
    if (_lastAutoAttempt != null &&
        now.difference(_lastAutoAttempt!) < minInterval) {
      return;
    }
    _lastAutoAttempt = now;
    if (!await serverReachable()) {
      _phase = SyncPhase.offline;
      notifyListeners();
      return;
    }
    try {
      await syncNow();
    } catch (_) {
      // অটো-সিঙ্ক চুপচাপ ব্যর্থ — ইউজার চাইলে নিজে চালাবেন
    }
  }
/// সম্পূর্ণ সিঙ্ক: সার্ভারের হালনাগাদ নামানো → অপেক্ষমাণ ছবি পাঠানো।
  /// [uploadStudents] true হলে (admin) পুরো তালিকা সার্ভারে বসানো হয়।
  /// [replaceStudents] true হলে সার্ভারের তালিকা এই ফোনের তালিকায় বদলে যায়।
  /// [force] true হলে "শুধু ওয়াইফাই" নিয়ম উপেক্ষা করা হয় (ম্যানুয়াল চাপ)।
  Future<SyncReport> syncNow({
    bool pull = true,
    bool uploadStudents = false,
    bool replaceStudents = false,
    bool force = false,
    TaskController? task, // S6: আপলোড-সহ সব ধাপে প্রগ্রেস/বাতিল
  }) async {
    if (_busy) return _lastReport ?? const SyncReport(note: 'সিঙ্ক চলছে…');
    if (!isConfigured) {
      _lastError = 'সার্ভারে লগইন করা নেই';
      _phase = SyncPhase.notConfigured;
      notifyListeners();
      return SyncReport(note: _lastError);
    }
    _busy = true;
    try {
      return await _syncBody(
        pull: pull,
        uploadStudents: uploadStudents,
        replaceStudents: replaceStudents,
        force: force,
        task: task,
      );
    } finally {
      // ব্যতিক্রম/টাইমআউট হলেও `_busy` কখনো সত্য আটকে থাকে না। আগে
      // `_uploadPending`-এর ভেতরে কোনো ত্রুটি উড়লে `_busy=true` চিরতরে থেকে
      // যেত → "সিঙ্ক চলছে…" — পরের সব সিঙ্ক ব্লকড।
      _busy = false;
      _phase = SyncPhase.idle;
      _status = '';
      notifyListeners();
    }
  }

  /// [syncNow]-এর মূল কাজ — bus-state গার্ড/রিসেট বাইরে (finally) থাকে।
  Future<SyncReport> _syncBody({
    required bool pull,
    required bool uploadStudents,
    required bool replaceStudents,
    required bool force,
    TaskController? task, // S6
  }) async {
    _lastError = '';
    final startedAt = DateTime.now().toIso8601String();
    final api = _api;
    _beginSteps();
    var uploaded = 0, skipped = 0, failed = 0, noStudent = 0;
    var added = 0, updated = 0, conflicts = 0, pulledDocs = 0;
    var pulledStudents = 0;
    var teacherPhotos = 0; // শিক্ষক-ছবির অবস্থা বদলানো রো
    var teacherSent = 0, teacherSendFailed = 0;
    var teacherListSent = 0; // সার্ভারে পাঠানো শিক্ষক-সারি (নাম-তালিকা)
    var teacherDocSent = 0, teacherDocFailed = 0; // ডকুমেন্ট (ভোটার আইডি/ফরম)
    var teacherDocsTouched = 0; // pull-এ বসানো ডক-রো
    var note = '';

    try {
      // ---- ১. pull: সার্ভারের হালনাগাদ তালিকা/ডক-রেজিস্ট্রি ----
      if (pull) {
        _phase = SyncPhase.pulling;
        _status = 'সার্ভার থেকে তালিকা নামছে…';
        _step(_status);
        notifyListeners();
        final res = await api.pull(since: _settings.lastSyncAt);
        final st = await _db.applyServerStudents(res.students);
        added = st.added;
        updated = st.updated;
        conflicts = st.conflicts;
        pulledStudents = res.students.length;
        pulledDocs = await _db.applyServerDocuments(res.documents);
        // শিক্ষক-তালিকা + ছবির মেটাডেটা (v16) — সার্ভার থেকে আসা `cloud`
        // রেকর্ড `download` বাটনে দেখায়, নতুন শিক্ষক তালিকায় জুড়ে যায়
        if (res.teachers.isNotEmpty) {
          final t = _teachers;
          teacherPhotos =
              t != null ? await t.applyServerTeachers(res.teachers) : 0;
        }
        // শিক্ষকের ডকুমেন্ট (v17) — ভোটার আইডি/ফরম
        if (res.teacherDocs.isNotEmpty) {
          final t = _teachers;
          teacherDocsTouched = t != null ? await t.applyServerDocs(res.teacherDocs) : 0;
        }
        if (res.now.isNotEmpty) {
          _settings.lastSyncAt = res.now;
          await _settings.save(_prefs);
        }
      }

      // ---- ২. admin: পুরো তালিকা সার্ভারে ----
      if (uploadStudents) {
        _status = 'তালিকা সার্ভারে পাঠানো হচ্ছে…';
        _step(_status, total: 1);
        notifyListeners();
        final rows = await _db.getStudentsForUpload();
        final result = await _pushStudentsInChunks(api, rows, replaceStudents, task: task);
        note = 'তালিকা: ${result.upserted} টি ওঠেছে'
            '${result.deactivated > 0 ? ', ${result.deactivated} নিষ্ক্রিয়' : ''}'
            '${result.failed.isNotEmpty ? ', ব্যর্থ ${result.failed.length}' : ''}';
        if (result.upserted > 0) {
          await _db.markAllStudentsSynced(_settings.lastSyncAt);
        }
        _tick(1, 1);
      }
    } on SyncApiException catch (e) {
      _lastError = e.message;
      if (e.isAuth) _status = 'সেশন শেষ — আবার লগইন করুন';
    } catch (e) {
      _lastError = 'সিঙ্ক ব্যর্থ: $e';
    }

    // ---- ৩. আপলোড আলাদা ধাপে — pull ব্যর্থ হলেও ফোনের ছবি পাঠানোর
    //         চেষ্টা হয় (নইলে নেট-ঝাঁকুনিতে ছবি দিনের পর দিন আটকে থাকত)।
    if (!_lastError.contains('সেশন শেষ')) {
      final up = await _uploadPending(api, force: force, startNote: note, task: task);
      uploaded = up.uploaded;
      skipped = up.skipped;
      failed = up.failed;
      noStudent = up.noStudent;
      note = up.note;
      if (up.error != null) _lastError = up.error!;

      // ক্যামেরায় তোলা শিক্ষক-ছবি সার্ভারে (একই ধাপে, ওয়াইফাই-নিয়ম মানা হয়)
      if (!_lastError.contains('সেশন শেষ')) {
        // আগে নাম-তালিকা (ছবি ছাড়া) — admin-প্যানেলে নাম দেখানোর জন্য
        _status = 'শিক্ষক-তালিকা পাঠানো হচ্ছে…';
        _step(_status, total: 1);
        teacherListSent = await _pushTeacherDirectory(api, task: task);
        if (teacherListSent > 0) _tick(1, 1);

        final tp = await _uploadTeacherPhotos(api, task: task);
        teacherSent = tp.sent;
        teacherSendFailed = tp.failed;
        // ভোটার আইডি/ফরম — ছবির পরে (একই ধাপে)
        final td = await _uploadTeacherDocs(api, task: task);
        teacherDocSent = td.sent;
        teacherDocFailed = td.failed;
      }
    }

    if (teacherPhotos > 0 || teacherSent > 0 || teacherSendFailed > 0) {
      final info = 'শিক্ষক-ছবি: হালনাগাদ $teacherPhotos · ওঠেছে $teacherSent'
          '${teacherSendFailed > 0 ? ' · ব্যর্থ $teacherSendFailed' : ''}';
      note = note.isEmpty ? info : '$note • $info';
    }

    if (teacherListSent > 0 && note.isEmpty) {
      note = 'শিক্ষক-তালিকা: $teacherListSent জন সার্ভারে পাঠানো হয়েছে';
    }

    if (teacherDocSent > 0 || teacherDocFailed > 0) {
      final info = 'শিক্ষক-ডক: ওঠেছে $teacherDocSent'
          '${teacherDocFailed > 0 ? ' · ব্যর্থ $teacherDocFailed' : ''}';
      note = note.isEmpty ? info : '$note • $info';
    }
    if (teacherDocsTouched > 0 && note.isEmpty) {
      note = 'শিক্ষক-ডক: $teacherDocsTouched টি নতুন তথ্য সার্ভার থেকে এসেছে';
    }

    try {
      await _db.addSyncLog(
        startedAt: startedAt,
        uploaded: uploaded,
        downloaded: pulledDocs,
        failed: failed + noStudent,
        note: [
          if (note.isNotEmpty) note,
          if (_lastError.isNotEmpty) _lastError,
          'added=$added updated=$updated conflicts=$conflicts skipped=$skipped',
        ].join(' | '),
      );
    } catch (_) {}
    await refresh();

    // সার্ভার সাড়া দিয়েছিল (নেট-চলে গেলে ছাড়া) — "শেষ সাড়া" সময় হালনাগাদ
    if (_lastError.isEmpty) {
      await markServerOk();
    }

    _lastReport = SyncReport(
      pulledStudents: pulledStudents,
      studentsAdded: added,
      studentsUpdated: updated,
      conflicts: conflicts,
      pulledDocs: pulledDocs,
      uploaded: uploaded,
      uploadSkipped: skipped,
      uploadFailed: failed,
      noStudent: noStudent,
      note: _lastError.isNotEmpty ? _lastError : (note.isEmpty ? null : note),
    );
    notifyListeners();
    return _lastReport!;
  }

  /// অপেক্ষমাণ (নতুন/ব্যর্থ) ডকুমেন্টগুলো সার্ভারে পাঠানো।
  /// প্রতি রাউন্ডে ২৫টি — একই ডক দুইবার চেষ্টা হয় না, তাই নেট-ঝাঁকুনিতে
  /// infinite loop হয় না।
  Future<_UploadResult> _uploadPending(SyncApi api,
      {required bool force, String startNote = '', TaskController? task}) async {
    var uploaded = 0, skipped = 0, failed = 0, noStudent = 0;
    var note = startNote;
    String? error;

    final wifiOk = force || !_settings.wifiOnly || await onWifi();
    if (!wifiOk) {
      final pending = _counts['pending'] ?? 0;
      if (pending > 0) {
        final msg = '"শুধু ওয়াইফাই" চালু — $pending টি ছবি আপলোড বাকি '
            '(ওয়াইফাই পেলে নিজেই যাবে)';
        return _UploadResult(note: note.isEmpty ? msg : '$note • $msg');
      }
      return _UploadResult(note: note);
    }

    _phase = SyncPhase.uploading;
    final attempted = <String>{};
    var round = 0;
    // শুরুতে মোট কতটি ছবি বাকি — বার ও ব্যাজে `৩/২৫` দেখাতে কাজে লাগে।
    // প্রতি রাউন্ডে ২৫টি নেওয়া হয়, তাই শেষ ব্যাচে মোট কম হতে পারে।
    var uploadTotal = _counts['pending'] ?? 0;
    var uploadDone = 0;
    _status = 'ছবি পাঠানো হচ্ছে…';
    _step(_status, total: uploadTotal);
    while (round++ < 200) {
      final all = await _db.getPendingDocs(limit: 25);
      final batch =
          all.where((d) => !attempted.contains(_docKey(d))).toList();
      if (batch.isEmpty) break;
      if (uploadTotal == 0) {
        uploadTotal = attempted.length;
        _tick(uploadDone, uploadTotal);
      }
      var stopAll = false;
      for (final doc in batch) {
        task?.checkpoint(); // S6: প্রতিটি ছবির আগে বাতিল-চেক
        attempted.add(_docKey(doc));
        final file = File(doc.filePath);
        if (!await file.exists()) {
          await _db.markDocFailed(doc.dakhila, doc.type);
          failed++;
          continue;
        }
        final total = _counts['pending'] ?? 0;
        _status = 'ছবি পাঠানো হচ্ছে — দাখিলা ${doc.dakhila} '
            '(${doc.type.label}); বাকি প্রায় $total টি';
        // প্রতিটি ছবির পর প্রগতি এগোয় — ব্যাজে `৩/২৫` দেখায়
        uploadDone++;
        _tick(uploadDone, uploadTotal);
        task?.progress(uploadDone, total: uploadTotal);
        notifyListeners();
        try {
          final res = await api.pushDoc(
            dakhila: doc.dakhila,
            docType: doc.type.name,
            file: file,
          );
          await _db.markDocSynced(
              doc.dakhila, doc.type, res.storagePath, _settings.email);
          if (res.skipped) {
            skipped++;
          } else {
            uploaded++;
          }
        } on SyncApiException catch (e) {
          if (e.code == 'NO_STUDENT') {
            await _db.markDocFailed(doc.dakhila, doc.type);
            noStudent++;
          } else if (e.code == 'TYPE' || e.code == 'SIZE') {
            // সার্ভার এই ফাইল কখনোই নেবে না (যেমন PHOTO-স্লটের PDF) →
            // `rejected`: আর কখনো পুনঃচেষ্টা হবে না। আগে `failed` হতো, আর
            // pending-শর্তে `failed` থাকায় প্রতি সিঙ্কে চিরকাল লুপ করত।
            await _db.markDocRejected(doc.dakhila, doc.type);
            failed++;
            error = '${doc.type.label} পাঠানো গেল না — ${e.message}';
          } else if (e.isAuth) {
            error = 'সেশন শেষ — আবার লগইন করুন';
            stopAll = true;
            break;
          } else if (e.isNetwork) {
            // নেট গেল — ব্যর্থ হিসেবে চিহ্নিত নয়; পরের সুযোগে আবার চেষ্টা
            error = e.message;
            stopAll = true;
            break;
          } else {
            await _db.markDocFailed(doc.dakhila, doc.type);
            failed++;
          }
        }
      }
      if (stopAll) break;
    }
    // শেষ ধাপ নিশ্চিত (নেট-চলে যাওয়া/অথ-লগ-আউটেও যেন বার আটকে না থাকে)
    if (uploadTotal > 0) _tick(uploadDone, uploadTotal);
    return _UploadResult(
        uploaded: uploaded,
        skipped: skipped,
        failed: failed,
        noStudent: noStudent,
        note: note,
        error: error);
  }

  /// শিক্ষক-তালিকা (নাম/মোবাইল) সার্ভারে পাঠায় — **ছবি ছাড়াই**।
  ///
  /// কেন দরকার: আগে সার্ভারে শিক্ষকের সারি শুধু ছবি আপলোডের সময়ই তৈরি
  /// হত (`push_teacher.php`-এ ফাইল বাধ্যতামূলক), ফলে ছবি-নেই শিক্ষক
  /// admin-প্যানেলের তালিকায় কখনো দেখা যেত না। এখন প্রতিবার সিঙ্কে পুরো
  /// তালিকা একটি JSON রিকোয়েস্টে যায়।
  ///
  /// ব্যর্থ হলে ০ ফেরত — সিঙ্ক যেন ভাঙে না (তালিকা পাঠানো ঐচ্ছিক ধাপ)।
  /// সার্ভার একই মান দিলে সারি বদলায় না ⇒ তার `updated_at` নড়ে না ⇒
  /// pull-এর delta-সিঙ্ক অক্ষত থাকে।
  Future<int> _pushTeacherDirectory(SyncApi api, {TaskController? task}) async {
    if (_teachers == null) return 0;
    List<TeacherInfo> list;
    try {
      await _teachers!.ensureLoaded();
      list = _teachers!.teachers;
    } catch (e) {
      debugPrint('শিক্ষক-তালিকা লোড ব্যর্থ: $e');
      return 0;
    }
    if (list.isEmpty) return 0;
    task?.checkpoint(); // S6: এক ধাপে যাওয়ার আগে বাতিল
    final payload = <Map<String, dynamic>>[
      for (final t in list)
        {
          'class_name': t.className,
          'forik': t.forik,
          'name_bn': t.nameBn,
          'name_en': t.nameEn,
          'mobile': t.mobile,
          // প্রাতিষ্ঠানিক তথ্য — admin-প্যানেলেও দেখা যায় (uid null হলে বাদ)
          if (t.uid != null) 'uid': t.uid,
          'department': t.department,
          'designation': t.designation,
        },
    ];
    try {
      final r = await api.pushTeachers(payload);
      return r.saved;
    } on SyncApiException catch (e) {
      debugPrint('শিক্ষক-তালিকা পাঠানো ব্যর্থ: $e');
      return 0;
    } catch (e) {
      debugPrint('শিক্ষক-তালিকা পাঠানো ব্যর্থ: $e');
      return 0;
    }
  }

  /// ক্যামেরায় তোলা অপেক্ষমাণ **শিক্ষক-ছবি** সার্ভারে পাঠায় (push_teacher.php)।
  /// সার্ভার একই sha256 দেখে `skipped` জানায় — একই ছবি বারবার ওঠে না।
  Future<_TeacherUploadResult> _uploadTeacherPhotos(SyncApi api,
      {TaskController? task}) async {
    var sent = 0, failed = 0;
    final attempted = <String>{};
    var round = 0;
    // শুরুতে কতটি শিক্ষক-ছবি বাকি — `২/৭` দেখাতে
    var total = 0;
    try {
      total = (await _db.pendingTeacherPhotos(limit: 999)).length;
    } catch (_) {
      total = 0;
    }
    var done = 0;
    _step('শিক্ষকের ছবি পাঠানো হচ্ছে', total: total);
    while (round++ < 50) {
      final rows = await _db.pendingTeacherPhotos(limit: 20);
      final batch = rows
          .where((t) => attempted.add('${t.className}|${t.forik}'))
          .toList();
      if (batch.isEmpty) break;
      if (total == 0) {
        total = attempted.length;
        _tick(done, total);
      }
      var stop = false;
      for (final t in batch) {
        task?.checkpoint(); // S6: প্রতিটি শিক্ষক-ছবির আগে বাতিল-চেক
        final file = File(t.photoPath ?? '');
        if (!await file.exists()) {
          // ফাইল নেই — অপেক্ষা থেকে বাদ (একই ছবি বারবার চেষ্টা না)
          await _db.clearTeacherPhoto(t.className, t.forik);
          failed++;
          continue;
        }
        _status = 'শিক্ষকের ছবি পাঠানো হচ্ছে: ${t.displayName}';
        done++;
        _tick(done, total);
        notifyListeners();
        try {
          final res = await api.pushTeacherPhoto(
            className: t.className,
            forik: t.forik,
            file: file,
            nameBn: t.nameBn,
            nameEn: t.nameEn,
            mobile: t.mobile,
          );
          await _db.markTeacherPhotoSynced(
            className: t.className,
            forik: t.forik,
            serverPath: res.storagePath,
            sha256: t.photoSha256,
          );
          sent++;
        } on SyncApiException catch (e) {
          failed++;
          if (e.isAuth) {
            _lastError = 'সেশন শেষ — আবার লগইন করুন';
            stop = true;
            break;
          }
          if (e.isNetwork) {
            // নেট গেল — পরের সিঙ্কে আবার চেষ্টা হবে
            stop = true;
            break;
          }
          debugPrint('শিক্ষক-ছবি আপলোড ব্যর্থ: $e');
        } catch (e) {
          failed++;
          debugPrint('শিক্ষক-ছবি আপলোড ব্যর্থ: $e');
        }
      }
      if (stop) break;
    }
    if (total > 0) _tick(done, total);
    await _teachers?.reload();
    return _TeacherUploadResult(sent: sent, failed: failed);
  }

  /// অপেক্ষমাণ **শিক্ষক-ডকুমেন্ট** (ভোটার আইডি/ফরম) সার্ভারে পাঠায়।
  /// একই ফাইল (sha256) আগে থাকলে সার্ভার `skipped` জানায়।
  Future<_TeacherUploadResult> _uploadTeacherDocs(SyncApi api,
      {TaskController? task}) async {
    var sent = 0, failed = 0;
    final attempted = <String>{};
    var round = 0;
    var total = 0;
    try {
      total = (await _db.pendingTeacherDocs(limit: 999)).length;
    } catch (_) {
      total = 0;
    }
    var done = 0;
    _step('শিক্ষকের ডকুমেন্ট পাঠানো হচ্ছে', total: total);
    while (round++ < 50) {
      final rows = await _db.pendingTeacherDocs(limit: 20);
      final batch = rows
          .where((d) => attempted.add('${d.className}|${d.forik}|${d.type.name}'))
          .toList();
      if (batch.isEmpty) break;
      if (total == 0) {
        total = attempted.length;
        _tick(done, total);
      }
      var stop = false;
      for (final d in batch) {
        task?.checkpoint(); // S6: প্রতিটি ডকের আগে বাতিল-চেক
        final file = File(d.filePath);
        if (!await file.exists()) {
          await _db.clearTeacherDoc(d.className, d.forik, d.type);
          failed++;
          continue;
        }
        _status = 'শিক্ষকের ডকুমেন্ট পাঠানো হচ্ছে: ${d.type.label}';
        done++;
        _tick(done, total);
        notifyListeners();
        try {
          final res = await api.pushTeacherDoc(
            className: d.className,
            forik: d.forik,
            type: d.type,
            file: file,
          );
          await _db.markTeacherDocSynced(
            className: d.className,
            forik: d.forik,
            type: d.type,
            serverPath: res.storagePath,
            sha256: d.sha256,
          );
          sent++;
        } on SyncApiException catch (e) {
          failed++;
          if (e.isAuth) {
            _lastError = 'সেশন শেষ — আবার লগইন করুন';
            stop = true;
            break;
          }
          if (e.isNetwork) {
            stop = true;
            break;
          }
          debugPrint('শিক্ষক-ডক আপলোড ব্যর্থ: $e');
        } catch (e) {
          failed++;
          debugPrint('শিক্ষক-ডক আপলোড ব্যর্থ: $e');
        }
      }
      if (stop) break;
    }
    if (total > 0) _tick(done, total);
    await _teachers?.reload();
    return _TeacherUploadResult(sent: sent, failed: failed);
  }

  /// সার্ভার থেকে **শিক্ষকের ডকুমেন্ট** নামায় (`cloud`) — ডক-স্ক্রিনের
  /// "সার্ভার থেকে আনুন" বোতাম থেকে ডাকা হয়। [only] দিলে শুধু ওটি।
  Future<File?> downloadTeacherDoc(TeacherDocType type,
      {TeacherDocType? only}) async {
    if (only != null && only != type) {
      throw const SyncApiException(0, 'ARGS', 'ভুল ডক-টাইপ');
    }
    final token = _settings.token;
    if (token.isEmpty) {
      throw const SyncApiException(0, 'NO_AUTH', 'লগইন করা নেই');
    }
    final api = SyncApi(baseUrl: _settings.serverUrl, token: token);
    final rows = await _db.cloudTeacherDocs();
    final list = only == null ? rows : rows.where((d) => d.type == only).toList();
    if (list.isEmpty) {
      throw const SyncApiException(0, 'NO_CLOUD', 'সার্ভার থেকে নামানোর মতো ডকুমেন্ট নেই');
    }
    File? last;
    for (final d in list) {
      final savePath = await StorageService.teacherDocPath(
        d.className,
        d.forik,
        d.type,
        ext: d.ext.isEmpty ? 'jpg' : d.ext,
      );
      final f = await api.downloadTeacherDoc(
        className: d.className,
        forik: d.forik,
        type: d.type,
        savePath: savePath,
        sha256: d.sha256,
      );
      await _db.markTeacherDocDownloaded(
        className: d.className,
        forik: d.forik,
        type: d.type,
        filePath: f.path,
        ext: d.ext.isEmpty ? 'jpg' : d.ext,
        fileSize: await f.length(),
        sha256: d.sha256,
      );
      last = f;
    }
    await _teachers?.reload();
    if (last == null) {
      throw const SyncApiException(0, 'NO_CLOUD', 'ডকুমেন্ট নামানো হয়নি');
    }
    return last;
  }

  /// সার্ভার থেকে **শিক্ষকের ছবি** নামায় (`cloud`) — শিক্ষক-তালিকার
  /// "সার্ভার থেকে আনুন" বাটন থেকে ডাকা হয়। [only] দিলে শুধু ওই শিক্ষক।
  Future<ImportReport> importTeacherPhotos({TeacherInfo? only}) async {
    if (!isConfigured) return const ImportReport(note: 'সার্ভারে লগইন করা নেই');
    if (_busy) return const ImportReport(note: 'সিঙ্ক চলছে…');
    if (only != null && !only.needsPhotoDownload) {
      return const ImportReport(note: 'সার্ভারে নতুন ছবি নেই');
    }
    _busy = true;
    var imported = 0, failed = 0;
    String? error;
    try {
      _phase = SyncPhase.downloading;
      final api = _api;
      var list = await _db.cloudTeacherPhotos();
      if (only != null) {
        list = list
            .where((t) => t.className == only.className && t.forik == only.forik)
            .toList();
      }
      for (final t in list) {
        final dest = await StorageService.teacherPhotoPath(
          t.className,
          t.forik,
          name: t.displayName,
        );
        _status = 'শিক্ষকের ছবি নামানো হচ্ছে: ${t.displayName}';
        notifyListeners();
        try {
          await api.downloadTeacherPhoto(
            className: t.className,
            forik: t.forik,
            savePath: dest,
            sha256: t.photoSha256,
          );
          await _db.setTeacherPhotoFromServer(
            className: t.className,
            forik: t.forik,
            photoPath: dest,
            sha256: t.photoSha256,
            serverPath: t.photoServerPath,
            serverAt: t.photoServerAt,
          );
          imported++;
        } on SyncApiException catch (e) {
          failed++;
          error = e.message;
          if (e.isAuth) break;
        } catch (e) {
          failed++;
          error = '$e';
        }
      }
      await _teachers?.reload();
      return ImportReport(imported: imported, failed: failed, error: error);
    } finally {
      _busy = false;
      _phase = SyncPhase.idle;
      _status = '';
      notifyListeners();
    }
  }

  /// বড় তালিকা ৫০০ করে ভাগ করে পাঠানো (টাইমআউট/মেমরি সীমা এড়াতে)।
  Future<PushStudentsResult> _pushStudentsInChunks(
      SyncApi api, List<Map<String, dynamic>> rows, bool replace,
      {TaskController? task}) async {
    var upserted = 0, skipped = 0, deactivated = 0;
    final failed = <String>[];
    const size = 500;
    for (var i = 0; i < rows.length; i += size) {
      task?.checkpoint(); // S6: প্রতি চাঙ্কের আগে বাতিল-চেক
      final end = (i + size > rows.length) ? rows.length : i + size;
      // replace কেবল প্রথম চাঙ্কে — নইলে পরের চাঙ্কগুলো আগেরগুলোকে
      // "অ্যাপে নেই" ভেবে নিষ্ক্রিয় করে দিত।
      final res = await api.pushStudents(rows.sublist(i, end),
          replace: replace && i == 0);
      upserted += res.upserted;
      skipped += res.skipped;
      deactivated += res.deactivated;
      failed.addAll(res.failed);
      _status = 'তালিকা পাঠানো হচ্ছে… $upserted/${rows.length}';
      task?.progress(i + size > rows.length ? rows.length : i + size,
          total: rows.length);
      notifyListeners();
    }
    return PushStudentsResult(
        upserted: upserted,
        skipped: skipped,
        deactivated: deactivated,
        failed: failed);
  }

  static String _docKey(StudentDocument d) => '${d.dakhila}|${d.type.name}';

  /// এক ছাত্রের অপেক্ষমাণ ছবি সাথে সাথে পাঠানো (ছবি তোলার পরে ডাকার জন্য)।
  Future<bool> pushDocsFor(String dakhila, {TaskController? task}) async {
    if (!isConfigured || _busy) return false;
    if (!await serverReachable()) return false;
    final api = _api;
    var ok = true;
    for (final doc in await _db.getPendingDocs(limit: 10)) {
      task?.checkpoint(); // S6: প্রতিটি ছবির আগে বাতিল-চেক
      if (doc.dakhila != dakhila) continue;
      final file = File(doc.filePath);
      if (!await file.exists()) continue;
      try {
        final res = await api.pushDoc(
            dakhila: doc.dakhila, docType: doc.type.name, file: file);
        await _db.markDocSynced(
            doc.dakhila, doc.type, res.storagePath, _settings.email);
      } catch (_) {
        ok = false;
      }
    }
    await refresh();
    return ok;
  }

  /// সার্ভার থেকে ছবি আনুন (server → phone আমদানি): `cloud_docs`-এ যেগুলো
  /// ফোনে নেই, সেগুলো ডাউনলোড করে v2-ফোল্ডারে বসিয়ে `documents`-তে আনা হয়
  /// (রেজিস্ট্রি-রো মুছে যায়)।
  ///
  /// * [dakhila] দিলে শুধু ওই ছাত্রের ৩ ডক, না-দিলে সব (রাউন্ডে ২৫টি; নেট
  ///   গেলে সেখানেই থামে, পরের সিঙ্কে আবার)।
  /// * sha256 না-মিললে ফাইল মুছে যায় (নষ্ট ছবি থাকে না); 404 হলে পুরনো
  ///   রেজিস্ট্রি-রো মুছে দেওয়া হয়। [force] = ওয়াইফাই-নিয়ম উপেক্ষা (ম্যানুয়াল)।
  Future<ImportReport> importCloudDocs({
    String? dakhila,
    bool force = false,
    TaskController? task,
  }) async {
    if (!isConfigured) return const ImportReport(note: 'সার্ভারে লগইন করা নেই');
    if (_busy) return const ImportReport(note: 'সিঙ্ক চলছে…');
    _busy = true;
    final startedAt = DateTime.now().toIso8601String();
    var imported = 0, skipped = 0, failed = 0;
    String? error;
    try {
      final wifiOk = force || !_settings.wifiOnly || await onWifi();
      if (!wifiOk && cloudDocTotal > 0) {
        return ImportReport(
            note: '"শুধু ওয়াইফাই" চালু — $cloudDocTotal টি ছবি আনা বাকি '
                '(ওয়াইফাই পেলে নিজেই নামবে)');
      }

      final api = _api;
      _phase = SyncPhase.downloading;
      final attempted = <String>{};
      var round = 0;
      while (round++ < 200) {
        final rows =
            await _db.importableCloudDocs(dakhila: dakhila, limit: 25);
        final batch =
            rows.where((r) => !attempted.contains(_cloudKey(r))).toList();
        if (batch.isEmpty) break;
        var stopAll = false;
        for (final row in batch) {
          // S6: ব্যবহারকারী "বাতিল" চাইলে এখানেই থামে — যা নামানো হয়েছে তা থাকে
          task?.checkpoint();
          task?.progress(imported + skipped + failed, total: cloudDocTotal);
          attempted.add(_cloudKey(row));
          final no = '${row['dakhila']}';
          final typeName = '${row['doc_type']}';
          DocType? type;
          for (final t in DocType.values) {
            if (t.name == typeName) type = t;
          }
          if (type == null) {
            failed++;
            continue;
          }
          final storagePath = '${row['storage_path'] ?? ''}';
          if (storagePath.isEmpty) {
            skipped++;
            continue;
          }
          final ext = _extOf(storagePath, '${row['mime_type'] ?? ''}');
          if (type == DocType.BIRTH && ext == 'pdf') {
            // অ্যাপ-নীতি: জন্মসনদ কেবল ছবি (assignDocument-এর মতোই)
            failed++;
            error = 'দাখিলা $no — সার্ভারে জন্মসনদ PDF, এই ফোনে আনা যায় না';
            continue;
          }
          final student = await _db.getStudentByDakhila(no);
          if (student == null) {
            // ফোল্ডার-পাথ বানানো যায় না — তালিকা এখনো আসেনি
            failed++;
            error = 'দাখিলা $no এই ফোনের তালিকায় নেই — আগে তালিকা সিঙ্ক করুন';
            continue;
          }
          final dest = await StorageService.documentPath(
            student.className,
            student.forikNo,
            no,
            type,
            ext,
          );
          _status = 'ছবি নামানো হচ্ছে — দাখিলা $no (${type.label}); '
              'বাকি প্রায় ${cloudDocTotal - imported} টি';
          notifyListeners();
          try {
            await api.downloadDocument(
              storagePath: storagePath,
              savePath: dest,
              sha256:
                  row['file_sha256'] == null ? null : '${row['file_sha256']}',
            );
            await _db.saveImportedDocument(
              dakhila: no,
              type: type,
              filePath: dest,
              ext: ext,
              mimeType: (row['mime_type'] == null ||
                      '${row['mime_type']}' == '')
                  ? null
                  : '${row['mime_type']}',
              fileSize: (row['file_size'] as num?)?.toInt(),
              storagePath: storagePath,
              serverAt:
                  row['synced_at'] == null ? null : '${row['synced_at']}',
              capturedBy: row['captured_by'] == null
                  ? null
                  : '${row['captured_by']}',
            );
            imported++;
          } on SyncApiException catch (e) {
            if (e.status == 404) {
              // সার্ভারে আর নেই (ফাইল মুছেছে/ডক ডিলিট) — পুরনো রেজিস্ট্রি বাদ
              await _db.deleteCloudDoc(no, type);
              skipped++;
            } else if (e.code == 'SHA_MISMATCH') {
              failed++;
              error = 'দাখিলা $no — ফাইল যাচাই ব্যর্থ, আবার চেষ্টা করুন';
            } else if (e.isAuth) {
              error = 'সেশন শেষ — আবার লগইন করুন';
              stopAll = true;
              break;
            } else if (e.isNetwork) {
              // নেট গেল — ব্যর্থ নয়, পরের সুযোগে আবার চেষ্টা হবে
              error = e.message;
              stopAll = true;
              break;
            } else {
              failed++;
              error = '${type.label} ($no) আনা গেল না — ${e.message}';
            }
          } catch (e) {
            failed++;
            error = 'দাখিলা $no: $e';
          }
        }
        if (stopAll) break;
      }

      if (imported > 0 || failed > 0) {
        try {
          await _db.addSyncLog(
            startedAt: startedAt,
            uploaded: 0,
            downloaded: imported,
            failed: failed,
            note: 'আমদানি: $imported নামল'
                '${failed > 0 ? ', ব্যর্থ $failed' : ''}'
                '${error != null && error.isNotEmpty ? ' | $error' : ''}',
          );
        } catch (_) {}
      }
      await refresh();
      return ImportReport(
          imported: imported, skipped: skipped, failed: failed, error: error);
    } finally {
      _busy = false;
      _phase = SyncPhase.idle;
      _status = '';
      notifyListeners();
    }
  }

  /// সার্ভারের পথ/মাইম থেকে ফাইল-এক্সটেনশন (StorageService-এর নাম-ধরন মেনে)।
  static String _extOf(String storagePath, String mime) {
    var ext = '';
    final dot = storagePath.lastIndexOf('.');
    if (dot != -1) ext = storagePath.substring(dot + 1).toLowerCase();
    if (ext == 'jpeg') ext = 'jpg';
    if (!const ['jpg', 'png', 'pdf'].contains(ext)) {
      ext =
          mime.contains('png') ? 'png' : (mime.contains('pdf') ? 'pdf' : 'jpg');
    }
    return ext;
  }

  static String _cloudKey(Map<String, dynamic> r) =>
      '${r['dakhila']}|${r['doc_type']}';
}

/// আপলোড-ধাপের ভেতরের ফল (SyncReport-এ বসিয়ে দেওয়া হয়)।
class _UploadResult {
  final int uploaded;
  final int skipped;
  final int failed;
  final int noStudent;
  final String note;
  final String? error;
  const _UploadResult({
    this.uploaded = 0,
    this.skipped = 0,
    this.failed = 0,
    this.noStudent = 0,
    this.note = '',
    this.error,
  });
}

/// শিক্ষক-ছবি আপলোড-ধাপের ফল (সিঙ্ক-রিপোর্টের নোটে যোগ হয়)।
class _TeacherUploadResult {
  final int sent;
  final int failed;
  const _TeacherUploadResult({this.sent = 0, this.failed = 0});
}

/// আমদানি-সেশনের ফল (Sync স্ক্রিন ও ডকুমেন্ট-ড্যাশবোর্ডের SnackBar)।
class ImportReport {
  /// সফলভাবে ফোনে আসা ছবি।
  final int imported;

  /// বাদ পড়েছে (ফোনে আগেই ছিল / সার্ভারে আর নেই)।
  final int skipped;

  /// ব্যর্থ (ফোনে ছাত্র নেই, যাচাই ব্যর্থ, BIRTH-PDF …)।
  final int failed;

  /// কারণ — ইউজারকে দেখানো/লগ করার জন্য।
  final String? error;

  /// নোট (লগইন নেই / ওয়াইফাই-বাধা)।
  final String note;

  const ImportReport({
    this.imported = 0,
    this.skipped = 0,
    this.failed = 0,
    this.error,
    this.note = '',
  });

  bool get isEmpty =>
      imported == 0 && skipped == 0 && failed == 0 && note.isEmpty;

  /// এক-লাইন সারাংশ (SnackBar)।
  String get summary {
    final parts = <String>[
      if (imported > 0) 'নামল $imported টি',
      if (skipped > 0) 'বাদ $skipped',
      if (failed > 0) 'ব্যর্থ $failed',
      if (note.isNotEmpty) note,
      if (error != null && error!.isNotEmpty) error!,
    ];
    return parts.isEmpty ? 'আনার মতো কিছু নেই ✓' : parts.join(' • ');
  }
}
