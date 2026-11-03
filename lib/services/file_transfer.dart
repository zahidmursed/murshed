import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../models/chat_models.dart';
import 'sync_api.dart';

/// চ্যাটের ফাইল ট্রান্সফার (P৭ / F৯) — **স্ট্রিমড টুকরো-আপলোদ + রিজিউম**।
///
/// কেন টুকরো: ফোনে ৪০MB ভিডিও একসঙ্গে POST করলে (ক) Apache/PHP-এর
/// `upload_max_filesize` আটকায়, (খ) নেট ছিঁড়লে পুরো ফাইল আবার পাঠাতে হয়,
/// (গ) UI-তে প্রগ্রেস দেখানোর উপায় থাকে না। তাই ১MB টুকরো, প্রতিটি আলাদা
/// রিট্রাই-যোগ্য — সার্ভার যেগুলোর নাম [resume] করা আপলোদে ফেরত দেয়
/// (`file_init.php` → `uploaded:[…]`), সেগুলো বাদ দিয়ে বাকিগুলোই যায়।
///
/// বিশুদ্ধ অংশগুলো (মাইম/কিন্ড-ধারণা, সাইজ-যাচাই, টুকরোর হিসাব) `static` —
/// নেটওয়ার্ক/ফাইল ছাড়াই টেস্ট করা যায় (`test/file_transfer_test.dart`)।
class FileTransfer {
  final SyncApi api;

  FileTransfer({required this.api});

  /// সার্ভারের `FILE_CHUNK_SIZE`-এর সঙ্গে মিলিয়ে রাখা হয় (server/api/_file_lib.php)
  static const int chunkSize = 1048576;

  /// কিন্ড-প্রতি সর্বোচ্চ আকার — সার্ভারের `FILE_MAX_BYTES`-এর প্রতিরূপ।
  /// (সার্ভারই চূড়ান্ত; এটি শুধু অতিরিক্ত ব্যান্ডউইথ নষ্ট হওয়া আগেই থামায়।)
  static const Map<String, int> maxBytes = {
    'image': 10 * 1024 * 1024,
    'video': 50 * 1024 * 1024,
    'audio': 20 * 1024 * 1024,
    'document': 20 * 1024 * 1024,
  };

  static const List<String> blockedExtensions = [
    'php', 'php3', 'php4', 'php5', 'phtml', 'phar', 'pl', 'py', 'cgi', 'asp',
    'aspx', 'jsp', 'js', 'sh', 'bat', 'cmd', 'exe', 'dll', 'msi', 'apk', 'jar',
    'html', 'htm', 'svg', 'xml', 'htaccess', 'key', 'vbs', 'ps1',
  ];

  // -----------------------------------------------------------------
  // বিশুদ্ধ হিসাব (টেস্টযোগ্য)
  // -----------------------------------------------------------------

  static String extensionOf(String path) {
    final base = path.split(Platform.pathSeparator).last;
    final i = base.lastIndexOf('.');
    if (i <= 0 || i == base.length - 1) return '';
    return base.substring(i + 1).toLowerCase();
  }

  static String fileNameOf(String path) =>
      path.split(Platform.pathSeparator).last;

  /// এক্সটেনশন → MIME (ছোট তালিকা; অজানা হলে `application/octet-stream`,
  /// সার্ভার ম্যাজিক-বাইট থেকে প্রকৃত মাইম বসিয়ে দেয়)।
  static String mimeOf(String path) {
    const table = {
      'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png',
      'gif': 'image/gif', 'webp': 'image/webp', 'bmp': 'image/bmp',
      'mp4': 'video/mp4', 'mov': 'video/quicktime', 'webm': 'video/webm',
      'mkv': 'video/x-matroska', '3gp': 'video/3gpp',
      'mp3': 'audio/mpeg', 'ogg': 'audio/ogg', 'wav': 'audio/wav',
      'm4a': 'audio/mp4', 'aac': 'audio/aac', 'flac': 'audio/flac',
      'pdf': 'application/pdf', 'txt': 'text/plain', 'csv': 'text/csv',
      'md': 'text/markdown', 'zip': 'application/zip',
      'doc': 'application/msword',
      'docx': 'application/vnd.openxmlformats-officedocument'
          '.wordprocessingml.document',
      'xls': 'application/vnd.ms-excel',
      'xlsx': 'application/vnd.openxmlformats-officedocument'
          '.spreadsheetml.sheet',
      'ppt': 'application/vnd.ms-powerpoint',
      'pptx': 'application/vnd.openxmlformats-officedocument'
          '.presentationml.presentation',
    };
    return table[extensionOf(path)] ?? 'application/octet-stream';
  }

  static String kindOf(String mime) {
    if (mime.startsWith('image/')) return 'image';
    if (mime.startsWith('video/')) return 'video';
    if (mime.startsWith('audio/')) return 'audio';
    return 'document';
  }

  @visibleForTesting
  static int chunkCountFor(int size) =>
      size <= 0 ? 0 : (size / chunkSize).ceil();

