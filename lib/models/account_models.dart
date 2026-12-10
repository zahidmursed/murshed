/// হিসাব (আদায় · খরচ · ব্যালেন্স) — অ্যাপ-মডেল (ধাপ ২)।
///
/// সার্ভারের `admin/_accounts_query.php`-এর হুবহু কনট্রাক্ট (খাত · রুম · চাঁদা ·
/// সারাংশ · এন্ট্রি) — তাই প্যানেল ও অ্যাপ সব সময় একই ফল দেখায়। **ব্যালেন্স
/// কোথাও সংরক্ষিত নয়** — সার্ভার যা পাঠায় তা-ই ক্যাশে; আর অফলাইনে লোকাল
/// এন্ট্রি থেকে হিসাব করা যায়।
library;

import 'attendance_models.dart' show isoDate, parseIsoDate, toBnDigits;

/// জমা/খরচ — সার্ভারের `ENUM('income','expense')`।
enum AccountKind {
  income('income', 'জমা'),
  expense('expense', 'খরচ');

  const AccountKind(this.code, this.label);

  final String code;
  final String label;

  /// কোড → ধরন (অজানা/ফাঁকা হলে আয় ধরা হয়)।
  static AccountKind fromCode(Object? c) =>
      '${c ?? ''}'.trim() == 'expense'
          ? AccountKind.expense
          : AccountKind.income;
}

/// টাকা-ফরম্যাট: পূর্ণ সংখ্যায় দশমিক নেই; হাজারে কমা; বাংলা অঙ্ক
/// (`_accounts_query.php`-এর `accounts_money()`-র হুবহু নিয়ম)।
String accMoney(num value) {
  final v = value.toDouble();
  final whole = (v - v.roundToDouble()).abs() < 0.005;
  final s = whole ? v.round().toString() : v.toStringAsFixed(2);
  final dot = s.indexOf('.');
  var intPart = dot < 0 ? s : s.substring(0, dot);
  final frac = dot < 0 ? '' : s.substring(dot);
  final neg = intPart.startsWith('-');
  if (neg) intPart = intPart.substring(1);
  final buf = StringBuffer();
  for (var i = 0; i < intPart.length; i++) {
    if (i > 0 && (intPart.length - i) % 3 == 0) buf.write(',');
    buf.write(intPart[i]);
  }
  return toBnDigits('${neg ? '-' : ''}$buf$frac');
}

/// ইউজারের লেখা টাকা → double (`'১,৫০০'`/`'1500.5'`/`''` → ০)।
double accParseAmount(String raw) {
  final s = _toEnDigits(raw).replaceAll(',', '').replaceAll(' ', '').trim();
  if (s.isEmpty) return 0;
  return double.tryParse(s) ?? 0;
}

/// বাংলা অঙ্ক → ইংরেজি (ইনপুট পড়ার জন্য)।
String _toEnDigits(String s) {
  const bn = '০১২৩৪৫৬৭৮৯';
  const en = '0123456789';
  final b = StringBuffer();
  for (final ch in s.split('')) {
    final i = bn.indexOf(ch);
    b.write(i < 0 ? ch : en[i]);
  }
  return b.toString();
}

// ── safe type helpers ────────────────────────────────────────────────────────
/// যেকোনো মান (String/int/double/null) → int (ব্যর্থ হলে 0)।
/// PHP MYSQLI_ASSOC থেকে সব numeric String হিসেবে আসে — তাই `as num?` crash করে।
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

/// যেকোনো মান → bool (1/"1"/true → true; বাকি → false)।
bool _toBool(Object? v) => v == 1 || v == true || '$v' == '1';
// ─────────────────────────────────────────────────────────────────────────────

/// খাত (আয়/ব্যয় আলাদা তালিকা) — `acc_categories`।
class AccountCategory {
  final int id;
  final AccountKind kind;
  final String name;

  const AccountCategory({
    required this.id,
    required this.kind,
    required this.name,
  });

  static AccountCategory fromMap(Map<String, Object?> r) => AccountCategory(
        id: _toInt(r['id']),
        kind: AccountKind.fromCode(r['kind']),
        name: '${r['name'] ?? ''}',
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'kind': kind.code,
        'name': name,
        'is_active': 1,
      };
}

/// রুম/কেন্দ্রীয় তহবিল — `acc_accounts` (+ ক্যাশে-ব্যালেন্স)।
class AccountRoom {
  final int id;
  final String kind; // room | fund
  final String name;
  final String className;
  final String forikNo;
  final String custodianName;
  final double balance;

