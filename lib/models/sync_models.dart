import 'dart:async';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

/// S2: সার্ভার-সিঙ্ক সেটিংস (shared_preferences-এ সংরক্ষিত)।
///
/// অ্যাপ কখনো ইন্টারনেট-বাধ্য নয় — এই সেটিংস খালি থাকলে অ্যাপ আগের মতোই
/// ১০০% অফলাইনে চলে, শুধু "সিঙ্ক" অংশটি নিষ্ক্রিয় থাকে।
class SyncSettings {
  /// সার্ভারের হোস্ট-রুট — যেমন `http://192.168.100.119/Jamiatussunnah_apps`
  /// (শেষে `/api` দিলেও চলে; নরমালাইজ করে নেওয়া হয়)।
  /// পুরনো ফোল্ডার-নাম `/dakhila_camera` Apache Alias-এ চলতে থাকবে।
  String serverUrl;

  /// লগইন করা শিক্ষকের ইমেইল (শূন্য হলে লগইন হয়নি)।
  String email;
  String token;
  String teacherName;

  /// শেষ সফল লগইনের ইমেইল — ফর্মে অটো-ফিলের জন্য (লগআউটেও থাকে)।
  String savedEmail;

  /// শেষ সফল লগইনের পাসওয়ার্ড — **Android Keystore-এ এনক্রিপ্ট করা** অবস্থায়।
  /// প্লেইনটেক্সট কখনো prefs-এ লেখা হয় না; ফাইল চুরি হলেও পড়া যায় না।
  /// পড়তে [decryptSavedPassword] ব্যবহার করুন।
  String savedPasswordCipher;

  /// 'admin' হলে তালিকা আপলোড/যাচাইয়ের অনুমতি।
  String role;

  /// এই ফোনের স্থায়ী পরিচয় — একবার বানিয়ে সার্ভারে পাঠানো হয়।
  String deviceId;

  /// শেষ সফল pull-এর সার্ভার-সময় (delta sync-এর `since`)।
  String? lastSyncAt;

  /// সার্ভার বলেছে অস্থায়ী পাসওয়ার্ড দিয়ে ঢোকা হয়েছে — পরের সুযোগে
  /// অ্যাকাউন্ট-স্ক্রিনে নিজের পাসওয়ার্ড বদলানো উচিত (২০২৬-১১-১৮)।
  bool mustChangePassword;

  /// অ্যাপ চালু/তালিকায় ফেরার সময় নিজে নিজে সিঙ্ক করার অনুমতি।
  bool autoSync;

  /// ওপেনিং পেজে «শিক্ষক তালিকা ও কল» টাইল দেখানো হবে কি না (ডিফল্ট: হ্যাঁ)।
  /// সেটিংসের টগল থেকেই বদলানো যায়; লগইন-করা শিক্ষকও চাইলে এটি চালু রাখতে পারেন।
  bool showTeachersOnHome;

  /// শুধু-ওয়াইফাই আপলোড (মাদ্রাসার মোবাইল-ডেটা বাঁচাতে ডিফল্ট: true)।
  bool wifiOnly;

  /// হাজিরা সেভের পরে অনুপস্থিত শিক্ষার্থীর অভিভাবককে WhatsApp নোটিশের
  /// প্রস্তাব দেখানো হবে কি না (ডিফল্ট: হ্যাঁ)। বন্ধ করলে শুধু স্ক্রিন থেকে
  /// নিজে খোলা যায় — কিছুই স্বয়ংক্রিয়ভাবে পাঠানো হয় না (WhatsApp-এর নিয়ম)।
  bool attendanceNotifyPrompt;

  /// আগে ব্যবহার-করা সফল সার্ভার-ঠিকানা (নতুন → পুরোনো), সর্বোচ্চ
  /// [maxServerHistory]টি। সার্ভারের IP বদলে গেলে (রাউটার রিস্টার্ট/DHCP) ইউজার
  /// হাতে-কলমে IP মনে করে লিখতে হয় — এই তালিকা সেই কাজটা এক ট্যাপে করে দেয়।
  List<String> serverHistory;

