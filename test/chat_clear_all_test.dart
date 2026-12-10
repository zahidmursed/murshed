/// #৯৯ — «সব চ্যাট ক্লিয়ার»-এর দুই মোড।
///
/// ফিল্ড: «চ্যাটে পুরাতন ইউজার + কল হিস্টোরি ক্লিয়ার হয় না»। চ্যাটের অংশে
/// দুটি আচরণ এখানে মাপা হয়:
///  * শুধু বার্তা ক্লিয়ার → কথোপকথন তালিকায় থাকে (আগের নীতি)
///  * «কথোপকথনও সরান» → ১-to-১ তালিকা থেকেও যায়, গ্রুপ অক্ষত (শুধু বার্তা মুছে)
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/db/chat_dao.dart';
import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/models/chat_models.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/providers/chat_provider.dart';
import 'package:jamiatussunnah_apps/services/chat_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'group_fakes.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory tmp;
  late SharedPreferences prefs;
  late ChatProvider chat;
  late FakeApi api;

  ChatMessage msg(String cid, String conv) => ChatMessage(
        clientId: cid,
        convId: conv,
        serverSeq: 1,
        authorId: 'u1',
        body: 'পুরোনো বার্তা',
        createdAt: '2026-11-16T10:00:00.000',
      );

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('chat_clear_all_');
    await databaseFactory.setDatabasesPath(tmp.path);
    final db = await DatabaseHelper.instance.database;
    await db.delete('chat_messages');
    await db.delete('chat_conversations');
    await db.delete('chat_state');

    SharedPreferences.setMockInitialValues({
      'sync.serverUrl': 'http://127.0.0.1/Jamiatussunnah_apps',
      'sync.token': 'tok',
      'sync.email': 'a@b.c',
    });
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('sync.token'), 'tok', reason: 'টেস্ট-প্রিফ সেটআপ');
    expect(SyncSettings.load(prefs).isLoggedIn, isTrue, reason: 'সেশন');
    api = FakeApi();
    chat = ChatProvider(
      prefs: prefs,
      serviceFactory: () => ChatService(
        settings: SyncSettings.load(prefs),
        api: api,
      ),
    );

    await ChatDao.instance.saveConversations(const [
      ChatConversation(id: 'direct1', title: 'পুরোনো সহকর্মী'),
      ChatConversation(id: 'group1', kind: 'group', title: 'গ্রুপ'),
    ]);
    await ChatDao.instance.saveMessages([
      msg('d1', 'direct1'),
      msg('g1', 'group1'),
    ]);
    await chat.ensureLoaded(startPolling: false);
    expect(chat.conversations.length, 2, reason: 'সেটআপ তালিকা');
  });

  tearDown(() async {
    await DatabaseHelper.instance.close();
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  test('ডিফল্ট: শুধু বার্তা ক্লিয়ার — কথোপকথন তালিকায় থাকে', () async {
    final n = await chat.clearAllChats();
    expect(n, 2);

    expect(chat.conversations.map((c) => c.id).toSet(), {'direct1', 'group1'});
    expect(await ChatDao.instance.loadMessages('direct1'), isEmpty);
    expect(await ChatDao.instance.loadMessages('group1'), isEmpty);
    expect(api.to('conversation_clear.php').length, 2);
    expect(api.to('conversation_delete.php'), isEmpty);
  });

  test('removeConversations: ১-to-১ তালিকা থেকে যায়, গ্রুপ অক্ষত (#৯৯)',
      () async {
    expect(await chat.clearAllChats(removeConversations: true), 2);

    expect(chat.conversations.map((c) => c.id).toList(), ['group1'],
        reason: 'পুরোনো ১-to-১ সদস্য আর তালিকায় নয়');
    expect(await ChatDao.instance.loadMessages('direct1'), isEmpty);
    expect(await ChatDao.instance.loadMessages('group1'), isEmpty,
        reason: 'গ্রুপের ইতিহাসও ক্লিয়ার হয়');

    expect(
        api
            .to('conversation_delete.php')
            .map((p) => p['conversation_id'])
            .toList(),
        ['direct1']);
    expect(
        api
            .to('conversation_clear.php')
            .map((p) => p['conversation_id'])
            .toList(),
        ['group1']);
  });
}
