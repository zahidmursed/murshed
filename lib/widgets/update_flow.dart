import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/sync_models.dart';
import '../services/sync_api.dart';
import '../services/sync_service.dart';

/// পুরো ইন-অ্যাপ আপডেট-ফ্লো: যাচাই → নিশ্চিতকরণ → ডাউনলোড (প্রগ্রেস) → ইনস্টল।
///
/// দুই জায়গা থেকে ডাকা হয় — ক্লাউড সিঙ্ক স্ক্রিন ও সেটিংস। লগইন লাগে না
/// (`version.php`/`download_apk.php` ওপেন এন্ডপয়েন্ট); তাই সার্ভার-ঠিকানা
/// দেওয়া থাকলেই চলে।
Future<void> runAppUpdateFlow(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final sync = context.read<SyncService>();
  // ডায়ালগগুলো root navigator-এ ওঠে; অপেক্ষার সময় কলিং উইজেট উন্মুক্ত
  // হলেও navigator থাকে — তাই আগেই ধরে রাখা হচ্ছে।
  final rootNav = Navigator.of(context, rootNavigator: true);

  // ── ১) সংস্করণ যাচাই ─────────────────────────────────────────
  rootNav.push(
    DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false, // ব্যাক-বোতামেও বন্ধ হবে না
        child: AlertDialog(
          content: Row(
            children: [
              SizedBox(
                  width: 22, height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: 16),
              Text('আপডেট যাচাই হচ্ছে…'),
            ],
          ),
        ),
      ),
    ),
  );

  AppUpdateInfo? update;
  String? error;
  try {
    update = await sync.checkAppUpdate();
  } on SyncApiException catch (e) {
    error = e.message;
  } catch (e) {
    error = 'আপডেট যাচাই ব্যর্থ: $e';
  }
  rootNav.pop(); // যাচাই-ডায়ালগ বন্ধ (PopScope থাকায় কেউ আগে পপ করতে পারেনি)

  if (error != null) {
    messenger.showSnackBar(SnackBar(content: Text(error)));
    return;
  }
  if (update == null) {
    // চ্যানেল অথবা সার্ভার কোনো নতুন বিল্ড দেয়নি
    final current = await sync.currentAppVersion();
    final name = '${current['versionName'] ?? ''}';
    messenger.showSnackBar(SnackBar(
      content: Text(name.isEmpty
          ? 'আপনার অ্যাপ সর্বশেষ সংস্করণ চলছে ✓'
          : 'সর্বশেষ সংস্করণ ($name) চলছে ✓'),
    ));
    return;
  }

  // ── ২) নিশ্চিতকরণ — ভার্সন/সাইজ/রিলিজ-নোট দেখিয়ে ─────────────
  if (!context.mounted) return;
  final info = update;
  final go = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: const Text('নতুন আপডেট পাওয়া গেছে'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'সংস্করণ: v${info.version} (বিল্ড ${info.buildNumber})',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (info.apkSize > 0)
              Text('আকার: ${_mb(info.apkSize)}',
                  style: const TextStyle(fontSize: 13)),
            if (info.releaseDate.isNotEmpty)
              Text('তারিখ: ${info.releaseDate}',
                  style: const TextStyle(fontSize: 13)),
            if (info.releaseNotes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(info.releaseNotes,
                  style: const TextStyle(fontSize: 12, height: 1.5)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('পরে'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(ctx, true),
          icon: const Icon(Icons.download),
          label: const Text('ডাউনলোড ও ইনস্টল'),
        ),
      ],
    ),
  );
  if (go != true) return;

  // ── ৩) প্রগ্রেসসহ ডাউনলোড + sha256 যাচাই ─────────────────────
  if (!context.mounted) return;
  final fraction = ValueNotifier<double?>(null);
  final label = ValueNotifier<String>('0 MB');
  rootNav.push(
    DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false, // ডাউনলোড চলাকালীন বন্ধ করা যাবে না
        child: AlertDialog(
          title: const Text('ডাউনলোড হচ্ছে'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ValueListenableBuilder<double?>(
                valueListenable: fraction,
                builder: (_, v, __) => LinearProgressIndicator(value: v),
              ),
              const SizedBox(height: 12),
              ValueListenableBuilder<String>(
                valueListenable: label,
                builder: (_, s, __) =>
                    Text(s, style: const TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Object? dlError;
  File? apk;
  try {
    apk = await sync.downloadAppUpdate(
      info,
      onProgress: (received, total) {
        fraction.value = total > 0 ? received / total : null;
        label.value = total > 0
            ? '${_mb(received)} / ${_mb(total)}'
            : _mb(received);
      },
    );
  } on SyncApiException catch (e) {
    dlError = e;
  } catch (e) {
    dlError = e;
  }
  rootNav.pop(); // প্রগ্রেস-ডায়ালগ বন্ধ (ভুল হলেও — আগে থেকেই বাধাহীন)

  if (dlError != null) {
    final msg = dlError is SyncApiException ? dlError.message : '$dlError';
    messenger.showSnackBar(SnackBar(content: Text(msg)));
    return;
  }

  // ── ৪) সিস্টেম ইনস্টলার চালু ─────────────────────────────────
  final installed = apk != null && await sync.installAppUpdate(apk);
  messenger.showSnackBar(SnackBar(
    content: Text(installed
        ? 'ইনস্টলার খুলেছে — ফোনের নির্দেশ মেনে "ইনস্টল" চাপুন'
        : 'ইনস্টলার খুলা যায়নি — সেটিংস থেকে আবার চেষ্টা করুন'),
  ));
}

String _mb(int bytes) =>
    '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
