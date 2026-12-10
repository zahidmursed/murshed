import 'dart:io';

import 'package:flutter/material.dart';

import '../models/document.dart';

/// শিক্ষার্থীর **আইডি কার্ড** (প্রিন্ট-বান্ধব প্রিন্ট-ভিউ)।
///
/// CR80 কার্ড-অনুপাত (৮৫.৬ × ৫৪ মিমি) — ৩৬০×২২৭ লজিক্যাল পিক্সেলে আঁকা হয়,
/// তারপর `WidgetCapture` + `IdCardPdf` দিয়ে প্রকৃত-মাপে PDF-এ বসানো হয়।
/// pdf প্যাকেজের বাংলা-শেপিং সীমাবদ্ধতা এড়াতে আগে Flutter নিজে রেন্ডার করে।
class IdCardPrintView extends StatelessWidget {
  static const double cardWidth = 360;
  static const double cardHeight = 227;

  final StudentWithDocs swd;
  final String institutionName;
  final String? institutionLogoPath;

  const IdCardPrintView({
    super.key,
    required this.swd,
    required this.institutionName,
    this.institutionLogoPath,
  });

  /// PHOTO ডকুমেন্টের ছবি না থাকলে legacy `imagePath`-এ ফলব্যাক।
  static String? photoPathOf(StudentWithDocs swd) {
    final fromDoc = swd.docs[DocType.PHOTO]?.filePath;
    if (fromDoc != null && File(fromDoc).existsSync()) return fromDoc;
    final legacy = swd.student.imagePath;
    if (legacy != null && File(legacy).existsSync()) return legacy;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final s = swd.student;
    final photo = photoPathOf(swd);
    final logo = institutionLogoPath;
    final hasLogo = logo != null && File(logo).existsSync();
    const teal = Color(0xFF00695C);
    const tealDark = Color(0xFF004D40);

    return SizedBox(
      width: cardWidth,
      height: cardHeight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: teal, width: 1.5),
          borderRadius: BorderRadius.circular(10),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8.5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ---- শিরোনাম: প্রতিষ্ঠান / কার্ডের ধরণ ----
              Container(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 5),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [teal, tealDark],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: Row(
                  children: [
                    if (hasLogo)
                      Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Image.file(File(logo),
                            width: 26, height: 26, fit: BoxFit.contain),
                      ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            institutionName.trim().isEmpty
                                ? 'জামিয়াতুস সুন্নাহ'
                                : institutionName.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.bold,
                              height: 1.15,
                            ),
                          ),
                          const SizedBox(height: 1),
                          const Text(
                            'শিক্ষার্থী পরিচয়পত্র  ·  STUDENT ID CARD',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Color(0xFFB2DFDB),
                              fontSize: 8,
                              letterSpacing: 0.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.school, color: Colors.white70, size: 20),
                  ],
                ),
              ),
              // ---- মূল অংশ: ছবি + তথ্য ----
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 66,
                        height: 86,
                        decoration: BoxDecoration(
                          color: const Color(0xFFECEFF1),
                          border: Border.all(color: teal, width: 1.2),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: photo != null
                              ? Image.file(File(photo),
                                  fit: BoxFit.cover,
                                  cacheWidth: 400,
                                  errorBuilder: (_, __, ___) => _noPhoto())
                              : _noPhoto(),
                        ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (s.stuNameAr.trim().isNotEmpty)
                              Directionality(
                                textDirection: TextDirection.rtl,
                                child: Text(
                                  s.stuNameAr.trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 10.5, height: 1.2),
                                ),
                              ),
                            Text(
                              s.stuName.trim().isEmpty ? '—' : s.stuName.trim(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                height: 1.2,
                              ),
                            ),
                            if (s.stuNameEn.trim().isNotEmpty)
                              Text(
                                s.stuNameEn.trim(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 8.5,
                                  color: Color(0xFF546E7A),
                                  height: 1.15,
                                ),
                              ),
                            const SizedBox(height: 4),
                            _kv('দাখিলা', s.dakhila, teal),
                            _kv('শ্রেণি',
                                '${s.className}'
                                '${s.classLevel.isEmpty ? '' : ' (লেভেল ${s.classLevel})'}'
                                '${s.forikNo.isEmpty ? '' : ' · ফরিক ${s.forikNo}'}',
                                teal),
                            _kv('পিতা',
                                s.fatherNameEn.trim().isNotEmpty
                                    ? s.fatherNameEn.trim()
                                    : s.fatherName,
                                teal,
                                maxLines: 1),
                            if (s.guardianMobile.trim().isNotEmpty)
                              _kv('মোবাইল', s.guardianMobile.trim(), teal),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // ---- পাদ: শিক্ষাবর্ষ + স্বাক্ষর ----
              Container(
                height: 23,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: const BoxDecoration(
                  color: Color(0xFFE0F2F1),
                  border: Border(top: BorderSide(color: Color(0xFF80CBC4))),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        [
                          if (s.dakhilaYear.trim().isNotEmpty)
                            'শিক্ষাবর্ষ: ${s.dakhilaYear.trim()}',
                          if (s.birthDate.trim().isNotEmpty)
                            'জন্ম: ${s.birthDate.trim()}',
                        ].join('  ·  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 8, color: Color(0xFF37474F)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text('প্রধান শিক্ষক',
                        style: TextStyle(
                            fontSize: 8, color: Color(0xFF37474F))),
                    const SizedBox(width: 6),
                    Container(
                      width: 54,
                      height: 1,
                      color: const Color(0xFF78909C),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Widget _noPhoto() => const Center(
        child: Icon(Icons.person, color: Color(0xFF90A4AE), size: 36),
      );

  Widget _kv(String label, String value, Color color, {int maxLines = 1}) {
    final v = value.trim().isEmpty ? '—' : value.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 1.4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 42,
            child: Text(label,
                style: TextStyle(
                    fontSize: 8.5, color: color, fontWeight: FontWeight.w600)),
          ),
          Expanded(
            child: Text(
              v,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 9, height: 1.15),
            ),
          ),
        ],
      ),
    );
  }
}
