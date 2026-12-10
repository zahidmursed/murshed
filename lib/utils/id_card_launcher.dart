import 'package:flutter/material.dart';

import '../models/document.dart';
import '../widgets/pdf_actions_sheet.dart';
import 'id_card_pdf.dart';

/// একজনের আইডি কার্ড PDF তৈরি + প্রগ্রেস ডায়ালগ + অ্যাকশন-শিট —
/// রিপোর্ট স্ক্রিন ও লিস্টের লং-প্রেস মেনু দুটোতেই একই ফ্লো।
class IdCardLauncher {
  IdCardLauncher._();

  static Future<void> exportOne(
    BuildContext context, {
    required StudentWithDocs swd,
    required String institutionName,
    String? institutionLogoPath,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context, rootNavigator: true);
    final overlay = Overlay.of(context, rootOverlay: true);

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: Card(
          child: Padding(
            padding: EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: Colors.teal),
                SizedBox(height: 12),
                Text('আইডি কার্ড তৈরি হচ্ছে...'),
              ],
            ),
          ),
        ),
      ),
    );
    try {
      final path = await IdCardPdf.exportOne(
        overlay: overlay,
        swd: swd,
        institutionName: institutionName,
        institutionLogoPath: institutionLogoPath,
      );
      navigator.pop();
      if (!context.mounted) return;
      await PdfActionsSheet.show(
        context,
        path: path,
        title: 'আইডি কার্ড তৈরি হয়েছে — ${swd.student.dakhila}',
      );
    } catch (e) {
      navigator.pop();
      debugPrint('ID card PDF failed: $e');
      messenger.showSnackBar(SnackBar(content: Text('আইডি কার্ড তৈরি ব্যর্থ: $e')));
    }
  }
}
