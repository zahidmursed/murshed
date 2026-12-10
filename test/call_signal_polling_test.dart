/// ws-এর বদমেজাজি পথ — **সিগন্যাল পোলিং ফলব্যাক** (টাস্ক #৮৩)।
///
/// সমস্যা (কোড-প্রমাণিত): `hangup`/`cancel`/`bye` শুধু WebSocket-এই আসত;
/// পোলিং-ফলব্যাক `messages_pull.php` তোলে, সিগন্যাল নয়। ফলে ওপাশের ফোনের ws
/// বিচ্ছিন্ন থাকলে সে কাটলে/বাতিল করলেও এই পাশের স্ক্রিন ৪৫ সেকেন্ড পর্যন্ত
/// "রিং হচ্ছে…" দেখাতেই থাকত।
///
/// প্রমাণ হয়: (১) `pollSignals()` নিজের আউটবক্স টানে ও সেই **একই**
/// `handleSignal()` পথেই চালায় (দ্বিতীয় ব্যাখ্যা-লজিক নেই), (২) কার্সর এগোয়
/// `max_id`-তে — পরের টানে পুরোনো সারি আবার চাওয়া হয় না, (৩) অন্য `call_id`র
/// ইভেন্ট রাজ্য বদলায় না তবু কার্সর এগোয় (রিপ্লে-নিরাপদ), (৪) টাইমার
/// চালু/বন্ধ ডুপ-কলেও ভাঙে না।
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/call_models.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/services/call_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'group_fakes.dart';

late SyncSettings _settings;

