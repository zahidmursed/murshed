/// **S6 — প্রগ্রেস-ডায়ালগ + "বাতিল"** (একই জায়গায় সব দীর্ঘ কাজের জন্য)।
///
/// ব্যবহার: কাজের মাঝখানে `task.checkpoint()` রাখুন, আর ভুল-ট্যাপে ব্যবহারকারী
/// "বাতিল" চাপলে `TaskCancelled` ছুটে কাজ থেমে যাবে (আধা-লেখা নয়)।
library;

import 'package:flutter/material.dart';

import '../utils/task_controller.dart';

/// কাজ চলাকালীন প্রগ্রেস-ডায়ালগ — বাইরে চাপলে বন্ধ হয় না, কিন্তু **বাতিল**
/// বাটনটি সবসময় থাকে; ডেটা-লেখার ধাপে বাটনটি নিষ্ক্রিয় হয়ে জানায়
/// "শেষ হতে দিন" (নিয়ম: ট্রানজ্যাকশন শুরুর আগে ক্যানসেল, পরে নয়)।
class TaskProgressDialog extends StatelessWidget {
  const TaskProgressDialog({super.key, required this.task, this.title});

  final TaskController task;

  /// ডায়ালগের শিরোনাম (না দিলে বার্তা দেখানো হয়)।
  final String? title;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false, // দুর্ঘটনায় বন্ধ হবে না
      child: AlertDialog(
        title: Text(title ?? 'একটু অপেক্ষা করুন'),
        content: ListenableBuilder(
          listenable: task,
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(task.label, style: const TextStyle(fontSize: 14)),
              const SizedBox(height: 12),
              LinearProgressIndicator(value: task.fraction),
              if (task.counter.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  task.counter,
                  style: TextStyle(
                      fontSize: 13, color: Colors.grey.shade700),
                ),
              ],
            ],
          ),
        ),
        actions: [
          ListenableBuilder(
            listenable: task,
            builder: (context, _) {
              final canCancel = task.isRunning && !task.cancelRequested;
              final waiting = task.isCommitting || task.cancelRequested;
              return TextButton.icon(
                onPressed: canCancel ? task.cancel : null,
                icon: Icon(waiting ? Icons.hourglass_bottom : Icons.close),
                label: Text(waiting ? 'শেষ হতে দিন...' : 'বাতিল'),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// প্রগ্রেস-ডায়ালগসহ কাজ চালানোর সহায়ক।
///
/// * রিটার্ন: কাজের ফল — **বাতিল হলে `null`**।
/// * আসল ত্রুটি ডায়ালগ বন্ধ করে উপরে ছোঁড়া হয় (কলার নিজের try/catch আগের মতোই)।
class TaskRunner {
  TaskRunner._();

  static Future<T?> run<T>({
    required BuildContext context,
    required TaskController task,
    required Future<T> Function() work,
    String? title,
    bool showCancelNote = true,
  }) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    final messenger = ScaffoldMessenger.of(context);
    var open = true;
    // ignore: unawaited_futures
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => TaskProgressDialog(task: task, title: title),
    ).whenComplete(() => open = false);

    try {
      final result = await work();
      task.finish();
      return result;
    } on TaskCancelled {
      task.cancelled();
      if (showCancelNote && messenger.mounted) {
        final where = task.total > 0 ? ' (${task.done}/${task.total})' : '';
        messenger.showSnackBar(SnackBar(
          content: Text('⏹ বাতিল হয়েছে$where — যা হয়ে গেছে তা সংরক্ষিত আছে'),
        ));
      }
      return null;
    } catch (e) {
      task.fail('$e');
      rethrow;
    } finally {
      if (open) {
        try {
          navigator.pop();
        } catch (_) {
          // ডায়ালগ ইতিমধ্যেই বন্ধ — কিছু করার নেই
        }
      }
    }
  }
}
