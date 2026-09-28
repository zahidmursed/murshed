import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/teacher.dart';
import '../providers/student_provider.dart';
import '../providers/teacher_provider.dart';
import '../services/sync_service.dart';
import '../services/teacher_directory.dart';
import '../widgets/teacher_avatar.dart';
import 'teacher_docs_screen.dart';
import 'teacher_photo_screen.dart';

/// শিক্ষক-তালিকা ম্যানেজ স্ক্রিন (স্তর ৪) — অ্যাপের ভেতরেই শিক্ষক
/// যোগ/সম্পাদনা/মুছে ফেলা; DB-র `teachers` টেবিলে সংরক্ষিত।
/// রিপোর্ট ফরম স্বয়ংক্রিয়ভাবে হালনাগাদ শিক্ষক দেখায়।
class TeacherManageScreen extends StatefulWidget {
  const TeacherManageScreen({super.key});

  @override
  State<TeacherManageScreen> createState() => _TeacherManageScreenState();
}

class _TeacherManageScreenState extends State<TeacherManageScreen> {
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    // প্রথম খোলায় DB থেকে লোড (idempotent)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<TeacherProvider>().ensureLoaded();
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tProv = context.watch<TeacherProvider>();
    final q = TeacherDirectory.normText(_search.text).toLowerCase();
    final all = tProv.teachers;
    final filtered = q.isEmpty
        ? all
        : all
            .where((t) =>
                t.className.toLowerCase().contains(q) ||
                t.nameBn.toLowerCase().contains(q) ||
                t.nameEn.toLowerCase().contains(q) ||
                t.mobile.contains(q) ||
                t.department.toLowerCase().contains(q) ||
                t.designation.toLowerCase().contains(q))
            .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('শিক্ষক তালিকা'),
        backgroundColor: Colors.teal,
        actions: [
          IconButton(
            tooltip: 'বান্ডল এক্সেল থেকে পুনরুদ্ধার',
            icon: const Icon(Icons.restore),
            onPressed: () => _confirmRestore(),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showEditDialog(),
        icon: const Icon(Icons.person_add),
        label: const Text('নতুন শিক্ষক'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: TextField(
              controller: _search,
              decoration: InputDecoration(
                hintText: 'ক্লাস/নাম/মোবাইল দিয়ে খুঁজুন',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                  tProv.loaded ? 'মোট এন্ট্রি: ${all.length}' : 'লোড হচ্ছে...',
                  style: const TextStyle(fontSize: 12, color: Colors.black54)),
            ),
          ),
          Expanded(
            child: !tProv.loaded
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? const Center(
                        child: Text('কোনো শিক্ষক পাওয়া যায়নি',
                            style: TextStyle(color: Colors.black54)))
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 88),
                        itemCount: filtered.length,
                        itemBuilder: (context, i) {
                          final t = filtered[i];
                          return ListTile(
                            leading: TeacherAvatar(t, radius: 22),
                            title: Text(t.displayName,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600)),
                            subtitle: Text(
                              'ক্লাস: ${t.className}'
                              '${t.forik.isEmpty ? '' : ' · ফরিক: ${t.forik}'}'
                              // বাকি তথ্য এক লাইনে — ListTile ৩ লাইনের সীমার ভেতরে
                              '${_metaLine(t)}'
                              '${_photoNote(t)}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            isThreeLine: _metaLine(t).isNotEmpty ||
                                _photoNote(t).isNotEmpty,
                            onTap: () => _photoSheet(t),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'ছবি',
                                  icon: Icon(
                                    t.needsPhotoDownload
                                        ? Icons.cloud_download
                                        : (t.hasLocalPhoto
                                            ? Icons.photo_camera
                                            : Icons.add_a_photo_outlined),
                                    color: t.needsPhotoDownload
                                        ? Colors.blue
                                        : Colors.teal,
                                  ),
                                  onPressed: () => _photoSheet(t),
                                ),
                                IconButton(
                                  tooltip: 'সম্পাদনা',
                                  icon: const Icon(Icons.edit,
                                      color: Colors.teal),
                                  onPressed: () => _showEditDialog(existing: t),
                                ),
                                IconButton(
                                  tooltip: 'মুছে ফেলুন',
                                  icon: const Icon(Icons.delete_outline,
                                      color: Colors.redAccent),
                                  onPressed: () => _confirmDelete(t),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  /// বিভাগ/পদবি/UID/মোবাইল — এক লাইনে জোড়া দিয়ে (ListTile ৩ লাইনের সীমা
  /// রাখতে)। সব খালি হলে খালি স্ট্রিং — নইলে অযথা ফাঁকা লাইন বসত।
  String _metaLine(TeacherInfo t) {
    final parts = <String>[
      if (t.department.isNotEmpty) 'বিভাগ: ${t.department}',
      if (t.designation.isNotEmpty) 'পদবি: ${t.designation}',
      if (t.uid != null) 'UID: ${t.uid}',
      if (t.mobile.isNotEmpty) 'মোবাইল: ${t.mobile}',
    ];
    return parts.isEmpty ? '' : '\n${parts.join(' · ')}';
  }

  /// ছবি-অবস্থার ছোট নোট (সাব-টাইটেলে) — সার্ভারের অবস্থা বোঝাতে।
  String _photoNote(TeacherInfo t) {
    if (t.needsPhotoDownload) return '\n☁️ সার্ভারে নতুন ছবি আছে';
    if (t.isPhotoPending) return '\n⏳ ছবি সার্ভারে পাঠানোর অপেক্ষায়';
    return '';
  }

  /// ছবি-অ্যাকশন শীট — ক্যামেরা / গ্যালারি / সার্ভার থেকে আনুন / মুছুন।
  Future<void> _photoSheet(TeacherInfo t) async {
    final hasLocal = t.hasLocalPhoto;
    final canDownload = t.needsPhotoDownload;
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: TeacherAvatar(t, radius: 22),
              title: Text(t.displayName,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('ক্লাস: ${t.className}'
                  '${t.forik.isEmpty ? '' : ' · ফরিক: ${t.forik}'}'),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.photo_camera, color: Colors.teal),
              title: const Text('ক্যামেরায় ছবি তুলুন'),
              onTap: () => Navigator.pop(sheetContext, 'camera'),
            ),
            ListTile(
              leading: const Icon(Icons.folder_copy_outlined),
              title: const Text('সব ডকুমেন্ট (ছবি · ভোটার আইডি · ফরম)'),
              subtitle: const Text('তিনটি স্লট একসাথে — ক্যামেরা/গ্যালারি/সিঙ্ক'),
              onTap: () => Navigator.pop(sheetContext, 'docs'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('শুধু ছবি তুলুন'),
              onTap: () => Navigator.pop(sheetContext, 'camera'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('গ্যালারি থেকে ছবি নিন'),
              onTap: () => Navigator.pop(sheetContext, 'gallery'),
            ),
            if (canDownload)
              ListTile(
                leading: const Icon(Icons.cloud_download, color: Colors.blue),
                title: const Text('সার্ভার থেকে ছবি আনুন'),
                subtitle: Text(t.photoServerAt == null
                    ? 'সার্ভারে নতুন ছবি আছে'
                    : 'সার্ভার: ${t.photoServerAt!.substring(0, 16)}'),
                onTap: () => Navigator.pop(sheetContext, 'download'),
              ),
            if (hasLocal)
              ListTile(
                leading: const Icon(Icons.open_in_full),
                title: const Text('ছবি দেখুন'),
                onTap: () => Navigator.pop(sheetContext, 'view'),
              ),
            if (hasLocal)
              ListTile(
                leading:
                    const Icon(Icons.delete_outline, color: Colors.redAccent),
                title: const Text('ছবি মুছে ফেলুন'),
                subtitle: t.hasServerPhoto
                    ? const Text('সার্ভারের ছবি মুছবে না',
                        style: TextStyle(fontSize: 12))
                    : null,
                onTap: () => Navigator.pop(sheetContext, 'delete'),
              ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'camera':
        await _capturePhoto(t);
        break;
      case 'gallery':
        await _pickFromGallery(t);
        break;
      case 'download':
        await _downloadFromServer(t);
        break;
      case 'view':
        _viewPhoto(t);
        break;
      case 'docs':
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => TeacherDocsScreen(teacher: t)),
        );
        if (mounted) setState(() {});
        break;
      case 'delete':
        await _clearPhoto(t);
        break;
    }
  }

  Future<void> _capturePhoto(TeacherInfo t) async {
    final path = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => TeacherPhotoScreen(teacher: t)),
    );
    if (path == null || !mounted) return;
    await _applyPhoto(t, path);
  }

  Future<void> _pickFromGallery(TeacherInfo t) async {
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(type: FileType.image);
    } catch (e) {
      _toast('গ্যালারি খোলা যায়নি: $e', bad: true);
      return;
    }
    final src = files.isEmpty ? null : files.first.path;
    if (src == null || !mounted) return;
    await _applyPhoto(t, src);
  }

