import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jamiatussunnah_apps/utils/solar_times.dart';
import 'package:jamiatussunnah_apps/widgets/app_bar_clock.dart';
import 'package:jamiatussunnah_apps/widgets/solar_clock_panel.dart';

void main() {
  group('সূর্যোদয়/সূর্যাস্ত (মাদারীপুর)', () {
    test('১৫ নভেম্বর ২০২৬-এর সময় বাংলা ঘড়িতে যুক্তিসঙ্গত', () {
      final bd = DateTime.utc(2026, 11, 15, 12); // BD 15 Nov 18:00
      final sr = bdWallClock(sunriseUtcOn(bd)!);
      final ss = bdWallClock(sunsetUtcOn(bd)!);

      expect(formatBanglaTime(sr), '৬:১৩ AM');
      expect(formatBanglaTime(ss), '৫:১৫ PM');
      // নিরাপত্তা-বলয়: হিসাব বদলালেও ভোর/সন্ধ্যার বাইরে যাবে না
      expect(sr.hour, inInclusiveRange(5, 7));
      expect(ss.hour, 17);
    });

    test('রাত ৩টায় সামনে সূর্যোদয়, দুপুরে সূর্যাস্ত, রাতে পরদিনের সূর্যোদয়', () {
      // BD 03:00 = আগের দিন 21:00 UTC
      final beforeDawn = nextSolarEvent(DateTime.utc(2026, 11, 14, 21))!;
      expect(beforeDawn.event, SolarEvent.sunrise);

      // BD 16:00 = 10:00 UTC
      final afternoon = nextSolarEvent(DateTime.utc(2026, 11, 15, 10))!;
      expect(afternoon.event, SolarEvent.sunset);

      // BD 22:00 = 16:00 UTC → পরদিন ভোর
      final night = nextSolarEvent(DateTime.utc(2026, 11, 15, 16))!;
      expect(night.event, SolarEvent.sunrise);
      expect(bdWallClock(night.utc).day, 16);
    });
  });

  group('হিজরি তারিখ', () {
    test('১১ মার্চ ২০২৪ = ১ রমজান ১৪৪৫', () {
      final h = hijriFromGregorian(2024, 3, 11);
      expect(h.year, 1445);
      expect(h.month, 9);
      expect(h.day, 1);
    });

    test('১৫ নভেম্বর ২০২৬ = ৪ জমাদিউস সানি ১৪৪৮ (সারণি-ভিত্তিক)', () {
      final h = hijriFromGregorian(2026, 11, 15);
      expect(h.year, 1448);
      expect(h.month, 6);
      expect(h.day, 4);
      expect(formatHijri(h), '৪ জমাদিউস সানি ১৪৪৮ হিজরি');
      expect(formatHijriArabic(h), '٤ جمادى الآخرة ١٤٤٨ هـ');
    });
  });

  group('ফরম্যাট', () {
    test('বাংলা তারিখ, বার, ২৪-ঘণ্টার সময়', () {
      // BD দেয়াল-ঘড়ি: UTC 18:00 + ৬ ঘণ্টা = ১৬ নভেম্বর ০০:০০
      final bd = bdWallClock(DateTime.utc(2026, 11, 15, 18));
      expect(banglaWeekday(bd), 'সোমবার');
      expect(formatBanglaDate(bd), '১৬ নভেম্বর ২০২৬');
      expect(formatBanglaTime(DateTime.utc(2026, 11, 15, 6, 5)), '৬:০৫ AM');
      expect(formatBanglaTime(DateTime.utc(2026, 11, 15, 17, 15)), '৫:১৫ PM');
      expect(formatBanglaTime(DateTime.utc(2026, 11, 15, 0, 0)), '১২:০০ AM');
      expect(formatBanglaTime(DateTime.utc(2026, 11, 15, 12, 0)), '১২:০০ PM');
      expect(bnNum('12:7'), '১২:৭');
    });
  });

  group('SolarClockPanel', () {
    testWidgets('বিকালে শুধু সূর্যাস্ত দেখায় (সূর্যোদয় নয়)', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SolarClockPanel(now: DateTime.utc(2026, 11, 15, 10)), // BD 16:00
        ),
      ));

      expect(find.text('৪:০০ PM'), findsOneWidget);
      expect(find.text('রবিবার'), findsOneWidget);
      expect(find.text('১৫ নভেম্বর ২০২৬'), findsOneWidget);
      expect(find.text('৪ জমাদিউস সানি ১৪৪৮ হিজরি'), findsOneWidget);
      expect(find.text('٤ جمادى الآخرة ١٤٤٨ هـ'), findsOneWidget);
      expect(find.textContaining('সূর্যাস্ত ৫:১৫ PM'), findsOneWidget);
      expect(find.textContaining('সূর্যোদয়'), findsNothing);
    });

    testWidgets('ভোরে শুধু সূর্যোদয় দেখায়', (tester) async {
      await tester.pumpWidget(MaterialApp(
        // BD 05:00 — সূর্যোদয়ের (০৬:১৩) আগে
        home: Scaffold(body: SolarClockPanel(now: DateTime.utc(2026, 11, 14, 23))),
      ));

      expect(find.textContaining('সূর্যোদয় ৬:১৩ AM'), findsOneWidget);
      expect(find.textContaining('সূর্যাস্ত'), findsNothing);
      expect(find.textContaining('আর'), findsWidgets);
    });
    testWidgets('ছোট পর্দায় overflow হয় না', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(8),
            child: SolarClockPanel(now: DateTime.utc(2026, 11, 15, 10)),
          ),
        ),
      ));

      expect(tester.takeException(), isNull);
      expect(find.byType(SolarClockPanel), findsOneWidget);
    });
  });

  group('AppBarClock', () {
    testWidgets('স্থির সময়ে ১২-ঘণ্টা + নিচে বার ও বাংলা তারিখ', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            leading: AppBarClock(now: DateTime.utc(2026, 11, 15, 7)),
            leadingWidth: 96,
          ),
          body: Center(
            child: AppBarClock(now: DateTime.utc(2026, 11, 15, 16)), // BD 22:00
          ),
        ),
      ));
      expect(find.byType(AppBarClock), findsNWidgets(2));
      expect(find.text('১:০০ PM'), findsOneWidget); // BD 13:00
      expect(find.text('১০:০০ PM'), findsOneWidget); // BD 22:00
      expect(find.text('রবিবার'), findsNWidgets(2));
      expect(find.text('১৫ নভেম্বর ২০২৬'), findsNWidgets(2));
    });

    testWidgets('BD তারিখ-বার মধ্যপ্রাচ্যের সময় অনুযায়ী বদলায়', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            // UTC ১৪ নভেম্বর ২০:০০ = BD ১৫ নভেম্বর ০২:০০
            child: AppBarClock(now: DateTime.utc(2026, 11, 14, 20)),
          ),
        ),
      ));
      expect(find.text('২:০০ AM'), findsOneWidget);
      expect(find.text('রবিবার'), findsOneWidget);
      expect(find.text('১৫ নভেম্বর ২০২৬'), findsOneWidget);
    });

    testWidgets('ছোট হেডার ও বড় ফন্টেও overflow হয় না', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Scaffold(
          appBar: AppBar(
            leading: AppBarClock(now: DateTime.utc(2026, 11, 15, 7)),
            leadingWidth: 96,
          ),
        ),
      ));

      expect(tester.takeException(), isNull);
      expect(find.text('১:০০ PM'), findsOneWidget);
      expect(find.text('১৫ নভেম্বর ২০২৬'), findsOneWidget);
    });
  });
}
