/// শিক্ষক-তালিকার এন্ট্রি — ক্লাস (ঐচ্ছিক ফরিক) প্রতি দায়িত্বপ্রাপ্ত শিক্ষক।
/// উৎস: `assets/Negran_Teacher_Name.xlsx` (Sheet: "Teacher Name")।
class TeacherInfo {
  final String className; // নরমালাইজ-করা ক্লাসের নাম
  final String forik; // খালি = পুরো ক্লাসের জন্য (ফরিক-উদাসীন)
  final String nameBn; // বাংলা নাম
  final String nameEn; // ইংরেজি নাম
  final String mobile; // শুধু ডিজিট (১০ ডিজিট হলে আগে 0 বসানো)

  // --- v16: ক্যামেরায় তোলা ছবি ও সার্ভার-সিঙ্ক ---
  final String? photoPath; // এই ফোনে ছবির পথ
  final String? photoServerPath; // সার্ভারে ছবির পথ
  final String? photoSha256; // আপলোড-ডেডাপ/যাচাইয়ের হিসাব
  final String photoSyncState; // local | pending | synced | cloud
  final String? photoServerAt; // সার্ভারে ছবি ওঠার সময়
  final String? photoBy; // কে তুলেছেন (সার্ভারের users.id)

  const TeacherInfo({
    required this.className,
    required this.forik,
    required this.nameBn,
    required this.nameEn,
    required this.mobile,
    this.photoPath,
    this.photoServerPath,
    this.photoSha256,
    this.photoSyncState = 'local',
    this.photoServerAt,
    this.photoBy,
  });

  /// ডিসপ্লে-বান্ধব নাম — বাংলা প্রাধান্য, না থাকলে ইংরেজি।
  String get displayName => nameBn.isNotEmpty ? nameBn : nameEn;

  /// এই ফোনে ছবি আছে কি না।
  bool get hasLocalPhoto => (photoPath ?? '').isNotEmpty;

  /// সার্ভারে ছবি আছে কি না।
  bool get hasServerPhoto => (photoServerPath ?? '').isNotEmpty;

  /// ফোনে নতুন ছবি তোলা হয়েছে, সার্ভারে যাবে (আপলোড-অপেক্ষমাণ)।
  bool get isPhotoPending => photoSyncState == 'pending';

  /// সার্ভারে ছবি আছে কিন্তু এই ফোনে নেই (বা অন্য ফোনে নতুন ছবি) — বাটন দেখায়।
  bool get needsPhotoDownload =>
      photoSyncState == 'cloud' && hasServerPhoto;

  /// নাম/মোবাইল বদলানোর কপি — ছবি-ক্ষেত্র অক্ষত থাকে (ছবি হারানো ঠেকাতে)।
  TeacherInfo copyWith({
    String? nameBn,
    String? nameEn,
    String? mobile,
  }) =>
      TeacherInfo(
        className: className,
        forik: forik,
        nameBn: nameBn ?? this.nameBn,
        nameEn: nameEn ?? this.nameEn,
        mobile: mobile ?? this.mobile,
        photoPath: photoPath,
        photoServerPath: photoServerPath,
        photoSha256: photoSha256,
        photoSyncState: photoSyncState,
        photoServerAt: photoServerAt,
        photoBy: photoBy,
      );

  /// DB-র `teachers` টেবিল স্কিমা (class_name + forik = natural key)।
  ///
  /// ⚠️ ইচ্ছাকৃতভাবে **শুধু নাম/মোবাইল** — `photo_*` কলাম এখানে নেই, যাতে
  /// seed/insert/replace কখনো ক্যামেরায় তোলা ছবির পথ মুছে না ফেলে।
  Map<String, dynamic> toMap() => {
        'class_name': className,
        'forik': forik,
        'name_bn': nameBn,
        'name_en': nameEn,
        'mobile': mobile,
      };

  factory TeacherInfo.fromMap(Map<String, dynamic> m) => TeacherInfo(
        className: (m['class_name'] as String?) ?? '',
        forik: (m['forik'] as String?) ?? '',
        nameBn: (m['name_bn'] as String?) ?? '',
        nameEn: (m['name_en'] as String?) ?? '',
        mobile: (m['mobile'] as String?) ?? '',
        photoPath: m['photo_path'] as String?,
        photoServerPath: m['photo_server_path'] as String?,
        photoSha256: m['photo_sha256'] as String?,
        photoSyncState: (m['photo_sync_state'] as String?) ?? 'local',
        photoServerAt: m['photo_server_at'] as String?,
        photoBy: m['photo_by'] as String?,
      );
}
