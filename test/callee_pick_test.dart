import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/chat_models.dart';

/// `ChatConversation.calleeFor` — কলের প্রতিপক্ষ-নির্বাচনের রিগ্রেশন।
///
/// মূল ঘটনা (মাপা): `conversations_open.php` আগে peers-এ `is_me` দিত না →
/// `peers.firstWhere((p) => !p.isMe)` **owner-কেই** (প্রায়ই নিজেকেই) প্রতিপক্ষ
/// ধরত → কল চাপলে সার্ভার 403 «এই ব্যক্তি এই কথোপকথনে নেই» (গেট K20)।
/// সার্ভার এখন `is_me` দেয়; এই ফাংশনটি ফোনে জমা পুরোনো ভুল-সারি সামলায়।
void main() {
  const me = 'aaaaaaaa-1111-2222-3333-444444444444';
  const other = 'bbbbbbbb-1111-2222-3333-444444444444';
  const third = 'cccccccc-1111-2222-3333-444444444444';

  ChatConversation conv(List<ChatPeer> ps, {String title = ''}) =>
      ChatConversation(id: 'c1', peers: ps, title: title);

  group('calleeFor — is_me ঠিক থাকলে', () {
    test('সেই ফিল্ড অনুযায়ী প্রতিপক্ষ ফেরায়', () {
      final c = conv([
        const ChatPeer(id: me, name: 'আমি', isMe: true),
        const ChatPeer(id: other, name: 'অপর'),
      ]);
      expect(c.calleeFor(me)?.id, other);
      expect(c.calleeFor(me)?.name, 'অপর');
    });
  });

  group('calleeFor — is_me ভুল/অনুপস্থিত (পুরোনো ক্যাশ-সারি)', () {
    test('প্রথম সারিowner হলেও নিজেকে বাদ দেয় (মূল-বাগটিই এখানে)', () {
      final c = conv([
        const ChatPeer(id: me, name: 'আমি'),        // is_me=false (ভুল ডেটা)
        const ChatPeer(id: other, name: 'অপর'),
      ]);
      expect(c.calleeFor(me)?.id, other);
    });

    test('গ্রুপে নিজেকে বাদ দিয়ে প্রথম অন্যজন', () {
      final c = conv([
        const ChatPeer(id: third, name: 'তৃতীয়'),
        const ChatPeer(id: me, name: 'আমি'),
        const ChatPeer(id: other, name: 'অপর'),
      ], title: 'গ্রুপ');
      expect(c.calleeFor(me)?.id, third);
    });

    test('শুধু আমিই থাকলে null (403-এর বদলে স্পষ্ট বার্তা)', () {
      expect(conv([const ChatPeer(id: me, name: 'আমি')]).calleeFor(me), isNull);
    });

    test('খালি আইডি এড়ায়', () {
      final c = conv([
        const ChatPeer(id: '', name: ''),
        const ChatPeer(id: other, name: 'অপর'),
      ]);
      expect(c.calleeFor(me)?.id, other);
    });

    test('meId খালি হলে আগের আচরণই থাকে (ক্র্যাশ নয়)', () {
      final c = conv([
        const ChatPeer(id: me, name: 'আমি'),
        const ChatPeer(id: other, name: 'অপর'),
      ]);
      expect(c.calleeFor('')?.id, me);
    });
  });
}
