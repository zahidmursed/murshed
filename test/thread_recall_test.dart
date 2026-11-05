/// **অ্যাপের থ্রেডে রি-কল সত্যিই লেখা ঢাকে কি না** (টাস্ক #৭৫) — আসল
/// `ChatThreadScreen` পাম্প করে প্রমাণ, কেবল মডেল-গেট নয়।
///
/// কেন এই টেস্ট দরকার: ME8 (লাইভ সার্ভার-গেট) প্রমাণ করে পুলে `deleted=true`
/// আসে, আর `displayKind`-টেস্ট প্রমাণ করে সিদ্ধান্ত-ফাংশনটি ঠিক — কিন্তু
/// স্ক্রিনটি সেই সিদ্ধান্ত **ব্যবহার করে কি না** সেটি ওগুলো ধরে না। এখানে
/// বসানো হয়: একটি স্বাভাবিক বার্তা + একটি ফিরিয়ে নেওয়া বার্তা (একটিতে লেখা,
/// অন্যটিতে ফাইলের নাম) → আশা, স্বাভাবিকটি দেখায়, ঢাকা দুটি দেখায় না,
/// বরং "এই বার্তাটি ফিরিয়ে নেওয়া হয়েছে" ছায়া-লেখা দেখায়।
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/db/chat_dao.dart';
import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/models/chat_models.dart';
import 'package:jamiatussunnah_apps/providers/chat_provider.dart';
import 'package:jamiatussunnah_apps/screens/chat_thread_screen.dart';
import 'package:jamiatussunnah_apps/widgets/recalled_notice.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late ChatDao dao;
  late ChatProvider chat;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('recall_thread_');
    await databaseFactory.setDatabasesPath(tmp.path);
    final db = await DatabaseHelper.instance.database;
    await db.delete('chat_messages');
    await db.delete('chat_conversations');
    await db.delete('chat_state');
    dao = ChatDao.instance;

    // readSeq == lastSeq → `openConversation`-এর markRead নেটওয়ার্ক-পথ বন্ধ
    await dao.saveConversations([
      const ChatConversation(id: 'c1', kind: 'group', title: 'গ্রুপ',
          lastSeq: 3, readSeq: 3),
    ]);
    await dao.saveMessages([
      const ChatMessage(clientId: 'k1', convId: 'c1', serverSeq: 1,
          authorId: 'u-a', body: 'স্বাভাবিক লেখা'),
      const ChatMessage(clientId: 'k2', convId: 'c1', serverSeq: 2,
          authorId: 'u-a', body: 'গোপন লেখা', deleted: true),
      const ChatMessage(clientId: 'k3', convId: 'c1', serverSeq: 3, authorId: 'u-a',
          kind: 'attachment', body: '', deleted: true,
          attachment: ChatAttachment(name: 'রোটার.pdf', kind: 'document',
              state: 'ready')),
    ]);

    SharedPreferences.setMockInitialValues({'server_url': 'http://127.0.0.1/x'});
    final prefs = await SharedPreferences.getInstance();
    chat = ChatProvider(prefs: prefs)..setMeIdForTest('u-a');
  });

  tearDown(() async {
    await DatabaseHelper.instance.close();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  testWidgets('রি-কল করা লেখা ও ফাইলের নাম বাবলে থাকে না — ছায়া-লেখা বসে',
      (tester) async {
    // `ChatThreadScreen` বার্তা লোড করে DAO থেকে (sqflite FFI = আসল I/O),
    // আর `testWidgets`-এর বডি fake-async জোনে চলে — সেখানে real I/O
    // এগোয় না। তাই পাম্প + অপেক্ষা **`runAsync`-এর ভেতরে** (Flutter-এর
    // ডকুমেন্টেড প্যাটার্ন), না-হলে তালিকা চিরকাল খালি দেখাত (মাপা)।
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

    expect(find.text('স্বাভাবিক লেখা'), findsOneWidget);
    expect(find.text('গোপন লেখা'), findsNothing);
    expect(find.text('রোটার.pdf'), findsNothing);
    expect(find.text(RecalledNotice.text), findsNWidgets(2));
    expect(find.byIcon(Icons.block), findsNWidgets(2));
  });
}
