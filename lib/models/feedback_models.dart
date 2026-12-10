/// অভিযোগ ও পরামর্শের মডেল।
library;

enum FeedbackType {
  complaint('complaint', 'অভিযোগ', '⚠️'),
  suggestion('suggestion', 'পরামর্শ', '💡');

  const FeedbackType(this.code, this.label, this.icon);
  final String code;
  final String label;
  final String icon;

  static FeedbackType fromCode(String? code) {
    return code == 'suggestion' ? FeedbackType.suggestion : FeedbackType.complaint;
  }
}

enum FeedbackCategory {
  academic('academic', 'তালীমাত (পড়াশোনা)'),
  mess('mess', 'মেস ও খাবার'),
  discipline('discipline', 'ছাত্রাবাস ও শৃঙ্খলা'),
  admin('admin', 'প্রশাসন'),
  general('general', 'সাধারণ');

  const FeedbackCategory(this.code, this.label);
  final String code;
  final String label;

  static FeedbackCategory fromCode(String? code) {
    for (final c in values) {
      if (c.code == code) return c;
    }
    return FeedbackCategory.general;
  }
}

enum FeedbackStatus {
  pending('pending', 'বিবেচনাধীন'),
  inReview('in_review', 'পর্যালোচনাধীন'),
  resolved('resolved', 'সমাধানকৃত'),
  closed('closed', 'বন্ধ');

  const FeedbackStatus(this.code, this.label);
  final String code;
  final String label;

  static FeedbackStatus fromCode(String? code) {
    for (final s in values) {
      if (s.code == code) return s;
    }
    return FeedbackStatus.pending;
  }
}

class FeedbackItem {
  final int id;
  final String trackingCode;
  final FeedbackType type;
  final FeedbackCategory category;
  final bool isAnonymous;
  final String title;
  final String description;
  final String userName;
  final FeedbackStatus status;
  final String adminNote;
  final String createdAt;

  const FeedbackItem({
    required this.id,
    required this.trackingCode,
    required this.type,
    required this.category,
    required this.isAnonymous,
    required this.title,
    required this.description,
    this.userName = '',
    required this.status,
    this.adminNote = '',
    this.createdAt = '',
  });

  factory FeedbackItem.fromJson(Map<String, dynamic> json) {
    return FeedbackItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      trackingCode: '${json['tracking_code'] ?? ''}',
      type: FeedbackType.fromCode('${json['type'] ?? ''}'),
      category: FeedbackCategory.fromCode('${json['category'] ?? ''}'),
      isAnonymous: (json['is_anonymous'] as num?)?.toInt() == 1,
      title: '${json['title'] ?? ''}',
      description: '${json['description'] ?? ''}',
      userName: '${json['user_name'] ?? ''}',
      status: FeedbackStatus.fromCode('${json['status'] ?? ''}'),
      adminNote: '${json['admin_note'] ?? ''}',
      createdAt: '${json['created_at'] ?? ''}',
    );
  }
}