  /// শেষবার সার্ভার সফলভাবে সাড়া দিয়েছিল (ISO-8601) — অ্যাপ খোলা থাকলেও
  /// বোঝা যায় সার্ভার কবে ছিল (সিঙ্ক ব্যর্থ হলেও সার্ভার জীবিত থাকতে পারে)।
  String? lastOkAt;

  /// যে সার্ভারের বিপরীতে ফোনের ডক-অবস্থা (`synced`) যাচাই করা হয়েছে।
  /// সার্ভার বদলালে (LAN → লাইভ) এই ঠিকানা আলাদা হয় ⇒ একবার পূর্ণ pull করে
  /// "সার্ভারে নেই" এমন `synced` ছবিগুলো আবার অপেক্ষমাণ করা হয়। না থাকলে
  /// পুরনো সার্ভারে পাঠানো ৪৬৪০ ছবি নতুন সার্ভারে চিরকাল অনুপস্থিত থাকত।
  String docsServerUrl;

  /// ডেটা-মার্জ নীতির একবার-চলানো সংস্করণ-চিহ্ন।
  ///
  /// `is_edited=1`-এর কারণে আগের বিল্ডগুলো যে ফলাফল-রো নেয়নি, সেগুলোর cursor
  /// (lastSyncAt) ততদিনে এগিয়ে গেছে — তাই delta-তে আর আসে না। নতুন মার্জ-নীতি
  /// চালু হলে [currentPullEpoch] একবার বাড়িয়ে পুরো তালিকা ফেরানো হয়।
  int pullEpoch;

  /// শেষবার সার্ভার-সঙ্গে ডক-মিলন (`verify_docs.php`) সফল হওয়ার সময়।
  /// দিনে একবারই চলে — প্রতি সিঙ্কে হাজারো ডকের তালিকা পাঠানোর দরকার নেই।
  String? verifyAt;

  /// বর্তমান ডেটা-মার্জ সংস্করণ। নতুন একবার-পূর্ণ-pull দরকার হলে বাড়ান।
  static const int currentPullEpoch = 1;

  /// সংরক্ষিত ইতিহাসের সর্বোচ্চ আইটেম।
  static const int maxServerHistory = 5;

  SyncSettings({
    this.serverUrl = 'https://jamiatussunnah.charkamlapurmadrasa.com',
    this.email = '',
    this.token = '',
    this.teacherName = '',
    this.savedEmail = '',
    this.savedPasswordCipher = '',
    this.role = 'teacher',
    this.deviceId = '',
    this.lastSyncAt,
    this.mustChangePassword = false,
    this.autoSync = true,
    this.showTeachersOnHome = true,
    this.wifiOnly = true,
    this.attendanceNotifyPrompt = true,
    this.serverHistory = const [],
    this.lastOkAt,
    this.docsServerUrl = '',
    this.pullEpoch = 0,
    this.verifyAt,
  });

  /// একটি কার্যকর ঠিকানা মনে রাখে — **নতুনটি সর্বোচ্চে**, তারপর বর্তমান,
  /// তারপর পুরোনোগুলো; ডুপ্লিকেট/ফাঁকা বাদ ও [maxServerHistory]-এ কাটা হয়।
  /// pure (কোনো I/O নেই) — তাই টেস্টে সহজে যাচাই করা যায়।
  void rememberServer(String base) {
    final b = base.trim();
    if (b.isEmpty) return;
    final next = <String>[b]; // সবচেয়ে সাম্প্রতিক — চিপে সবার আগে দেখানো হয়
    final current = serverUrl.trim();
    if (current.isNotEmpty && current != b) next.add(current);
    for (final old in serverHistory) {
      if (next.length >= maxServerHistory) break;
      final o = old.trim();
      if (o.isEmpty || o == b || next.contains(o)) continue;
      next.add(o);
    }
    serverHistory = next.take(maxServerHistory).toList();
  }

  /// ইতিহাসের অন্য ঠিকানাগুলো (বর্তমানটি বাদ) — চিপ-বারের জন্য।
  List<String> get otherServers =>
      serverHistory.where((u) => u != serverUrl).toList(growable: false);

  /// লগইন সম্পূর্ণ (সার্ভার + টোকেন দুটোই আছে) — তবেই সিঙ্ক চালু।
  bool get isLoggedIn => serverUrl.isNotEmpty && token.isNotEmpty;

