/// **চ্যাট স্টোর (P১)** — লোকাল কিউ, ডিডুপ, কার্সর ও "পড়া" অবস্থার আচরণ।
///
/// এখানেই চ্যাটের ঝুঁকির তিনটি জায়গা:
///  ১) অফলাইন কিউ **FIFO** ক্রমে ফ্লাশ হয় (না হলে সার্ভার-ক্রম উল্টে যায়)
///  ২) রিট্রাইতে একই `client_msg_id` **দুইবার লেখা হয় না**
///  ৩) `read_seq` কখনো **পেছোয় না** (আউট-অফ-অর্ডার কল)
///
/// টেবিল-তৈরির মাইগ্রেশন (v21 → v22) `upgrade_photo_safety_test.dart` ইতিমধ্যে
/// ঢেকে দেয়: সেটি v20 ইনস্টল বানিয়ে বর্তমান সংস্করণ পর্যন্ত টেবিল করে, তাই
/// `_createChatTables`-ও সেই চেইনে চলে — সেস্টে "ডেটা মুছে যায় নি" টেস্টই প্রমাণ।
library;

import 'dart:io';

import 'package:jamiatussunnah_apps/db/chat_dao.dart';
import 'package:jamiatussunnah_apps/db/database_helper.dart';
import 'package:jamiatussunnah_apps/models/chat_models.dart';
import 'package:jamiatussunnah_apps/models/sync_models.dart';
import 'package:jamiatussunnah_apps/services/chat_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'group_fakes.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('chat_dao_');
    await databaseFactory.setDatabasesPath(tmp.path);
    // নতুন ফোনের মতো খালি DB — সার্ভিস/স্ক্রিন এটিই ব্যবহার করে
    final db = await DatabaseHelper.instance.database;
    await db.delete('chat_messages');
    await db.delete('chat_conversations');
    await db.delete('chat_state');
  });

  tearDown(() async {
    await DatabaseHelper.instance.close();
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  ChatMessage msg(String clientId, String conv, int seq, {String body = 'hi'}) =>
      ChatMessage(
          clientId: clientId,
          convId: conv,
          serverSeq: seq,
          authorId: 'u1',
          body: body,
          createdAt: '2026-11-02T10:00:00.000');

  group('কিউ ও ডিডুপ', () {
    test('pending কিউ FIFO — পুরনো আগে', () async {
      for (final c in ['a', 'b', 'c']) {
        await ChatDao.instance.insertOutgoing(ChatMessage(
          clientId: 'cid-$c',
          convId: 'conv1',
          serverSeq: 0,
          authorId: 'u1',
          body: c,
          createdAt: '2026-11-02T10:0$c:00.000',
          pending: true,
        ));
      }
      final queue = await ChatDao.instance.pendingQueue();
      expect(queue.map((m) => m.body).toList(), ['a', 'b', 'c']);
    });

    test('markSent কিউ-সারিকেই আপডেট করে — নতুন ডুপ সারি হয় না', () async {
      final draft = await ChatDao.instance
          .insertOutgoing(msg('cid-x', 'conv1', 0, body: 'একবার'))
          .then((_) => ChatDao.instance.pendingQueue());
      expect(draft.length, 1);

      await ChatDao.instance.markSent('cid-x', 42, '2026-11-02T10:09:00.000');

      final db = await DatabaseHelper.instance.database;
      final rows = await db
          .rawQuery('SELECT * FROM chat_messages WHERE client_msg_id = ?', ['cid-x']);
      expect(rows.length, 1, reason: 'রিট্রাইতে দুই সারি হলে সার্ভার-ডুপ লুকিয়ে যায়');
      expect(rows.single['server_seq'], 42);
      expect(rows.single['pending'], 0);
      expect(await ChatDao.instance.pendingQueue(), isEmpty);
    });

    test('ব্যর্থ বার্তা কিউ-এ থাকে, কারণসহ', () async {
      await ChatDao.instance.insertOutgoing(msg('cid-f', 'conv1', 0));
      await ChatDao.instance.markFailed('cid-f', 'সার্ভার সাড়া দিচ্ছে না');
      final q = await ChatDao.instance.pendingQueue();
      expect(q.single.clientId, 'cid-f');
      expect(q.single.sendError, contains('সার্ভার'));
    });

    test('INSERT OR REPLACE — একই client_msg_id দুবার লেখা ডুপ করে না', () async {
      await ChatDao.instance.saveMessages([msg('cid-d', 'conv1', 7, body: 'প্রথম')]);
      await ChatDao.instance.saveMessages([msg('cid-d', 'conv1', 7, body: 'সংশোধিত')]);
      final db = await DatabaseHelper.instance.database;
      final rows =
          await db.rawQuery('SELECT * FROM chat_messages WHERE client_msg_id = ?', ['cid-d']);
      expect(rows.length, 1);
      expect(rows.single['body'], 'সংশোধিত');
    });
  });

  group('ক্রম, কার্সর ও পড়া অবস্থান', () {
    test('loadMessages — সার্ভার-seq ক্রমে, লোকাল (seq 0) সবার শেষে', () async {
      await ChatDao.instance.saveMessages([
        msg('m3', 'conv1', 3),
        msg('m1', 'conv1', 1),
        msg('m2', 'conv1', 2),
      ]);
      await ChatDao.instance.insertOutgoing(msg('mlocal', 'conv1', 0));
      final list = await ChatDao.instance.loadMessages('conv1');
      expect(list.map((m) => m.clientId).toList(), ['m1', 'm2', 'm3', 'mlocal']);
    });

    test('কার্সর কখনো পেছোয় না (শুধু বড় মান বসে)', () async {
      await ChatDao.instance.setCursor(50);
      await ChatDao.instance.setCursor(41); // পুরনো/আউট-অফ-অর্ডার রেসপন্স
      expect(await ChatDao.instance.cursor(), 50);
      await ChatDao.instance.setCursor(61);
      expect(await ChatDao.instance.cursor(), 61);
      await ChatDao.instance.setCursor(0); // সেভ না
      expect(await ChatDao.instance.cursor(), 61);
    });

    test('id-কার্সর (#৮০) আলাদা সারিতে সংরক্ষিত ও শুধু এগোয়', () async {
      // দুই কার্সর যেন একে অপরকে খায় না (ছোট-seq কথোপকথন বাদ পড়ার বাগের মূল)
      await ChatDao.instance.setCursor(76);
      expect(await ChatDao.instance.cursorId(), 0);
      await ChatDao.instance.setCursorId(1178);
      await ChatDao.instance.setCursorId(1100); // পুরোনো রেসপন্স
      expect(await ChatDao.instance.cursorId(), 1178);
      await ChatDao.instance.setCursorId(1181);
      expect(await ChatDao.instance.cursorId(), 1181);
      expect(await ChatDao.instance.cursor(), 76); // seq-কার্সর অক্ষত
      await ChatDao.instance.setCursorId(0); // সেভ না
      expect(await ChatDao.instance.cursorId(), 1181);
    });

    test('read_seq আগায়, পেছোয় না; unread শূন্য হয়', () async {
      await ChatDao.instance.saveConversations([
        const ChatConversation(
            id: 'conv1', title: 'টেস্ট', lastSeq: 10, readSeq: 4, unread: 6),
      ]);
      await ChatDao.instance.saveRead('conv1', 8);
      var c = (await ChatDao.instance.loadConversations()).single;
      expect(c.readSeq, 8);
      expect(c.unread, 0);

      await ChatDao.instance.saveRead('conv1', 3); // পেছানোর চেষ্টা
      c = (await ChatDao.instance.loadConversations()).single;
      expect(c.readSeq, 8, reason: 'আউট-অফ-অর্ডার কলে পড়া অবস্থান কমবে না');
    });

    test('clearAll শুধু চ্যাট মোছে — ছাত্র/ছবি অক্ষুণ্ণ', () async {
      final db = await DatabaseHelper.instance.database;
      await db.rawInsert(
          "INSERT OR REPLACE INTO students (dakhila, stu_name) VALUES ('D1','নাম')");
      await ChatDao.instance.insertOutgoing(msg('cid-k', 'conv1', 0));
      await ChatDao.instance.clearAll();
      expect(await ChatDao.instance.pendingQueue(), isEmpty);
      final rows =
          await db.rawQuery('SELECT COUNT(*) AS c FROM students');
      expect(rows.single['c'], 1,
          reason: 'আপডেট-সেফটি চুক্তি: ছাত্র-ডেটা চ্যাট-মোছায় নড়ে না');
    });
  });

  group('মডেল ও সার্ভার-চুক্তি', () {
    test('client_msg_id সবসময় সার্ভারের UUID-রেজেক্স মানে', () {
      final ids = {for (var i = 0; i < 200; i++) ChatService.newUuidForTest()};
      expect(ids.length, 200, reason: 'UUID ধাক্কা = বার্তা dedupe হয়ে হারানো');
      final re = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-'
          r'[0-9a-f]{4}-[0-9a-f]{12}$');
      for (final id in ids) {
        expect(re.hasMatch(id), isTrue, reason: 'সার্ভার 400 ARGS দিত: $id');
      }
    });

    test('peer-seq compare — লোকাল বার্তা সর্বদা শেষে', () {
      final a = msg('a', 'c', 5);
      final b = msg('b', 'c', 0);
      expect(ChatMessage.compare(a, b), lessThan(0));
      expect(ChatMessage.compare(b, a), greaterThan(0));
    });

    test('ChatPeer.round-trip (members-এর m_role সহ)', () {
      const p = ChatPeer(
          id: 'u1', name: 'নাম', role: 'admin', memberRole: 'owner', isMe: true);
      final back = ChatPeer.fromMap(p.toMap());
      expect(back.memberRole, 'owner');
      expect(back.isMe, isTrue);
    });
  });

  group('ব্যাকঅফসহ রিট্রাই (ধাপ ৩)', () {
    Future<void> queueOne(String cid) =>
        ChatDao.instance.insertOutgoing(ChatMessage(
          clientId: cid,
          convId: 'conv1',
          serverSeq: 0,
          authorId: 'u1',
          body: 'ধীর নেটওয়ার্কে আটকানো বার্তা',
          createdAt: '2026-11-02T10:00:00.000',
          pending: true,
        ));

    test('v23 কলাম দুটো তাজা DB-তেই আছে (মেটা = বর্তমান সংস্করণ)', () async {
      final db = await DatabaseHelper.instance.database;
      final cols = await db.rawQuery('PRAGMA table_info(chat_messages)');
      final names = {for (final c in cols) '${c['name']}'};
      expect(names.contains('attempts'), isTrue);
      expect(names.contains('next_retry_at'), isTrue);
      // সংস্করণ-ছাপ থাকে `app_meta`-তে (`chat_state` চ্যাট-কার্সরের টেবিল)
      final meta = await db.query('app_meta', columns: ['value'],
          where: 'key = ?', whereArgs: ['last_version_seen']);
      expect(meta, isNotEmpty);
      expect(meta.first['value'], '${DatabaseHelper.schemaVersion}');
    });

    test('ব্যাকঅফে থাকা বার্তা কিউ ফেরায় না, সময় হলে ফেরায়', () async {
      await queueOne('bo-1');
      final q0 = await ChatDao.instance.pendingQueue();
      expect(q0.map((m) => m.clientId), contains('bo-1'));

      await ChatDao.instance.markFailed('bo-1', 'নেটওয়ার্ক নেই',
          attempts: 1, nextRetryAt: DateTime.now().add(const Duration(seconds: 60)));
      final q1 = await ChatDao.instance.pendingQueue();
      expect(q1.map((m) => m.clientId), isNot(contains('bo-1')),
          reason: 'পরের চেষ্টার সময় আসেনি — কিউ এটি ছেড়ে দেয়');

      await ChatDao.instance.markFailed('bo-1', 'নেটওয়ার্ক নেই',
          attempts: 2, nextRetryAt: DateTime.now().subtract(const Duration(seconds: 1)));
      final q2 = await ChatDao.instance.pendingQueue();
      expect(q2.map((m) => m.clientId), contains('bo-1'));
      expect(q2.firstWhere((m) => m.clientId == 'bo-1').attempts, 2);
    });

    test('maxAttempts ছাড়ালে স্বয়ংক্রিয় চেষ্টা থামে; retryNow আবার চালু করে',
        () async {
      await queueOne('bo-2');
      await ChatDao.instance.markFailed('bo-2', 'নেটওয়ার্ক নেই',
          attempts: ChatDao.maxAttempts,
          nextRetryAt: DateTime.now().add(const Duration(seconds: 1)));
      expect((await ChatDao.instance.pendingQueue()).map((m) => m.clientId),
          isNot(contains('bo-2')), reason: 'সীমা ছাড়ানো বার্তা কিউতে থাকে না');
      // বার্তা কিউতেই আছে (মোছা হয় না) — শুধু স্বয়ংক্রিয় চেষ্টা থেমেছে
      expect(await ChatDao.instance.pendingCount(), greaterThan(0));

      await ChatDao.instance.retryNow('bo-2');
      final after = await ChatDao.instance.pendingQueue();
      expect(after.map((m) => m.clientId), contains('bo-2'));
      expect(after.firstWhere((m) => m.clientId == 'bo-2').attempts, 0);
    });

    test('মার্কসেন্ট চেষ্টার হিসাব মুছে দেয় (পরবর্তী বার্তা পরিষ্কার স্টেটে)',
        () async {
      await queueOne('bo-3');
      await ChatDao.instance.markFailed('bo-3', 'নেটওয়ার্ক নেই',
          attempts: 4, nextRetryAt: DateTime.now().add(const Duration(minutes: 5)));
      await ChatDao.instance.markSent('bo-3', 17, '2026-11-02T10:05:00.000');
      final rows = await ChatDao.instance.loadMessages('conv1');
      final m = rows.firstWhere((x) => x.clientId == 'bo-3');
      expect(m.serverSeq, 17);
      expect(m.attempts, 0);
      expect(m.nextRetryAt, isNull);
      expect(m.pending, isFalse);
    });

    test('backoffFor ক্রমবর্ধমান ও ৩০০ সেকেন্ডে ক্যাপ', () {
      final steps = [for (int a = 1; a <= 8; a++) ChatService.backoffFor(a)];
      expect(steps.first, const Duration(seconds: 1));
      for (int i = 1; i < steps.length; i++) {
        expect(steps[i] >= steps[i - 1], isTrue, reason: '$i তম ধাপ ছোট হলো');
      }
      expect(steps.last, const Duration(seconds: 300));
      expect(ChatService.backoffFor(0), const Duration(seconds: 1));
    });
  });


  group('রিড-রসিদ (✓✓) সংরক্ষণ', () {
    test('peer_read লোকাল টেবিলে থাকে — অফলাইনেও ✓✓ দেখানো যায়', () async {
      await ChatDao.instance.saveConversations([
        const ChatConversation(
          id: 'conv-r',
          kind: 'direct',
          title: 'মুশফিক',
          lastSeq: 9,
          readSeq: 9,
          peerReadSeq: 7,
        ),
      ]);
      final back = await ChatDao.instance.loadConversations();
      final c = back.firstWhere((x) => x.id == 'conv-r');
      expect(c.peerReadSeq, 7, reason: 'সার্ভার-রো না-থাকলেও রসিদ লোকাল থেকেই আসবে');
      expect(c.lastSeq, 9);

      // সার্ভার থেকে নতুন রসিদ এলে প্রতিস্থাপন হয় (ReadSeq কমলে বাড়েনি)
      await ChatDao.instance.saveConversations([
        const ChatConversation(
            id: 'conv-r', kind: 'direct', title: 'মুশফিক', lastSeq: 9, readSeq: 9, peerReadSeq: 9),
      ]);
      final again = (await ChatDao.instance.loadConversations())
          .firstWhere((x) => x.id == 'conv-r');
      expect(again.peerReadSeq, 9);
    });

    test('fromServer peer_read পড়ে (কনভারসেশন-লিস্টের নতুন ফিল্ড)', () {
      final c = ChatConversation.fromServer({
        'id': 'x1',
        'kind': 'direct',
        'title': 'ব',
        'last_seq': 4,
        'read_seq': 2,
        'visible': 0,
        'unread': 2,
        'peer_read': 3,
        'peers': [],
        'online': [],
      });
      expect(c.peerReadSeq, 3);
      expect(c.toRow()['peer_read'], 3, reason: 'DAO যে কলাম লেখে সেই নামই');
    });
  });


  group('লোকাল সার্চ (ধাপ ৩c)', () {
    Future<void> put(String cid, String conv, int seq, String body,
        {bool deleted = false}) => ChatDao.instance.saveMessages([
          ChatMessage(
            clientId: cid,
            convId: conv,
            serverSeq: seq,
            authorId: 'u1',
            body: body,
            createdAt: '2026-11-02T10:0$seq:00.000',
            deleted: deleted,
          ),
        ]);

    test('আংশিক শব্দ মিলে, মোছা বার্তা বাদ', () async {
      await put('s1', 'convA', 1, 'হিফয পরীক্ষার তারিখ ২০ নভেম্বর');
      await put('s2', 'convB', 2, 'ফরম ফিলাপ জমা দিয়েছেন');
      await put('s3', 'convA', 3, 'মোছা হয়েছে এমন লেখা', deleted: true);
      final hit = await ChatDao.instance.searchMessages('হিফয');
      expect(hit.map((m) => m.clientId), ['s1']);
      expect((await ChatDao.instance.searchMessages('নভেম্বর')).length, 1);
      expect((await ChatDao.instance.searchMessages('মোছা')).isEmpty, isTrue,
          reason: 'deleted=0 ফিল্টার — সার্চে মোছা বার্তা দেখানো হয় না');
    });

    test('খালি/সাদা কোয়েরি কিছু ফেরায় না (পুরো টেবিল স্ক্যান হয় না)', () async {
      await put('s4', 'convA', 4, 'সাধারণ বার্তা');
      expect((await ChatDao.instance.searchMessages('')).isEmpty, isTrue);
      expect((await ChatDao.instance.searchMessages('   ')).isEmpty, isTrue);
    });

    test('LIKE-wildcard `%` ও `_` লিটারাল হিসেবে মিলে (ESCAPE)', () async {
      await put('s5', 'convC', 5, 'ছাড়পত্র ৫০% কমে গেছে');
      await put('s6', 'convC', 6, 'ছাড়পত্র ৫০X কমে গেছে');
      final hits = await ChatDao.instance.searchMessages('৫০%');
      expect(hits.map((m) => m.clientId), ['s5'],
          reason: '% যদি wildcard হতো s6-ও আসত');
      await put('s7', 'convC', 7, 'forik_no ঠিকানা');
      final underscore = await ChatDao.instance.searchMessages('forik_no');
      expect(underscore.map((m) => m.clientId), ['s7']);
      expect((await ChatDao.instance.searchMessages('forikXno')).isEmpty, isTrue,
          reason: '_ যদি wildcard হতো forikXno মেলত');
    });

    test('সীমা ঠিক থাকে (limit) ও নতুন seq আগে', () async {
      for (int i = 1; i <= 5; i++) {
        await put('lim$i', 'convD', i, 'বার্তার সীমা যাচাই $i');
      }
      final r = await ChatDao.instance.searchMessages('বার্তার সীমা যাচাই', limit: 2);
      expect(r.length, 2);
      expect(r.first.serverSeq, 5, reason: 'নতুন আগে — পুরোনো বার্তা টপে ওঠে না');
    });

    test('ফাইলের নামেও খোঁজে (ক্যাপশন খালি থাকলেও)', () async {
      await ChatDao.instance.insertOutgoing(const ChatMessage(
        clientId: 'nm1', convId: 'convN', serverSeq: 0, authorId: 'me',
        kind: 'attachment', body: '', createdAt: '2026-11-03T09:00:00',
        pending: false,
        attachment: ChatAttachment(id: 'a1', name: 'ফরম-পূরণ.pdf',
            mime: 'application/pdf', kind: 'document', size: 10, state: 'ready'),
      ));
      final hit = await ChatDao.instance.searchMessages('ফরম-পূরণ');
      expect(hit.map((m) => m.clientId), contains('nm1'));
      // MIME/id-তে লেখা নাম-কলামে নেই — তাই 'application' দিয়ে কিছু মিলবে না
      expect((await ChatDao.instance.searchMessages('application')).isEmpty,
          isTrue, reason: 'শুধু বার্তার লেখা ও ফাইলের নামে খোঁজে');
    });
  });

  group('ফাইল-সংযুক্তি (P৭ / v24)', () {
    test('attachment_json কলাম তাজা DB-তে আছে (মেটা = বর্তমান সংস্করণ)', () async {
      final db = await DatabaseHelper.instance.database;
      final cols = await db.rawQuery('PRAGMA table_info(chat_messages)');
      expect(cols.map((c) => c['name']),
          containsAll(['attachment_json', 'attachment_name']));
      final meta = await db.rawQuery(
          "SELECT value FROM app_meta WHERE key = 'last_version_seen'");
      if (meta.isNotEmpty) {
        expect(meta.first['value'], '${DatabaseHelper.schemaVersion}');
      }
    });

    ChatMessage fileMsg(String cid, {String id = '', int uploaded = 0}) =>
        ChatMessage(
          clientId: cid,
          convId: 'convF',
          serverSeq: 0,
          authorId: 'me',
          kind: 'attachment',
          body: 'খাতার ছবি',
          createdAt: DateTime(2026, 11, 3, 10, 0)
              .add(Duration(seconds: uploaded))
              .toIso8601String(),
          pending: true,
          attachment: ChatAttachment(
            id: id, name: 'khata.jpg', mime: 'image/jpeg', kind: 'image',
            size: 2500000, localPath: '/tmp/khata.jpg',
            chunkCount: 3, uploadedChunks: uploaded,
            state: id.isEmpty ? 'uploading' : 'ready',
          ),
        );

    test('insertOutgoing → loadMessages: attachment ফিরে আসে', () async {
      await ChatDao.instance.insertOutgoing(fileMsg('f1'));
      final list = await ChatDao.instance.loadMessages('convF');
      expect(list, hasLength(1));
      final a = list.first.attachment;
      expect(a, isNotNull);
      expect(a!.name, 'khata.jpg');
      expect(a.localPath, '/tmp/khata.jpg');
      expect(a.chunkCount, 3);
      expect(a.id, '');
    });

    test('saveAttachment আপলোদ-অবস্থা বদলায় (resume-এর ভিত্তি)', () async {
      await ChatDao.instance.insertOutgoing(fileMsg('f2'));
      await ChatDao.instance.saveAttachment(
          'f2',
          const ChatAttachment(
              id: 'att-77', name: 'khata.jpg', mime: 'image/jpeg',
              kind: 'image', size: 2500000, localPath: '/tmp/khata.jpg',
              chunkCount: 3, uploadedChunks: 2, state: 'uploading'));
      final m = (await ChatDao.instance.loadMessages('convF'))
          .firstWhere((x) => x.clientId == 'f2');
      expect(m.attachment?.id, 'att-77');
      expect(m.attachment?.uploadedChunks, 2);
      expect(m.attachment?.progress, 2 / 3);
      // লোকাল পথটাও থাকে — নাহলে রিস্টার্টের পর আর আপলোদ করা যায় না
      expect(m.attachment?.localPath, '/tmp/khata.jpg');
    });

    test('ফাইল-বার্তা কিউতে থাকে (অফলাইনে জমে, পরে যাবে)', () async {
      await ChatDao.instance.insertOutgoing(fileMsg('f3'));
      final q = await ChatDao.instance.pendingQueue();
      expect(q.map((m) => m.clientId), contains('f3'));
      expect(q.firstWhere((m) => m.clientId == 'f3').attachment?.localPath,
          '/tmp/khata.jpg');
    });

    test('সার্ভার-পাঠানো বার্তা saveMessages-এও attachment ধরে রাখে', () async {
      final m = ChatMessage.fromServer({
        'seq': 9, 'conv': 'convF', 'author': 'u2', 'client_id': 'f4',
        'kind': 'attachment', 'body': 'pdf', 'created_at': 'x',
        'attachment': {'id': 'att-9', 'kind': 'document', 'name': 'a.pdf',
                       'mime': 'application/pdf', 'size': 1200,
                       'sha256': 'aa', 'state': 'ready'},
      });
      await ChatDao.instance.saveMessages([m]);
      final back = (await ChatDao.instance.loadMessages('convF'))
          .firstWhere((x) => x.clientId == 'f4');
      expect(back.attachment?.id, 'att-9');
      expect(back.attachment?.isReady, true);
      expect(back.attachment?.localPath, '', reason: 'ডাউনলোড-না-করা ফাইলের পথ নেই');
    });

    test('সাধারণ টেক্সট বার্তায় attachment null (পুরোনো আচরণ অক্ষুণ্ণ)', () async {
      final m = ChatMessage.fromServer(
          {'seq': 11, 'conv': 'convG', 'author': 'u2', 'client_id': 'g1',
           'kind': 'text', 'body': 'সাধারণ বার্তা'});
      await ChatDao.instance.saveMessages([m]);
      final back = (await ChatDao.instance.loadMessages('convG')).single;
      expect(back.attachment, isNull);
      expect(back.toRow()['attachment_json'], isNull);
    });
  });

  group('ক্লিয়ার-সীমা প্রুন (visible_from_seq)', () {
    test('সীমার নিচের সার্ভার-বার্তা মোছে, উপরের/কিউ অটুট', () async {
      await ChatDao.instance.saveMessages([
        msg('a1', 'convA', 1),
        msg('a2', 'convA', 2),
        msg('a3', 'convA', 3),
        msg('b1', 'convB', 1),
      ]);
      await ChatDao.instance.insertOutgoing(const ChatMessage(
        clientId: 'pending1',
        convId: 'convA',
        serverSeq: 0,
        authorId: 'u1',
        body: 'এখনো যায়নি',
        createdAt: '2026-11-02T11:00:00.000',
      ));

      final removed = await ChatDao.instance.pruneBelowVisible([
        const ChatConversation(id: 'convA', visibleFrom: 2),
        const ChatConversation(id: 'convB', visibleFrom: 0),      ]);
      expect(removed, 2, reason: 'seq 1,2 মোছে; seq 3 ও কিউ থাকে');

      final a = await ChatDao.instance.loadMessages('convA');
      expect(a.map((m) => m.serverSeq).toList()..sort(), [0, 3]);
      expect(await ChatDao.instance.loadMessages('convB'), hasLength(1),
          reason: 'visibleFrom=0 — কিছুই মোছা যায় না');
    });

    test('দ্বিতীয়বার চালালে আর কিছু মোছে না (idempotent)', () async {
      await ChatDao.instance.saveMessages([msg('x1', 'convA', 1)]);
      const conv = ChatConversation(id: 'convA', visibleFrom: 1);
      expect(await ChatDao.instance.pruneBelowVisible([conv]), 1);
      expect(await ChatDao.instance.pruneBelowVisible([conv]), 0);
    });
  });

  // #৯৯: «চ্যাটে পুরাতন ইউজার ক্লিয়ার হয় না» — সার্ভার-তালিকা থেকে বাদ-পড়া
  // কথোপকথন (অ্যাকাউন্ট-বদল, গ্রুপ-ত্যাগ, অন্য ডিভাইস থেকে মোছা) লোকালে
  // চিরকাল পড়ে থাকত। এখন প্রতি সফল তালিকা-সিঙ্কে সেগুলো মোছে।
  group('পুরোনো কথোপকথন-প্রুন (#৯৯)', () {
    test('DAO: keep-তালিকার বাইরের কথোপকথন ও বার্তা মোছে', () async {
      await ChatDao.instance.saveConversations(const [
        ChatConversation(id: 'keep', title: 'এখনকার'),
        ChatConversation(id: 'old', title: 'পুরোনো সদস্য'),
      ]);
      await ChatDao.instance.saveMessages([
        msg('k1', 'keep', 1),
        msg('o1', 'old', 1),
      ]);

      final n = await ChatDao.instance.pruneConversationsExcept({'keep'});
      expect(n, 1);
      expect(
          (await ChatDao.instance.loadConversations()).map((c) => c.id).toList(),
          ['keep']);
      expect(await ChatDao.instance.loadMessages('old'), isEmpty);
      expect(await ChatDao.instance.loadMessages('keep'), hasLength(1));
    });

    test('সার্ভিস: conversations_list-এ না-থাকা কথা নিজে থেকেই সরে', () async {
      await ChatDao.instance.saveConversations(const [
        ChatConversation(id: 'old', title: 'পুরোনো সদস্য'),
      ]);
      await ChatDao.instance.saveMessages([msg('o1', 'old', 1)]);
      final api = FakeApi()
        ..getReplies.add(<String, dynamic>{
          'ok': true,
          'me': {'id': 'u2', 'name': 'নতুন'},
          'conversations': [
            {
              'id': 'keep',
              'kind': 'direct',
              'title': 'নতুন সহকর্মী',
              'last_seq': 1,
              'peers': const [],
            },
          ],
        });
      final svc = ChatService(
        settings: SyncSettings(
            serverUrl: 'http://127.0.0.1/Jamiatussunnah_apps', token: 'tok'),
        api: api,
      );

      final list = await svc.loadConversations();
      expect(list.map((c) => c.id).toList(), ['keep']);
      expect(
          (await ChatDao.instance.loadConversations()).map((c) => c.id).toList(),
          ['keep']);
      expect(await ChatDao.instance.loadMessages('old'), isEmpty);
    });

    test('পুরোনো/ভাঙা সার্ভার (conversations key নেই) → লোকাল অটুট', () async {
      await ChatDao.instance
          .saveConversations(const [ChatConversation(id: 'offline')]);
      final api = FakeApi()..getReplies.add(<String, dynamic>{'ok': true});
      final svc = ChatService(
        settings: SyncSettings(
            serverUrl: 'http://127.0.0.1/Jamiatussunnah_apps', token: 'tok'),
        api: api,
      );

      await svc.loadConversations();
      expect(
          (await ChatDao.instance.loadConversations()).map((c) => c.id).toList(),
          ['offline'],
          reason: 'স্পষ্ট তালিকা ছাড়া অফলাইন-কপি মোছা যাবে না');
    });
  });
}