  /// ক্যামেরা/গ্যালারির ছবি ফোনে বসায় (সার্ভারে যাওয়ার অপেক্ষায়)।
  Future<void> _applyPhoto(TeacherInfo t, String srcPath) async {
    final ok = await context.read<TeacherProvider>().setPhoto(t, srcPath);
    // অস্থায়ী ফাইল (ক্যামেরা প্রিভিউ থেকে এসেছে) — কপি হওয়ার পর মুছে ফেলা
    if (srcPath.contains('teacher_photo')) {
      try {
        final f = File(srcPath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    if (!mounted) return;
    _toast(ok ? 'ছবি সেব হয়েছে' : 'ছবি সেব করা যায়নি', bad: !ok);
  }

  /// সার্ভার থেকে ছবি নামায় (sha যাচাই সহ)।
  Future<void> _downloadFromServer(TeacherInfo t) async {
    final report =
        await context.read<SyncService>().importTeacherPhotos(only: t);
    if (!mounted) return;
    final msg = report.note.isNotEmpty
        ? report.note
        : 'ছবি আনা হয়েছে ${report.imported}টি'
            '${report.failed > 0 ? ' · ব্যর্থ ${report.failed}' : ''}';
    _toast(msg, bad: report.imported == 0);
  }

  void _viewPhoto(TeacherInfo t) {
    final path = t.photoPath;
    if (path == null || path.isEmpty) return;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(t.displayName,
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 16)),
            ),
            Flexible(child: Image.file(File(path), fit: BoxFit.contain)),
            Padding(
              padding: const EdgeInsets.all(8),
              child: TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('বন্ধ'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _clearPhoto(TeacherInfo t) async {
    final ok = await context.read<TeacherProvider>().clearPhoto(t);
    if (!mounted) return;
    _toast(ok ? 'ছবি মুছে ফেলা হয়েছে' : 'মুছে ফেলা যায়নি', bad: !ok);
  }

  void _toast(String msg, {bool bad = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: bad ? Colors.red.shade700 : null,
    ));
  }

  void _confirmDelete(TeacherInfo t) {
    showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('শিক্ষক মুছে ফেলবেন?'),
        content: Text('${t.displayName}\nক্লাস: ${t.className}'
            '${t.forik.isEmpty ? '' : ' · ফরিক: ${t.forik}'}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('না'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('হ্যাঁ, মুছুন'),
          ),
        ],
      ),
    ).then((ok) async {
      if (ok != true || !mounted) return;
      final tProv = context.read<TeacherProvider>();
      final done = await tProv.delete(t.className, t.forik);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(done ? 'শিক্ষক মুছে ফেলা হয়েছে' : 'মুছে ফেলা যায়নি'),
      ));
    });
  }

  void _confirmRestore() {
    showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('বান্ডল ডেটা পুনরুদ্ধার?'),
        content: const Text(
            'বর্তমান শিক্ষক-তালিকা মুছে অ্যাপের সাথে আসা এক্সেল থেকে '
            'নতুন করে ভরা হবে। আপনার করা পরিবর্তন হারাবে।'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('না'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('হ্যাঁ, পুনরুদ্ধার'),
          ),
        ],
      ),
    ).then((ok) async {
      if (ok != true || !mounted) return;
      final count = await context.read<TeacherProvider>().restoreSeed();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('✅ $count জন শিক্ষক পুনরুদ্ধার হয়েছে'),
      ));
    });
  }

  Future<void> _showEditDialog({TeacherInfo? existing}) {
    final classCtl = TextEditingController(text: existing?.className ?? '');
    final forikCtl = TextEditingController(text: existing?.forik ?? '');
    final bnCtl = TextEditingController(text: existing?.nameBn ?? '');
    final enCtl = TextEditingController(text: existing?.nameEn ?? '');
    final mobCtl = TextEditingController(text: existing?.mobile ?? '');
    // প্রাতিষ্ঠানিক তথ্য (Teacher_info.xlsx সিড/সম্পাদনার জন্য)
    final uidCtl = TextEditingController(
        text: existing?.uid == null ? '' : '${existing!.uid}');
    final deptCtl = TextEditingController(text: existing?.department ?? '');
    final desigCtl = TextEditingController(text: existing?.designation ?? '');

    String? validate() {
      if (TeacherDirectory.normText(classCtl.text).isEmpty) {
        return 'ক্লাসের নাম দিন (ছাত্রের ক্লাসের সাথে হুবহু মিলতে হবে)';
      }
      if (TeacherDirectory.normText(bnCtl.text).isEmpty &&
          TeacherDirectory.normText(enCtl.text).isEmpty) {
        return 'শিক্ষকের নাম (বাংলা বা ইংরেজি) দিন';
      }
      if (mobCtl.text.trim().isNotEmpty &&
          TeacherDirectory.normMobile(mobCtl.text).isEmpty) {
        return 'মোবাইল নম্বর সঠিক নয়';
      }
      final uidRaw = uidCtl.text.trim();
      if (uidRaw.isNotEmpty && int.tryParse(uidRaw) == null) {
        return 'UID সংখ্যায় হতে হবে (যেমন: 132)';
      }
      return null;
    }

    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(existing == null ? 'নতুন শিক্ষক' : 'শিক্ষক সম্পাদনা'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: classCtl,
                decoration: InputDecoration(
                  labelText: 'ক্লাসের নাম *',
                  hintText: 'যেমন: হিফয সবকী',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: IconButton(
                    tooltip: 'ক্লাস-তালিকা থেকে বাছুন',
                    icon: const Icon(Icons.arrow_drop_down),
                    onPressed: () async {
                      final classes =
                          dialogContext.read<StudentProvider>().classes;
                      final picked = await showModalBottomSheet<String>(
                        context: dialogContext,
                        builder: (_) => SafeArea(
                          child: classes.isEmpty
                              ? const Padding(
                                  padding: EdgeInsets.all(24),
                                  child: Text('ক্লাস-তালিকা খালি'),
                                )
                              : ListView(
                                  shrinkWrap: true,
                                  children: classes
                                      .map((c) => ListTile(
                                            title: Text(c),
                                            onTap: () =>
                                                Navigator.pop(dialogContext, c),
                                          ))
                                      .toList(),
                                ),
                        ),
                      );
                      if (picked != null) classCtl.text = picked;
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: forikCtl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'ফরিক (খালি = পুরো ক্লাস)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: bnCtl,
                decoration: const InputDecoration(
                  labelText: 'নাম (বাংলা) *',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: enCtl,
                decoration: const InputDecoration(
                  labelText: 'নাম (ইংরেজি)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: mobCtl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'মোবাইল (01XXXXXXXXX)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: uidCtl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'UID (প্রাতিষ্ঠানিক নম্বর)',
                  hintText: 'যেমন: ১৩২',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: deptCtl,
                decoration: const InputDecoration(
                  labelText: 'বিভাগ',
                  hintText: 'যেমন: কিতাব বিভাগ',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: desigCtl,
                decoration: const InputDecoration(
                  labelText: 'পদবি',
                  hintText: 'যেমন: মুহাদ্দিস',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('বাতিল'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.save),
            label: const Text('সংরক্ষণ'),
            onPressed: () async {
              final err = validate();
              if (err != null) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(err)));
                return;
              }
              final ok = await dialogContext
                  .read<TeacherProvider>()
                  .upsert(TeacherInfo(
                    uid: int.tryParse(uidCtl.text.trim()),
                    className: classCtl.text,
                    forik: forikCtl.text,
                    nameBn: bnCtl.text,
                    nameEn: enCtl.text,
                    mobile: mobCtl.text,
                    department: deptCtl.text,
                    designation: desigCtl.text,
                  ));
              if (!dialogContext.mounted) return;
              Navigator.pop(dialogContext);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(ok
                        ? '✅ শিক্ষকের তথ্য সংরক্ষিত'
                        : 'সংরক্ষণ করা যায়নি')));
              }
            },
          ),
        ],
      ),
    );
  }
}
