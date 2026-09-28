import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../db/database_helper.dart';
import '../models/teacher.dart';
import '../models/teacher_document.dart';
import '../services/storage_service.dart';
import '../services/teacher_directory.dart';

/// শিক্ষক-তালিকার অ্যাপ-লেভেল স্টেট — DB-র `teachers` টেবিল থেকে লোড,
/// যোগ/সম্পাদনা/মুছে ফেলা/সিড-পুনরুদ্ধার। রিপোর্ট ফরম ও ম্যানেজ স্ক্রিন দুটোই
/// এই provider দেখে — সম্পাদনার সাথে সাথে UI হালনাগাদ হয়।
class TeacherProvider extends ChangeNotifier {
  List<TeacherInfo> _teachers = const [];
  bool _loaded = false;
  bool _loading = false;

  List<TeacherInfo> get teachers => _teachers;
  bool get loaded => _loaded;

  /// ছাত্রের ক্লাস+ফরিক দিয়ে দায়িত্বপ্রাপ্ত শিক্ষক (exact → ক্লাস-লেভেল → null)।
  TeacherInfo? find(String className, String forikNo) =>
      TeacherDirectory.find(_teachers, className, forikNo);

  /// প্রথম ব্যবহারে একবার DB থেকে লোড (idempotent)।
  Future<void> ensureLoaded() async {
    if (_loaded || _loading) return;
    _loading = true;
    try {
      _teachers = await DatabaseHelper.instance.getTeachers();
      _loaded = true;
      notifyListeners();
    } catch (e) {
      debugPrint('TeacherProvider load failed: $e');
    } finally {
      _loading = false;
    }
  }

  /// শিক্ষক যোগ/সম্পাদনা — (class_name, forik) natural key দিয়ে replace।
  /// true = সফল।
  ///
  /// ⚠️ `uid`/`department`/`designation` ইচ্ছাকৃতভাবে সাথে যায় — না পাঠালে
  /// DB-র `upsertTeacher` ওগুলো NULL/খালি করে দিত, ফলে স্ক্রিন থেকে নাম
  /// সম্পাদনা করলেই প্রাতিষ্ঠানিক তথ্য (UID, বিভাগ, পদবি) হারিয়ে যেত।
  Future<bool> upsert(TeacherInfo t) async {
    final ok = await DatabaseHelper.instance.upsertTeacher(
      TeacherInfo(
        uid: t.uid,
        className: TeacherDirectory.normText(t.className),
        forik: TeacherDirectory.normText(t.forik),
        nameBn: TeacherDirectory.normText(t.nameBn),
        nameEn: TeacherDirectory.normText(t.nameEn),
        mobile: TeacherDirectory.normMobile(t.mobile),
        department: TeacherDirectory.normText(t.department),
        designation: TeacherDirectory.normText(t.designation),
      ),
    );
    if (ok) await _reload();
    return ok;
  }

  /// শিক্ষক মুছে ফেলা। true = সফল (রো মুছেছে)। ক্যামেরায় তোলা ছবির ফাইলও
  /// মোছা হয় — নইলে অরথহীন ছবি ফাইল ডিস্কে জমতে থাকত।
  Future<bool> delete(String className, String forik) async {
    final cls = TeacherDirectory.normText(className);
    final fr = TeacherDirectory.normText(forik);
    for (final t in _teachers) {
      if (t.className == cls && t.forik == fr) {
        await StorageService.deleteTeacherPhotoFile(t.photoPath ?? '');
        break;
      }
    }
    final n = await DatabaseHelper.instance.deleteTeacher(cls, fr);
    if (n > 0) await _reload();
    return n > 0;
  }

  // ------------------------------------------------------------ শিক্ষকের ছবি ---

