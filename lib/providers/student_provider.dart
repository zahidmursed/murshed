import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/database_helper.dart';
import '../models/document.dart';
import '../models/forik_stat.dart';
import '../models/student.dart';
import '../services/app_boot.dart';
import '../services/storage_service.dart';
import '../utils/excel_parser.dart';
import '../utils/gallery_saver.dart';
import '../utils/image_processor.dart';
import '../utils/name_transliterator.dart';
import '../utils/task_controller.dart';

class StudentProvider extends ChangeNotifier {
  StudentProvider({SharedPreferences? prefs}) : _prefs = prefs {
    if (_prefs == null) return;
    isSerialMode = _prefs!.getBool('serialMode') ?? isSerialMode;
    isGridMode = _prefs!.getBool('gridMode') ?? isGridMode;
    isAutoEnhancementEnabled =
        _prefs!.getBool('autoEnhancementEnabled') ?? isAutoEnhancementEnabled;
    final preset = _prefs!.getString('passportPreset');
    if (preset != null) {
      passportPreset = PassportPreset.values.firstWhere(
        (p) => p.name == preset,
        orElse: () => PassportPreset.fresh,
      );
    }
    final saved = _prefs!.getString('themeMode');
    if (saved != null) {
      themeMode = ThemeMode.values
          .firstWhere((m) => m.name == saved, orElse: () => ThemeMode.system);
    }
    institutionName = _prefs!.getString('institutionName') ?? '';
    institutionLogoPath = _prefs!.getString('institutionLogoPath');
    final docFilter = _prefs!.getString('defaultDocFilter');
    if (docFilter != null) {
      defaultDocFilter = DocumentFilterMode.values.firstWhere(
        (m) => m.name == docFilter,
        orElse: () => DocumentFilterMode.magic,
      );
    }
  }

  final SharedPreferences? _prefs;

  List<Student> _students = [];
  List<Student> _allStudentsMaster = [];
  List<Student> _filtered = [];

  List<List<Student>> get _allLists => [
        _students,
        _filtered,
        if (_allStudentsMaster.isNotEmpty) _allStudentsMaster,
      ];
  bool isLoading = true;
  String selectedForik = '';
  /// PHOTO সবসময় পাসপোর্ট সাইজে (431×531 + auto-enhance) — ওপেন পেজের
  /// টগল সরানো হয়েছে, তাই এটি আর বদলায় না।
  final bool isPassportMode = true;
  bool isSerialMode = true;
  bool isGridMode = true;
  bool isAutoEnhancementEnabled = true;
  PassportPreset passportPreset = PassportPreset.fresh;
  ThemeMode themeMode = ThemeMode.system;

  void setPassportPreset(PassportPreset preset) {
    passportPreset = preset;
    _prefs?.setString('passportPreset', preset.name);
    notifyListeners();
  }

  void setAutoEnhancementEnabled(bool enabled) {
    isAutoEnhancementEnabled = enabled;
    _prefs?.setBool('autoEnhancementEnabled', enabled);
    notifyListeners();
  }

  String selectedClass = '';
  /// ফেজ ১: স্ট্যাটাস-ফিল্টার — `''` = সব, `active` = সক্রিয়, `inactive` = নিষ্ক্রিয়।
  ///
  /// ক্লায়েন্ট-সাইডে প্রয়োগ হয়, তাই সার্চ-ফলাফলেও প্রযোজ্য; ডেটা লোড বাড়ে না।
  String selectedStatus = '';
  List<String> classes = [];
  List<String> foriks = [];

  String _query = '';
  Timer? _debounce;
  int _searchRequest = 0;
  final Map<String, bool> _undoFlags = {};
  bool _trashSwept = false;

  List<ForikStat> _forikStats = [];

  /// Phase 6: dakhila → (DocType → StudentDocument) — অনুপস্থিত = বাকি
  Map<String, Map<DocType, StudentDocument>> _docs = {};

  /// স্ট্যাটাস-ফিল্টার প্রয়োগ করা বর্তমান দৃশ্যমান তালিকা।
  List<Student> get _statusView => selectedStatus.isEmpty
      ? _filtered
      : _filtered
          .where((s) => selectedStatus == 'active' ? s.isActive : !s.isActive)
          .toList();

  List<Student> get students => _statusView;

  /// সব ছাত্র (সার্চ/ক্লাস/ফরিক ফিল্টার-নিরপেক্ষ) — বাল্ক টুল (হোয়াটসঅ্যাপ নোটিশ,
  /// আইডি কার্ড, হিসাব ও চাঁদা) নিজের ক্লাস/ফরিক বাছার জন্য ব্যবহার করে।
  List<Student> get allStudents =>
      _allStudentsMaster.isNotEmpty ? _allStudentsMaster : _students;

  List<ForikStat> get forikStats => _forikStats;
  int get total => _statusView.length;
  int get captured => _statusView.where((s) => s.isCaptured == 1).length;
  int get remaining => total - captured;

  /// পুরো তালিকার হিসাব (সার্চ/ক্লাস-ফিল্টার নিরপেক্ষ) — হোম-টাইলের ব্যাজ
  /// ফিল্টার করা সাবসেটের ওপর নির্ভর করে ভুল দেখানো উচিত নয়।
  int get totalAll => allStudents.length;
  int get capturedAll => allStudents.where((s) => s.isCaptured == 1).length;
  int get remainingAll => totalAll - capturedAll;

  /// Phase 6: ডকুমেন্ট হেল্পার
  StudentDocument? docOf(String dakhila, DocType type) => _docs[dakhila]?[type];

  int docCountOf(String dakhila) => _docs[dakhila]?.length ?? 0;

  StudentWithDocs withDocs(Student s) => StudentWithDocs(
        student: s,
        docs: {for (final t in DocType.values) t: _docs[s.dakhila]?[t]},
      );

  /// দাখিলা দিয়ে হালনাগাদ ছাত্র — মাস্টার তালিকা আগে, তারপর ফিল্টারড।
  /// সম্পাদনার পরে রিপোর্ট ফরম এটা দিয়ে সদ্য-সংরক্ষিত মান দেখায়।
  Student? findStudent(String dakhila) {
    for (final list in _allLists) {
      final i = list.indexWhere((s) => s.dakhila == dakhila);
      if (i != -1) return list[i];
    }
    return null;
  }

  /// স্তর ১ সম্পাদনা: নিরাপদ ফিল্ড (নাম/পিতা/মোবাইল/ঠিকানা/নম্বর/বছর) সংরক্ষণ।
  /// DB + ইন-মেমোরি তালিকা দুটোই আপডেট হয়; true = সফল।
  Future<bool> editStudentInfo(Student updated) async {
    try {
      await DatabaseHelper.instance
          .updateStudentInfo(updated.dakhila, updated.toMap());
      for (final list in _allLists) {
        final i = list.indexWhere((s) => s.dakhila == updated.dakhila);
        if (i != -1) list[i] = updated;
      }
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('editStudentInfo failed: $e');
      return false;
    }
  }

