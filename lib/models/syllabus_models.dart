/// পাঠ্যসূচি (সিলেবাস) মডেল — সার্ভারের `syllabus_files` টেবিলের প্রতিচ্ছবি।
///
/// সার্ভার `storage_path` কখনো পাঠায় না (নিরাপত্তা) — অ্যাপ শুধু `id` দিয়ে
/// `syllabus_download.php` থেকে ফাইল নামায়।
library;

class SyllabusItem {
  final int id;
  final String className;
  final String forikNo;
  final String title;
  final int fileSize;
  final String fileSha256;
  final String uploadedAt;

  const SyllabusItem({
    required this.id,
    required this.className,
    this.forikNo = '',
    this.title = '',
    this.fileSize = 0,
    this.fileSha256 = '',
    this.uploadedAt = '',
  });

  factory SyllabusItem.fromJson(Map<String, dynamic> json) {
    return SyllabusItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      className: '${json['class_name'] ?? ''}',
      forikNo: '${json['forik_no'] ?? ''}',
      title: '${json['title'] ?? ''}',
      fileSize: (json['file_size'] as num?)?.toInt() ?? 0,
      fileSha256: '${json['file_sha256'] ?? ''}',
      uploadedAt: '${json['uploaded_at'] ?? json['updated_at'] ?? ''}',
    );
  }

  /// ফরিক-ভিত্তিক হলে true (ড্রপডাউনে গ্রুপিং/লেবেলের জন্য)।
  bool get hasForik => forikNo.trim().isNotEmpty;

  /// তালিকায় দেখানোর পাঠযোগ্য সাইজ।
  String get sizeLabel {
    if (fileSize <= 0) return '—';
    if (fileSize >= 1024 * 1024) {
      return '${(fileSize / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(fileSize / 1024).round().clamp(1, 99999)} KB';
  }

  /// `2026-12-10 14:05:00` → `10/12/2026`
  String get uploadedDateLabel {
    final raw = uploadedAt.trim();
    if (raw.length < 10) return raw;
    final parts = raw.substring(0, 10).split('-');
    if (parts.length != 3) return raw;
    return '${parts[2]}/${parts[1]}/${parts[0]}';
  }

  /// অ্যাপে দেখানোর শিরোনাম — খালি হলে "শ্রেণি + ফরিক"।
  String get displayTitle {
    if (title.trim().isNotEmpty) return title.trim();
    return hasForik ? '$className · ফরিক $forikNo' : className;
  }
}
