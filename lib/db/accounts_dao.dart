/// অ্যাপ-হিসাবের লোকাল স্টোর (ধাপ ২) — অফলাইন-ফার্স্ট।
///
/// নীতি (হাজিরার `attendance_dao.dart`-এর হুবহু):
/// * ইউজার যা সেভ করেন আগে **এই ফোনে** লেখা হয় (`sync_state='pending'`) —
///   নেট না-থাকলেও আদায়/খরচ নষ্ট হয় না।
/// * সার্ভারে পৌঁছালে `synced` (সার্ভার-id সহ); ব্যর্থ হলে কারণ + ক্রমবর্ধমান
///   ব্যাকঅফ (১ → ৫ → ১৫ → ৬০ → ৩০০ সে.)।
/// * pull-আসা সার্ভার-এন্ট্রি শুধু আগেই-আনা (`synced`) সারি replace করে —
///   ইউজারের **না-পাঠানো** (`pending`) সারি কখনো ছোঁয়া হয় না।
library;

import 'package:sqflite/sqflite.dart';

import '../models/account_models.dart';
import '../utils/uuid.dart';
import 'database_helper.dart';

// ── safe type helpers (server JSON → Dart) ───────────────────────────────────
/// যেকোনো মান (String/int/double/null) → int (ব্যর্থ হলে 0)।
/// PHP MYSQLI_ASSOC থেকে সব numeric String হিসেবে আসে।
int _toInt(Object? v, [int fallback = 0]) {
  if (v == null) return fallback;
  if (v is int) return v;
  if (v is double) return v.toInt();
  if (v is num) return v.toInt();
  return int.tryParse('$v'.trim()) ?? fallback;
}

/// যেকোনো মান (String/int/double/null) → double (ব্যর্থ হলে 0.0)।
double _toDouble(Object? v, [double fallback = 0.0]) {
  if (v == null) return fallback;
  if (v is double) return v;
  if (v is int) return v.toDouble();
  if (v is num) return v.toDouble();
  return double.tryParse('$v'.trim()) ?? fallback;
}
// ─────────────────────────────────────────────────────────────────────────────

class AccountsDao {
  const AccountsDao();

  Future<Database> get _db async => DatabaseHelper.instance.database;

  static String _now() => DateTime.now().toIso8601String();

  /// সার্ভার-আনা সারির কী (`client_uuid`) — id-ভিত্তিক, তাই re-pull ডুপ্লিকেট করে না।
  static String serverKey(int id) => 'srv-$id';

  /// ব্যাকঅফ-বিলম্ব: ১ · ৫ · ১৫ · ৬০ · ৩০০ সে. (তারপরও ৩০০)।
  static Duration backoffFor(int attempts) {
    const secs = [1, 5, 15, 60, 300];
    final i = (attempts - 1).clamp(0, secs.length - 1);
    return Duration(seconds: secs[attempts <= 0 ? 0 : i]);
  }

  // ------------------------------------------------------------ লেখা (outbox) ---