  /// [i] তম টুকরোর আসল দৈর্ঘ্য — শেষ টুকরো ছোট হয়।
  @visibleForTesting
  static int chunkLength(int size, int i) {
    final count = chunkCountFor(size);
    if (i < 0 || i >= count) return -1;
    if (i == count - 1) {
      final last = size - chunkSize * (count - 1);
      return last > 0 ? last : chunkSize;
    }
    return chunkSize;
  }

  /// সাইজ/এক্সটেনশন-যাচাই — সার্ভারের 413/415-এর আগেই থামানোর জন্য।
  /// ফেরত: null মানে ঠিক আছে; নাহলো ব্যবহারকারী-পাঠ্য বাংলা বার্তা।
  static String? reject(String path, int size) {
    final ext = extensionOf(path);
    if (ext.isNotEmpty && blockedExtensions.contains(ext)) {
      return 'এই ধরনের ফাইল পাঠানো যায় না ($ext)';
    }
    if (size <= 0) return 'ফাইলটি খালি';
    final kind = kindOf(mimeOf(path));
    final max = maxBytes[kind] ?? maxBytes['document']!;
    if (size > max) {
      return '${(size / 1048576).toStringAsFixed(1)}MB — $kind-এর সীমা '
          '${(max / 1048576).toStringAsFixed(0)}MB';
    }
    if (chunkCountFor(size) > 200) return 'ফাইলটি অনেক বড়';
    return null;
  }

  // -----------------------------------------------------------------
  // আপলোদ
  // -----------------------------------------------------------------

  /// পুরো ফাইলের SHA256 — স্ট্রিমে (মেমোরিতে একসঙ্গে নয়)।
  ///
  /// সার্ভার এই দাবি নিজের হাতে মিলিয়ে দেখে: লাইনে এক বাইট পাল্টালে commit
  /// `HASH_MISMATCH` দেয় আর আধা-সঠিক ফাইল কখনোই `ready` হয় না।
  @visibleForTesting
  static Future<String> sha256OfFile(String path) async {
    final digest = await sha256.bind(File(path).openRead()).first;
    return digest.toString();
  }

  /// [resume]-এর `uploaded` তালিকা খালি-থাকা অবস্থায় বানায় (ইনডেক্স সেট)।
  @visibleForTesting
  static Set<int> uploadedSet(List<dynamic> raw) =>
      raw.map((e) => (e as num).toInt()).toSet();

  /// init → বাকি টুকরো → commit; প্রতি টুকরোর পর [onProgress]।
  ///
  /// [existing] থাকলে (অফলাইন কিউ/রিস্টার্টের পর) সেই `attachment_id`-তেই
  /// চালিয়ে যায় — [file_init.php] যে ইনডেক্সগুলো ডিস্কে পূর্ণ-সাইজে আছে বলে
  /// জানায়, সেগুলো আবার পাঠানো হয় না।
  Future<ChatAttachment> upload({
    required String conversationId,
    required String localPath,
    ChatAttachment? existing,
    FutureOr<void> Function(ChatAttachment a)? onProgress,
  }) async {
    final file = File(localPath);
    if (!await file.exists()) {
      throw const SyncApiException(0, 'NO_FILE', 'ফাইলটি খুঁজে পাওয়া যায়নি');
    }
    final size = await file.length();
    final why = reject(localPath, size);
    if (why != null) {
      throw SyncApiException(0, 'LOCAL_REJECT', why);
    }
    final name = fileNameOf(localPath);
    final mime = mimeOf(localPath);
    final kind = kindOf(mime);

    // ১) লাইসেন্স (নতুন) বা রিজিউম (আগে-শুরু-হওয়া আপলোদ) — একই এন্ডপয়েন্ট
    var att = existing ??
        ChatAttachment(
            name: name, mime: mime, kind: kind, size: size, localPath: localPath);
    final declared = att.sha256.isNotEmpty
        ? att.sha256
        : await sha256OfFile(localPath);

    final initBody = <String, dynamic>{
      'conversation_id': conversationId,
      if (att.id.isNotEmpty) 'attachment_id': att.id,
      if (att.id.isEmpty) ...{
        'file_name': name,
        'mime_type': mime,
        'size_bytes': size,
        'sha256': declared,
      },
    };
    final init = await api.chatPost('file_init.php', initBody);
    final count = (init['chunk_count'] as num?)?.toInt() ?? chunkCountFor(size);
    final done = uploadedSet((init['uploaded'] as List?) ?? const []);
    att = att.copyWith(
      id: (init['attachment_id'] ?? att.id).toString(),
      kind: (init['kind'] ?? att.kind).toString(),
      chunkCount: count,
      chunkSize: (init['chunk_size'] as num?)?.toInt() ?? chunkSize,
      state: (init['state'] ?? 'uploading').toString(),
      sha256: declared,
      uploadedChunks: done.length,
    );
    if (att.state == 'ready') {
      await onProgress?.call(att);
      return att; // আগেই কমিট হয়ে গেছে (ডাবল-রিট্রাই)
    }
    await onProgress?.call(att);

    // ২) টুকরো — একই ফাইল-হ্যান্ডেল পজিশন করে পড়া হয় (প্রতি টুকরোয় নতুন
    // ওপেন করার চেয়ে সস্তা), ব্যর্থ হলে SyncApiException উপরে ওঠে
    final raf = await File(localPath).open(mode: FileMode.read);
    try {
      for (var i = 0; i < count; i++) {
        if (done.contains(i)) continue;
        final len = chunkLength(size, i);
        await raf.setPosition(i * chunkSize);
        final bytes = await raf.read(len);
        final res = await api.chatPutChunk(
          'file_chunk.php',
          {'id': att.id, 'index': '$i'},
          bytes,
          chunkSha256: sha256.convert(bytes).toString(),
        );
        att = att.copyWith(
          uploadedChunks: (res['received'] as num?)?.toInt() ?? (i + 1),
        );
        await onProgress?.call(att);
      }
    } finally {
      await raf.close();
    }

    // ৩) commit — সার্ভার মার্জ + হ্যাশ + ম্যাজিক-বাইট যাচাই করে
    final c = await api.chatPost('file_commit.php', {'attachment_id': att.id});
    final a = c['attachment'];
    if (a is! Map) {
      throw const SyncApiException(
          0, 'BAD_JSON', 'ফাইল কমিটের উত্তর বোঝা গেল না');
    }
    final ready = ChatAttachment.fromServer(a.cast<String, dynamic>())
        .copyWith(localPath: localPath, uploadedChunks: count);
    onProgress?.call(ready);
    return ready;
  }

