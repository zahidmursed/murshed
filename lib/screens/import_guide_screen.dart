/// **অ্যাপের ভেতরেই এক্সেল-ইমপোর্ট গাইড** — `assets/EXCEL-IMPORT-GUIDE.md` পড়ে
/// দেখায়, যাতে শিক্ষক/অফিস-কর্মী ঠিক কোন কলাম-নামে ফাইল বানাবেন তা হাতের কাছেই
/// থাকে।
///
/// ⚠️ এই গাইড আর কোড একসঙ্গে বাঁধা: `test/import_guide_test.dart` কোডের প্রতিটি
/// কলাম-সংজ্ঞা (`master_sheet_defs.dart`, `teacher_directory.dart`) গাইডে আছে
/// কি না মিলিয়ে দেখে — তাই কলাম-নাম কখনো "মিসিং" থাকবে না।
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, rootBundle;

class ImportGuideScreen extends StatefulWidget {
  const ImportGuideScreen({super.key});

  /// asset-এর পথ (টেস্টও এই ধ্রুবকটি ব্যবহার করে)।
  static const String assetPath = 'assets/EXCEL-IMPORT-GUIDE.md';

  @override
  State<ImportGuideScreen> createState() => _ImportGuideScreenState();
}

class _ImportGuideScreenState extends State<ImportGuideScreen> {
  String? _text;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final t = await rootBundle.loadString(ImportGuideScreen.assetPath);
      if (mounted) setState(() => _text = t);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('📗 এক্সেল ইমপোর্ট গাইড'),
        backgroundColor: Colors.teal,
        actions: [
          IconButton(
            tooltip: 'পুরো লেখা কপি করুন',
            icon: const Icon(Icons.copy_all),
            onPressed: _text == null
                ? null
                : () async {
                    await Clipboard.setData(ClipboardData(text: _text!));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('গাইড কপি হয়েছে ✓')));
                  },
          ),
        ],
      ),
      body: _error != null
          ? Center(child: Text('গাইড পড়া যায়নি — $_error'))
          : _text == null
              ? const Center(child: CircularProgressIndicator())
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(14),
                  child: SelectableText(
                    _text!,
                    style: const TextStyle(fontSize: 13, height: 1.5),
                  ),
                ),
    );
  }
}
