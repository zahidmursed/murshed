import 'package:jamiatussunnah_apps/models/student.dart';
import 'package:jamiatussunnah_apps/services/whatsapp_template_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('WhatsAppNoticeTemplate tests', () {
    final student = Student(
      dakhila: '1001',
      stuName: 'আব্দুল্লাহ',
      className: 'মিযান',
      forikNo: '২',
      fatherName: 'মুহাম্মদ আব্দুর রহমান',
      guardianMobile: '01711223344',
      dakhilaYear: '1445',
      avgMonth: '85',
      avg1st: '88',
      avg2nd: '90',
      avgFinal: '92',
    );

    test('builds absence message correctly', () {
      final tmpl = WhatsAppNoticeTemplate.defaults
          .firstWhere((t) => t.type == WhatsAppNoticeType.absence);
      final msg = tmpl.buildMessage(
        student: student,
        institutionName: 'দারুল উলুম মাদ্রাসা',
        teacherName: 'মাওলানা মাহমুদ',
        teacherMobile: '01811223344',
      );

      expect(msg, contains('আব্দুল্লাহ'));
      expect(msg, contains('দাখিলা: 1001'));
      expect(msg, contains('শ্রেণি: মিযান'));
      expect(msg, contains('আজ মাদ্রাসায় উপস্থিত হয়নি'));
      expect(msg, contains('মাওলানা মাহমুদ'));
      expect(msg, contains('দারুল উলুম মাদ্রাসা'));
    });

    test('builds exam result message correctly', () {
      final tmpl = WhatsAppNoticeTemplate.defaults
          .firstWhere((t) => t.type == WhatsAppNoticeType.examResult);
      final msg = tmpl.buildMessage(
        student: student,
        institutionName: 'দারুল উলুম মাদ্রাসা',
      );

      expect(msg, contains('পরীক্ষার ফলাফলের বিবরণ'));
      expect(msg, contains('মাসিক পরীক্ষা: 85'));
      expect(msg, contains('১ম সাময়িক: 88'));
      expect(msg, contains('২য় সাময়িক: 90'));
      expect(msg, contains('বার্ষিক/চূড়ান্ত: 92'));
    });

    test('builds document missing message correctly', () {
      final tmpl = WhatsAppNoticeTemplate.defaults
          .firstWhere((t) => t.type == WhatsAppNoticeType.docMissing);
      final msg = tmpl.buildMessage(student: student);

      expect(msg, contains('প্রয়োজনীয় কাগজপত্র'));
      expect(msg, contains('পাসপোর্ট ছবি / জন্মনিবন্ধন / ভর্তি ফরম'));
    });
  });
}
