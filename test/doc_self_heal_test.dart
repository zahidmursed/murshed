import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/document.dart';
import 'package:jamiatussunnah_apps/services/storage_service.dart';

/// স্ব-নিরাময়: DB-র `file_path` বাসি হলে ডিস্কে ফাইল খুঁজে পাওয়া
/// (`SyncService._healDocFile` → `StorageService.findDocumentFile`)।
void main() {
  late Directory base;

  setUp(() async {
    base = await Directory.systemTemp.createTemp('self_heal');
    StorageService.testBaseDir = base;
  });

  tearDown(() async {
    StorageService.testBaseDir = null;
    if (await base.exists()) await base.delete(recursive: true);
  });

  /// v2-লেআউটে ফাইল লেখে (documentPath ফোল্ডারও বানায়)।
  Future<File> writeDoc(
      String className, String forik, String dakhila, DocType type, String ext) async {
    final p =
        await StorageService.documentPath(className, forik, dakhila, type, ext);
    final f = File(p);
    await f.writeAsBytes(const [1, 2, 3]);
    return f;
  }

  test('প্রত্যাশিত পথেই ফাইল থাকলে সেই পাথ', () async {
    final f = await writeDoc('হিফজ', '1', '554', DocType.PHOTO, 'png');
    final p = await StorageService.findDocumentFile('554', DocType.PHOTO,
        className: 'হিফজ', forik: '1');
    expect(p, f.path);
  });

  test('ডেটাবেজের ক্লাস/ফরিক বদলে গেলেও v2-গাছে খুঁজে পায়', () async {
    final f = await writeDoc('পুরনো ক্লাস', '2', '554', DocType.BIRTH, 'jpg');
    final p = await StorageService.findDocumentFile('554', DocType.BIRTH,
        className: 'নতুন ক্লাস', forik: '1');
    // Windows-এ Directory.list-এর পথ `\`-সেপারেটেড; Android-এ সবই `/`।
    expect(p?.replaceAll('\\', '/'), f.path.replaceAll('\\', '/'),
        reason: 'পুরনো পথ বাসি হলেও ডিস্ক-স্ক্যানে ডক মিলে যায়');
  });

  test('টাইপে-অগ্রহণযোগ্য ফাইল ফেরে না (PHOTO-স্লটে PDF)', () async {
    await writeDoc('হিফজ', '1', '554', DocType.FORM, 'pdf');
    final p = await StorageService.findDocumentFile('554', DocType.PHOTO,
        className: 'হিফজ', forik: '1');
    expect(p, isNull);
  });

  test('কোথাও না-থাকলে null (কলার FILE_MISSING চিহ্ন দেয়)', () async {
    expect(
        await StorageService.findDocumentFile('999', DocType.PHOTO,
            className: 'হিফজ', forik: '1'),
        isNull);
  });
}