  const AccountRoom({
    required this.id,
    this.kind = 'room',
    this.name = '',
    this.className = '',
    this.forikNo = '',
    this.custodianName = '',
    this.balance = 0,
  });

  bool get isFund => kind == 'fund';

  static AccountRoom fromMap(Map<String, Object?> r) => AccountRoom(
        id: _toInt(r['id']),
        kind: '${r['kind'] ?? 'room'}',
        name: '${r['name'] ?? ''}',
        className: '${r['class_name'] ?? ''}',
        forikNo: '${r['forik_no'] ?? ''}',
        custodianName: '${r['custodian_name'] ?? ''}',
        balance: _toDouble(r['balance']),
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'kind': kind,
        'name': name,
        'class_name': className,
        'forik_no': forikNo,
        'custodian_name': custodianName,
        'balance': balance,
      };
}

/// এক চাঁদা (শুধু income) — `acc_campaigns`।
class AccountCampaign {
  final int id;
  final int categoryId;
  final String title;
  final double defaultAmount;
  final String scope; // all | class | room
  final String className;
  final String forikNo;
  final String startsOn;
  final String endsOn;
  final bool isClosed;
  final String categoryName;

  const AccountCampaign({
    required this.id,
    this.categoryId = 0,
    this.title = '',
    this.defaultAmount = 0,
    this.scope = 'all',
    this.className = '',
    this.forikNo = '',
    this.startsOn = '',
    this.endsOn = '',
    this.isClosed = false,
    this.categoryName = '',
  });

  static AccountCampaign fromMap(Map<String, Object?> r) => AccountCampaign(
        id: _toInt(r['id']),
        categoryId: _toInt(r['category_id']),
        title: '${r['title'] ?? ''}',
        defaultAmount: _toDouble(r['default_amount']),
        scope: '${r['scope'] ?? 'all'}',
        className: '${r['class_name'] ?? ''}',
        forikNo: '${r['forik_no'] ?? ''}',
        startsOn: '${r['starts_on'] ?? ''}',
        endsOn: '${r['ends_on'] ?? ''}',
        isClosed: _toBool(r['is_closed']),
        categoryName: '${r['category_name'] ?? ''}',
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'category_id': categoryId,
        'title': title,
        'default_amount': defaultAmount,
        'scope': scope,
        'class_name': className,
        'forik_no': forikNo,
        'starts_on': startsOn,
        'ends_on': endsOn,
        'is_closed': isClosed ? 1 : 0,
        'category_name': categoryName,
      };
}

/// চাঁদার ব্যতিক্রম-হার — `acc_campaign_students`।
class AccountCampaignStudent {
  final int campaignId;
  final String dakhila;
  final double expectedAmount;

  const AccountCampaignStudent({
    required this.campaignId,
    required this.dakhila,
    this.expectedAmount = 0,
  });

  static AccountCampaignStudent fromMap(Map<String, Object?> r) =>
      AccountCampaignStudent(
        campaignId: _toInt(r['campaign_id']),
        dakhila: '${r['dakhila'] ?? ''}',
        expectedAmount: _toDouble(r['expected_amount']),
      );

  Map<String, Object?> toMap() => {
        'campaign_id': campaignId,
        'dakhila': dakhila,
        'expected_amount': expectedAmount,
      };
}

/// ক্যাটাগরি-ভিত্তিক সারাংশের এক সারি।
class AccountCategoryTotal {
  final int id;
  final AccountKind kind;
  final String name;
  final double total;
  final int count;

  const AccountCategoryTotal({
    required this.id,
    required this.kind,
    required this.name,
    this.total = 0,
    this.count = 0,
  });

  static AccountCategoryTotal fromMap(Map<String, Object?> r) =>
      AccountCategoryTotal(
        id: _toInt(r['id']),
        kind: AccountKind.fromCode(r['kind']),
        name: '${r['name'] ?? ''}',
        total: _toDouble(r['total']),
        count: _toInt(r['n']),
      );
}

/// রুম/তহবিল-ভিত্তিক সারাংশের এক সারি।
class AccountRoomTotal {
  final int id;
  final String name;
  final String className;
  final String forikNo;
  final double income;
  final double expense;

  const AccountRoomTotal({
    required this.id,
    this.name = '',
    this.className = '',
    this.forikNo = '',
    this.income = 0,
    this.expense = 0,
  });

  double get balance => income - expense;

