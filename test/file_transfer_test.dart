import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:jamiatussunnah_apps/models/chat_models.dart';
import 'package:jamiatussunnah_apps/services/file_transfer.dart';
import 'package:jamiatussunnah_apps/services/sync_api.dart';
import 'package:flutter_test/flutter_test.dart';

/// নকল SyncApi — নেটওয়ার্ক ছাড়াই আপলোদ-ক্রম (init → টুকরো → commit) মাপে।
class _FakeApi extends SyncApi {
  _FakeApi() : super(baseUrl: 'http://127.0.0.1/x');

  /// init-এর `uploaded` তালিকা (resume-পরীক্ষায় বসানো হয়)
  List<int> resumeUploaded = const [];
  final List<String> calls = [];
  final List<int> sentChunks = [];
  final List<int> sentLengths = [];
  final List<String> chunkHashes = [];
  int commitCount = 0;
  int? resumeChunkCount;
  Map<String, dynamic>? lastInitBody;
  Map<String, dynamic>? lastSendBody;
  String? lastDownloadPath;

  @override
  Future<Map<String, dynamic>> chatPost(String file, Map<String, dynamic> body,
      [int timeoutMs = 20000]) async {
    calls.add(file);
    switch (file) {
      case 'file_init.php':
        lastInitBody = body;
        final size = (body['size_bytes'] as num?)?.toInt();
        final count = size != null
            ? FileTransfer.chunkCountFor(size)
            : (resumeChunkCount ?? 3);
        return {
          'ok': true,
          'attachment_id': (body['attachment_id'] ?? 'att-1').toString(),
          'state': 'uploading',
          'chunk_size': FileTransfer.chunkSize,
          'chunk_count': count,
          'uploaded': resumeUploaded,
        };
      case 'file_commit.php':
        commitCount++;
        return {
          'ok': true,
          'attachment': {
            'id': 'att-1',
            'kind': 'image',
            'name': body['file_name'] ?? 'ছবি-১.jpg',
            'mime': 'image/jpeg',
            'size': 2500000,
            'sha256': 'ab' * 32,
            'state': 'ready',
          },
        };
      case 'file_send.php':
        lastSendBody = body;
        return {'ok': true, 'seq': 7, 'created_at': '2026-11-03 12:00:00'};
    }
    throw SyncApiException(404, 'FAKE', 'অপ্রত্যাশিত কল: $file');
  }

  /// ডাউনলোড-নকল: নেটওয়ার্ক না কেটে পাথটাই রেকর্ড করে (পথ-নিরাপত্তা পরীক্ষায়)
  @override
  Future<File> downloadAttachment({
    required String attachmentId,
    required String savePath,
    int? rangeFrom,
    int? rangeTo,
    String? expectSha256,
    void Function(int received, int total)? onProgress,
    int timeoutMs = 300000,
  }) async {
    lastDownloadPath = savePath;
    final f = File(savePath);
    await f.parent.create(recursive: true);
    await f.writeAsBytes([1, 2, 3, 4], flush: true);
    onProgress?.call(4, 4);
    return f;
  }

  @override
  Future<Map<String, dynamic>> chatPutChunk(
    String file,
    Map<String, String> query,
    List<int> bytes, {
    String? chunkSha256,
    int timeoutMs = 60000,
  }) async {
    final i = int.parse(query['index']!);
    sentChunks.add(i);
    sentLengths.add(bytes.length);
    chunkHashes.add(chunkSha256 ?? '');
    final total = resumeChunkCount ?? sentChunks.length;
    return {
      'ok': true,
      'index': i,
      'received': sentChunks.length,
      'total': total,
      'done': sentChunks.length >= total,
    };
  }
}