  bool get isAdmin => role == 'admin';

  factory SyncSettings.load(SharedPreferences prefs) {
    // নিরাপত্তা-মাইগ্রেশন: আগের সংস্করণে raw পাসওয়ার্ড prefs-এ লেখা হত।
    // অ্যাপ চালু হওয়ামাত্র সেটি মুছে ফেলি — `save()` শুধু লগইনের সময় চলে,
    // তাই শুধু ওখানে মুছলে না-লগইন করা ফোনে প্লেইনটেক্সট থেকে যেত।
    unawaited(prefs.remove('sync.savedPassword'));
    return SyncSettings(
      serverUrl: prefs.getString(_kServerUrl) ??
          'https://jamiatussunnah.charkamlapurmadrasa.com',
      email: prefs.getString(_kEmail) ?? '',
      token: prefs.getString(_kToken) ?? '',
      teacherName: prefs.getString(_kTeacherName) ?? '',
      savedEmail: prefs.getString(_kSavedEmail) ?? '',
      savedPasswordCipher: prefs.getString(_kSavedPasswordCipher) ?? '',
      role: prefs.getString(_kRole) ?? 'teacher',
      deviceId: prefs.getString(_kDeviceId) ?? '',
      lastSyncAt: prefs.getString(_kLastSyncAt),
      mustChangePassword: prefs.getBool(_kMustChangePassword) ?? false,
      autoSync: prefs.getBool(_kAutoSync) ?? true,
      showTeachersOnHome: prefs.getBool(_kShowTeachersOnHome) ?? true,
      wifiOnly: prefs.getBool(_kWifiOnly) ?? true,
      attendanceNotifyPrompt: prefs.getBool(_kAttendanceNotify) ?? true,
      // ফাঁকা/ফাঁকা-স্পেস এন্ট্রি বাদ — ইতিহাস-চিপে ভাঙা লিংক দেখাবে না
      serverHistory: (prefs.getStringList(_kServerHistory) ?? const <String>[])
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .take(SyncSettings.maxServerHistory)
          .toList(),
      lastOkAt: prefs.getString(_kLastOkAt),
      docsServerUrl: prefs.getString(_kDocsServerUrl) ?? '',
      pullEpoch: prefs.getInt(_kPullEpoch) ?? 0,
      verifyAt: prefs.getString(_kVerifyAt),
    );
  }

  Future<void> save(SharedPreferences prefs) async {
    await prefs.setString(_kServerUrl, serverUrl);
    await prefs.setString(_kEmail, email);
    await prefs.setString(_kToken, token);
    await prefs.setString(_kTeacherName, teacherName);
    // অটো-ফিল পরিচয় — লগআউটেও টিকে থাকে
    await prefs.setString(_kSavedEmail, savedEmail);
    await prefs.setString(_kSavedPasswordCipher, savedPasswordCipher);
    // মাইগ্রেশন: আগের সংস্করণে raw পাসওয়ার্ড prefs-এ লেখা হত (অসুরক্ষিত)।
    // এখন Keystore-সাইফার ব্যবহার করি — তাই পুরনো key মুছে ফেলি, যাতে
    // অ্যাপ আপডেটের পরেও ফোনে প্লেইনটেক্সট না থাকে।
    await prefs.remove('sync.savedPassword');
    await prefs.setString(_kRole, role);
    await prefs.setString(_kDeviceId, deviceId);
    if (lastSyncAt != null) await prefs.setString(_kLastSyncAt, lastSyncAt!);
    await prefs.setBool(_kMustChangePassword, mustChangePassword);
    await prefs.setBool(_kAutoSync, autoSync);
    await prefs.setBool(_kShowTeachersOnHome, showTeachersOnHome);
    await prefs.setBool(_kWifiOnly, wifiOnly);
    await prefs.setBool(_kAttendanceNotify, attendanceNotifyPrompt);
    await prefs.setStringList(_kServerHistory, serverHistory);
    if (lastOkAt != null) await prefs.setString(_kLastOkAt, lastOkAt!);
    await prefs.setString(_kDocsServerUrl, docsServerUrl);
    await prefs.setInt(_kPullEpoch, pullEpoch);
    await prefs.setString(_kVerifyAt, verifyAt ?? '');
  }