  /// স্তর ২ সম্পাদনা: ক্লাস/ফরিক/লেভেলসহ সম্পূর্ণ ফিল্ড।
  /// ক্লাস/ফরিক বদলালে ছাত্রের সব ডকুমেন্ট-ফাইল নতুন v2 ফোল্ডারে
  /// সরিয়ে (copy → verify → delete old), তারপর এক ট্রানজেকশনে
  /// students + documents পাথ আপডেট; শেষে খালি পুরনো ফোল্ডার পরিষ্কার।
  /// রিটার্ন: (ok, moved = সফলভাবে সরানো ফাইল, failed = সরানো যায়নি)।
  Future<({bool ok, int moved, int failed})> editStudentIdentity(
      Student updated) async {
    try {
      final old =
          await DatabaseHelper.instance.getStudentByDakhila(updated.dakhila);
      if (old == null) return (ok: false, moved: 0, failed: 0);
      final identityChanged =
          old.className != updated.className || old.forikNo != updated.forikNo;
      if (!identityChanged) {
        final ok = await editStudentInfo(updated);
        return (ok: ok, moved: 0, failed: 0);
      }

      // ১) ফাইলগুলো নতুন ফোল্ডারে সরাও (DB-র আগে — ব্যর্থ হলে পুরনো পাথই থাকবে)
      final docs =
          await DatabaseHelper.instance.getStudentDocuments(updated.dakhila);
      final docIdToNewPath = <int, String>{};
      var moved = 0;
      var failed = 0;
      String? photoNewPath;
      for (final doc in docs) {
        final newPath = await StorageService.moveDocFile(
          oldPath: doc.filePath,
          className: updated.className,
          forik: updated.forikNo,
          dakhila: doc.dakhila,
          type: doc.type,
          ext: doc.ext,
        );
        if (newPath == null) {
          failed++;
          continue;
        }
        docIdToNewPath[doc.id!] = newPath;
        moved++;
        // legacy students.image_path সাধারণত PHOTO doc-এর পাথের সমান
        if (doc.type == DocType.PHOTO &&
            (old.imagePath ?? '').isNotEmpty &&
            doc.filePath == old.imagePath) {
          photoNewPath = newPath;
        }
      }
      // PHOTO doc আলাদা না থাকলেও legacy image_path থাকতে পারে
      String? newImagePath = photoNewPath;
      if (newImagePath == null && (old.imagePath ?? '').isNotEmpty) {
        final ext = old.imagePath!.contains('.')
            ? old.imagePath!.split('.').last.toLowerCase()
            : 'jpg';
        final movedPath = await StorageService.moveDocFile(
          oldPath: old.imagePath!,
          className: updated.className,
          forik: updated.forikNo,
          dakhila: updated.dakhila,
          type: DocType.PHOTO,
          ext: ext,
        );
        if (movedPath == null) {
          failed++;
        } else {
          newImagePath = movedPath;
          moved++;
        }
      }

      // ২) DB-তে লেখা — সব সম্পাদনাযোগ্য ফিল্ড `updated` থেকে, বাকি DB-মালিকানার
      // কলাম FRESH `old` রো থেকে (copyWith)। বাগ ফিক্স: আগে এখানে হাতে বানানো
      // একটি ছোট Student বসানো হতো — mother_name, birth_date, birth_certificate_no,
      // avg_num_*, address_*, *_en/*_ar (মোট ২০টি কলাম) ডিফল্ট খালি মানে নীরবে
      // মুছে যেত, অথচ UI "তথ্য সংরক্ষিত" দেখাত।
      final toSave = old.copyWith(
        stuName: updated.stuName,
        fatherName: updated.fatherName,
        guardianMobile: updated.guardianMobile,
        dakhilaYear: updated.dakhilaYear,
        marhala: updated.marhala,
        examYear: updated.examYear,
        avgMonth: updated.avgMonth,
        avg1st: updated.avg1st,
        avg2nd: updated.avg2nd,
        avgFinal: updated.avgFinal,
        addressVill: updated.addressVill,
        addressPo: updated.addressPo,
        addressPs: updated.addressPs,
        addressDist: updated.addressDist,
        className: updated.className,
        forikNo: updated.forikNo,
        classLevel: updated.classLevel,
        motherName: updated.motherName,
        birthDate: updated.birthDate,
        birthCertNo: updated.birthCertNo,
        stuNameEn: updated.stuNameEn,
        stuNameAr: updated.stuNameAr,
        fatherNameEn: updated.fatherNameEn,
        fatherNameAr: updated.fatherNameAr,
        motherNameEn: updated.motherNameEn,
        motherNameAr: updated.motherNameAr,
      )
        ..imagePath = newImagePath ?? old.imagePath
        ..isCaptured = old.isCaptured
        ..totalDocs = old.totalDocs;
      final dbOk = await DatabaseHelper.instance.applyStudentMove(
        updated: toSave,
        docIdToNewPath: docIdToNewPath,
        newImagePath: newImagePath,
      );
      if (!dbOk) return (ok: false, moved: moved, failed: failed);

      // ৩) পুরনো খালি ফোল্ডার best-effort পরিষ্কার
      await StorageService.cleanupEmptyFolders(
          old.className, old.forikNo, updated.dakhila);

      // ৪) তালিকা/ক্লাস-ফরিক dropdown/স্ট্যাট রিফ্রেশ
      await load();
      return (ok: true, moved: moved, failed: failed);
    } catch (e) {
      debugPrint('editStudentIdentity failed: $e');
      return (ok: false, moved: 0, failed: 0);
    }
  }