  /// ক্যামেরা/গ্যালারি থেকে তোলা ছবি শিক্ষক-ফোল্ডারে বসায় + sha256 হিসাব
  /// করে (সার্ভার-আপলোড-ডেডাপ ও ডাউনলোড-যাচাইয়ের জন্য)। true = সফল।
  Future<bool> setPhoto(TeacherInfo t, String srcPath) async {
    try {
      final newPath = await StorageService.copyToTeacherFolder(
        className: t.className,
        forik: t.forik,
        // ফাইলের নামে শিক্ষকের নাম বসে (ফোনে খুঁজতে সহজ)
        name: t.displayName,
        oldPath: srcPath,
      );
      if (newPath == null) return false;
      await DatabaseHelper.instance.setTeacherPhoto(
        className: t.className,
        forik: t.forik,
        photoPath: newPath,
        sha256: await sha256Of(newPath),
      );
      final old = t.photoPath ?? '';
      if (old.isNotEmpty && old != newPath) {
        await StorageService.deleteTeacherPhotoFile(old);
      }
      await _reload();
      return true;
    } catch (e) {
      debugPrint('TeacherProvider.setPhoto failed: $e');
      return false;
    }
  }

  /// ছবি মুছে ফেলা (ফাইল + DB)। সার্ভারে ছবি থাকলে অবস্থা `cloud` হয় — তাই
  /// পরে আবার "সার্ভার থেকে আনুন" করা যায়।
  Future<bool> clearPhoto(TeacherInfo t) async {
    await StorageService.deleteTeacherPhotoFile(t.photoPath ?? '');
    await DatabaseHelper.instance.clearTeacherPhoto(t.className, t.forik);
    await _reload();
    return true;
  }

  /// সার্ভার-আপলোড/ডাউনলোড শেষে `synced` করা (সার্ভারের পথ মিলিয়ে)।
  Future<void> markPhotoSynced(TeacherInfo t,
      {required String serverPath, String? sha}) async {
    await DatabaseHelper.instance.markTeacherPhotoSynced(
      className: t.className,
      forik: t.forik,
      serverPath: serverPath,
      sha256: sha,
    );
    await _reload();
  }

  /// সার্ভারের শিক্ষক-ডেল্টা বসায় (pull-এর পর)।
  Future<int> applyServerTeachers(List<Map<String, dynamic>> rows) async {
    final n = await DatabaseHelper.instance.applyServerTeachers(rows);
    if (n > 0) await _reload();
    return n;
  }

  // ------------------------------------------------- শিক্ষকের ডকুমেন্ট ---

  /// একজন শিক্ষকের তিনটি স্লট একসাথে (ছবি + ভোটার আইডি + ফরম)।
  Future<TeacherWithDocs> loadWithDocs(TeacherInfo t) async {
    final docs = await DatabaseHelper.instance.getTeacherDocs(
      t.className,
      t.forik,
    );
    return TeacherWithDocs(
      teacher: t,
      photoPath: t.photoPath,
      photoSyncState: t.photoSyncState,
      docs: docs,
    );
  }

  /// ক্যামেরা/গ্যালারি/স্ক্যানার থেকে আসা ফাইল ডক-ফোল্ডারে বসায় + sha256
  /// হিসাব করে (আপলোড-ডেডাপ ও ডাউনলোড-যাচাইয়ের জন্য)। true = সফল।
  Future<bool> setDoc(TeacherInfo t, TeacherDocType type, String srcPath) async {
    if (type == TeacherDocType.PHOTO) {
      return setPhoto(t, srcPath); // ছবি `teachers` টেবিলে
    }
    try {
      final newPath = await StorageService.copyToTeacherDocFolder(
        className: t.className,
        forik: t.forik,
        type: type,
        oldPath: srcPath,
      );
      if (newPath == null) return false;
      final f = File(newPath);
      await DatabaseHelper.instance.setTeacherDoc(
        className: t.className,
        forik: t.forik,
        type: type,
        filePath: newPath,
        ext: newPath.split('.').last.toLowerCase(),
        mimeType: TeacherDocument.mimeTypeForExt(
            newPath.split('.').last.toLowerCase()),
        fileSize: await f.length(),
        sha256: await sha256Of(newPath),
      );
      final old = (await DatabaseHelper.instance.getTeacherDoc(
              t.className, t.forik, type))
          ?.filePath ??
          '';
      if (old.isNotEmpty && old != newPath) {
        await StorageService.deleteTeacherPhotoFile(old);
      }
      await _reload();
      return true;
    } catch (e) {
      debugPrint('TeacherProvider.setDoc failed: $e');
      return false;
    }
  }

