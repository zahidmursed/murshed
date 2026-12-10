/// অ্যাপ-হাজিরার UI-অবস্থা (ধাপ ১): নির্বাচিত তারিখের মার্ক, খসড়া-টিক,
/// অফলাইন-কিউ-সংখ্যা ও সিঙ্ক-ফল।
///
/// UI কেবল এই প্রোভাইডারকে ডাকে; DB/নেটওয়ার্কের কাজ DAO ও
/// [AttendanceService]-এ থাকে — তাই আচরণ আলাদা করে টেস্ট করা যায়।
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/attendance_dao.dart';
import '../models/attendance_models.dart';
import '../models/student.dart';
import '../models/sync_models.dart';
import '../services/attendance_service.dart';

/// সেভ-এর ফল — UI তখনই অনুপস্থিতদের নোটিশ-শিট খুলতে পারে।
class AttendanceSaveOutcome {
  final int saved;
  final List<Student> absent;
  final String message;

  const AttendanceSaveOutcome({
    this.saved = 0,
    this.absent = const [],
    this.message = '',
  });
}

class AttendanceProvider extends ChangeNotifier {
  final SharedPreferences _prefs;
  final AttendanceDao _dao;
  final AttendanceService Function()? _serviceFactory;

  AttendanceProvider({
    required SharedPreferences prefs,
    AttendanceDao dao = const AttendanceDao(),
    AttendanceService Function()? serviceFactory,
  })  : _prefs = prefs,
        _dao = dao,
        _serviceFactory = serviceFactory;

  String _date = isoDate(DateTime.now());

  /// নির্বাচিত দিন (`yyyy-MM-dd`)।
  String get date => _date;

  String _className = '';

  /// ক্লাস-ফিল্টার (খালি = সব)।
  String get className => _className;

  String _forik = '';

  /// ফরিক-ফিল্টার (খালি = সব)।
  String get forik => _forik;

  Map<String, AttendanceMark> _saved = <String, AttendanceMark>{};
  final Map<String, AttendanceStatus> _draft = <String, AttendanceStatus>{};
  Set<String> _notified = <String>{};

  bool _loading = false;
  bool _saving = false;
  bool _syncing = false;
  int _pending = 0;
  String? _lastError;
  String? _lastSyncLabel;

  bool get loading => _loading;
  bool get saving => _saving;
  bool get syncing => _syncing;
  int get pending => _pending;
  String? get lastError => _lastError;
  String? get lastSyncLabel => _lastSyncLabel;
  Set<String> get notified => Set.unmodifiable(_notified);
  bool get hasDraft => _draft.isNotEmpty;

  /// সার্ভার/লোকাল-মার্ক (খসড়া না-থাকলে UI এটাই দেখায়)।
  AttendanceStatus? statusOf(String dakhila) =>
      _draft[dakhila] ?? _saved[dakhila]?.status;

  /// এই দাখিলার মার্ক সার্ভারে পৌঁছেছে কি না (খসড়া থাকলে false)।
  bool isPending(String dakhila) =>
      _draft.containsKey(dakhila) || (_saved[dakhila]?.pending ?? false);

  AttendanceDayCount countsFor(Iterable<Student> students) {
    var p = 0, a = 0, l = 0;
    for (final s in students) {
      final st = statusOf(s.dakhila);
      if (st == AttendanceStatus.present) {
        p++;
      } else if (st == AttendanceStatus.absent) {
        a++;
      } else if (st == AttendanceStatus.leave) {
        l++;
      }
    }
    return AttendanceDayCount(present: p, absent: a, leave: l);
  }

  List<Student> absentStudents(Iterable<Student> students) => [
        for (final s in students)
          if (statusOf(s.dakhila) == AttendanceStatus.absent) s,
      ];

  /// অজানা (মার্কহীন) শিক্ষার্থী।
  int unmarkedCount(Iterable<Student> students) =>
      students.where((s) => statusOf(s.dakhila) == null).length;

  /// স্ক্রিন খুললে — লোকাল মার্ক/es load, তারপর ব্যাকগ্রাউন্ডে সিঙ্ক।
  Future<void> open({bool autoSync = true}) async {
    await loadDay();
    if (autoSync) unawaited(sync());
  }

