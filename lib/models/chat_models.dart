import 'dart:convert';

/// চ্যাটের ডেটা-মডেল (P১) — সার্ভার JSON ও লোকাল SQLite দুই দিক থেকেই আসে।
///
/// মাপ-নীতি: **সার্ভারের `seq`-ই ক্রমের একমাত্র সত্য**; ফোনের ঘড়ি কখনো
/// অর্ডারিং-এ ব্যবহার হয় না (দুই ফোনের ঘড় ভিন্ন হলে গল্প উল্টে যায়)।
/// লোকাল-ONLY দুটি ফিল্ড ([ChatMessage.pending], [ChatMessage.sendError]) —
/// সার্ভারে এগুলো পাঠানো হয় না।

class ChatPeer {
  final String id;
  final String name;
  final String role;      // users.role → teacher | admin
  final String memberRole; // কথোপকথনে ভূমিকা → owner | admin | member
  final bool isMe;

  const ChatPeer(
      {required this.id,
      required this.name,
      this.role = 'teacher',
      this.memberRole = 'member',
      this.isMe = false});

  factory ChatPeer.fromMap(Map<String, dynamic> m) => ChatPeer(
        id: (m['id'] ?? '').toString(),
        name: (m['name'] ?? '').toString(),
        role: (m['role'] ?? 'teacher').toString(),
        memberRole: (m['m_role'] ?? m['member_role'] ?? 'member').toString(),
        isMe: m['is_me'] == true,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'role': role,
        'm_role': memberRole,
        'is_me': isMe,
      };
}

/// চ্যাটের ফাইল-সংযুক্তি (P৭) — সার্ভারের `attachments` টেবিলের ছোট-প্রক্ষপ।
///
/// লোকাল-ONLY দুটি ফিল্ড: [localPath] (আপলোদের আগে ফোনের পথ) ও [uploaded]
/// (কতগুলো টুকরো ডিস্কে বসেছে) — সার্ভারে এগুলো যায় না, `attachments`-এর
/// নিজস্ব `state`/`chunk_count`-ই সত্য।
class ChatAttachment {
  /// সার্ভার-এর `attachments.id` — আপলোদ-শেষ হলেই পূর্ণ হয় (খালি = এখনো লোকাল)।
  final String id;
  final String kind; // image | video | audio | document
  final String name;
  final String mime;
  final int size;
  final String sha256;
  final String state; // uploading | ready | failed
  final int chunkCount;
  final int chunkSize;

  /// ফোনে ফাইলটির পথ (আমরা আপলোদ করেছি হলে বা ডাউনলোড শেষ হলে)।
  final String localPath;

  /// কত টুকরো ইতিমধ্যে সার্ভারে গেছে — resume UI/লগের জন্য।
  final int uploadedChunks;

  const ChatAttachment({
    this.id = '',
    this.kind = 'document',
    this.name = 'file',
    this.mime = 'application/octet-stream',
    this.size = 0,
    this.sha256 = '',
    this.state = 'uploading',
    this.chunkCount = 0,
    this.chunkSize = 0,
    this.localPath = '',
    this.uploadedChunks = 0,
  });

  bool get isReady => state == 'ready';
  bool get hasLocal => localPath.isNotEmpty;

  /// ০..১ আপলোদ-অগ্রগতি (commit-এর পর [isReady] true, তখন ১)।
  double get progress {
    if (isReady) return 1;
    if (chunkCount <= 0) return 0;
    return (uploadedChunks / chunkCount).clamp(0.0, 1.0);
  }

  /// "২.৪ MB" — বাংলায় একক লেখা হয় না, সংখ্যা + একক যথেষ্ট।
  String get sizeLabel {
    const kb = 1024, mb = kb * 1024, gb = mb * 1024;
    if (size >= gb) return '${(size / gb).toStringAsFixed(1)} GB';
    if (size >= mb) return '${(size / mb).toStringAsFixed(1)} MB';
    if (size >= kb) return '${(size / kb).toStringAsFixed(0)} KB';
    return '$size B';
  }

