/// তাম্বীহ মডিউলের API মডেল — api/tambih_*.php-র JSON-এর Dart প্রতিরূপ।
library;

// ── safe type helpers ────────────────────────────────────────────────────────
/// যেকোনো মান (String/int/double/null) → int (ব্যর্থ হলে 0)।
/// PHP MYSQLI_ASSOC থেকে সব numeric String হিসেবে আসে — তাই `as num` crash করে।
int _toInt(Object? v, [int fallback = 0]) {
  if (v == null) return fallback;
  if (v is int) return v;
  if (v is double) return v.toInt();
  if (v is num) return v.toInt();
  return int.tryParse('$v'.trim()) ?? fallback;
}
// ─────────────────────────────────────────────────────────────────────────────

class TambihCategory {
  final int id;
  final String name;
  const TambihCategory({required this.id, required this.name});
  factory TambihCategory.fromJson(Map<String, dynamic> j) =>
      TambihCategory(id: _toInt(j['id']), name: '${j['name'] ?? ''}');
}

class TambihAction {
  final int id;
  final String name;
  final bool needsAdmin;
  const TambihAction(
      {required this.id, required this.name, required this.needsAdmin});
  factory TambihAction.fromJson(Map<String, dynamic> j) => TambihAction(
      id: _toInt(j['id']),
      name: '${j['name'] ?? ''}',
      needsAdmin: _toInt(j['needs_admin']) == 1);
}

class TambihClassOpt {
  final int id;
  final String name;
  const TambihClassOpt({required this.id, required this.name});
  factory TambihClassOpt.fromJson(Map<String, dynamic> j) =>
      TambihClassOpt(id: _toInt(j['id']), name: '${j['name'] ?? ''}');
}

class TambihSection {
  final int id;
  final String name;
  const TambihSection({required this.id, required this.name});
  factory TambihSection.fromJson(Map<String, dynamic> j) =>
      TambihSection(id: _toInt(j['id']), name: '${j['name'] ?? ''}');
}

