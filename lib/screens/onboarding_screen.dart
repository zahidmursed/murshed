/// **প্রথমবার চালুর স্ক্রিন (ওনবোর্ডিং)** — ফ্রেশ ইনস্টলে অ্যাপ খালি থাকে, তাই
/// এখান থেকেই মাদ্রাসার নিজের এক্সেল ফাইল ইমপোর্ট হয় (বা ডেমো তথ্য লোড)।
library;

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../db/database_helper.dart';
import '../import/master_import_service.dart';
import '../providers/student_provider.dart';
import 'import_report_screen.dart';
import 'import_guide_screen.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, this.onDone});

  /// S1: `ListScreen` এই স্ক্রিনটি **নিজের বডি** হিসেবে দেখায় (পুশ নয়) — তখন
  /// সফল ইমপোর্ট/ডেমোর পরে রুট পপ না করে এই কলব্যাকটি ডাকা হয় (নইলে স্ক্রিনটি
  /// আবার দেখা যেত / অ্যাপ বন্ধ হয়ে যেত)। `null` হলে পুরনো আচরণ: `pop(true)`।
  final VoidCallback? onDone;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  bool _busy = false;
  String? _error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.teal.shade50,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.school, size: 72, color: Colors.teal),
                  const SizedBox(height: 16),
                  const Text(
                    'আপনার মাদ্রাসা সেট করুন',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 22, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'অ্যাপে এখনো কোনো তালিকা নেই। নিজের মাদ্রাসার এক্সেল '
                    'ফাইল (ছাত্র/ক্লাস/শিক্ষক) ইম্পোর্ট করলেই কাজ শুরু।\n\n'
                    'ফাইলের শিট: Institute · Classes · Students · '
                    'Teachers · Staff',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.black54, height: 1.5),
                  ),
                  const SizedBox(height: 24),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ),
                  FilledButton.icon(
                    onPressed: _busy ? null : _importFile,
                    icon: const Icon(Icons.upload_file),
                    label: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text('এক্সেল ফাইল ইম্পোর্ট করুন',
                          style: TextStyle(fontSize: 15)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _loadDemo,
                    icon: const Icon(Icons.science_outlined),
                    label: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text('ডেমো তথ্য দিয়ে দেখুন',
                          style: TextStyle(fontSize: 15)),
                    ),
                  ),
                  const SizedBox(height: 6),
                  // 📗 কোন কলাম-নামে এক্সেল বানাবেন — হাতের কাছেই
                  TextButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const ImportGuideScreen()),
                    ),
                    icon: const Icon(Icons.menu_book, size: 18),
                    label: const Text('📗 এক্সেল-ফাইলের কলাম-নাম গাইড'),
                  ),
                  if (_busy) ...[
                    const SizedBox(height: 20),
                    const Center(child: CircularProgressIndicator()),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _importFile() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
      );
      final path = picked.single.path;
      if (path == null) return; // বাতিল

      final bytes = await File(path).readAsBytes();
      // ১) ড্রাই-রান — কিছু লেখে না, শুধু রিপোর্ট দেখায়
      final result = await MasterImportService.dryRun(bytes);
      if (!mounted) return;
      if (!result.isOk) {
        setState(() => _error = result.fatalMessage);
        return;
      }
      // ২) ব্যবহারকারী রিপোর্ট দেখে সিদ্ধান্ত নেয়
      final apply = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => ImportReportScreen(result: result, fileName: path),
        ),
      );
      if (apply != true || !mounted) return;

      // ৩) বসানো
      final report = await MasterImportService.apply(result);
      if (!mounted) return;
      if (widget.onDone == null) {
        // পুশ-করা রুট (পুরনো ব্যবহার) — নিজেই ডেটা রিফ্রেশ করে রুট পপ করি
        await context.read<StudentProvider>().load();
        if (!mounted) return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('✅ ${report.message}')),
      );
      _finish();
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'ফাইল পড়া যায়নি — $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// সফল শেষে — `onDone` থাকলে সেটাই ডাকি, নইলে পুরনো মতো রুট পপ।
  void _finish() {
    final done = widget.onDone;
    if (done != null) {
      done();
    } else {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _loadDemo() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await DatabaseHelper.instance.seedBundledDemo();
      if (!mounted) return;
      if (widget.onDone == null) {
        await context.read<StudentProvider>().load();
        if (!mounted) return;
      }
      _finish();
    } catch (e) {
      if (mounted) setState(() => _error = 'ডেমো তথ্য লোড ব্যর্থ — $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
