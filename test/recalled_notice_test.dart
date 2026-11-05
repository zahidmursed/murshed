/// **রি-কলের ছায়া-লেখা (টাস্ক #৭৫)** — সার্ভার-গেট (ME8) যা মাপে না: ফোনের
/// বাবলে কি আসলেই লেখা ঢেকে যায়?
///
/// আগে `deleted` শুধু এডিট/রি-কল **অপশন** আটকাত; বাবল `m.body` রেন্ডার করত,
/// তাই "সবার কাছ থেকে ফিরিয়ে নিন" করার পরও লেখা দুই ফোনেই পড়া যেত।
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jamiatussunnah_apps/models/chat_models.dart';
import 'package:jamiatussunnah_apps/widgets/recalled_notice.dart';

ChatMessage msg({
  String clientId = 'm1',
  String body = 'গোপন কথা',
  bool deleted = false,
  ChatAttachment? attachment,
  String kind = 'text',
}) =>
    ChatMessage(
      clientId: clientId,
      convId: 'c1',
      serverSeq: 7,
      authorId: 'u-a',
      kind: kind,
      body: body,
      deleted: deleted,
      attachment: attachment,
    );

void main() {
  group('ChatMessage.displayKind — কোন অংশটি বসবে', () {
    test('সাধারণ লেখা → text', () {
      expect(msg().displayKind, 'text');
    });

    test('ফাইল-বার্তা → attachment', () {
      expect(
          msg(kind: 'attachment',
                  body: '',
                  attachment: const ChatAttachment(name: 'রোটার.pdf'))
              .displayKind,
          'attachment');
    });

    test('রি-কল → recalled (লেখা ঢাকা)', () {
      expect(msg(deleted: true).displayKind, 'recalled');
    });

    test('রি-কল **ফাইলের ওপর অগ্রাধিকার** — সংযুক্তির নামও ঢাকা', () {
      expect(
          msg(kind: 'attachment',
              deleted: true,
              attachment: const ChatAttachment(name: 'রোটার.pdf'))
              .displayKind,
          'recalled');
    });
  });

  testWidgets('RecalledNotice ছায়া-লেখা দেখায়; মূল লেখা কোথাও থাকে না',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Material(
          child: Column(
            children: [RecalledNotice(), SizedBox.shrink()],
          ),
        ),
      ),
    );
    expect(find.text(RecalledNotice.text), findsOneWidget);
    expect(find.text('গোপন কথা'), findsNothing);
    expect(find.byIcon(Icons.block), findsOneWidget);
  });

  testWidgets('বাবল-নিয়ম: displayKind == recalled হলে SelectableText-ই বসে না',
      (tester) async {
    // আসল `ChatThreadScreen` প্রোভাইডার+DB ছাড়া পাম্প করা যায় না, তাই
    // স্ক্রিনের সিদ্ধান্ত-অংশটি (`displayKind`) এখানে সরাসরি যাচাই হয়:
    // recalled-এ রেন্ডার হয় RecalledNotice, text-এ SelectableText।
    Widget bubble(ChatMessage m) => m.displayKind == 'recalled'
        ? const RecalledNotice()
        : SelectableText(m.body);

    await tester.pumpWidget(MaterialApp(home: Material(child: bubble(msg(deleted: true)))));
    expect(find.text(RecalledNotice.text), findsOneWidget);
    expect(find.byType(SelectableText), findsNothing);

    await tester.pumpWidget(MaterialApp(home: Material(child: bubble(msg()))));
    expect(find.byType(SelectableText), findsOneWidget);
    expect(find.text(RecalledNotice.text), findsNothing);
  });
}