  /// আপলোদ-হওয়া ফাইল বার্তা হিসেবে পাঠায় (`file_send.php`)।
  Future<Map<String, dynamic>> send({
    required String attachmentId,
    required String clientMsgId,
    String? caption,
  }) =>
      api.chatPost('file_send.php', {
        'attachment_id': attachmentId,
        'client_msg_id': clientMsgId,
        if (caption != null && caption.trim().isNotEmpty)
          'body': caption.trim(),
      });

  // -----------------------------------------------------------------
  // ডাউনলোড
  // -----------------------------------------------------------------

  /// চ্যাটের ফাইল → অ্যাপের `chat_files/<id>/<name>` (sha256 মিলিয়ে)।
  ///
  /// [name] ফাঁকা হলে `file` — নামে `/` বা `..` থাকলেও পথ-ট্রাভার্সাল হয় না,
  /// কারণ নিচে সেটি পরিষ্কার করা হয় (সার্ভার-এ লেখা নাম কখনো অক্ষরে-অক্ষরে
  /// বিশ্বাস করা হয় না)।
  Future<String> download({
    required ChatAttachment att,
    required String dir,
    void Function(double p)? onProgress,
  }) async {
    if (att.id.isEmpty) {
      throw const SyncApiException(0, 'NO_FILE', 'এই বার্তায় ফাইল নেই');
    }
    final safe = att.name.replaceAll(RegExp(r'[\\/]+'), '_').replaceAll('..', '_');
    final out = '$dir/${att.id}_$safe';
    final f = File(out);
    if (await f.exists() && await f.length() == att.size) {
      return out; // আগেই নেওয়া হয়েছে — আবার নেটওয়ার্কে যায় না
    }
    await api.downloadAttachment(
      attachmentId: att.id,
      savePath: out,
      expectSha256: att.sha256.isEmpty ? null : att.sha256,
      onProgress: att.size <= 0
          ? null
          : (got, total) => onProgress?.call(
              math.min(1.0, got / (total > 0 ? total : att.size))),
    );
    return out;
  }

  /// বার্তার attachment JSON (ডিবাগ/লগ) — UI-তে ব্যবহৃত হয় না।
  @visibleForTesting
  static String debugJson(ChatAttachment a) => jsonEncode(a.toJson());

  /// একটি ফোল্ডারের **সব ফাইল** মোছে (সাব-ডিরেक्टরিসহ), ডিরেक्टরি-কাঠামো
  /// রেখে — লগআউটের সময় নামানো চ্যাট-ফাইলের লোকাল কপির জন্য ব্যবহৃত।
  ///
  /// আটকা/আধা-লিখিত/প্রিমিশন-না-থাকা ফাইল নীরবে এড়িয়ে যায় (ক্র্যাশ নয় —
  /// শেয়ার-করা ট্যাবলেটে ডেটা-লিকেজ ঠেকাটাই উদ্দেশ্য, পরেরবার আবার চেষ্টা হবে)।
  /// ফেরত: মোছা ফাইলের সংখ্যা।
  static Future<int> purgeFiles(String dirPath) async {
    var removed = 0;
    try {
      final dir = Directory(dirPath);
      if (!await dir.exists()) return 0;
      await for (final e in dir.list(recursive: true, followLinks: false)) {
        if (e is! File) continue;
        try {
          await e.delete();
          removed++;
        } catch (_) {/* মোছা যায়নি — পরেরবার */}
      }
    } catch (e) {
      debugPrint('purgeFiles($dirPath) failed: $e');
    }
    return removed;
  }
}