  /// এক দিনের লোকাল অবস্থা পড়ে (খসড়া বাতিল — নতুন দিন/ফিল্টার)।
  Future<void> loadDay({bool clearDraft = true}) async {
    _loading = true;
    notifyListeners();
    try {
      _saved = await _dao.marksForDate(_date);
      _notified = await _dao.notifiedFor(_date);
      _pending = await _dao.pendingCount();
      if (clearDraft) _draft.clear();
      _lastError = null;
    } catch (e) {
      _lastError = 'হাজিরা পড়া যায়নি: $e';
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// হোম-টাইলের ব্যাজ — কেবল অপেক্ষমাণ-সংখ্যা (দিন-ডেটা না টেনে)।
  Future<void> refreshPending() async {
    try {
      final n = await _dao.pendingCount();
      if (n != _pending) {
        _pending = n;
        notifyListeners();
      }
    } catch (_) {
      // DB এখনো তৈরি নয় — হোম ব্যাজ ০-ই দেখাবে
    }
  }

  Future<void> setDate(String date) async {
    if (parseIsoDate(date) == null || date == _date) return;
    _date = date;
    _draft.clear();
    await loadDay(clearDraft: false);
  }

  void setScope({String? className, String? forik}) {
    if (className != null) {
      if (_className == className) return;
      _className = className;
      _forik = ''; // ক্লাস বদলালে ফরিক আবার বাছতে হবে (পুরোনো তালিকার মতো)
    }
    if (forik != null) _forik = forik;
    _draft.clear();
    notifyListeners();
  }

  /// একটি টিক বসানো/বদলানো (এখনো DB-তে যায়নি)।
  void setStatus(String dakhila, AttendanceStatus status) {
    if (_draft[dakhila] == status && _saved[dakhila]?.status == status) {
      return;
    }
    _draft[dakhila] = status;
    notifyListeners();
  }

  /// এক ট্যাপে দেখানো সবাইকে উপস্থিত।
  void markAllPresent(Iterable<Student> students) {
    for (final s in students) {
      _draft[s.dakhila] = AttendanceStatus.present;
    }
    notifyListeners();
  }

  AttendanceService _service() =>
      _serviceFactory?.call() ??
      AttendanceService(
        settings: SyncSettings.load(_prefs),
        dao: _dao,
      );

  /// খসড়া-টিক DB-তে লেখে, তারপর সার্ভারে পাঠানোর চেষ্টা করে।
  ///
  /// নেট/লগইন না-থাকলেও সেভ সফল — বার্তায় স্পষ্ট করে বলা হয়।
  Future<AttendanceSaveOutcome> save(
    Iterable<Student> students, {
    String markedBy = '',
  }) async {
    final byDakhila = {for (final s in students) s.dakhila: s};
    final entries = <AttendanceEntry>[];
    final absent = <Student>[];
    for (final e in _draft.entries) {
      final s = byDakhila[e.key];
      if (s == null) continue;
      entries.add(AttendanceEntry(
        dakhila: s.dakhila,
        status: e.value,
        className: s.className,
        forikNo: s.forikNo,
      ));
      if (e.value == AttendanceStatus.absent) absent.add(s);
    }
    if (entries.isEmpty) {
      return const AttendanceSaveOutcome(
          message: 'কোনো টিক নেই — আগে উপস্থিতি বাছুন');
    }

    _saving = true;
    notifyListeners();
    var message = '';
    try {
      await _dao.saveMarks(
        date: _date,
        entries: entries,
        markedBy: markedBy,
      );
      _draft.clear();
      _saved = await _dao.marksForDate(_date);
      _pending = await _dao.pendingCount();

      final svc = _service();
      try {
        final push = await svc.pushPending();
        _pending = await _dao.pendingCount();
        _saved = await _dao.marksForDate(_date);
        if (!svc.canSync) {
          // লগইন নেই — সার্ভারে যাবে না, কিন্তু হাজিরা ফোনে নিরাপদ
          _lastError = null;
          message = 'ফোনে সংরক্ষিত; লগইন হলে সার্ভারে যাবে';
        } else if (push.failed > 0) {
          _lastError = push.note;
          message = 'ফোনে সংরক্ষিত; ${toBnDigits(push.failed)} মার্ক সার্ভারে '
              'যায়নি — ${push.note ?? 'আবার চেষ্টা করুন'}';
        } else if (_pending > 0) {
          _lastError = null;
          message = 'ফোনে সংরক্ষিত; ${toBnDigits(_pending)} মার্ক পরে '
              'স্বয়ংক্রিয়ভাবে যাবে';
        } else {
          _lastError = null;
          message = 'হাজিরা সংরক্ষিত ও সার্ভারে পাঠানো হয়েছে ✓';
        }
      } on Object catch (e) {
        _lastError = '$e';
        message = 'ফোনে সংরক্ষিত; সার্ভারে যায়নি — পরে নিজে চেষ্টা করবে';
      } finally {
        svc.close();
      }
      _lastSyncLabel = message;
    } on Object catch (e) {
      _lastError = 'সেভ ব্যর্থ: $e';
      message = _lastError!;
    } finally {
      _saving = false;
      notifyListeners();
    }
    return AttendanceSaveOutcome(
      saved: entries.length,
      absent: absent,
      message: message,
    );
  }

  /// push + pull (স্ক্রিনের রিফ্রেশ/হোম থেকে)।
  Future<void> sync({String? from, String? to}) async {
    if (_syncing) return;
    _syncing = true;
    notifyListeners();
    final svc = _service();
    try {
      final report = await svc.sync(
        from: from,
        to: to,
        // স্কোপ-ফিল্টার ইচ্ছাকৃতভাবে নেই: সব ক্লাসের মার্ক নামুক, নইলে
        // ক্লাস বদলালে অন্য ক্লাসের সারসংক্ষেপ ফাঁকা দেখাবে
      );
      _lastError = report.note;
      _lastSyncLabel = report.summary;
      _saved = await _dao.marksForDate(_date);
      _notified = await _dao.notifiedFor(_date);
      _pending = await _dao.pendingCount();
    } on Object catch (e) {
      _lastError = '$e';
    } finally {
      svc.close();
      _syncing = false;
      notifyListeners();
    }
  }

  /// «আবার চেষ্টা» — ব্যাকঅফ-অপেক্ষমাণ সব মার্ক এখনই।
  Future<void> retryFailed() async {
    await _dao.retryNow();
    await sync();
  }

  /// অভিভাবককে WhatsApp খোলার পরে চিহ্ন — একই দিনে তালিকায় «✓ জানানো»।
  Future<void> markNotified(String dakhila, {String byName = ''}) async {
    try {
      await _dao.logNotified(date: _date, dakhila: dakhila, byName: byName);
      _notified.add(dakhila);
      notifyListeners();
    } catch (e) {
      _lastError = 'নোটিশ-লগ লেখা যায়নি: $e';
      notifyListeners();
    }
  }
}
