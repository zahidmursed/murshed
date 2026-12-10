import 'dart:io';

import 'package:android_intent_plus/android_intent.dart';
import 'package:android_intent_plus/flag.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/document.dart';
import '../db/database_helper.dart'
    show DatabaseHelper, ReplaceReport, ResetScope;
import '../import/master_import_service.dart';
import '../providers/student_provider.dart';
import '../providers/teacher_provider.dart';
import '../services/backup_service.dart';
import '../services/reset_service.dart';
import '../services/storage_service.dart';
import '../services/sync_service.dart';
import '../utils/case_notes_guard.dart';
import '../utils/image_processor.dart';
import '../utils/task_controller.dart';
import '../widgets/background_call_sheet.dart';
import '../widgets/task_progress_dialog.dart';
import '../widgets/update_flow.dart';
import 'import_report_screen.dart';
import 'import_guide_screen.dart';
import 'account_screen.dart';
import 'sync_screen.dart';
import 'teachers_hub_screen.dart';

/// সেটিংস: কাস্টম JSON ইমপোর্ট, ডেটা রিসেট, আউটপুট ফোল্ডার।
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _importing = false;
  bool _backingUp = false;
  bool _recovering = false;
  bool _migrating = false;
  bool _logoBusy = false;
  bool _folderBusy = false;
  bool _dbBackupBusy = false;
  bool _dbRestoreBusy = false;
  // S2: নতুন মাদ্রাসা রিসেটের অবস্থা (বাটনে স্পিনার + ফলাফল-বার্তা)
  bool _resetBusy = false;
  String _resetStatus = '';
  String _dbBackupMsg = '';
  String _dbRestoreMsg = '';
  String _folderStatus = '';
  String _backupStatus = '';
  String _recoverStatus = '';
  String _migrateStatus = '';
  String _folderPath = '';

  @override
  void initState() {
    super.initState();
    _loadFolderPath();
  }

  Future<void> _loadFolderPath() async {
    final appDir = await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    if (mounted) {
      setState(() => _folderPath = '${appDir.path}/DakhilaCamera');
    }
  }

  /// ফাইল বাছাই → প্রগ্রেস-ডায়ালগ (বাতিল বাটনসহ) → চালানো → ফলাফল-বার্তা।
  ///
  /// S6: `run(path, task)` — দীর্ঘ কাজের প্রতিটি লুপে `task.checkpoint()` থাকে,
  /// তাই ভুলে ক্লিক হয়ে গেলে ব্যবহারকারী "বাতিল" চেপে থামাতে পারেন।
  Future<void> _importData({
    required List<String> extensions,
    required String label,
    required Future<Object> Function(String path, TaskController task) run,
  }) async {
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: extensions,
      );
    } catch (e) {
      debugPrint('Pick file error: $e');
      return; // বাতিল/ব্যর্থ
    }
    final path = files.isEmpty ? null : files.single.path;
    if (path == null) return; // কোনো ফাইল নির্বাচিত হয়নি
    if (!mounted) return;
    setState(() => _importing = true);
    final task = TaskController(label: '$label চলছে...');
    try {
      final result = await TaskRunner.run<Object>(
        context: context,
        task: task,
        title: label,
        work: () => run(path, task),
      );
      if (result == null) return; // ব্যবহারকারী বাতিল করেছেন
      if (!mounted) return;
      // রিপোর্ট এলে সংখ্যা দেখাই; collisions এখন কেবল অভ্যন্তরীণ
      // (দাখিলা-মিল = একই ছাত্র, বছর-যাচাই নেই — তাই ইউজার-সতর্কতা আর লাগে না)।
      var msg = '$label সম্পন্ন';
      if (result is int) {
        msg = '$result টি রেকর্ড ইমপোর্ট হয়েছে ✓';
      } else if (result is ReplaceReport) {
        msg = '${result.imported} টি রেকর্ড ইমপোর্ট হয়েছে ✓';
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 5)),
      );
    } catch (e) {
      debugPrint('Import error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$label ব্যর্থ — ফাইল ফরম্যাট যাচাই করুন')),
        );
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _importJson() {
    final provider = context.read<StudentProvider>();
    return _importData(
      extensions: ['json'],
      label: 'JSON ইমপোর্ট',
      run: (path, task) => provider.importFromJsonFile(path, task: task),
    );
  }

  Future<void> _importExcel() {
    final provider = context.read<StudentProvider>();
    return _importData(
      extensions: ['xlsx'],
      label: 'Excel ইমপোর্ট',
      run: (path, task) => provider.importFromExcelFile(path, task: task),
    );
  }

  /// **মাস্টার ফাইল** (Institute · Classes · Students) — আগে খসড়া দেখে
  /// ব্যবহারকারী "হ্যাঁ" বললেই বসানো হয় (dry-run → confirm → apply)।
  Future<void> _importMasterFile() async {
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
      );
    } catch (e) {
      debugPrint('Master pick error: $e');
      return;
    }
    if (files.isEmpty) return;
    final path = files.single.path;
    if (path == null) return;
    if (!mounted) return;

    setState(() => _importing = true);
    try {
      final bytes = await File(path).readAsBytes();
      // ১) খসড়া — কিছু লেখা হয় না (S6: ডায়ালগে "বাতিল" বাটন থাকে)
      if (!mounted) return;
      final parseTask = TaskController(label: 'ফাইল পড়া হচ্ছে...');
      final result = await TaskRunner.run(
        context: context,
        task: parseTask,
        title: 'মাস্টার ফাইল যাচাই',
        work: () => MasterImportService.dryRun(bytes, task: parseTask),
      );
      if (result == null) return; // ব্যবহারকারী বাতিল করেছেন
      if (!mounted) return;
      if (!result.isOk) {
        _snack(result.fatalMessage ?? 'ফাইল পড়া যায়নি');
        return;
      }
      setState(() => _importing = false);
      final ok = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => ImportReportScreen(result: result, fileName: path),
        ),
      );
      if (ok != true) return; // বাতিল — কিছু লেখা হয়নি
      if (!mounted) return;
      setState(() => _importing = true);

      // ২) বসানো — S6: লেখা শুরুর আগে পর্যন্ত বাতিল করা যায়
      final applyTask = TaskController(label: 'বসানো হচ্ছে...');
      final report = await TaskRunner.run(
        context: context,
        task: applyTask,
        title: 'মাস্টার ফাইল বসানো',
        work: () => MasterImportService.apply(result, task: applyTask),
      );
      if (report == null) return; // বাতিল — কিছুই বদলায়নি
      if (!mounted) return;
      final studentProvider = context.read<StudentProvider>();
      final teacherProvider = context.read<TeacherProvider>();
      await studentProvider.load();
      await teacherProvider.reload();
      if (!mounted) return;
      _snack(report.message);
    } catch (e) {
      debugPrint('Master import error: $e');
      if (mounted) _snack('মাস্টার ইমপোর্ট ব্যর্থ — $e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  /// শিক্ষক-তালিকা ফাইল (.xlsx) — ক্লাস + স্টাফ দুটোই মিলিয়ে বসে।
  ///
  /// S6: পড়া ও লেখা দুই ধাপেই প্রগ্রেস-ডায়ালগ, আর `task` দিয়ে বাতিল-চেক
  /// (`importTeachersFromBytes` — ট্রানজ্যাকশনের ঠিক আগে ক্যানসেল)।
  Future<void> _importTeacherFile() async {
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
      );
    } catch (e) {
      debugPrint('Teacher pick error: $e');
      return;
    }
    if (files.isEmpty) return;
    final path = files.single.path;
    if (path == null) return;
    if (!mounted) return;

    setState(() => _importing = true);
    try {
      final bytes = await File(path).readAsBytes();
      if (!mounted) return;
      final task = TaskController(label: 'শিক্ষক-তালিকা পড়া হচ্ছে...');
      final count = await TaskRunner.run(
        context: context,
        task: task,
        title: 'শিক্ষক ফাইল ইমপোর্ট',
        work: () =>
            DatabaseHelper.instance.importTeachersFromBytes(bytes, task: task),
      );
      if (count == null) return; // ব্যবহারকারী বাতিল করেছেন
      if (!mounted) return;
      await context.read<TeacherProvider>().reload();
      if (!mounted) return;
      _snack('$count জন শিক্ষক ইমপোর্ট হয়েছে ✓');
    } catch (e) {
      debugPrint('Teacher import error: $e');
      if (mounted) {
        _snack('শিক্ষক-ফাইল পড়া যায়নি — CLASS_NAME বা UID_NO কলাম দরকার');
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 4)),
    );
  }

  /// ফেজ C: Excel রাউন্ড-ট্রিপ — এক্সপোর্ট করা ফাইলের অ-খালি সেল দিয়ে আপডেট।
  Future<void> _importRoundTrip() {
    final provider = context.read<StudentProvider>();
    return _importData(
      extensions: ['xlsx'],
      label: 'Excel রাউন্ড-ট্রিপ আপডেট',
      run: (path, task) => provider
          .importStudentUpdatesFromXlsx(path, task: task)
          .then((r) => r.applied),
    );
  }

  /// ফেজ C: এক-ট্যাপ পূর্ণ ব্যাকআপ (DB + v2 ফাইল + লোগো → ZIP)।
  Future<void> _fullBackup() async {
    final provider = context.read<StudentProvider>();
    setState(() {
      _dbBackupBusy = true;
      _dbBackupMsg = 'ব্যাকআপ হচ্ছে...';
    });
    final task = TaskController(label: 'ব্যাকআপ হচ্ছে...');
    try {
      final path = await TaskRunner.run(
        context: context,
        task: task,
        title: 'পূর্ণ ব্যাকআপ (ZIP)',
        work: () => BackupService.backup(
          institutionName: provider.institutionName,
          task: task,
          onProgress: (done, total) {
            if (mounted) {
              setState(
                  () => _dbBackupMsg = 'ব্যাকআপ হচ্ছে... $done/$total ফাইল');
            }
          },
        ),
      );
      if (!mounted) return;
      if (path == null) {
        setState(() => _dbBackupMsg = 'বাতিল করা হয়েছে');
        return;
      }
      setState(() => _dbBackupMsg = '✅ সেভ হয়েছে: $path');
    } catch (e) {
      debugPrint('Backup failed: $e');
      if (!mounted) return;
      setState(() => _dbBackupMsg = '❌ ব্যাকআপ ব্যর্থ: $e');
    } finally {
      if (mounted) setState(() => _dbBackupBusy = false);
    }
  }

  /// ফেজ C: ZIP থেকে পূর্ণ পুনরুদ্ধার (বিপজ্জনক — দ্বিতীয় নিশ্চিতকরণসহ)।
  Future<void> _fullRestore() async {
    final provider = context.read<StudentProvider>();
    final messenger = ScaffoldMessenger.of(context);
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    final path = files.isEmpty ? null : files.single.path;
    if (path == null) return;
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('সবকিছু পুনরুদ্ধার করবেন?'),
        content:
            const Text('বর্তমান ডেটাবেস ও ছবি/ডকুমেন্ট ব্যাকআপের কনটেন্ট দিয়ে '
                'সম্পূর্ণ বদলে যাবে। এটা পরে বাতিল করা যাবে না।'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('বাতিল')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('পুনরুদ্ধার করুন')),
        ],
      ),
    );
    if (ok != true) return;
    if (!mounted) return;
    setState(() {
      _dbRestoreBusy = true;
      _dbRestoreMsg = 'শুরু হচ্ছে...';
    });
    final task = TaskController(label: 'পুনরুদ্ধার হচ্ছে...');
    try {
      final res = await TaskRunner.run(
        context: context,
        task: task,
        title: 'ব্যাকআপ থেকে পুনরুদ্ধার',
        work: () => BackupService.restore(
          zipPath: path,
          institutionName: provider.institutionName,
          task: task,
          onStep: (step) {
            if (mounted) setState(() => _dbRestoreMsg = step);
          },
        ),
      );
      if (!mounted) return;
      if (res == null) {
        setState(() => _dbRestoreMsg = 'বাতিল করা হয়েছে');
        return;
      }
      if (res.institutionName != null &&
          res.institutionName!.isNotEmpty &&
          res.institutionName != provider.institutionName) {
        provider.setInstitutionName(res.institutionName!);
      }
      await provider.load();
      if (!mounted) return;
      setState(() => _dbRestoreMsg =
          '✅ সম্পন্ন — ${res.students} জন ছাত্র, ${res.files} ফাইল');
      messenger.showSnackBar(SnackBar(
          content: Text(
              '✅ পুনরুদ্ধার সম্পন্ন: ${res.students} জন ছাত্র + ${res.files} ফাইল')));
    } catch (e) {
      debugPrint('Restore failed: $e');
      if (!mounted) return;
      setState(() => _dbRestoreMsg = '❌ পুনরুদ্ধার ব্যর্থ: $e');
    } finally {
      if (mounted) setState(() => _dbRestoreBusy = false);
    }
  }

  /// Phase 7: `দাখিলা_টাইপ.ext` নামের একাধিক ফাইল একসাথে ইমপোর্ট।
  Future<void> _bulkImport() async {
    final provider = context.read<StudentProvider>();
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'pdf'],
      );
    } catch (e) {
      debugPrint('Pick error: $e');
      return;
    }
    final paths = files.map((f) => f.path).whereType<String>().toList();
    if (paths.isEmpty || !mounted) return;
    setState(() => _importing = true);
    final task = TaskController(label: 'ডকুমেন্ট বসানো হচ্ছে...');
    try {
      final res = await TaskRunner.run(
        context: context,
        task: task,
        title: 'Bulk ডকুমেন্ট ইমপোর্ট',
        work: () => provider.bulkImportDocuments(paths, task: task),
      );
      if (res == null) return; // ব্যবহারকারী বাতিল করেছেন
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                'Bulk ইমপোর্ট: ${res.assigned} টি সফল, ${res.skipped} টি স্কিপ '
                '(নাম ফরম্যাট বা দাখিলা মেলেনি)')),
      );
    } catch (e) {
      debugPrint('Bulk import failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bulk ইমপোর্ট ব্যর্থ')),
        );
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  /// প্রতিষ্ঠানের লোগো বাছাই → branding ফোল্ডারে কপি → প্রোভাইডারে সেভ।
  Future<void> _pickLogo() async {
    final provider = context.read<StudentProvider>();
    List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['png', 'jpg', 'jpeg'],
      );
    } catch (e) {
      debugPrint('Pick logo error: $e');
      return;
    }
    final path = files.isEmpty ? null : files.single.path;
    if (path == null || !mounted) return;
    setState(() => _logoBusy = true);
    try {
      final saved = await StorageService.saveLogo(path);
      if (!mounted) return;
      if (saved != null) {
        await provider.setInstitutionLogo(saved);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('লোগো সেভ হয়েছে ✓')),
          );
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('লোগো সেভ ব্যর্থ')),
        );
      }
    } finally {
      if (mounted) setState(() => _logoBusy = false);
    }
  }

  /// ফোল্ডার থেকে এক ধরনের ডকুমেন্ট বাল্ক-ইমপোর্ট (নাম = দাখিলা নম্বর)।
  Future<void> _importFolder(DocType type) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('${type.label} ফোল্ডার ইমপোর্ট'),
        content: Text('ফোল্ডারের সব ফাইল ${type.label} হিসেবে ইমপোর্ট হবে।\n'
            'প্রতিটি ফাইলের নাম দাখিলা নম্বর হতে হবে (যেমন 281.jpg)।'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('বাতিল'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('ফোল্ডার বাছুন'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final provider = context.read<StudentProvider>();
    setState(() {
      _folderBusy = true;
      _folderStatus = 'ফোল্ডার কপি হচ্ছে...';
    });
    final task = TaskController(label: 'ফোল্ডার ইমপোর্ট হচ্ছে...');
    try {
      final res = await TaskRunner.run(
        context: context,
        task: task,
        title: '${type.label} ফোল্ডার ইমপোর্ট',
        work: () => provider.importFolderDocuments(
          type,
          onProgress: (done, total) {
            if (mounted) {
              setState(() => _folderStatus = 'ইমপোর্ট হচ্ছে... $done/$total');
            }
          },
          shouldStop: () => task.cancelRequested,
          task: task,
        ),
      );
      if (res == null) {
        if (mounted) setState(() => _folderStatus = 'বাতিল করা হয়েছে');
        return;
      }
      if (!mounted) return;
      setState(() {
        _folderStatus = res.cancelled
            ? 'বাতিল — ${res.assigned} টি ইমপোর্ট হয়েছিল'
            : (res.total == 0
                ? 'ফোল্ডারে কোনো ফাইল পাওয়া যায়নি (সাব-ফোল্ডার নয়, ফাইলের ফোল্ডার বাছুন)'
                : 'শেষ — ${res.assigned} সফল, ${res.skipped} স্কিপ (মোট ${res.total})');
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                '${type.label}: ${res.assigned} টি ইমপোর্ট, ${res.skipped} টি স্কিপ')),
      );
    } catch (e) {
      debugPrint('Folder import failed: $e');
      if (mounted) setState(() => _folderStatus = 'ব্যর্থ: $e');
    } finally {
      if (mounted) setState(() => _folderBusy = false);
    }
  }

  /// **S2 — নতুন মাদ্রাসার সেটআপ (রিসেট)**: স্তর বাছাই · ছবি-ফাইল মুছার চেকবক্স ·
  /// রিসেট-পূর্ব অটো-ব্যাকআপ · "রিসেট" লিখে নিশ্চিতকরণ · প্রগ্রেস+বাতিল (S6)।
  Future<void> _resetMadrasa() async {
    final provider = context.read<StudentProvider>();
    var scope = ResetScope.freshMadrasa;
    var deleteFiles = false;
    final typed = TextEditingController();
    final opts = <(ResetScope, String, String)>[
      (
        ResetScope.listsOnly,
        'শুধু তালিকা',
        'ছাত্র · ডক-রেকর্ড · শিক্ষক · কেস-নোট মুছে; প্রতিষ্ঠান-পরিচয় ও ছবি ফাইল অটুট'
      ),
      (
        ResetScope.freshMadrasa,
        'নতুন মাদ্রাসা (সুপারিশকৃত)',
        'উপরের সব + সিঙ্ক-ইতিহাস · ক্যাশ · ক্লাস-সংজ্ঞা · প্রতিষ্ঠান-পরিচয় ⇒ এরপর ইমপোর্ট স্ক্রিন আসবে'
      ),
      (
        ResetScope.everything,
        'সম্পূর্ণ (সেটিংসসহ)',
        'উপরের সব + অ্যাপের সেটিংস (থিম/লোগো/নাম/সার্ভার-লগইন) — ট্রায়াল-মেয়াদ অটুট'
      ),
    ];

    final go = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setLocal) => AlertDialog(
          title: const Text('🔄 নতুন মাদ্রাসা সেটআপ (রিসেট)'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RadioGroup<ResetScope>(
                  groupValue: scope,
                  onChanged: (v) => setLocal(() => scope = v!),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (s, title, note) in opts)
                        RadioListTile<ResetScope>(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: s,
                          title:
                              Text(title, style: const TextStyle(fontSize: 14)),
                          subtitle:
                              Text(note, style: const TextStyle(fontSize: 11)),
                        ),
                    ],
                  ),
                ),
                const Divider(),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: deleteFiles,
                  onChanged: scope == ResetScope.listsOnly
                      ? null
                      : (v) => setLocal(() => deleteFiles = v ?? false),
                  title: const Text('📷 ডিস্কের ছবি/ডক ফাইলও মুছুন',
                      style: TextStyle(fontSize: 14)),
                  subtitle: const Text(
                      'বন্ধ রাখলে ছবি/PDF ফাইল ডিস্কে থাকে (পরে ব্যাকআপ থেকে ফেরানো যায়)',
                      style: TextStyle(fontSize: 11)),
                ),
                TextField(
                  controller: typed,
                  decoration: const InputDecoration(
                    labelText: 'নিশ্চিত করতে "রিসেট" লিখুন',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (_) => setLocal(() {}),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('বাতিল')),
            TextButton(
              onPressed: typed.text.trim() == 'রিসেট'
                  ? () => Navigator.pop(dialogContext, true)
                  : null,
              child:
                  const Text('রিসেট করুন', style: TextStyle(color: Colors.red)),
            ),
          ],
        ),
      ),
    );
    typed.dispose();
    if (go != true || !mounted) return;

    // ১) রিসেট-পূর্ব অটো-ব্যাকআপ (নীতি ২) — বাতিল করলে রিসেটও থামে
    final backupTask = TaskController(label: 'ব্যাকআপ হচ্ছে...');
    String? backupPath;
    try {
      backupPath = await TaskRunner.run(
        context: context,
        task: backupTask,
        title: 'রিসেট-পূর্ব ব্যাকআপ',
        work: () => BackupService.backup(
          institutionName: provider.institutionName,
          task: backupTask,
        ),
      );
    } catch (e) {
      debugPrint('Pre-reset auto-backup failed: $e');
    }
    if (!mounted) return;
    if (backupPath == null) {
      setState(() =>
          _resetStatus = 'বাতিল — ব্যাকআপ নেওয়া হয়নি, কিছুই মোছা হয়নি');
      return;
    }

    // ২) রিসেট (S6: ডেটা লেখার আগে পর্যন্ত বাতিল করা যায়)
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final task = TaskController(label: 'রিসেট হচ্ছে...');
    setState(() => _resetBusy = true);
    try {
      final result = await TaskRunner.run(
        context: context,
        task: task,
        title: 'রিসেট চলছে',
        work: () => ResetService.reset(
          prefs: prefs,
          scope: scope,
          deleteFiles: deleteFiles,
          task: task,
        ),
      );
      if (result == null) {
        setState(() => _resetStatus = 'বাতিল করা হয়েছে — ডেটা অপরিবর্তিত');
        return;
      }
      if (!mounted) return;
      if (result.needsOnboarding) {
        await provider.clearForNewMadrasa();
      } else {
        await provider.loadFast();
      }
      if (!mounted) return;
      setState(() => _resetStatus = result.filesDeleted
          ? '✅ সম্পন্ন — ${result.filesRemoved} ফাইল মুছে নতুন সেটআপ প্রস্তুত'
          : '✅ সম্পন্ন — নতুন সেটআপ প্রস্তুত');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(result.needsOnboarding
            ? '✅ রিসেট সম্পন্ন — এখন নতুন মাদ্রাসার এক্সেল ইমপোর্ট করুন'
            : '✅ তালিকা রিসেট সম্পন্ন'),
      ));
    } catch (e) {
      debugPrint('Reset failed: $e');
      if (mounted) setState(() => _resetStatus = '❌ রিসেট ব্যর্থ: $e');
    } finally {
      if (mounted) setState(() => _resetBusy = false);
    }
  }

  /// Phase 6: পুরনো flat ছবিগুলো v2 ফোল্ডার-লেআউটে সাজানো।
  Future<void> _migrateStorage() async {
    final provider = context.read<StudentProvider>();
    setState(() {
      _migrating = true;
      _migrateStatus = 'স্ক্যান হচ্ছে...';
    });
    final task = TaskController(label: 'ছবি সাজানো হচ্ছে...');
    try {
      final moved = await TaskRunner.run(
        context: context,
        task: task,
        title: 'স্টোরেজ v2-এ সাজানো',
        work: () => provider.migrateStorageToV2(
          task: task,
          onProgress: (done, total) {
            if (mounted) {
              setState(() => _migrateStatus = 'সাজানো হচ্ছে... $done/$total');
            }
          },
        ),
      );
      if (!mounted) return;
      if (moved == null) {
        setState(() => _migrateStatus = 'বাতিল করা হয়েছে');
        return;
      }
      setState(() => _migrateStatus = 'শেষ — $moved টি ছবি নতুন ফোল্ডারে');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$moved টি ছবি v2 ফোল্ডারে সাজানো হয়েছে ✓')),
      );
    } catch (e) {
      debugPrint('Migrate failed: $e');
      if (mounted) setState(() => _migrateStatus = 'ব্যর্থ — আবার চেষ্টা করুন');
    } finally {
      if (mounted) setState(() => _migrating = false);
    }
  }

  /// Fresh install-এর পর গ্যালারি থেকে পুরনো তোলা ছবি ফিরিয়ে আনে।
  Future<void> _recover() async {
    final provider = context.read<StudentProvider>();
    setState(() {
      _recovering = true;
      _recoverStatus = 'স্ক্যান হচ্ছে...';
    });
    final task = TaskController(label: 'গ্যালারি স্ক্যান হচ্ছে...');
    try {
      final restored = await TaskRunner.run(
        context: context,
        task: task,
        title: 'গ্যালারি থেকে ছবি ফেরানো',
        work: () => provider.recoverFromGallery(
          task: task,
          onProgress: (done, total) {
            if (mounted) {
              setState(() => _recoverStatus = 'ফেরানো হচ্ছে... $done/$total');
            }
          },
        ),
      );
      if (!mounted) return;
      if (restored == null) {
        setState(() => _recoverStatus = 'বাতিল করা হয়েছে');
        return;
      }
      setState(() => _recoverStatus = 'শেষ — $restored টি ছবি ফিরে এসেছে');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$restored টি ছবি রিকভারি হয়েছে ✓')),
      );
    } on PlatformException catch (e) {
      debugPrint('Recover failed: ${e.code} ${e.message}');
      if (mounted) {
        setState(() => _recoverStatus = e.code == 'PERMISSION_DENIED'
            ? 'স্টোরেজ অনুমতি দিন, তারপর আবার চাপুন'
            : 'ব্যর্থ: ${e.message}');
      }
    } catch (e) {
      debugPrint('Recover failed: $e');
      if (mounted) setState(() => _recoverStatus = 'ব্যর্থ — আবার চেষ্টা করুন');
    } finally {
      if (mounted) setState(() => _recovering = false);
    }
  }

  /// Phase 4: পুরনো সব তোলা ছবি গ্যালারিতে ব্যাকআপ (best-effort, idempotent)।
  Future<void> _backupAll() async {
    final provider = context.read<StudentProvider>();
    setState(() {
      _backingUp = true;
      _backupStatus = 'শুরু হচ্ছে...';
    });
    final task = TaskController(label: 'গ্যালারিতে ব্যাকআপ হচ্ছে...');
    try {
      final ok = await TaskRunner.run(
        context: context,
        task: task,
        title: 'সব ছবি গ্যালারিতে ব্যাকআপ',
        work: () => provider.backupAllToGallery(
          task: task,
          onProgress: (done, total) {
            if (mounted) {
              setState(() => _backupStatus = 'চলছে... $done/$total');
            }
          },
        ),
      );
      if (!mounted) return;
      if (ok == null) {
        setState(() => _backupStatus = 'বাতিল করা হয়েছে');
        return;
      }
      setState(() => _backupStatus = 'শেষ — $ok টি ছবি ব্যাকআপ হয়েছে');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$ok টি ছবি গ্যালারিতে ব্যাকআপ হয়েছে ✓')),
      );
    } catch (e) {
      debugPrint('Backup all failed: $e');
      if (mounted) setState(() => _backupStatus = 'ব্যর্থ — আবার চেষ্টা করুন');
    } finally {
      if (mounted) setState(() => _backingUp = false);
    }
  }

  /// DocumentsUI (সিস্টেম ফাইল ম্যানেজার) দিয়ে আউটপুট ফোল্ডার খোলার চেষ্টা।
  Future<void> _openFolder() async {
    if (_folderPath.isEmpty) return;
    final storagePath =
        _folderPath.replaceFirst('/storage/emulated/0/', 'primary:');
    try {
      final intent = AndroidIntent(
        action: 'android.intent.action.VIEW',
        data:
            'content://com.android.externalstorage.documents/document/$storagePath',
        type: '*/*',
        flags: <int>[Flag.FLAG_ACTIVITY_NEW_TASK],
      );
      await intent.launch();
    } catch (e) {
      debugPrint('Open folder failed: $e');
      await _copyPath(); // ব্যর্থ হলে অন্তত পাথ কপি হবে
    }
  }

  Future<void> _copyPath() async {
    await Clipboard.setData(ClipboardData(text: _folderPath));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ফোল্ডারের পাথ কপি হয়েছে')),
      );
    }
  }

  /// সার্ভার-সিঙ্ক কার্ড — লগইন/অবস্থা/সিঙ্ক বোতাম।
  Widget _syncCard(BuildContext context) {
    return Consumer<SyncService>(
      builder: (context, sync, _) {
        final s = sync.settings;
        final loggedIn = s.isLoggedIn;
        final pending = sync.pendingDocs;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final muted = isDark ? Colors.white60 : Colors.black54;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.cloud_sync,
                        color: loggedIn ? Colors.green : Colors.grey),
                    const SizedBox(width: 8),
                    const Text('সার্ভার সিঙ্ক (অফলাইন-ফার্স্ট)',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  loggedIn
                      ? 'লগইন: ${s.teacherName.isNotEmpty ? s.teacherName : s.email}'
                          ' (${s.isAdmin ? 'প্রধান' : 'শিক্ষক'})\nসার্ভার: ${s.serverUrl}\n'
                          'ছবি — সার্ভারে ${sync.syncedDocs}, বাকি $pending'
                      : 'ইন্টারনেট ছাড়াও অ্যাপ আগের মতোই চলবে। সার্ভারে ঢুকলে '
                          'তোলা ছবি নিজে নিজে ওঠে যাবে এবং প্রধান নতুন '
                          'তালিকা দিলে সেটা এই ফোনে নেমে আসবে।',
                  style: TextStyle(fontSize: 11, color: muted),
                ),
                if (pending > 0 && loggedIn) ...[
                  const SizedBox(height: 6),
                  Text('$pending টি ছবি সিঙ্ক বাকি…',
                      style: const TextStyle(
                          fontSize: 12,
                          color: Colors.orange,
                          fontWeight: FontWeight.w600)),
                ],
                if (sync.lastReport != null) ...[
                  const SizedBox(height: 4),
                  Text('শেষ সিঙ্ক: ${sync.lastReport!.summary}',
                      style: TextStyle(fontSize: 11, color: muted)),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => const SyncScreen()),
                          );
                        },
                        icon: Icon(loggedIn ? Icons.sync : Icons.login),
                        label: Text(loggedIn ? 'সিঙ্ক' : 'সার্ভারে লগইন'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => runAppUpdateFlow(context),
                        icon: const Icon(Icons.system_update),
                        label: const Text('আপডেট'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('সেটিংস'),
        backgroundColor: Colors.teal,
      ),
      body: Consumer<StudentProvider>(
        builder: (context, provider, _) {
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(children: [
                        Icon(Icons.backup, color: Colors.red),
                        SizedBox(width: 8),
                        Text('ব্যাকআপ ও পুনরুদ্ধার (সম্পূর্ণ)',
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.bold)),
                      ]),
                      const SizedBox(height: 6),
                      const Text(
                        'ডেটাবেস + সব ছবি/ডকুমেন্ট (v2 ফোল্ডার) + লোগো — '
                        'এক ZIP-এ। আনইনস্টল, ফোন-বদল বা ক্লিয়ার-ডেটার '
                        'আগে অবশ্যই নিন।',
                        style: TextStyle(fontSize: 11, color: Colors.black54),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _dbBackupBusy ? null : _fullBackup,
                              icon: _dbBackupBusy
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2))
                                  : const Icon(Icons.download),
                              label: const Text('ব্যাকআপ তৈরি'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton.tonalIcon(
                              onPressed: _dbRestoreBusy ? null : _fullRestore,
                              icon: _dbRestoreBusy
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2))
                                  : const Icon(Icons.restore),
                              label: const Text('পুনরুদ্ধার'),
                            ),
                          ),
                        ],
                      ),
                      if (_dbBackupMsg.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(_dbBackupMsg,
                            style: const TextStyle(fontSize: 12)),
                      ],
                      if (_dbRestoreMsg.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(_dbRestoreMsg,
                            style: const TextStyle(fontSize: 12)),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.cloud_sync, color: Colors.blue),
                  title: const Text('সার্ভার সিঙ্ক (অফিসের কম্পিউটার)'),
                  subtitle:
                      const Text('একবার লগইন করলে ছবি নিজে নিজে সার্ভারে যাবে; '
                          'অফিসে তালিকা বদলালে সব ফোনে চলে আসবে'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SyncScreen()),
                    );
                    if (context.mounted) provider.load();
                  },
                ),
              ),
              const SizedBox(height: 12),
              _syncCard(context),
              const SizedBox(height: 12),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.manage_accounts_outlined,
                      color: Colors.teal),
                  title: const Text('আমার অ্যাকাউন্ট ও প্রোফাইল'),
                  subtitle: const Text(
                      'নাম বদল, পাসওয়ার্ড, সক্রিয় সেশন ও রিসেট-আবেদন — '
                      'সব এক জায়গায়'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const AccountScreen()),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.notifications_active_outlined,
                      color: Colors.deepOrange),
                  title: const Text('ব্যাকগ্রাউন্ড কল ও বার্তা'),
                  subtitle: const Text(
                      'কল/বার্তা পেছনে থাকলেও আসবে কি না, নোটিফিকেশন-অনুমতি, '
                      'লক-স্ক্রিন রিং UI, ব্যাটারি-ছাড়পত্র — এক পাতায় দেখে ঠিক করুন'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => BackgroundCallSheet.show(context),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(children: [
                        Icon(Icons.business, color: Colors.teal),
                        SizedBox(width: 8),
                        Text('প্রতিষ্ঠান (কাস্টমাইজ)',
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.bold)),
                      ]),
                      const SizedBox(height: 8),
                      TextFormField(
                        initialValue: provider.institutionName,
                        decoration: const InputDecoration(
                            labelText: 'প্রতিষ্ঠানের নাম',
                            border: OutlineInputBorder(),
                            isDense: true),
                        onChanged: provider.setInstitutionName,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              border: Border.all(color: Colors.black26),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: (provider.institutionLogoPath != null &&
                                    File(provider.institutionLogoPath!)
                                        .existsSync())
                                ? Image.file(
                                    File(provider.institutionLogoPath!),
                                    fit: BoxFit.contain)
                                : const Icon(Icons.image,
                                    color: Colors.black26),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _logoBusy ? null : _pickLogo,
                              icon: _logoBusy
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2))
                                  : const Icon(Icons.upload),
                              label: const Text('লোগো বাছুন'),
                            ),
                          ),
                          if (provider.institutionLogoPath != null)
                            IconButton(
                              tooltip: 'লোগো মুছুন',
                              icon: const Icon(Icons.delete_outline,
                                  color: Colors.red),
                              onPressed: _logoBusy
                                  ? null
                                  : () => provider.setInstitutionLogo(null),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'নাম ও লোগো অ্যাপ হেডার ও রিপোর্ট ফরমে দেখা যাবে',
                        style: TextStyle(fontSize: 11, color: Colors.black54),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(children: [
                        Icon(Icons.folder_copy, color: Colors.deepPurple),
                        SizedBox(width: 8),
                        Text('ফোল্ডার থেকে ডকুমেন্ট ইমপোর্ট',
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.bold)),
                      ]),
                      const SizedBox(height: 6),
                      const Text(
                        'ফাইলের নাম দাখিলা নম্বর হতে হবে (যেমন 281.jpg)। '
                        'ফোল্ডারের সব ফাইল একটা একটা করে সঠিক ছাত্রের স্লটে বসবে। '
                        'তিন ধরনের জন্য তিনবার ফোল্ডার বাছুন।',
                        style: TextStyle(fontSize: 11, color: Colors.black54),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _folderBusy
                            ? null
                            : () => _importFolder(DocType.PHOTO),
                        icon: const Icon(Icons.photo_camera),
                        label: const Text('ছবি ফোল্ডার ইমপোর্ট'),
                      ),
                      const SizedBox(height: 6),
                      OutlinedButton.icon(
                        onPressed: _folderBusy
                            ? null
                            : () => _importFolder(DocType.BIRTH),
                        icon: const Icon(Icons.description),
                        label: const Text('জন্মসনদ ফোল্ডার ইমপোর্ট'),
                      ),
                      const SizedBox(height: 6),
                      OutlinedButton.icon(
                        onPressed: _folderBusy
                            ? null
                            : () => _importFolder(DocType.FORM),
                        icon: const Icon(Icons.upload_file),
                        label: const Text('ফরম ফোল্ডার ইমপোর্ট'),
                      ),
                      if (_folderStatus.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(_folderStatus,
                            style: const TextStyle(
                                fontSize: 12, color: Colors.black87)),
                      ],
                      if (_folderBusy) ...[
                        const SizedBox(height: 6),
                        const LinearProgressIndicator(),
                        const Align(
                          alignment: Alignment.centerRight,
                          child: Text('বাতিল করতে ডায়ালগের "বাতিল" চাপুন',
                              style: TextStyle(fontSize: 11)),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('থিম',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      SegmentedButton<ThemeMode>(
                        segments: const [
                          ButtonSegment(
                              value: ThemeMode.system, label: Text('সিস্টেম')),
                          ButtonSegment(
                              value: ThemeMode.light, label: Text('লাইট')),
                          ButtonSegment(
                              value: ThemeMode.dark, label: Text('ডার্ক')),
                        ],
                        selected: {provider.themeMode},
                        onSelectionChanged: (s) =>
                            provider.setThemeMode(s.first),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('পাসপোর্ট ছবির রং',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Auto-enhancement'),
                        subtitle: const Text(
                            'মূল ছবি অপরিবর্তিত রেখে final JPEG-এ প্রয়োগ হবে'),
                        value: provider.isAutoEnhancementEnabled,
                        onChanged: provider.setAutoEnhancementEnabled,
                      ),
                      SegmentedButton<PassportPreset>(
                        segments: PassportPreset.values
                            .map((p) =>
                                ButtonSegment(value: p, label: Text(p.label)))
                            .toList(),
                        selected: {provider.passportPreset},
                        onSelectionChanged: provider.isAutoEnhancementEnabled
                            ? (value) => provider.setPassportPreset(value.first)
                            : null,
                      ),
                      const SizedBox(height: 10),
                      const Text('ডকুমেন্ট স্ক্যান — ডিফল্ট ফিল্টার',
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      SegmentedButton<DocumentFilterMode>(
                        segments: const [
                          ButtonSegment(
                              value: DocumentFilterMode.original,
                              label: Text('Original')),
                          ButtonSegment(
                              value: DocumentFilterMode.magic,
                              label: Text('Magic')),
                          ButtonSegment(
                              value: DocumentFilterMode.gray,
                              label: Text('Gray')),
                          ButtonSegment(
                              value: DocumentFilterMode.bw, label: Text('B&W')),
                        ],
                        selected: {provider.defaultDocFilter},
                        onSelectionChanged: (s) =>
                            provider.setDefaultDocFilter(s.first),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.contact_phone_outlined,
                          color: Colors.teal),
                      title: const Text('শিক্ষক তালিকা ও কল'),
                      subtitle: const Text(
                          'এক জায়গায় দুই কাজ — শিক্ষককে কল/হোয়াটসঅ্যাপ, '
                          'আর তালিকা যোগ/সম্পাদনা/মুছে ফেলা'),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const TeachersHubScreen()),
                      ),
                    ),
                    const Divider(height: 1),
                    Consumer<SyncService>(
                      builder: (context, sync, _) => SwitchListTile(
                        secondary:
                            const Icon(Icons.home_outlined, color: Colors.teal),
                        title: const Text(
                            'ওপেনিং পেজে «শিক্ষক তালিকা ও কল» দেখান'),
                        subtitle: const Text(
                            'বন্ধ করলে হোম-স্ক্রিনের আইকনটি লুকাবে — '
                            'সেটিংস থেকে যেকোনো সময় আবার চালু করা যাবে'),
                        value: sync.settings.showTeachersOnHome,
                        onChanged: (v) => sync.setShowTeachersOnHome(v),
                      ),
                    ),
                    const Divider(height: 1),
                    Consumer<SyncService>(
                      builder: (context, sync, _) => SwitchListTile(
                        secondary: Icon(Icons.fact_check_outlined,
                            color: Colors.cyan.shade700),
                        title: const Text(
                            'হাজিরা সেভের পরে অভিভাবক-নোটিশের প্রস্তাব'),
                        subtitle: const Text(
                            'অনুপস্থিত থাকলে WhatsApp বার্তার তালিকা খুলবে — '
                            'বন্ধ রাখলে নিজে থেকে কিছু খোলে না; হাজিরা সবসময় '
                            'ফোনে ও সার্ভারে সংরক্ষিত থাকে'),
                        value: sync.settings.attendanceNotifyPrompt,
                        onChanged: (v) => sync.setAttendanceNotifyPrompt(v),
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.lock_outline,
                          color: Colors.deepOrange),
                      title: const Text('কেস নোট PIN'),
                      subtitle: const Text(
                          'কেস নোট (রিপোর্ট ফরম) খোলার সময় পিন চাওয়া হবে — '
                          'সেট/পরিবর্তন/সরানো করুন'),
                      onTap: () => CaseNotesGuard.manageFromSettings(context),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: _importing
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.upload_file, color: Colors.teal),
                      title: const Text('JSON ফাইল থেকে ডাটা ইমপোর্ট'),
                      subtitle: const Text(
                          'ডিভাইস থেকে JSON ফাইল বেছে নিন। নতুন ডেটা পুরনোটার বদলে '
                          'বসবে — তোলা ছবি ও অ্যাপে সম্পাদিত রেকর্ডের তথ্য সংরক্ষিত থাকবে।'),
                      onTap: _importing ? null : _importJson,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.table_view, color: Colors.teal),
                      title: const Text('Excel ফাইল থেকে ডাটা ইমপোর্ট (.xlsx)'),
                      subtitle: const Text(
                          'কলাম হেডার (যেকোনো ক্রমে): DAKHILA, STU_NAME, CLASS_NAME, '
                          'FORIK_NO, FATHER_NAME, DAKHILA_YEAR। অ্যাপে সম্পাদিত '
                          'রেকর্ডের তথ্য সংরক্ষিত থাকবে।'),
                      onTap: _importing ? null : _importExcel,
                    ),
                    const Divider(height: 1),
                    // 📗 কোন কলাম-নামে ফাইল বানাবেন — কোড-মেলানো গাইড
                    ListTile(
                      leading: const Icon(Icons.menu_book, color: Colors.green),
                      title: const Text('📗 এক্সেল ইমপোর্ট গাইড (কলাম-নাম)'),
                      subtitle: const Text(
                          'কোন শিটে কোন কলাম কী নামে থাকবে — ছাত্র · ক্লাস · '
                          'প্রতিষ্ঠান · শিক্ষক/স্টাফ (ডাকাত-নাম ও টেমপ্লেটসহ)'),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const ImportGuideScreen()),
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.published_with_changes,
                          color: Colors.deepOrange),
                      title: const Text(
                          'Excel রাউন্ড-ট্রিপ আপডেট (En/Ar নাম ইত্যাদি)'),
                      subtitle: const Text(
                          'এক্সপোর্ট করা xlsx (Excel-এ পূর্ণ তথ্য) সম্পাদনা করে '
                          'ফেরত দিন — শুধু ভরা সেল কার্যকর হবে; দাখিলা মিলিয়ে '
                          'আপডেট হয় (নাম×৩-লিপি, পিতা-মাতা, মোবাইল, নম্বর, জন্ম-তথ্য)।'),
                      onTap: _importing ? null : _importRoundTrip,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.workspaces_outline,
                          color: Colors.teal),
                      title: const Text('মাস্টার ফাইল ইমপোর্ট (একাধিক শিট)'),
                      subtitle: const Text(
                          'মাদ্রাসার নিজের একটি xlsx — Institute · Classes · '
                          'Students শিট থেকে নাম, ক্লাস-ক্রম ও ছাত্র-তালিকা '
                          'আসে। আগে খসড়া দেখানো হয়, তারপর "হ্যাঁ" বললেই বসে।'),
                      onTap: _importing ? null : _importMasterFile,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading:
                          const Icon(Icons.groups_outlined, color: Colors.teal),
                      title: const Text('শিক্ষক-তালিকা ফাইল থেকে ইমপোর্ট'),
                      subtitle: const Text(
                          'আপনার মাদ্রাসার শিক্ষক-ফাইল (.xlsx) — ক্লাস-ভিত্তিক ও '
                          'প্রাতিষ্ঠানিক স্টাফ দুটোই পড়া হয়; শিক্ষকের ছবি অক্ষত থাকে।'),
                      onTap: _importing ? null : _importTeacherFile,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.drive_folder_upload,
                          color: Colors.teal),
                      title: const Text('Bulk ইমপোর্ট (ফাইলনাম থেকে)'),
                      subtitle: const Text(
                          'একসাথে অনেক ফাইল বাছুন — নাম হতে হবে '
                          'দাখিলা_টাইপ.ext (যেমন 281_BIRTH.pdf, 282_FORM.jpg)'),
                      onTap: _importing ? null : _bulkImport,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: _backingUp
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.backup, color: Colors.teal),
                      title: const Text('সব ডকুমেন্ট গ্যালারিতে ব্যাকআপ'),
                      subtitle: Text(_backupStatus.isEmpty
                          ? 'PHOTO, জন্মনিবন্ধন ও image ফরম গ্যালারির '
                              'Pictures/DakhilaCamera-তে কপি হবে '
                              '(uninstall করলেও থাকবে)'
                          : _backupStatus),
                      onTap: _backingUp ? null : _backupAll,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: _migrating
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.drive_file_move,
                              color: Colors.deepPurple),
                      title: const Text('স্টোরেজ সাজান (v2 ফোল্ডার)'),
                      subtitle: Text(_migrateStatus.isEmpty
                          ? 'পুরনো flat ছবিগুলো ছাত্র-প্রতি ফোল্ডারে গুছিয়ে দেবে '
                              '(ক্লাস/ফরিক/দাখিলা)'
                          : _migrateStatus),
                      onTap:
                          (_migrating || _backingUp) ? null : _migrateStorage,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: _recovering
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.restore, color: Colors.indigo),
                      title: const Text('পুরনো ছবি রিকভারি (গ্যালারি থেকে)'),
                      subtitle: Text(_recoverStatus.isEmpty
                          ? 'Fresh install/আপডেটের পর গ্যালারির কপি থেকে তোলা ছবি '
                              'ফিরিয়ে আনে — দাখিলা নম্বর মিলিয়ে'
                          : _recoverStatus),
                      onTap: (_recovering || _backingUp) ? null : _recover,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: _resetBusy
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.restart_alt, color: Colors.red),
                      title: const Text('🔄 নতুন মাদ্রাসা সেটআপ (রিসেট)'),
                      subtitle: Text(_resetStatus.isEmpty
                          ? 'তালিকা/ডক/শিক্ষক মুছে নতুন মাদ্রাসার তালিকা '
                              'ইমপোর্টের জন্য প্রস্তুত করুন — আগে অটো-ব্যাকআপ নেওয়া হয়'
                          : _resetStatus),
                      onTap: (_importing || _resetBusy) ? null : _resetMadrasa,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(children: [
                        Icon(Icons.folder_open, color: Colors.teal),
                        SizedBox(width: 8),
                        Text('আউটপুট ফোল্ডার',
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.bold)),
                      ]),
                      const SizedBox(height: 8),
                      SelectableText(
                        _folderPath.isEmpty ? '...' : _folderPath,
                        style: const TextStyle(
                            fontSize: 12, color: Colors.black87),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _openFolder,
                              icon: const Icon(Icons.folder_open),
                              label: const Text('ফোল্ডার খুলুন'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _copyPath,
                              icon: const Icon(Icons.copy),
                              label: const Text('পাথ কপি'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'প্রতিটি ছবি গ্যালারির Pictures/DakhilaCamera ফোল্ডারেও সেভ হয়।\n'
                        'টিপ: কিছু ফোনে File Manager "Android/data" ফোল্ডার দেখায় না — '
                        'তখন "পাথ কপি" করে ফাইল ম্যানেজারের অ্যাড্রেস বারে বসান।',
                        style: TextStyle(fontSize: 11, color: Colors.black54),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