class TambihMeta {
  final bool isAdmin;
  final String uid;
  final List<TambihCategory> categories;
  final List<TambihAction> actions;
  final List<TambihClassOpt> classes;
  final Map<int, List<TambihSection>> sections; // class_id → sections
  const TambihMeta({
    required this.isAdmin,
    required this.uid,
    required this.categories,
    required this.actions,
    required this.classes,
    required this.sections,
  });
  factory TambihMeta.fromJson(Map<String, dynamic> j) {
    final sec = <int, List<TambihSection>>{};
    (j['sections'] as Map? ?? {}).forEach((k, v) {
      sec[int.tryParse('$k') ?? 0] = (v as List? ?? [])
          .map((e) => TambihSection.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    });
    return TambihMeta(
      isAdmin: j['is_admin'] == true,
      uid: '${j['uid'] ?? ''}',
      categories: (j['categories'] as List? ?? [])
          .map((e) => TambihCategory.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      actions: (j['actions'] as List? ?? [])
          .map((e) => TambihAction.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      classes: (j['classes'] as List? ?? [])
          .map((e) => TambihClassOpt.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      sections: sec,
    );
  }
}

class TambihStudentHit {
  final String dakhila;
  final String name;
  final String klass;
  final String forik;
  final String mobile;
  final int? classId;
  final int? sectionId;
  const TambihStudentHit({
    required this.dakhila,
    required this.name,
    required this.klass,
    required this.forik,
    required this.mobile,
    this.classId,
    this.sectionId,
  });
  factory TambihStudentHit.fromJson(Map<String, dynamic> j) => TambihStudentHit(
        dakhila: '${j['dakhila'] ?? ''}',
        name: '${j['name'] ?? ''}',
        klass: '${j['class'] ?? ''}',
        forik: '${j['forik'] ?? ''}',
        mobile: '${j['mobile'] ?? ''}',
        classId: j['class_id'] == null ? null : _toInt(j['class_id']),
        sectionId:
            j['section_id'] == null ? null : _toInt(j['section_id']),
      );
}

class TambihItem {
  final int id;
  final String dakhila;
  final String studentName;
  final String fatherName;
  final String guardianMobile;
  final int? classId;
  final int? sectionId;
  final String className;
  final String warningDate;
  final int categoryId;
  final String categoryName;
  final String severity; // light | medium | serious
  final String description;
  final int? actionId;
  final String actionName;
  final int actionNeedsAdmin;
  final String actionDetails;
  final String internalNote;
  final String? followupDate;
  final String followupStatus; // none|pending|done|cancelled
  final String smsStatus;
  final String waStatus;
  final String teacherId;
  final String createdBy;
  final String creatorName;
  final String createdAt;
  final String? deletedAt;
  final bool canDelete;
  final String? waMessage;
  final String? waLink;
  final bool canEdit;

  const TambihItem({
    required this.id,
    required this.dakhila,
    required this.studentName,
    required this.fatherName,
    required this.guardianMobile,
    required this.classId,
    required this.sectionId,
    required this.className,
    required this.warningDate,
    required this.categoryId,
    required this.categoryName,
    required this.severity,
    required this.description,
    required this.actionId,
    required this.actionName,
    required this.actionNeedsAdmin,
    required this.actionDetails,
    required this.internalNote,
    required this.followupDate,
    required this.followupStatus,
    required this.smsStatus,
    required this.waStatus,
    required this.teacherId,
    required this.createdBy,
    required this.creatorName,
    required this.createdAt,
    required this.deletedAt,
    required this.canDelete,
    this.waMessage,
    this.waLink,
    this.canEdit = false,
  });

  factory TambihItem.fromJson(Map<String, dynamic> j) => TambihItem(
        id: _toInt(j['id']),
        dakhila: '${j['dakhila'] ?? ''}',
        studentName: '${j['student_name'] ?? ''}',
        fatherName: '${j['father_name'] ?? ''}',
        guardianMobile: '${j['guardian_mobile'] ?? ''}',
        classId: j['class_id'] == null ? null : _toInt(j['class_id']),
        sectionId:
            j['section_id'] == null ? null : _toInt(j['section_id']),
        className: '${j['class_name'] ?? ''}',
        warningDate: '${j['warning_date'] ?? ''}',
        categoryId: _toInt(j['category_id']),
        categoryName: '${j['category_name'] ?? ''}',
        severity: '${j['severity'] ?? 'light'}',
        description: '${j['description'] ?? ''}',
        actionId: j['action_id'] == null ? null : _toInt(j['action_id']),
        actionName: '${j['action_name'] ?? ''}',
        actionNeedsAdmin: _toInt(j['action_needs_admin']),
        actionDetails: '${j['action_details'] ?? ''}',
        internalNote: '${j['internal_note'] ?? ''}',
        followupDate: j['followup_date'] == null ? null : '${j['followup_date']}',
        followupStatus: '${j['followup_status'] ?? 'none'}',
        smsStatus: '${j['sms_status'] ?? 'none'}',
        waStatus: '${j['wa_status'] ?? 'none'}',
        teacherId: '${j['teacher_id'] ?? ''}',
        createdBy: '${j['created_by'] ?? ''}',
        creatorName: '${j['creator_name'] ?? ''}',
        createdAt: '${j['created_at'] ?? ''}',
        deletedAt: j['deleted_at'] == null ? null : '${j['deleted_at']}',
        canDelete: j['can_delete'] == true,
        waMessage: j['wa_message'] == null ? null : '${j['wa_message']}',
        waLink: j['wa_link'] == null ? null : '${j['wa_link']}',
        canEdit: j['can_edit'] == true,
      );

  static String severityLabel(String s) =>
      {'light': 'হালকা', 'medium': 'মাঝারি', 'serious': 'গুরুতর'}[s] ?? s;
  static String followupLabel(String s) =>
      {'none': '—', 'pending': 'বাকি', 'done': 'সম্পন্ন', 'cancelled': 'বাতিল'}[s] ?? s;
  static String smsLabel(String s) =>
      {'none': '—', 'pending': 'অপেক্ষমাণ', 'sent': 'পাঠানো', 'failed': 'ব্যর্থ'}[s] ?? s;
}

class TambihFollowup {
  final int id;
  final String dueDate;
  final String status;
  final String? note;
  final String? doneAt;
  const TambihFollowup(
      {required this.id,
      required this.dueDate,
      required this.status,
      this.note,
      this.doneAt});
  factory TambihFollowup.fromJson(Map<String, dynamic> j) => TambihFollowup(
        id: _toInt(j['id']),
        dueDate: '${j['due_date'] ?? ''}',
        status: '${j['status'] ?? 'pending'}',
        note: j['note'] == null ? null : '${j['note']}',
        doneAt: j['done_at'] == null ? null : '${j['done_at']}',
      );
}

class TambihSmsLog {
  final int id;
  final String mobile;
  final String message;
  final String status;
  final String? sentAt;
  const TambihSmsLog(
      {required this.id,
      required this.mobile,
      required this.message,
      required this.status,
      this.sentAt});
  factory TambihSmsLog.fromJson(Map<String, dynamic> j) => TambihSmsLog(
        id: _toInt(j['id']),
        mobile: '${j['mobile'] ?? ''}',
        message: '${j['message'] ?? ''}',
        status: '${j['status'] ?? ''}',
        sentAt: j['sent_at'] == null ? null : '${j['sent_at']}',
      );
}

class TambihAudit {
  final int id;
  final String action;
  final String detail;
  final String actorName;
  final String createdAt;
  const TambihAudit(
      {required this.id,
      required this.action,
      required this.detail,
      required this.actorName,
      required this.createdAt});
  factory TambihAudit.fromJson(Map<String, dynamic> j) => TambihAudit(
        id: _toInt(j['id']),
        action: '${j['action'] ?? ''}',
        detail: '${j['detail'] ?? ''}',
        actorName: '${j['actor_name'] ?? ''}',
        createdAt: '${j['created_at'] ?? ''}',
      );
}

class TambihDetail {
  final TambihItem warning;
  final List<TambihFollowup> followups;
  final List<TambihSmsLog> smsLogs;
  final List<TambihAudit> audit;
  const TambihDetail({
    required this.warning,
    required this.followups,
    required this.smsLogs,
    required this.audit,
  });
  factory TambihDetail.fromJson(Map<String, dynamic> j) => TambihDetail(
        warning: TambihItem.fromJson(
            Map<String, dynamic>.from(j['warning'] as Map)),
        followups: (j['followups'] as List? ?? [])
            .map((e) =>
                TambihFollowup.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        smsLogs: (j['sms_logs'] as List? ?? [])
            .map((e) => TambihSmsLog.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        audit: (j['audit'] as List? ?? [])
            .map((e) => TambihAudit.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}