void main() {
  group('টুকরোর হিসাব (F৯)', () {
    test('২.৫MB → ৩টি টুকরো, শেষটি ছোট', () {
      expect(FileTransfer.chunkCountFor(2500000), 3);
      expect(FileTransfer.chunkLength(2500000, 0), FileTransfer.chunkSize);
      expect(FileTransfer.chunkLength(2500000, 1), FileTransfer.chunkSize);
      expect(FileTransfer.chunkLength(2500000, 2),
          2500000 - 2 * FileTransfer.chunkSize);
    });

    test('ঠিক ১MB → ১টি টুকরো (খালি শেষ টুকরো তৈরি হয় না)', () {
      expect(FileTransfer.chunkCountFor(FileTransfer.chunkSize), 1);
      expect(FileTransfer.chunkLength(FileTransfer.chunkSize, 0),
          FileTransfer.chunkSize);
      expect(FileTransfer.chunkLength(FileTransfer.chunkSize, 1), -1);
    });

    test('১ বাইটও একটি টুকরো; খালি ফাইল ০', () {
      expect(FileTransfer.chunkCountFor(1), 1);
      expect(FileTransfer.chunkLength(1, 0), 1);
      expect(FileTransfer.chunkCountFor(0), 0);
    });

    test('uploadedSet → ইনডেক্স সেট', () {
      expect(FileTransfer.uploadedSet([0, 2, 5]), {0, 2, 5});
      expect(FileTransfer.uploadedSet([]), <int>{});
    });
  });

  group('মাইম/কিন্ড/সীমা (F১০)', () {
    test('এক্সটেনশন → মাইম → কিন্ড', () {
      expect(FileTransfer.mimeOf('/a/b/c.JPG'), 'image/jpeg');
      expect(FileTransfer.mimeOf('notes.pdf'), 'application/pdf');
      expect(FileTransfer.mimeOf('clip.mp4'), 'video/mp4');
      expect(FileTransfer.mimeOf('voice.m4a'), 'audio/mp4');
      expect(FileTransfer.mimeOf('mystery'), 'application/octet-stream');
      expect(FileTransfer.kindOf('video/mp4'), 'video');
      expect(FileTransfer.kindOf('application/pdf'), 'document');
    });

    test('সীমা-ছাড়ানো/খালি ফাইল বাতিল, স্বাভাবিক চলবে', () {
      expect(FileTransfer.reject('a.jpg', 11 * 1024 * 1024), contains('MB'));
      expect(FileTransfer.reject('a.mp4', 51 * 1024 * 1024), contains('MB'));
      expect(FileTransfer.reject('a.jpg', 0), contains('খালি'));
      expect(FileTransfer.reject('a.jpg', 4096), isNull);
      expect(FileTransfer.reject('a.mp4', 30 * 1024 * 1024), isNull);
    });

    test('স্ক্রিপ্ট/এক্সিকিউটেবল এক্সটেনশন আগেই আটকে যায়', () {
      expect(FileTransfer.reject('evil.php', 100), contains('পাঠানো যায় না'));
      expect(FileTransfer.reject('evil.sh', 100), isNotNull);
      expect(FileTransfer.reject('sheet.xlsx', 5000), isNull);
    });
  });

  group('ChatAttachment মডেল', () {
    test('JSON রাউন্ড-ট্রিপ (লোকাল পথ + টুকরো-গণনাসহ)', () {
      const a = ChatAttachment(
        id: 'x1', kind: 'image', name: 'ছবি-১.jpg', mime: 'image/jpeg',
        size: 2500000, sha256: 'ab', state: 'uploading',
        chunkCount: 3, chunkSize: 1048576,
        localPath: '/tmp/ছবি-১.jpg', uploadedChunks: 2,
      );
      final back =
          ChatAttachment.fromJson(jsonDecode(jsonEncode(a.toJson())));
      expect(back.id, 'x1');
      expect(back.name, 'ছবি-১.jpg');
      expect(back.localPath, '/tmp/ছবি-১.jpg');
      expect(back.uploadedChunks, 2);
      expect(back.chunkCount, 3);
    });

    test('প্রগ্রেস ও সাইজ-লেবেল', () {
      const a = ChatAttachment(chunkCount: 4, uploadedChunks: 1);
      expect(a.progress, 0.25);
      expect(const ChatAttachment(state: 'ready').progress, 1.0);
      expect(const ChatAttachment(size: 2500000).sizeLabel, '2.4 MB');
      expect(const ChatAttachment(size: 900).sizeLabel, '900 B');
    });

    test('বার্তার toRow/fromMap-এ attachment_json বজায় থাকে', () {
      const m = ChatMessage(
        clientId: 'c1', convId: 'v1', serverSeq: 0, authorId: 'u1',
        kind: 'attachment', body: 'ক্যাপশন',
        attachment: ChatAttachment(
            id: 'a9', name: 'f.pdf', mime: 'application/pdf',
            kind: 'document', size: 123, localPath: '/tmp/f.pdf'),
      );
      final row = m.toRow();
      expect(row['attachment_json'], isNotNull);
      final back = ChatMessage.fromMap(Map<String, dynamic>.from(row));
      expect(back.attachment?.id, 'a9');
      expect(back.attachment?.name, 'f.pdf');
      expect(back.body, 'ক্যাপশন');
    });

    test('সার্ভার-pull রো → attachment (না থাকলে null)', () {
      final m = ChatMessage.fromServer({
        'seq': 3, 'conv': 'v', 'author': 'u', 'client_id': 'c',
        'kind': 'attachment', 'body': null,
        'attachment': {
          'id': 'a1', 'kind': 'image', 'name': 'n.jpg', 'mime': 'image/jpeg',
          'size': 55, 'sha256': 'ff', 'state': 'ready',
        },
      });
      expect(m.attachment?.id, 'a1');
      expect(m.attachment?.isReady, true);
      expect(m.body, '');
      final t = ChatMessage.fromServer(
          {'seq': 4, 'conv': 'v', 'author': 'u', 'kind': 'text', 'body': 'hi'});
      expect(t.attachment, isNull);
    });
  });

  group('আপলোদ-প্রবাহ (নকল API)', () {
    late Directory tmp;
    late String path;
    const size = 2500000;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('file_transfer_test');
      // JPEG-ম্যাজিকসহ ২.৫MB ফাইল (ম্যাজিক-চেক অ্যাপ-সাইডে হয় না — সার্ভারে)
      final bytes = List<int>.filled(size, 7);
      bytes[0] = 0xFF;
      bytes[1] = 0xD8;
      bytes[2] = 0xFF;
      path = '${tmp.path}/pic.jpg';
      await File(path).writeAsBytes(bytes, flush: true);
    });

    tearDown(() async {
      await tmp.delete(recursive: true);
    });

    test('সব টুকরো ক্রমে যায়, তারপর commit', () async {
      final api = _FakeApi();
      final ready = await FileTransfer(api: api)
          .upload(conversationId: 'v1', localPath: path);
      expect(api.sentChunks, [0, 1, 2]);
      expect(api.calls, ['file_init.php', 'file_commit.php']);
      expect(api.commitCount, 1);
      expect(ready.isReady, true);
      expect(ready.id, 'att-1');
    });

    test('প্রতি টুকরোর আসল দৈর্ঘ্য ও SHA256 হেডার যায়', () async {
      final api = _FakeApi();
      await FileTransfer(api: api).upload(conversationId: 'v', localPath: path);
      expect(api.sentLengths, [
        FileTransfer.chunkSize,
        FileTransfer.chunkSize,
        size - 2 * FileTransfer.chunkSize,
      ]);
      final all = File(path).readAsBytesSync();
      for (var i = 0; i < api.sentChunks.length; i++) {
        final off = i * FileTransfer.chunkSize;
        expect(
          api.chunkHashes[i],
          crypto.sha256
              .convert(all.sublist(off, off + api.sentLengths[i]))
              .toString(),
          reason: 'টুকরো $i-এর হ্যাশ ভুল',
        );
      }
    });

    test('resume: সার্ভার যে টুকরো আছে বলে, সেটি আবার যায় না', () async {
      final api = _FakeApi()
        ..resumeUploaded = [0, 1]
        ..resumeChunkCount = 3;
      await FileTransfer(api: api).upload(
        conversationId: 'v1',
        localPath: path,
        existing: const ChatAttachment(
            id: 'att-1', name: 'pic.jpg', mime: 'image/jpeg', kind: 'image',
            size: size, state: 'uploading', localPath: '/p'),
      );
      expect(api.sentChunks, [2]);
      expect(api.calls.first, 'file_init.php');
      // রিজিউমে init-এর ভেতর attachment_id যায়, নতুন ফাইল-বিবরণ নয়
      expect(api.lastInitBody?['attachment_id'], 'att-1');
      expect(api.lastInitBody?['file_name'], isNull);
    });

    test('প্রতি টুকরোর পর প্রগ্রেস কল হয় (০ → ১)', () async {
      final api = _FakeApi();
      final seen = <double>[];
      await FileTransfer(api: api).upload(
        conversationId: 'v',
        localPath: path,
        onProgress: (a) => seen.add(a.progress),
      );
      expect(seen.first, 0.0);
      expect(seen.last, 1.0);
      expect(seen.length, greaterThanOrEqualTo(4));
    });

    test('পুরো-ফাইলের SHA256 স্ট্রিম-হিসাব মেলে', () async {
      final digest = await FileTransfer.sha256OfFile(path);
      expect(digest, hasLength(64));
      expect(digest,
          crypto.sha256.convert(File(path).readAsBytesSync()).toString());
    });

    test('ফাইল না থাকলে SyncApiException (NO_FILE)', () async {
      final api = _FakeApi();
      await expectLater(
        FileTransfer(api: api)
            .upload(conversationId: 'v', localPath: '${tmp.path}/na.jpg'),
        throwsA(isA<SyncApiException>()
            .having((e) => e.code, 'code', 'NO_FILE')),
      );
    });

    test('send → file_send.php-এ attachment_id + client_msg_id', () async {
      final api = _FakeApi();
      final r = await FileTransfer(api: api)
          .send(attachmentId: 'att-9', clientMsgId: 'c-9', caption: '  hi ');
      expect(r['seq'], 7);
      expect(api.calls, ['file_send.php']);
      expect(api.lastSendBody?['attachment_id'], 'att-9');
      expect(api.lastSendBody?['body'], 'hi');
    });
  });

  group('ডাউনলোডের পথ-নিরাপত্তা', () {
    test('নামে `/` বা `..` থাকলেও ট্রাভার্সাল হয় না', () async {
      final tmp = await Directory.systemTemp.createTemp('ft_dl');
      addTearDown(() => tmp.delete(recursive: true));
      final api = _FakeApi();
      const att = ChatAttachment(
          id: 'abc', name: '../../etc/passwd', mime: 'text/plain',
          kind: 'document', size: 4, state: 'ready');
      final out = await FileTransfer(api: api).download(att: att, dir: tmp.path);
      expect(out.startsWith(tmp.path), true);
      expect(File(out).existsSync(), true);
      // প্রমাণ: ফাইলটি `dir`-এর **ভেতরেই** তৈরি হয়েছে (ট্রাভার্সাল হলে বাইরে হতো)
      String norm(String s) => s.replaceAll('\\', '/').replaceAll('//', '/');
      expect(norm(File(out).parent.path), norm(tmp.path));
      final base = norm(out).split('/').last;
      expect(base, startsWith('abc_'));
      expect(base.contains('..'), false);
      expect(api.lastDownloadPath, out);
    });

    test('আগে-নেওয়া (সাইজ-মিল) ফাইল আবার নামানো হয় না', () async {
      final tmp = await Directory.systemTemp.createTemp('ft_dl2');
      addTearDown(() => tmp.delete(recursive: true));
      final first1 = _FakeApi();
      final second = _FakeApi();
      const att = ChatAttachment(id: 'zz', name: 'a.txt', size: 4, state: 'ready');
      final a = await FileTransfer(api: first1).download(att: att, dir: tmp.path);
      final b = await FileTransfer(api: second).download(att: att, dir: tmp.path);
      expect(b, a);
      expect(second.lastDownloadPath, isNull,
          reason: 'দ্বিতীয়বার নেটওয়ার্কে যায়নি — লোকাল কপিই ফেরত এসেছে');
    });
  });

  // লগআউট-পরিচ্ছন্নতা (শেয়ার-করা ট্যাবলেটে ডাউনলোড-করা ফাইল থেকে যায় না)
  group('পার্জ — লগআউটে লোকাল কপি (F১১-এর অ্যাপ-পক্ষ)', () {
    test('সাব-ডিরেক্টরিসহ সব ফাইল মোছে, ডিরেক্টরি-কাঠামো থাকে', () async {
      final tmp = await Directory.systemTemp.createTemp('ft_purge');
      addTearDown(() => tmp.delete(recursive: true));
      await File('${tmp.path}/a.jpg').writeAsString('xx');
      await File('${tmp.path}/b.pdf').writeAsString('yy');
      final sub = await Directory('${tmp.path}/att1').create();
      await File('${sub.path}/c.mp4').writeAsString('zz');

      expect(await FileTransfer.purgeFiles(tmp.path), 3);
      expect(await File('${tmp.path}/a.jpg').exists(), isFalse);
      expect(await File('${sub.path}/c.mp4').exists(), isFalse);
      expect(await Directory('${tmp.path}/att1').exists(), isTrue,
          reason: 'ফোল্ডারটি থাকে — শুধু কপিগুলো যায়');
    });

    test('না-থাকা ফোল্ডার → ০ (ক্র্যাশ নয়)', () async {
      expect(await FileTransfer.purgeFiles('/nonexistent/chat_files_xyz'), 0);
    });

    test('খালি ফোল্ডার → ০', () async {
      final tmp = await Directory.systemTemp.createTemp('ft_purge_empty');
      addTearDown(() => tmp.delete(recursive: true));
      expect(await FileTransfer.purgeFiles(tmp.path), 0);
    });
  });
}