  /// ডকুমেন্ট মুছে ফেলা (ফাইল + DB)। সার্ভারে থাকলে অবস্থা `cloud` হয় —
  /// তাই পরে আবার "সার্ভার থেকে আনুন" করা যায়।
  Future<bool> clearDoc(TeacherInfo t, TeacherDocType type) async {
    if (type == TeacherDocType.PHOTO) return clearPhoto(t);
    final row = await DatabaseHelper.instance.getTeacherDoc(
        t.className, t.forik, type);
    await StorageService.deleteTeacherPhotoFile(row?.filePath ?? '');
    await DatabaseHelper.instance.clearTeacherDoc(t.className, t.forik, type);
    await _reload();
    return true;
  }

  /// আপলোড/ডাউনলোড শেষে `synced` করা (সার্ভারের পথ মিলিয়ে)।
  Future<void> markDocSynced(TeacherInfo t, TeacherDocType type,
      {required String serverPath, String? sha}) async {
    if (type == TeacherDocType.PHOTO) {
      return markPhotoSynced(t, serverPath: serverPath, sha: sha);
    }
    await DatabaseHelper.instance.markTeacherDocSynced(
      className: t.className,
      forik: t.forik,
      type: type,
      serverPath: serverPath,
      sha256: sha,
    );
    await _reload();
  }

  /// ডাউনলোড সফল — ফোনের পথ বসিয়ে `synced` করে।
  Future<void> markDocDownloaded(
    TeacherInfo t,
    TeacherDocType type, {
    required String filePath,
    required int fileSize,
    String? sha,
  }) async {
    await DatabaseHelper.instance.markTeacherDocDownloaded(
      className: t.className,
      forik: t.forik,
      type: type,
      filePath: filePath,
      ext: filePath.split('.').last.toLowerCase(),
      fileSize: fileSize,
      sha256: sha,
    );
    await _reload();
  }

  /// সার্ভারের ডক-ডেল্টা বসায় (pull-এর পর)।
  Future<int> applyServerDocs(List<Map<String, dynamic>> rows) async {
    final n = await DatabaseHelper.instance.applyServerTeacherDocs(rows);
    if (n > 0) await _reload();
    return n;
  }

  /// ফাইলের sha256 (আপলোড-ডেডাপ/যাচাই) — null হলে হিসাব করা গেল না।
  static Future<String?> sha256Of(String path) async {
    try {
      final f = File(path);
      if (!await f.exists()) return null;
      return (await sha256.bind(f.openRead()).first).toString();
    } catch (_) {
      return null;
    }
  }

  /// সব শিক্ষক মুছে bundled xlsx থেকে পুনরায় সিড। রিটার্ন: নতুন মোট সংখ্যা।
  Future<int> restoreSeed() async {
    final count = await DatabaseHelper.instance.restoreTeacherSeed();
    await _reload();
    return count;
  }

  /// বাইরে থেকে (সিঙ্ক-ইঞ্জিন) তালিকা হালনাগাদ করতে — pull-এ সার্ভার থেকে
  /// শিক্ষক-ছবির তথ্য এলে UI-তে সঙ্গে সঙ্গে দেখা যায়।
  Future<void> reload() => _reload();

  Future<void> _reload() async {
    _teachers = await DatabaseHelper.instance.getTeachers();
    _loaded = true;
    notifyListeners();
  }
}
