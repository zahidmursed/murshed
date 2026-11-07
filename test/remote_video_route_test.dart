/// #৯৫ — রিমোট স্ট্রিম থেকে **ভিডিও-সহ স্ট্রিম** বেছে নেওয়ার খাঁটি-Dart নিয়ম।
///
/// বাগের রূপ (ব্যবহারকারীর বর্ণনা ০৭/Nov): «ভিডিও কল দিলে কল রিসিভ হয়, কথা
/// হয়, কিন্তু ভিডিও লাইভ দেখায় না।» কারণ: Android/iOS-এর unified-plan
/// `RTCPeerConnection` **`onAddStream` ফায়ার করে না** — রিমোট মিডিয়া আসে
/// `onTrack`-এ, প্রতি ট্র্যাকে। পুরোনো কোড রেন্ডারার বাঁধত কেবল
/// `onAddStream`-এ, তাই অডিও শোনা যেত (অডিও প্লাগিন নিজেই চালায়) আর ছবি
/// কালো থাকত।
///
/// এখানে সিদ্ধান্ত-অংশটি (কোন স্ট্রিমটি বাঁধা হবে) প্লাগিন-টাইপমুক্ত, তাই
/// `flutter test`-এ মাপা যায়; `MediaStream`-ধরা অংশ দুটি (`call_service.dart`,
/// `rtc_peer_engine.dart`) এই একই রাউটার ব্যবহার করে।
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/services/remote_video_route.dart';

void main() {
  group('RemoteStreamRouter', () {
    test('শুধু অডিও → ভিডিও-স্ট্রিম নেই (রেন্ডারার বাঁধা অর্থহীন)', () {
      final r = RemoteStreamRouter()..addStream('s1', ['audio']);
      expect(r.hasVideo, isFalse);
      expect(r.videoStreamId, isNull);
      expect(r.kindsOf('s1'), ['audio']);
    });

    test('একই স্ট্রিমে অডিও আগে, ভিডিও পরে → মার্জ হয়, প্রতিস্থাপন নয়', () {
      final r = RemoteStreamRouter()
        ..addStream('s1', ['audio'])
        ..addStream('s1', ['video']);
      expect(r.kindsOf('s1'), ['audio', 'video']);
      expect(r.videoStreamId, 's1');
    });

    test('দুই আলাদা স্ট্রিম (অডিও #১, ভিডিও #২) → **ভিডিওটিই** বাছা', () {
      final r = RemoteStreamRouter()
        ..addStream('s-audio', ['audio'])
        ..addStream('s-video', ['video']);
      expect(r.videoStreamId, 's-video',
          reason: 'ভুলটিই ছিল এখানে: প্রথম/অডিও স্ট্রিম বাঁধলে ছবি কালো');
    });

    test('ঢুকাক্রমে প্রথম ভিডিও-সহ স্ট্রিমই জয়ী (দুই ভিডিও হলেও স্থির)', () {
      final r = RemoteStreamRouter()
        ..addStream('v1', ['video'])
        ..addStream('v2', ['video']);
      expect(r.videoStreamId, 'v1');
    });

    test('খালি আইডি উপেক্ষা — ম্যাপে ভুতুড়ে স্ট্রিম জমে না', () {
      final r = RemoteStreamRouter()
        ..addStream('', ['video'])
        ..addStream('s1', ['audio']);
      expect(r.streamIds, ['s1']);
      expect(r.hasAny, isTrue);
    });

    test('clear() → নতুন কলের জন্য আগের হিসাব নেই', () {
      final r = RemoteStreamRouter()..addStream('s1', ['audio', 'video']);
      r.clear();
      expect(r.hasAny, isFalse);
      expect(r.videoStreamId, isNull);
      expect(r.kindsOf('s1'), isEmpty);
    });

    test('kindsOf অ-পরিবর্তনীয় — বাইরে থেকে ম্যাপ নড়ানো যায় না', () {
      final r = RemoteStreamRouter()..addStream('s1', ['audio']);
      expect(() => r.kindsOf('s1').add('video'), throwsUnsupportedError);
    });
  });
}
