/// অ্যাপ-হাজিরার লোকাল স্টোর (ধাপ ১) — অফলাইন-ফার্স্ট।
///
/// নীতি (চ্যাট-কিউ-এর মতোই):
/// * ইউজার যা টিক দেন আগে **এই ফোনে** লেখা হয় (`sync_state='pending'`) —
///   নেট না-থাকলেও হাজিরা নষ্ট হয় না।
/// * সার্ভারে পৌঁছালে `synced`; ব্যর্থ হলে কারণ + ক্রমবর্ধমান ব্যাকঅফ
///   (১ → ৫ → ১৫ → ৬০ → ৩০০ সে.) — দুর্বল নেটে ব্যাটারি খরচ কমে।
/// * pull-আসা সার্ভার-মার্ক কখনো ইউজারের **না-পাঠানো** মার্ক মুছে দেয় না
///   (`pending` সারি অটুট); শুধু আগেই-পাঠানো (`synced`) সারি হালনাগাদ হয়।
library;

import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import '../models/attendance_models.dart';

/// (তারিখ, দাখিলা) — এক মার্কের চাবি।
typedef AttendanceKey = ({String date, String dakhila});

class AttendanceDao {
  const AttendanceDao();

  Future<Database> get _db async => DatabaseHelper.instance.database;

  static String _now() => DateTime.now().toIso8601String();

  /// ব্যাকঅফ-বিলম্ব: ১ · ৫ · ১৫ · ৬০ · ৩০০ সে. (তারপরও ৩০০)।
  static Duration backoffFor(int attempts) {
    const secs = [1, 5, 15, 60, 300];
    final i = (attempts - 1).clamp(0, secs.length - 1);
    return Duration(seconds: secs[attempts <= 0 ? 0 : i]);
  }

  // ------------------------------------------------------------ লেখা (সেভ) ---

