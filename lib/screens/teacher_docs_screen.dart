import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/teacher.dart';
import '../models/teacher_document.dart';
import '../providers/teacher_provider.dart';
import '../services/sync_service.dart';
import '../widgets/teacher_avatar.dart';
import 'teacher_doc_camera_screen.dart';
import 'teacher_photo_screen.dart';

/// একজন শিক্ষকের **তিনটি ডকুমেন্ট** — ছবি, ভোটার আইডি, ফরম।
///
///
/// ছাত্রের `DocumentDashboardScreen`-এর মতো স্লট-ভিত্তিক স্ক্রিন, তবে:
/// * ছবির স্লট আগের ফিচার (ক্যামেরা-স্ক্রিন) ব্যবহার করে;
/// * ডক-স্ক্রিনটি ফোনের `DakhilaCamera/Teachers/<ক্লাস>/<ফরিক>/<টাইপ>/` ফোল্ডারে
///   লেখে;
/// * সাথে সার্ভার থেকে "নামান" (ক্লাউড-সিঙ্ক + sha256-যাচাই)।
class TeacherDocsScreen extends StatefulWidget {
  final TeacherInfo teacher;
  const TeacherDocsScreen({super.key, required this.teacher});

  @override
  State<TeacherDocsScreen> createState() => _TeacherDocsScreenState();
}

