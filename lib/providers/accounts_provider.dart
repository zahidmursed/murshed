/// অ্যাপ-হিসাবের UI-অবস্থা (ধাপ ২): ট্যাব/স্কোপ-ফিল্টার, খাত-চাঁদা-তালিকা,
/// লোকাল সারাংশ/বাকি ও সিঙ্ক-ফল।
///
/// UI কেবল এই প্রোভাইডারকে ডাকে; DB/নেটওয়ার্কের কাজ DAO ও
/// [AccountsService]-এ থাকে — তাই আচরণ আলাদা করে টেস্ট করা যায়।
/// ব্যালেন্স কোথাও সংরক্ষিত নয় — অ-void জমা ও খরচের পার্থক্য হিসেবেই আসে।
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/accounts_dao.dart';
import '../models/account_models.dart';
import '../models/attendance_models.dart' show isoDate, parseIsoDate;
import '../models/student.dart';
import '../models/sync_models.dart';
import '../services/accounts_service.dart';

/// কোন ট্যাব খোলা — প্যানেলের হুবহু তিনটি।
enum AccountsTab { income, expense, records }

class AccountsProvider extends ChangeNotifier {
  final SharedPreferences _prefs;
  final AccountsDao _dao;
  final AccountsService Function()? _serviceFactory;

  AccountsProvider({
    required SharedPreferences prefs,
    AccountsDao dao = const AccountsDao(),
    AccountsService Function()? serviceFactory,
  })  : _prefs = prefs,
        _dao = dao,
        _serviceFactory = serviceFactory;

  // ------------------------------------------------------------ অবস্থা ---
  AccountsTab _tab = AccountsTab.income;
  String _from = accountsMonthRange().from;
  String _to = accountsMonthRange().to;
  String _className = '';
  String _forik = '';
  int _categoryId = 0;
  int _campaignId = 0;
  String _query = '';

  List<AccountCategory> _incomeCategories = const [];
  List<AccountCategory> _expenseCategories = const [];
  List<AccountCampaign> _campaigns = const [];
  List<AccountRoom> _rooms = const [];
  List<AccountEntryLocal> _entries = const [];
  AccountSummary _summary = AccountSummary.empty;
  Map<String, double> _paidByDakhila = const {};

  bool _loading = false;
  bool _saving = false;
  bool _syncing = false;
  int _pending = 0;
  String? _lastError;
  String? _lastSyncLabel;

  // ------------------------------------------------------------ getters ---
  AccountsTab get tab => _tab;
  String get from => _from;
  String get to => _to;
  String get className => _className;
  String get forik => _forik;
  int get categoryId => _categoryId;
  int get campaignId => _campaignId;
  String get query => _query;
  bool get loading => _loading;
  bool get saving => _saving;
  bool get syncing => _syncing;
  int get pending => _pending;
  String? get lastError => _lastError;
  String? get lastSyncLabel => _lastSyncLabel;

  List<AccountCategory> get incomeCategories => _incomeCategories;
  List<AccountCategory> get expenseCategories => _expenseCategories;
  List<AccountCampaign> get campaigns => _campaigns;
  List<AccountRoom> get rooms => _rooms;
  List<AccountEntryLocal> get entries => _entries;
  AccountSummary get summary => _summary;

  bool get canSync {
    final s = SyncSettings.load(_prefs);
    return s.serverUrl.trim().isNotEmpty && s.token.trim().isNotEmpty;
  }

  List<AccountCategory> categoriesFor(AccountKind kind) =>
      kind == AccountKind.income ? _incomeCategories : _expenseCategories;

  AccountCampaign? campaignById(int id) {
    for (final c in _campaigns) {
      if (c.id == id) return c;
    }
    return null;
  }

  String categoryName(int id) {
    for (final c in [..._incomeCategories, ..._expenseCategories]) {
      if (c.id == id) return c.name;
    }
    return '';
  }

