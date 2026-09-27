import 'teacher.dart';

// doc_type DB CHECK-এ SCREAMING_CASE — তাই নাম এভাবেই
// ignore_for_file: constant_identifier_names

/// শিক্ষকের ডকুমেন্ট-স্লট (ছাত্রের `DocType`-এর শিক্ষক-সংস্করণ)।
enum TeacherDocType { PHOTO, VOTER_ID, FORM }

extension TeacherDocTypeLabel on TeacherDocType {
  String get label => switch (this) {
        TeacherDocType.PHOTO => 'ছবি',
        TeacherDocType.VOTER_ID => 'ভোটার আইডি',
        TeacherDocType.FORM => 'ফরম',
      };

  /// এটি কি "ডকুমেন্ট" (স্ক্যানারে তোলা/পুরো-পেজ ধরা লাগে) নাকি ছবি।
  bool get isDocument => this != TeacherDocType.PHOTO;

  /// এই স্লটে গ্রহণযোগ্য এক্সটেনশন (ছাত্রের নিয়মের মতো)।
  List<String> get allowedExtensions => switch (this) {
        TeacherDocType.PHOTO => ['jpg', 'jpeg', 'png'],
        TeacherDocType.VOTER_ID => ['jpg', 'jpeg', 'png'],
        TeacherDocType.FORM => ['jpg', 'jpeg', 'png', 'pdf'],
      };
}

/// `teacher_docs` টেবিলের একটি রো (ভোটার আইডি / ফরম)।
class TeacherDocument {
  final int? id;
  final String className;
  final String forik;
  final TeacherDocType type;
  final String filePath;
  final String ext;
  final String? mimeType;
  final int? fileSize;

  /// সার্ভারের পথ (ফোনে ফাইল না থাকলেও জানা থাকে)।
  final String? storagePath;
  final String? sha256;

  /// `local` (ফোনে আছে, আপলোড বাকি) / `pending` / `synced` /
  /// `cloud` (সার্ভারে আছে, ফোনে নেই)।
  final String syncState;
  final String? capturedAt;
  final String? capturedBy;

  const TeacherDocument({
    this.id,
    required this.className,
    required this.forik,
    required this.type,
    required this.filePath,
    required this.ext,
    this.mimeType,
    this.fileSize,
    this.storagePath,
    this.sha256,
    this.syncState = 'local',
    this.capturedAt,
    this.capturedBy,
  });

  factory TeacherDocument.fromRow(Map<String, dynamic> r) {
    return TeacherDocument(
      id: r['id'] as int?,
      className: (r['class_name'] as String?) ?? '',
      forik: (r['forik'] as String?) ?? '',
      type: TeacherDocType.values.firstWhere(
        (t) => t.name == r['doc_type'],
        orElse: () => TeacherDocType.FORM,
      ),
      filePath: (r['file_path'] as String?) ?? '',
      ext: (r['file_ext'] as String?) ?? 'jpg',
      mimeType: r['mime_type'] as String?,
      fileSize: r['file_size'] as int?,
      storagePath: r['storage_path'] as String?,
      sha256: r['file_sha256'] as String?,
      syncState: (r['sync_state'] as String?) ?? 'local',
      capturedAt: r['captured_at'] as String?,
      capturedBy: r['captured_by'] as String?,
    );
  }

  /// INSERT/REPLACE-এর জন্য।
  Map<String, dynamic> toRow() => {
        'class_name': className,
        'forik': forik,
        'doc_type': type.name,
        'file_path': filePath,
        'file_ext': ext,
        'mime_type': mimeType,
        'file_size': fileSize,
        'storage_path': storagePath,
        'file_sha256': sha256,
        'sync_state': syncState,
        'captured_at': capturedAt,
        'captured_by': capturedBy,
      };

  /// এক্সটেনশন থেকে MIME (ভিউয়ার/MediaStore-এর জন্য)।
  static String mimeTypeForExt(String ext) => switch (ext.toLowerCase()) {
        'pdf' => 'application/pdf',
        'png' => 'image/png',
        _ => 'image/jpeg',
      };

  String get mimeTypeForView => mimeTypeForExt(ext);

  /// আপলোড বাকি আছে কি না।
  bool get isPending => syncState == 'local' || syncState == 'pending';

  /// সার্ভারের সংস্করণটি আলাদা কি না (ফোনে নতুন সংস্করণ আছে)।
  bool get isCloud => syncState == 'cloud';
}

/// একজন শিক্ষকের তিনটি ডকুমেন্ট-স্লট একসাথে (UI-র জন্য)।
class TeacherWithDocs {
  final TeacherInfo teacher;

  /// `PHOTO` স্লটটি `teachers` টেবিলে থাকে (আগের ছবি-ফিচার), বাকি দুটো
  /// `teacher_docs`-এ — তাই UI-তে দুটো জায়গা মিলিয়ে একসাথে দেখানো হয়।
  final String? photoPath;
  final String? photoSyncState;
  final Map<TeacherDocType, TeacherDocument?> docs;

  const TeacherWithDocs({
    required this.teacher,
    required this.photoPath,
    required this.photoSyncState,
    required this.docs,
  });

  bool has(TeacherDocType t) =>
      t == TeacherDocType.PHOTO ? (photoPath ?? '').isNotEmpty : docs[t] != null;

  int get completedCount => TeacherDocType.values.where(has).length;

  double get progress => completedCount / TeacherDocType.values.length;

  /// তিনটিই উপলব্ধ কি না।
  bool get isComplete => completedCount == TeacherDocType.values.length;
}