  /// লগআউট — সার্ভার-টোকেন মুছে ফেলে (সার্ভার-ঠিকানা/পছন্দ থাকে)।
  Future<void> clearSession(SharedPreferences prefs) async {
    token = '';
    email = '';
    teacherName = '';
    role = 'teacher';
    lastSyncAt = null;
    mustChangePassword = false;
    await prefs.remove(_kToken);
    await prefs.remove(_kEmail);
    await prefs.remove(_kTeacherName);
    await prefs.remove(_kRole);
    await prefs.remove(_kLastSyncAt);
    await prefs.remove(_kMustChangePassword);
  }

  /// এই ফোনের জন্য স্থায়ী ডিভাইস-আইডি (একবার তৈরি, তারপর অপরিবর্তিত)।
  static Future<String> ensureDeviceId(SharedPreferences prefs) async {
    final old = prefs.getString(_kDeviceId);
    if (old != null && old.isNotEmpty) return old;
    final rand = Random.secure();
    final bytes = List<int>.generate(8, (_) => rand.nextInt(256));
    final id =
        'dev-${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
    await prefs.setString(_kDeviceId, id);
    return id;
  }

  static const _kServerUrl = 'sync.serverUrl';
  static const _kEmail = 'sync.email';
  static const _kToken = 'sync.token';
  static const _kTeacherName = 'sync.teacherName';
  static const _kSavedEmail = 'sync.savedEmail';
  static const _kSavedPasswordCipher = 'sync.savedPasswordCipher';
  static const _kRole = 'sync.role';
  static const _kDeviceId = 'sync.deviceId';
  static const _kLastSyncAt = 'sync.lastSyncAt';
  static const _kMustChangePassword = 'sync.mustChangePassword';
  static const _kAutoSync = 'sync.autoSync';
  static const _kShowTeachersOnHome = 'home.showTeachers';
  static const _kWifiOnly = 'sync.wifiOnly';
  static const _kAttendanceNotify = 'attendance.notifyPrompt';
  static const _kServerHistory = 'sync.serverHistory';
  static const _kLastOkAt = 'sync.lastOkAt';
  static const _kDocsServerUrl = 'sync.docsServerUrl';
  static const _kPullEpoch = 'sync.pullEpoch';
  static const _kVerifyAt = 'sync.verifyAt';
}

/// ping.php-এর রেসপন্স — সার্ভার/ডাটাবেজ সচল কি না।
class PingResult {
  final bool ok;
  final bool dbOk;
  final int students;
  final String time;
  const PingResult({
    required this.ok,
    required this.dbOk,
    required this.students,
    required this.time,
  });

  /// সংযোগ পরীক্ষা সফল হলে ইতিহাসে মনে রাখার সময় (ISO-8601)।
  String stamp() => DateTime.now().toIso8601String();
}

/// সিঙ্ক-সেশনের ধাপ-প্রগতি — UI-তে determinate বার ও AppBar ব্যাজে
/// `৩/২৫` দেখাতে ব্যবহার হয়।
///
/// আগে UI-তে শুধু একটি অনিশ্চিত (indeterminate) বার ছিল, তাই ২৫টি ছবির
/// মধ্যে ২টি গেলেও ব্যবহারকারী বুঝতেন না কতটা হয়েছে। এখন ধাপের নাম ও
/// `done/total` দুটোই জানা যায়।
class SyncProgress {
  /// এখন কোন ধাপ (0 = শুরু হয়নি)।
  final int step;

  /// মোট কয়টি ধাপ (সিঙ্ক চলার সময় ধারাবাহিকভাবে বাড়ে)।
  final int totalSteps;

  /// এই ধাপে কতটি কাজ শেষ।
  final int done;

  /// এই ধাপে মোট কতটি কাজ ছিল (0 = অজানা)।
  final int total;

  /// ইউজার-দেখানোর লেবেল — যেমন "ছবি পাঠানো হচ্ছে".
  final String label;

