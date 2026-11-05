import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/services/sync_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// সিঙ্ক UI-পলিশের pure-অংশের রিগ্রেশন টেস্ট (ফোন/সার্ভার ছাড়াই চলে)।
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SyncSettings.rememberServer — সংযোগ-স্থায়িত্ব', () {
    test('প্রথমবার: বর্তমান ঠিকানা + নতুনটি ইতিহাসে যায়', () {
      final s = SyncSettings(
        serverUrl: 'http://192.168.100.1/dakhila_camera',
        token: 't',
      );
      s.rememberServer('http://192.168.100.119/dakhila_camera');
      expect(s.serverHistory, contains('http://192.168.100.119/dakhila_camera'));
      expect(s.otherServers, isNotEmpty);
    });

    test('একই ঠিকানা বারবার দিলে ডুপ্লিকেট হয় না', () {
      final s = SyncSettings(
        serverUrl: 'http://a/dakhila_camera',
        serverHistory:
            const ['http://a/dakhila_camera', 'http://b/dakhila_camera'],
      );
      s.rememberServer('http://b/dakhila_camera');
      expect(
        s.serverHistory.where((u) => u == 'http://b/dakhila_camera').length,
        1,
      );
    });

    test('সর্বোচ্চ ৫টির বেশি রাখে না (পুরোনো বাদ)', () {
      final s = SyncSettings(
        serverUrl: 'http://a/dakhila_camera',
        serverHistory:
            List.generate(10, (i) => 'http://old$i/dakhila_camera'),
      );
      s.rememberServer('http://new/dakhila_camera');
      expect(s.serverHistory.length, SyncSettings.maxServerHistory);
      expect(s.serverHistory.first, 'http://new/dakhila_camera');
    });

    test('ফাঁকা ঠিকানা ইতিহাসে ঢোকে না', () {
      final s = SyncSettings(serverUrl: 'http://a/dakhila_camera');
      s.rememberServer('   ');
      expect(s.serverHistory, isEmpty);
    });

    test('otherServers বর্তমান ঠিকানা বাদ দেয়', () {
      final s = SyncSettings(
        serverUrl: 'http://a/dakhila_camera',
        serverHistory:
            const ['http://a/dakhila_camera', 'http://b/dakhila_camera'],
      );
      expect(s.otherServers, ['http://b/dakhila_camera']);
    });
  });

  group('SyncSettings — prefs-এ লেখা/পড়া', () {
    test('save → load-এ serverHistory ও lastOkAt ফিরে আসে', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final s = SyncSettings(
        serverUrl: 'http://192.168.100.119/dakhila_camera',
        token: 't',
      );
      s.rememberServer('http://192.168.100.7/dakhila_camera');
      s.lastOkAt = '2026-09-27T10:00:00.000';
      await s.save(prefs);

      final loaded = SyncSettings.load(prefs);
      expect(loaded.serverHistory,
          contains('http://192.168.100.7/dakhila_camera'));
      expect(loaded.lastOkAt, '2026-09-27T10:00:00.000');
    });

    test('লগআউটে ঠিকানা/ইতিহাস থাকে, শুধু টোকেন যায়', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final s = SyncSettings(
        serverUrl: 'http://192.168.100.119/dakhila_camera',
        token: 't',
        email: 'a@b.c',
      );
      s.rememberServer('http://192.168.100.119/dakhila_camera');
      await s.save(prefs);
      await s.clearSession(prefs);

      final loaded = SyncSettings.load(prefs);
      expect(loaded.token, isEmpty);
      expect(loaded.serverUrl, 'http://192.168.100.119/dakhila_camera');
      expect(loaded.serverHistory, isNotEmpty);
    });

    test('ফাঁকা prefs-এ ইতিহাস পড়লে crash না', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final loaded = SyncSettings.load(prefs);
      expect(loaded.serverHistory, isEmpty);
      expect(loaded.lastOkAt, isNull);
    });
  });

  group('SyncProgress — ব্যাজ/বারের হিসাব', () {
    test('idle অবস্থায় শূন্য', () {
      const p = SyncProgress.empty;
      expect(p.isIdle, isTrue);
      expect(p.counter, '');
      expect(p.fraction, 0);
    });

    test('৩/২৫ → 0.12 অনুপাত ও `3/25` পাঠ', () {
      const p = SyncProgress(step: 2, totalSteps: 5, done: 3, total: 25);
      expect(p.isIdle, isFalse);
      expect(p.counter, '3/25');
      expect(p.fraction, closeTo(0.12, 0.001));
      expect(p.isRunning, isTrue);
    });

    test('সব শেষ (done==total) → isRunning নয়', () {
      const p = SyncProgress(done: 5, total: 5);
      expect(p.isRunning, isFalse);
      expect(p.fraction, 1.0);
    });

    test('done>total হলেও ১.০-এর বেশি হয় না', () {
      const p = SyncProgress(done: 9, total: 5);
      expect(p.fraction, 1.0);
    });
  });

  group('SyncDiagnostics — "সব ঠিক করুন"', () {
    Future<DiagReport> run({
      String url = 'http://192.168.100.119/dakhila_camera',
      bool loggedIn = true,
      bool autoSync = true,
      bool wifiOnly = true,
      int pending = 0,
      int failed = 0,
      int total = 0,
      bool onWifi = true,
      bool reachable = true,
      PingResult? ping,
      String? pingError,
      bool storageOk = true,
      bool onMobile = false,
    }) {
      return SyncDiagnostics.run(
        serverUrl: url,
        loggedIn: loggedIn,
        email: 'a@b.c',
        autoSync: autoSync,
        wifiOnly: wifiOnly,
        pending: pending,
        failed: failed,
        total: total,
        onWifi: onWifi,
        reachable: reachable,
        ping: ping,
        pingError: pingError,
        storageOk: storageOk,
        onMobile: onMobile,
      );
    }

    test('সব ঠিক থাকলে কোনো সমস্যা নেই', () async {
      final r = await run(
        ping: const PingResult(
            ok: true, dbOk: true, students: 120, time: 'x'),
        total: 10,
      );
      expect(r.allOk, isTrue);
      expect(r.summary, 'সব ঠিক আছে ✓');
    });

    test('সার্ভার বন্ধ → fail + "আগের ঠিকানা" সমাধান', () async {
      final r = await run(reachable: false, total: 5);
      final c = r.checks.firstWhere((e) => e.id == DiagId.serverPing);
      expect(c.status, DiagStatus.fail);
      expect(c.fix, SyncFix.tryOtherServer);
    });

    test('DB ত্রুটি → নির্দিষ্ট ব্যাখ্যা (MySQL চালু করুন)', () async {
      final r = await run(
        ping: const PingResult(ok: true, dbOk: false, students: 0, time: 'x'),
      );
      final c = r.checks.firstWhere((e) => e.id == DiagId.serverDb);
      expect(c.isFail, isTrue);
      expect(c.detail, contains('MySQL'));
    });

    test('লগইন না থাকলে relogin সমাধান', () async {
      final r = await run(loggedIn: false);
      final c = r.checks.firstWhere((e) => e.id == DiagId.login);
      expect(c.isFail, isTrue);
      expect(c.fix, SyncFix.relogin);
    });

    test('ওয়াইফাই না থাকলে + ছবি বাকি → wifiOnly বন্ধের সমাধান', () async {
      final r = await run(onWifi: false, pending: 12);
      final c = r.checks.firstWhere((e) => e.id == DiagId.wifi);
      expect(c.status, DiagStatus.warn);
      expect(c.detail, contains('12'));
      expect(c.fix, SyncFix.disableWifiOnly);
    });

    test('অটো-সিঙ্ক বন্ধ → চালু-করার সমাধান', () async {
      final r = await run(autoSync: false);
      final c = r.checks.firstWhere((e) => e.id == DiagId.autoSync);
      expect(c.fix, SyncFix.enableAutoSync);
    });

    test('ব্যর্থ ছবি থাকলে পুনরায়-চেষ্টার সমাধান', () async {
      final r = await run(failed: 3, total: 10);
      final c = r.checks.firstWhere((e) => e.id == DiagId.pending);
      expect(c.fix, SyncFix.retryFailed);
    });

    test('স্টোরেজ লেখা যায় না → fail', () async {
      final r = await run(storageOk: false);
      final c = r.checks.firstWhere((e) => e.id == DiagId.storage);
      expect(c.isFail, isTrue);
    });

    test('ঠিকানা না দিলে editServer — বাকি চেকগুলোও চলে', () async {
      final r = await run(url: '  ', loggedIn: false);
      expect(r.checks.map((e) => e.id), contains(DiagId.serverUrl));
      expect(r.checks.map((e) => e.id), contains(DiagId.login));
    });

    test('ping ব্যর্থের বার্তা পৃথক চেক হিসেবে আসে', () async {
      final r = await run(pingError: 'সংযোগ ব্যর্থ');
      final c = r.checks.firstWhere((e) => e.detail.contains('সংযোগ ব্যর্থ'));
      expect(c.fix, SyncFix.editServer);
    });

    // ── মাপা বাগ (২০২৬-১১-০৪, ফোনের স্ক্রিনশট): একই নেটওয়ার্ক ব্যর্থতাই
    //    "২ টি সমস্যা" দেখাত, কারণ TCP প্রোব ও HTTP ping দুটোই
    //    `DiagId.serverPing`-এ বসত। ──
    test('TCP+HTTP দুটোই ব্যর্থ → **একটাই** সমস্যা (ডাবল-কাউন্ট নয়)', () async {
      final r = await run(
        reachable: false,
        pingError: 'সার্ভার সাড়া দিচ্ছে না',
        total: 5,
      );
      expect(r.checks.length, 1);
      expect(r.checks.single.id, DiagId.serverPing);
      expect(r.checks.map((e) => e.id), isNot(contains(DiagId.serverHttp)));
      expect(r.summary, '1 টি সমস্যা');
    });

    test('প্রোব আটকালে কিন্তু HTTP সাড়া মিললে → লাল নয় (ফল-নেগেটিভ)', () async {
      final r = await run(
        reachable: false,
        ping: const PingResult(
            ok: true, dbOk: true, students: 42, time: 'x'),
      );
      expect(r.allOk, isTrue);
      final c = r.passed.firstWhere((e) => e.id == DiagId.serverPing);
      expect(c.detail, contains('পোর্ট-প্রোব'));
    });

    test('মোবাইল ডেটা চালু থাকলে বার্তা সেই কারণটি বলে (IP দোষ দেয় না)',
        () async {
      final r = await run(
        reachable: false,
        pingError: 'সার্ভার সাড়া দিচ্ছে না',
        onMobile: true,
      );
      expect(r.checks.length, 1);
      final c = r.checks.single;
      expect(c.detail, contains('মোবাইল ডেটা'));
      expect(c.detail, contains('192.168.100.119'));
      expect(c.detail, isNot(contains('IP বদলে গেছে')));
      expect(c.fix, SyncFix.none);
    });

    test('ওয়াইফাই না-থাকলে পরামর্শ = একই ওয়াইফাইয়ে আসা', () async {
      final r = await run(
        reachable: false,
        onWifi: false,
        pingError: 'সার্ভার সাড়া দিচ্ছে না',
      );
      // `network` সতর্কতা + একটাই নেটওয়ার্ক-ব্যর্থতা (ডাবল-কাউন্ট নয়)
      final fails = r.checks.where((e) => e.isFail).toList();
      expect(fails.length, 1);
      expect(fails.single.id, DiagId.serverPing);
      expect(fails.single.detail, contains('একই ওয়াইফাই'));
      expect(r.checks.map((e) => e.id), contains(DiagId.network));
    });

    test('পোর্ট খোলা অথচ HTTP ভাঙলে → আলাদা `serverHttp` + Apache পরামর্শ',
        () async {
      final r = await run(
        reachable: true,
        pingError: 'সার্ভার সাড়া দিচ্ছে না',
      );
      expect(r.checks.length, 1);
      final c = r.checks.single;
      expect(c.id, DiagId.serverHttp);
      expect(c.detail, contains('Apache'));
      expect(r.passed.map((e) => e.id), contains(DiagId.serverPing));
    });

    test('একটি ব্যর্থ হলেও বাকিগুলোর ফলও আসে', () async {
      final r = await run(
        loggedIn: false,
        autoSync: false,
        failed: 2,
        storageOk: false,
        total: 8,
      );
      expect(r.checks.length, greaterThanOrEqualTo(4));
      expect(r.hasFail, isTrue);
    });
  });
}
