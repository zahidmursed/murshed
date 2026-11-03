import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import '../utils/task_controller.dart';

/// ফেজ C: পূর্ণ ব্যাকআপ/রিস্টোর — DB (ছাত্র+ডক+ক্যাশ+শিক্ষক) +
/// v2 ফোল্ডার (সব ছবি/ডকুমেন্ট) + branding (লোগো) এক ZIP-এ।
/// বড় ফাইলের জন্য streaming encoder/extractor — মেমোরি নিরাপদ।
class BackupService {
  BackupService._();

  static const String _dbEntry = 'dakhila.db';
  static const String _manifestEntry = 'manifest.json';

  static Future<Directory> _defaultAppDir() async =>
      await getExternalStorageDirectory() ??
      await getApplicationDocumentsDirectory();

  /// পূর্ণ ব্যাকআপ ZIP তৈরি। [appDirPath]/[outDir] টেস্টে ওভাররাইড।
  /// রিটার্ন: ZIP ফাইল-পাথ।
  static Future<String> backup({
    required String institutionName,
    String? appDirPath,
    String? outDir,
    void Function(int done, int total)? onProgress,
    TaskController? task,
  }) async {
    final dbHelper = DatabaseHelper.instance;
    // WAL-ফাইল ফ্লাশ — কপি-সামঞ্জস্যের জন্য (WAL না থাকলে no-op)
    try {
      final db = await dbHelper.database;
      await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (_) {}

    final appDir = appDirPath ?? (await _defaultAppDir()).path;
    final dbPath = await dbHelper.databaseFilePath();
    final v2Dir = Directory(p.join(appDir, 'DakhilaCamera', 'v2'));
    final brandingDir = Directory(p.join(appDir, 'DakhilaCamera', 'branding'));

    final entries = <(String, String)>[]; // (zipEntry, sourcePath)
    entries.add((_dbEntry, dbPath));
    if (await v2Dir.exists()) {
      await for (final e in v2Dir.list(recursive: true, followLinks: false)) {
        if (e is File) {
          final rel =
              p.relative(e.path, from: v2Dir.path).replaceAll('\\', '/');
          entries.add(('v2/$rel', e.path));
        }
      }
    }
    if (await brandingDir.exists()) {
      await for (final e
          in brandingDir.list(recursive: true, followLinks: false)) {
        if (e is File) {
          final rel = p
              .relative(e.path, from: brandingDir.path)
              .replaceAll('\\', '/');
          entries.add(('branding/$rel', e.path));
        }
      }
    }

    final out = outDir ?? p.join(appDir, 'Export');
    final dir = Directory(out);
    if (!await dir.exists()) await dir.create(recursive: true);
    final zipPath = p.join(dir.path, 'Backup_dakhila_${_stamp()}.zip');
    // `.tmp`-এ লিখি, যাচাই পাস করলেই আসল নাম পায় — অসম্পূর্ণ ZIP কখনোই
    // বৈধ ব্যাকআপের নাম পায় না।
    final tmpPath = '$zipPath.tmp';

    final encoder = ZipFileEncoder();
    encoder.create(tmpPath);
    var done = 0;
    try {
      for (final (entry, source) in entries) {
        task?.checkpoint(); // S6: "বাতিল" চাইলে এখানেই থেমে যায়
        encoder.addFile(File(source), entry);
        done++;
        onProgress?.call(done, entries.length);
        task?.progress(done);
      }
      final manifest = json.encode({
        'createdAt': DateTime.now().toIso8601String(),
        'files': entries.length,
        'institutionName': institutionName,
      });
      final mBytes = utf8.encode(manifest);
      encoder
          .addArchiveFile(ArchiveFile(_manifestEntry, mBytes.length, mBytes));
      // ⚠️ `close()` async — await না করলে central directory লেখা শেষ হওয়ার
      // আগেই ফাংশন ফিরে যেত, আর "সফল" দেখানো ZIP আসলে কাটা/অবৈধ থাকত।
      await encoder.close();

      // পোস্ট-ভেরিফাই (কম-খরচের): EOCD রেকর্ড + এন্ট্রি-সংখ্যা মিলছে কি না
      await verifyZip(tmpPath, expectedEntries: entries.length + 1);

      final tmpFile = File(tmpPath);
      final target = File(zipPath);
      if (await target.exists()) await target.delete();
      await tmpFile.rename(zipPath);
      debugPrint('Backup done: $zipPath (${entries.length} entries)');
      return zipPath;
    } catch (e) {
      try {
        final t = File(tmpPath);
        if (await t.exists()) await t.delete();
      } catch (_) {}
      rethrow;
    }
  }

  /// রিস্টোর — বিপজ্জনক: বর্তমান DB ও v2/branding ফোল্ডার ব্যাকআপের
  /// কনটেন্ট দিয়ে সম্পূর্ণ বদলে যায়। ডেটাবেস যাচাই করে বসানো হয়।
  /// কলার পরে provider.load() চালাবে (মেমোরি রিফ্রেশ)।
  static Future<({int students, int files, String? institutionName})> restore({
    required String zipPath,
    required String institutionName,
    String? appDirPath,
    void Function(String step)? onStep,
    TaskController? task,
  }) async {
    final dbHelper = DatabaseHelper.instance;
    final tmp = await Directory.systemTemp.createTemp('dakhila_restore');
    try {
      onStep?.call('ব্যাকআপ ফাইল বের করা হচ্ছে...');
      await extractFileToDisk(zipPath, tmp.path);
      final dbEntry = File(p.join(tmp.path, _dbEntry));
      if (!await dbEntry.exists()) {
        throw StateError('এটা বৈধ ব্যাকআপ নয় — dakhila.db নেই');
      }

      onStep?.call('ডেটাবেস যাচাই হচ্ছে...');
      final check = await openDatabase(dbEntry.path);
      int students;
      try {
        students = Sqflite.firstIntValue(
                await check.rawQuery('SELECT COUNT(*) FROM students')) ??
            0;
      } finally {
        await check.close();
      }

      String? institutionFromManifest;
      final manifestFile = File(p.join(tmp.path, _manifestEntry));
      if (await manifestFile.exists()) {
        try {
          final m = json.decode(await manifestFile.readAsString())
              as Map<String, dynamic>;
          institutionFromManifest = m['institutionName'] as String?;
        } catch (_) {}
      }

      onStep?.call('ডেটাবেস বদলানো হচ্ছে...');
      // S6: ডেটা-বদলের ঠিক আগে শেষ ক্যানসেল-সুযোগ (এর পরে আর নয় — আধা-বদল
      // করা ডেটা কখনোই কাম্য নয়)।
      task?.checkpoint();
      task?.committing(label: 'ব্যাকআপ বসানো হচ্ছে...');
      await dbHelper.close();
      final target = await dbHelper.databaseFilePath();
      final stamp = _stamp();
      // পুরনো DB **মোছা হয় না** — রিনেম করে স্ন্যাপশট রাখা হয়, তাই নতুন
      // ফাইল বসাতে ব্যর্থ হলে (ডিস্ক ফুল/অ্যাপ-কিল) আগের ডেটা ফিরিয়ে আনা যায়।
      final snapshots = <String, String>{};
      for (final suffix in ['', '-wal', '-shm', '-journal']) {
        final f = File('$target$suffix');
        if (await f.exists()) {
          final snap = '$target$suffix.bak-$stamp';
          await f.rename(snap);
          snapshots['$target$suffix'] = snap;
        }
      }
      try {
        await dbEntry.copy(target);
        // পোস্ট-ভেরিফাই: বসানো DB সত্যিই খোলে ও ছাত্র-সংখ্যা মেলে
        final check2 = await openDatabase(target);
        try {
          final n = Sqflite.firstIntValue(
                  await check2.rawQuery('SELECT COUNT(*) FROM students')) ??
              -1;
          if (n != students) {
            throw StateError('রিস্টোর-যাচাই ব্যর্থ: ছাত্র $n ≠ ব্যাকআপের $students');
          }
        } finally {
          await check2.close();
        }
      } catch (e) {
        // রোলব্যক: নতুন (অসম্পূর্ণ) ফাইল মুছে স্ন্যাপশট ফিরিয়ে আনি
        for (final suffix in ['', '-wal', '-shm', '-journal']) {
          final f = File('$target$suffix');
          try {
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
        for (final s in snapshots.entries) {
          try {
            final f = File(s.value);
            if (await f.exists()) await f.rename(s.key);
          } catch (_) {}
        }
        rethrow;
      }
      // সফল — স্ন্যাপশট আর দরকার নেই (ডাবল জায়গা নেয় না)
      for (final snap in snapshots.values) {
        try {
          final f = File(snap);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }

      onStep?.call('ছবি/ডকুমেন্ট বদলানো হচ্ছে...');
      final appDir = appDirPath ?? (await _defaultAppDir()).path;
      final camDir = p.join(appDir, 'DakhilaCamera');
      final v2Target = Directory(p.join(camDir, 'v2'));
      final v2Src = Directory(p.join(tmp.path, 'v2'));
      // ব্যাকআপে v2 না থাকলে বর্তমান ছবি মোছা হয় না (আগে মুছে ফেলা হতো)
      if (await v2Src.exists()) {
        await _replaceDirWithSnapshot(
          src: v2Src,
          target: v2Target,
          snapshot: Directory(p.join(camDir, 'v2.bak-$stamp')),
        );
      }

      final brandSrc = Directory(p.join(tmp.path, 'branding'));
      if (await brandSrc.exists()) {
        await _replaceDirWithSnapshot(
          src: brandSrc,
          target: Directory(p.join(camDir, 'branding')),
          snapshot: Directory(p.join(camDir, 'branding.bak-$stamp')),
        );
      }

      final files = await _countFiles(v2Target);
      return (
        students: students,
        files: files,
        institutionName: institutionFromManifest ?? institutionName,
      );
    } finally {
      try {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// [target]-কে [snapshot] নামে **রিনেম** করে [src] থেকে নতুন কনটেন্ট বসায়
  /// (আগে target সরাসরি মোছা হতো → মাঝপথে ব্যর্থ হলে ফাইল হারানোর ঝুঁকি)।
  /// ব্যর্থ হলে স্ন্যাপশট ফিরিয়ে এনে আগের অবস্থা অটুট রাখে।
  static Future<void> _replaceDirWithSnapshot({
    required Directory src,
    required Directory target,
    required Directory snapshot,
  }) async {
    final hadOld = await target.exists();
    if (hadOld) {
      if (await snapshot.exists()) await snapshot.delete(recursive: true);
      await target.rename(snapshot.path);
    }
    try {
      await _copyDirectory(src, target);
    } catch (e) {
      if (await target.exists()) {
        try {
          await target.delete(recursive: true);
        } catch (_) {}
      }
      if (hadOld && await snapshot.exists()) {
        try {
          await snapshot.rename(target.path);
        } catch (_) {}
      }
      rethrow;
    }
    if (hadOld && await snapshot.exists()) {
      try {
        await snapshot.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// ZIP-এর শেষে EOCD (`PK\x05\x06`) রেকর্ড খুঁজে স্ট্রাকচার যাচাই করে
  /// এন্ট্রি-সংখ্যা ফেরত দেয় (zip64 হলে `-1` = কেবল EOCD-ভিত্তিক যাচাই)।
  /// পূর্ণ ডিকোড করে না — বড় ব্যাকআপেও সস্তা।
  static Future<int> verifyZip(String path, {int? expectedEntries}) async {
    final f = File(path);
    if (!await f.exists()) throw StateError('ZIP নেই: $path');
    final len = await f.length();
    if (len < 22) throw StateError('ZIP খুব ছোট ($len বাইট)');
    final readSize = len < 65557 ? len : 65557; // 64KB + EOCD
    final raf = await f.open();
    int eocd = -1;
    int plainEntries = 0;
    try {
      await raf.setPosition(len - readSize);
      final tail = await raf.read(readSize);
      for (var i = tail.length - 22; i >= 0; i--) {
        if (tail[i] == 0x50 &&
            tail[i + 1] == 0x4B &&
            tail[i + 2] == 0x05 &&
            tail[i + 3] == 0x06) {
          eocd = i;
          break;
        }
      }
      if (eocd < 0) throw StateError('ZIP ক্ষতিগ্রস্ত — EOCD রেকর্ড নেই');
      int le16(int o) => tail[eocd + o] | (tail[eocd + o + 1] << 8);
      int le32(int o) =>
          tail[eocd + o] |
          (tail[eocd + o + 1] << 8) |
          (tail[eocd + o + 2] << 16) |
          (tail[eocd + o + 3] << 24);
      final entries = le16(10);
      final cdSize = le32(12);
      final cdOffset = le32(16);
      final isZip64 =
          entries == 0xFFFF || cdSize == 0xFFFFFFFF || cdOffset == 0xFFFFFFFF;
      if (!isZip64) {
        final eocdAbs = (len - readSize) + eocd;
        // central directory ঠিক EOCD-র আগে শেষ হতে হবে
        if (cdOffset + cdSize != eocdAbs) {
          throw StateError('ZIP অসম্পূর্ণ — central directory শেষ হয়নি '
              '($cdOffset+$cdSize ≠ $eocdAbs)');
        }
        plainEntries = entries;
      }
    } finally {
      await raf.close();
    }
    final result = plainEntries == 0 && eocd >= 0 ? -1 : plainEntries;
    if (expectedEntries != null && result > 0 && result != expectedEntries) {
      throw StateError('ZIP-এ $result টি এন্ট্রি, প্রত্যাশিত $expectedEntries');
    }
    return result;
  }

  static Future<void> _copyDirectory(Directory src, Directory dst) async {
    await dst.create(recursive: true);
    await for (final e in src.list(recursive: true, followLinks: false)) {
      final rel = p.relative(e.path, from: src.path);
      final target = p.join(dst.path, rel);
      if (e is Directory) {
        await Directory(target).create(recursive: true);
      } else if (e is File) {
        await File(target).parent.create(recursive: true);
        await e.copy(target);
      }
    }
  }

  static Future<int> _countFiles(Directory dir) async {
    if (!await dir.exists()) return 0;
    var n = 0;
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is File) n++;
    }
    return n;
  }

  static String _stamp() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '${now.year}-$m-$d';
  }
}