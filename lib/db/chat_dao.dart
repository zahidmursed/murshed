import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'database_helper.dart';
import '../models/chat_models.dart';

/// চ্যাটের লোকাল স্টোর — `chat_*` টেবিল (v22)।
///
/// অফলাইন-ফার্স্ট: আউটগোয়িং বার্তা এখানেই `pending=1` নিয়ে জমে, নেটওয়ার্ক
/// পেলে `[flushPending]` পাঠায়। আজকের `photo_sync_state` / `cloud|local|synced`
/// প্যাটার্নেরই চ্যাট-সংস্করণ — নতুন কোনো ধারণা নয়।
class ChatDao {
  static final ChatDao instance = ChatDao._();
  ChatDao._();

  Future<Database> get _db => DatabaseHelper.instance.database;

  /// সার্ভার থেকে আসা কথোপকথনগুলো প্রতিস্থাপন (সারি সম্পূর্ণ সার্ভার-নির্ধারিত)।
  ///
  /// ⚠️ `INSERT … ON CONFLICT DO UPDATE` (UPSERT) হয়নি — SQLite 3.24+ লাগে,
  /// আর Android 9-এ 3.19 থাকে (এই অ্যাপের minSdk সেখানেও চলে)। `INSERT OR
  /// REPLACE` সর্বত্র কাজ করে, আর `read_seq`/`unread` সার্ভার-প্রমিসড হওয়ায়
  /// প্রতিস্থাপনে কিছু হারায় না (মার্ক-রিড সঙ্গে সঙ্গে সার্ভারেও POST হয়)।
  Future<void> saveConversations(List<ChatConversation> convs) async {
    if (convs.isEmpty) return;
    final db = await _db;
    final batch = db.batch();
    for (final c in convs) {
      final r = c.toRow();
      batch.insert('chat_conversations', {
        'conv_id': r['conv_id'],
        'kind': r['kind'],
        'title': r['title'],
        'last_seq': r['last_seq'],
        'read_seq': r['read_seq'],
        'visible_from': r['visible_from'],
        'unread': r['unread'],
        'peer_read': r['peer_read'],
        'preview': r['preview'],
        'preview_at': r['preview_at'],
        'peers_json': r['peers_json'],
        'online_json': r['online_json'],
        'updated_at': r['updated_at'],
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  Future<List<ChatConversation>> loadConversations() async {
    final db = await _db;
    final rows = await db.rawQuery(
        'SELECT * FROM chat_conversations ORDER BY last_seq DESC, updated_at DESC LIMIT 100');
    return rows.map(ChatConversation.fromMap).toList();
  }

  /// সার্ভার-তালিকায় **নেই** এমন লোকাল কথোপকথন মুছে ফেলা — অ্যাকাউন্ট বদল,
  /// গ্রুপ-ত্যাগ বা অন্য ডিভাইস থেকে কথোপকথন মোছার পরে পুরোনো নাম/সদস্য যেন
  /// তালিকায় পড়ে না থাকে (ফিল্ড: «পুরাতন ইউজার ক্লিয়ার হয় না»)।
  ///
  /// [keep] = সার্ভার এইমাত্র যে কথোপকথনগুলো ফেরত দিয়েছে। শুধু তখনই ডাকা হয়
  /// যখন সার্ভার স্পষ্ট তালিকা দিয়েছে (নেট-ব্যর্থতায় নয়), তাই অফলাইন-কপি
  /// নিরাপদ। বার্তাও সঙ্গে মোছে — সার্ভারে সেগুলো আর দৃশ্যমান নয়।
  Future<int> pruneConversationsExcept(Set<String> keep) async {
    final db = await _db;
    final rows =
        await db.query('chat_conversations', columns: ['conv_id']);
    final gone = <String>[
      for (final r in rows)
        if (!keep.contains((r['conv_id'] ?? '').toString()))
          (r['conv_id'] ?? '').toString(),
    ]..removeWhere((id) => id.isEmpty);
    if (gone.isEmpty) return 0;
    final batch = db.batch();
    for (final id in gone) {
      batch.delete('chat_messages', where: 'conv_id = ?', whereArgs: [id]);
      batch.delete('chat_conversations', where: 'conv_id = ?', whereArgs: [id]);
    }
    await batch.commit(noResult: true);
    return gone.length;
  }

  /// সার্ভার-এসা বার্তা সংরক্ষণ (dup = প্রতিস্থাপন)। soft-delete-ও এখানেই বসে,
  /// নাহলে সার্ভারে-মোছা বার্তা ফোনে চিরকাল থেকে যায়।
  ///
  /// ⚠️ v25: `INSERT OR REPLACE` পুরো সারি উড়িয়ে দেয়, তাই **লোকাল-ONLY** মান
  /// `hidden_at` ("শুধু এই ফোনে লুকানো") হারাত — প্রতি সিঙ্কেই লুকানো বার্তা
  /// ফিরে আসত। SQL-এর `COALESCE((SELECT …))`-এর ওপর ভর না করাই ভালো: REPLACE
  /// সংঘর্ষ-সারি মুছে ফেলার *আগে-পরে* মান-নির্ণয়ের ক্রম নিশ্চিত নয় (স্কিমার-doc-
  /// অনুযায়ী আচরণ নির্ভরযোগ্য না)। তাই আগে পড়ে নিয়ে Dart-মানই বসাই।
  Future<void> saveMessages(List<ChatMessage> msgs) async {
    if (msgs.isEmpty) return;
    final db = await _db;
    final ids = msgs.map((m) => m.clientId).toList();
    final placeholders = List.filled(ids.length, '?').join(',');
    final kept = <String, String?>{};
    final rows = await db.rawQuery(
        'SELECT client_msg_id, hidden_at FROM chat_messages '
        'WHERE client_msg_id IN ($placeholders)', ids);
    for (final r in rows) {
      kept['${r['client_msg_id']}'] = r['hidden_at']?.toString();
    }
    final batch = db.batch();
    for (final m in msgs) {
      final r = m.toRow();
      batch.rawInsert(
          '''INSERT OR REPLACE INTO chat_messages
               (client_msg_id, conv_id, server_seq, author_id, author_name, kind,
                body, reply_to, created_at, pending, send_error, deleted,
                attachment_json, attachment_name, edited, hidden_at)
             VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)''',
          [
            m.clientId, m.convId, m.serverSeq, m.authorId, m.authorName, m.kind,
            m.body, m.replyTo, m.createdAt, m.pending ? 1 : 0, m.sendError,
            m.deleted ? 1 : 0, r['attachment_json'], r['attachment_name'],
            m.edited ? 1 : 0, kept[m.clientId] ?? m.hiddenAt,
          ]);
    }
    await batch.commit(noResult: true);
  }

  /// "শুধু এই ফোনে লুকানো" (`messages_delete.php mode=mine`) — সার্ভারে কিছুই
  /// বদলায় না, তাই লোকালে চিহ্ন। পরের পুলেও লুকানো থাকে ([saveMessages] দেখুন)।
  Future<void> hideLocally(String convId, int serverSeq) async {
    final db = await _db;
    await db.rawUpdate(
        'UPDATE chat_messages SET hidden_at = ? WHERE conv_id = ? AND server_seq = ?',
        [DateTime.now().toIso8601String(), convId, serverSeq]);
  }

  /// সার্ভার-তথ্য মিলিয়ে লোকাল সারিতে সংশোধন বসায় (এডিট-নোটিশের লক্ষ্য-পুল)।
  /// `serverSeq`-এর ভিত্তিতে (সার্ভারের এন্ডপয়েন্টও seq-ই নেয়); লোকাল-কিউ সারি
  /// (seq 0) এতে ধরা পড়ে না — সেটার জন্য আলাদা [discardQueued]।
  Future<void> applyEdit(String convId, int serverSeq, String body,
      {bool edited = true}) async {
    final db = await _db;
    await db.rawUpdate(
        'UPDATE chat_messages SET body = ?, edited = ? '
        'WHERE conv_id = ? AND server_seq = ?',
        [body, edited ? 1 : 0, convId, serverSeq]);
  }

  /// পাঠানো-শেড থেকে বার্তা সরানো (বাতিল করুন) — সার্ভারে কিছু যায়নি এমন সারি।
  Future<int> discardQueued(String clientId) async {
    final db = await _db;
    return db.delete('chat_messages',
        where: 'client_msg_id = ? AND pending = 1', whereArgs: [clientId]);
  }

  /// কথোপকথনের সব বার্তা লোকাল ডেটাবেজ থেকে মুছে ফেলা (চ্যাট ক্লিয়ার)।
  Future<void> clearConversation(String convId) async {
    final db = await _db;
    await db.delete('chat_messages', where: 'conv_id = ?', whereArgs: [convId]);
    await db.rawUpdate(
        'UPDATE chat_conversations SET preview = NULL, preview_at = NULL, unread = 0 WHERE conv_id = ?',
        [convId]);
  }

  /// সার্ভারের `visible_from_seq`-এর নিচের লোকাল বার্তা মুছে ফেলা।
  ///
  /// কেন: "চ্যাট ক্লিয়ার" সার্ভারে ওই ব্যবহারকারীর `visible_from_seq` এগিয়ে
  /// দেয় (mode=mine), আর everyone-এ সব সদস্যের। কিন্তু ফোনে আগে-নামানো সারি
  /// থেকে যায় — পুল-কার্সর পুরোনো id-তে ফেরে না বলে ক্লিয়ার অন্য ডিভাইসে
  /// (বা রিইনস্টলের পরে) "হয়নি" দেখাত। প্রতি তালিকা-সিঙ্কে এই সীমা প্রয়োগ
  /// করলে সব ডিভাইসে হিস্টোরি সত্যিই মুছে যায়।
  ///
  /// `server_seq = 0` (এখনো-না-পাঠানো কিউ) কখনো মোছে না।
  Future<int> pruneBelowVisible(List<ChatConversation> convs) async {
    final jobs = [
      for (final c in convs)
        if (c.visibleFrom > 0) c,
    ];
    if (jobs.isEmpty) return 0;
    final db = await _db;
    final batch = db.batch();
    for (final c in jobs) {
      batch.delete('chat_messages',
          where: 'conv_id = ? AND server_seq > 0 AND server_seq <= ?',
          whereArgs: [c.id, c.visibleFrom]);
    }
    final res = await batch.commit();
    var removed = 0;
    for (final r in res) {
      if (r is int && r > 0) removed += r;
    }
    return removed;
  }

  /// সম্পূর্ণ কথোপকথন এবং তার সব বার্তা লোকাল থেকে মুছে ফেলা।
  Future<void> deleteConversation(String convId) async {
    final db = await _db;
    await db.delete('chat_messages', where: 'conv_id = ?', whereArgs: [convId]);
    await db.delete('chat_conversations', where: 'conv_id = ?', whereArgs: [convId]);
  }

  /// একটি কথোপকথনের সব বার্তা, সার্ভার-ক্রমে (লোকাল কিউ সবশেষে)।
  /// "শুধু এই ফোনে লুকানো" (`hidden_at`) সারি বাদ — সার্ভারে সেটি আছে বলেই
  /// পুল-আপডেটে ফিরে আসে; চিহ্নটা এখানেই ফিল্টার করে।
  Future<List<ChatMessage>> loadMessages(String convId, {int limit = 300}) async {
    final db = await _db;
    final rows = await db.rawQuery(
        'SELECT * FROM chat_messages WHERE conv_id = ? AND hidden_at IS NULL '
        'ORDER BY (server_seq = 0), server_seq ASC, created_at ASC LIMIT ?',
        [convId, limit]);
    return rows.map(ChatMessage.fromMap).toList();
  }

  /// লোকাল বার্তা-সার্চ (ধাপ ৩c) — **SQLite-তেই**, সার্ভারে যোগ করা হয় না।
  ///
  /// কেন সস্তা পথ: বার্তা ইতিমধ্যেই ফোনে-copy করা থাকে (অফলাইন-ফার্স্ট), আর
  /// আমাদের স্কেলে (একটি অফিস, কয়েকশ বার্তা) `LIKE` যথেষ্ট — FTS5 ভারচুয়াল
  /// টেবিল যোগ করলে মাইগ্রেশন/মেইনটেন্যান্স ঝুঁকি বাড়ে, লাভ প্রায় শূন্য।
  /// `%`/`_` লিটার্যাল হিসেবেই মিলবে (`ESCAPE` সহ)।
  Future<List<ChatMessage>> searchMessages(String query, {int limit = 60}) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final esc = q
        .replaceAll(r"\", r"\\")
        .replaceAll("%", r"\%")
        .replaceAll("_", r"\_");
    final db = await _db;
    // ফাইল-বার্তায় `body` ক্যাপশন (খালি হতে পারে) — তাই ফাইলের **নামেও** খোঁজা
    // হয়। পুরো JSON-এ LIKE চালালে MIME/id-ও মেলে ('ab' লিখে অর্থহীন ফলাফল),
    // তাই নামটি v24-এ আলাদা `attachment_name` কলামে রাখা হয়েছে।
    final like = '%$esc%';
    final rows = await db.rawQuery(
        "SELECT * FROM chat_messages WHERE deleted = 0 AND hidden_at IS NULL AND "
        '(body LIKE ? ESCAPE \'\\\' OR attachment_name LIKE ? ESCAPE \'\\\') '
        'ORDER BY (server_seq = 0), server_seq DESC, created_at DESC LIMIT ?',
        [like, like, limit]);
    return rows.map(ChatMessage.fromMap).toList();
  }

  /// সর্বোচ্চ স্বয়ংক্রিয় চেষ্টা — এর পর বার্তা কিউতে "থামে", ব্যবহারকারীর
  /// "আবার পাঠান" চাপা পর্যন্ত আর নেটওয়ার্কে যায় না (ব্যাটারি/ব্যান্ডউইথ বাঁচে)।
  static const int maxAttempts = 10;

  /// আউটগোয়িং কিউ — পুরনো আগে (FIFO), যাতে কথোপকথনের ক্রম উল্টো না হয়।
  /// **ব্যাকঅফ-এ থাকা (`next_retry_at` ভবিষ্যৎ) ও সীমা-ছাড়ানো (`attempts`) বাদে**।
  Future<List<ChatMessage>> pendingQueue() async {
    final db = await _db;
    final rows = await db.rawQuery(
        'SELECT * FROM chat_messages WHERE pending = 1 AND attempts < ? '
        'AND (next_retry_at IS NULL OR next_retry_at <= ?) '
        'ORDER BY created_at ASC LIMIT 100',
        [maxAttempts, DateTime.now().toIso8601String()]);
    return rows.map(ChatMessage.fromMap).toList();
  }

  /// পাঠানোর আগেই লোকালে লেখা (UI সঙ্গে সঙ্গে দেখাক — "পাঠানো হচ্ছে" স্ট্যাটাস)।
  Future<void> insertOutgoing(ChatMessage m) async {
    final db = await _db;
    final r = m.toRow();
    await db.rawInsert(
        '''INSERT OR REPLACE INTO chat_messages
             (client_msg_id, conv_id, server_seq, author_id, author_name, kind,
              body, reply_to, created_at, pending, send_error, deleted,
              attempts, next_retry_at, attachment_json, attachment_name)
           VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)''',
        [
          m.clientId, m.convId, 0, m.authorId, m.authorName, m.kind, m.body,
          m.replyTo, m.createdAt, 1, null, 0, m.attempts, m.nextRetryAt,
          r['attachment_json'], r['attachment_name']
        ]);
  }

  /// v24: ফাইল-আপলোদের অবস্থা-অগ্রগতি লোকাল সারিতে লেখে (id/টুকরো/state)।
  ///
  /// আলাদা টেবিল নয় — বার্তার `attachment_json`-ই একমাত্র জায়গা, কারণ
  /// আপলোদ-অবস্থা বার্তা-সম্পর্কিত: একই `client_msg_id` দিয়ে রিট্রাই হলে
  /// `attachment_id` জানা থাকায় **পুরো ফাইল আবার না পাঠিয়ে বাকি টুকরো** যায়।
  Future<void> saveAttachment(String clientId, ChatAttachment a) async {
    final db = await _db;
    await db.rawUpdate(
        'UPDATE chat_messages SET attachment_json = ?, attachment_name = ? '
        'WHERE client_msg_id = ?',
        [jsonEncode(a.toJson()), a.name, clientId]);
  }

  /// সার্ভার seq পেলে কিউ-সারিটাই আপডেট (নতুন সারি নয় — ডুপ এড়ানো)।
  Future<void> markSent(String clientId, int serverSeq, String? createdAt) async {
    final db = await _db;
    await db.rawUpdate(
        'UPDATE chat_messages SET pending = 0, send_error = NULL, server_seq = ?, '
        'created_at = COALESCE(?, created_at), attempts = 0, next_retry_at = NULL '
        'WHERE client_msg_id = ?',
        [serverSeq, createdAt, clientId]);
  }

  /// ব্যর্থতা: কারণ লেখে, চেষ্টা-সংখ্যা বাড়ায় ও পরের চেষ্টার সময় ঠিক করে।
  /// `attempts >= maxAttempts` হলে [pendingQueue] সারিটি আর দেয় না —
  /// অর্থাৎ স্বয়ংক্রিয় চেষ্টা থামে, UI-তে "আবার পাঠান" বোতাম থাকে।
  Future<void> markFailed(String clientId, String reason,
      {int attempts = 1, DateTime? nextRetryAt}) async {
    final db = await _db;
    await db.rawUpdate(
        'UPDATE chat_messages SET send_error = ?, attempts = ?, next_retry_at = ? '
        'WHERE client_msg_id = ?',
        [reason, attempts, nextRetryAt?.toIso8601String(), clientId]);
  }

  /// ব্যবহারকারী নিজে "আবার পাঠান" চাপালেন — ব্যাকঅফ ভেঙে চেষ্টার সংখ্যা রিসেট।
  Future<void> retryNow(String clientId) async {
    final db = await _db;
    await db.rawUpdate(
        'UPDATE chat_messages SET next_retry_at = NULL, attempts = 0 '
        'WHERE client_msg_id = ?',
        [clientId]);
  }

  /// কিউতে কতগুলো বার্তা এখনও বাকি (ব্যাকঅফসহ) — ব্যাজ দেখানোর জন্য।
  Future<int> pendingCount() async {
    final db = await _db;
    final rows = await db.rawQuery(
        'SELECT COUNT(*) c FROM chat_messages WHERE pending = 1');
    return (rows.first['c'] as int?) ?? 0;
  }

  /// "পড়া" অবস্থান লোকালেও — নাহলে রিস্টার্টে unread আবার ভরে যায়।
  Future<void> saveRead(String convId, int readSeq) async {
    final db = await _db;
    await db.rawUpdate(
        'UPDATE chat_conversations SET read_seq = ?, unread = 0 WHERE conv_id = ? AND read_seq < ?',
        [readSeq, convId, readSeq]);
  }

  /// পুল-কার্সর (গ্লোবাল সর্বোচ্চ দেখা seq) — `chat_state`-এ একটি সারি।
  Future<int> cursor() async {
    final db = await _db;
    final rows = await db.rawQuery(
        "SELECT value FROM chat_state WHERE key = 'since_seq' LIMIT 1");
    if (rows.isEmpty) return 0;
    return int.tryParse(rows.first['value'].toString()) ?? 0;
  }

  /// পুল-কার্সর #২ (`messages.id`, গ্লোবাল মনোটোনিক) — `chat_state`-এ 'since_id'।
  ///
  /// কেন আলাদা কার্সর: `seq` হলো **প্রতি-কথোপকথনের** ক্রম, তাই সেটি গ্লোবাল
  /// কার্সর হিসেবে চললে একটি বড়-seq কথোপকথন থাকলে নতুন/ছোট-seq
  /// কথোপকথনের বার্তা চিরকাল বাদ পড়ে (টাস্ক #৮০; PC-প্রমাণ
  /// `tool/pull-cursor-check.php` C2/C3)। `id` সার্ভার-জুড়ে একদিক দিয়ে বাড়ে,
  /// তাই কার্যকরী সর্বাগ্রে-নতুন-পড়ার নিশ্চয়তা দেয়।
  Future<int> cursorId() async {
    final db = await _db;
    final rows = await db.rawQuery(
        "SELECT value FROM chat_state WHERE key = 'since_id' LIMIT 1");
    if (rows.isEmpty) return 0;
    return int.tryParse(rows.first['value'].toString()) ?? 0;
  }

  /// id-কার্সরও শুধু **এগোয়** (`setCursor`-এর নীতিই) — আর Android 9-এর
  /// SQLite 3.19-এ UPSERT নেই বলে পড়া-তারপর-লেখা।
  Future<void> setCursorId(int id) async {
    if (id <= 0) return;
    final current = await cursorId();
    if (id <= current) return;
    final db = await _db;
    await db.rawInsert(
        "INSERT OR REPLACE INTO chat_state (key, value) VALUES ('since_id', ?)",
        ['$id']);
  }

  /// "আমি কে" — `conversations_list.php`-এর `me:{id,name}` থেকে একবারই আসে;
  /// বার্তা বাম/ডান পাশে দেখাতে এর বেশি কিছু দরকার নেই (লেখার অনুমতি টোকেনই
  /// ঠিক করে)। লগইন-পাইপলাইন ছোঁয়া হয় না বলে এটাই সরলতম ও নিরাপদতম পথ।
  Future<void> saveMe(String id, String name) async {
    if (id.isEmpty) return;
    final db = await _db;
    await db.rawInsert(
        "INSERT OR REPLACE INTO chat_state (key, value) VALUES ('me_id', ?)", [id]);
    await db.rawInsert(
        "INSERT OR REPLACE INTO chat_state (key, value) VALUES ('me_name', ?)",
        [name]);
  }

  Future<String> meId() async {
    final db = await _db;
    final rows =
        await db.rawQuery("SELECT value FROM chat_state WHERE key = 'me_id' LIMIT 1");
    return rows.isEmpty ? '' : rows.first['value'].toString();
  }

  /// কার্সর শুধু **এগোয়** — না এগোলে দেরি-আসা (আউট-অফ-অর্ডার) রেসপন্স
  /// কার্সর কমিয়ে পরের পুলে পুরোনো বার্তা বারবার টেনে আনত।
  ///
  /// `INSERT … ON CONFLICT` (UPSERT) ব্যবহার করা হয়নি: Android 9-এর SQLite
  /// 3.19-এ সেটি নেই (লাগে 3.24+) — পড়া-তারপর-লেখাই সর্বত্র নিরাপদ।
  Future<void> setCursor(int seq) async {
    if (seq <= 0) return;
    final current = await cursor();
    if (seq <= current) return;
    final db = await _db;
    await db.rawInsert(
        "INSERT OR REPLACE INTO chat_state (key, value) VALUES ('since_seq', ?)",
        ['$seq']);
  }

  /// লগআউট/অ্যাকাউন্ট-পরিবর্তনে লোকাল চ্যাট মুছা (ব্যক্তিগত বার্তা ফোনে
  /// রাখা যায় না) — শুধু chat_* টেবিল, ছবি/ডকুমেন্ট/ছাত্র ডেটা অক্ষুণ্ণ।
  Future<void> clearAll() async {
    final db = await _db;
    await db.delete('chat_messages');
    await db.delete('chat_conversations');
    await db.delete('chat_peers');
    await db.delete('chat_state');
  }
}