  /// আদায়ের বাকি-যোগ (রোস্টার থেকে)।
  double rosterDue(Iterable<Student> students) {
    var due = 0.0;
    for (final s in students) {
      final exp = expectedFor(s.dakhila);
      final paid = _paidByDakhila[s.dakhila] ?? 0;
      final d = exp - paid;
      if (d > 0) due += d;
    }
    return due;
  }

  double expectedFor(String dakhila) {
    if (_campaignId <= 0) return 0;
    for (final ov in _overrides) {
      if (ov.dakhila == dakhila && ov.campaignId == _campaignId) {
        return ov.expectedAmount;
      }
    }
    final c = campaignById(_campaignId);
    return c?.defaultAmount ?? 0;
  }

  List<AccountCampaignStudent> _overrides = const [];

  /// বাছা ক্লাস/ফরিকের ছাত্র-তালিকা + প্রত্যাশিত/জমা/বাকি (আদায় ট্যাব)।
  /// শ্রেণি বাছা না থাকলে এবং সার্চ কোয়েরি খালি থাকলে খালি তালিকা ফেরত দেয় (হ্যাং ও মেমোরি লোড এড়ায়)।
  List<AccountRosterRow> rosterFor(Iterable<Student> all, {String query = ''}) {
    final targetClass = _className.trim();
    final targetForik = _forik.trim();
    final q = query.trim().toLowerCase();

    // কোনো শ্রেণি বাছা না থাকলে এবং সার্চ না করলে সব ৪০০০+ শিক্ষার্থী লোড করা হবে না
    if (targetClass.isEmpty && q.length < 2) {
      return const [];
    }

    final rows = <AccountRosterRow>[];
    for (final s in all) {
      if (!s.isActive) continue;
      if (targetClass.isNotEmpty && s.className.trim() != targetClass) continue;
      if (targetForik.isNotEmpty && s.forikNo.trim() != targetForik) continue;
      if (q.isNotEmpty &&
          !s.dakhila.toLowerCase().contains(q) &&
          !s.stuName.toLowerCase().contains(q)) {
        continue;
      }
      final exp = expectedFor(s.dakhila);
      final paid = _paidByDakhila[s.dakhila] ?? 0;
      rows.add(AccountRosterRow(
        dakhila: s.dakhila,
        stuName: s.stuName,
        className: s.className,
        forikNo: s.forikNo,
        guardianMobile: s.guardianMobile,
        expected: exp,
        paid: paid,
      ));
    }
    rows.sort((a, b) {
      final c = a.className.compareTo(b.className);
      if (c != 0) return c;
      final f = (int.tryParse(a.forikNo) ?? 9999)
          .compareTo(int.tryParse(b.forikNo) ?? 9999);
      if (f != 0) return f;
      return (int.tryParse(a.dakhila) ?? 9999999)
          .compareTo(int.tryParse(b.dakhila) ?? 9999999);
    });
    return rows;
  }

  // ------------------------------------------------------------ লোড ---
  Future<void> open({bool autoSync = true}) async {
    await loadLocal();
    if (autoSync) unawaited(sync());
  }