  const SyncProgress({
    this.step = 0,
    this.totalSteps = 0,
    this.done = 0,
    this.total = 0,
    this.label = '',
  });

  static const empty = SyncProgress();

  /// শুরু হয়নি / শেষ — UI বার দেখায় না।
  bool get isIdle => total <= 0;

  /// ০..১ — অজানা হলে 0 (indeterminate বার দেখাতে UI এটা ফাঁকা রাখে)।
  double get fraction => isIdle ? 0 : (done / total).clamp(0.0, 1.0).toDouble();

  /// `৩/২৫` — ব্যাজে দেখানোর ছোট পাঠ।
  String get counter => isIdle ? '' : '$done/$total';

  /// ব্যাজের রঙ: কাজ চললে অ্যাম্বার, শেষ হলে সবুজ।
  bool get isRunning => !isIdle && done < total;
}

/// একটি চেক-এর ফলাফল ও সম্ভাব্য সমাধান।
enum DiagStatus { ok, warn, fail }

/// একটি চেক-এর ধরন — রিপোর্টে চিপ/আইকন বাছাইতে ব্যবহার হয়।
enum DiagId {
  serverUrl,
  network,

  /// সোজা TCP প্রোব (হোস্ট:পোর্ট খোলা কি না)
  serverPing,

  /// HTTP স্তরের সাড়া (`ping.php`) — প্রোব আলাদা জিনিস, তাই আইডিও আলাদা
  serverHttp,
  serverDb,
  login,
  wifi,
  autoSync,
  pending,
  storage,
}

/// একটি সমস্যার স্বয়ংক্রিয় সমাধান — UI-তে বাটনে পরিণত হয়।
enum SyncFix {
  /// কোনো স্বয়ংক্রিয় সমাধান নেই (শুধু ব্যাখ্যা)।
  none,

  /// সার্ভার-ঠিকানা দেখাতে লগইন কার্ডে ফেরা।
  editServer,

  /// ইতিহাসের অন্য ঠিকানা (নতুন IP) ব্যবহার করা।
  tryOtherServer,

  /// আবার লগইন করা (টোকেন শেষ হলে)।
  relogin,

  /// "শুধু ওয়াইফাই" বন্ধ করা (আপলোড আটকে থাকলে)।
  disableWifiOnly,

  /// নিজে-নিজে সিঙ্ক চালু করা।
  enableAutoSync,

  /// ব্যর্থ ছবিগুলো আবার চেষ্টার তালিকায় ফেরানো।
  retryFailed,
}

/// ডায়াগনস্টিক-এর একটি লাইন।
class DiagCheck {
  final DiagId id;
  final DiagStatus status;

  /// সংক্ষিপ্ত লেবেল — "সার্ভারের ঠিকানা", "সার্ভার সাড়া দিচ্ছে"…
  final String label;

  /// বিস্তারিত (যেমন "ডাটাবেজ ত্রুটিপূর্ণ" বা "১২ টি ছবি বাকি")।
  final String detail;

  /// ইউজার কী করতে পারে (null = শুধু তথ্য)।
  final SyncFix? fix;

  /// ফিক্স-বাটনের লেবেল।
  final String fixLabel;

  const DiagCheck({
    required this.id,
    required this.status,
    required this.label,
    required this.detail,
    this.fix,
    this.fixLabel = '',
  });

  bool get isOk => status == DiagStatus.ok;
  bool get isFail => status == DiagStatus.fail;
}

/// পুরো ডায়াগনস্টিক রিপোর্ট — [checks] = সমস্যা/সতর্কতা,
/// [passed] = যা ঠিক আছে (কার্ডে সংক্ষেপে দেখানো হয়)।
class DiagReport {
  final List<DiagCheck> checks;
  final List<DiagCheck> passed;

  const DiagReport({this.checks = const [], this.passed = const []});

  /// কোনো সমস্যা নেই।
  bool get allOk => checks.isEmpty;

  bool get hasFail => checks.any((c) => c.isFail);

