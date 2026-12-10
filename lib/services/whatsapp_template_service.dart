// lib/services/whatsapp_template_service.dart
import '../models/student.dart';

/// হোয়াটসঅ্যাপে অভিভাবকদের পাঠানোর জন্য নোটিশ টেমপ্লেটের ধরণ
enum WhatsAppNoticeType {
  absence, // অনুপস্থিতি নোটিশ
  examResult, // পরীক্ষার ফলাফল নোটিশ
  docMissing, // প্রয়োজনীয় কাগজ/ছবি বাকি নোটিশ
  officeCall, // জরুরি যোগাযোগ / তলব
  custom, // কাস্টম / সাধারণ বার্তা
}

class WhatsAppNoticeTemplate {
  final WhatsAppNoticeType type;
  final String title;
  final String description;

  const WhatsAppNoticeTemplate({
    required this.type,
    required this.title,
    required this.description,
  });

  /// শিক্ষার্থীর তথ্য অনুযায়ী স্বয়ংক্রিয় বার্তা প্রস্তুত করে
  ///
  /// [dateLabel] — হাজিরার নির্দিষ্ট দিন (যেমন `১৬ নভেম্বর ২০২৬`)। না-দিলে
  /// পুরোনো «আজ» লেখাই থাকে, তাই বাল্ক-নোটিশ-স্ক্রিনের আচরণ অপরিবর্তিত।
  String buildMessage({
    required Student student,
    String? institutionName,
    String? teacherName,
    String? teacherMobile,
    int? missingDocsCount,
    String? dateLabel,
  }) {
    final inst = institutionName != null && institutionName.trim().isNotEmpty
        ? institutionName.trim()
        : 'মাদ্রাসা কর্তৃপক্ষ';
    final sName = student.stuName.trim();
    final dakhila = student.dakhila.trim();
    final cName = student.className.trim();
    final forik = student.forikNo.trim();

    final teacherInfo = teacherName != null && teacherName.trim().isNotEmpty
        ? '\nদায়িত্বপ্রাপ্ত শিক্ষক: $teacherName${teacherMobile != null && teacherMobile.trim().isNotEmpty ? " ($teacherMobile)" : ""}'
        : '';

    switch (type) {
      case WhatsAppNoticeType.absence:
        final when = dateLabel == null || dateLabel.trim().isEmpty
            ? 'আজ'
            : '${dateLabel.trim()}-এ';
        return 'আসসালামু আলাইকুম ওয়ারাহমাতুল্লাহ,\n\n'
            'সম্মানিত অভিভাবক, আপনার সন্তান $sName (দাখিলা: $dakhila, শ্রেণি: $cName, ফরিক: $forik) $when মাদ্রাসায় উপস্থিত হয়নি।\n'
            'অনুপস্থিতির কারণ জানালে বা মাদ্রাসায় যোগাযোগ করলে কৃতজ্ঞ থাকব।\n'
            '$teacherInfo\n\n'
            'বিনীত,\n$inst';

      case WhatsAppNoticeType.examResult:
        final buf = StringBuffer()
          ..writeln('আসসালামু আলাইকুম ওয়ারাহমাতুল্লাহ,\n')
          ..writeln('সম্মানিত অভিভাবক, আপনার সন্তান $sName-এর (দাখিলা: $dakhila, শ্রেণি: $cName) পরীক্ষার ফলাফলের বিবরণ:')
          ..writeln('━━━━━━━━━━━━━━━━━');
        if (student.avgMonth.trim().isNotEmpty) {
          buf.writeln('• মাসিক পরীক্ষা: ${student.avgMonth.trim()}');
        }
        if (student.avg1st.trim().isNotEmpty) {
          buf.writeln('• ১ম সাময়িক: ${student.avg1st.trim()}');
        }
        if (student.avg2nd.trim().isNotEmpty) {
          buf.writeln('• ২য় সাময়িক: ${student.avg2nd.trim()}');
        }
        if (student.avgFinal.trim().isNotEmpty) {
          buf.writeln('• বার্ষিক/চূড়ান্ত: ${student.avgFinal.trim()}');
        }
        if (student.avgMonth.trim().isEmpty &&
            student.avg1st.trim().isEmpty &&
            student.avg2nd.trim().isEmpty &&
            student.avgFinal.trim().isEmpty) {
          buf.writeln('• ফলাফল প্রক্রিয়াধীন রয়েছে।');
        }
        buf.writeln('━━━━━━━━━━━━━━━━━');
        buf.writeln('সন্তানের সার্বিক শিক্ষার অগ্রগতিতে সার্বক্ষণিক যত্নবান হওয়ার অনুরোধ রইল।');
        if (teacherInfo.isNotEmpty) buf.writeln(teacherInfo);
        buf.writeln('\nবিনীত,\n$inst');
        return buf.toString();

      case WhatsAppNoticeType.docMissing:
        return 'আসসালামু আলাইকুম ওয়ারাহমাতুল্লাহ,\n\n'
            'সম্মানিত অভিভাবক, আপনার সন্তান $sName-এর (দাখিলা: $dakhila, শ্রেণি: $cName) ভর্তি ও রেকর্ড হালনাগাদের প্রয়োজনীয় কাগজপত্র (পাসপোর্ট ছবি / জন্মনিবন্ধন / ভর্তি ফরম) এখনো জমা হয়নি।\n'
            'অতিদ্রুত মাদ্রাসার অফিসে প্রয়োজনীয় কাগজপত্র জমা দেওয়ার জন্য বিশেষ অনুরোধ করা হচ্ছে।\n'
            '$teacherInfo\n\n'
            'বিনীত,\n$inst';

      case WhatsAppNoticeType.officeCall:
        return 'আসসালামু আলাইকুম ওয়ারাহমাতুল্লাহ,\n\n'
            'সম্মানিত অভিভাবক, আপনার সন্তান $sName-এর (দাখিলা: $dakhila, শ্রেণি: $cName) বিষয়ে জরুরি প্রয়োজনে অবিলম্বে মাদ্রাসার অফিসে দেখা করার / যোগাযোগের জন্য অনুরোধ করা হচ্ছে।\n'
            '$teacherInfo\n\n'
            'বিনীত,\n$inst';

      case WhatsAppNoticeType.custom:
        return 'আসসালামু আলাইকুম ওয়ারাহমাতুল্লাহ,\n\n'
            'সম্মানিত অভিভাবক, আপনার সন্তান: $sName, দাখিলা: $dakhila, শ্রেণি: $cName, ফরিক: $forik।\n'
            '$teacherInfo\n\n'
            'বিনীত,\n$inst';
    }
  }

