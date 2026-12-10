import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:path_provider/path_provider.dart';

import '../models/document.dart';
import '../models/teacher_document.dart';

/// Phase 6: ছাত্র-প্রতি ফোল্ডার স্টোরেজ (v2 লেআউট)।
/// `<app-dir>/DakhilaCamera/v2/<ক্লাস>/Forik_<n>/<দাখিলা>/PHOTO/<দাখিলা>.jpg`
class StorageService {
  StorageService._();

  /// টেস্টে বেস-ডিরেক্টরি ওভাররাইড (path_provider টেস্টে কাজ করে না)।
  @visibleForTesting
  static Directory? testBaseDir;

  static Future<Directory> _baseDir() async {
    if (testBaseDir != null) return testBaseDir!;
    return await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
  }

  static String _sanitize(String name) =>
      name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();

  /// ডকুমেন্ট ফাইলের নাম শুধু দাখিলা নম্বর: 281.jpg.
  /// টাইপ আলাদা ফোল্ডারে থাকে, তাই একই নামের তিন ফাইলে সংঘর্ষ হয় না।
  static String fileName(String dakhila, String ext) =>
      '${_sanitize(dakhila)}.${ext.toLowerCase()}';

  static String documentFolderName(DocType type) => type.name;

  /// ছাত্রের ফোল্ডার (অ্যাপ ডিরেক্টরির ভিতরে) — না থাকলে তৈরি করে।
  static Future<Directory> getStudentFolder(
      String className, String forik, String dakhila) async {
    final appDir = await _baseDir();
    final dir = Directory([
      appDir.path,
      'DakhilaCamera',
      'v2',
      _sanitize(className.isEmpty ? 'Unknown' : className),
      'Forik_${_sanitize(forik.isEmpty ? '0' : forik)}',
      _sanitize(dakhila),
    ].join('/'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// ডকুমেন্ট ফাইলের পূর্ণ পাথ (ফোল্ডার তৈরি করে)।
  static Future<String> documentPath(String className, String forik,
      String dakhila, DocType type, String ext) async {
    final studentFolder = await getStudentFolder(className, forik, dakhila);
    final folder =
        Directory('${studentFolder.path}/${documentFolderName(type)}');
    if (!await folder.exists()) await folder.create(recursive: true);
    return '${folder.path}/${fileName(dakhila, ext)}';
  }

  /// documentPath-এর হালকা রকম — শুধু পাথ হিসাব করে, কোনো ফোল্ডার তৈরি করে না।
  /// সেলফ-হিল/যাচাইয়ের জন্য; ফাইল লেখার আগে documentPath ব্যবহার করুন।
  static Future<String> peekDocumentPath(String className, String forik,
      String dakhila, DocType type, String ext) async {
    final appDir = await _baseDir();
    return [
      appDir.path,
      'DakhilaCamera',
      'v2',
      _sanitize(className.isEmpty ? 'Unknown' : className),
      'Forik_${_sanitize(forik.isEmpty ? '0' : forik)}',
      _sanitize(dakhila),
      documentFolderName(type),
      fileName(dakhila, ext),
    ].join('/');
  }

  /// হারিয়ে-যাওয়া ডকুমেন্ট-ফাইলের পথ আবার খোঁজা (স্ব-নিরাময়)।
  ///
  /// কখন দরকার: DB-র `file_path` বাসি (পুরনো ইনস্টল/ব্যাকআপ-রিস্টোর, অথবা
  /// দাখিলা-সারিতে ক্লাস/ফরিক বদল) অথচ ফাইলটি আসলে ডিস্কে আছে। অ্যাপ আগে
  /// এমন ডক চিরকাল `failed` করে রাখত — ফাইলটা হাতের কাছে থেকেও সার্ভারে
  /// যেত না।
  ///
  /// অনুক্রম: ১) ছাত্রের **বর্তমান** ক্লাস/ফরিক থেকে প্রত্যাশিত পাথ (সব
  /// গ্রহণযোগ্য এক্সটেনশন); ২) না-পেলে v2-গাছ ঘুরে `<দাখিলা>/<TYPE>/`
  /// ফোল্ডারের যেকোনো বৈধ ফাইল (ক্লাস/ফরিক অন্য জায়গায় চলে গেলে)।
  /// ফাইল পেলে তার পাথ, নইলে null (DB কিছুই বদলায় না — কলার ঠিক করে)।
  static Future<String?> findDocumentFile(
    String dakhila,
    DocType type, {
    String className = '',
    String forik = '',
  }) async {
    if (dakhila.trim().isEmpty) return null;
    // ১) প্রত্যাশিত পাথ — ext ভেদে (DB-র ext ভুল/পুরনো হতে পারে)
    if (className.isNotEmpty || forik.isNotEmpty) {
      for (final ext in type.allowedExtensions) {
        final p = await peekDocumentPath(className, forik, dakhila, type, ext);
        if (await File(p).exists()) return p;
      }
    }
    // ২) v2-গাছ: v2/<ক্লাস>/Forik_<n>/<দাখিলা>/<TYPE>/*
    final appDir = await _baseDir();
    final root = Directory('${appDir.path}/DakhilaCamera/v2');
    if (!await root.exists()) return null;
    try {
      await for (final cls in root.list(followLinks: false)) {
        if (cls is! Directory) continue;
        await for (final fr in cls.list(followLinks: false)) {
          if (fr is! Directory) continue;
          final student = Directory('${fr.path}/${_sanitize(dakhila)}');
          if (!await student.exists()) continue;
          final typeDir =
              Directory('${student.path}/${documentFolderName(type)}');
          if (!await typeDir.exists()) continue;
          await for (final f in typeDir.list(followLinks: false)) {
            if (f is! File) continue;
            final dot = f.path.lastIndexOf('.');
            final ext =
                dot >= 0 ? f.path.substring(dot + 1).toLowerCase() : '';
            if (type.allowedExtensions.contains(ext)) return f.path;
          }
        }
      }
    } catch (e) {
      debugPrint('findDocumentFile: $e');
    }
    return null;
  }

  /// রিভিউ/ম্যানুয়াল ক্রপের জন্য মূল capture অস্থায়ীভাবে রাখা হয়।
  /// এটি final student document নয় এবং OS-এর temporary storage পরিষ্কার করতে পারে।
  static Future<String> temporaryCapturePath(String dakhila) async {
    final temp = await getTemporaryDirectory();
    final dir = Directory('${temp.path}/DakhilaCamera/raw');
    if (!await dir.exists()) await dir.create(recursive: true);
    // ফিক্স: ক্যাপচারের পরে অ্যাপ মাঝপথে বন্ধ হলে raw ফাইল জমতে থাকত —
    // ১ ঘণ্টার পুরনো ফাইল মুছে দেই (চলমান review/crop-এর ফাইল অক্ষত থাকে)।
    try {
      final cutoff = DateTime.now().subtract(const Duration(hours: 1));
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final stat = await entity.stat();
        if (stat.modified.isBefore(cutoff)) await entity.delete();
      }
    } catch (_) {}
    return '${dir.path}/${_sanitize(dakhila)}_${DateTime.now().millisecondsSinceEpoch}.jpg';
  }

  /// সম্পাদনার (নেটিভ uCrop) আগে ASCII-নিরাপদ অস্থায়ী সোর্স পাথ দেয় —
  /// v2 পাথে বাংলা/স্পেস থাকলে নেটিভ এডিটর ক্র্যাশ করতে পারে।
  static Future<String> temporaryCropSource(String dakhila) async {
    final temp = await getTemporaryDirectory();
    final dir = Directory('${temp.path}/DakhilaCamera/crop_src');
    if (!await dir.exists()) await dir.create(recursive: true);
    return '${dir.path}/${_sanitize(dakhila)}_${DateTime.now().millisecondsSinceEpoch}.jpg';
  }

  /// প্রতিষ্ঠানের লোগো branding ফোল্ডারে কপি করে (আগের লোগো মুছে)।
  /// রিটার্ন: নতুন পাথ (ব্যর্থ হলে null)।
  static Future<String?> saveLogo(String srcPath) async {
    try {
      final src = File(srcPath);
      if (!await src.exists()) return null;
      final appDir = await _baseDir();
      final dir = Directory('${appDir.path}/DakhilaCamera/branding');
      if (!await dir.exists()) await dir.create(recursive: true);
      final ext =
          srcPath.contains('.') ? srcPath.split('.').last.toLowerCase() : 'png';
      final dest = '${dir.path}/logo.$ext';
      for (final old in ['logo.png', 'logo.jpg', 'logo.jpeg']) {
        final f = File('${dir.path}/$old');
        if (old != 'logo.$ext' && await f.exists()) await f.delete();
      }
      await src.copy(dest);
      return dest;
    } catch (e) {
      debugPrint('Logo save failed: $e');
      return null;
    }
  }

  /// পুরনো flat লেআউট থেকে ফাইল নতুন v2 ফোল্ডারে **কপি** করে
  /// (পুরনো ফাইল অক্ষত থাকে — DB আপডেট সফল হলে caller মুছবে)।
  /// রিটার্ন: নতুন পাথ (ব্যর্থ হলে null)।
  static Future<String?> copyToStudentFolder({
    required String className,
    required String forik,
    required String dakhila,
    required DocType type,
    required String oldPath,
  }) async {
    try {
      final src = File(oldPath);
      if (!await src.exists()) return null;
      final ext =
          oldPath.contains('.') ? oldPath.split('.').last.toLowerCase() : 'jpg';
      final newPath = await documentPath(className, forik, dakhila, type, ext);
      await src.copy(newPath);
      return newPath;
    } catch (_) {
      return null;
    }
  }

  /// ক্লাস/ফরিক বদলের সময় একটি ডকুমেন্ট ফাইল পুরনো পাথ থেকে নতুন
  /// v2 ফোল্ডারে সরায় (copy → size যাচাই → পুরনোটা মুছে)।
  /// রিটার্ন: নতুন পাথ; সোর্স না থাকলে/ব্যর্থ হলে null (কলার DB-তে পুরনো পাথই রাখবে)।
  static Future<String?> moveDocFile({
    required String oldPath,
    required String className,
    required String forik,
    required String dakhila,
    required DocType type,
    required String ext,
  }) async {
    try {
      final src = File(oldPath);
      if (oldPath.isEmpty || !await src.exists()) return null;
      final newPath = await documentPath(className, forik, dakhila, type, ext);
      if (newPath == oldPath) return newPath; // একই জায়গা — কিছু করা লাগে না
      final dest = File(newPath);
      if (await dest.exists()) await dest.delete();
      await src.copy(newPath);
      if (!await dest.exists()) return null;
      if (await dest.length() != await src.length()) return null;
      try {
        await src.delete();
      } catch (_) {}
      return newPath;
    } catch (e) {
      debugPrint('moveDocFile failed: $e');
      return null;
    }
  }

  /// ফাইল-মুভের পরে পুরনো ছাত্র-ফোল্ডার খালি হলে সেটা (ও খালি
  /// TYPE/Forik_/ক্লাস প্যারেন্ট) best-effort মুছে দেয়।
  /// কোনো স্তরে কিছু বাকি থাকলে (অন্য ফাইল) প্যারেন্ট ছাড়ে।
  static Future<void> cleanupEmptyFolders(
      String className, String forik, String dakhila) async {
    try {
      final appDir = await _baseDir();
      final classDir =
          Directory('${appDir.path}/DakhilaCamera/v2/${_sanitize(className)}');
      final forikDir = Directory('${classDir.path}/Forik_${_sanitize(forik)}');
      final studentDir = Directory('${forikDir.path}/${_sanitize(dakhila)}');
      // ছাত্র-ফোল্ডার: খালি TYPE সাব-ফোল্ডার (PHOTO/BIRTH/FORM) আগে মুছুন
      if (await studentDir.exists()) {
        for (final t in DocType.values) {
          final typeDir = Directory('${studentDir.path}/${t.name}');
          if (!await typeDir.exists()) continue;
          try {
            await typeDir.delete(); // ফাইল থাকলে exception → থেমে যায়
          } catch (_) {
            return; // এই টাইপে কিছু বাকি আছে — প্যারেন্ট ছাড়ুন
          }
        }
        try {
          await studentDir.delete();
        } catch (_) {
          return;
        }
      }
      // Forik_ ও ক্লাস প্যারেন্ট — খালি হলেই মুছবে
      if (await forikDir.exists()) {
        try {
          await forikDir.delete();
        } catch (_) {
          return;
        }
      }
      if (await classDir.exists()) {
        try {
          await classDir.delete();
        } catch (_) {}
      }
    } catch (_) {
      // নিরীহ — best-effort
    }
  }

  // ------------------------------------------------------------ S2 রিসেট ---

  /// **S2 — সম্পূর্ণ রিসেটে ডিস্কের সব ডেটা-ফাইল মুছে ফেলা** (ছবি · ডক · লোগো)।
  ///
  /// ⚠️ এটিই অ্যাপের একমাত্র জায়গা যেখানে ব্যবহারকারীর **তোলা ছবি** ডিস্ক থেকে
  /// মুছে যায় — তাই UI-তে আলাদা চেকবক্স + সতর্কবার্তা থাকে, আর আগে অটো-ব্যাকআপ
  /// নেওয়া হয় (নীতি ২)। ডিফল্টে বন্ধ।
  ///
  /// রিটার্ন: মুছে ফেলা ফাইলের সংখ্যা (রিপোর্টে দেখানোর জন্য)।
  static Future<int> purgeAllFiles() async {
    var count = 0;
    final appDir = await _baseDir();
    // `DakhilaCamera` = v2 ছবি/ডক, Teachers, teacher_docs, branding ·
    // `Trash` = Undo-র অপেক্ষমাণ ফাইল
    for (final rel in const ['DakhilaCamera', 'Trash']) {
      final dir = Directory('${appDir.path}/$rel');
      if (!await dir.exists()) continue;
      try {
        await for (final e in dir.list(recursive: true, followLinks: false)) {
          if (e is File) count++;
        }
        await dir.delete(recursive: true);
      } catch (e) {
        // ব্যর্থ হলেও রিসেট আটকাবে না — রিপোর্টে সংখ্যা কম দেখাবে
        debugPrint('purgeAllFiles ($rel) ব্যর্থ: $e');
      }
    }
    return count;
  }

  // ------------------------------------------------------------ শিক্ষকের ছবি ---

  /// শিক্ষক-ছবির পথ — `<app-dir>/DakhilaCamera/Teachers/<ক্লাস>/<ফরিক|all>/
  /// <ক্লাস>_<ফরিক>_<নাম>.<ext>` (ফোল্ডার তৈরি করে)।
  ///
  /// ফাইলের নামে **শিক্ষকের নাম** থাকে, যাতে ফোনের ফাইল-ম্যানেজার/গ্যালারিতে
  /// ছবি খুঁজতে সহজ হয়। শুরুতে `<ক্লাস>_<ফরিক>-` থাকে, তাই natural key
  /// (class, forik) অনুযায়ী খুঁজতে খুব সহজ থাকে।
  ///
  /// নাম বদলালে **পথ বদলায়** — ফলে নতুন নামে ফাইল বসে এবং পুরনো ফাইল
  /// (DB-র পুরনো `photo_path`) ডেটা-ঘরেই থাকে, ছবি হারায় না।
  static Future<String> teacherPhotoPath(
    String className,
    String forik, {
    String name = '',
    String ext = 'jpg',
  }) async {
    final appDir = await _baseDir();
    final cls = _sanitize(className.isEmpty ? 'Unknown' : className);
    final fr = _sanitize(forik.isEmpty ? 'all' : forik);
    final dir = Directory(
        [appDir.path, 'DakhilaCamera', 'Teachers', cls, fr].join('/'));
    if (!await dir.exists()) await dir.create(recursive: true);
    final safeName = _sanitizeFileName(name);
    final file = safeName.isEmpty ? '${cls}_$fr' : '${cls}_$fr-$safeName';
    return '${dir.path}/$file.$ext';
  }

  /// ফাইল-নামের জন্য নিরাপদ করা — ফোল্ডার-বিভাজক ও রিজার্ভ-করা অক্ষর বাদ,
  /// দৈর্ঘ্য সীমিত (NTFS ২৫৫ অক্ষর)। বাংলা লেখা অক্ষত থাকে।
  static String _sanitizeFileName(String name) {
    var s = name
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (s.isEmpty) return '';
    if (s.length > 60) s = s.substring(0, 60).trim();
    // পেছনের বিন্দু/স্পেস বাদ (explorer-এ লুকানো এক্সটেনশন ঠেকাতে)
    while (s.endsWith('.') || s.endsWith(' ')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  /// ক্যামেরা/গ্যালারি থেকে আসা ফাইল শিক্ষক-ফোল্ডারে **কপি** করে (পুরনো
  /// ফাইলের বদলে নতুন ছবি বসে)। ব্যর্থ হলে null।
  static Future<String?> copyToTeacherFolder({
    required String className,
    required String forik,
    String name = '',
    required String oldPath,
  }) async {
    try {
      final src = File(oldPath);
      if (!await src.exists()) return null;
      var ext = 'jpg';
      final dot = oldPath.lastIndexOf('.');
      if (dot != -1 && dot < oldPath.length - 1) {
        final e = oldPath.substring(dot + 1).toLowerCase();
        if (e == 'jpg' || e == 'jpeg' || e == 'png') ext = e == 'jpeg' ? 'jpg' : e;
      }
      final newPath =
          await teacherPhotoPath(className, forik, name: name, ext: ext);
      final dest = File(newPath);
      if (await dest.exists()) await dest.delete();
      await src.copy(newPath);
      return newPath;
    } catch (e) {
      debugPrint('copyToTeacherFolder failed: $e');
      return null;
    }
  }

  /// শিক্ষকের ডকুমেন্ট-ফাইলের পথ —
  /// `<app-dir>/DakhilaCamera/Teachers/<ক্লাস>/<ফরিক|all>/<টাইপ>/<…>.<ext>`
  /// (ফোল্ডার তৈরি করে)।
  ///
  /// ছবির পথ (`teacherPhotoPath`) থেকে আলাদা, যাতে দুই ধরনের ফাইল একটি
  /// ফোল্ডারে মিশে না যায়।
  static Future<String> teacherDocPath(
    String className,
    String forik,
    TeacherDocType type, {
    String ext = 'jpg',
  }) async {
    final appDir = await _baseDir();
    final cls = _sanitize(className.isEmpty ? 'Unknown' : className);
    final fr = _sanitize(forik.isEmpty ? 'all' : forik);
    final dir = Directory([
      appDir.path,
      'DakhilaCamera',
      'Teachers',
      cls,
      fr,
      type.name,
    ].join('/'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return '${dir.path}/${cls}_$fr.${type.name}.$ext';
  }

  /// ক্যামেরা/গ্যালারি থেকে আসা ফাইল শিক্ষক-ডক-ফোল্ডারে **কপি** করে।
  /// এক্সটেনশন টাইপের গ্রহণযোগ্য তালিকা মেনে হিসাব করা হয় (ফরমে PDF/স্ক্যান
  /// করা ছবি, ভোটার আইডিতে শুধু ছবি)। ব্যর্থ হলে null।
  static Future<String?> copyToTeacherDocFolder({
    required String className,
    required String forik,
    required TeacherDocType type,
    required String oldPath,
  }) async {
    try {
      final src = File(oldPath);
      if (!await src.exists()) return null;
      final dot = oldPath.lastIndexOf('.');
      var ext = 'jpg';
      if (dot != -1 && dot < oldPath.length - 1) {
        final e = oldPath.substring(dot + 1).toLowerCase();
        if (type.allowedExtensions.contains(e)) {
          ext = e == 'jpeg' ? 'jpg' : e;
        }
      }
      final newPath = await teacherDocPath(className, forik, type, ext: ext);
      final dest = File(newPath);
      if (await dest.exists()) await dest.delete();
      await src.copy(newPath);
      return newPath;
    } catch (e) {
      debugPrint('copyToTeacherDocFolder failed: $e');
      return null;
    }
  }

  /// শিক্ষকের ছবি-ফাইল মোছা (DB মুছে কলার)। best-effort।
  static Future<void> deleteTeacherPhotoFile(String path) async {
    if (path.isEmpty) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {
      // নিরীহ
    }
  }
}
