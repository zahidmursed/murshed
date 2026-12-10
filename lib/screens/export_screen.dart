import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/student_provider.dart';
import '../services/export_service.dart';
import '../utils/gallery_saver.dart';
import '../utils/id_card_pdf.dart';
import '../utils/task_controller.dart';
import '../widgets/pdf_actions_sheet.dart';
import '../widgets/task_progress_dialog.dart';

/// Phase 5A: অফিস এক্সপোর্ট — ZIP, Missing CSV, PDF প্রিন্ট শিট।
/// স্কোপ = মূল লিস্টের বর্তমান ফিল্টার (ক্লাস/ফরিক)।
class ExportScreen extends StatefulWidget {
  const ExportScreen({super.key});

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends State<ExportScreen> {
  String? _busy; // 'zip' | 'csv' | 'pdf'
  String _progressText = '';

  void _onProgress(int done, int total) {
    if (mounted) setState(() => _progressText = 'চলছে... $done/$total');
  }

  Future<void> _run(String kind) async {
    final provider = context.read<StudentProvider>();
    final classFilter =
        provider.selectedClass.isEmpty ? null : provider.selectedClass;
    final forikFilter =
        provider.selectedForik.isEmpty ? null : provider.selectedForik;
    // S6: ZIP/PDF/আইডি-কার্ড ফাইল-প্রতি লুপে চলে — তাই বাতিল করা যায়।
    // XLSX/CSV এক ফাইলে একবারেই তৈরি হয়, তাই ওখানে অগ্রগতি দেখানোই অর্থপূর্ণ।
    final cancellable = kind == 'zip' || kind == 'pdf' || kind == 'idcards';
    final overlay = Overlay.of(context, rootOverlay: true);
    final scopeStudents = provider.students.map(provider.withDocs).toList();
    final institutionName = provider.institutionName;
    final logoPath = provider.institutionLogoPath;
    setState(() {
      _busy = kind;
      _progressText = 'শুরু হচ্ছে...';
    });
    final task = TaskController(label: 'এক্সপোর্ট হচ্ছে...');
    try {
      final String? path;
      if (kind == 'idcards') {
        if (scopeStudents.isEmpty) {
          throw StateError('এই স্কোপে কোনো ছাত্র নেই');
        }
        path = await TaskRunner.run<String>(
          context: context,
          task: task,
          title: 'আইডি কার্ড PDF',
          work: () => IdCardPdf.exportBatch(
            overlay: overlay,
            students: scopeStudents,
            institutionName: institutionName,
            institutionLogoPath: logoPath,
            onProgress: _onProgress,
            task: task,
          ),
        );
      } else if (cancellable) {
        path = await TaskRunner.run<String>(
          context: context,
          task: task,
          title: kind == 'zip' ? 'ZIP এক্সপোর্ট' : 'PDF প্রিন্ট শিট',
          work: () => kind == 'zip'
              ? ExportService.exportZip(
                  classFilter: classFilter,
                  forikFilter: forikFilter,
                  onProgress: _onProgress,
                  task: task,
                )
              : ExportService.exportPdfSheet(
                  classFilter: classFilter,
                  forikFilter: forikFilter,
                  onProgress: _onProgress,
                  task: task,
                ),
        );
      } else if (kind == 'xlsx') {
        path = await ExportService.exportStudentsXlsx(
          classFilter: classFilter,
          forikFilter: forikFilter,
        );
      } else {
        path = await ExportService.exportMissingCsv(
          classFilter: classFilter,
          forikFilter: forikFilter,
        );
      }
      if (!mounted) return;
      setState(() {
        _busy = null;
        _progressText = '';
      });
      if (path == null) return; // ব্যবহারকারী বাতিল করেছেন
      if (kind == 'idcards') {
        await PdfActionsSheet.show(
          context,
          path: path,
          title: '${scopeStudents.length} জনের আইডি কার্ড তৈরি হয়েছে',
        );
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('সেভ হয়েছে: $path')),
      );
      final mime = switch (kind) {
        'zip' => 'application/zip',
        'xlsx' =>
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'csv' => 'text/csv',
        _ => 'application/pdf',
      };
      await GallerySaver.shareFile(path: path, mime: mime);
    } on StateError catch (e) {
      if (!mounted) return;
      setState(() => _busy = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (e) {
      debugPrint('Export failed: $e');
      if (!mounted) return;
      setState(() => _busy = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('এক্সপোর্ট ব্যর্থ: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('এক্সপোর্ট'),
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
                      const Text('স্কোপ',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      Text(provider.selectedClass.isEmpty &&
                              provider.selectedForik.isEmpty
                          ? 'সব ডেটা (কোনো ফিল্টার নেই)'
                          : '${provider.selectedClass.isEmpty ? 'সব ক্লাস' : provider.selectedClass} > '
                              '${provider.selectedForik.isEmpty ? 'সব ফরিক' : 'ফরিক ${provider.selectedForik}'}'),
                      const SizedBox(height: 4),
                      Text(
                        'মোট ${provider.total} • তোলা ${provider.captured} • বাকি ${provider.remaining}',
                        style: const TextStyle(color: Colors.black54),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'টিপ: মূল লিস্টে ক্লাস/ফরিক ফিল্টার করে এলে সেটাই স্কোপ হবে',
                        style: TextStyle(fontSize: 11, color: Colors.black54),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _tile(
                icon: Icons.table_view,
                color: Colors.green,
                title: 'Excel-এ পূর্ণ তথ্য (xlsx)',
                subtitle:
                    'নাম (বাংলা/ইংরেজি/আরবী), পিতা-মাতা, নম্বর, ঠিকানা, '
                    'ডক-স্ট্যাটাস — নির্বাচিত স্কোপে',
                busy: _busy == 'xlsx',
                progress: _busy == 'xlsx' ? _progressText : '',
                onTap: _busy != null ? null : () => _run('xlsx'),
              ),
              _tile(
                icon: Icons.folder_zip,
                color: Colors.teal,
                title: 'ZIP এক্সপোর্ট (সব ডক)',
                subtitle:
                    'ছাত্র-প্রতি ফোল্ডারে PHOTO/BIRTH/FORM + _reports (missing.csv, summary.txt)',
                busy: _busy == 'zip',
                progress: _busy == 'zip' ? _progressText : '',
                onTap: _busy != null ? null : () => _run('zip'),
              ),
              _tile(
                icon: Icons.description,
                color: Colors.deepOrange,
                title: 'Status Report (CSV)',
                subtitle:
                    'প্রতি ছাত্রের Photo/Birth/Form স্ট্যাটাস + MissingCount — Excel-এ খোলা যায়',
                busy: _busy == 'csv',
                progress: _busy == 'csv' ? _progressText : '',
                onTap: _busy != null ? null : () => _run('csv'),
              ),
              _tile(
                icon: Icons.badge_outlined,
                color: Colors.deepPurple,
                title: 'স্টুডেন্ট আইডি কার্ড (PDF)',
                subtitle:
                    'স্কোপের প্রত্যেকের কার্ড — A4-এ ৮টি করে, প্রকৃত মাপে '
                    '(৮৫.৬×৫৪ মিমি); প্রিন্ট/শেয়ার',
                busy: _busy == 'idcards',
                progress: _busy == 'idcards' ? _progressText : '',
                onTap: _busy != null ? null : () => _run('idcards'),
              ),
              _tile(
                icon: Icons.print,
                color: Colors.indigo,
                title: 'PDF প্রিন্ট শিট',
                subtitle: 'A4 পেজে ৯টি করে পাসপোর্ট ছবি + দাখিলা নম্বর',
                busy: _busy == 'pdf',
                progress: _busy == 'pdf' ? _progressText : '',
                onTap: _busy != null ? null : () => _run('pdf'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _tile({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required bool busy,
    required String progress,
    required VoidCallback? onTap,
  }) {
    return Card(
      child: ListTile(
        leading: busy
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(icon, color: color),
        title: Text(title),
        subtitle: Text(busy && progress.isNotEmpty ? progress : subtitle),
        onTap: onTap,
      ),
    );
  }
}
