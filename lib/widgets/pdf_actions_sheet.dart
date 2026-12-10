import 'package:flutter/material.dart';

import '../utils/gallery_saver.dart';

/// তৈরি হওয়া PDF/ZIP-এর জন্য ছোট অ্যাকশন-শিট: **খুলুন/প্রিন্ট** · **শেয়ার**।
///
/// `viewFile` সিস্টেম PDF-ভিউয়ার খোলে — সেখান থেকেই প্রিন্ট (প্রিন্টার বা
/// "Save as PDF") করা যায়; `shareFile` WhatsApp/ইমেইলে পাঠায়।
class PdfActionsSheet {
  PdfActionsSheet._();

  static Future<void> show(
    BuildContext context, {
    required String path,
    String mime = 'application/pdf',
    String title = 'ফাইল তৈরি হয়েছে',
  }) {
    return showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Text(path,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 11, color: Colors.black54)),
                ],
              ),
            ),
            const Divider(height: 12),
            ListTile(
              leading: const Icon(Icons.print, color: Colors.indigo),
              title: const Text('খুলুন / প্রিন্ট করুন'),
              subtitle: const Text('সিস্টেম ভিউয়ার — সেখান থেকে প্রিন্ট বা '
                  'Save as PDF'),
              onTap: () async {
                final ok =
                    await GallerySaver.viewFile(path: path, mime: mime);
                if (sheet.mounted) Navigator.pop(sheet);
                if (!ok && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('খোলা যায়নি — শেয়ার করে দেখুন')),
                  );
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.share, color: Colors.teal),
              title: const Text('শেয়ার করুন'),
              subtitle: const Text('WhatsApp / ইমেইল / ড্রাইভ'),
              onTap: () async {
                final ok =
                    await GallerySaver.shareFile(path: path, mime: mime);
                if (sheet.mounted) Navigator.pop(sheet);
                if (!ok && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('শেয়ার করা যায়নি')),
                  );
                }
              },
            ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }
}
