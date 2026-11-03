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
