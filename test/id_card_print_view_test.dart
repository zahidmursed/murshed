import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/document.dart';
import 'package:jamiatussunnah_apps/models/student.dart';
import 'package:jamiatussunnah_apps/widgets/id_card_print_view.dart';

StudentWithDocs _swd({
  String name = 'মুহাম্মদ আব্দুল্লাহ',
  String nameEn = 'Muhammad Abdullah',
  String nameAr = 'محمد عبد الله',
  String father = 'আব্দুর রহমান',
  String mobile = '01711223344',
  String img = '/no/such/photo.jpg',
}) {
  return StudentWithDocs(
    student: Student(
      dakhila: '1001',
      stuName: name,
      stuNameEn: nameEn,
      stuNameAr: nameAr,
      className: 'মিযান',
      classLevel: '1',
      forikNo: '২',
      fatherName: father,
      guardianMobile: mobile,
      dakhilaYear: '1448',
      birthDate: '01-01-2010',
      imagePath: img,
    ),
    docs: const <DocType, StudentDocument?>{},
  );
}

Widget _wrap(StudentWithDocs swd, {String inst = 'জামিয়াতুস সুন্নাহ মাদ্রাসা'}) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: RepaintBoundary(
          child: IdCardPrintView(swd: swd, institutionName: inst),
        ),
      ),
    ),
  );
}

void main() {
  group('IdCardPrintView', () {
    testWidgets('কার্ডে প্রতিষ্ঠানের নাম, নাম ও দাখিলা দেখায় — overflow নেই',
        (tester) async {
      await tester.pumpWidget(_wrap(_swd()));
      expect(find.text('জামিয়াতুস সুন্নাহ মাদ্রাসা'), findsOneWidget);
      expect(find.text('মুহাম্মদ আব্দুল্লাহ'), findsOneWidget);
      expect(find.text('1001'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final size = tester.getSize(find.byType(IdCardPrintView));
      expect(size.width, IdCardPrintView.cardWidth);
      expect(size.height, IdCardPrintView.cardHeight);
    });

    testWidgets('আরবী নাম RTL-এ দেখায়', (tester) async {
      await tester.pumpWidget(_wrap(_swd()));
      expect(find.text('محمد عبد الله'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ছবি না থাকলে placeholder, overflow নেই', (tester) async {
      await tester.pumpWidget(_wrap(_swd()));
      expect(find.byIcon(Icons.person), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('অতি-দীর্ঘ নাম ellipsis-এ কাটে — লেআউট ভাঙে না', (tester) async {
      final long = 'মুহাম্মদ ' * 12;
      await tester.pumpWidget(_wrap(_swd(
        name: long,
        nameEn: 'Muhammad ' * 10,
        nameAr: 'محمد ' * 10,
      )));
      expect(tester.takeException(), isNull);
    });

    testWidgets('মোবাইল না থাকলে সারি বাদ যায়', (tester) async {
      await tester.pumpWidget(_wrap(_swd(mobile: '')));
      expect(find.text('মোবাইল'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('প্রতিষ্ঠান-নাম খালি হলে ডিফল্ট শিরোনাম', (tester) async {
      await tester.pumpWidget(_wrap(_swd(), inst: ''));
      expect(find.text('জামিয়াতুস সুন্নাহ'), findsOneWidget);
    });
  });
}