  /// এক দিনের মার্ক এক ট্রানজেকশনে লেখে (একই তারিখের পুরোনো মান আপডেট)।
  ///
  /// `class_name`/`forik_no` এখানে snapshot হয় — পরে ছাত্রের শ্রেণি বদলালেও
  /// এই দিনের রিপোর্ট বদলাবে না (সার্ভারের নীতির হুবহু অনুকরণ)।
  Future<int> saveMarks({
    required String date,
    required List<AttendanceEntry> entries,
    String markedBy = '',
  }) async {
    if (entries.isEmpty) return 0;
    final db = await _db;
    final now = _now();
    await db.transaction((tx) async {
      final batch = tx.batch();
      for (final e in entries) {
        batch.insert(
          'attendance',
          {
            'att_date': date,
            'dakhila': e.dakhila,
            'status': e.status.code,
            'class_name': e.className,
            'forik_no': e.forikNo,
            'marked_by': markedBy,
            'marked_at': now,
            'updated_at': now,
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
    return entries.length;
  }

  /// সার্ভারে সফলভাবে গেল — `synced`, ব্যাকঅফ/ত্রুটি পরিষ্কার।
  Future<void> markSynced(List<AttendanceKey> keys) async {
    if (keys.isEmpty) return;
    final db = await _db;
    await db.transaction((tx) async {
      for (final k in keys) {
        await tx.update(
          'attendance',
          {
            'sync_state': 'synced',
            'sync_error': null,
            'attempts': 0,
            'next_retry_at': null,
          },
          where: 'att_date = ? AND dakhila = ?',
          whereArgs: [k.date, k.dakhila],
        );
      }
    });
  }

  /// পাঠানো ব্যর্থ — কারণ লেখে, চেষ্টা বাড়ায়, পরের সময় ঠিক করে।
  Future<void> markPushFailed(List<AttendanceKey> keys, String error) async {
    if (keys.isEmpty) return;
    final db = await _db;
    final now = DateTime.now();
    await db.transaction((tx) async {
      for (final k in keys) {
        final rows = await tx.query('attendance',
            columns: ['attempts'],
            where: 'att_date = ? AND dakhila = ?',
            whereArgs: [k.date, k.dakhila],
            limit: 1);
        final attempts = rows.isEmpty
            ? 1
            : ((rows.first['attempts'] as num?)?.toInt() ?? 0) + 1;
        // ১০ চেষ্টার পরে আর নিজে-নিজে চেষ্টা নয় (ইউজার «আবার চেষ্টা» চাপলে
        // retryNow() সময় শূন্য করে দেয়) — অসীম লুপ/ব্যাটারি-ক্ষয় এড়ায়।
        final next = attempts >= 10
            ? now.add(const Duration(hours: 1))
            : now.add(backoffFor(attempts));
        await tx.update(
          'attendance',
          {
            'sync_state': 'pending',
            'sync_error': error.trim().isEmpty ? 'পাঠানো যায়নি' : error.trim(),
            'attempts': attempts,
            'next_retry_at': next.toIso8601String(),
          },
          where: 'att_date = ? AND dakhila = ?',
          whereArgs: [k.date, k.dakhila],
        );
      }
    });
  }

  /// ইউজার «আবার চেষ্টা» চাপলেন — সব অপেক্ষমাণ সারি এখনই যোগ্য।
  Future<void> retryNow() async {
    final db = await _db;
    await db.update('attendance', {'next_retry_at': null},
        where: "sync_state = 'pending'");
  }

  // ------------------------------------------------------------ পড়া (UI) ---

  /// এক দিনের সব মার্ক — দাখিলা → মার্ক।
  Future<Map<String, AttendanceMark>> marksForDate(String date) async {
    final db = await _db;
    final rows = await db.query('attendance',
        where: 'att_date = ?', whereArgs: [date]);
    final out = <String, AttendanceMark>{};
    for (final r in rows) {
      final m = AttendanceMark.fromRow(r);
      if (m != null) out[m.dakhila] = m;
    }
    return out;
  }

  /// অপেক্ষমাণ (পাঠানো-বাকি), ব্যাকঅফ-সময় পার হওয়া সারি।
  Future<List<AttendanceMark>> pendingMarks({int limit = 2000}) async {
    final db = await _db;
    final rows = await db.query(
      'attendance',
      where: "sync_state = 'pending' "
          "AND (next_retry_at IS NULL OR next_retry_at <= ?)",
      whereArgs: [_now()],
      orderBy: 'att_date ASC, dakhila ASC',
      limit: limit,
    );
    return rows.map(AttendanceMark.fromRow).whereType<AttendanceMark>().toList();
  }

  /// মোট অপেক্ষমাণ সারি (ব্যাজ/লাইন) — ব্যাকঅফ-অপেক্ষায় থাকাগুলোও ধরা হয়।
  Future<int> pendingCount() async {
    final db = await _db;
    final rows = await db.query('attendance',
        columns: ['COUNT(*) AS n'], where: "sync_state = 'pending'");
    return (rows.first['n'] as num?)?.toInt() ?? 0;
  }

  /// সার্ভারের মার্ক বসানো (pull) — pending কখনো ঢেকে দেওয়া হয় না।
  ///
  /// রিটার্ন: লেখা/হালনাগাদ হওয়া সারি সংখ্যা।
  Future<int> applyServerMarks(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return 0;
    final db = await _db;
    var touched = 0;
    await db.transaction((tx) async {
      for (final raw in rows) {
        final date = '${raw['att_date'] ?? ''}'.trim();
        final dakhila = '${raw['dakhila'] ?? ''}'.trim();
        final st = AttendanceStatus.fromCode(raw['status']);
        if (parseIsoDate(date) == null || dakhila.isEmpty || st == null) {
          continue;
        }
        final local = await tx.query('attendance',
            columns: ['sync_state', 'status'],
            where: 'att_date = ? AND dakhila = ?',
            whereArgs: [date, dakhila],
            limit: 1);
        if (local.isNotEmpty) {
          final state = '${local.first['sync_state'] ?? 'pending'}';
          // ইউজারের না-পাঠানো টিক সার্ভার-মার্কে হারাবে না
          if (state != 'synced') continue;
          if ('${local.first['status']}' == st.code) {
            touched++; // একই মান — আর লেখার দরকার নেই
            continue;
          }
        }
        await tx.insert(
          'attendance',
          {
            'att_date': date,
            'dakhila': dakhila,
            'status': st.code,
            'class_name': '${raw['class_name'] ?? ''}',
            'forik_no': '${raw['forik_no'] ?? ''}',
            'marked_by': '${raw['marked_by'] ?? ''}',
            'marked_at': raw['marked_at'] == null ? null : '${raw['marked_at']}',
            'updated_at':
                raw['updated_at'] == null ? null : '${raw['updated_at']}',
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

  // ------------------------------------------------------- সারসংক্ষেপ/রিপোর্ট ---

  /// তারিখ-সীমার শিক্ষার্থীভিত্তিক সারসংক্ষেপ (মার্ক-থাকা ছাত্রই আসে)।
  Future<List<AttendanceSummaryRow>> summary({
    required String from,
    required String to,
    String className = '',
    String forik = '',
  }) async {
    final db = await _db;
    final where = <String>['a.att_date BETWEEN ? AND ?'];
    final args = <dynamic>[from, to];
    if (className.isNotEmpty) {
      where.add('s.class_name = ?');
      args.add(className);
    }
    if (forik.isNotEmpty) {
      where.add('s.forik_no = ?');
      args.add(forik);
    }
    final rows = await db.rawQuery('''
      SELECT s.dakhila AS dakhila,
             s.stu_name AS stu_name,
             s.class_name AS class_name,
             s.forik_no AS forik_no,
             SUM(CASE WHEN a.status = 'P' THEN 1 ELSE 0 END) AS p,
             SUM(CASE WHEN a.status = 'A' THEN 1 ELSE 0 END) AS a,
             SUM(CASE WHEN a.status = 'L' THEN 1 ELSE 0 END) AS l,
             (SELECT d.level FROM class_defs d
               WHERE d.class_name = s.class_name) AS def_level,
             (SELECT MIN(CAST(NULLIF(x.class_level, '') AS INTEGER))
                FROM students x
               WHERE x.class_name = s.class_name) AS level_order
        FROM attendance a
        JOIN students s ON s.dakhila = a.dakhila
       WHERE ${where.join(' AND ')}
       GROUP BY s.dakhila
       ORDER BY def_level IS NULL ASC,
                def_level ASC,
                level_order IS NULL ASC,
                level_order ASC,
                s.class_name COLLATE NOCASE ASC,
                CAST(NULLIF(s.forik_no, '') AS INTEGER) ASC,
                CAST(NULLIF(s.dakhila, '') AS INTEGER) ASC,
                s.dakhila ASC
    ''', args);
    return [
      for (final r in rows)
        AttendanceSummaryRow(
          dakhila: '${r['dakhila'] ?? ''}',
          stuName: '${r['stu_name'] ?? ''}',
          className: '${r['class_name'] ?? ''}',
          forikNo: '${r['forik_no'] ?? ''}',
          present: (r['p'] as num?)?.toInt() ?? 0,
          absent: (r['a'] as num?)?.toInt() ?? 0,
          leave: (r['l'] as num?)?.toInt() ?? 0,
        ),
    ];
  }

  /// দিন-ভিত্তিক গণনা (তারিখ বাড়তে থাকা ক্রমে) — ট্রেন্ড/সারসংক্ষেপ।
  Future<Map<String, AttendanceDayCount>> dayCounts({
    required String from,
    required String to,
  }) async {
    final db = await _db;
    final rows = await db.rawQuery('''
      SELECT a.att_date AS d,
             SUM(CASE WHEN a.status = 'P' THEN 1 ELSE 0 END) AS p,
             SUM(CASE WHEN a.status = 'A' THEN 1 ELSE 0 END) AS a,
             SUM(CASE WHEN a.status = 'L' THEN 1 ELSE 0 END) AS l
        FROM attendance a
       WHERE a.att_date BETWEEN ? AND ?
       GROUP BY a.att_date
       ORDER BY a.att_date ASC
    ''', [from, to]);
    return {
      for (final r in rows)
        '${r['d']}': AttendanceDayCount(
          present: (r['p'] as num?)?.toInt() ?? 0,
          absent: (r['a'] as num?)?.toInt() ?? 0,
          leave: (r['l'] as num?)?.toInt() ?? 0,
        ),
    };
  }

  /// এক দিনের মোট গণনা।
  Future<AttendanceDayCount> dayCount(String date) async {
    final all = await dayCounts(from: date, to: date);
    return all[date] ?? const AttendanceDayCount();
  }

  // ------------------------------------------------- অভিভাবক-নোটিফিকেশন-লগ ---

  /// এই তারিখে যাঁদের অভিভাবককে ইতিমধ্যে জানানো হয়েছে।
  Future<Set<String>> notifiedFor(String date) async {
    final db = await _db;
    final rows = await db.query('attendance_notice_log',
        columns: ['dakhila'], where: 'att_date = ?', whereArgs: [date]);
    return {for (final r in rows) '${r['dakhila'] ?? ''}'}
      ..removeWhere((e) => e.isEmpty);
  }

  /// WhatsApp খোলার পরে চিহ্ন — একই দিনে একই অভিভাবককে বারবার দেখানো হবে না।
  Future<void> logNotified({
    required String date,
    required String dakhila,
    String byName = '',
    String channel = 'whatsapp',
  }) async {
    final db = await _db;
    await db.insert(
      'attendance_notice_log',
      {
        'att_date': date,
        'dakhila': dakhila,
        'sent_at': _now(),
        'channel': channel,
        'by_name': byName,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ------------------------------------------------------------ সিঙ্ক-অবস্থা ---

  /// `attendance_state`-এর একটি মান (যেমন `last_pull_at`, `server_now`)।
  Future<String?> getState(String key) async {
    final db = await _db;
    final rows = await db.query('attendance_state',
        columns: ['value'], where: 'key = ?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setState(String key, String? value) async {
    final db = await _db;
    if (value == null) {
      await db.delete('attendance_state', where: 'key = ?', whereArgs: [key]);
      return;
    }
    await db.insert(
      'attendance_state',
      {'key': key, 'value': value, 'updated_at': _now()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