  /// এক-লাইন সারাংশ — কার্ডের শিরোনাম/SnackBar।
  String get summary {
    if (allOk) return 'সব ঠিক আছে ✓';
    final fail = checks.where((c) => c.isFail).length;
    final warn = checks.length - fail;
    if (fail == 0) return '$warn টি বিষয়ে খেয়াল করবেন';
    return '$fail টি সমস্যা${warn > 0 ? ', $warn টি সতর্কতা' : ''}';
  }
}

/// version.php-এর রেসপন্স — অ্যাপের আপডেট তথ্য।
class AppUpdateInfo {
  final bool ok;
  final String version;
  final int buildNumber;
  final String releaseDate;
  final String releaseNotes;
  final String downloadPath;
  final int apkSize;
  final String sha256;

  /// কোন ABI-র ভ্যারিয়েন্ট সার্ভার বেছেছে (ধাপ ৫b) — `''` মানে ডিফল্ট ফাইল।
  /// `download_path`-এ এটি কুয়েরিতে বসে আসে, তাই ডাউনলোডও একটাই ফাইল হয়।
  final String abi;
  final String variant;

  const AppUpdateInfo({
    required this.ok,
    required this.version,
    required this.buildNumber,
    required this.releaseDate,
    required this.releaseNotes,
    required this.downloadPath,
    required this.apkSize,
    required this.sha256,
    this.abi = '',
    this.variant = '',
  });

  factory AppUpdateInfo.fromJson(Map<String, dynamic> json) {
    return AppUpdateInfo(
      ok: json['ok'] == true,
      version: '${json['version'] ?? ''}',
      buildNumber: _toInt(json['build_number']),
      releaseDate: '${json['release_date'] ?? ''}',
      releaseNotes: '${json['release_notes'] ?? ''}',
      downloadPath: '${json['download_path'] ?? ''}',
      apkSize: _toInt(json['apk_size']),
      sha256: '${json['sha256'] ?? ''}',
      abi: '${json['abi'] ?? ''}',
      variant: '${json['apk_variant'] ?? ''}',
    );
  }

  /// PHP কোনো সময় "33"/"23670716" (String) পাঠালেও ক্র্যাশ না হয়।
  static int _toInt(Object? v) {
    if (v is num) return v.toInt();
    return int.tryParse('$v') ?? 0;
  }

  /// **ABI-অফসেট-সহ** build number থেকে আসল (base) build number।
  ///
  /// `flutter build --split-per-abi` দিলে Android প্রতিটি ABI-র versionCode-এ
  /// `1000 × abi_index` যোগ করে (armeabi-v7a=1, arm64-v8a=2, x86_64=3)।
  /// ফলে build 32-এর arm64 APK-এর versionCode = **2032**, armv7 = **1032** —
  /// অথচ `pubspec.yaml`/`version.php`-এ লেখা থাকে **32**।
  ///
  /// তাই কাঁচা versionCode সরাসরি তুলনা করলে আপডেট কখনোই দেখায় না
  /// (অথবা ভুলভাবে সবসময় দেখায়)। এখানে অফসেট খুঁজে বাদ দেওয়া হচ্ছে।
  ///
  /// অফসেট ছাড়ার সঠিক নিয়ম: অফসেট সবসময় 1000-এর গুণ, তাই
  /// `(code % 1000 + 1000) % 1000` হলে সবসময় `0..999` রেঞ্জে base পাওয়া যায়
  /// (build number 1000+ হলে এটি ভুল হবে — তাই [buildNumber] ছোট রাখতে হবে;
  /// প্রকল্পে সর্বোচ্চ কয়েকশোর মধ্যেই থাকে)।
  static int normalizeBuildCode(int versionCode) =>
      ((versionCode % 1000) + 1000) % 1000;

  /// **“সর্বশেষ সংস্করণ” বার্তা — বিল্ড নম্বরসহ।**
  ///
  /// আগে শুধু `versionName` ছাপত, ফলে ফোনে “আমি ৭৬-এ আছি কি না” এই পথে
  /// মাপাই যেত না (চেকলিস্ট #৭০-এ মাপা; বিল্ড দেখাত কেবল *নতুন* বিল্ড থাকলে)।
  /// কাঁচা `versionCode`-তে ABI-অফসেট মিশে থাকে (2076 = arm64-এর ৭৬), তাই
  /// [normalizeBuildCode] দিয়ে ভিত্তি-নম্বর ছাপা হয়।
  static String upToDateMessage(Map<String, dynamic> current) {
    final name = '${current['versionName'] ?? ''}';
    final build = normalizeBuildCode(_toInt(current['versionCode']));
    final shown = name.isEmpty ? '—' : name;
    return build > 0
        ? 'সর্বশেষ সংস্করণ (v$shown, বিল্ড $build) চলছে ✓'
        : 'সর্বশেষ সংস্করণ (v$shown) চলছে ✓';
  }
}

