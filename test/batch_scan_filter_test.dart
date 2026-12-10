/// ব্যাচ-স্ক্যানের ক্লাস+ফরিক ফিল্টার (খাঁটি) — তালিকা ও «পরের ছাত্র» একই নিয়ম।
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/student.dart';
import 'package:jamiatussunnah_apps/screens/batch_scan_screen.dart';

Student st(String dakhila, String cls, String forik) => Student(
      dakhila: dakhila,
      stuName: 'ছাত্র $dakhila',
      className: cls,
      forikNo: forik,
      fatherName: 'পিতা',
      dakhilaYear: '২০২৫',
    );

void main() {
  final all = [
    st('১', 'প্রথম', '১'),
    st('২', 'প্রথম', '২'),
    st('৩', 'দ্বিতীয়', '১'),
  ];

  test('ফিল্টার ছাড়া সবার তালিকা অটুট', () {
    expect(filterByClassForik(all), hasLength(3));
  });

  test('শুধু ক্লাস দিলে সেই ক্লাসের সবাই', () {
    final r = filterByClassForik(all, className: 'প্রথম');
    expect(r.map((s) => s.dakhila), ['১', '২']);
  });

  test('ক্লাস+ফরিক একসাথে', () {
    final r = filterByClassForik(all, className: 'প্রথম', forikNo: '২');
    expect(r.map((s) => s.dakhila), ['২']);
  });

  test('মিল না-থাকলে খালি — ভুল ছাত্রে স্ক্যান শুরু হবে না', () {
    expect(filterByClassForik(all, className: 'তৃতীয়'), isEmpty);
  });
}
