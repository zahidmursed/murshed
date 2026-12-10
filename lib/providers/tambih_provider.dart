import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/tambih_models.dart';
import '../services/tambih_service.dart';

/// তাম্বীহ তালিকা/মেটার প্রোভাইডার — সার্ভার-সাইড স্কোপই চূড়ান্ত;
/// এখানে শুধু ক্যাশ/লোডিং/ফিল্টার-স্টেট।
class TambihProvider extends ChangeNotifier {
  final SharedPreferences prefs;
  late final TambihService service = TambihService(prefs);

  TambihProvider({required this.prefs});

  TambihMeta? meta;
  bool metaLoading = false;

  List<TambihItem> items = const [];
  bool loading = false;
  String error = '';
  int page = 1;
  int pages = 1;
  int total = 0;

  // ফিল্টার
  String q = '';
  String from = '';
  String to = '';
  int? catId;
  String sev = '';
  int? actId;
  int? classId;
  int? sectionId;
  String fu = '';
  bool showDeleted = false;

  bool get canConnect => service.canConnect;

  Future<void> loadMeta() async {
    if (metaLoading) return;
    metaLoading = true;
    notifyListeners();
    final m = await service.fetchMeta();
    meta = m;
    metaLoading = false;
    notifyListeners();
  }

  Map<String, String> _query(int p) {
    final today = DateTime.now();
    final first = DateTime(today.year, today.month, 1);
    String d(DateTime x) =>
        '${x.year.toString().padLeft(4, '0')}-${x.month.toString().padLeft(2, '0')}-${x.day.toString().padLeft(2, '0')}';
    return {
      if ((from.isNotEmpty ? from : d(first)) != '') 'from': from.isEmpty ? d(first) : from,
      if (to.isNotEmpty) 'to': to,
      if (q.trim().isNotEmpty) 'q': q.trim(),
      if (catId != null) 'cat': '$catId',
      if (sev.isNotEmpty) 'sev': sev,
      if (actId != null) 'act': '$actId',
      if (classId != null) 'cls': '$classId',
      if (sectionId != null) 'sec': '$sectionId',
      if (fu.isNotEmpty) 'fu': fu,
      if (showDeleted) 'deleted': '1',
      'page': '$p',
    };
  }

  Future<void> load({bool resetPage = true}) async {
    if (!canConnect) {
      error = 'সার্ভারে লগইন নেই — সেটিংসে সার্ভার/অ্যাকাউন্ট চেক করুন';
      notifyListeners();
      return;
    }
    if (resetPage) page = 1;
    loading = true;
    error = '';
    notifyListeners();
    final res = await service.fetchList(_query(page));
    if (res.ok) {
      items = res.rows;
      pages = res.pages;
      total = res.total;
      page = res.page;
    } else {
      error = res.message;
    }
    loading = false;
    notifyListeners();
  }

  Future<bool> loadMore() async {
    if (page >= pages || loading) return false;
    loading = true;
    notifyListeners();
    final res = await service.fetchList(_query(page + 1));
    if (res.ok) {
      items = [...items, ...res.rows];
      pages = res.pages;
      total = res.total;
      page = res.page;
    }
    loading = false;
    notifyListeners();
    return res.ok;
  }

  void setFilter({String? q, String? from, String? to, int? catId,
      String? sev, int? actId, int? classId, int? sectionId, String? fu,
      bool clearClass = false, bool clearSection = false,
      bool clearCat = false, bool clearAct = false, bool clearFu = false}) {
    if (q != null) this.q = q;
    if (from != null) this.from = from;
    if (to != null) this.to = to;
    if (clearCat) {
      this.catId = null;
    } else if (catId != null) {
      this.catId = catId;
    }
    if (sev != null) this.sev = sev;
    if (clearAct) {
      this.actId = null;
    } else if (actId != null) {
      this.actId = actId;
    }
    if (clearClass) {
      this.classId = null;
      this.sectionId = null;
    } else if (classId != null) {
      this.classId = classId;
      this.sectionId = null;
    }
    if (clearSection) {
      this.sectionId = null;
    } else if (sectionId != null) {
      this.sectionId = sectionId;
    }
    if (clearFu) {
      this.fu = '';
    } else if (fu != null) {
      this.fu = fu;
    }
  }

  Future<TambihDetail?> detail(int id) => service.fetchDetail(id);
  Future<List<TambihStudentHit>> searchStudents(String q) =>
      service.searchStudents(q);
  Future<({bool ok, String mobile, String message, String waMessage,
      String waLink, String error})> preview({
    required String dakhila,
    int? categoryId,
    int? actionId,
    required String date,
  }) =>
      service.preview(
          dakhila: dakhila,
          categoryId: categoryId,
          actionId: actionId,
          date: date);

  Future<({bool ok, int id, String waLink, String waMessage,
      bool smsSent, String message})> save(Map<String, dynamic> body) async {
    return service.save(
      dakhila: '${body['dakhila']}',
      categoryId: (body['category_id'] as num? ?? 0).toInt(),
      severity: '${body['severity'] ?? 'light'}',
      description: '${body['description'] ?? ''}',
      actionId: body['action_id'] == null || '${body['action_id']}' == ''
          ? null
          : (body['action_id'] as num).toInt(),
      actionDetails: '${body['action_details'] ?? ''}',
      internalNote: '${body['internal_note'] ?? ''}',
      date: '${body['date'] ?? ''}',
      followupOn: body['followup_on'] == true || body['followup_on'] == 1,
      followupDate: '${body['followup_date'] ?? ''}',
      sendSms: body['send_sms'] == true || body['send_sms'] == 1,
    );
  }

  Future<({bool ok, String message})> update(Map<String, dynamic> body) =>
      service.update(body);

  Future<({bool ok, String message})> delete(int id, {String action = 'delete'}) =>
      service.delete(id, action: action);
}
