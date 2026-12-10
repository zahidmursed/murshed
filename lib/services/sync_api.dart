import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../models/sync_models.dart';
import '../models/teacher_document.dart';
import '../utils/lan_tls.dart';

/// সার্ভার-কল ব্যর্থ হলে ছোঁড়া হয়। [status] = HTTP কোড (0 = নেটওয়ার্ক/টাইমআউট)।
class SyncApiException implements Exception {
  final int status;
  final String code;
  final String message;

  const SyncApiException(this.status, this.code, this.message);

  bool get isNetwork => status == 0;

  /// টোকেন আর বৈধ নয় (আবার লগইন দরকার)।
  bool get isAuth => status == 401;

  @override
  String toString() => message.isEmpty ? '$code ($status)' : message;
}

/// S2: XAMPP-এ চালানো dakhila REST API-র সরল ক্লায়েন্ট।
///
/// ইচ্ছাকৃতভাবে `dart:io` HttpClient — অ্যাপে কোনো নতুন HTTP প্যাকেজ যোগ
/// করতে হয় না; আর এতে মাল্টিপার্ট আপলোড নিজের হাতে নিয়ন্ত্রিত থাকে।
class SyncApi {
  /// হোস্ট-রুট (`http://ip/dakhila`) — শেষের `/` বা `/api` বাদ দিয়ে।
  final String baseUrl;

  /// Bearer টোকেন — লগইনের পরে সেট হয়।
  String token;

  SyncApi({required String baseUrl, this.token = ''})
      : baseUrl = normalizeBase(baseUrl);

  /// ব্যবহারকারীর লেখা ঠিকানা থেকে হোস্ট-রুট — `192.168.0.5/dakhila`,
  /// `http://192.168.0.5/dakhila/`, `.../dakhila/api` সবই এক হয়।
  static String normalizeBase(String input) {
    var s = input.trim();
    if (s.isEmpty) return '';
    if (!s.startsWith('http://') && !s.startsWith('https://')) {
      s = 'http://$s';
    }
    if (s.endsWith('/')) s = s.substring(0, s.length - 1);
    if (s.endsWith('/api')) s = s.substring(0, s.length - 4);
    return s;
  }

  Uri _uri(String file, [Map<String, String>? query]) {
    final u = Uri.parse('$baseUrl/api/$file');
    return query == null ? u : u.replace(queryParameters: query);
  }

  /// এককালীন HttpClient — কল শেষে বন্ধ করা হয় (লিক নয়)।
  ///
  /// F1: `https://` LAN সার্ভারের self-signed সার্টিফিকেট Dart-র নিজস্ব
  /// রুট-স্টোরে থাকে না (Android-এ `network_security_config`-ও Dart-র জন্য
  /// প্রযোজ্য নয়), তাই অ্যাসেটে পিন করা CA-র context বসে (`LanTls`)। context
  /// না-মিললে ডিফল্ট — অর্থাৎ পুরোনো `http://` ফ্লো অক্ষত থাকে।
  HttpClient _client(int timeoutMs) {
    return HttpClient(context: LanTls.context)
      ..connectionTimeout = Duration(milliseconds: timeoutMs)
      ..idleTimeout = const Duration(seconds: 5);
  }

  /// JSON ও ফাইল-আপলোডের জন্য **পুনর্ব্যবহৃত** ক্লায়েন্ট (keep-alive)।
  ///
  /// আগে প্রতিটি কল (`pull`, প্রতি ছবি) নতুন `HttpClient` খুলে বন্ধ করত —
  /// ৪,৬০০+ ছবিতে প্রতিবার নতুন TCP+TLS handshake, মোবাইল নেটে প্রতি ছবিতে
  /// কয়েকশো মিলিসেকেন্ড বাড়তি। এখন একই ক্লায়েন্টের সংযোগ পুনর্ব্যবহার হয়।
  /// ১৫ সে. নিষ্ক্রিয় থাকলে সংযোগ নিজেই বন্ধ হয়; [dispose] দিলে সঙ্গে সঙ্গে।
  HttpClient? _shared;
  HttpClient _sharedClient() {
    final old = _shared;
    if (old != null) return old;
    final c = HttpClient(context: LanTls.context)
      ..connectionTimeout = const Duration(milliseconds: 120000)
      ..idleTimeout = const Duration(seconds: 15)
      ..autoUncompress = true;
    _shared = c;
    return c;
  }

  /// ক্লায়েন্ট ও তার সংযোগ বন্ধ (সার্ভিস বদল/লগআউটে)।
  void dispose() {
    _shared?.close(force: true);
    _shared = null;
  }