  /// এক বা একাধিক খসড়া এক ট্রানজেকশনে outbox-এ লেখে; নতুন client_uuid ফেরত।
  Future<List<String>> saveDrafts(
    List<AccountEntryDraft> drafts, {
    required String date,
  }) async {
    if (drafts.isEmpty) return const [];
    final db = await _db;
    final now = _now();
    final ids = <String>[];
    await db.transaction((tx) async {
      final batch = tx.batch();
      for (final d in drafts) {
        final uuid = newUuid();
        ids.add(uuid);
        batch.insert(
          'acc_entries_local',
          {
            'client_uuid': uuid,
            'server_id': null,
            'entry_date': date,
            'kind': d.kind.code,
            'category_id': d.categoryId,
            'campaign_id': d.campaignId,
            'dakhila': d.dakhila,
            'account_id': 0,
            'class_name': d.className,
            'forik_no': d.forikNo,
            'amount': d.amount,
            'note': d.note,
            'created_at': now,
            'sync_state': 'pending',
            'sync_error': null,
            'attempts': 0,
            'next_retry_at': null,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
    return ids;
  }

  /// ইউজার নিজের অপেক্ষমাণ এন্ট্রি মুছলেন (সার্ভারে যায়নি — নিরাপদ)।
  Future<void> deletePending(String clientUuid) async {
    final db = await _db;
    await db.delete('acc_entries_local',
        where: "client_uuid = ? AND sync_state = 'pending'",
        whereArgs: [clientUuid]);
  }

  /// সার্ভারে সফলভাবে গেল — `synced`, সার্ভার-id বসে, ব্যাকঅফ/ত্রুটি পরিষ্কার।
  Future<void> markPushed(Map<String, int?> uuidToServerId) async {
    if (uuidToServerId.isEmpty) return;
    final db = await _db;
    await db.transaction((tx) async {
      for (final e in uuidToServerId.entries) {
        await tx.update(
          'acc_entries_local',
          {
            'sync_state': 'synced',
            'server_id': e.value,
            'sync_error': null,
            'attempts': 0,
            'next_retry_at': null,
          },
          where: 'client_uuid = ?',
          whereArgs: [e.key],
        );
      }
    });
  }

  /// পাঠানো ব্যর্থ — কারণ লেখে, চেষ্টা বাড়ায়, পরের সময় ঠিক করে।
  Future<void> markPushFailed(List<String> uuids, String error) async {
    if (uuids.isEmpty) return;
    final db = await _db;
    final now = DateTime.now();
    await db.transaction((tx) async {
      for (final uuid in uuids) {
        final rows = await tx.query('acc_entries_local',
            columns: ['attempts'],
            where: 'client_uuid = ?',
            whereArgs: [uuid],
            limit: 1);
        final attempts = rows.isEmpty
            ? 1
            : _toInt(rows.first['attempts']) + 1;
        // ১০ চেষ্টার পরে আর নিজে-নিজে চেষ্টা নয় (ইউজার «আবার চেষ্টা» চাপলে
        // retryNow() সময় শূন্য করে দেয়) — অসীম লুপ/ব্যাটারি-ক্ষয় এড়ায়।
        final next = attempts >= 10
            ? now.add(const Duration(hours: 1))
            : now.add(backoffFor(attempts));
        await tx.update(
          'acc_entries_local',
          {
            'sync_state': 'pending',
            'sync_error': error.trim().isEmpty ? 'পাঠানো যায়নি' : error.trim(),
            'attempts': attempts,
            'next_retry_at': next.toIso8601String(),
          },
          where: 'client_uuid = ?',
          whereArgs: [uuid],
        );
      }
    });
  }

  /// ইউজার «আবার চেষ্টা» চাপলেন — সব অপেক্ষমাণ সারি এখনই যোগ্য।
  Future<void> retryNow() async {
    final db = await _db;
    await db.update('acc_entries_local', {'next_retry_at': null},
        where: "sync_state = 'pending'");
  }

  // ------------------------------------------------------------ পড়া (UI) ---

  /// অপেক্ষমাণ (পাঠানো-বাকি), ব্যাকঅফ-সময় পার হওয়া সারি।
  Future<List<AccountEntryLocal>> pendingEntries({int limit = 2000}) async {
    final db = await _db;
    final rows = await db.query(
      'acc_entries_local',
      where: "sync_state = 'pending' "
          "AND (next_retry_at IS NULL OR next_retry_at <= ?)",
      whereArgs: [_now()],
      orderBy: 'entry_date ASC, rowid ASC',
      limit: limit,
    );
    return rows.map(AccountEntryLocal.fromMap).toList();
  }

  /// মোট অপেক্ষমাণ সারি (ব্যাজ/লাইন)।
  Future<int> pendingCount() async {
    final db = await _db;
    final rows = await db.query('acc_entries_local',
        columns: ['COUNT(*) AS n'], where: "sync_state = 'pending'");
    return _toInt(rows.first['n']);
  }

  /// রেঞ্জ/স্কোপ/ফিল্টারে লোকাল এন্ট্রি (pending + synced), সর্বশেষ আগে।
  Future<List<AccountEntryLocal>> queryEntries({
    String from = '',
    String to = '',
    String kind = '',
    int categoryId = 0,
    int campaignId = 0,
    String dakhila = '',
    String className = '',
    String forik = '',
    bool pendingOnly = false,
    int limit = 5000,
  }) async {
    final db = await _db;
    final where = <String>[];
    final args = <dynamic>[];
    if (from.isNotEmpty && to.isNotEmpty) {
      where.add('entry_date BETWEEN ? AND ?');
      args.add(from);
      args.add(to);
    }
    if (kind == 'income' || kind == 'expense') {
      where.add('kind = ?');
      args.add(kind);
    }
    if (categoryId > 0) {
      where.add('category_id = ?');
      args.add(categoryId);
    }
    if (campaignId > 0) {
      where.add('campaign_id = ?');
      args.add(campaignId);
    }
    if (dakhila.isNotEmpty) {
      where.add('dakhila = ?');
      args.add(dakhila);
    }
    if (className.isNotEmpty) {
      where.add('class_name = ?');
      args.add(className);
    }
    if (forik.isNotEmpty) {
      where.add('forik_no = ?');
      args.add(forik);
    }
    if (pendingOnly) {
      where.add("sync_state = 'pending'");
    }
    final rows = await db.query(
      'acc_entries_local',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'entry_date DESC, rowid DESC',
      limit: limit,
    );
    return rows.map(AccountEntryLocal.fromMap).toList();
  }

  /// সার্ভারের এন্ট্রি বসানো (pull) — ওই রেঞ্জের পুরোনো `synced` সারি বদলে
  /// যায় (void-হয়ে-যাওয়া সারি তাই লোকালেও বাদ পড়ে); `pending` অটুট থাকে।
  Future<int> applyServerEntries({
    required String from,
    required String to,
    required List<Map<String, dynamic>> rows,
    String className = '',
    String forik = '',
  }) async {
    final db = await _db;
    var touched = 0;
    await db.transaction((tx) async {
      if (from.isNotEmpty && to.isNotEmpty) {
        if (className.isNotEmpty) {
          final where = <String>[
            "sync_state = 'synced'",
            "entry_date BETWEEN ? AND ?",
            "class_name = ?",
          ];
          final args = <dynamic>[from, to, className];
          if (forik.isNotEmpty) {
            where.add("forik_no = ?");
            args.add(forik);
          }
          await tx.delete(
            'acc_entries_local',
            where: where.join(' AND '),
            whereArgs: args,
          );
        } else {
          await tx.delete(
            'acc_entries_local',
            where: "sync_state = 'synced' AND entry_date BETWEEN ? AND ?",
            whereArgs: [from, to],
          );
        }
      }
      final now = _now();
      for (final raw in rows) {
        final id = _toInt(raw['id']);
        final date = '${raw['entry_date'] ?? ''}'.trim();
        if (id <= 0 || date.isEmpty) continue;
        await tx.insert(
          'acc_entries_local',
          {
            'client_uuid': serverKey(id),
            'server_id': id,
            'entry_date': date,
            'kind': '${raw['kind'] ?? 'income'}',
            'category_id': _toInt(raw['category_id']),
            'campaign_id': _toInt(raw['campaign_id']),
            'dakhila': '${raw['dakhila'] ?? ''}',
            'account_id': _toInt(raw['account_id']),
            'class_name': '${raw['class_name'] ?? ''}',
            'forik_no': '${raw['forik_no'] ?? ''}',
            'amount': _toDouble(raw['amount']),
            'note': '${raw['note'] ?? ''}',
            'created_at':
                raw['created_at'] == null ? now : '${raw['created_at']}',
            'sync_state': 'synced',
            'sync_error': null,
            'attempts': 0,
            'next_retry_at': null,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        touched++;
      }
    });
    return touched;
  }

  // ------------------------------------------------------------ ক্যাশ (pull) ---

  /// খাত/রুম/চাঁদা/ব্যতিক্রম-হার — সার্ভার থেকে একবারে বদলে দেওয়া হয়।
  Future<void> replaceCatalog({
    required List<AccountCategory> categories,
    required List<AccountRoom> rooms,
    required List<AccountCampaign> campaigns,
    required List<AccountCampaignStudent> campaignStudents,
  }) async {
    final db = await _db;
    final now = _now();
    await db.transaction((tx) async {
      await tx.delete('acc_categories_cache');
      await tx.delete('acc_accounts_cache');
      await tx.delete('acc_campaigns_cache');
      await tx.delete('acc_campaign_students_cache');
      final batch = tx.batch();
      for (final c in categories) {
        batch.insert('acc_categories_cache', {...c.toMap(), 'synced_at': now},
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final a in rooms) {
        batch.insert('acc_accounts_cache', {...a.toMap(), 'synced_at': now},
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final c in campaigns) {
        batch.insert('acc_campaigns_cache', {...c.toMap(), 'synced_at': now},
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final s in campaignStudents) {
        batch.insert(
            'acc_campaign_students_cache',
            {...s.toMap(), 'synced_at': now},
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
    });
  }

  Future<List<AccountCategory>> categories() async {
    final db = await _db;
    final rows = await db.query('acc_categories_cache',
        orderBy: "kind, CAST(id AS INTEGER), name");
    return rows.map(AccountCategory.fromMap).toList();
  }

  Future<List<AccountRoom>> rooms() async {
    final db = await _db;
    final rows = await db.query('acc_accounts_cache', orderBy: 'kind, name');
    return rows.map(AccountRoom.fromMap).toList();
  }

  Future<List<AccountCampaign>> campaigns() async {
    final db = await _db;
    final rows = await db
        .query('acc_campaigns_cache', orderBy: 'is_closed ASC, id DESC');
    return rows.map(AccountCampaign.fromMap).toList();
  }

  Future<List<AccountCampaignStudent>> campaignStudents({int campaignId = 0}) async {
    final db = await _db;
    final rows = await db.query('acc_campaign_students_cache',
        where: campaignId > 0 ? 'campaign_id = ?' : null,
        whereArgs: campaignId > 0 ? [campaignId] : null);
    return rows.map(AccountCampaignStudent.fromMap).toList();
  }

  // ------------------------------------------------------------ সিঙ্ক-অবস্থা ---

  Future<String?> getState(String key) async {
    final db = await _db;
    final rows = await db.query('acc_state',
        columns: ['value'], where: 'key = ?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setState(String key, String? value) async {
    final db = await _db;
    if (value == null) {
      await db.delete('acc_state', where: 'key = ?', whereArgs: [key]);
      return;
    }
    await db.insert(
      'acc_state',
      {'key': key, 'value': value, 'updated_at': _now()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
