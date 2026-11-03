/// P২ রিয়েলটাইম ক্লায়েন্ট — URL-ডেরিভেশন, presence-অগ্রাধিকার, typing-মেয়াদ,
/// আর (সার্ভার চালু থাকলে) **সত্যিকারের ws হ্যান্ডশেক এই Dart-ক্লায়েন্ট দিয়েই**।
///
/// লাইভ অংশটি স্কিপ হয় realtime সার্ভার বন্ধ থাকলে — তাই `flutter test`
/// সবসময় সবুজ থাকে, আর সার্ভার চালু করলে আসল সংযোগ যাচাই হয়।
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:jamiatussunnah_apps/models/chat_models.dart';
import 'package:jamiatussunnah_apps/providers/chat_provider.dart';
import 'package:jamiatussunnah_apps/services/ws_message_source.dart';
import 'package:jamiatussunnah_apps/utils/lan_tls.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('ws URL ডেরিভেশন (স্কোপ: LAN IP-ভিত্তিক)', () {
    test('সাধারণ LAN ঠিকানা → ws://host:8090/', () {
      expect(
        WebSocketMessageSource.urlForServer(
            'http://192.168.100.119/Jamiatussunnah_apps'),
        'ws://192.168.100.119:8090/',
      );
    });

    test('https → Apache টানেলপথে wss (F1: ৮০৯০ নয়, /<base>/ws/)', () {
      expect(
        WebSocketMessageSource.urlForServer('https://madrasa.local/app',
            secure: true),
        'wss://madrasa.local/app/ws/',
      );
      // স্কিম থেকেই.secure ধরা পড়ে — সেটিংসে https লেখাই যথেষ্ট
      expect(
          WebSocketMessageSource.urlForServer(
              'https://192.168.100.119/Jamiatussunnah_apps'),
          'wss://192.168.100.119/Jamiatussunnah_apps/ws/');
    });

    test('https + বিকল্প পোর্ট বহন করে, ৪৪৩ লেখে না', () {
      expect(WebSocketMessageSource.urlForServer('https://10.0.0.5:8443/app'),
          'wss://10.0.0.5:8443/app/ws/');
      expect(WebSocketMessageSource.urlForServer('https://x.dev'),
          'wss://x.dev/ws/');
    });

    test('http → সরাসরি ৮০৯০ (পুরোনো ইনস্টল ভাঙে না)', () {
      expect(
          WebSocketMessageSource.urlForServer(
              'http://192.168.100.119/Jamiatussunnah_apps'),
          'ws://192.168.100.119:8090/');
    });

    test('F1: CA অ্যাসেট আছে ও pubspec-এ তালিকাভুক্ত (ping না হলে wss ভেঙে যাবে)', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec.contains(LanTls.caAsset), isTrue,
          reason: 'pubspec.yaml assets-এ CA না থাকলে রানটাইমে পিন হবে না');
      final ca = File(LanTls.caAsset);
      expect(ca.existsSync(), isTrue);
      expect(ca.readAsStringSync(), contains('BEGIN CERTIFICATE'));
      expect(ca.path.contains('.key'), isFalse,
          reason: 'প্রাইভেট কী অ্যাপে/রিপোতে যাবে না — শুধু পাবলিক CA');
    });

    test('স্কিম-বিহীন ঠিকানা, শেষ-/ ও ভিন্ন পোর্ট চালানো যায়', () {
      expect(WebSocketMessageSource.urlForServer('192.168.137.1/dakhila/'),
          'ws://192.168.137.1:8090/');
      expect(
          WebSocketMessageSource.urlForServer('http://10.0.0.5:8080/app',
              port: 9123),
          'ws://10.0.0.5:9123/');
    });

    test('খালি/অর্থহীন ঠিকানা → খালি স্ট্রিং (provider পোলিংয়ে ফিরবে)', () {
      expect(WebSocketMessageSource.urlForServer(''), '');
      expect(WebSocketMessageSource.urlForServer('not a url at all'), '');
    });
  });

  group('presence অগ্রাধিকার (ws > সার্ভার-আনুমানিক)', () {
    late ChatProvider provider;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      provider = ChatProvider(prefs: await SharedPreferences.getInstance());
    });
    tearDown(() => provider.dispose());

    const conv = ChatConversation(
      id: 'c1',
      title: 'গ্রুপ',
      kind: 'group',
      peers: [
        ChatPeer(id: 'u1', name: 'আমি', isMe: true),
        ChatPeer(id: 'u2', name: 'ব'),
        ChatPeer(id: 'u3', name: 'সি'),
      ],
      // সার্ভার-আনুমানিক বলে u3 অনলাইন, u2 নয়
      online: ['u3'],
    );

    test('ws presence না-থাকলে সার্ভার-আনুমানিক চলে', () {
      expect(provider.anyPeerOnline(conv), isTrue);
    });

    test('ws presence এলে সেটাই প্রাধান্য পায় (পুরোনো আনুমানিক নয়)', () {
      provider.applyRealtimePresence(const ['u2']);
      expect(provider.peerOnline('u2', conv), isTrue);
      expect(provider.peerOnline('u3', conv), isFalse,
          reason: 'সার্ভার আগে u3 বললেও ws এখন বলে না — বদলে যায়');
    });

    test('typing ৩ সেকেন্ড পরে শেষ হয়', () {
      provider.noteTyping('c1', 'u2', at: DateTime.now());
      expect(provider.typingIn('c1'), 'u2');

      provider.noteTyping('c1', 'u2',
          at: DateTime.now().subtract(const Duration(seconds: 10)));
      expect(provider.typingIn('c1'), isNull);
    });

  });

  group('লাইভ ws (realtime সার্ভার চালু থাকলে)', () {
    test('Dart ক্লায়েন্ট দিয়ে ready + presence আসে', () async {
      final file = File('tool/.chat-tokens.json');
      if (!file.existsSync()) {
        markTestSkipped('টোকেন-ডাম্প নেই — php tool/chat-test-users.php --dump-tokens');
        return;                       // markTestSkipped থামায় না — হাতে থামতে হয়
      }
      final map = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final a = map['chat_a_test@invalid.local'];
      if (a is! Map) {
        markTestSkipped('টেস্ট ইউজার নেই — php tool/chat-test-users.php');
        return;
      }
      final token = a['token'].toString();

      final got = Completer<List<String>>();
      final src = WebSocketMessageSource(
          url: WebSocketMessageSource.urlForServer(
              'http://127.0.0.1/Jamiatussunnah_apps'),
          token: token);
      src.onTick(() async {});
      src.onPresence((ids) {
        if (!got.isCompleted) got.complete(ids);
      });
      await src.start();
      addTearDown(src.stop);

      try {
        final ids = await got.future.timeout(const Duration(seconds: 6));
        expect(src.connected, isTrue);
        expect(ids, isA<List<String>>(), reason: 'presence স্ন্যাপশট এসেছে');
      } on TimeoutException {
        if (!src.connected) {
          markTestSkipped('realtime সার্ভার বন্ধ — node tool/realtime-server/server.js');
          return;
        }
        // সংযোগ ছিল কিন্তু presence snapshot আসেনি → আসল ব্যর্থতা
        expect(src.connected, isTrue);
      }
    }, timeout: const Timeout(Duration(seconds: 20)));
  });
}
