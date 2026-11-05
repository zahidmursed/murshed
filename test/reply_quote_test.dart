/// **#৭২ — উত্তরের উদ্ধৃতি-রিডারিং** (অ্যাপের থ্রেড-বাবলে উদ্ধৃত লেখা)।
///
/// আগে `reply_to_seq` সার্ভারে যেত/থাকত এবং কম্পোজারে চিপ দেখাত, কিন্তু
/// গন্তব্যের বাবলে কী-সঙ্গে যুক্ত তা কিছুই দেখাত না — রিপ্লাই-থ্রেড পড়া
/// কঠিন হতো। এখানে দুই স্তরে মাপা: বিশুদ্ধ ফাংশন (`replyPreviewOf`) এবং
/// আসল `ChatThreadScreen`-এ বাবলের ভেতরে উদ্ধৃতি-লাইন বসে কি না।
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/db/chat_dao.dart';
import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/models/chat_models.dart';
import 'package:jamiatussunnah_apps/providers/chat_provider.dart';
import 'package:jamiatussunnah_apps/screens/chat_thread_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ChatMessage msg({
    String clientId = 'k',
    int seq = 1,
    String author = 'নবিব',
    String body = 'মূল লেখা',
    bool deleted = false,
    String kind = 'text',
  }) =>
      ChatMessage(
          clientId: clientId,
          convId: 'c1',
          serverSeq: seq,
          authorId: 'u-b',
          authorName: author,
          kind: kind,
          body: body,
          deleted: deleted);

  group('replyPreviewOf — উদ্ধৃতির লেখা (বিশুদ্ধ)', () {
    test('স্বাভাবিক বার্তায় নাম + লেখা', () {
      expect(replyPreviewOf(msg(), 1), 'উত্তর: নবিব — মূল লেখা');
    });

    test('দীর্ঘ লেখা ৮০ অক্ষরে ছেঁটে সংক্ষেপ হয়', () {
      final long = 'ক' * 200;
      final out = replyPreviewOf(msg(body: long), 1);
      expect(out.length, lessThan(120));
      expect(out.endsWith('…'), isTrue);
    });

    test('ফিরিয়ে নেওয়া বার্তার লেখা উদ্ধৃতিতেও যায় না (#৭৫-এর নীতি)', () {
      final out = replyPreviewOf(msg(body: 'গোপন লেখা', deleted: true), 2);
      expect(out, 'উত্তর: ফিরিয়ে নেওয়া বার্তা');
      expect(out.contains('গোপন'), isFalse);
    });

    test('ফাইল-বার্তায় নাম দেখায়', () {
      final out = replyPreviewOf(
          msg(kind: 'attachment', body: '')
              .copyWith(attachment: const ChatAttachment(
                  name: 'সিলেবাস.pdf', kind: 'document', state: 'ready')),
          3);
      expect(out, 'উত্তর: নবিব — 📎 সিলেবাস.pdf');
    });

    test('উদ্ধৃত বার্তা লোড-না-থাকলে seq-সহ স্পষ্ট fallback (অনুমান নয়)', () {
      expect(replyPreviewOf(null, 99),
          'উত্তর: বার্তা #99 (এই ফোনে খোঁজা যায়নি)');
    });
  });

  group('থ্রেড-স্ক্রিন: বাবলের ভেতরে উদ্ধৃতি-লাইন', () {
    late Directory tmp;
    late ChatDao dao;
    late ChatProvider chat;

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('reply_thread_');
      await databaseFactory.setDatabasesPath(tmp.path);
      final db = await DatabaseHelper.instance.database;
      await db.delete('chat_messages');
      await db.delete('chat_conversations');
      await db.delete('chat_state');
      dao = ChatDao.instance;
      await dao.saveConversations([
        const ChatConversation(id: 'c1', kind: 'group', title: 'গ্রুপ',
            lastSeq: 4, readSeq: 4),
      ]);
      await dao.saveMessages([
        msg(clientId: 'r1', seq: 1),
        msg(clientId: 'r2', seq: 2, body: 'গোপন লেখা', deleted: true),
        const ChatMessage(clientId: 'r3', convId: 'c1', serverSeq: 3,
            authorId: 'u-a', authorName: 'আমি', body: 'উত্তরের লেখা',
            replyTo: 1),
        const ChatMessage(clientId: 'r4', convId: 'c1', serverSeq: 4,
            authorId: 'u-a', authorName: 'আমি', body: 'আরেক উত্তর',
            replyTo: 9),
      ]);
      SharedPreferences.setMockInitialValues({'server_url': 'http://127.0.0.1/x'});
      final prefs = await SharedPreferences.getInstance();
      chat = ChatProvider(prefs: prefs)..setMeIdForTest('u-a');
    });

    tearDown(() async {
      await DatabaseHelper.instance.close();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    testWidgets('replyTo থাকলে উদ্ধৃতি-লাইন বসে; নেই এমন seq-তে fallback',
        (tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          ChangeNotifierProvider<ChatProvider>.value(
            value: chat,
            child: const MaterialApp(
              home: ChatThreadScreen(
                conversation:
                    ChatConversation(id: 'c1', kind: 'group', title: 'গ্রুপ'),
              ),
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 150));
        await tester.pump();
      });

      // উদ্ধৃত বার্তাটি নিজের বাবলে আলাদা, উদ্ধৃতি-লাইনে সংযুক্ত রূপে
      expect(find.text('মূল লেখা'), findsOneWidget);
      expect(find.text('উত্তর: নবিব — মূল লেখা'), findsOneWidget);
      expect(find.text('আরেক উত্তর'), findsOneWidget);
      expect(find.text('উত্তর: বার্তা #9 (এই ফোনে খোঁজা যায়নি)'), findsOneWidget);
      expect(find.textContaining('উত্তর:'), findsNWidgets(2));
    });
  });
}
