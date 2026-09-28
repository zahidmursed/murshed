import 'dart:io';

import 'package:dakhila_camera/services/sync_api.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// ডিভাইস-তথ্য পাঠানোর রক্ষাকবচ।
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('চ্যানেলের নাম MainActivity-এর channelName-এর হুবহু সমান', () {
    // ভিন্ন নাম হলে MethodCall কোনো ত্রুটি না করেই ফাঁকা ফেরত দেয়, ফলে
    // অ্যাপ চুপচাপ চলে যায় আর কারণ খুঁজে পাওয়া যায় না — তাই নাম মিলিয়ে দেখা।
    const kotlin = 'android/app/src/main/kotlin/com/madrasa/dakhilacamera/MainActivity.kt';
    final src = File(kotlin).readAsStringSync();
    final m = RegExp(r'channelName\s*=\s*"([^"]+)"').firstMatch(src);
    expect(m, isNotNull, reason: 'MainActivity-তে channelName পাওয়া যায়নি');

    // Dart-ঘোষণাটি খুঁজে বের করি (সরাসরি private ক্ষেত্র পড়া যায় না)।
    final dart = File('lib/services/sync_api.dart').readAsStringSync();
    final d = RegExp(r"MethodChannel\('([^']+)'\)").firstMatch(dart);
    expect(d, isNotNull, reason: 'sync_api.dart-এ MethodChannel পাওয়া যায়নি');

    expect(d!.group(1), m!.group(1),
        reason: 'চ্যানেলের নাম মেলেনি — ডিভাইস-তথ্য নীরবে ব্যবহৃত হবে না');
  });

  test('ডিভাইস-তথ্য লোকাল প্ল্যাটফর্মে ফাঁকা মান দেয় (লগইন ভাঙে না)', () async {
    final m = await DeviceInfo.read();
    expect(m.containsKey('manufacturer'), isTrue);
    expect(m.containsKey('model'), isTrue);
    expect(m.containsKey('sdk'), isTrue);
    // টেস্ট-পরিবেশে কোনো চ্যানেল নেই, তাই মান ফাঁকা হওয়ার কথা — লগইন যেন
    // ফাঁকা মান নিয়েও চলতে পারে।
    expect(m['model'], isA<String>());
  });
}