  static const List<WhatsAppNoticeTemplate> defaults = [
    WhatsAppNoticeTemplate(
      type: WhatsAppNoticeType.absence,
      title: 'অনুপস্থিতি নোটিশ',
      description: 'আজ ক্লাসে উপস্থিত না থাকার বিষয়ে জানানো',
    ),
    WhatsAppNoticeTemplate(
      type: WhatsAppNoticeType.examResult,
      title: 'পরীক্ষার ফলাফল নোটিশ',
      description: 'মাসিক ও সাময়িক পরীক্ষার গড় নম্বর জানানো',
    ),
    WhatsAppNoticeTemplate(
      type: WhatsAppNoticeType.docMissing,
      title: 'কাগজপত্র / ছবি তাগাদা',
      description: 'অসম্পূর্ণ কাগজপত্র দ্রুত জমা দেওয়ার অনুরোধ',
    ),
    WhatsAppNoticeTemplate(
      type: WhatsAppNoticeType.officeCall,
      title: 'জরুরি যোগাযোগ / তলব',
      description: 'জরুরি প্রয়োজনে মাদ্রাসার অফিসে সাক্ষাতের অনুরোধ',
    ),
    WhatsAppNoticeTemplate(
      type: WhatsAppNoticeType.custom,
      title: 'সাধারণ বার্তা',
      description: 'শিক্ষার্থীর তথ্য সহ সাধারণ কুশল বিনিময়',
    ),
  ];
}