  /// সেলফ-হিল (দুই-মুখী, repair-only): photo ফাইল আছে কিন্তু রেকর্ড ফাঁকা —
  /// যেমন `is_captured=0`/`image_path` null তবু PHOTO ডকুমেন্ট বা v2 ফাইল আছে
  /// (রিস্টোর/পুরনো-পাথ/ডিবি-অসঙ্গতি থেকে), বা উল্টো — `image_path` বদলে গেছে।
  /// ফাইল কোথাও না পেলে **কিছুই মোছা হয় না** — storage হঠাৎ unavailable হলে
  /// (পারমিশন/ফোন-বদল) ডেটা হারানোর ঝুঁকি এড়াতে heal শুধু মেরামত করে।
  Future<void> _healPhotoPaths() async {
    final fixed = <String, String>{};
    var scanned = 0;
    for (final s in _students) {
      // S5: প্রতি ১৫০ জন পর একবার ইভেন্ট-লুপে ছাড়ি — হাজার ফাইল-চেক হলেও
      // main-isolate আটকে না (UI জ্যাম হয় না)।
      if (scanned > 0 && scanned % 150 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
      scanned++;
      final photoDoc = _docs[s.dakhila]?[DocType.PHOTO];
      // এই ছাত্রের কোনো photo আলামতই নেই — দ্রুত বাদ
      if (photoDoc == null && s.isCaptured != 1) continue;
      // documents টেবিলই v2-এর মূল সত্য — সেই পাথ আগে, তারপর legacy image_path
      String? found;
      for (final c in [photoDoc?.filePath, s.imagePath]) {
        if (c == null || c.isEmpty) continue;
        if (File(c).existsSync()) {
          found = c;
          break;
        }
      }
      // কোথাও না পেলে প্রত্যাশিত v2 পাথে খুঁজি (কোনো ফাইল তৈরি হয় না)
      if (found == null) {
        try {
          final expected = await StorageService.peekDocumentPath(
              s.className, s.forikNo, s.dakhila, DocType.PHOTO, 'jpg');
          if (File(expected).existsSync()) found = expected;
        } catch (_) {}
      }
      if (found == null) continue;
      final mismatch = s.isCaptured != 1 ||
          (s.imagePath ?? '') != found ||
          photoDoc == null ||
          photoDoc.filePath != found;
      if (mismatch) fixed[s.dakhila] = found;
    }
    if (fixed.isEmpty) return;
    for (final entry in fixed.entries) {
      try {
        await DatabaseHelper.instance.updateImage(entry.key, entry.value);
        final ext = p.extension(entry.value).replaceFirst('.', '').toLowerCase();
        final safeExt = ext.isEmpty ? 'jpg' : ext;
        _docs.putIfAbsent(entry.key, () => {})[DocType.PHOTO] = StudentDocument(
          dakhila: entry.key,
          type: DocType.PHOTO,
          filePath: entry.value,
          ext: safeExt,
          mimeType: StudentDocument.mimeTypeForExt(safeExt),
          status: 1,
          updatedAt: DateTime.now().toIso8601String(),
        );
      } catch (e) {
        debugPrint('Heal DB update failed (${entry.key}): $e');
      }
    }
    for (final list in _allLists) {
      for (final s in list) {
        final p2 = fixed[s.dakhila];
        if (p2 != null) {
          s.imagePath = p2;
          s.isCaptured = 1;
          s.totalDocs = _docs[s.dakhila]?.length ?? s.totalDocs;
        }
      }
    }
    debugPrint('Healed ${fixed.length} photo record(s)');
  }

  /// Excel রাউন্ড-ট্রিপ: এক্সপোর্ট করা xlsx-এর অ-খালি সেল (নাম En/Ar,
  /// নম্বর, জন্ম-তথ্য…) দিয়ে ছাত্র-তথ্য আপডেট; খালি সেল অ্যাপ-মান নষ্ট করে না।
  /// রিটার্ন: (matched = ফাইলের রো-সংখ্যা, applied = সত্যিই আপডেট হওয়া ছাত্র)।
  Future<({int matched, int applied})> importStudentUpdatesFromXlsx(
      String path, {
    TaskController? task,
  }) async {
    final bytes = await File(path).readAsBytes();
    task?.progress(0, total: 2);
    task?.checkpoint(); // পার্সের আগে — এখনো কিছু লেখা হয়নি
    final updates = await Isolate.run(
        () => ExcelParser.parseUpdateFromBytes(bytes));
    task?.progress(1, total: 2);
    task?.checkpoint(); // লেখার ঠিক আগে (নিয়ম: ট্রানজ্যাকশনের আগে ক্যানসেল)
    task?.committing(label: 'আপডেট লেখা হচ্ছে...');
    final applied =
        await DatabaseHelper.instance.bulkApplyStudentUpdates(updates);
    await load(); // মেমোরি রিফ্রেশ — লিস্ট/রিপোর্টে সাথে সাথে দেখা যায়
    task?.progress(2, total: 2);
    return (matched: updates.length, applied: applied);
  }

  /// ব্যাচ নাম-অটো-ফিল: ফিল্টার-স্কোপের ছাত্রদের মধ্যে যাদের ইংরেজি/আরবী
  /// নাম খালি, সবার জন্য ক্যাশ → ডিকশনারি/নিয়ম চালিয়ে ভরা। বিদ্যমান মান
  /// ওভাররাইট করে না — শুধু **ভাঙা** মান (En/Ar-এ বাংলা অক্ষর ফাঁস) পুরনো
  /// ইঞ্জিনের অবশিষ্ট্য হিসেবে ধরা হয়ে নতুন করে পূরণ হয় (repaired)।
  /// ডিকশনারি-মিল টোকেন (অনুমিত নয়) ক্যাশেও সেভ হয়।
  /// [onProgress](done, total)।
  Future<({int filled, int cacheHits, int unknownTokens, int repaired})>
      batchAutoFillNames({
    void Function(int done, int total)? onProgress,
  }) async {
    final targets = <Student>[];
    final repair = <String>{};
    for (final s in _filtered) {
      if (s.stuName.trim().isEmpty) continue;
      final broken = (s.stuNameEn.isNotEmpty &&
              NameTransliterator.containsBengali(s.stuNameEn)) ||
          (s.stuNameAr.isNotEmpty &&
              NameTransliterator.containsBengali(s.stuNameAr));
      if (broken) {
        // পুরনো/ভাঙা ইঞ্জিনের আউটপুট — নতুন করে পূরণ হবে
        repair.add(s.dakhila);
        targets.add(s);
      } else if (s.stuNameEn.isNotEmpty && s.stuNameAr.isNotEmpty) {
        continue;
      } else {
        targets.add(s);
      }
    }
    final total = targets.length;
    final updates = <({String dakhila, String en, String ar})>[];
    final cacheRows = <({String key, String en, String ar})>[];
    var cacheHits = 0;
    var unknownTokens = 0;
    var done = 0;
    for (final s in targets) {
      final key = NameTransliterator.cacheKey(s.stuName);
      var en = (repair.contains(s.dakhila)) ? '' : s.stuNameEn;
      var ar = (repair.contains(s.dakhila)) ? '' : s.stuNameAr;
      final cached = await DatabaseHelper.instance.lookupNameCache(key);
      if (cached != null &&
          !NameTransliterator.containsBengali(cached.english) &&
          !NameTransliterator.containsBengali(cached.arabic)) {
        cacheHits++;
        if (en.isEmpty) en = cached.english;
        if (ar.isEmpty) ar = cached.arabic;
      } else {
        final r = NameTransliterator.transliterate(s.stuName);
        if (en.isEmpty) en = r.english;
        if (ar.isEmpty) ar = r.arabic;
        unknownTokens += r.unknown;
        // ক্যাশ-শেডিং শুধু ডিকশনারি-মিলে — অনুমিত বানান ক্যাশে যায় না
        if (r.allKnown) {
          cacheRows.add((key: key, en: en, ar: ar));
        }
      }
      updates.add((dakhila: s.dakhila, en: en, ar: ar));
      done++;
      onProgress?.call(done, total);
    }
    if (updates.isNotEmpty) {
      await DatabaseHelper.instance
          .bulkSaveNameFields(updates, cacheRows);
      // ইন-মেমোরি তালিকা হালনাগাদ (Student ক্ষেত্র final — কপি বসানো হয়)
      for (final u in updates) {
        for (final list in _allLists) {
          final i = list.indexWhere((s) => s.dakhila == u.dakhila);
          if (i != -1) {
            list[i] = list[i].copyWith(stuNameEn: u.en, stuNameAr: u.ar);
          }
        }
      }
      notifyListeners();
    }
    return (
      filled: updates.length,
      cacheHits: cacheHits,
      unknownTokens: unknownTokens,
      repaired: repair.length,
    );
  }

  Future<void>? _loadQueue;

  /// ব্যাকগ্রাউন্ড enrich চলছে কি না (একই সময়ে দুটি না চলার জন্য)।
  bool _enriching = false;

  /// dispose হয়েছে কি না — ব্যাকগ্রাউন্ড কাজ শেষে ভুল notify এড়াতে।
  bool _disposed = false;

  /// reentrancy guard: চলমান load থাকলে সেটার পরে নতুনটা চলে — দ্রুত
  /// ফিল্টার ট্যাপে পুরনো/নতুন ফলাফল মিশে যাওয়া (interleaving) আটকায়;
  /// শেষে সর্বশেষ ফিল্টারের ফলাফলই পর্দায় থাকে।
  Future<void> load() => _enqueueLoad(deferHeavy: false);

  /// **প্রথম-ফ্রেম দ্রুত পথ (S1)** — তালিকা আনে, কিন্তু ভারী ধাপ
  /// (`_healPhotoPaths` — হাজারো ফাইল-চেক, ও `getForikStats`) **ব্যাকগ্রাউন্ডে**
  /// যায়, তাই অ্যাপ খোলার সময় পর্দা আটকায় না। enrich শেষ হলে তালিকা নিজে
  /// থেকেই হালনাগাদ হয় (`notifyListeners`)।
  ///
  /// নিশ্চিত/ডিটারমিনিস্টিক আচরণ দরকার হলে (ইমপোর্ট, সম্পাদনা, টেস্ট) — আগের
  /// মতো `load()` ব্যবহার করুন; সেটি সব ধাপ শেষ করে ফেরে।
  Future<void> loadFast() => _enqueueLoad(deferHeavy: true);

  Future<void> _enqueueLoad({required bool deferHeavy}) {
    final prev = _loadQueue;
    final future = () async {
      try {
        await prev;
      } catch (_) {}
      await _doLoad(deferHeavy: deferHeavy);
    }();
    _loadQueue = future;
    return future;
  }

  /// ব্যাকগ্রাউন্ড enrich শেষ হওয়া পর্যন্ত অপেক্ষা (টেস্টের জন্য)।
  @visibleForTesting
  Future<void> waitForBackground() async {
    // enrich শুরু হতেই পারে (এক টিক দেরিতে) — তাই আগে এক ফ্রেম ছেড়ে দিই
    await Future<void>.delayed(Duration.zero);
    while (_enriching) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<void> _doLoad({bool deferHeavy = false}) async {
    isLoading = true;
    notifyListeners();
    try {
      // স্টোরেজ ফিক্স: অ্যাপ রানে একবার পুরনো ট্র্যাশ ফাইল পরিষ্কার (নিচে দেখুন)
      unawaited(_sweepTrashOnce());
      await DatabaseHelper.instance.importJsonIfEmpty();
      // v19: হাতে বদলানো নাম না থাকলে মাস্টার-ফাইলের নাম (app_meta) দেখাও
      if (institutionName.isEmpty) {
        institutionName = await DatabaseHelper.instance.instituteName();
        if (institutionName.isNotEmpty) {
          // পরের রানে প্রথম ফ্রেমেই প্রতিষ্ঠানের নাম দেখা যাবে (prefs ক্যাশ)
          unawaited(AppBoot.setInstituteName(institutionName));
        }
      }
      final String? classFilter = selectedClass.isEmpty ? null : selectedClass;
      classes = await DatabaseHelper.instance.getDistinctClasses();
      foriks = await DatabaseHelper.instance.getForiksForClass(
        className: classFilter,
      );
      _allStudentsMaster = await DatabaseHelper.instance.getAllStudents();
      if (classFilter == null && selectedForik.isEmpty) {
        _students = _allStudentsMaster;
      } else {
        _students = await DatabaseHelper.instance.getAllStudents(
          forikFilter: selectedForik.isEmpty ? null : selectedForik,
          classFilter: classFilter,
        );
      }
      // ফিক্স: heal-এর আগে ডকুমেন্ট-ম্যাপ লোড — PHOTO স্লটই photo-state-এর
      // মূল সত্য; নইলে ডক আছে কিন্তু is_captured=0 এমন রেকর্ড মেরামত হতো না
      // (হেডারের তোলা/বাকি, ফরিক chip ও ZIP export ভুল দেখাত)।
      _docs = await DatabaseHelper.instance.getAllDocumentsMap();
      if (!deferHeavy) {
        await _healPhotoPaths();
        _forikStats = await DatabaseHelper.instance.getForikStats(
          classFilter: classFilter,
        );
      }
      isLoading = false;
      if (_query.isEmpty) {
        _filtered = _students;
        notifyListeners();
      } else {
        // ফরিক পরিবর্তনের পরেও চলমান সার্চ প্রযোজ্য থাকবে
        await _runSearch(_query);
      }
      if (deferHeavy) unawaited(_enrichInBackground());
    } finally {
      // যেকোনো DB/IO এরর হলেও `isLoading` সত্য আটকে থাকে না — নইলে লিস্ট
      // স্ক্রিন চিরকালের স্পিনারে ঢাকা পড়ে থাকত (আগে try/finally ছিল না)।
      isLoading = false;
      notifyListeners();
    }
  }

  /// ভারী ধাপ (S1): ফটো-পাথ সেলফ-হিল + ফরিক-পরিসংখ্যান — UI আটকাবে না।
  Future<void> _enrichInBackground() async {
    if (_enriching) return;
    _enriching = true;
    try {
      await _healPhotoPaths();
      await _refreshForikStats();
      if (!_disposed) notifyListeners();
    } catch (e) {
      debugPrint('Background enrich failed: $e');
    } finally {
      _enriching = false;
    }
  }

  void setForik(String f) {
    selectedForik = f;
    load();
  }

  void setClass(String c) {
    selectedClass = c;
    selectedForik = ''; // ক্লাস বদলালে ফরিক আবার বাছতে হবে
    load();
  }

  /// `''` / `active` / `inactive` — ডেটা আবার পড়া লাগে না, ইন-মেমোরি ফিল্টার।
  void setStatus(String s) {
    if (selectedStatus == s) return;
    selectedStatus = s;
    notifyListeners();
  }

  /// ক্লাস + ফরিক + স্ট্যাটাস সব রিসেট ("All" বাটন)।
  void resetFilters() {
    selectedClass = '';
    selectedForik = '';
    selectedStatus = '';
    load();
  }

  /// সার্চের সময় নির্বাচিত ফরিক filter-ও প্রয়োগ হবে।
  /// প্রতিটি কিস্ট্রোকে DB না চাপিয়ে 300ms ডিবাউন্স করা হয়।
  void search(String q) {
    _query = q;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      _runSearch(_query);
    });
  }

