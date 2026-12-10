/// **#৯৮ — চ্যাট-হেডার থেকে সরাসরি ভিডিও কল।**
///
/// আগে ভিডিও-কলের একমাত্র পথ ছিল অডিও-কল স্ক্রিনের ক্যামেরা-আইকন, আর কল
/// শুরু হওয়ামাত্র সেটি লুকিয়ে যেত — ব্যবহারকারী ভিডিও কল খুঁজেই পেতেন না।
/// এখানে মাপা হয়: ১-to-১ থ্রেডে অডিও+ভিডিও দুটো বাটনই আছে, আর গ্রুপ থ্রেডে
/// ভিডিও বাটন নেই (গ্রুপ-কল নিজের বাটনে)।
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

  const direct = ChatConversation(
    id: 'd1',
    kind: 'direct',
    title: 'নবিব',
    peers: [
      ChatPeer(id: 'u-a', name: 'আমি', isMe: true),
      ChatPeer(id: 'u-b', name: 'নবিব'),
    ],
    online: ['u-b'],
  );

  const group = ChatConversation(id: 'g1', kind: 'group', title: 'গ্রুপ');

  late Directory tmp;
  late ChatProvider chat;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('video_entry_');
    await databaseFactory.setDatabasesPath(tmp.path);
    final db = await DatabaseHelper.instance.database;
    await db.delete('chat_messages');
    await db.delete('chat_conversations');
    await db.delete('chat_state');
    await ChatDao.instance.saveConversations([direct, group]);
    SharedPreferences.setMockInitialValues(
        {'server_url': 'http://127.0.0.1/x'});
    final prefs = await SharedPreferences.getInstance();
    chat = ChatProvider(prefs: prefs)..setMeIdForTest('u-a');
  });

  tearDown(() async {
    await DatabaseHelper.instance.close();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<void> pumpThread(WidgetTester tester, ChatConversation conv) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(
        ChangeNotifierProvider<ChatProvider>.value(
          value: chat,
          child: MaterialApp(home: ChatThreadScreen(conversation: conv)),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await tester.pump();
    });
  }

  testWidgets('১-to-১ থ্রেডে অডিও ও ভিডিও — দুটো বাটনই হাতের কাছে', (tester) async {
    await pumpThread(tester, direct);

    expect(find.byIcon(Icons.call), findsOneWidget);
    expect(find.byIcon(Icons.videocam_outlined), findsOneWidget);
    expect(find.byTooltip('ভিডিও কল'), findsOneWidget);
    expect(find.byTooltip('অডিও কল'), findsOneWidget);
  });

  testWidgets('গ্রুপ থ্রেডে আলাদা ভিডিও বাটন নেই (গ্রুপ-কল বাটনই যথেষ্ট)',
      (tester) async {
    await pumpThread(tester, group);

    expect(find.byIcon(Icons.groups), findsOneWidget);
    expect(find.byIcon(Icons.videocam_outlined), findsNothing);
  });
}
