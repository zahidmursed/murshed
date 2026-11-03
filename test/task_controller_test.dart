/// **S6 — দীর্ঘ কাজের ক্যানসেল-নিয়ন্ত্রণ** (`TaskController` + প্রগ্রেস-ডায়ালগ)।
///
/// ⚠️ মূল নিরাপত্তা-নিয়ম এখানেই বাঁধা: **ট্রানজ্যাকশন শুরুর আগে ক্যানসেল, পরে নয়**
/// (`committing()`-এর পরে `cancel()` আর কাজ করে না) — আধা-লেখা ডেটা কখনো নয়।
library;

import 'package:jamiatussunnah_apps/utils/task_controller.dart';
import 'package:jamiatussunnah_apps/widgets/task_progress_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TaskController', () {
    test('শুরু → প্রগ্রেস → শেষ (হিসাব ও কাউন্টার ঠিক)', () {
      final t = TaskController();
      expect(t.state, TaskState.idle);
      expect(t.isBusy, isFalse);
      expect(t.isFinished, isFalse);

      t.start(label: 'ইমপোর্ট হচ্ছে', total: 10);
      expect(t.state, TaskState.running);
      expect(t.isBusy, isTrue);
      expect(t.fraction, 0.0);

      for (var i = 0; i < 3; i++) {
        t.tick();
      }
      expect(t.done, 3);
      expect(t.counter, '3/10');
      expect(t.fraction, closeTo(0.3, 1e-9));

      t.finish(message: 'সম্পন্ন');
      expect(t.state, TaskState.done);
      expect(t.isFinished, isTrue);
      expect(t.message, 'সম্পন্ন');
    });

    test('checkpoint(): বাতিল চাওয়ার পরের ধাপ আর চলে না', () {
      final t = TaskController()..start(total: 5);
      var steps = 0;
      expect(
        () {
          for (var i = 0; i < 5; i++) {
            t.checkpoint();
            steps++;
            if (i == 2) t.cancel();
          }
        },
        throwsA(isA<TaskCancelled>()),
      );
      expect(steps, 3, reason: 'বাতিলের পরের ধাপগুলো চলা উচিত নয়');
      expect(t.cancelRequested, isTrue);
      t.cancelled();
      expect(t.state, TaskState.cancelled);
      expect(t.isFinished, isTrue);
    });

    test('committing()-এর পরে cancel() কিছুই করে না (আধা-লেখা প্রতিরোধ)', () {
      final t = TaskController()..start(total: 5);
      t.committing(label: 'সেভ হচ্ছে');
      expect(t.isCommitting, isTrue);
      t.cancel();
      expect(t.cancelRequested, isFalse,
          reason: 'ট্রানজ্যাকশন শুরু হলে বাতিল নিষিদ্ধ');
      expect(t.checkpoint, returnsNormally);
    });

    test('start() আবার ডাকলে আগের বাতিল-অনুরোধ ও হিসাব মুছে যায়', () {
      final t = TaskController()..start(total: 4);
      t.cancel();
      t.progress(2);
      t.start(label: 'দ্বিতীয় কাজ', total: 7);
      expect(t.cancelRequested, isFalse);
      expect(t.done, 0);
      expect(t.total, 7);
      expect(t.label, 'দ্বিতীয় কাজ');
    });

    test('মোট অজানা থাকলে fraction null (indeterminate) ও কাউন্টার খালি', () {
      final t = TaskController()..start(label: 'খোঁজা হচ্ছে');
      expect(t.fraction, isNull);
      expect(t.counter, '');
      t.setTotal(8);
      t.progress(2);
      expect(t.fraction, closeTo(0.25, 1e-9));
      expect(t.counter, '2/8');
    });
  });

  group('TaskProgressDialog (UI)', () {
    testWidgets('চলাকালীন "বাতিল" চাপা যায়; চাপলে "শেষ হতে দিন..." দেখায়',
        (tester) async {
      final task = TaskController()..start(label: 'ফাইল খোঁজা হচ্ছে', total: 10);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: TaskProgressDialog(task: task)),
      ));

      expect(find.text('ফাইল খোঁজা হচ্ছে'), findsOneWidget);
      expect(find.text('বাতিল'), findsOneWidget);
      expect(find.text('10'), findsNothing); // কাউন্টার এখনো '0/10'

      await tester.tap(find.text('বাতিল'));
      await tester.pump();

      expect(task.cancelRequested, isTrue);
      expect(find.text('শেষ হতে দিন...'), findsOneWidget);
    });

    testWidgets('ডেটা-লেখার ধাপে (committing) বাটন নিষ্ক্রিয়', (tester) async {
      final task = TaskController()..start(label: 'সেভ হচ্ছে');
      task.committing();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: TaskProgressDialog(task: task)),
      ));

      final btn = tester.widget<TextButton>(find.byType(TextButton));
      expect(btn.onPressed, isNull, reason: 'committing-এ বাতিল বন্ধ থাকা উচিত');
      expect(find.text('শেষ হতে দিন...'), findsOneWidget);
    });
  });
}