  Future<void> _runSearch(String q) async {
    final int requestId = ++_searchRequest;
    final String? forik = selectedForik.isEmpty ? null : selectedForik;
    final List<Student> results = q.isEmpty
        ? _students
        : await DatabaseHelper.instance.search(
            q,
            forikFilter: forik,
            classFilter: selectedClass.isEmpty ? null : selectedClass,
          );
    if (requestId != _searchRequest) return; // পুরনো (stale) ফলাফল বাদ
    _filtered = results;
    notifyListeners();
  }

  void toggleSerial(bool v) {
    isSerialMode = v;
    _prefs?.setBool('serialMode', v);
    notifyListeners();
  }

  void setGridMode(bool v) {
    isGridMode = v;
    _prefs?.setBool('gridMode', v);
    notifyListeners();
  }

  void setThemeMode(ThemeMode mode) {
    themeMode = mode;
    _prefs?.setString('themeMode', mode.name);
    notifyListeners();
  }

  // ---- প্রতিষ্ঠান কাস্টমাইজ (নাম/লোগো) — অ্যাপ হেডার ও রিপোর্ট ফরমে দেখা যায় ----
  String institutionName = '';
  String? institutionLogoPath;

  void setInstitutionName(String name) {
    institutionName = name.trim();
    _prefs?.setString('institutionName', institutionName);
    notifyListeners();
  }

