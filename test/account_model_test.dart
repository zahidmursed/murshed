import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/services/sync_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// ইউজার-প্রোফাইল (২০২৬-১১-১৮) — মডেল/কনট্রাক্ট রিগ্রেশন।
///
/// সার্ভারের নতুন ফিল্ড (`must_change_password`) পুরোনো কন্ট্রাক্টের সাথে
/// মিশে গেলে যেন অ্যাপ না ভাঙে এবং সেশন/প্রোফাইল-পার্সিং ঠিক থাকে।
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LoginResult.mustChangePassword', () {
    test('user অবজেক্টে 1 হলে true', () {
      final r = SyncApi.parseLogin({
        'token': 't1',
        'user': {
          'full_name': 'করিম',
          'role': 'teacher',
          'must_change_password': 1,
        },
      });
      expect(r.token, 't1');
      expect(r.name, 'করিম');
      expect(r.role, 'teacher');
      expect(r.mustChangePassword, true);
    });

    test('na thakle / 0 hole false (purono server)', () {
      final a = SyncApi.parseLogin({
        'token': 't2',
        'user': {'full_name': 'রহিম', 'role': 'admin'},
      });
      expect(a.mustChangePassword, false);
      expect(a.role, 'admin');

      final b = SyncApi.parseLogin({
        'token': 't3',
        'user': {'full_name': 'সালিম', 'must_change_password': 0},
      });
      expect(b.mustChangePassword, false);
    });

    test('flat shape (legacy) o bool true', () {
      final r = SyncApi.parseLogin({
        'token': 't4',
        'name': 'ফাতিমা',
        'role': 'teacher',
        'must_change_password': true,
      });
      expect(r.name, 'ফাতিমা');
      expect(r.mustChangePassword, true);
    });
  });

  group('AccountProfile.fromJson', () {
    test('nested user + int flag', () {
      final p = AccountProfile.fromJson({
        'ok': true,
        'user': {
          'id': 'u-1',
          'email': 'a@b.c',
          'username': 'karim',
          'full_name': 'করিম',
          'role': 'admin',
          'must_change_password': 1,
          'last_login_at': '2026-11-18 10:00:00',
          'last_login_ip': '127.0.0.1',
          'created_at': '2026-01-01 00:00:00',
        },
      });
      expect(p.id, 'u-1');
      expect(p.fullName, 'করিম');
      expect(p.isAdmin, true);
      expect(p.mustChangePassword, true);
      expect(p.lastLoginIp, '127.0.0.1');
    });

    test('flat map + missing fields default', () {
      final p = AccountProfile.fromJson({'email': 'x@y.z'});
      expect(p.email, 'x@y.z');
      expect(p.role, 'teacher');
      expect(p.mustChangePassword, false);
      expect(p.username, '');
    });
  });

  group('AccountSession.fromJson', () {
    test('key/online/current ঠিক পড়ে; পূর্ণ টোকেন নেই', () {
      final s = AccountSession.fromJson({
        'key': 'abcdef123456',
        'label': 'Samsung SM-A125F',
        'device_id': 'dev-1',
        'android': '13',
        'app_version': '1.0.101',
        'last_seen_at': '2026-11-18T05:00:00Z',
        'expires_at': '2027-01-17T05:00:00Z',
        'online': true,
        'current': true,
      });
      expect(s.key, 'abcdef123456');
      expect(s.label, 'Samsung SM-A125F');
      expect(s.online, true);
      expect(s.current, true);
      expect(s.appVersion, '1.0.101');
    });

    test('khali map → নিরাপদ ডিফল্ট', () {
      final s = AccountSession.fromJson({});
      expect(s.key, '');
      expect(s.deviceId, '');
      expect(s.online, false);
      expect(s.current, false);
    });
  });

  group('SyncSettings.mustChangePassword persistence', () {
    test('default false; save/load round-trip; clearSession resets', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final s = SyncSettings.load(prefs);
      expect(s.mustChangePassword, false);

      s.mustChangePassword = true;
      await s.save(prefs);
      expect(SyncSettings.load(prefs).mustChangePassword, true);

      await s.clearSession(prefs);
      expect(SyncSettings.load(prefs).mustChangePassword, false);
    });
  });
}
