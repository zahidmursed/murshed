import 'dart:convert';
import 'dart:io';

import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/services/sync_api.dart';
import 'package:flutter_test/flutter_test.dart';

/// Phase 1 (P0): login-কনট্রাক্ট রিগ্রেশন।
///
/// সার্ভার (`server/api/login.php`) নাম/ভূমিকা `user` অবজেক্টের ভেতরে পাঠায়।
/// আগে `m['name']`/`m['role']` পড়া হতো — ফলে `role` সবসময় `'teacher'` হয়ে
/// admin-অনুমতির সব ফিচার নীরবে বন্ধ ছিল, অথচ কোনো টেস্ট তা ধরেনি।
/// এই ফাইল সেই ফাঁক বন্ধ করে।
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SyncApi.verifyDocs — ডক-মিলন', () {
    late HttpServer server;
    late String base;
    late List<List<dynamic>> batches;
    HttpOverrides? saved;

    setUp(() async {
      // flutter_test-এর ডিফল্ট HttpClient সব রিকোয়েস্টে ৪০০ দেয় —
      // লোকাল টেস্ট-সার্ভারের জন্য override সরিয়ে দিই (cloud_import_test-এর মতো)।
      saved = HttpOverrides.current;
      HttpOverrides.global = null;
      batches = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((req) async {
        final body = await utf8.decoder.bind(req).join();
        final items = (jsonDecode(body)['items'] as List).cast<Map>();
        batches.add(items);
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'ok': true,
          // 554 = সার্ভারে আছে; বাকিরা নেই
          'present': [
            for (final it in items)
              if ('${it['dakhila']}' == '554') it
          ],
          'missing': [
            for (final it in items)
              if ('${it['dakhila']}' != '554') it
          ],
        }));
        await req.response.close();
      });
    });

    tearDown(() async {
      HttpOverrides.global = saved;
      await server.close(force: true);
    });

    test('present/missing → dakhila|TYPE কী-সেট', () async {
      final api = SyncApi(baseUrl: base, token: 't');
      addTearDown(api.dispose);
      final res = await api.verifyDocs([
        {'dakhila': '554', 'doc_type': 'PHOTO'},
        {'dakhila': '555', 'doc_type': 'BIRTH'},
      ]);
      expect(res.present, contains('554|PHOTO'));
      expect(res.missing, contains('555|BIRTH'));
      expect(res.present, isNot(contains('555|BIRTH')));
    });

    test('৫০০-র বেশি আইটেম টুকরো টুকরো যায় (সার্ভার-সীমা)', () async {
      final api = SyncApi(baseUrl: base, token: 't');
      addTearDown(api.dispose);
      final items = <Map<String, String>>[
        for (var i = 0; i < 1100; i++)
          {'dakhila': '${2000 + i}', 'doc_type': 'FORM'},
      ];
      final res = await api.verifyDocs(items);
      expect(batches.map((b) => b.length), [500, 500, 100]);
      expect(res.missing, hasLength(1100));
    });

    test('পুরোনো সার্ভারে endpoint নেই (404 HTML) → VERIFY_UNSUPPORTED',
        () async {
      final old = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      old.listen((req) async {
        req.response.statusCode = 404;
        req.response
          ..headers.contentType = ContentType.html
          ..write('<html>Not Found</html>');
        await req.response.close();
      });
      final api = SyncApi(baseUrl: 'http://127.0.0.1:${old.port}', token: 't');
      addTearDown(() async {
        api.dispose();
        await old.close(force: true);
      });
      await expectLater(
        api.verifyDocs([
          {'dakhila': '554', 'doc_type': 'PHOTO'}
        ]),
        throwsA(predicate((e) =>
            e is SyncApiException && e.code == 'VERIFY_UNSUPPORTED')),
      );
    });
  });

  group('SyncApi.parseLogin — সার্ভারের আসল শেপ (user nested)', () {
    test('admin: full_name ও role ঠিকভাবে পড়ে', () {
      final r = SyncApi.parseLogin({
        'ok': true,
        'token': 'abc123',
        'expires_at': '2026-11-01T00:00:00Z',
        'user': {
          'id': 'uuid-1',
          'email': 'admin@madrasa.com',
          'full_name': 'মুফতি আব্দুল্লাহ',
          'role': 'admin',
        },
      });
      expect(r.token, 'abc123');
      expect(r.name, 'মুফতি আব্দুল্লাহ');
      expect(r.role, 'admin');
    });

    test('teacher: role teacher-ই থাকে (admin অনুমতি পায় না)', () {
      final r = SyncApi.parseLogin({
        'ok': true,
        'token': 't2',
        'user': {'full_name': 'শিক্ষক', 'role': 'teacher'},
      });
      expect(r.role, 'teacher');
      expect(r.name, 'শিক্ষক');
    });

    test('role না এলে নিরাপদ ডিফল্ট = teacher (admin নয়)', () {
      final r = SyncApi.parseLogin({
        'ok': true,
        'token': 't3',
        'user': {'full_name': 'নাম'},
      });
      expect(r.role, 'teacher');
    });
  });

  group('SyncApi.parseLogin — fallback/সীমা', () {
    test('ফ্ল্যাট শেপও চলে (পুরনো/ভিন্ন সার্ভার)', () {
      final r = SyncApi.parseLogin({
        'ok': true,
        'token': 't4',
        'name': 'ফ্ল্যাট নাম',
        'role': 'admin',
      });
      expect(r.name, 'ফ্ল্যাট নাম');
      expect(r.role, 'admin');
    });

    test('user না থাকলে নাম খালি, role teacher — ক্র্যাশ নয়', () {
      final r = SyncApi.parseLogin({'ok': true, 'token': 't5'});
      expect(r.token, 't5');
      expect(r.name, '');
      expect(r.role, 'teacher');
    });

    test('user null/ভুল টাইপ হলে ক্র্যাশ নয়', () {
      final r = SyncApi.parseLogin({'token': 't6', 'user': null});
      expect(r.role, 'teacher');
      expect(r.name, '');
    });

    test('খালি role → teacher (isAdmin কখনো দুর্ঘটনায় সত্য হয় না)', () {
      final r = SyncApi.parseLogin({
        'token': 't7',
        'user': {'role': ''},
      });
      expect(r.role, 'teacher');
    });

    test('parseLogin → SyncSettings.isAdmin সত্য হয় (admin-ফিচার খোলে)',
        () {
      final r = SyncApi.parseLogin({
        'token': 't8',
        'user': {'full_name': 'প্রধান', 'role': 'admin'},
      });
      final settings = SyncSettings(role: r.role, token: r.token);
      expect(settings.isAdmin, isTrue,
          reason: 'ঠিক এই চেইনটিই ভাঙা ছিল — role ভুল পড়ায় admin আপলোড বন্ধ ছিল');
      expect(settings.teacherName, '');
      expect(settings.role, 'admin');
    });
  });
}