  static AccountRoomTotal fromMap(Map<String, Object?> r) => AccountRoomTotal(
        id: _toInt(r['id']),
        name: '${r['name'] ?? ''}',
        className: '${r['class_name'] ?? ''}',
        forikNo: '${r['forik_no'] ?? ''}',
        income: _toDouble(r['income']),
        expense: _toDouble(r['expense']),
      );
}

/// রেঞ্জ+স্কোপে জমা/খরচ/ব্যালেন্স + ভাঙা — `accounts_summary()`।
class AccountSummary {
  final double income;
  final double expense;
  final List<AccountCategoryTotal> byCategory;
  final List<AccountRoomTotal> byRoom;

  const AccountSummary({
    this.income = 0,
    this.expense = 0,
    this.byCategory = const [],
    this.byRoom = const [],
  });

  double get balance => income - expense;

  static const AccountSummary empty = AccountSummary();

  static AccountSummary fromMap(Map<String, Object?>? m) {
    if (m == null) return empty;
    List<Map<String, Object?>> rows(Object? raw) => raw is List
        ? raw
            .whereType<Map>()
            .map((r) => r.cast<String, Object?>())
            .toList(growable: false)
        : const [];
    return AccountSummary(
      income: _toDouble(m['income']),
      expense: _toDouble(m['expense']),
      byCategory: rows(m['by_category']).map(AccountCategoryTotal.fromMap).toList(),
      byRoom: rows(m['by_room']).map(AccountRoomTotal.fromMap).toList(),
    );
  }
}

/// সেভ-করা এন্ট্রি (লোকাল রো/UI-খসড়া — একই শেপ)।
///
/// `class_name`/`forik_no` খরচের রুম বাছাই ও আয়ের snapshot — সার্ভারের
/// `account_entry_save.php` ঠিক এই ৭টি ফিল্ডই পড়ে।
class AccountEntryDraft {
  final AccountKind kind;
  final int categoryId;
  final int campaignId;
  final String dakhila;
  final String className;
  final String forikNo;
  final double amount;
  final String note;

  const AccountEntryDraft({
    required this.kind,
    required this.categoryId,
    this.campaignId = 0,
    this.dakhila = '',
    this.className = '',
    this.forikNo = '',
    this.amount = 0,
    this.note = '',
  });

  Map<String, dynamic> toApiJson() => {
        'kind': kind.code,
        'category_id': categoryId,
        if (campaignId > 0) 'campaign_id': campaignId,
        if (dakhila.isNotEmpty) 'dakhila': dakhila,
        'class': className,
        'forik': forikNo,
        'amount': amount,
        if (note.trim().isNotEmpty) 'note': note.trim(),
      };
}

/// লোকাল এন্ট্রি (outbox সহ) — `acc_entries_local`।
class AccountEntryLocal {
  final String clientUuid;
  final String entryDate;
  final AccountKind kind;
  final int categoryId;
  final int campaignId;
  final String dakhila;
  final String className;
  final String forikNo;
  final double amount;
  final String note;
  final int? serverId;
  final String? createdAt;
  final String syncState;
  final String? syncError;
  final int attempts;

  /// সার্ভার-রুম/তহবিল-আইডি (লোকাল-অপেক্ষমাণে ০ — ক্যাশে-নাম মেলে না)।
  final int accountId;

  const AccountEntryLocal({
    required this.clientUuid,
    required this.entryDate,
    required this.kind,
    required this.categoryId,
    this.campaignId = 0,
    this.dakhila = '',
    this.className = '',
    this.forikNo = '',
    this.amount = 0,
    this.note = '',
    this.serverId,
    this.createdAt,
    this.syncState = 'pending',
    this.syncError,
    this.attempts = 0,
    this.accountId = 0,
  });

  bool get pending => syncState != 'synced';

  AccountEntryDraft get draft => AccountEntryDraft(
        kind: kind,
        categoryId: categoryId,
        campaignId: campaignId,
        dakhila: dakhila,
        className: className,
        forikNo: forikNo,
        amount: amount,
        note: note,
      );

