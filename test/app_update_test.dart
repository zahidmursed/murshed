import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/services/sync_api.dart';
import 'package:jamiatussunnah_apps/services/sync_service.dart';
import 'package:jamiatussunnah_apps/utils/gallery_saver.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// ইন-অ্যাপ APK আপডেট-সিস্টেমের রিগ্রেশন।
///
/// * `AppUpdateInfo.fromJson` — version.php-র আসল শেপ পড়া
/// * `SyncService.isUpdateAvailable` — বিল্ড-তুলনার নিয়ম
/// * `SyncSettings` — অটো-ফিল পরিচয় লগআউটেও থাকে
/// * লোকাল HTTP সার্ভার দিয়ে `checkVersion`/`downloadApk` লাইভ
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('jamiatussunnah_apps/gallery');

  Future<void> mockChannel(Future<Object?>? Function(MethodCall) handler) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
  }

  tearDown(() async {
    await mockChannel((call) async => null);
  });

  group('AppUpdateInfo.fromJson — version.php-র আসল রেসপন্স', () {
    test('পুরো পেলোড ঠিকমতো পড়ে', () {
      final info = AppUpdateInfo.fromJson({
        'ok': true,
        'version': '2.1.1',
        'build_number': 34,
        'release_date': '2026-09-25',
        'release_notes': '• নতুন ফিচার',
        'download_path': 'api/download_apk.php',
        'apk_size': 23670716,
        'sha256': 'abc123',
      });
      expect(info.ok, isTrue);
      expect(info.version, '2.1.1');
      expect(info.buildNumber, 34);
      expect(info.releaseDate, '2026-09-25');
      expect(info.releaseNotes, '• নতুন ফিচার');
      expect(info.downloadPath, 'api/download_apk.php');
      expect(info.apkSize, 23670716);
      expect(info.sha256, 'abc123');
    });

    test('ফিল্ড অনুপস্থিত/ভুল টাইপে ক্র্যাশ নয় — নিরাপদ ডিফল্ট', () {
      final info = AppUpdateInfo.fromJson({'ok': false});
      expect(info.ok, isFalse);
      expect(info.version, '');
      expect(info.buildNumber, 0);
      expect(info.apkSize, 0);
      expect(info.sha256, '');
      expect(info.downloadPath, '');
    });

    test('build_number ইন্ট নয় (যেমন String) হলেও toInt fallback কাজ করে', () {
      final info = AppUpdateInfo.fromJson({'ok': true, 'build_number': '42'});
      expect(info.buildNumber, 42);
    });
  });

  group('SyncService.isUpdateAvailable — বিল্ড-তুলনা', () {
    AppUpdateInfo info(int build, {bool ok = true}) => AppUpdateInfo.fromJson({
          'ok': ok,
          'version': '9.9.9',
          'build_number': build,
        });

    test('সার্ভারের বিল্ড বড় হলেই আপডেট', () {
      expect(
        SyncService.isUpdateAvailable(currentBuild: 33, info: info(34)),
        isTrue,
      );
    });

    test('একই বিল্ড — আপডেট নয়', () {
      expect(
        SyncService.isUpdateAvailable(currentBuild: 33, info: info(33)),
        isFalse,
      );
    });

    test('সার্ভার পুরনো হলে (rollback) আপডেট নয়', () {
      expect(
        SyncService.isUpdateAvailable(currentBuild: 33, info: info(32)),
        isFalse,
      );
    });

    test('ok:false হলে যতো বিল্ডই হোক আপডেট নয়', () {
      expect(
        SyncService.isUpdateAvailable(
            currentBuild: 1, info: info(99, ok: false)),
        isFalse,
      );
    });
  });

  group('ABI versionCode অফসেট (P0 regression) — split-per-abi বাগ', () {
    AppUpdateInfo info(int build) => AppUpdateInfo.fromJson({
          'ok': true,
          'version': '2.1.1',
          'build_number': build,
        });

    test('normalizeBuildCode: 1000×abi অফসেট বাদ দেয়', () {
      // প্রকৃত APK থেকে পড়া মান (aapt দিয়ে যাচাই করা):
      //   DakhilaCamera-v2.1.1+32-arm64-release.apk  -> versionCode 2032
      //   DakhilaCamera-v2.1.1+32-armv7-release.apk  -> versionCode 1032
      expect(AppUpdateInfo.normalizeBuildCode(2032), 32);
      expect(AppUpdateInfo.normalizeBuildCode(1032), 32);
      expect(AppUpdateInfo.normalizeBuildCode(3032), 32); // x86_64
    });

    test('ABI-অফসেট ছাড়া সাধারণ কোড নিজে থাকে', () {
      expect(AppUpdateInfo.normalizeBuildCode(33), 33);
      expect(AppUpdateInfo.normalizeBuildCode(0), 0);
    });

    test('REGRESSION: arm64 ফোনে (2032) build 33-এর আপডেট দেখা যায়', () {
      // এটাই ভাঙা ছিল: 33 > 2032 মিথ্যা হওয়ায় আপডেট কখনোই দেখাত না।
      expect(
        SyncService.isUpdateAvailable(currentBuild: 2032, info: info(33)),
        isTrue,
      );
    });

    test('REGRESSION: armv7 ফোনে (1032) build 33-এর আপডেট দেখা যায়', () {
      expect(
        SyncService.isUpdateAvailable(currentBuild: 1032, info: info(33)),
        isTrue,
      );
    });

    test('REGRESSION: একই বিল্ড (arm64 2032 ↔ সার্ভার 32) — আপডেট নয়', () {
      expect(
        SyncService.isUpdateAvailable(currentBuild: 2032, info: info(32)),
        isFalse,
      );
    });

    test('REGRESSION: সার্ভার পুরনো বিল্ড (arm64 2032 ↔ সার্ভার 31) — নয়', () {
      expect(
        SyncService.isUpdateAvailable(currentBuild: 2032, info: info(31)),
        isFalse,
      );
    });

    test('সব ABI-তে একই ফলাফল — কোনো ফোন বাদ পড়ে না', () {
      // সার্ভার build 33: armv7/arm64/x86_64 সবাই আপডেট পাবে,
      // আর build 32-এ থাকা ফোন কেউই ভুল আপডেট দেখাবে না।
      for (final deviceCode in [1032, 2032, 3032]) {
        expect(SyncService.isUpdateAvailable(currentBuild: deviceCode, info: info(33)),
            isTrue, reason: 'build32 device $deviceCode should get build 33');
        expect(SyncService.isUpdateAvailable(currentBuild: deviceCode, info: info(32)),
            isFalse, reason: 'build32 device $deviceCode must not get build 32');
      }
    });
  });

  group('AppUpdateInfo.upToDateMessage — “সর্বশেষ” বার্তায় বিল্ড নম্বর', () {
    test('arm64-এর কাঁচা versionCode 2076 → “বিল্ড 76” দেখায়', () {
      final m = AppUpdateInfo.upToDateMessage(
          {'versionName': '2.1.2', 'versionCode': 2076});
      expect(m, contains('2.1.2'));
      expect(m, contains('বিল্ড 76'));
    });

    test('armv7 (1032) ও x86_64 (3032) অফসেটেও ভিত্তি-নম্বর 32', () {
      expect(AppUpdateInfo.upToDateMessage(
              {'versionName': '2.1.1', 'versionCode': 1032}),
          contains('বিল্ড 32'));
      expect(AppUpdateInfo.upToDateMessage(
              {'versionName': '2.1.1', 'versionCode': 3032}),
          contains('বিল্ড 32'));
    });

    test('versionCode না-মিললে বিল্ড-অংশ বাদ, তবু ক্র্যাশ নয়', () {
      expect(
          AppUpdateInfo.upToDateMessage({'versionName': '2.1.2'}),
          'সর্বশেষ সংস্করণ (v2.1.2) চলছে ✓');
      expect(AppUpdateInfo.upToDateMessage({}), contains('—'));
    });
  });

  group('SyncSettings — অটো-ফিল পরিচয় (Keystore-এনক্রিপ্ট করা)', () {
    test('সেভ → লোড রাউন্ডট্রিপ', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final s = SyncSettings(
        serverUrl: 'http://192.168.100.119/dakhila_camera',
        savedEmail: 'teacher@madrasa.com',
        savedPasswordCipher: 'BASE64_CIPHERTEXT',
      );
      await s.save(prefs);

      final loaded = SyncSettings.load(prefs);
      expect(loaded.savedEmail, 'teacher@madrasa.com');
      expect(loaded.savedPasswordCipher, 'BASE64_CIPHERTEXT');
      expect(loaded.serverUrl, 'http://192.168.100.119/dakhila_camera');
    });

    test('লগআউটেও savedEmail/সাইফার থাকে (শুধু সেশন মোছে)', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final s = SyncSettings(
        email: 'teacher@madrasa.com',
        token: 'tok',
        savedEmail: 'teacher@madrasa.com',
        savedPasswordCipher: 'BASE64_CIPHERTEXT',
      );
      await s.save(prefs);

      await s.clearSession(prefs);

      expect(s.token, isEmpty);
      expect(s.email, isEmpty);
      expect(s.isLoggedIn, isFalse);

      final loaded = SyncSettings.load(prefs);
      expect(loaded.token, isEmpty);
      expect(loaded.savedEmail, 'teacher@madrasa.com',
          reason: 'লগআউটের পরেও ফর্ম অটো-ফিল হতে হবে');
      expect(loaded.savedPasswordCipher, 'BASE64_CIPHERTEXT');
    });

    test('prefs-এ প্লেইনটেক্সট পাসওয়ার্ড কখনো লেখা হয় না (regression)', () async {
      // পুরনো বাগ: `sync.savedPassword`-এ raw পাসওয়ার্ড যেত। এখন কেবল
      // সাইফারটেক্সট key-ই থাকে — raw key আর পড়া হয় না।
      SharedPreferences.setMockInitialValues({
        'sync.savedPassword': 'leaked-plaintext', // পুরনো বাগের অবশিষ্ট
      });
      final prefs = await SharedPreferences.getInstance();
      final loaded = SyncSettings.load(prefs);
      expect(loaded.savedPasswordCipher, isEmpty,
          reason: 'পুরনো raw key উপেক্ষা করতে হবে');
      expect(loaded.savedPasswordCipher, isNot('leaked-plaintext'));

      // নতুন করে সেভ করলে prefs-এ কোনো raw পাসওয়ার্ড key থাকে না
      final s = SyncSettings(
        savedEmail: 'a@b.c',
        savedPasswordCipher: 'CIPHER_ONLY',
      );
      await s.save(prefs);
      expect(prefs.getString('sync.savedPassword'), isNull);
      expect(prefs.getString('sync.savedPasswordCipher'), 'CIPHER_ONLY');
    });

    test('ডিফল্ট সার্ভার-URL ঠিক বসে', () {
      final s = SyncSettings();
      // লাইভ হোস্টিংই এখন ডিফল্ট (LAN-ঠিকানা আর ডিফল্ট নয় — সেটি অটো-ফিল
      // পরিচয়-পাথে আলাদা করে বসে)। ভবিষ্যতে ডোমেইন বদলালে এই টেস্টই
      // ধরে ফেলবে কোথায় বদলাতে হবে।
      expect(s.serverUrl, 'https://jamiatussunnah.charkamlapurmadrasa.com');
    });
  });

  group('GallerySaver — ভার্সন/ইনস্টল চ্যানেল', () {
    test('getAppVersion নেটিভ map ফেরত দেয়', () async {
      await mockChannel((call) async {
        if (call.method == 'getAppVersion') {
          return {'versionName': '2.1.1', 'versionCode': 33};
        }
        return null;
      });
      final v = await GallerySaver.getAppVersion();
      expect(v?['versionName'], '2.1.1');
      expect(v?['versionCode'], 33);
    });

    test('installApk bool ফেরত দেয়; ব্যর্থ হলে false', () async {
      await mockChannel((call) async => true);
      expect(await GallerySaver.installApk(path: '/x/a.apk'), isTrue);

      await mockChannel((call) async =>
          throw PlatformException(code: 'INSTALL_FAILED', message: 'no'));
      expect(await GallerySaver.installApk(path: '/x/a.apk'), isFalse);
    });

    test('চ্যানেল না থাকলে getAppVersion null — আপডেট অফার হবে না', () async {
      await mockChannel(
          (call) async => throw MissingPluginException('no handler'));
      expect(await GallerySaver.getAppVersion(), isNull);
    });

    test('secureStore/secureRead সাইফারটেক্সট ফেরত দেয়', () async {
      final seen = <String?>[];
      await mockChannel((call) async {
        seen.add(call.method);
        if (call.method == 'secureStore') {
          return 'ENCRYPTED:${(call.arguments as Map)['value']}';
        }
        if (call.method == 'secureRead') {
          final v = (call.arguments as Map)['value'] as String;
          const prefix = 'ENCRYPTED:'; // ১০ অক্ষর
          return v.startsWith(prefix) ? v.substring(prefix.length) : null;
        }
        return null;
      });

      final cipher = await GallerySaver.secureStore('secret123');
      expect(cipher, 'ENCRYPTED:secret123');
      expect(seen, contains('secureStore'));

      // রাউন্ডট্রিপ: যা লেখা হয় ঠিক তা-ই ফেরত আসে
      expect(await GallerySaver.secureRead(cipher!), 'secret123');
    });

    test('Keystore না থাকলে secureStore null — প্লেইনটেক্সট লেখা হয় না', () async {
      await mockChannel((call) async => throw MissingPluginException('none'));
      expect(await GallerySaver.secureStore('secret123'), isNull);
      expect(await GallerySaver.secureRead('whatever'), isNull);
    });

    test('ট্যাগ না মিললে (অন্য কী) secureRead null — ত্রুটি ছোঁড়ে না', () async {
      await mockChannel((call) async => 'CORRUPT_OR_WRONG_KEY');
      expect(await GallerySaver.secureRead('abc'), 'CORRUPT_OR_WRONG_KEY');
      await mockChannel((call) async =>
          throw PlatformException(code: 'TAG_MISMATCH', message: 'bad tag'));
      expect(await GallerySaver.secureRead('abc'), isNull);
    });
  });

  group('SyncApi — লোকাল সার্ভারে লাইভ আপডেট-কল', () {
    late HttpServer server;
    late String base;
    HttpOverrides? savedHttpOverrides;
    final apkBytes = List<int>.generate(64 * 1024, (i) => i % 251);

    setUp(() async {
      // flutter_test বাইন্ডিং সব HttpClient-কে 400 দেয় (নেটওয়ার্ক-ব্লক)।
      // এই লাইভ-গ্রুপে আসল লোকাল সার্ভার লাগে — তাই আসল ক্লায়েন্ট ফিরিয়ে আনা।
      // (getter নেই — current থেকেই আগের মান ধরা হয়, ফেরাতে হয় global=setter)
      savedHttpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      final sha = sha256.convert(apkBytes).toString();
      server.listen((req) async {
        if (req.uri.path == '/api/version.php') {
          // সার্ভার কী ABI পেয়েছে তা-ই ফেরত দেয় (ধাপ ৫b-র চুক্তি)
          final asked = req.uri.queryParameters['abi'] ?? '';
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'ok': true,
            'version': '9.9.9',
            'build_number': 99,
            'release_date': '2026-09-25',
            'release_notes': 'লাইভ টেস্ট',
            'download_path': asked.isEmpty
                ? 'api/download_apk.php'
                : 'api/download_apk.php?abi=$asked',
            'apk_size': apkBytes.length,
            'sha256': sha,
            'abi': asked,
            'apk_variant': asked.isEmpty ? null : asked,
          }));
        } else if (req.uri.path == '/api/download_apk.php') {
          req.response.headers.contentLength = apkBytes.length;
          req.response.add(apkBytes);
        } else {
          req.response.statusCode = 404;
          req.response.write('{"ok":false,"error":"NOT_FOUND"}');
        }
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      HttpOverrides.global = savedHttpOverrides;
    });

    test('checkVersion লাইভ JSON পড়ে AppUpdateInfo বানায়', () async {
      final api = SyncApi(baseUrl: base);
      final info = await api.checkVersion();
      expect(info.ok, isTrue);
      expect(info.version, '9.9.9');
      expect(info.buildNumber, 99);
      expect(info.downloadPath, 'api/download_apk.php');
      expect(info.apkSize, apkBytes.length);
      expect(info.sha256, hasLength(64));
    });

    test('downloadApk ফাইল লেখে ও প্রগ্রেস রিপোর্ট করে', () async {
      final api = SyncApi(baseUrl: base);
      final tmp = await Directory.systemTemp.createTemp('apk_dl_');
      final savePath = '${tmp.path}/update.apk';
      final progress = <(int, int)>[];

      final file = await api.downloadApk(
        downloadPath: 'api/download_apk.php',
        savePath: savePath,
        onProgress: (r, t) => progress.add((r, t)),
      );

      expect(await file.exists(), isTrue);
      expect(await file.length(), apkBytes.length);
      expect(progress, isNotEmpty);
      expect(progress.last.$1, apkBytes.length,
          reason: 'শেষ প্রগ্রেসে সব বাইট পৌঁছাতে হবে');
      expect(progress.last.$2, apkBytes.length);
      await tmp.delete(recursive: true);
    });

    test('checkVersion(abi:) ফোনের ABI পাঠায় — সার্ভার ভ্যারিয়েন্ট বেছে দেয়', () async {
      final api = SyncApi(baseUrl: base);
      final info = await api.checkVersion(abi: 'armeabi-v7a');
      expect(info.abi, 'armeabi-v7a', reason: 'সার্ভার যে ABI পেয়েছে সেটি ফেরত দেখায়');
      expect(info.variant, 'armeabi-v7a');
      expect(info.downloadPath, 'api/download_apk.php?abi=armeabi-v7a',
          reason: 'ডাউনলোডও যেন ঠিক সেই ভ্যারিয়েন্টটা-ই নামায়');
    });

    test('downloadApk abi-কুয়েরিসহ পাথ চালায় (ভুল ফাইল নামে না)', () async {
      final api = SyncApi(baseUrl: base);
      final tmp = await Directory.systemTemp.createTemp('apk_abi_');
      final savePath = '${tmp.path}/v7a.apk';
      final file = await api.downloadApk(
        downloadPath: 'api/download_apk.php?abi=armeabi-v7a',
        savePath: savePath,
      );
      expect(await file.length(), apkBytes.length);
      await tmp.delete(recursive: true);
    });

    test('downloadApk 404 — SyncApiException ছোঁড়ে, ফাইল থাকে না', () async {
      final api = SyncApi(baseUrl: base);
      final tmp = await Directory.systemTemp.createTemp('apk_404_');
      final savePath = '${tmp.path}/nope.apk';
      await expectLater(
        api.downloadApk(downloadPath: 'missing.php', savePath: savePath),
        throwsA(
            isA<SyncApiException>().having((e) => e.status, 'status', 404)),
      );
      expect(await File(savePath).exists(), isFalse);
      await tmp.delete(recursive: true);
    });

    test('SyncService.checkAppUpdate লাইভ সার্ভারে আপডেট ফেরত দেয়', () async {
      SharedPreferences.setMockInitialValues({'sync.serverUrl': base});
      final prefs = await SharedPreferences.getInstance();
      // ফোনের বর্তমান বিল্ড 33 < সার্ভার 99 → আপডেট আছে
      await mockChannel((call) async {
        if (call.method == 'getAppVersion') {
          return {'versionName': '2.1.1', 'versionCode': 33};
        }
        return null;
      });

      final svc = SyncService(prefs: prefs);
      final update = await svc.checkAppUpdate();
      expect(update, isNotNull);
      expect(update!.buildNumber, 99);

      // ফোনের বিল্ড সার্ভারের চেয়ে বেশি হলে আপডেট নয়
      await mockChannel((call) async {
        if (call.method == 'getAppVersion') {
          return {'versionName': '9.9.9', 'versionCode': 100};
        }
        return null;
      });
      expect(await svc.checkAppUpdate(), isNull);
    });

    test('সার্ভার না থাকলে নেটওয়ার্ক ত্রুটি — স্পষ্ট ত্রুটিকোড', () async {
      final api = SyncApi(baseUrl: 'http://127.0.0.1:1'); // বন্ধ পোর্ট
      await expectLater(
        api.checkVersion(),
        throwsA(isA<SyncApiException>()
            .having((e) => e.isNetwork, 'isNetwork', isTrue)),
      );
    });
  });
}