  Future<void> setInstitutionLogo(String? path) async {
    institutionLogoPath = path;
    if (path == null) {
      await _prefs?.remove('institutionLogoPath');
    } else {
      await _prefs?.setString('institutionLogoPath', path);
    }
    notifyListeners();
  }

  // ---- S1/S2: ওনবোর্ডিং-অবস্থা ----------------------------------------------

  /// ওনবোর্ডিং স্ক্রিন দেখানো দরকার কি না — প্রিফস-ক্যাশ (`AppBoot`) থেকে শুরু
  /// হয়, DB-যাচাই (`ListScreen._verifyOnboarding`) বা রিসেটে হালনাগাদ হয়।
  /// `ListScreen` শুধু এটিই দেখে সিদ্ধান্ত নেয়, তাই রিসেটের পর রিস্টার্ট
  /// ছাড়াই ওনবোর্ডিং পর্দা ফিরে আসে।
  bool needsOnboarding = !AppBoot.onboarded;

  void setNeedsOnboarding(bool value) {
    if (needsOnboarding == value) return;
    needsOnboarding = value;
    AppBoot.setOnboarded(!value); // ক্যাশ — পরের খোলাতেও মিলবে
    notifyListeners();
  }

  /// **S2 — নতুন মাদ্রাসার জন্য ইন-মেমরি পরিষ্কার**: প্রতিষ্ঠান-নাম/লোগো,
  /// ফিল্টার, তালিকা, ডক-ম্যাপ, ফরিক-পরিসংখ্যান সব ফাঁকা + ওনবোর্ডিং পর্দায়
  /// ফিরে যাই। (ডেটাবেস ও প্রিফসের কাজ `ResetService` করে।)
  Future<void> clearForNewMadrasa() async {
    institutionName = '';
    institutionLogoPath = null;
    selectedClass = '';
    selectedForik = '';
    selectedStatus = '';
    _query = '';
    _students = <Student>[];
    _filtered = <Student>[];
    _docs = {};
    _forikStats = <ForikStat>[];
    classes = <String>[];
    foriks = <String>[];
    await _prefs?.remove('institutionName');
    await _prefs?.remove('institutionLogoPath');
    needsOnboarding = true;
    await AppBoot.setOnboarded(false);
    notifyListeners();
  }

  /// ডকুমেন্ট স্ক্যানের ডিফল্ট ফিল্টার (সেটিংসে বাছাই, স্ক্যান-স্ক্রিনে প্রয়োগ)।
  DocumentFilterMode defaultDocFilter = DocumentFilterMode.magic;

  void setDefaultDocFilter(DocumentFilterMode mode) {
    defaultDocFilter = mode;
    _prefs?.setString('defaultDocFilter', mode.name);
    notifyListeners();
  }

  /// বাগ ফিক্স: ফরিক স্ট্যাট সবসময় বর্তমান ক্লাস ফিল্টার মেনে রিফ্রেশ হয়।
  /// আগে কয়েকটি মেথড ফিল্টার ছাড়া getForikStats() কল করত — ফলে ক্লাস বাছাই
  /// করা অবস্থায় ক্যাপচার/ডিলিটের পরেই chip-গুলোতে সব ক্লাসের ফরিক ঢুকে যেত।
  Future<void> _refreshForikStats() async {
    final String? classFilter = selectedClass.isEmpty ? null : selectedClass;
    _forikStats = await DatabaseHelper.instance.getForikStats(
      classFilter: classFilter,
    );
  }

  Future<void> markCaptured(String dakhila, String path) async {
    final idx = _students.indexWhere((s) => s.dakhila == dakhila);
    if (idx != -1) {
      _students[idx].imagePath = path;
      _students[idx].isCaptured = 1;
    }
    final fIdx = _filtered.indexWhere((s) => s.dakhila == dakhila);
    if (fIdx != -1) {
      _filtered[fIdx].imagePath = path;
      _filtered[fIdx].isCaptured = 1;
    }
    // 3-Doc: PHOTO doc মেমোরিতে আপডেট
    _docs.putIfAbsent(dakhila, () => {})[DocType.PHOTO] = StudentDocument(
      dakhila: dakhila,
      type: DocType.PHOTO,
      filePath: path,
      ext: path.contains('.') ? path.split('.').last.toLowerCase() : 'jpg',
      status: 1,
    );
    for (final list in _allLists) {
      final i = list.indexWhere((s) => s.dakhila == dakhila);
      if (i != -1) list[i].totalDocs = _docs[dakhila]?.length ?? 0;
    }
    await _refreshForikStats();
    notifyListeners();
  }

  /// ক্যামেরা/ডিস্ক থেকে সরাসরি ডকুমেন্ট সেভ (ফাইল আগেই সঠিক পাথে থাকলে)।
  Future<void> markDocumentSaved(
      String dakhila, DocType type, String path) async {
    final ext = path.contains('.') ? path.split('.').last.toLowerCase() : 'jpg';
    final doc = StudentDocument(
      dakhila: dakhila,
      type: type,
      filePath: path,
      ext: ext,
      mimeType: StudentDocument.mimeTypeForExt(ext),
      status: 1,
      updatedAt: DateTime.now().toIso8601String(),
    );
    await DatabaseHelper.instance.upsertDocument(doc);
    _docs.putIfAbsent(dakhila, () => {})[type] = doc;
    for (final list in _allLists) {
      final i = list.indexWhere((x) => x.dakhila == dakhila);
      if (i != -1) list[i].totalDocs = _docs[dakhila]?.length ?? 0;
    }
    notifyListeners();
  }

  /// ছবি মোছা (রেকর্ড রিসেট + ফাইল ট্র্যাশে সরানো — Undo সুবিধার জন্য)।
  /// রিটার্ন: ট্র্যাশ ফাইলের পাথ (null = ফাইল ছিল না)।
  Future<String?> clearCaptured(String dakhila) async {
    final sources = [..._students, ..._filtered];
    String? trashPath;
    for (final s in sources) {
      if (s.dakhila == dakhila && s.imagePath != null) {
        final src = File(s.imagePath!);
        if (await src.exists()) {
          try {
            final appDir = await getExternalStorageDirectory() ??
                await getApplicationDocumentsDirectory();
            final trashDir = Directory('${appDir.path}/Trash');
            if (!await trashDir.exists()) {
              await trashDir.create(recursive: true);
            }
            final stamp = DateTime.now().millisecondsSinceEpoch;
            trashPath = '${trashDir.path}/${dakhila}_$stamp.jpg';
            await src.rename(trashPath);
          } catch (e) {
            debugPrint('Trash move failed: $e');
          }
        }
        break;
      }
    }
    // গ্যালারির কপিও মুছে দিই (best-effort)
    await GallerySaver.deleteFromGallery(fileName: '$dakhila.jpg');

    await DatabaseHelper.instance.clearImage(dakhila);
    _docs[dakhila]?.remove(DocType.PHOTO);
    for (final list in _allLists) {
      final idx = list.indexWhere((s) => s.dakhila == dakhila);
      if (idx != -1) {
        list[idx].imagePath = null;
        list[idx].isCaptured = 0;
        list[idx].totalDocs = _docs[dakhila]?.length ?? 0;
      }
    }
    await _refreshForikStats();
    notifyListeners();
    if (trashPath != null) _scheduleTrashCleanup(trashPath);
    return trashPath;
  }