  Future<Map<String, dynamic>> _json(
    String method,
    String file, {
    Map<String, String>? query,
    Object? body,
    int timeoutMs = 20000,
  }) async {
    if (baseUrl.isEmpty) {
      throw const SyncApiException(
          0, 'NO_SERVER', 'সার্ভারের ঠিকানা দেওয়া হয়নি');
    }
    final client = _sharedClient();
    final limit = Duration(milliseconds: timeoutMs);
    try {
      final req =
          await client.openUrl(method, _uri(file, query)).timeout(limit);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        req.headers.set(
            HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
        req.headers.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(limit);
      final text = await res.transform(utf8.decoder).join().timeout(limit);
      return _decode(res.statusCode, text);
    } on SyncApiException {
      rethrow;
    } on TimeoutException {
      throw const SyncApiException(0, 'TIMEOUT', 'সার্ভার সাড়া দিচ্ছে না');
    } on SocketException catch (e) {
      throw SyncApiException(
          0, 'NETWORK', 'সংযোগ ব্যর্থ: ${e.osError?.message ?? e.message}');
    } catch (e) {
      throw SyncApiException(0, 'IO', 'সংযোগ সমস্যা: $e');
    }
  }

  /// রেসপন্স-বডি → map; `ok:false` বা 4xx/5xx হলে SyncApiException ছোঁড়ে।
  Map<String, dynamic> _decode(int status, String text) {
    Map<String, dynamic> map;
    try {
      final decoded =
          text.trim().isEmpty ? <String, dynamic>{} : jsonDecode(text);
      map = decoded is Map<String, dynamic>
          ? decoded
          : <String, dynamic>{'raw': decoded};
    } catch (_) {
      throw SyncApiException(status, 'BAD_JSON', 'সার্ভারের উত্তর বোঝা গেল না');
    }
    if (status >= 400 || map['ok'] == false) {
      throw SyncApiException(
        status,
        (map['error'] as String?) ?? 'HTTP_$status',
        (map['message'] as String?) ?? 'সার্ভার ত্রুটি ($status)',
      );
    }
    return map;
  }

  static List<Map<String, dynamic>> _rows(Object? raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((r) => r.cast<String, dynamic>()).toList();
  }

  // ---------------------------------------------------------------------
  // endpoint-ভিত্তিক মেথড
  // ---------------------------------------------------------------------

  // ---------------------------------------------------------------------
  // চ্যাট (P১) — সরল GET/POST র‍্যাপার; endpoint-গুলো টোকেন-গার্ডে সার্ভার-সাইড
  // অনুমোদন করে (সদস্যপদ না থাকলে 403 NOT_MEMBER), এখানে শুধু JSON আনা-নেওয়া।
  // ---------------------------------------------------------------------

  Future<Map<String, dynamic>> chatGet(String file,
      [Map<String, String>? query, int timeoutMs = 20000]) {
    return _json('GET', file, query: query, timeoutMs: timeoutMs);
  }

  Future<Map<String, dynamic>> chatPost(String file, Map<String, dynamic> body,
      [int timeoutMs = 20000]) {
    return _json('POST', file, body: body, timeoutMs: timeoutMs);
  }

  // ---------------------------------------------------------------------
  // চ্যাটের ফাইল (P৭) — টুকরো-আপলোদ (raw PUT) ও Range-সহ ডাউনলোড
  // ---------------------------------------------------------------------

  /// `file_chunk.php` — একটি টুকরো raw body-তে পাঠায় (multipart নয়)।
  ///
  /// কেন raw PUT: `api/.htaccess`-এর `upload_max_filesize` ১২MB multipart
  /// POST-কে আটকায়, কিন্তু ১MB টুকরোর raw বডি সেই সীমার বাইরে — ফলে ৫০MB
  /// ভিডিও ছোট-ছোট রিট্রাই-যোগ্য অংশে যায়। [chunkSha256] দিলে সার্ভার প্রতি
  /// টুকরো আলাদা মেলে (লাইনে করাপশন ধরা পড়ে, পুরো ফাইল নষ্ট হয় না)।
  Future<Map<String, dynamic>> chatPutChunk(
    String file,
    Map<String, String> query,
    List<int> bytes, {
    String? chunkSha256,
    int timeoutMs = 60000,
  }) async {
    if (baseUrl.isEmpty) {
      throw const SyncApiException(
          0, 'NO_SERVER', 'সার্ভারের ঠিকানা দেওয়া হয়নি');
    }
    final client = _client(timeoutMs);
    final limit = Duration(milliseconds: timeoutMs);
    try {
      final req = await client.openUrl('PUT', _uri(file, query)).timeout(limit);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      req.headers
          .set(HttpHeaders.contentTypeHeader, 'application/octet-stream');
      if (token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (chunkSha256 != null && chunkSha256.isNotEmpty) {
        req.headers.set('X-Chunk-Sha256', chunkSha256);
      }
      req.headers.contentLength = bytes.length;
      req.add(bytes);
      final res = await req.close().timeout(limit);
      final text = await res.transform(utf8.decoder).join().timeout(limit);
      return _decode(res.statusCode, text);
    } on SyncApiException {
      rethrow;
    } on TimeoutException {
      throw const SyncApiException(
          0, 'TIMEOUT', 'টুকরো পাঠানো সময় শেষ হয়েছে');
    } on SocketException catch (e) {
      throw SyncApiException(
          0, 'NETWORK', 'সংযোগ ব্যর্থ: ${e.osError?.message ?? e.message}');
    } catch (e) {
      if (e is SyncApiException) rethrow;
      throw SyncApiException(0, 'UPLOAD_FAILED', 'টুকরো পাঠানো ব্যর্থ: $e');
    } finally {
      client.close(force: true);
    }
  }

  /// `file_get.php?id=` → [savePath]-এ স্ট্রিম; `X-File-Sha256` মিলিয়ে দেখা হয়।
  ///
  /// [rangeFrom]/[rangeTo] দিলে `Range:` হেডার যায় (২০৬) — বড় ফাইল ছোট
  /// মোবাইল-স্টোরেজে অর্ধেক থেকে চালিয়ে নামাতে, আর ভিডিও প্রগ্রেসিভ প্লে-এ।
  Future<File> downloadAttachment({
    required String attachmentId,
    required String savePath,
    int? rangeFrom,
    int? rangeTo,
    String? expectSha256,
    void Function(int received, int total)? onProgress,
    int timeoutMs = 300000,
  }) async {
    if (baseUrl.isEmpty) {
      throw const SyncApiException(
          0, 'NO_SERVER', 'সার্ভারের ঠিকানা দেওয়া হয়নি');
    }
    if (attachmentId.isEmpty) {
      throw const SyncApiException(0, 'NO_FILE', 'ফাইলের আইডি নেই');
    }
    final client = _client(timeoutMs);
    final limit = Duration(milliseconds: timeoutMs);
    final dest = File(savePath);
    if (await dest.exists()) await dest.delete();
    await dest.parent.create(recursive: true);
    try {
      final req = await client
          .getUrl(_uri('file_get.php', {'id': attachmentId}))
          .timeout(limit);
      req.headers.set(HttpHeaders.acceptHeader, '*/*');
      if (token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (rangeFrom != null) {
        req.headers
            .set(HttpHeaders.rangeHeader, 'bytes=$rangeFrom-${rangeTo ?? ''}');
      }
      final res = await req.close().timeout(limit);
      if (res.statusCode >= 400) {
        throw SyncApiException(res.statusCode, 'HTTP_${res.statusCode}',
            'ফাইল নামানো ব্যর্থ (${res.statusCode})');
      }
      final headerSha = res.headers.value('x-file-sha256');
      await _writeResponse(res, dest,
          onProgress: onProgress,
          // অংশ (২০৬) নামালে পুরো-ফাইলের হ্যাশ মিলবে না — সেটি যাচাই বাদ
          expectSha256: rangeFrom == null ? (expectSha256 ?? headerSha) : null);
      return dest;
    } on SyncApiException {
      rethrow;
    } on TimeoutException {
      throw const SyncApiException(0, 'TIMEOUT', 'ফাইল নামানো সময় শেষ হয়েছে');
    } on SocketException catch (e) {
      throw SyncApiException(
          0, 'NETWORK', 'সংযোগ ব্যর্থ: ${e.osError?.message ?? e.message}');
    } catch (e) {
      if (e is SyncApiException) rethrow;
      throw SyncApiException(0, 'DOWNLOAD_FAILED', 'ফাইল নামানো ব্যর্থ: $e');
    } finally {
      client.close(force: true);
    }
  }

  /// Range-সহ হেড-অনুরোধ: ফাইলটি আছে কি না + সাইজ/হ্যাশ (ডাউনলোডের আগে)।
  Future<({int status, int size, String sha256})> attachmentProbe(
      String attachmentId) async {
    final client = _client(20000);
    try {
      final req = await client
          .getUrl(_uri('file_get.php', {'id': attachmentId}))
          .timeout(const Duration(seconds: 20));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      // মাত্র প্রথম ১ বাইট — হেডার (Content-Range/Size) পেলেই চলবে
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
      final res = await req.close().timeout(const Duration(seconds: 20));
      final total = int.tryParse(RegExp(r'/(\d+)\s*$')
                  .firstMatch(res.headers.value('content-range') ?? '')
                  ?.group(1) ??
              '') ??
          res.contentLength;
      final sha = (res.headers.value('x-file-sha256') ?? '').trim();
      await res.drain<void>();
      return (status: res.statusCode, size: total, sha256: sha);
    } finally {
      client.close(force: true);
    }
  }

  /// সার্ভার সচল কি না (লগইন ছাড়াই) — সেটিংসের "সংযোগ পরীক্ষা"।
  Future<PingResult> ping() async {
    final m = await _json('GET', 'ping.php', timeoutMs: 12000);
    return PingResult(
      ok: m['ok'] == true,
      dbOk: m['db'] == true,
      students: (m['students'] as num?)?.toInt() ?? 0,
      time: '${m['time'] ?? ''}',
    );
  }

  Future<LoginResult> login(String email, String password,
      {String deviceId = ''}) async {
    final m = await _json('POST', 'login.php', body: {
      'email': email,
      'password': password,
      if (deviceId.isNotEmpty) 'device_id': deviceId,
      'device': await DeviceInfo.read(),
    });
    return parseLogin(m);
  }

  Future<String> register({
    required String email,
    required String username,
    required String fullName,
    required String password,
  }) async {
    final m = await _json('POST', 'register.php', body: {
      'email': email.trim(),
      'username': username.trim(),
      'full_name': fullName.trim(),
      'password': password,
    });
    return '${m['message'] ?? 'আবেদন জমা হয়েছে।'}';
  }

  // ---------------------------------------------------------------------
  // অ্যাকাউন্ট ও প্রোফাইল (২০২৬-১১-১৮) — সবই Bearer-টোকেন-সুরক্ষিত,
  // `password_reset_request.php` ছাড়া (সেটি লগইন-ছাড়া আবেদন)।
  // ---------------------------------------------------------------------

  Future<AccountProfile> me() async {
    final m = await _json('GET', 'me.php');
    return AccountProfile.fromJson(m);
  }

  /// নাম বদল — সফলে সার্ভারেই সংরক্ষিত, ফেরত = নতুন প্রোফাইল-শেপ নয় (void)।
  Future<void> updateName(String fullName) async {
    await _json('POST', 'account_update.php',
        body: {'full_name': fullName.trim()});
  }

  /// নিজের পাসওয়ার্ড বদল — ফেরত: বাতিল হওয়া অন্য-সেশনের সংখ্যা।
  ///
  /// চলমান টোকেন টিকে থাকে, তাই সাথে সাথে আবার লগইন করতে হয় না। সফল হলে
  /// `must_change_password` সার্ভারে ০ হয়ে যায়।
  Future<int> changePassword({
    required String current,
    required String next,
  }) async {
    final m = await _json('POST', 'account_password.php', body: {
      'current': current,
      'new': next,
      'confirm': next,
    });
    return (m['revoked_other_sessions'] as num?)?.toInt() ?? 0;
  }

  Future<List<AccountSession>> accountSessions() async {
    final m = await _json('GET', 'account_sessions.php');
    return _rows(m['sessions'])
        .map(AccountSession.fromJson)
        .toList(growable: false);
  }

  /// নিজের অন্য একটি সেশন বাতিল (device_id বা ১২-অক্ষরের key দিয়ে)।
  Future<void> revokeAccountSession({
    String key = '',
    String deviceId = '',
  }) async {
    await _json('POST', 'account_session_revoke.php', body: {
      if (deviceId.isNotEmpty) 'device_id': deviceId,
      if (key.isNotEmpty) 'key': key,
    });
  }

  /// সার্ভার-টোকেন বাতিল (লগআউটে best-effort)।
  Future<void> logoutRemote() async {
    await _json('POST', 'logout.php', timeoutMs: 8000);
  }

  /// পাসওয়ার্ড-রিসেট আবেদন — লগইন ছাড়াও চলে; উত্তর অভিন্ন (enumeration নয়)।
  Future<String> requestPasswordReset(String email) async {
    final m = await _json('POST', 'password_reset_request.php',
        body: {'email': email.trim()}, timeoutMs: 15000);
    return '${m['message'] ?? 'আবেদন জমা হয়েছে।'}';
  }

  /// `login.php`-এর রেসপন্স → [LoginResult] (pure — টেস্টে সরাসরি ডাকা যায়)।
  ///
  /// সার্ভার নাম/ভূমিকা **`user` অবজেক্টের ভেতরে** পাঠায়
  /// (`server/api/login.php`: `{token, expires_at, user:{full_name, role, ...}}`)।
  /// একবার এই কনট্রাক্ট ভুল পড়া হয়েছিল (`m['name']`/`m['role']`) — ফলে
  /// `role` সবসময় `'teacher'` হয়ে admin-অনুমতির সব ফিচার নীরবে বন্ধ ছিল।
  /// পুরনো/ফ্ল্যাট শেপও সাপোর্ট করা হয় (fallback)।
  static LoginResult parseLogin(Map<String, dynamic> m) {
    final rawUser = m['user'];
    final u = rawUser is Map
        ? rawUser.cast<String, dynamic>()
        : const <String, dynamic>{};
    final name = '${u['full_name'] ?? m['full_name'] ?? m['name'] ?? ''}';
    final roleRaw = '${u['role'] ?? m['role'] ?? ''}';
    final mustRaw = u['must_change_password'] ?? m['must_change_password'];
    return LoginResult(
      token: '${m['token'] ?? ''}',
      name: name,
      role: roleRaw.isEmpty ? 'teacher' : roleRaw,
      mustChangePassword: mustRaw == 1 || mustRaw == true,
    );
  }

  /// `since` (সার্ভার-সময়) দিলে কেবল তার পরের পরিবর্তন আসে; null = সব।
  Future<PullResult> pull({String? since}) async {
    final m = await _json('GET', 'pull.php',
        query: (since == null || since.isEmpty) ? null : {'since': since},
        timeoutMs: 90000);
    return PullResult(
      now: '${m['now'] ?? ''}',
      students: _rows(m['students']),
      documents: _rows(m['documents']),
      teachers: _rows(m['teachers']),
      teacherDocs: _rows(m['teacher_docs']),
    );
  }

  /// admin-এর তালিকা আপলোড (JSON)।
  Future<PushStudentsResult> pushStudents(List<Map<String, dynamic>> rows,
      {bool replace = false}) async {
    final m = await _json('POST', 'push_students.php',
        body: {'students': rows, 'replace': replace}, timeoutMs: 180000);
    final failed = <String>[];
    final raw = m['failed'];
    if (raw is List) {
      for (final f in raw) {
        if (f is Map && f['dakhila'] != null) failed.add('${f['dakhila']}');
      }
    }
    return PushStudentsResult(
      upserted: (m['upserted'] as num?)?.toInt() ?? 0,
      skipped: (m['skipped'] as num?)?.toInt() ?? 0,
      deactivated: (m['deactivated'] as num?)?.toInt() ?? 0,
      failed: failed,
    );
  }

  /// multipart/form-data POST — টেক্সট-ফিল্ড + একটি ফাইল। `push_doc.php`
  /// ও `push_teacher.php` দুটোই এটা ব্যবহার করে (একই ফরম্যাট-বিল্ডিং)।
  Future<Map<String, dynamic>> _postFormFile({
    required String endpoint,
    required Map<String, String> fields,
    required File file,
    required String fileField,
    required String filename,
    String mime = 'image/jpeg',
    int timeoutMs = 120000,
  }) async {
    if (baseUrl.isEmpty) {
      throw const SyncApiException(
          0, 'NO_SERVER', 'সার্ভারের ঠিকানা দেওয়া হয়নি');
    }
    if (!await file.exists()) {
      throw const SyncApiException(0, 'NO_FILE', 'ফাইল খুঁজে পাওয়া যায়নি');
    }
    // ফাইল আর পুরোটা মেমরিতে পড়ি না — বডির শুরু/শেষ টুকরো + ফাইল-স্ট্রিম
    // ($fileLength এখনই হিসাব করা হয়, যাতে contentLength ঠিক থাকে)।
    final fileLength = await file.length();
    final boundary =
        '----dakhila${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}';

    final head = StringBuffer();
    fields.forEach((name, value) {
      head.write('--$boundary\r\n');
      head.write('Content-Disposition: form-data; name="$name"\r\n\r\n');
      head.write('$value\r\n');
    });
    head.write('--$boundary\r\n');
    head.write('Content-Disposition: form-data; name="$fileField"; '
        'filename="$filename"\r\n');
    head.write('Content-Type: $mime\r\n\r\n');
    final tail = '\r\n--$boundary--\r\n';

    final headBytes = utf8.encode(head.toString());
    final tailBytes = utf8.encode(tail);

    final client = _sharedClient();
    final limit = Duration(milliseconds: timeoutMs);
    try {
      final req = await client.openUrl('POST', _uri(endpoint)).timeout(limit);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      req.headers.set(HttpHeaders.contentTypeHeader,
          'multipart/form-data; boundary=$boundary');
      req.headers.contentLength =
          headBytes.length + fileLength + tailBytes.length;
      req.add(headBytes);
      // 10MB+ ছবিতেও মেমরি-চাপ নেই, আর স্ট্রিম শেষ না হলে abort-ও পরিষ্কার
      await req.addStream(file.openRead()).timeout(limit);
      req.add(tailBytes);
      final res = await req.close().timeout(limit);
      final text = await res.transform(utf8.decoder).join().timeout(limit);
      return _decode(res.statusCode, text);
    } on SyncApiException {
      rethrow;
    } on TimeoutException {
      throw const SyncApiException(0, 'TIMEOUT', 'আপলোড টাইমআউট');
    } on SocketException catch (e) {
      throw SyncApiException(
          0, 'NETWORK', 'সংযোগ ব্যর্থ: ${e.osError?.message ?? e.message}');
    } catch (e) {
      if (e is SyncApiException) rethrow;
      throw SyncApiException(0, 'UPLOAD_FAILED', 'আপলোড ব্যর্থ: $e');
    }
  }

  /// একটি ডকুমেন্ট (ছবি) আপলোড — multipart/form-data হাতে বানিয়ে।
  /// সার্ভার নিজেই ফাইলের sha256 হিসাব করে (ক্লায়েন্টের মান বিশ্বাস করে না)।
  Future<PushDocResult> pushDoc({
    required String dakhila,
    required String docType,
    required File file,
    int timeoutMs = 120000,
  }) async {
    final ext = file.path.contains('.')
        ? file.path.split('.').last.toLowerCase()
        : 'jpg';
    final mime = ext == 'png'
        ? 'image/png'
        : (ext == 'pdf' ? 'application/pdf' : 'image/jpeg');
    final map = await _postFormFile(
      endpoint: 'push_doc.php',
      fields: {'dakhila': dakhila, 'doc_type': docType},
      file: file,
      fileField: 'file',
      filename: '$dakhila.$ext',
      mime: mime,
      timeoutMs: timeoutMs,
    );
    return PushDocResult(
      skipped: map['skipped'] == true,
      storagePath: '${map['storage_path'] ?? ''}',
    );
  }

  /// সার্ভারে কোন ছবি/ডকুমেন্ট সত্যিই আছে কি না — সিঙ্ক-শেষের মিলন।
  ///
  /// **কেন দরকার:** ফোনে `synced` লেখা থাকলেও সার্ভার-ডেটাবেজ/ফাইল কখনো
  /// হারাতে পারে; আবার "ব্যর্থ" দেখানো অন্য ছবি আগেই সার্ভারে তুলে থাকতে
  /// পারে। এই এক-কল যাচাই দুটোই ধরে — কলার তখন [markDocSynced] বা
  /// [requeueDoc] বসায়। পুরোনো সার্ভারে endpoint নেই (404/HTML) ⇒
  /// `VERIFY_UNSUPPORTED` — কলার কিছু না-বদলে আগের মতোই শেষ করে।
  Future<VerifyDocsResult> verifyDocs(List<Map<String, String>> items,
      {int timeoutMs = 60000}) async {
    const chunk = 500; // সার্ভার-সীমা; বেশি হলে টুকরো টুকরো
    final present = <String>{};
    final missing = <String>{};
    for (var i = 0; i < items.length; i += chunk) {
      final part = items.sublist(i, (i + chunk).clamp(0, items.length));
      final Map<String, dynamic> m;
      try {
        m = await _json('POST', 'verify_docs.php',
            body: {'items': part}, timeoutMs: timeoutMs);
      } on SyncApiException catch (e) {
        // পুরোনো/অসম্পূর্ণ সার্ভারে এই ফাইল নেই — HTML 404 হলে BAD_JSON হয়।
        if (e.status == 404 || e.code == 'BAD_JSON') {
          throw const SyncApiException(
              404, 'VERIFY_UNSUPPORTED', 'সার্ভারে যাচাই-সুবিধা নেই');
        }
        rethrow;
      }
      for (final row in _rows(m['present'])) {
        final d = '${row['dakhila'] ?? ''}';
        final t = '${row['doc_type'] ?? ''}';
        if (d.isNotEmpty && t.isNotEmpty) present.add('$d|$t');
      }
      for (final row in _rows(m['missing'])) {
        final d = '${row['dakhila'] ?? ''}';
        final t = '${row['doc_type'] ?? ''}';
        if (d.isNotEmpty && t.isNotEmpty) missing.add('$d|$t');
      }
    }
    return VerifyDocsResult(present: present, missing: missing);
  }

  /// শিক্ষকের ছবি সার্ভারে আপলোড → `{storage_path, skipped}`। একই ছবি আগেই
  /// থাকলে সার্ভার `skipped:true` দেয় (আবার ব্যান্ডউইথ খরচ হয় না)।
  Future<PushTeacherResult> pushTeacherPhoto({
    required String className,
    required String forik,
    required File file,
    String? nameBn,
    String? nameEn,
    String? mobile,
    int timeoutMs = 120000,
  }) async {
    final ext = file.path.contains('.')
        ? file.path.split('.').last.toLowerCase()
        : 'jpg';
    final map = await _postFormFile(
      endpoint: 'push_teacher.php',
      fields: {
        'class_name': className,
        'forik': forik,
        'name_bn': nameBn ?? '',
        'name_en': nameEn ?? '',
        'mobile': mobile ?? '',
      },
      file: file,
      fileField: 'file',
      filename: 'photo.${ext == 'jpeg' ? 'jpg' : ext}',
      mime: ext == 'png' ? 'image/png' : 'image/jpeg',
      timeoutMs: timeoutMs,
    );
    return PushTeacherResult(
      skipped: map['skipped'] == true,
      storagePath: '${map['storage_path'] ?? ''}',
    );
  }

  /// শিক্ষক-তালিকা (নাম/মোবাইল + প্রাতিষ্ঠানিক UID/বিভাগ/পদবি, **ছবি ছাড়াই**)
  /// সার্ভারে পাঠায় → `{saved, skipped}`। admin-প্যানেলে নাম দেখানোর জন্য দরকার —
  /// নইলে ছবি-নেই শিক্ষক কখনো সার্ভারে ঢুকত না। একটি JSON রিকোয়েস্টেই পুরো
  /// তালিকা যায় (সার্ভারে ৫০০ সারি পর্যন্ত গ্রহণযোগ্য)।
  ///
  /// মান `dynamic` — `uid` সংখ্যা, বাকিগুলো স্ট্রিং (সার্ভার নিজেই যাচাই করে)।
  Future<PushTeachersResult> pushTeachers(
    List<Map<String, dynamic>> teachers, {
    int timeoutMs = 30000,
  }) async {
    if (teachers.isEmpty) {
      return const PushTeachersResult(saved: 0, skipped: 0);
    }
    final map = await _json(
      'POST',
      'push_teachers.php',
      body: {'teachers': teachers},
      timeoutMs: timeoutMs,
    );
    return PushTeachersResult(
      saved: (map['saved'] as num?)?.toInt() ?? 0,
      skipped: (map['skipped'] as num?)?.toInt() ?? 0,
    );
  }

  /// শিক্ষকের **ডকুমেন্ট** (ভোটার আইডি/ফরম) আপলোড → `{storage_path, skipped}`।
  /// ছবির জন্য [pushTeacherPhoto]।
  Future<PushTeacherDocResult> pushTeacherDoc({
    required String className,
    required String forik,
    required TeacherDocType type,
    required File file,
    int timeoutMs = 120000,
  }) async {
    final raw = file.path.contains('.')
        ? file.path.split('.').last.toLowerCase()
        : 'jpg';
    final ext = raw == 'jpeg' ? 'jpg' : raw;
    final mime = ext == 'png'
        ? 'image/png'
        : (ext == 'pdf' ? 'application/pdf' : 'image/jpeg');
    final map = await _postFormFile(
      endpoint: 'push_teacher_doc.php',
      fields: {
        'class_name': className,
        'forik': forik,
        'doc_type': type.name,
      },
      file: file,
      fileField: 'file',
      filename: '${type.name}.$ext',
      mime: mime,
      timeoutMs: timeoutMs,
    );
    return PushTeacherDocResult(
      skipped: map['skipped'] == true,
      storagePath: '${map['storage_path'] ?? ''}',
    );
  }

  /// সার্ভার থেকে শিক্ষকের ডকুমেন্ট নামায় (sha256 যাচাইসহ)।
  ///
  /// `expectedSha` দিলে ফোনের DB-র হিসাবের সাথে মিলিয়ে দেখে; না মিললে
  /// ফাইল **মুছে** `SHA_MISMATCH` ছুঁড়ে দেয় (নষ্ট ফাইল ফোনে থাকে না)।
  Future<File> downloadTeacherDoc({
    required String className,
    required String forik,
    required TeacherDocType type,
    required String savePath,
    String? sha256,
    void Function(int received, int total)? onProgress,
    int timeoutMs = 120000,
  }) async {
    if (baseUrl.isEmpty) {
      throw const SyncApiException(
          0, 'NO_SERVER', 'সার্ভারের ঠিকানা দেওয়া হয়নি');
    }
    final client = _client(timeoutMs);
    final limit = Duration(milliseconds: timeoutMs);
    final dest = File(savePath);
    if (await dest.exists()) await dest.delete();
    await dest.parent.create(recursive: true);
    try {
      final req = await client
          .getUrl(_uri('fetch_teacher_doc.php', {
            'class_name': className,
            'forik': forik,
            'doc_type': type.name,
          }))
          .timeout(limit);
      req.headers.set(HttpHeaders.acceptHeader, '*/*');
      if (token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      final res = await req.close().timeout(limit);
      if (res.statusCode >= 400) {
        throw SyncApiException(res.statusCode, 'HTTP_${res.statusCode}',
            'ডকুমেন্ট নামানো ব্যর্থ (${res.statusCode})');
      }
      final headerSha = res.headers.value('x-file-sha256');
      await _writeResponse(res, dest,
          onProgress: onProgress, expectSha256: sha256 ?? headerSha);
      return dest;
    } on SyncApiException {
      rethrow;
    } on TimeoutException {
      throw const SyncApiException(0, 'TIMEOUT', 'ডাউনলোড টাইমআউট');
    } on SocketException catch (e) {
      throw SyncApiException(
          0, 'NETWORK', 'সংযোগ ব্যর্থ: ${e.osError?.message ?? e.message}');
    } catch (e) {
      if (e is SyncApiException) rethrow;
      throw SyncApiException(0, 'DOWNLOAD_FAILED', 'ডাউনলোড ব্যর্থ: $e');
    } finally {
      client.close(force: true);
    }
  }

  /// সার্ভারে নতুন সংস্করণ আছে কি না যাচাই করে।
  ///
  /// [abi] দিলে সার্ভার সেই ABI-র ভ্যারিয়েন্ট দেখায় (`apk_pick()`) — split-per-abi
  /// বিল্ডে ফোন তাই ১০০MB universal-এর বদলে নিজের ~৩৫MB ফাইল নামে, আর
  /// ৩২-বিট ফোনে ৬৪-বিট ফাইল নেমে ইনস্টল-ব্যর্থ হওয়া আটকায়।
  Future<AppUpdateInfo> checkVersion({String abi = ''}) async {
    final m = await _json('GET', 'version.php',
        query: abi.isEmpty ? null : {'abi': abi}, timeoutMs: 12000);
    return AppUpdateInfo.fromJson(m);
  }

  /// APK ফাইল ডাউনলোড করে এবং প্রগ্রেস রিপোর্ট করে।
  Future<File> downloadApk({
    required String downloadPath,
    required String savePath,
    void Function(int received, int total)? onProgress,
    int timeoutMs = 300000,
  }) async {
    if (baseUrl.isEmpty) {
      throw const SyncApiException(
          0, 'NO_SERVER', 'সার্ভারের ঠিকানা দেওয়া হয়নি');
    }
    final cleanPath =
        downloadPath.startsWith('/') ? downloadPath.substring(1) : downloadPath;
    final fileUrl = downloadPath.startsWith('http://') ||
            downloadPath.startsWith('https://')
        ? Uri.parse(downloadPath)
        : Uri.parse('$baseUrl/$cleanPath');

    final client = _client(timeoutMs);
    final limit = Duration(milliseconds: timeoutMs);
    final destFile = File(savePath);
    if (await destFile.exists()) {
      await destFile.delete();
    }
    await destFile.parent.create(recursive: true);

    try {
      final req = await client.getUrl(fileUrl).timeout(limit);
      final res = await req.close().timeout(limit);
      if (res.statusCode >= 400) {
        throw SyncApiException(res.statusCode, 'HTTP_${res.statusCode}',
            'ডাউনলোড ব্যর্থ (${res.statusCode})');
      }
      await _writeResponse(res, destFile, onProgress: onProgress);
      return destFile;
    } on SocketException catch (e) {
      throw SyncApiException(0, 'NETWORK',
          'ডাউনলোড সংযোগ ব্যর্থ: ${e.osError?.message ?? e.message}');
    } catch (e) {
      if (e is SyncApiException) rethrow;
      throw SyncApiException(0, 'DOWNLOAD_FAILED', 'APK ডাউনলোড ব্যর্থ: $e');
    } finally {
      client.close(force: true);
    }
  }

  /// সার্ভারের ডকুমেন্ট ছবি ডাউনলোড করে [savePath]-এ নামায় (আমদানি-পাইপলাইন)।
  ///
  /// কল: `download_file.php?path=<documents.storage_path>` — সার্ভার নিজেই
  /// টোকেন ও "এই পথটি নিবন্ধিত" যাচাই করে (path-traversal অসম্ভব), আর হেডারে
  /// ডেটাবেজের `X-File-Sha256`/`X-File-Size` পাঠায়।
  ///
  /// যাচাই: [sha256] (pull-এ পাওয়া `cloud_docs.file_sha256`) থাকলে সেটিই,
  /// না থাকলে হেডারের মান — ডাইজেস্ট না মিললে ফাইল মুছে `SHA_MISMATCH`
  /// ছোঁড়ে (নষ্ট/অসম্পূর্ণ কোনো ফাইল থেকে যায় না)।
  Future<File> downloadDocument({
    required String storagePath,
    required String savePath,
    String? sha256,
    void Function(int received, int total)? onProgress,
    int timeoutMs = 120000,
  }) async {
    if (baseUrl.isEmpty) {
      throw const SyncApiException(
          0, 'NO_SERVER', 'সার্ভারের ঠিকানা দেওয়া হয়নি');
    }
    final client = _client(timeoutMs);
    final limit = Duration(milliseconds: timeoutMs);
    final dest = File(savePath);
    if (await dest.exists()) {
      await dest.delete();
    }
    await dest.parent.create(recursive: true);
    try {
      final req = await client
          .getUrl(_uri('download_file.php', {'path': storagePath}))
          .timeout(limit);
      req.headers.set(HttpHeaders.acceptHeader, '*/*');
      if (token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      final res = await req.close().timeout(limit);
      if (res.statusCode >= 400) {
        throw SyncApiException(res.statusCode, 'HTTP_${res.statusCode}',
            'ডকুমেন্ট ডাউনলোড ব্যর্থ (${res.statusCode})');
      }
      // আগে pull-এ পাওয়া মান (পুরনো ফোনে শুধু এটাই থাকে), তাই না-থাকলে হেডার
      final headerSha = res.headers.value('x-file-sha256');
      await _writeResponse(res, dest,
          onProgress: onProgress, expectSha256: sha256 ?? headerSha);
      return dest;
    } on SyncApiException {
      rethrow;
    } on TimeoutException {
      throw const SyncApiException(0, 'TIMEOUT', 'ডাউনলোড টাইমআউট');
    } on SocketException catch (e) {
      throw SyncApiException(0, 'NETWORK',
          'ডাউনলোড সংযোগ ব্যর্থ: ${e.osError?.message ?? e.message}');
    } catch (e) {
      if (e is SyncApiException) rethrow;
      throw SyncApiException(
          0, 'DOWNLOAD_FAILED', 'ডকুমেন্ট ডাউনলোড ব্যর্থ: $e');
    } finally {
      client.close(force: true);
    }
  }

  /// পাঠ্যসূচি (সিলেবাস) PDF নামায় — `syllabus_download.php?id=…`।
  ///
  /// [sha256] দিলে ডাইজেস্ট যাচাই হয় (না মিললে ফাইল মুছে `SHA_MISMATCH`) —
  /// সিলেবাস সাধারণত একবারই নামানো হয়, তাই অর্ধেক/নষ্ট ফাইল ধরা জরুরি।
  Future<File> downloadSyllabus({
    required int id,
    required String savePath,
    String? sha256,
    void Function(int received, int total)? onProgress,
    int timeoutMs = 120000,
  }) async {
    if (baseUrl.isEmpty) {
      throw const SyncApiException(0, 'NO_SERVER', 'সার্ভারের ঠিকানা দেওয়া হয়নি');
    }
    final client = _client(timeoutMs);
    final limit = Duration(milliseconds: timeoutMs);
    final dest = File(savePath);
    if (await dest.exists()) await dest.delete();
    await dest.parent.create(recursive: true);
    try {
      final req = await client
          .getUrl(_uri('syllabus_download.php', {'id': '$id'}))
          .timeout(limit);
      req.headers.set(HttpHeaders.acceptHeader, '*/*');
      if (token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      final res = await req.close().timeout(limit);
      if (res.statusCode >= 400) {
        throw SyncApiException(res.statusCode, 'HTTP_${res.statusCode}',
            'পাঠ্যসূচি নামানো ব্যর্থ (${res.statusCode})');
      }
      final headerSha = res.headers.value('x-file-sha256');
      await _writeResponse(res, dest,
          onProgress: onProgress, expectSha256: sha256 ?? headerSha);
      return dest;
    } on SyncApiException {
      rethrow;
    } on TimeoutException {
      throw const SyncApiException(0, 'TIMEOUT', 'ডাউনলোড টাইমআউট');
    } on SocketException catch (e) {
      throw SyncApiException(
          0, 'NETWORK', 'সংযোগ ব্যর্থ: ${e.osError?.message ?? e.message}');
    } catch (e) {
      if (e is SyncApiException) rethrow;
      throw SyncApiException(0, 'DOWNLOAD_FAILED', 'পাঠ্যসূচি নামানো ব্যর্থ: $e');
    } finally {
      client.close(force: true);
    }
  }

  /// শিক্ষকের ছবি সার্ভার থেকে ডাউনলোড (`fetch_teacher.php`) — [savePath]-এ নামায়
  /// এবং [sha256] দিলে ডাইজেস্ট যাচাই করে (না মিললে ফাইল মুছে `SHA_MISMATCH`)।
  Future<File> downloadTeacherPhoto({
    required String className,
    required String forik,
    required String savePath,
    String? sha256,
    void Function(int received, int total)? onProgress,
    int timeoutMs = 120000,
  }) async {
    if (baseUrl.isEmpty) {
      throw const SyncApiException(
          0, 'NO_SERVER', 'সার্ভারের ঠিকানা দেওয়া হয়নি');
    }
    final client = _client(timeoutMs);
    final limit = Duration(milliseconds: timeoutMs);
    final dest = File(savePath);
    if (await dest.exists()) await dest.delete();
    await dest.parent.create(recursive: true);
    try {
      final req = await client
          .getUrl(_uri(
              'fetch_teacher.php', {'class_name': className, 'forik': forik}))
          .timeout(limit);
      req.headers.set(HttpHeaders.acceptHeader, '*/*');
      if (token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      final res = await req.close().timeout(limit);
      if (res.statusCode >= 400) {
        throw SyncApiException(res.statusCode, 'HTTP_${res.statusCode}',
            'শিক্ষকের ছবি নামানো ব্যর্থ (${res.statusCode})');
      }
      final headerSha = res.headers.value('x-file-sha256');
      await _writeResponse(res, dest,
          onProgress: onProgress, expectSha256: sha256 ?? headerSha);
      return dest;
    } on SyncApiException {
      rethrow;
    } on TimeoutException {
      throw const SyncApiException(0, 'TIMEOUT', 'ডাউনলোড টাইমআউট');
    } on SocketException catch (e) {
      throw SyncApiException(
          0, 'NETWORK', 'সংযোগ ব্যর্থ: ${e.osError?.message ?? e.message}');
    } catch (e) {
      if (e is SyncApiException) rethrow;
      throw SyncApiException(0, 'DOWNLOAD_FAILED', 'ছবি ডাউনলোড ব্যর্থ: $e');
    } finally {
      client.close(force: true);
    }
  }

  /// HTTP রেসপন্সের বডি [dest]-এ স্ট্রিম (প্রগ্রেস-সহ); শেষে [expectSha256]
  /// থাকলে ডাইজেস্ট মিলিয়ে দেখে — না মিললে ফাইল মুছে দিয়ে ব্যর্থতা ছোঁড়ে।
  /// APK-আপডেট ও ডকুমেন্ট-আমদানি দুটোই এটাই ব্যবহার করে (একই স্ট্রিমিং-নিয়ম)।
  Future<File> _writeResponse(
    HttpClientResponse res,
    File dest, {
    void Function(int received, int total)? onProgress,
    String? expectSha256,
  }) async {
    final total = res.contentLength;
    var received = 0;
    final sink = dest.openWrite();
    try {
      await for (final chunk in res) {
        received += chunk.length;
        sink.add(chunk);
        if (onProgress != null) {
          onProgress(received, total);
        }
      }
      await sink.flush();
    } finally {
      // স্ট্রিম ব্যর্থ হলেও sink বন্ধ — ফাইল-হ্যান্ডেল লিক নয়
      await sink.close();
    }
    final want = (expectSha256 ?? '').trim().toLowerCase();
    if (want.isNotEmpty) {
      final digest = await sha256.bind(dest.openRead()).first;
      if (digest.toString().toLowerCase() != want) {
        try {
          await dest.delete();
        } catch (_) {
          // মুছতে না-পারলেও ফাইল কখনোই "সফল" হিসেবে ফেরত যাবে না
        }
        throw const SyncApiException(
            0, 'SHA_MISMATCH', 'ফাইল যাচাই ব্যর্থ — আবার চেষ্টা করুন');
      }
    }
    return dest;
  }
}

/// ফোনের মডেল-ও সিস্টেম-তথ্য (অ্যাডমিনের "সিঙ্ক লগ" পেজের জন্য)।
class DeviceInfo {
  const DeviceInfo(this.manufacturer, this.model, this.android, this.sdk,
      this.app, this.abi);

  final String manufacturer;
  final String model;
  final String android;
  final int sdk;
  final String app;
  final String abi;

  /// সার্ভারে পাঠানোর JSON-যোগ্য মান।
  Map<String, dynamic> toJson() => {
        'manufacturer': manufacturer,
        'model': model,
        'android': android,
        'sdk': sdk,
        'app': app,
        'abi': abi,
      };

  // চ্যানেলের নাম MainActivity-এর channelName-এর হুবহু সমান হতে হবে —
  // ভিন্ন হলে কলটি নীরবে ফাঁকা ফেরত দেয় (ভুল নাম হলে কোনো ত্রুটিও দেখায় না)।
  static const _channel = MethodChannel('jamiatussunnah_apps/gallery');

  /// ফোনের তথ্য পড়ে (Android-এ MethodChannel, অন্যায় খালি মান)।
  ///
  /// গুরুত্বপূর্ণ: এখানে ফোনের ইউনিক-আইডি নেই — শুধু যে তথ্য যেকোনো
  /// ফোনেই সেটিংস-এ দেখা যায় (ম্যানুফ্যাকচারার, মডেল, Android সংস্করণ)।
  /// চ্যানেল না থাকলেও লগইন ব্যর্থ হয় না, খালি মান যায়।
  static Future<Map<String, dynamic>> read() async {
    try {
      if (Platform.isAndroid) {
        final m = await _channel.invokeMapMethod<String, dynamic>('deviceInfo');
        if (m != null) {
          return {
            'manufacturer': '${m['manufacturer'] ?? ''}'.trim(),
            'model': '${m['model'] ?? ''}'.trim(),
            'android': '${m['android'] ?? ''}'.trim(),
            'sdk': int.tryParse('${m['sdk'] ?? ''}') ?? 0,
            'app': '${m['app'] ?? ''}'.trim(),
            'abi': '${m['abi'] ?? ''}'.trim(),
          };
        }
      }
    } catch (_) {
      // চ্যানেল না থাকলে বা ব্যর্থ হলে — নীরবে খালি মানে যাও
    }
    return const <String, dynamic>{
      'manufacturer': '',
      'model': '',
      'android': '',
      'sdk': 0,
      'app': '',
      'abi': '',
    };
  }
}