  factory ChatAttachment.fromServer(Map<String, dynamic> m) => ChatAttachment(
        id: (m['id'] ?? '').toString(),
        kind: (m['kind'] ?? 'document').toString(),
        name: (m['name'] ?? 'file').toString(),
        mime: (m['mime'] ?? 'application/octet-stream').toString(),
        size: (m['size'] as num?)?.toInt() ?? 0,
        sha256: (m['sha256'] ?? '').toString(),
        state: (m['state'] ?? 'ready').toString(),
        chunkCount: (m['chunks'] as num?)?.toInt() ?? 0,
        chunkSize: (m['chunk_size'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'name': name,
        'mime': mime,
        'size': size,
        'sha256': sha256,
        'state': state,
        'chunks': chunkCount,
        'chunk_size': chunkSize,
        'local': localPath,
        'uploaded': uploadedChunks,
      };

  factory ChatAttachment.fromJson(Map<dynamic, dynamic> m) => ChatAttachment(
        id: (m['id'] ?? '').toString(),
        kind: (m['kind'] ?? 'document').toString(),
        name: (m['name'] ?? 'file').toString(),
        mime: (m['mime'] ?? 'application/octet-stream').toString(),
        size: (m['size'] as num?)?.toInt() ?? 0,
        sha256: (m['sha256'] ?? '').toString(),
        state: (m['state'] ?? 'uploading').toString(),
        chunkCount: (m['chunks'] as num?)?.toInt() ?? 0,
        chunkSize: (m['chunk_size'] as num?)?.toInt() ?? 0,
        localPath: (m['local'] ?? '').toString(),
        uploadedChunks: (m['uploaded'] as num?)?.toInt() ?? 0,
      );

  ChatAttachment copyWith({
    String? id,
    String? kind,
    String? name,
    String? mime,
    int? size,
    String? sha256,
    String? state,
    int? chunkCount,
    int? chunkSize,
    String? localPath,
    int? uploadedChunks,
  }) =>
      ChatAttachment(
        id: id ?? this.id,
        kind: kind ?? this.kind,
        name: name ?? this.name,
        mime: mime ?? this.mime,
        size: size ?? this.size,
        sha256: sha256 ?? this.sha256,
        state: state ?? this.state,
        chunkCount: chunkCount ?? this.chunkCount,
        chunkSize: chunkSize ?? this.chunkSize,
        localPath: localPath ?? this.localPath,
        uploadedChunks: uploadedChunks ?? this.uploadedChunks,
      );
}

/// **#৭২ — উত্তরের (Reply) উদ্ধৃতি-লাইনের লেখা।**
///
/// [target] = উদ্ধৃত বার্তা (লোড-থাকা তালিকা থেকে), না-পেলে কেবল seq দেখানো হয়।
/// নীতি: উদ্ধৃতি সবসময় **সংক্ষিপ্ত ও অ-প্রকৃত-উৎস** — ফিরিয়ে নেওয়া বার্তার
/// লেখা এখানেও যায় না (#৭৫-এর নীতির সঙ্গে এক), ফাইল-বার্তায় নাম দেখায়।
String replyPreviewOf(ChatMessage? target, int quotedSeq) {
  if (target == null) {
    return 'উত্তর: বার্তা #$quotedSeq (এই ফোনে খোঁজা যায়নি)';
  }
  if (target.deleted) return 'উত্তর: ফিরিয়ে নেওয়া বার্তা';
  final what = target.kind == 'attachment'
      ? '📎 ${(target.attachment?.name ?? 'ফাইল')}'
      : target.body.trim();
  final short = what.length > 80 ? '${what.substring(0, 80)}…' : what;
  final who = target.authorName.trim();
  return who.isEmpty ? 'উত্তর: $short' : 'উত্তর: $who — $short';
}

class ChatMessage {
  /// লোকাল পরিচয় — সার্ভারে `client_msg_id` ইউনিক, তাই রিট্রাই ডুপ হয় না।
  final String clientId;
  final String convId;

  /// সার্ভার-নির্ধারিত ক্রম। 0 = এখনো পাঠানো হয়নি (অফলাইন কিউ)।
  final int serverSeq;
  final String authorId;
  final String authorName;
  final String kind; // text | system | attachment
  final String body;
  final int? replyTo;
  final String? createdAt;
  final bool pending;
  final String? sendError;
  final bool deleted;

  /// v23: স্বয়ংক্রিয় চেষ্টার সংখ্যা ও পরের চেষ্টার সময় (ISO) — লোকাল-ONLY
  final int attempts;
  final String? nextRetryAt;

  /// v24 (P৭): ফাইল-বার্তার সংযুক্তি — `kind == 'attachment'` হলেই থাকে।
  /// লোকাল JSON-এ `local`/`uploaded`-ও থাকে (সার্ভারে শুধু `attachment_id` যায়)।
  final ChatAttachment? attachment;

  /// v25 (ধাপ ৩): বার্তা-কন্ট্রোল।
  ///  * `edited` — সার্ভারে `edited_at` বসেছে (UI: "সংশোধিত")।
  ///  * `hiddenAt` — **শুধু এই ফোনটিতে** লুকানো (`mode=mine`); সার্ভারে বার্তা
  ///    অক্ষত, তাই লোকাল-ONLY চিহ্ন — অন্য ডিভাইস/অন্য কাউকে ছোঁয় না।
  final bool edited;
  final String? hiddenAt;

  /// রি-কল/স্বয়ংক্রিয়-এক্সপায়ারের সময়-জানালা (সার্ভারের সঙ্গে একই নীতি):
  /// এত সেকেন্ডের বেশি পুরোনো বার্তা আর ফেরানো যায় না।
  static const int recallWindowSeconds = 120;
  static const int editWindowSeconds = 300;

  const ChatMessage({
    required this.clientId,
    required this.convId,
    required this.serverSeq,
    required this.authorId,
    this.authorName = '',
    this.kind = 'text',
    this.body = '',
    this.replyTo,
    this.createdAt,
    this.pending = false,
    this.sendError,
    this.deleted = false,
    this.attempts = 0,
    this.nextRetryAt,
    this.attachment,
    this.edited = false,
    this.hiddenAt,
  });

  /// নিজের পাঠানো বার্তা? (UI বানান-দিক ঠিক করার জন্য প্রোভাইডারের `me`
  /// দেওয়া হয় — মডেলে পরিচয় লুকিয়ে রাখা হয় না)।
  bool isMineBy(String meId) => meId.isNotEmpty && authorId == meId;

  /// বাবলের ভেতরে **কোন অংশটি বসবে** — `'recalled' | 'attachment' | 'text'`।
  ///
  /// `'recalled'` আগে কোডে ছিল না: `deleted` শুধু এডিট/রি-কল অপশন আটকাত,
  /// ফলে ফিরিয়ে নেওয়া বার্তার লেখা ফোনে পড়া যেত (টাস্ক #৭৫)। নীতি:
  /// **রি-কল = লেখা ও সংযুক্তি দুটোই ঢাকা** (সার্ভারে সারি থাকে, তাই DB/পুল
  /// অটুট — ঢাকা পড়ছে শুধু দৃশ্যে)।
  String get displayKind =>
      deleted ? 'recalled' : (attachment != null ? 'attachment' : 'text');

  /// কিউ ক্রম (সার্ভার-সিকোয়েন্স এখানে অর্থহীন — এখনো 0)।
  static int compare(ChatMessage a, ChatMessage b) {
    if (a.serverSeq != b.serverSeq) {
      // লোকাল (seq 0) সবসময় শেষে বসে — পাঠানোর পর সার্ভার-seq পাবে
      if (a.serverSeq == 0) return 1;
      if (b.serverSeq == 0) return -1;
      return a.serverSeq.compareTo(b.serverSeq);
    }
    return (a.createdAt ?? '').compareTo(b.createdAt ?? '');
  }

  /// লোকাল SQLite-row → মডেল (`attachment_json` JSON কলাম)।
  factory ChatMessage.fromMap(Map<String, dynamic> m) {
    ChatAttachment? decodeAttachment(Object? raw) {
      if (raw is! String || raw.isEmpty) return null;
      try {
        final j = jsonDecode(raw);
        return j is Map ? ChatAttachment.fromJson(j) : null;
      } catch (_) {
        return null;
      }
    }

    return ChatMessage(
      clientId: (m['client_msg_id'] ?? '').toString(),
      convId: (m['conv_id'] ?? '').toString(),
      serverSeq: (m['server_seq'] as num?)?.toInt() ?? 0,
      authorId: (m['author_id'] ?? '').toString(),
      authorName: (m['author_name'] ?? '').toString(),
      kind: (m['kind'] ?? 'text').toString(),
      body: (m['body'] ?? '').toString(),
      replyTo: (m['reply_to'] as num?)?.toInt(),
      createdAt: m['created_at']?.toString(),
      pending: (m['pending'] as num?)?.toInt() == 1,
      sendError: m['send_error']?.toString(),
      deleted: (m['deleted'] as num?)?.toInt() == 1,
      attempts: (m['attempts'] as num?)?.toInt() ?? 0,
      nextRetryAt: m['next_retry_at']?.toString(),
      attachment: decodeAttachment(m['attachment_json']),
      // v25: পুরোনো DB-তে কলাম না-থাকলে null → false/ধরা-যাবে-না (আপডেট-সেফ)
      edited: (m['edited'] as num?)?.toInt() == 1,
      hiddenAt: m['hidden_at']?.toString(),
    );
  }

  /// সার্ভারের `messages_pull.php` রো → মডেল।
  factory ChatMessage.fromServer(Map<String, dynamic> m, {String authorName = ''}) {
    final raw = m['attachment'];
    return ChatMessage(
      clientId: (m['client_id'] ?? '').toString(),
      convId: (m['conv'] ?? '').toString(),
      serverSeq: (m['seq'] as num?)?.toInt() ?? 0,
      authorId: (m['author'] ?? '').toString(),
      authorName: authorName,
      kind: (m['kind'] ?? 'text').toString(),
      body: (m['body'] ?? '').toString(),
      replyTo: m['reply_to'] == null ? null : (m['reply_to'] as num).toInt(),
      createdAt: m['created_at']?.toString(),
      deleted: m['deleted'] == true,
      edited: m['edited'] == true,
      attachment: raw is Map ? ChatAttachment.fromServer(raw.cast<String, dynamic>()) : null,
    );
  }

  Map<String, dynamic> toRow() => {
        'client_msg_id': clientId,
        'conv_id': convId,
        'server_seq': serverSeq,
        'author_id': authorId,
        'author_name': authorName,
        'kind': kind,
        'body': body,
        'reply_to': replyTo,
        'created_at': createdAt,
        'pending': pending ? 1 : 0,
        'send_error': sendError,
        'deleted': deleted ? 1 : 0,
        'attempts': attempts,
        'next_retry_at': nextRetryAt,
        'attachment_json': attachment == null ? null : jsonEncode(attachment!.toJson()),
        // সার্চ/তালিকার জন্য নাম আলাদা কলামে (JSON-এর ভেতর LIKE চালালে
        // MIME/id-ও মেলে — অর্থহীন ফলাফল)
        'attachment_name': attachment?.name,
        'edited': edited ? 1 : 0,
        'hidden_at': hiddenAt,
      };

  /// কিউ/অপলোড-অবস্থা বদলানোর জন্য (Dart-র immutable মডেল-ধারা)।
  ChatMessage copyWith({
    int? serverSeq,
    bool? pending,
    String? sendError,
    int? attempts,
    String? nextRetryAt,
    ChatAttachment? attachment,
    String? body,
    bool? edited,
    bool? deleted,
    String? hiddenAt,
  }) =>
      ChatMessage(
        clientId: clientId,
        convId: convId,
        serverSeq: serverSeq ?? this.serverSeq,
        authorId: authorId,
        authorName: authorName,
        kind: kind,
        body: body ?? this.body,
        replyTo: replyTo,
        createdAt: createdAt,
        pending: pending ?? this.pending,
        sendError: sendError ?? this.sendError,
        deleted: deleted ?? this.deleted,
        attempts: attempts ?? this.attempts,
        nextRetryAt: nextRetryAt ?? this.nextRetryAt,
        attachment: attachment ?? this.attachment,
        edited: edited ?? this.edited,
        hiddenAt: hiddenAt ?? this.hiddenAt,
      );
}

/// `chat_users.php`-এর সারি — "কার সাথে কথা বলবো" পাতার অংশগ্রহণকারী।
///
/// ⚠️ এরা `users` টেবিলের **অ্যাকাউন্ট** (admin/শিক্ষক), ছাত্র নন এবং
/// `teachers` ডিরেক্টরি (নাম-নম্বর)ও নন — চ্যাটের জন্য অ্যাকাউন্ট-ই দরকার।
class ChatContact {
  final String id;
  final String name;
  final String role;
  final bool online;
  final bool isMe;

  const ChatContact({
    required this.id,
    required this.name,
    this.role = 'teacher',
    this.online = false,
    this.isMe = false,
  });

  factory ChatContact.fromServer(Map<String, dynamic> m) => ChatContact(
        id: (m['id'] ?? '').toString(),
        name: (m['name'] ?? m['full_name'] ?? '').toString(),
        role: (m['role'] ?? 'teacher').toString(),
        online: m['online'] == true,
        isMe: m['is_me'] == true,
      );
}

class ChatConversation {
  final String id;
  final String kind; // direct | group
  final String title;

  /// direct-এ প্রতিপক্ষের নাম; group-এ গ্রুপের নাম (সার্ভার ঠিক করে দেয়)।
  final int lastSeq;
  final int readSeq;
  final int visibleFrom;
  final int unread;

  /// ওপাশ (১-to-১) কত seq পর্যন্ত পড়েছে — "দেখা হয়েছে ✓✓" দেখানোর জন্য।
  /// গ্রুপে এটি "কেউ একজন পড়েছে" বোঝায়, তাই UI শুধু direct-এ ব্যবহার করে।
  final int peerReadSeq;
  final String? preview;
  final String? previewAt;
  final List<ChatPeer> peers;
  final List<String> online;

  const ChatConversation({
    required this.id,
    this.kind = 'direct',
    this.title = '',
    this.lastSeq = 0,
    this.readSeq = 0,
    this.visibleFrom = 0,
    this.unread = 0,
    this.peerReadSeq = 0,
    this.preview,
    this.previewAt,
    this.peers = const [],
    this.online = const [],
  });

  /// direct চ্যাটে প্রতিপক্ষের নাম (তালিকার শিরোনাম)।
  String get displayName {
    if (title.isNotEmpty) return title;
    final other = peers.where((p) => !p.isMe).toList();
    return other.isEmpty ? 'কথোপকথন' : other.map((p) => p.name).join(', ');
  }

  bool get isGroup => kind == 'group';

  /// তালিকায় যার নাম দেখানো হবে সেই প্রেরক (নিজের হলে "আপনি")।
  String get peerLabel => displayName;

  bool get anyOnline => online.any((id) => peers.any((p) => p.id == id && !p.isMe));

  /// **কলের প্রতিপক্ষ** — `is_me` ছাড়াও [meId] দিয়ে নিজেকে বাদ দেয়।
  ///
  /// কারণ-গ্যাপ: `conversations_open.php`/`group_create.php` আগে peers-এ `is_me`
  /// দিত না → `!p.isMe` **সবার জন্যই** সত্য → প্রথম সারি (=owner, প্রায়ই নিজেকেই)
  /// প্রতিপক্ষ ধরা → কলে 403 «এই ব্যক্তি এই কথোপকথনে নেই» (মাপা: গেট K20)।
  /// সার্ভার এখন `is_me` দেয়; এটি তার **দ্বিতীয় স্তর** — ফোনে জমা পুরোনো
  /// conversation-sারি (`is_me=false`) থাকলেও যাতে ঠিক প্রতিপক্ষ পাওয়া যায়।
  ChatPeer? calleeFor(String meId) {
    for (final p in peers) {
      if (p.id.isEmpty) continue;
      if (p.id == meId) continue;      // আসল পরিচয় দিয়েই নিজেকে বাদ
      if (p.isMe) continue;            // সার্ভার-দেওয়া ফিল্ড
      return p;
    }
    return null;
  }

  factory ChatConversation.fromMap(Map<String, dynamic> m) {
    List<ChatPeer> decodePeers(Object? raw) {
      if (raw is! String || raw.isEmpty) return const [];
      try {
        final list = jsonDecode(raw);
        if (list is! List) return const [];
        return list
            .whereType<Map>()
            .map((e) => ChatPeer.fromMap(e.cast<String, dynamic>()))
            .toList();
      } catch (_) {
        return const [];
      }
    }

    List<String> decodeIds(Object? raw) {
      if (raw is! String || raw.isEmpty) return const [];
      try {
        final list = jsonDecode(raw);
        return list is List ? list.map((e) => e.toString()).toList() : const [];
      } catch (_) {
        return const [];
      }
    }

    return ChatConversation(
      id: (m['conv_id'] ?? '').toString(),
      kind: (m['kind'] ?? 'direct').toString(),
      title: (m['title'] ?? '').toString(),
      lastSeq: (m['last_seq'] as num?)?.toInt() ?? 0,
      readSeq: (m['read_seq'] as num?)?.toInt() ?? 0,
      visibleFrom: (m['visible_from'] as num?)?.toInt() ?? 0,
      unread: (m['unread'] as num?)?.toInt() ?? 0,
      peerReadSeq: (m['peer_read'] as num?)?.toInt() ?? 0,
      preview: m['preview']?.toString(),
      previewAt: m['preview_at']?.toString(),
      peers: decodePeers(m['peers_json']),
      online: decodeIds(m['online_json']),
    );
  }

  /// `conversations_list.php` রো → মডেল।
  factory ChatConversation.fromServer(Map<String, dynamic> m) {
    final peers = (m['peers'] as List? ?? const [])
        .whereType<Map>()
        .map((p) => ChatPeer.fromMap(p.cast<String, dynamic>()))
        .toList();
    return ChatConversation(
      id: (m['id'] ?? '').toString(),
      kind: (m['kind'] ?? 'direct').toString(),
      title: (m['title'] ?? '').toString(),
      lastSeq: (m['last_seq'] as num?)?.toInt() ?? 0,
      readSeq: (m['read_seq'] as num?)?.toInt() ?? 0,
      visibleFrom: (m['visible'] as num?)?.toInt() ?? 0,
      unread: (m['unread'] as num?)?.toInt() ?? 0,
      peerReadSeq: (m['peer_read'] as num?)?.toInt() ?? 0,
      preview: m['preview']?.toString(),
      previewAt: m['preview_at']?.toString(),
      peers: peers,
      online: (m['online'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(),
    );
  }

  Map<String, dynamic> toRow() => {
        'conv_id': id,
        'kind': kind,
        'title': title,
        'last_seq': lastSeq,
        'read_seq': readSeq,
        'visible_from': visibleFrom,
        'unread': unread,
        'peer_read': peerReadSeq,
        'preview': preview,
        'preview_at': previewAt,
        'peers_json': jsonEncode(peers.map((p) => p.toMap()).toList()),
        'online_json': jsonEncode(online),
        'updated_at': DateTime.now().toIso8601String(),
      };
}

/// নতুন বার্তার লাইভ অ্যালার্ট (P২-সংস্কার) — ইন-অ্যাপ ব্যানার + নেটিভ
/// হেড-আপ নোটিফিকেশন দুটোই এই এক বস্তু থেকে চালানো হয়।
///
/// কেন [count]: দ্রুত আসা কয়েকটি বার্তা (কেউ লিখতে লিখতে পাঠাচ্ছেন) আলাদা
/// আলাদা শব্দ/ব্যানার হলে ঝাঁকুনি মনে হয় — ২ সেকেন্ডের জানালার ভেতরের বার্তা
/// একটি অ্যালার্টে মিশে যায়, ব্যানারে "৩টি নতুন বার্তা" দেখায়।
class ChatAlert {
  final String convId;

  /// কথোপকথনের দেখানো নাম (গ্রুপ হলে গ্রুপের নাম, ১-to-১-এর ক্ষেত্রে প্রেরকের
  /// নাম প্রিভিউতে থাকে)
  final String title;
  final String author;
  final String body;
  final int count;
  final DateTime at;

  const ChatAlert({
    required this.convId,
    required this.title,
    this.author = '',
    required this.body,
    this.count = 1,
    required this.at,
  });

  String get preview =>
      count > 1 ? '$countটি নতুন বার্তা · $body' : (author.isEmpty ? body : '$author: $body');
}
