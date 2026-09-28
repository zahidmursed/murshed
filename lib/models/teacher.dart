/// শিক্ষক-তালিকার এন্ট্রি — ক্লাস (ঐচ্ছিক ফরিক) প্রতি দায়িত্বপ্রাপ্ত শিক্ষক বা স্টাফ।
/// উৎস: `assets/Negran_Teacher_Name.xlsx` (Sheet: "Teacher Name") এবং `Teacher_info.xlsx`।
class TeacherInfo {
  final int? uid; // প্রাতিষ্ঠানিক UID (1–440)
  final String className; // নরমালাইজ-করা ক্লাসের নাম বা বিভাগ
  final String forik; // খালি = পুরো ক্লাসের জন্য; অথবা ফরিক নম্বর / স্টাফ আইডি
  final String nameBn; // বাংলা নাম
  final String nameEn; // ইংরেজি নাম
  final String mobile; // শুধু ডিজিট (১০ ডিজিট হলে আগে 0 বসানো)
  final String department; // বিভাগ (যেমন: কিতাব বিভাগ, হিফজ বিভাগ, বাংলা বিভাগ)
  final String designation; // পদবি (যেমন: মুহাদ্দিস, নাযেমে তা’লীমাত, মুহতামিম)

  // --- v16: ক্যামেরায় তোলা ছবি ও সার্ভার-সিঙ্ক ---
  final String? photoPath; // এই ফোনে ছবির পথ
  final String? photoServerPath; // সার্ভারে ছবির পথ
  final String? photoSha256; // আপলোড-ডেডাপ/যাচাইয়ের হিসাব
  final String photoSyncState; // local | pending | synced | cloud
  final String? photoServerAt; // সার্ভারে ছবি ওঠার সময়
  final String? photoBy; // কে তুলেছেন (সার্ভারের users.id)

  const TeacherInfo({
    this.uid,
    required this.className,
    required this.forik,
    required this.nameBn,
    required this.nameEn,
    required this.mobile,
    this.department = '',
    this.designation = '',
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

  /// নাম/মোবাইল/পদবি বদলানোর কপি — ছবি-ক্ষেত্র অক্ষত থাকে (ছবি হারানো ঠেকাতে)।
  TeacherInfo copyWith({
    int? uid,
    String? nameBn,
    String? nameEn,
    String? mobile,
    String? department,
    String? designation,
  }) =>
      TeacherInfo(
        uid: uid ?? this.uid,
        className: className,
        forik: forik,
        nameBn: nameBn ?? this.nameBn,
        nameEn: nameEn ?? this.nameEn,
        mobile: mobile ?? this.mobile,
        department: department ?? this.department,
        designation: designation ?? this.designation,
        photoPath: photoPath,
        photoServerPath: photoServerPath,
        photoSha256: photoSha256,
        photoSyncState: photoSyncState,
        photoServerAt: photoServerAt,
        photoBy: photoBy,
      );

  /// DB-র `teachers` টেবিল স্কিমা (class_name + forik = natural key)।
  ///
  /// ⚠️ ইচ্ছাকৃতভাবে **শুধু পরিচয়/যোগাযোগ/পদবি** — `photo_*` কলাম এখানে নেই, যাতে
  /// seed/insert/replace কখনো ক্যামেরায় তোলা ছবির পথ মুছে না ফেলে।
  Map<String, dynamic> toMap() => {
        'uid': uid,
        'class_name': className,
        'forik': forik,
        'name_bn': nameBn,
        'name_en': nameEn,
        'mobile': mobile,
        'department': department,
        'designation': designation,
      };

  factory TeacherInfo.fromMap(Map<String, dynamic> m) => TeacherInfo(
        uid: m['uid'] is int
            ? m['uid'] as int
            : int.tryParse(m['uid']?.toString() ?? ''),
        className: (m['class_name'] as String?) ?? '',
        forik: (m['forik'] as String?) ?? '',
        nameBn: (m['name_bn'] as String?) ?? '',
        nameEn: (m['name_en'] as String?) ?? '',
        mobile: (m['mobile'] as String?) ?? '',
        department: (m['department'] as String?) ?? '',
        designation: (m['designation'] as String?) ?? '',
        photoPath: m['photo_path'] as String?,
        photoServerPath: m['photo_server_path'] as String?,
        photoSha256: m['photo_sha256'] as String?,
        photoSyncState: (m['photo_sync_state'] as String?) ?? 'local',
        photoServerAt: m['photo_server_at'] as String?,
        photoBy: m['photo_by'] as String?,
      );
}