/// login.php-এর রেসপন্স।
class LoginResult {
  final String token;
  final String name;
  final String role;

  /// অস্থায়ী পাসওয়ার্ড ইস্যু হয়েছে — নিজের পাসওয়ার্ড বদলানো বাকি।
  final bool mustChangePassword;

  const LoginResult({
    required this.token,
    required this.name,
    required this.role,
    this.mustChangePassword = false,
  });
}

/// pull.php-এর রেসপন্স — সার্ভারের হালনাগাদ সারি + server-time।
class PullResult {
  final String now;
  final List<Map<String, dynamic>> students;
  final List<Map<String, dynamic>> documents;

  /// শিক্ষক-তালিকা ও তাঁদের ছবির মেটাডেটা (v16; পুরনো সার্ভারে খালি)।
  final List<Map<String, dynamic>> teachers;

  /// শিক্ষকের ডকুমেন্ট (ভোটার আইডি/ফরম) — v17; পুরনো সার্ভারে খালি।
  final List<Map<String, dynamic>> teacherDocs;

  const PullResult({
    required this.now,
    required this.students,
    required this.documents,
    this.teachers = const [],
    this.teacherDocs = const [],
  });
}

/// push_teacher.php-এর রেসপন্স। [skipped] = একই ছবি (sha256) আগেই সার্ভারে আছে।
class PushTeacherResult {
  final bool skipped;
  final String storagePath;
  const PushTeacherResult({required this.skipped, required this.storagePath});
}

/// push_teachers.php (শিক্ষক-তালিকা, ছবি ছাড়া) এর রেসপন্স।
/// [saved] = সার্ভারে গ্রহণ-হওয়া সারি, [skipped] = ছাড়া হওয়া (অবৈধ/সীমা-ছাড়া)।
class PushTeachersResult {
  final int saved;
  final int skipped;
  const PushTeachersResult({required this.saved, required this.skipped});
}

/// push_teacher_doc.php-এর রেসপন্স (ভোটার আইডি/ফরম)।
class PushTeacherDocResult {
  final bool skipped;
  final String storagePath;
  const PushTeacherDocResult(
      {required this.skipped, required this.storagePath});
}

/// push_doc.php-এর রেসপন্স। [skipped] = একই ছবি (sha256) আগেই সার্ভারে আছে।
class PushDocResult {
  final bool skipped;
  final String storagePath;
  const PushDocResult({required this.skipped, required this.storagePath});
}

/// verify_docs.php-এর রেসপন্স — 'dakhila|TYPE' কী-র সেট।
///
/// কী-ফরম্যাট ডেটাবেজের `_docKey`-এর হুবহু অনুলিপি, তাই যাচাই-ফল সরাসরি
/// `markDocSynced`/`requeueDoc`-এ বসানো যায়।
class VerifyDocsResult {
  final Set<String> present;
  final Set<String> missing;
  const VerifyDocsResult({this.present = const {}, this.missing = const {}});

  static String key(String dakhila, String docType) => '$dakhila|$docType';
}

/// push_students.php-এর রেসপন্স।
class PushStudentsResult {
  final int upserted;
  final int skipped;
  final int deactivated;
  final List<String> failed;
  const PushStudentsResult({
    required this.upserted,
    required this.skipped,
    required this.deactivated,
    required this.failed,
  });
}

/// এক সিঙ্ক-সেশনের ফল — UI-তে দেখানো হয়।
class SyncReport {
  final int pulledStudents;
  final int studentsAdded;
  final int studentsUpdated;
  final int conflicts;
  final int pulledDocs;
  final int uploaded;
  final int uploadSkipped;
  final int uploadFailed;
  final int noStudent;
  final String? note;

