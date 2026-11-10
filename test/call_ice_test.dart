/// STUN/TURN ইনজেকশন — অ্যাপের ICE-লোডার (`CallService._loadIceServers`)।
///
// কেন: ইন্টারনেট/শেয়ার্ড-হোস্টিং কলে NAT-পার হতে STUN/TURN লাগে। ক্রেডেনশিয়াল
/// APK-তে হার্ডকোড নয় — সার্ভারের `config.php` → `call_ice.php` থেকে আনা হয়।
/// এই টেস্ট ফেক API-তে সার্ভার-মান বসিয়ে প্রমাণ করে:
///  (১) সার্ভার STUN/TURN দিলে কল-ইঞ্জিন সেটিই পায়,
///  (২) একবার আনা → ক্যাশ (বারবার নেট-ডাক নয়),
///  (৩) সার্ভার খালি/পুরোনো/অগম্য → LAN host-only `[]`-এ ফেরে (কল ভাঙে না)।
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/services/call_service.dart';
import 'package:jamiatussunnah_apps/services/sync_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'group_fakes.dart';

late SyncSettings _settings;

/// পুরোনো/অগম্য সার্ভার-সিম: chatGet ছুড়ে দেয় → লোডার `[]`-এ ফিরবে।
class _ThrowApi extends FakeApi {
  @override
  Future<Map<String, dynamic>> chatGet(String file,
      [Map<String, String>? query, int timeoutMs = 20000]) async {
    throw const SyncApiException(404, 'NOT_FOUND', 'endpoint নেই');
  }
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    _settings = SyncSettings.load(prefs)
      ..serverUrl = 'http://127.0.0.1/Jamiatussunnah_apps'
      ..token = 'TESTTOKEN';
  });

  CallService mk(FakeApi api) => CallService(settings: _settings, api: api)
    ..meId = 'A'
    ..skipPermissions = true;

  test('সার্ভার STUN/TURN দিলে কল-ইঞ্জিন সেটিই পায়', () async {
    final api = FakeApi();
    api.getReplies.add({
      'ok': true,
      'ice_servers': [
        {'urls': 'stun:stun.example.org:3478'},
        {'urls': 'turn:turn.example.org:3478', 'username': 'u', 'credential': 'p'},
      ],
    });
    final calls = mk(api);
    final ice = await calls.loadIceServersForTest();
    expect(ice.length, 2);
    expect(ice[0]['urls'], 'stun:stun.example.org:3478');
    expect(ice[1]['username'], 'u');
    expect(ice[1]['credential'], 'p');
    expect(api.getTo('call_ice.php').length, 1);
  });

  test('একবার আনা → ক্যাশ (দ্বিতীয়বার নেট-ডাক নয়)', () async {
    final api = FakeApi();
    api.getReplies.add({
      'ok': true,
      'ice_servers': [
        {'urls': 'stun:stun.example.org:3478'},
      ],
    });
    final calls = mk(api);
    final a = await calls.loadIceServersForTest();
    final b = await calls.loadIceServersForTest();
    expect(identical(a, b), isTrue);
    expect(api.getTo('call_ice.php').length, 1); // দুইবার লোড, একবারই fetch
  });

  test('সার্ভার খালি দিলে (LAN) → host-only []', () async {
    final api = FakeApi();
    api.getReplies.add({'ok': true, 'ice_servers': []});
    final calls = mk(api);
    expect(await calls.loadIceServersForTest(), isEmpty);
  });

  test('ok:false / ice_servers নেই → []-এ ফেরে', () async {
    final api = FakeApi();
    api.getReplies.add({'ok': false}); // ice_servers কী নেই
    final calls = mk(api);
    expect(await calls.loadIceServersForTest(), isEmpty);
  });

  test('পুরোনো/অগম্য সার্ভার (404) → LAN host-only []', () async {
    final calls = mk(_ThrowApi());
    expect(await calls.loadIceServersForTest(), isEmpty);
  });
}