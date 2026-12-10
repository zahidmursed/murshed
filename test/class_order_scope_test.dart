/// ক্লাস-ক্রম ও ফরিকের প্রাকৃতিক ক্রম — অ্যাপ-পাশের গেট।
///
/// সার্ভারে `tool/class-order-check.php` (C1–C8) ঠিক এই শ্রেণির বাগ ধরে:
/// ক্লাসের নামের বর্ণানুক্রমে সাজালে "আদব" সবার আগে আর "ইফতা" (সবচেয়ে
/// নিচু লেভেল) তার পরে চলে আসে — মাদ্রাসার প্রকৃত শিক্ষা-ক্রম উল্টে যায়।
/// এখানে অ্যাপের সেই একই নিয়মগুলো লক করা হয়েছে।
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/student.dart';
import 'package:jamiatussunnah_apps/utils/class_scope.dart';

Student st(String cls, String forik, {String level = ''}) => Student(
      dakhila: '1',
      stuName: 'ছাত্র',
      className: cls,
      forikNo: forik,
      fatherName: 'পিতা',
      dakhilaYear: '২০২৬',
      classLevel: level,
    );

void main() {
  group('compareForikNatural', () {
    test('সংখ্যা-ফরিক প্রাকৃতিক ক্রমে (১, ২, …, ১০) — বর্ণানুক্রমে নয়', () {
      final list = ['10', '2', '1', '11', '3']..sort(compareForikNatural);
      expect(list, ['1', '2', '3', '10', '11']);
    });

    test('স্ট্রিং sort দিলে ভুল হতো — সেটাই এড়ানো হচ্ছে', () {
      final wrong = ['10', '2', '1']..sort();
      expect(wrong, ['1', '10', '2']);        // পুরনো বাগ
      final right = ['10', '2', '1']..sort(compareForikNatural);
      expect(right, ['1', '2', '10']);        // নতুন নিয়ম
    });

    test('সংখ্যা আগে, তারপর অ-সংখ্যা (বর্ণানুক্রমে)', () {
      final list = ['ক', '2', 'খ', '1']..sort(compareForikNatural);
      expect(list, ['1', '2', 'ক', 'খ']);
    });

    test('খালি ও অ-সংখ্যা মিশে গেলেও ক্রম ভাঙে না', () {
      final list = ['', '3', 'ক', '1']..sort(compareForikNatural);
      expect(list.first, '1');
      expect(list.last, 'ক');
    });
  });

  group('orderedClassesFromProvider', () {
    test('প্রোভাইডারের ক্রমই অটুট থাকে — আবার সাজায় না', () {
      // প্রোভাইডার লেভেল-ক্রমে দিয়েছে (ইফতা লেভেল ২, আদব লেভেল ৫)
      final provider = ['ইফতা', 'আদব'];
      final students = [st('আদব', '1'), st('ইফতা', '1')];
      // বর্ণানুক্রমে সাজালে ['আদব', 'ইফতা'] হতো — সেটা হওয়া যাবে না
      expect(orderedClassesFromProvider(provider, students), ['ইফতা', 'আদব']);
    });

    test('প্রোভাইডারে না-থাকা ক্লাস শেষে যোগ হয়, ক্রম নষ্ট হয় না', () {
      final provider = ['ইফতা', 'আদব'];
      final students = [st('আদব', '1'), st('ইফতা', '1'), st('নতুন ক্লাস', '1')];
      expect(orderedClassesFromProvider(provider, students),
          ['ইফতা', 'আদব', 'নতুন ক্লাস']);
    });

    test('ডুপ্লিকেট ও খালি নাম বাদ পড়ে', () {
      final provider = ['ইফতা', '', 'ইফতা', '  '];
      final students = [st('ইফতা', '1'), st('', '1')];
      expect(orderedClassesFromProvider(provider, students), ['ইফতা']);
    });
  });

  group('sortedClasses', () {
    test('class_level ছোট আগে — নামের বর্ণানুক্রমে নয়', () {
      final all = [
        st('উচ্চ স্তর', '1', level: '20'),
        st('নিম্ন স্তর', '1', level: '8'),
        st('মধ্য স্তর', '1', level: '10'),
      ];
      expect(sortedClasses(all), ['নিম্ন স্তর', 'মধ্য স্তর', 'উচ্চ স্তর']);
    });

    test('একই লেভেলে নাম দিয়ে টাই ব্রেক হয়', () {
      final all = [
        st('খ', '1', level: '5'),
        st('ক', '1', level: '5'),
      ];
      expect(sortedClasses(all), ['ক', 'খ']);
    });
  });

  group('foriksForClass', () {
    test('ক্লাস বাছলে শুধু সেই ক্লাসের ফরিক, সংখ্যা-ক্রমে', () {
      final all = [
        st('ইফতা', '10'),
        st('ইফতা', '2'),
        st('আদব', '1'),
      ];
      expect(foriksForClass(all, 'ইফতা'), ['2', '10']);
    });

    test('ক্লাস খালি হলে সব ফরিক, সংখ্যা-ক্রমে', () {
      final all = [
        st('ইফতা', '10'),
        st('আদব', '2'),
      ];
      expect(foriksForClass(all, ''), ['2', '10']);
    });
  });
}