  /// লোকাল ক্যাশ/এন্ট্রি পড়ে UI-অবস্থা সাজায় (নেট দরকার নেই)।
  Future<void> loadLocal() async {
    _loading = true;
    notifyListeners();
    try {
      final cats = await _dao.categories();
      _incomeCategories =
          [for (final c in cats) if (c.kind == AccountKind.income) c];
      _expenseCategories =
          [for (final c in cats) if (c.kind == AccountKind.expense) c];
      _campaigns = await _dao.campaigns();
      _rooms = await _dao.rooms();
      _overrides = _campaignId > 0
          ? await _dao.campaignStudents(campaignId: _campaignId)
          : const [];

      // scope+রেঞ্জের সব এন্ট্রি → সারাংশ ও রেকর্ড দুই-ই এখান থেকেই।
      final all = await _dao.queryEntries(
        from: _from,
        to: _to,
        className: _className,
        forik: _forik == 'none' ? '' : _forik,
      );
      final matched = _matched(all);
      _summary = _computeSummary(matched);
      _entries = _kindFiltered(matched);

      // বাকি হিসাব: চাঁদা হলে সর্বকালীন, নইলে আজকের খাত-জমা।
      if (_campaignId > 0) {
        final paid = await _dao.queryEntries(campaignId: _campaignId, limit: 5000);
        _paidByDakhila = _paidMap(paid);
      } else if (_categoryId > 0) {
        final d = isoDate(DateTime.now());
        final paid = await _dao.queryEntries(
            from: d, to: d, categoryId: _categoryId, kind: 'income');
        _paidByDakhila = _paidMap(paid);
      } else {
        _paidByDakhila = const {};
      }

      _pending = await _dao.pendingCount();
      _lastError = null;
    } catch (e) {
      _lastError = 'হিসাব পড়া যায়নি: $e';
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// হোম-টাইলের ব্যাজ — কেবল অপেক্ষমাণ-সংখ্যা।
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

  Map<String, double> _paidMap(List<AccountEntryLocal> rows) {
    final m = <String, double>{};
    for (final e in rows) {
      if (e.kind != AccountKind.income || e.dakhila.isEmpty) continue;
      m[e.dakhila] = (m[e.dakhila] ?? 0) + e.amount;
    }
    return m;
  }

  /// খাত/চাঁদা/সার্চ-ফিল্টার (kind-নিরপেক্ষ) — সারাংশ ও রেকর্ড দুই-ই এটা মেনে চলে।
  List<AccountEntryLocal> _matched(List<AccountEntryLocal> all) => [
        for (final e in all)
          if ((_categoryId <= 0 || e.categoryId == _categoryId) &&
              (_campaignId <= 0 || e.campaignId == _campaignId) &&
              (_query.isEmpty ||
                  e.dakhila.contains(_query) ||
                  e.note.toLowerCase().contains(_query.toLowerCase())))
            e,
      ];

  /// খোলা ট্যাব অনুযায়ী ধরন-ছাঁকনি («রেকর্ড»-এ দুটোই)।
  List<AccountEntryLocal> _kindFiltered(List<AccountEntryLocal> matched) => [
        for (final e in matched)
          if (_tab == AccountsTab.records ||
              (_tab == AccountsTab.income && e.kind == AccountKind.income) ||
              (_tab == AccountsTab.expense && e.kind == AccountKind.expense))
            e,
      ];

  AccountSummary _computeSummary(List<AccountEntryLocal> scopeRows) {
    var income = 0.0, expense = 0.0;
    final cat = <int, AccountCategoryTotal>{};
    final room = <int, AccountRoomTotal>{};
    for (final e in scopeRows) {
      if (e.kind == AccountKind.income) {
        income += e.amount;
      } else {
        expense += e.amount;
      }
      final c = cat[e.categoryId];
      cat[e.categoryId] = AccountCategoryTotal(
        id: e.categoryId,
        kind: e.kind,
        name: categoryName(e.categoryId),
        total: (c?.total ?? 0) + e.amount,
        count: (c?.count ?? 0) + 1,
      );
      final r = room[e.accountId];
      room[e.accountId] = AccountRoomTotal(
        id: e.accountId,
        name: _roomName(e.accountId),
        className: e.className,
        forikNo: e.forikNo,
        income: (r?.income ?? 0) + (e.kind == AccountKind.income ? e.amount : 0),
        expense: (r?.expense ?? 0) + (e.kind == AccountKind.expense ? e.amount : 0),
      );
    }
    return AccountSummary(
      income: income,
      expense: expense,
      byCategory: cat.values.toList(),
      byRoom: room.values.toList(),
    );
  }

  String _roomName(int id) {
    for (final r in _rooms) {
      if (r.id == id) return r.name;
    }
    return '';
  }

  // ------------------------------------------------------------ ফিল্টার ---
  void setTab(AccountsTab t) {
    if (_tab == t) return;
    _tab = t;
    unawaited(loadLocal());
  }

  void setScope({String? className, String? forik}) {
    var changed = false;
    if (className != null && _className != className) {
      _className = className;
      _forik = ''; // ক্লাস বদলালে ফরিক আবার বাছতে হবে
      changed = true;
    }
    if (forik != null && _forik != forik) {
      _forik = forik;
      changed = true;
    }
    if (!changed) return;
    unawaited(loadLocal());
    unawaited(sync());
  }

  void setCategory(int id) {
    if (_categoryId == id) return;
    _categoryId = id;
    if (id > 0) _campaignId = 0; // খাত ও চাঁদা একসাথে নয়
    unawaited(loadLocal());
  }

  void setCampaign(int id) {
    if (_campaignId == id) return;
    _campaignId = id;
    if (id > 0) _categoryId = 0;
    unawaited(loadLocal());
  }

  void setQuery(String q) {
    if (_query == q) return;
    _query = q;
    notifyListeners();
  }

  Future<void> setRange(String from, String to) async {
    if (parseIsoDate(from) == null || parseIsoDate(to) == null) return;
    var a = from, b = to;
    if (a.compareTo(b) > 0) {
      final t = a;
      a = b;
      b = t;
    }
    if (_from == a && _to == b) return;
    _from = a;
    _to = b;
    await loadLocal();
    unawaited(sync());
  }

  AccountsService _service() =>
      _serviceFactory?.call() ??
      AccountsService(settings: SyncSettings.load(_prefs), dao: _dao);

  // ------------------------------------------------------------ সেভ ---
  /// খসড়া ডান হাতে গুনে ফোনে লেখে, তারপর সার্ভারে পাঠানোর চেষ্টা করে।
  Future<String> save(List<AccountEntryDraft> drafts, {String? date}) async {
    if (drafts.isEmpty) return 'কোনো এন্ট্রি নেই';
    _saving = true;
    notifyListeners();
    var message = '';
    try {
      await _dao.saveDrafts(drafts, date: date ?? isoDate(DateTime.now()));
      await loadLocal();

      final svc = _service();
      try {
        final push = await svc.pushPending();
        await loadLocal();
        if (!svc.canSync) {
          _lastError = null;
          message = 'ফোনে সংরক্ষিত; লগইন হলে সার্ভারে যাবে';
        } else if (push.failed > 0) {
          _lastError = push.note;
          message = 'ফোনে সংরক্ষিত; কিছু সারি সার্ভারে যায়নি';
        } else if (_pending > 0) {
          _lastError = null;
          message = 'ফোনে সংরক্ষিত; $_pending টি পরে যাবে';
        } else {
          _lastError = null;
          message = 'হিসাব সংরক্ষিত ও সার্ভারে পাঠানো হয়েছে ✓';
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
    return message;
  }

  /// অপেক্ষমাণ এন্ট্রি মুছে ফেলা (সার্ভারে যায়নি — নিরাপদ)।
  Future<void> deletePending(String clientUuid) async {
    await _dao.deletePending(clientUuid);
    await loadLocal();
  }

  /// push + pull (স্ক্রিনের রিফ্রেশ/হোম থেকে)।
  Future<void> sync({String? from, String? to}) async {
    if (_syncing) return;
    _syncing = true;
    notifyListeners();
    final svc = _service();
    try {
      final report = await svc.sync(
        from: from ?? _from,
        to: to ?? _to,
        // স্কোপ-ফিল্টার ছাড়াই সব নামুক — নইলে ক্লাস বদলালে সারাংশ ফাঁকা দেখায়
      );
      _lastError = report.note;
      _lastSyncLabel = report.summary;
      await loadLocal();
    } on Object catch (e) {
      _lastError = '$e';
    } finally {
      svc.close();
      _syncing = false;
      notifyListeners();
    }
  }

  /// «আবার চেষ্টা» — ব্যাকঅফ-অপেক্ষমাণ সব এন্ট্রি এখনই।
  Future<void> retryFailed() async {
    await _dao.retryNow();
    await sync();
  }
}
