import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/feedback_models.dart';
import 'package:jamiatussunnah_apps/models/routine_models.dart';
import 'package:jamiatussunnah_apps/providers/student_provider.dart';
import 'package:jamiatussunnah_apps/screens/class_routine_screen.dart';
import 'package:jamiatussunnah_apps/screens/feedback_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    SharedPreferences.setMockInitialValues({
      'my_feedback_codes': ['FB-202611-0001', 'FB-202611-0002'],
    });
  });

  group('মডেল টেস্ট: অভিযোগ ও পরামর্শ', () {
    test('FeedbackItem fromJson পার্সিং সঠিকভাবে কাজ করে', () {
      final json = {
        'id': 101,
        'tracking_code': 'FB-202611-ABCD',
        'type': 'complaint',
        'category': 'mess',
        'is_anonymous': 1,
        'title': 'খাবারের মান সংক্রান্ত',
        'description': 'আজকে রাতের খাবার ভালো ছিল না।',
        'user_name': 'গোপনীয়',
        'status': 'pending',
        'admin_note': '',
        'created_at': '2026-11-17 20:00:00',
      };

      final item = FeedbackItem.fromJson(json);
      expect(item.id, 101);
      expect(item.trackingCode, 'FB-202611-ABCD');
      expect(item.type, FeedbackType.complaint);
      expect(item.category, FeedbackCategory.mess);
      expect(item.isAnonymous, isTrue);
      expect(item.title, 'খাবারের মান সংক্রান্ত');
      expect(item.status, FeedbackStatus.pending);
    });

    test('FeedbackType ও FeedbackCategory এনাম যাচাই', () {
      expect(FeedbackType.fromCode('suggestion'), FeedbackType.suggestion);
      expect(FeedbackType.fromCode('complaint'), FeedbackType.complaint);
      expect(FeedbackType.fromCode('unknown'), FeedbackType.complaint);

      expect(FeedbackCategory.fromCode('academic'), FeedbackCategory.academic);
      expect(
          FeedbackCategory.fromCode('discipline'), FeedbackCategory.discipline);
      expect(FeedbackCategory.fromCode('other'), FeedbackCategory.general);
    });
  });

  group('মডেল টেস্ট: ক্লাসের সময়-সূচী', () {
    test('RoutinePeriod ও ClassRoutineItem fromJson পার্সিং', () {
      final periodJson = {
        'id': 1,
        'period_no': 1,
        'period_name': '১ম ঘণ্টা',
        'start_time': '০৮:০০',
        'end_time': '০৮:৪৫',
        'is_break': 0,
        'sort_order': 1,
      };
      final p = RoutinePeriod.fromJson(periodJson);
      expect(p.periodName, '১ম ঘণ্টা');
      expect(p.isBreak, isFalse);

      final routineJson = {
        'id': 50,
        'day_of_week': 'sat',
        'class_name': 'মিযান',
        'forik_no': '১',
        'period_id': 1,
        'period_name': '১ম ঘণ্টা',
        'start_time': '০৮:০০',
        'end_time': '০৮:৪৫',
        'is_break': 0,
        'subject_name': 'মীযানুস সরফ',
        'teacher_name': 'মাওলানা আহমাদ',
        'teacher_phone': '01711111111',
        'room_no': '১০১',
        'note': 'প্রথম পিরিয়ড',
      };
      final r = ClassRoutineItem.fromJson(routineJson);
      expect(r.dayName, 'শনিবার');
      expect(r.subjectName, 'মীযানুস সরফ');
      expect(r.teacherName, 'মাওলানা আহমাদ');
    });

    test('class_routine_time টেবিল ফরম্যাট অনুযায়ী RoutinePeriod পার্সিং', () {
      final crtJson = {
        'id': 10,
        'routine_time_start': '09:00:00',
        'routine_time_end': '09:45:00',
        'routine_bell': '১ম ঘণ্টা',
        'sl': 1,
        'admissionyear': 2027,
        'madrasa_code': 1,
        'gender': 0,
      };
      final p = RoutinePeriod.fromJson(crtJson);
      expect(p.id, 10);
      expect(p.displayName, '১ম ঘণ্টা');
      expect(p.routineBell, '১ম ঘণ্টা');
      expect(p.sl, 1);
      expect(p.displayStartTime, '09:00 AM');
      expect(p.displayEndTime, '09:45 AM');
      expect(p.admissionYear, 2027);

      // ১২ ঘণ্টা AM/PM ফরম্যাট যাচাই (বিকেলের পিরিয়ড)
      final pmJson = {
        'id': 15,
        'routine_time_start': '14:15:00',
        'routine_time_end': '15:00:00',
        'routine_bell': '৬ষ্ঠ ঘণ্টা',
        'sl': 6,
      };
      final pmPeriod = RoutinePeriod.fromJson(pmJson);
      expect(pmPeriod.displayStartTime, '02:15 PM');
      expect(pmPeriod.displayEndTime, '03:00 PM');
    });
  });

  group('UI টেস্ট: স্ক্রিনসমূহ', () {
    testWidgets('FeedbackScreen রেন্ডার হয় ও ট্যাব বদলানো যায়',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: FeedbackScreen()),
      );
      await tester.pumpAndSettle();

      expect(find.text('অভিযোগ ও পরামর্শ'), findsOneWidget);
      expect(find.text('মতামত দিন'), findsOneWidget);
      expect(find.text('আমার আবেদনসমূহ'), findsOneWidget);

      // ফাঁকা সাবমিট করলে ভ্যালিডেশন
      await tester.tap(find.text('জমা দিন'));
      await tester.pumpAndSettle();
      expect(find.text('বিষয় বা শিরোনাম লিখুন'), findsOneWidget);

      // দ্বিতীয় ট্যাবে সুইচ
      await tester.tap(find.text('আমার আবেদনসমূহ'));
      await tester.pumpAndSettle();
      expect(find.text('খুঁজুন'), findsOneWidget);
    });

    testWidgets('ClassRoutineScreen রেন্ডার হয় ও শ্রেণি নির্বাচন করা যায়',
        (tester) async {
      final sp = StudentProvider();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: sp),
          ],
          child: const MaterialApp(home: ClassRoutineScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ক্লাসের সময়-সূচী'), findsOneWidget);
      expect(find.text('শ্রেণিভিত্তিক রুটিন'), findsOneWidget);

      // উস্তাদভিত্তিক ট্যাবে সুইচ
      await tester.tap(find.text('উস্তাদভিত্তিক রুটিন'));
      await tester.pumpAndSettle();
      expect(find.text('শ্রেণিভিত্তিক রুটিন'), findsWidgets);
      expect(find.text('উস্তাদভিত্তিক রুটিন'), findsWidgets);
    });
  });
}
