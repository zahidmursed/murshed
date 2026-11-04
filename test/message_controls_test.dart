/// **বার্তা-কন্ট্রোল (ধাপ ৩)** — লোকাল-স্তরের আচরণ, যা সার্ভার-গেট (ME1–ME14)
/// ছুঁতে পারে না: পুল-আপডেটে "লুকানো" চিহ্ন টিকে থাকে কি না, সংশোধন বসে কি না,
/// কিউ-বাতিল শুধু পাঠানো-হয়নি সারিই সরায় কি না।
///
/// কেন এটি আলাদা দরকার: সার্ভার রি-কল/সংশোধন **সফট** (লেজিক্যাল), আর
/// "শুধু এই ফোনে লুকানো" পুরোপুরি ডিভাইস-স্তর। `saveMessages`-এর
/// `INSERT OR REPLACE` সেই চিহ্ন মুছে দিলে ব্যবহারকারীর লুকানো বার্তা পরের
/// সিঙ্কেই ফিরে আসত — এটিই এই টেস্টের মূল দাবি (মেমোরিতে-আসা বাগ-জাতীয় ফাঁদ)।
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/db/chat_dao.dart';
import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/models/chat_models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory tmp;
  late ChatDao dao;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('msg_controls_');
    await databaseFactory.setDatabasesPath(tmp.path);
    final db = await DatabaseHelper.instance.database;
    await db.delete('chat_messages');
    await db.delete('chat_conversations');
    await db.delete('chat_state');
    dao = ChatDao.instance;
  });

  tearDown(() async {
    await DatabaseHelper.instance.close();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  ChatMessage msg(String cid, int seq, String body,
          {bool pending = false, bool deleted = false, bool edited = false}) =>
      ChatMessage(
        clientId: cid,
        convId: 'c1',
        serverSeq: seq,
        authorId: 'u1',
        authorName: 'আমি',
        kind: 'text',
        body: body,
        createdAt: '2026-11-04 11:00:00',
        pending: pending,
        deleted: deleted,
        edited: edited,
      );

  test('v25: edited ও hidden_at কলাম তাজা DB-তেই আছে (মেটা = schemaVersion)',
      () async {
    final db = await DatabaseHelper.instance.database;
    final cols = await db.rawQuery('PRAGMA table_info(chat_messages)');
    final names = {for (final c in cols) '${c['name']}'};
    expect(names.contains('edited'), isTrue);
    expect(names.contains('hidden_at'), isTrue);
    final meta = await db.rawQuery(
        "SELECT value FROM app_meta WHERE key = 'last_version_seen'");
    expect(meta.first['value'], '${DatabaseHelper.schemaVersion}');
  });

  test('সংশোধন: লোকাল সারিতে নতুন লেখা + edited বসে', () async {
    await dao.saveMessages([msg('a', 1, 'আগের লেখা')]);
    await dao.applyEdit('c1', 1, 'পরের লেখা');
    final list = await dao.loadMessages('c1');
    expect(list.single.body, 'পরের লেখা');
    expect(list.single.edited, isTrue);
  });

  test('লুকানো বার্তা থ্রেড ও সার্চে থাকে না, সার্ভার-পুলেও ফিরে আসে না',
      () async {
    await dao.saveMessages([msg('a', 1, 'আগে'), msg('b', 2, 'লুকানো হবে')]);
    await dao.hideLocally('c1', 2);
    expect((await dao.loadMessages('c1')).map((m) => m.clientId), ['a']);
    expect((await dao.searchMessages('লুকানো')).map((m) => m.clientId), isEmpty);

    // ওপাশ আবার একই seq পাঠালে (সার্ভারে তো আছে) চিহ্ন **টিকে থাকে** — এটিই
    // বাগ-জাতীয় ফাঁদ যা আগে হলে লুকানো বার্তা প্রতি সিঙ্কে ফিরে আসত।
    await dao.saveMessages([msg('b', 2, 'লুকানো হবে')]);
    expect((await dao.loadMessages('c1')).map((m) => m.clientId), ['a']);
  });

  test('রি-কল (deleted) পুলে বসে, সার্চে থাকে না, থ্রেডে ছায়ায় থাকে', () async {
    await dao.saveMessages([msg('a', 1, 'লাইভ'), msg('b', 2, 'মোছা হবে')]);
    await dao.saveMessages([msg('b', 2, 'মোছা হবে', deleted: true)]);
    final rows = await dao.loadMessages('c1');
    expect(rows.firstWhere((m) => m.clientId == 'b').deleted, isTrue);
    expect((await dao.searchMessages('মোছা')).map((m) => m.clientId), isEmpty);
  });

  test('কিউ-বাতিল শুধু pending সারি সরায়, পাঠানো বার্তা অক্ষত রাখে', () async {
    await dao.saveMessages([
      msg('q1', 0, 'এখনো যায়নি', pending: true),
      msg('s1', 5, 'চলে গেছে'),
    ]);
    expect(await dao.discardQueued('q1'), 1);
    // পাঠানো-হওয়া সারিতে প্রয়োগ হয় না (দুইবার চাপলেও নিরাপদ)
    expect(await dao.discardQueued('s1'), 0);
    expect((await dao.loadMessages('c1')).map((m) => m.clientId), ['s1']);
  });

  test('জানালা দুটি সার্ভারের সঙ্গে মেলে (UI-তেও একই মান)', () {
    expect(ChatMessage.editWindowSeconds, 300);
    expect(ChatMessage.recallWindowSeconds, 120);
  });
}