  /// স্টোরেজ ফিক্স: Undo-র ৬ সেকেন্ড উইন্ডোর মধ্যে অ্যাপ বন্ধ হলে
  /// Future.delayed আর চলে না — ট্র্যাশ ফাইল ফাঁকি থেকে যেত। প্রতি রানে
  /// একবার ট্র্যাশ স্ক্যান করে ১ মিনিটের পুরনো ফাইল মুছে দেয় (সদ্য তৈরি
  /// ফাইল = সম্ভবত চলমান Undo উইন্ডো — সেটা নিজের টাইমারে মুছে যাবে)।
  Future<void> _sweepTrashOnce() async {
    if (_trashSwept) return;
    _trashSwept = true;
    try {
      final appDir = await getExternalStorageDirectory() ??
          await getApplicationDocumentsDirectory();
      final trashDir = Directory('${appDir.path}/Trash');
      if (!await trashDir.exists()) return;
      final cutoff = DateTime.now().subtract(const Duration(minutes: 1));
      await for (final entity in trashDir.list()) {
        if (entity is! File) continue;
        try {
          final stat = await entity.stat();
          if (stat.modified.isBefore(cutoff)) await entity.delete();
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('Trash sweep failed: $e');
    }
  }

  /// ৬ সেকেন্ড পর ট্র্যাশ ফাইল মুছে ফেলে (Undo না করলে)।
  void _scheduleTrashCleanup(String trashPath) {
    _undoFlags[trashPath] = false;
    Future.delayed(const Duration(seconds: 6), () async {
      final undone = _undoFlags[trashPath] ?? false;
      _undoFlags.remove(trashPath);
      if (undone) return;
      try {
        final f = File(trashPath);
        if (await f.exists()) await f.delete();
      } catch (e) {
        debugPrint('Trash cleanup failed: $e');
      }
    });
  }

  /// Undo: ট্র্যাশ থেকে ছবি ফেরত + রেকর্ড পুনঃস্থাপন।
  Future<void> restoreFromTrash(String dakhila, String trashPath) async {
    _undoFlags[trashPath] = true;
    // ডিলিটের পর ইতিমধ্যে নতুন ছবি তোলা হলে restore বাদ — ট্র্যাশ মুছে যাবে
    final all = await DatabaseHelper.instance.getAllStudents();
    Student? current;
    for (final s in all) {
      if (s.dakhila == dakhila) {
        current = s;
        break;
      }
    }
    if (current != null && current.isCaptured == 1) {
      try {
        final f = File(trashPath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
      return;
    }
    // বাগ ফিক্স: v2 লেআউটেই ফেরত বসানো (আগে পুরনো flat DakhilaCamera/ ফোল্ডারে
    // যেত — ফলে ফোল্ডার-গঠন অসঙ্গত হতো ও আবার তুললে orphan ফাইল থেকে যেত)।
    if (current == null) {
      // DB-তে ছাত্র নেই — ফেরানো অর্থহীন; ট্র্যাশ ফাইল পরিষ্কার করে দিই।
      try {
        final stale = File(trashPath);
        if (await stale.exists()) await stale.delete();
      } catch (_) {}
      return;
    }
    final dest = await StorageService.documentPath(
      current.className,
      current.forikNo,
      dakhila,
      DocType.PHOTO,
      'jpg',
    );
    try {
      await File(trashPath).rename(dest);
    } catch (e) {
      // একই ভলিউমে rename ব্যর্থ হলে copy+delete fallback
      try {
        await File(trashPath).copy(dest);
        await File(trashPath).delete();
      } catch (e2) {
        debugPrint('Restore failed: $e2');
        return;
      }
    }
    await DatabaseHelper.instance.updateImage(dakhila, dest);
    _docs.putIfAbsent(dakhila, () => {})[DocType.PHOTO] = StudentDocument(
      dakhila: dakhila,
      type: DocType.PHOTO,
      filePath: dest,
      ext: 'jpg',
      status: 1,
    );
    for (final list in _allLists) {
      final idx = list.indexWhere((s) => s.dakhila == dakhila);
      if (idx != -1) {
        list[idx].imagePath = dest;
        list[idx].isCaptured = 1;
        list[idx].totalDocs = _docs[dakhila]?.length ?? 0;
      }
    }
    await _refreshForikStats();
    notifyListeners();
  }

  /// Fresh install/ফাইল হারানোর পর গ্যালারির কপি থেকে তোলা ছবি ফিরিয়ে আনে।
  /// দাখিলা নম্বর মিলিয়ে Pictures/DakhilaCamera → অ্যাপ ডিরেক্টরি কপি করে।
  /// রিটার্ন: রিকভার হওয়া ছবির সংখ্যা।
  Future<int> recoverFromGallery({
    void Function(int done, int total)? onProgress,
    TaskController? task,
  }) async {
    final names = (await GallerySaver.listGalleryPhotos()).toSet();
    final all = await DatabaseHelper.instance.getAllStudents();
    final targets = all.where((s) {
      final name = '${s.dakhila}.jpg';
      if (!names.contains(name)) return false;
      // এমনিতে তোলা এবং ফাইল জায়গামতো আছে → দরকার নেই
      if (s.isCaptured == 1 &&
          s.imagePath != null &&
          File(s.imagePath!).existsSync()) {
        return false;
      }
      return true;
    }).toList();

    var done = 0;
    var restored = 0;
    task?.setTotal(targets.length);
    for (final s in targets) {
      task?.checkpoint(); // S6: "বাতিল" চাইলে এখানেই থেমে যায়
      final name = '${s.dakhila}.jpg';
      // বাগ ফিক্স: v2 লেআউটে রিকভারি — documentPath নিজেই ফোল্ডার তৈরি করে দেয়।
      final dest = await StorageService.documentPath(
        s.className,
        s.forikNo,
        s.dakhila,
        DocType.PHOTO,
        'jpg',
      );
      final ok = await GallerySaver.copyGalleryPhoto(
        fileName: name,
        destPath: dest,
      );
      if (ok) {
        await DatabaseHelper.instance.updateImage(s.dakhila, dest);
        _docs.putIfAbsent(s.dakhila, () => {})[DocType.PHOTO] = StudentDocument(
          dakhila: s.dakhila,
          type: DocType.PHOTO,
          filePath: dest,
          ext: 'jpg',
          status: 1,
        );
        for (final list in _allLists) {
          final idx = list.indexWhere((x) => x.dakhila == s.dakhila);
          if (idx != -1) {
            list[idx].imagePath = dest;
            list[idx].isCaptured = 1;
          }
        }
        restored++;
      }
      done++;
      onProgress?.call(done, targets.length);
      task?.progress(done);
    }
    if (restored > 0) {
      await _refreshForikStats();
      notifyListeners();
    }
    return restored;
  }

  /// পুরনো flat/v2 ফাইলকে student/PHOTO|BIRTH|FORM/দাখিলা.ext লেআউটে সাজায়।
  /// Copy ও DB update সফল হওয়ার আগে কোনো source file মুছে না, তাই মাঝপথে
  /// ব্যর্থ হলেও পুরনো ফাইল অক্ষত থাকে।
  Future<int> migrateStorageToV2({
    void Function(int done, int total)? onProgress,
    TaskController? task,
  }) async {
    final all = await DatabaseHelper.instance.getAllStudents();
    final docsByDakhila = await DatabaseHelper.instance.getAllDocumentsMap();
    final targets = <(Student, StudentDocument)>[];
    for (final student in all) {
      final docs = docsByDakhila[student.dakhila]?.values.toList() ?? [];
      final hasPhotoDoc = docs.any((doc) => doc.type == DocType.PHOTO);
      for (final doc in docs) {
        if (File(doc.filePath).existsSync() && !_isStructuredPath(doc)) {
          targets.add((student, doc));
        }
      }
      // খুব পুরনো DB-তে PHOTO document row না থাকলেও image_path থাকলে সেটিও সাজাই।
      if (!hasPhotoDoc &&
          student.imagePath != null &&
          File(student.imagePath!).existsSync()) {
        final ext = p.extension(student.imagePath!).replaceFirst('.', '');
        targets.add((
          student,
          StudentDocument(
            dakhila: student.dakhila,
            type: DocType.PHOTO,
            filePath: student.imagePath!,
            ext: ext.isEmpty ? 'jpg' : ext,
          ),
        ));
      }
    }
    var done = 0;
    var moved = 0;
    task?.setTotal(targets.length);
    for (final (student, doc) in targets) {
      task?.checkpoint(); // S6: "বাতিল" চাইলে এখানেই থেমে যায়
      final oldPath = doc.filePath; // mutation-এর আগে source path ধরে রাখি
      final newPath = await StorageService.copyToStudentFolder(
        className: student.className,
        forik: student.forikNo,
        dakhila: student.dakhila,
        type: doc.type,
        oldPath: oldPath,
      );
      if (newPath != null) {
        try {
          if (doc.type == DocType.PHOTO) {
            await DatabaseHelper.instance.updateImage(student.dakhila, newPath);
          } else {
            await DatabaseHelper.instance.upsertDocument(StudentDocument(
              dakhila: student.dakhila,
              type: doc.type,
              filePath: newPath,
              ext: doc.ext,
              mimeType: doc.mimeType,
              status: doc.status,
            ));
          }
          for (final list in _allLists) {
            final i = list.indexWhere((x) => x.dakhila == student.dakhila);
            if (i != -1 && doc.type == DocType.PHOTO) {
              list[i].imagePath = newPath;
            }
          }
          _docs.putIfAbsent(student.dakhila, () => {})[doc.type] =
              StudentDocument(
            dakhila: student.dakhila,
            type: doc.type,
            filePath: newPath,
            ext: doc.ext,
            mimeType: doc.mimeType,
            status: doc.status,
          );
          // নতুন path-এ কপি ও DB record দুই-ই সফল; এবার শুধু source মুছি।
          final oldFile = File(oldPath);
          if (oldPath != newPath && await oldFile.exists()) {
            await oldFile.delete();
          }
          moved++;
        } catch (_) {
          // DB update/delete ব্যর্থ হলেও source রাখা হয়; পরেরবার আবার চেষ্টা করা যাবে।
        }
      }
      done++;
      onProgress?.call(done, targets.length);
      task?.progress(done);
    }
    if (moved > 0) notifyListeners();
    return moved;
  }

  bool _isStructuredPath(StudentDocument doc) {
    final parts = doc.filePath.replaceAll('\\', '/').split('/');
    return parts.length >= 2 && parts[parts.length - 2] == doc.type.name;
  }

  /// Phase 7: ডকুমেন্ট (PHOTO/BIRTH/FORM) ছাত্রের ফোল্ডারে কপি করে সেভ করে।
  Future<void> assignDocument({
    required String dakhila,
    required DocType type,
    required String srcPath,
  }) async {
    // ছাত্র খুঁজি (ফিল্টারে না থাকলে DB থেকে)
    Student? target;
    for (final x in _students) {
      if (x.dakhila == dakhila) {
        target = x;
        break;
      }
    }
    target ??= () {
      for (final x in _filtered) {
        if (x.dakhila == dakhila) return x;
      }
      return null;
    }();
    if (target == null) {
      final all = await DatabaseHelper.instance.getAllStudents();
      for (final x in all) {
        if (x.dakhila == dakhila) {
          target = x;
          break;
        }
      }
    }
    if (target == null) {
      throw StateError('$dakhila দাখিলার ছাত্র পাওয়া যায়নি');
    }

    final ext = srcPath.contains('.')
        ? srcPath.split('.').last.toLowerCase()
        : (type == DocType.PHOTO ? 'jpg' : 'pdf');
    if (type == DocType.BIRTH && ext == 'pdf') {
      throw StateError('জন্মসনদ অবশ্যই JPG/PNG ফরম্যাটে হবে (PDF নয়)');
    }
    final newPath = await StorageService.copyToStudentFolder(
      className: target.className,
      forik: target.forikNo,
      dakhila: dakhila,
      type: type,
      oldPath: srcPath,
    );
    if (newPath == null) throw StateError('ফাইল কপি ব্যর্থ');

    final mime = ext == 'pdf'
        ? 'application/pdf'
        : (ext == 'png' ? 'image/png' : 'image/jpeg');
    final doc = StudentDocument(
      dakhila: dakhila,
      type: type,
      filePath: newPath,
      ext: ext,
      mimeType: mime,
      status: 1,
      updatedAt: DateTime.now().toIso8601String(),
    );
    if (type == DocType.PHOTO) {
      await DatabaseHelper.instance.updateImage(dakhila, newPath);
    } else {
      await DatabaseHelper.instance.upsertDocument(doc);
    }
    _docs.putIfAbsent(dakhila, () => {})[type] = doc;
    for (final list in _allLists) {
      final i = list.indexWhere((x) => x.dakhila == dakhila);
      if (i != -1) {
        if (type == DocType.PHOTO) {
          list[i].imagePath = newPath;
          list[i].isCaptured = 1;
        }
        list[i].totalDocs = _docs[dakhila]?.length ?? 0;
      }
    }
    notifyListeners();
  }

  /// ডকুমেন্ট মুছে ফেলা (ফাইল + DB)।
  Future<void> removeDocument({
    required String dakhila,
    required DocType type,
  }) async {
    final document = _docs[dakhila]?[type];
    final path = document?.filePath;
    if (type == DocType.PHOTO) {
      await DatabaseHelper.instance.clearImage(dakhila);
    } else {
      await DatabaseHelper.instance.deleteDocument(dakhila, type);
    }
    if (path != null) {
      try {
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (e) {
        debugPrint('Doc file delete failed: $e');
      }
    }
    // Public gallery backup-ও একই document-এর সঙ্গে সরাই।
    if (document != null && document.ext.toLowerCase() != 'pdf') {
      final fileName = type == DocType.PHOTO
          ? '$dakhila.${document.ext}'
          : '${dakhila}_${type.name}.${document.ext}';
      await GallerySaver.deleteFromGallery(fileName: fileName);
    }
    _docs[dakhila]?.remove(type);
    for (final list in _allLists) {
      final i = list.indexWhere((x) => x.dakhila == dakhila);
      if (i != -1) {
        if (type == DocType.PHOTO) {
          list[i].imagePath = null;
          list[i].isCaptured = 0;
        }
        list[i].totalDocs = _docs[dakhila]?.length ?? 0;
      }
    }
    await _refreshForikStats();
    notifyListeners();
  }

  /// Phase 7: `281_BIRTH.pdf` নামের একাধিক ফাইল একসাথে ইমপোর্ট।
  Future<({int assigned, int skipped})> bulkImportDocuments(
      List<String> paths, {
    TaskController? task,
  }) async {
    var assigned = 0;
    var skipped = 0;
    task?.setTotal(paths.length);
    for (final path in paths) {
      task?.checkpoint(); // S6: "বাতিল" চাইলে এখানেই থেমে যায়
      final parsed = parseBulkDocName(p.basename(path));
      if (parsed == null) {
        skipped++;
        continue;
      }
      final (dakhila, type) = parsed;
      try {
        await assignDocument(dakhila: dakhila, type: type, srcPath: path);
        assigned++;
      } catch (_) {
        skipped++;
      }
      task?.progress(assigned + skipped);
    }
    return (assigned: assigned, skipped: skipped);
  }

  /// ফোল্ডার থেকে এক ধরনের ডকুমেন্ট বাল্ক-ইমপোর্ট — প্রতিটি ফাইলের নাম
  /// দাখিলা নম্বর হতে হবে (যেমন 281.jpg)। নেটিভ চ্যানেল আগে ফোল্ডারটি
  /// ক্যাশের folder_import/-এ স্টেজ করে; প্রতিটি ফাইল ইমপোর্টের পরে সেই
  /// কপি মুছে ফেলা হয় — ফলে স্টোরেজ চাপ এক ফোল্ডারের সমানই থাকে।
  Future<({int assigned, int skipped, int total, bool cancelled})>
      importFolderDocuments(
    DocType type, {
    void Function(int done, int total)? onProgress,
    bool Function()? shouldStop,
    TaskController? task,
  }) async {
    final stagedCount = await GallerySaver.pickAndStageFolder();
    if (stagedCount == null) throw StateError('বাতিল করা হয়েছে');
    if (stagedCount < 0) throw StateError('ফোল্ডার কপি করা যায়নি');
    if (stagedCount == 0) {
      return (assigned: 0, skipped: 0, total: 0, cancelled: false);
    }

    final stageDir =
        Directory('${(await getTemporaryDirectory()).path}/folder_import');
    final files = <File>[];
    await for (final e in stageDir.list(recursive: true)) {
      if (e is File) files.add(e);
    }
    files.sort((a, b) => a.path.compareTo(b.path));

    var assigned = 0;
    var skipped = 0;
    var cancelled = false;
    var done = 0;
    for (final f in files) {
      if (shouldStop?.call() ?? false) {
        cancelled = true;
        break;
      }
      final stem = p.basenameWithoutExtension(f.path).trim();
      final ext = p.extension(f.path).replaceFirst('.', '').toLowerCase();
      final dakhila = RegExp(r'^\d+$').hasMatch(stem) ? stem : null;
      try {
        if (dakhila == null || !type.allowedExtensions.contains(ext)) {
          throw StateError('bad file name or extension');
        }
        await assignDocument(dakhila: dakhila, type: type, srcPath: f.path);
        assigned++;
      } catch (_) {
        skipped++;
      }
      try {
        if (await f.exists()) await f.delete();
      } catch (_) {}
      done++;
      onProgress?.call(done, files.length);
      task?.progress(done);
    }
    try {
      if (await stageDir.exists()) await stageDir.delete(recursive: true);
    } catch (_) {}
    return (
      assigned: assigned,
      skipped: skipped,
      total: files.length,
      cancelled: cancelled,
    );
  }

  /// Settings: সব image document গ্যালারির public Pictures/DakhilaCamera-তে
  /// ব্যাকআপ করে। ফলে Android/data লুকানো থাকলেও PHOTO/BIRTH/FORM দেখা যায়।
  /// PDF অ্যাপের নিজের FORM folder-এ থাকে; MediaStore image album-এ PDF রাখা হয় না।
  Future<int> backupAllToGallery({
    void Function(int done, int total)? onProgress,
    TaskController? task,
  }) async {
    final docs = await DatabaseHelper.instance.getAllDocumentsMap();
    final imageDocs = docs.values
        .expand((byType) => byType.values)
        .where((doc) => doc.ext.toLowerCase() != 'pdf')
        .toList();
    var done = 0;
    var ok = 0;
    task?.setTotal(imageDocs.length);
    for (final doc in imageDocs) {
      task?.checkpoint(); // S6: "বাতিল" চাইলে এখানেই থেমে যায়
      final f = File(doc.filePath);
      if (await f.exists()) {
        final fileName = doc.type == DocType.PHOTO
            ? '${doc.dakhila}.${doc.ext}'
            : '${doc.dakhila}_${doc.type.name}.${doc.ext}';
        final saved = await GallerySaver.saveToGallery(
          filePath: doc.filePath,
          fileName: fileName,
        );
        if (saved) ok++;
      }
      done++;
      onProgress?.call(done, imageDocs.length);
      task?.progress(done);
    }
    return ok;
  }

  /// ডিভাইস থেকে বাছাই করা JSON ফাইল ইমপোর্ট (পুরনো ডেটার বদলে)।
  Future<ReplaceReport> importFromJsonFile(String filePath,
      {TaskController? task}) async {
    final raw = await File(filePath).readAsString();
    task?.progress(0, total: 2);
    task?.checkpoint(); // পড়ার পরে, লেখার আগে
    final List<Map<String, dynamic>> maps =
        await Isolate.run(() => Student.parseJsonToMaps(raw));
    if (maps.isEmpty) return ReplaceReport();
    task?.progress(1, total: 2);
    task?.checkpoint();
    task?.committing(label: 'তালিকা লেখা হচ্ছে...');
    final report = await DatabaseHelper.instance.replaceAllStudents(maps);
    await load();
    task?.progress(2, total: 2);
    return report;
  }

  /// ডিভাইস থেকে বাছাই করা Excel (.xlsx) ফাইল ইমপোর্ট।
  Future<ReplaceReport> importFromExcelFile(String filePath,
      {TaskController? task}) async {
    final bytes = await File(filePath).readAsBytes();
    task?.progress(0, total: 2);
    task?.checkpoint(); // পড়ার পরে, লেখার আগে
    final maps = await ExcelParser.parseFromBytesInIsolate(bytes);
    if (maps.isEmpty) return ReplaceReport();
    task?.progress(1, total: 2);
    task?.checkpoint();
    task?.committing(label: 'তালিকা লেখা হচ্ছে...');
    final report = await DatabaseHelper.instance.replaceAllStudents(maps);
    await load();
    task?.progress(2, total: 2);
    return report;
  }

  /// সব রেকর্ড মুছে বান্ডেল ডেটা পুনরায় ইমপোর্ট (পরের load()-এ)।
  ///
  /// S6: `task` দিলে ডিলিট-ট্রানজ্যাকশনের ঠিক আগে ক্যানসেল চেক হয়
  /// (শুরু হওয়ার পরে ক্যানসেল নয় — আধা-মুছে-ফেলা অবস্থা এড়াতে)।
  Future<void> resetData({TaskController? task}) async {
    selectedForik = '';
    _query = '';
    task?.checkpoint();
    task?.committing(label: 'ডেটা রিসেট হচ্ছে...');
    await DatabaseHelper.instance.deleteAllStudents();
    await load();
  }

  Student? getNext(String currentDakhila) {
    final int i = _filtered.indexWhere((s) => s.dakhila == currentDakhila);
    if (i != -1 && i + 1 < _filtered.length) {
      return _filtered[i + 1];
    }
    return null;
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    super.dispose();
  }
}
