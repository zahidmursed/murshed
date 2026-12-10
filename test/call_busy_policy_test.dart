/// **কল-ব্যস্ত নীতি** (ধাপ ৭) — চলতি/রিং-অবস্থায় নতুন কল, আর চলতি কলের
/// মাঝে ভিন্ন কলের `busy`-সিগন্যালের প্রভাব।
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/call_models.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/services/call_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'group_fakes.dart';

late SyncSettings _settings;

Map<dynamic, dynamic> sig(String event,
        {String from = 'B', String callId = 'C1', String conv = 'conv-1'}) =>
    {
      'type': 'signal',
      'event': event,
      'from': from,
      'to': 'A',
      'call_id': callId,
      'conv': conv,
    };

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    _settings = SyncSettings.load(prefs)
      ..serverUrl = 'http://127.0.0.1/Jamiatussunnah_apps'
      ..token = 'TESTTOKEN';
  });

  CallService mk(FakeApi api, FakeSource src) =>
      CallService(settings: _settings, api: api)
        ..meId = 'A'
        ..skipPermissions = true
        ..attachSource(src);

  test('রিং-অবস্থায় আবার কল → false, স্পষ্ট বার্তা, সার্ভারে কিছুই যায় না',
      () async {
    final api = FakeApi();
    final calls = mk(api, FakeSource());
    await calls.handleSignal(sig('ring'));
    expect(calls.phase, CallPhase.incomingRinging);

    final ok = await calls.place('conv-1', 'B', 'বি');
    expect(ok, isFalse);
    expect(calls.lastError, contains('ইতিমধ্যে'));
    expect(api.to('call_create.php'), isEmpty,
        reason: 'ব্যস্ত অবস্থায় সার্ভারে নতুন কল-সারি তৈরি হবে না');
    expect(calls.phase, CallPhase.incomingRinging,
        reason: 'চলতি (আসা) কল অটুট');
  });

  test('চলমান কলে ভিন্ন call_id-র busy → চলতি কল কাটে না', () async {
    final calls = mk(FakeApi(), FakeSource());
    await calls.handleSignal(sig('ring'));
    calls.machine.accept(DateTime.now());
    expect(calls.phase, CallPhase.active);
    expect(calls.callId, 'C1');

    await calls.handleSignal(sig('busy', from: 'X', callId: 'C2'));
    expect(calls.phase, CallPhase.active);
    expect(calls.callId, 'C1');
  });

  test('ব্যস্ত অবস্থায় দ্বিতীয় ইনকামিং রিং → প্রেরককে busy, রাজ্য বদলায় না',
      () async {
    final src = FakeSource();
    final calls = mk(FakeApi(), src);
    await calls.handleSignal(sig('ring'));
    calls.machine.accept(DateTime.now());
    expect(calls.phase, CallPhase.active);

    await calls.handleSignal(sig('ring', from: 'X', callId: 'C2'));
    expect(calls.phase, CallPhase.active, reason: 'দ্বিতীয় ডাক গ্রহণ নয়');
    expect(calls.callId, 'C1');

    final busy = src.out
        .where((m) => m['event'] == 'busy' && m['call_id'] == 'C2')
        .toList();
    expect(busy, isNotEmpty, reason: 'নতুন প্রেরক X-কে busy জানানো হয়');
    expect(busy.first['to'], 'X');
  });
}