  const SyncReport({
    this.pulledStudents = 0,
    this.studentsAdded = 0,
    this.studentsUpdated = 0,
    this.conflicts = 0,
    this.pulledDocs = 0,
    this.uploaded = 0,
    this.uploadSkipped = 0,
    this.uploadFailed = 0,
    this.noStudent = 0,
    this.note,
  });

  bool get isEmpty =>
      pulledStudents == 0 &&
      uploaded == 0 &&
      uploadSkipped == 0 &&
      uploadFailed == 0 &&
      conflicts == 0;

  /// সংক্ষিপ্ত এক-লাইন সারাংশ (সিঙ্ক-স্ক্রিন/স্ন্যাকবার)।
  String get summary {
    final parts = <String>[];
    if (studentsAdded > 0) parts.add('নতুন $studentsAdded জন');
    if (studentsUpdated > 0) parts.add('আপডেট $studentsUpdated');
    if (uploaded > 0) parts.add('ছবি আপলোড $uploaded');
    if (uploadSkipped > 0) parts.add('আগেই ছিল $uploadSkipped');
    if (noStudent > 0) parts.add('সার্ভারে নেই $noStudent');
    if (uploadFailed > 0) parts.add('ব্যর্থ $uploadFailed');
    if (conflicts > 0) parts.add('দ্বন্দ্ব $conflicts');
    if (note != null && note!.isNotEmpty) parts.add(note!);
    return parts.isEmpty ? 'সব সিঙ্ক হয়ে আছে ✓' : parts.join(' • ');
  }
}

/// `me.php`-এর ইউজার-সারসংক্ষেপ (২০২৬-১১-১৮)।
class AccountProfile {
  final String id;
  final String email;
  final String username;
  final String fullName;
  final String role;
  final bool mustChangePassword;
  final String lastLoginAt;
  final String lastLoginIp;
  final String createdAt;

  const AccountProfile({
    required this.id,
    required this.email,
    required this.username,
    required this.fullName,
    required this.role,
    required this.mustChangePassword,
    required this.lastLoginAt,
    required this.lastLoginIp,
    required this.createdAt,
  });

  bool get isAdmin => role == 'admin';

  /// JSON → মডেল (pure — টেস্টে সরাসরি ডাকা যায়)।
  factory AccountProfile.fromJson(Map<String, dynamic> m) {
    final u = m['user'] is Map ? (m['user'] as Map).cast<String, dynamic>() : m;
    return AccountProfile(
      id: '${u['id'] ?? ''}',
      email: '${u['email'] ?? ''}',
      username: '${u['username'] ?? ''}',
      fullName: '${u['full_name'] ?? ''}',
      role: '${u['role'] ?? 'teacher'}',
      mustChangePassword: (u['must_change_password'] ?? 0) == 1 ||
          u['must_change_password'] == true,
      lastLoginAt: '${u['last_login_at'] ?? ''}',
      lastLoginIp: '${u['last_login_ip'] ?? ''}',
      createdAt: '${u['created_at'] ?? ''}',
    );
  }
}

/// `account_sessions.php`-এর একটি সেশন (পূর্ণ টোকেন কখনো আসে না)।
class AccountSession {
  final String key;
  final String label;
  final String deviceId;
  final String android;
  final String appVersion;
  final String lastSeenAt;
  final String expiresAt;
  final bool online;
  final bool current;

  const AccountSession({
    required this.key,
    required this.label,
    required this.deviceId,
    required this.android,
    required this.appVersion,
    required this.lastSeenAt,
    required this.expiresAt,
    required this.online,
    required this.current,
  });

  factory AccountSession.fromJson(Map<String, dynamic> m) => AccountSession(
        key: '${m['key'] ?? ''}',
        label: '${m['label'] ?? ''}',
        deviceId: '${m['device_id'] ?? ''}',
        android: '${m['android'] ?? ''}',
        appVersion: '${m['app_version'] ?? ''}',
        lastSeenAt: '${m['last_seen_at'] ?? ''}',
        expiresAt: '${m['expires_at'] ?? ''}',
        online: m['online'] == true,
        current: m['current'] == true,
      );
}
