import 'package:flutter/material.dart';

import '../models/document.dart';
import '../screens/batch_scan_screen.dart';

/// ব্যাচ-স্ক্যানের ধরন (জন্মসনদ/নিবন্ধন ফরম) বেছে স্ক্রিন খোলে।
///
/// আগে এই ডায়ালগ শুধু `list_screen.dart`-এ ছিল; এখন হোম-মেনু থেকেও
/// ডাকা যায়, তাই এক জায়গায় রাখা হয়েছে।
Future<void> launchBatchScan(BuildContext context) async {
  final type = await showDialog<DocType>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('ব্যাচ ডকুমেন্ট স্ক্যান'),
      content: const Text(
          'কোন ধরনের ডকুমেন্ট স্ক্যান করবেন?\n'
          'লিস্টে শুধু যাদের এই ডকুমেন্ট এখনো নেই তারাই দেখাবে।'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('বাতিল'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, DocType.BIRTH),
          child: const Text('জন্মসনদ'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, DocType.FORM),
          child: const Text('নিবন্ধন ফরম'),
        ),
      ],
    ),
  );
  if (type == null || !context.mounted) return;
  await Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => BatchScanScreen(type: type)),
  );
}