Map<dynamic, dynamic> sig(String event, {String from = 'B', String to = 'A',
    String callId = 'C1', String conv = 'conv-1'}) =>
    {'type': 'signal', 'event': event, 'from': from, 'to': to,
      'call_id': callId, 'conv': conv};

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
    ..skipPermissions = true
    ..attachSource(FakeSource());

  test('রিং-এ থাকা অবস্থায় পোল করা hangup → কল শেষ (ws ছাড়াই)', () async {
    final api = FakeApi();
    final calls = mk(api);
    await calls.handleSignal(sig('ring'));
    expect(calls.phase, CallPhase.incomingRinging);

    api.getReplies.add({
      'ok': true,
      'max_id': 41,
      'signals': [sig('hangup')],
    });
    await calls.pollSignals();

    expect(calls.phase, CallPhase.ended);
    expect(calls.machine.endReason, CallEndReason.remoteHangup);
    final req = api.getTo('call_signals_pull.php').single;
    expect(req['after_id'], '0', reason: 'প্রথম টান শুরু হয় শূন্য কার্সর থেকে');
  });

  test('কার্সর `max_id`-তে এগোয় — দ্বিতীয় টানে পুরোনো সারি চাওয়া হয় না',
      () async {
    final api = FakeApi();
    final calls = mk(api);
    await calls.handleSignal(sig('ring'));

    api.getReplies.add({'ok': true, 'max_id': 41, 'signals': [sig('hangup')]});
    await calls.pollSignals();
    api.getReplies.add({'ok': true, 'max_id': 41, 'signals': <Map<String, dynamic>>[]});
    await calls.pollSignals();

    final reqs = api.getTo('call_signals_pull.php');
    expect(reqs.length, 2);
    expect(reqs.last['after_id'], '41');
  });

  test('অন্য কলের hangup উপেক্ষা — রাজ্য অটুট, তবু কার্সর এগোয়', () async {
    final api = FakeApi();
    final calls = mk(api);
    await calls.handleSignal(sig('ring', callId: 'C1'));

    api.getReplies.add({
      'ok': true,
      'max_id': 77,
      'signals': [sig('hangup', callId: 'C-পুরোনো')],
    });
    await calls.pollSignals();

    expect(calls.phase, CallPhase.incomingRinging,
        reason: 'অপরিচিত call_id রাজ্য বদলাতে পারে না');
    expect(calls.machine.callId, 'C1');

    api.getReplies.add({'ok': true, 'max_id': 77, 'signals': <Map<String, dynamic>>[]});
    await calls.pollSignals();
    expect(api.getTo('call_signals_pull.php').last['after_id'], '77');
  });

  test('সার্ভার ৪০১ দিলে কার্সর এগোয় না — পরের টানে আবার চেষ্টা', () async {
    final api = FakeApi();
    final calls = mk(api);
    await calls.handleSignal(sig('ring'));

    api.getReplies.add({'ok': false, 'error': 'NO_TOKEN'}); // max_id নেই
    await calls.pollSignals();
    expect(calls.phase, CallPhase.incomingRinging);

    api.getReplies.add({'ok': true, 'max_id': 12, 'signals': [sig('hangup')]});
    await calls.pollSignals();
    expect(calls.phase, CallPhase.ended);
    expect(api.getTo('call_signals_pull.php').last['after_id'], '0',
        reason: 'ব্যর্থ টানের পরেও কার্সর শূন্যই থাকতে হবে (ইভেন্ট হারানো চলবে না)');
  });

  test('ব্যর্থ সিগন্যাল পরের সিগন্যাল আটকায় না — ব্যাচ শেষে কার্সর এগোয়',
      () async {
    // লাইভ-বাগ (#১০১): accept-এর হ্যান্ডলার ব্যতিক্রম ছুড়লে একই HTTP-ব্যাচের
    // `answer`/`hangup` প্রসেস না-হয়ে আটকে যেত — কার্সর না-এগিয়ে ডাক আবার
    // সেই ব্যাচই আনত। এখন প্রতি-সিগন্যাল আলাদা try/catch, কার্সর max_id-তে।
    final api = FakeApi();
    final calls = _ThrowingCalls(settings: _settings, api: api)
      ..meId = 'A'
      ..skipPermissions = true
      ..attachSource(FakeSource());
    await calls.handleSignal(sig('ring'));
    expect(calls.phase, CallPhase.incomingRinging);

    api.getReplies.add({
      'ok': true,
      'max_id': 55,
      'signals': [sig('accept'), sig('hangup')],
    });
    await calls.pollSignals();

    expect(calls.phase, CallPhase.ended,
        reason: 'প্রথম সিগন্যাল ব্যর্থ হলেও পরের hangup কাজ করতে হবে');

    api.getReplies
        .add({'ok': true, 'max_id': 55, 'signals': <Map<String, dynamic>>[]});
    await calls.pollSignals();
    expect(api.getTo('call_signals_pull.php').last['after_id'], '55',
        reason: 'ব্যর্থ সিগন্যালের পরেও কার্সর এগোতে হবে, নাহলে একই ব্যাচ রিপ্লে হয়');
  });

  test('startSignalPolling/stopSignalPolling — ডুপ-স্টার্টেও একটাই টাইমার',
      () async {
    final calls = mk(FakeApi());
    expect(calls.signalPolling, isFalse);
    calls.startSignalPolling();
    calls.startSignalPolling(); // ডুপ
    expect(calls.signalPolling, isTrue);
    calls.stopSignalPolling();
    calls.stopSignalPolling(); // ডুপ-স্টপ নিরাপদ
    expect(calls.signalPolling, isFalse);
  });

  test('#৮৯ ব্যবধান বদলালে টাইমারও বদলায় (৬ সে. → ৫ সে.), আর ফেরত দিলে থামে',
      () async {
    final api = FakeApi();
    final calls = mk(api);

    calls.startSignalPolling(every: const Duration(seconds: 6));
    expect(calls.signalPollInterval, const Duration(seconds: 6));
    calls.startSignalPolling(every: const Duration(seconds: 6)); // ডুপ = নো-অপ
    expect(calls.signalPollInterval, const Duration(seconds: 6));

    calls.startSignalPolling(every: const Duration(seconds: 5));
    expect(calls.signalPollInterval, const Duration(seconds: 5),
        reason: 'কলে ঢোকার পর আগের ৬ সে.-টাইমারই চলতে থাকলে রি-টাইম বড় থাকত');

    calls.startSignalPolling(every: const Duration(seconds: 15));
    expect(calls.signalPollInterval, const Duration(seconds: 15));

    calls.stopSignalPolling();
    expect(calls.signalPollInterval, isNull);

    // প্রতি ব্যবধান-পরিবর্তনে একবার তাজা টান হয় (কার্সর এগোনোর সুযোগ)
    final before = api.getTo('call_signals_pull.php').length;
    expect(before, greaterThan(0));
  });
}

/// `accept`-এ ইচ্ছাকৃতভাবে ব্যর্থ হয় — পোলিংয়ের প্রতি-সিগন্যাল বিচ্ছিন্নতা
/// (এক ফ্রেমের ব্যতিক্রমে বাকি ফ্রেম না-হারানো) প্রমাণ করার জন্য।
class _ThrowingCalls extends CallService {
  _ThrowingCalls({required super.settings, super.api});

  @override
  Future<void> handleSignal(Map<dynamic, dynamic> raw) async {
    if (raw['event'] == 'accept') {
      throw StateError('ইচ্ছাকৃত ব্যর্থতা');
    }
    await super.handleSignal(raw);
  }
}