class _TeacherDocsScreenState extends State<TeacherDocsScreen> {
  TeacherWithDocs? _data;
  bool _loading = true;
  String? _busySlot;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = context.read<TeacherProvider>();
    await p.ensureLoaded();
    if (!mounted) return;
    // তালিকা-রো হালনাগাদ (নাম বদলানো হলে) — ডক-স্ক্রিনে সবচেয়ে সত্যি হবে
    final t =
        p.find(widget.teacher.className, widget.teacher.forik) ?? widget.teacher;
    final data = await p.loadWithDocs(t);
    if (!mounted) return;
    setState(() {
      _data = data;
      _loading = false;
    });
  }

  void _toast(String msg, {bool bad = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: bad ? Colors.red.shade700 : null,
      ));
  }

  /// ব্যস্ত-অবস্থা (স্পিনার) কোন স্লটে — স্লট-ভিত্তিক ব্যবহারের জন্য।
  String _slotKey(TeacherDocType t) => t.name;

  // ------------------------------------------------------------ কাজ ---

  Future<void> _capture(TeacherDocType type) async {
    final t = widget.teacher;
    final String? path;
    if (type == TeacherDocType.PHOTO) {
      // ছবির নিজস্ব ক্যামেরা-স্ক্রিন (পাসপোর্ট-মোড)
      path = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => TeacherPhotoScreen(teacher: t)),
      );
    } else {
      // ডকুমেন্ট — পুরো পেজ, ক্রপ ছাড়া
      path = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => TeacherDocCameraScreen(teacher: t, type: type),
        ),
      );
    }
    if (path == null || !mounted) return;
    await _apply(type, path, 'ছবি সেভ হয়েছে');
  }

  Future<void> _pickFile(TeacherDocType type) async {
    try {
      final files = await FilePicker.pickFiles(
        type: type == TeacherDocType.FORM ? FileType.any : FileType.image,
      );
      if (files.isEmpty) return;
      final p = files.first.path;
      if (p == null) return;
      await _apply(type, p, 'ফাইল সেভ হয়েছে');
    } catch (e) {
      _toast('ফাইল বাছাই ব্যর্থ: $e', bad: true);
    }
  }

  /// ক্যামেরা/গ্যালারির ফাইল বসায় (সার্ভারে যাওয়ার অপেক্ষায়)।
  Future<void> _apply(TeacherDocType type, String srcPath, String okMsg) async {
    setState(() => _busySlot = _slotKey(type));
    final ok = await context
        .read<TeacherProvider>()
        .setDoc(widget.teacher, type, srcPath);
    // ক্যামেরার অস্থায়ী প্রিভিউ-ফাইল — কপি হওয়ার পর মুছে ফেলা
    if (srcPath.contains('teacher_doc_')) {
      try {
        final f = File(srcPath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() => _busySlot = null);
    _toast(ok ? okMsg : 'সেভ করা যায়নি', bad: !ok);
    if (ok) await _load();
  }

  Future<void> _view(TeacherDocType type) async {
    final path = _pathOf(type);
    if (path == null || !mounted) return;
    if (path.toLowerCase().endsWith('.pdf')) {
      _toast('PDF ফাইল — ফোনের ফাই-অ্যাপে খুলুন');
      return;
    }
    // ছাত্রের ImageViewerScreen ছাত্র-নির্দিষ্ট, তাই শিক্ষকের ডকের জন্য সরল
    // ফুল-স্ক্রিন প্রিভিউ (জুম করা যায়)
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            Center(
              child: InteractiveViewer(
                maxScale: 6,
                child: Image.file(File(path), fit: BoxFit.contain),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton(
                icon: const Icon(Icons.close, color: Colors.white),
                onPressed: () => Navigator.pop(ctx),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 24,
              child: Center(
                child: Text('${widget.teacher.displayName} — ${type.label}',
                    style: const TextStyle(color: Colors.white70)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _delete(TeacherDocType type) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${type.label} মুছে ফেলবেন?'),
        content: const Text(
            'ফাইলটি ফোন থেকে মুছে যাবে। সার্ভারে থাকলে পরে আবার নামানো যাবে।'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('থাক')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('মুছুন')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await context.read<TeacherProvider>().clearDoc(widget.teacher, type);
    if (!mounted) return;
    _toast('${type.label} মোছা হয়েছে');
    await _load();
  }
  Future<void> _download(TeacherDocType type) async {
    setState(() => _busySlot = _slotKey(type));
    try {
      final f = await context
          .read<SyncService>()
          .downloadTeacherDoc(type, only: type);
      if (!mounted) return;
      setState(() => _busySlot = null);
      if (f == null) {
        _toast('সার্ভারে এই ডকুমেন্ট নেই', bad: true);
      } else {
        _toast('${type.label} নামানো হয়েছে');
        await _load();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busySlot = null);
      _toast('নামানো যায়নি: $e', bad: true);
    }
  }

  /// স্লটের ফাইল-পথ (ছবি `teachers`, বাকি `teacher_docs` থেকে)।
  String? _pathOf(TeacherDocType type) {
    final d = _data;
    if (d == null) return null;
    if (type == TeacherDocType.PHOTO) {
      final p = d.photoPath ?? '';
      return p.isEmpty ? null : p;
    }
    final doc = d.docs[type];
    if (doc == null || doc.filePath.isEmpty) return null;
    return doc.filePath;
  }

  // ------------------------------------------------------------ UI ---

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      appBar: AppBar(
        title: const Text('শিক্ষকের ডকুমেন্ট'),
        bottom: d == null
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(3),
                child: LinearProgressIndicator(value: d.progress),
              ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
              children: [
                _header(d!),
                const SizedBox(height: 8),
                for (final t in TeacherDocType.values) ...[
                  _slot(t),
                  const SizedBox(height: 10),
                ],
              ],
            ),
    );
  }

  Widget _header(TeacherWithDocs d) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            TeacherAvatar(d.teacher, radius: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(d.teacher.displayName,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold)),
                  Text(
                    '${d.teacher.className}'
                    '${d.teacher.forik.isEmpty ? '' : ' · ফরিক ${d.teacher.forik}'}',
                    style: const TextStyle(color: Colors.black54, fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  Text('${d.completedCount}/3 টি সংগ্রহ',
                      style: const TextStyle(
                          fontSize: 12, color: Colors.black45)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
  Widget _slot(TeacherDocType type) {
    final d = _data!;
    final busy = _busySlot == _slotKey(type);
    final isPhoto = type == TeacherDocType.PHOTO;
    final doc = isPhoto ? null : d.docs[type];
    final path = _pathOf(type) ?? '';
    final has = path.isNotEmpty;
    final state = isPhoto ? (d.photoSyncState ?? 'local') : (doc?.syncState ?? '');
    final cloud = state == 'cloud';
    final pending = !isPhoto && (doc?.isPending ?? false);
    final missing = has && !File(path).existsSync();

    final icon = switch (type) {
      TeacherDocType.PHOTO => Icons.person,
      TeacherDocType.VOTER_ID => Icons.badge,
      TeacherDocType.FORM => Icons.description,
    };

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: Theme.of(context).primaryColor),
                const SizedBox(width: 8),
                Text(type.label,
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.bold)),
                const SizedBox(width: 8),
                if (has)
                  _badge(
                    cloud
                        ? 'সার্ভারে'
                        : (pending ? 'আপলোড বাকি' : 'সিঙ্ক হয়েছে'),
                    cloud
                        ? Colors.orange
                        : (pending ? Colors.amber : Colors.green),
                  )
                else
                  _badge('নেই', Colors.grey),
                const Spacer(),
                if (busy)
                  const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2)),
              ],
            ),
            const SizedBox(height: 8),
            if (has)
              _thumb(path, type)
            else
              Container(
                height: 90,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Center(
                  child:
                      Icon(Icons.add_a_photo_outlined, size: 30, color: Colors.black38),
                ),
              ),
            if (missing)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('ফাইলটি ফোনে পাওয়া যায়নি — নতুন করে সংগ্রহ করুন',
                    style: TextStyle(color: Colors.red, fontSize: 12)),
              ),
            if (!isPhoto && (doc?.capturedAt ?? '') != '')
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('তোলা হয়েছে: ${_pretty(doc!.capturedAt!)}',
                    style: const TextStyle(color: Colors.black45, fontSize: 12)),
              ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _btn(Icons.photo_camera,
                    isPhoto ? 'ছবি তুলুন' : 'ক্যামেরা', busy ? null : () => _capture(type)),
                _btn(Icons.upload_file, 'ফাইল বাছুন',
                    busy ? null : () => _pickFile(type)),
                if (has)
                  _btn(Icons.visibility, 'দেখুন',
                      busy ? null : () => _view(type)),
                if (has)
                  _btn(Icons.delete_outline, 'মুছুন',
                      busy ? null : () => _delete(type)),
                if (cloud)
                  _btn(Icons.cloud_download, 'সার্ভার থেকে নামান',
                      busy ? null : () => _download(type)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _thumb(String path, TeacherDocType type) {
    final isPdf = path.toLowerCase().endsWith('.pdf');
    return GestureDetector(
      onTap: () => _view(type),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          height: 130,
          width: double.infinity,
          child: isPdf
              ? Container(
                  color: Colors.white,
                  child: const Center(
                    child:
                        Icon(Icons.picture_as_pdf, size: 46, color: Colors.red),
                  ),
                )
              : Image.file(
                  File(path),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const Center(
                      child: Icon(Icons.broken_image, size: 34)),
                ),
        ),
      ),
    );
  }

  Widget _badge(String text, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(text,
            style: TextStyle(
                fontSize: 11, color: c, fontWeight: FontWeight.w600)),
      );

  Widget _btn(IconData icon, String label, VoidCallback? onTap) =>
      OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 18),
        label: Text(label, style: const TextStyle(fontSize: 12)),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          minimumSize: const Size(0, 36),
        ),
      );

  static String _pretty(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    String two(int n) => n.toString().padLeft(2, '0');
    const mon = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    return '${d.day} ${mon[d.month - 1]} ${d.year}, '
        '${two(d.hour % 12 == 0 ? 12 : d.hour % 12)}:${two(d.minute)} '
        '${d.hour < 12 ? 'AM' : 'PM'}';
  }
}