  static AccountEntryLocal fromMap(Map<String, Object?> r) => AccountEntryLocal(
        clientUuid: '${r['client_uuid'] ?? ''}',
        entryDate: '${r['entry_date'] ?? ''}',
        kind: AccountKind.fromCode(r['kind']),
        categoryId: _toInt(r['category_id']),
        campaignId: _toInt(r['campaign_id']),
        dakhila: '${r['dakhila'] ?? ''}',
        className: '${r['class_name'] ?? ''}',
        forikNo: '${r['forik_no'] ?? ''}',
        amount: _toDouble(r['amount']),
        note: '${r['note'] ?? ''}',
        serverId: r['server_id'] == null ? null : _toInt(r['server_id']),
        createdAt: r['created_at'] == null ? null : '${r['created_at']}',
        syncState: '${r['sync_state'] ?? 'pending'}',
        syncError: r['sync_error'] == null ? null : '${r['sync_error']}',
        attempts: _toInt(r['attempts']),
        accountId: _toInt(r['account_id']),
      );
}

/// রোস্টারের এক সারি — ছাত্র + প্রত্যাশিত/জমা/বাকি (আদায় ট্যাব)।
class AccountRosterRow {
  final String dakhila;
  final String stuName;
  final String className;
  final String forikNo;
  final String guardianMobile;
  final double expected;
  final double paid;

  const AccountRosterRow({
    required this.dakhila,
    required this.stuName,
    required this.className,
    required this.forikNo,
    this.guardianMobile = '',
    this.expected = 0,
    this.paid = 0,
  });

  /// বাকি = max(0, প্রত্যাশিত − জমা)।
  double get due {
    final d = expected - paid;
    return d > 0 ? d : 0;
  }
}

/// `accounts_pull.php`-এর এক অনুরোধের ফল (ক্যাশে আকার)।
class AccountsPullData {
  final String from;
  final String to;
  final String serverNow;
  final bool clamped;
  final bool truncated;
  final List<AccountCategory> categories;
  final List<AccountRoom> rooms;
  final List<AccountCampaign> campaigns;
  final List<AccountCampaignStudent> campaignStudents;
  final AccountSummary summary;

  const AccountsPullData({
    this.from = '',
    this.to = '',
    this.serverNow = '',
    this.clamped = false,
    this.truncated = false,
    this.categories = const [],
    this.rooms = const [],
    this.campaigns = const [],
    this.campaignStudents = const [],
    this.summary = AccountSummary.empty,
  });

  static List<Map<String, Object?>> _rows(Object? raw) => raw is List
      ? raw
          .whereType<Map>()
          .map((r) => r.cast<String, Object?>())
          .toList(growable: false)
      : const [];

  /// API-উত্তর → ক্যাশে-আকার (নিরাপদ ডিফল্টসহ)।
  static AccountsPullData fromJson(Map<String, dynamic> m) {
    final cats = <AccountCategory>[];
    final rawCats = m['categories'];
    if (rawCats is Map) {
      for (final v in rawCats.values) {
        cats.addAll(_rows(v).map(AccountCategory.fromMap));
      }
    } else {
      cats.addAll(_rows(rawCats).map(AccountCategory.fromMap));
    }
    return AccountsPullData(
      from: '${m['from'] ?? ''}',
      to: '${m['to'] ?? ''}',
      serverNow: '${m['now'] ?? ''}',
      clamped: m['clamped'] == true,
      truncated: m['truncated'] == true,
      categories: cats,
      rooms: _rows(m['accounts']).map(AccountRoom.fromMap).toList(),
      campaigns: _rows(m['campaigns']).map(AccountCampaign.fromMap).toList(),
      campaignStudents: _rows(m['campaign_students'])
          .map(AccountCampaignStudent.fromMap)
          .toList(),
      summary: AccountSummary.fromMap(
          m['summary'] is Map ? (m['summary'] as Map).cast<String, Object?>() : null),
    );
  }
}

/// মাস-শেষ (yyyy-MM-01) থেকে আজ পর্যন্ত — ডিফল্ট রেঞ্জ।
({String from, String to}) accountsMonthRange([DateTime? now]) {
  final n = now ?? DateTime.now();
  return (from: isoDate(DateTime(n.year, n.month, 1)), to: isoDate(n));
}

/// ফোন-বান্ধব রেঞ্জ-লেবেল (`২০২৬-১১-০১ – ২০২৬-১১-১৯`)।
String accountsRangeLabel(String from, String to) {
  final a = parseIsoDate(from);
  final b = parseIsoDate(to);
  if (a == null || b == null) return '${toBnDigits(from)} – ${toBnDigits(to)}';
  String d(DateTime x) =>
      '${toBnDigits(x.day.toString().padLeft(2, '0'))}/${toBnDigits(x.month.toString().padLeft(2, '0'))}/${toBnDigits(x.year)}';
  return '${d(a)} – ${d(b)}';
}
