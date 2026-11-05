import 'package:flutter/material.dart';

/// রি-কল (সবার-থেকে ফিরিয়ে নিন) করা বার্তার জায়গায় দেখানো ছায়া-লেখা।
///
/// **কেন আলাদা উইজেট (টাস্ক #৭৫):** সার্ভার রি-কল করলে `messages.deleted_at`
/// বসে, পুলে `deleted=true` আসে, ফোনের SQLite-তেও `deleted=1` থাকে — কিন্তু
/// বাবল আগে `m.body` অটুট রাখত, ফলে **ফিরিয়ে নেওয়া বার্তার লেখা ফোনে পড়া
/// যেত**। এটি সেই পথ বন্ধ করে: এই উইজেটটি বসে লেখা/সংযুক্তির জায়গায়, তাই
/// লেখা কোনোভাবেই রেন্ডার হয় না (ফাইলের নাম/সাইজও একইভাবে ঢাকা)।
class RecalledNotice extends StatelessWidget {
  const RecalledNotice({super.key});

  static const String text = 'এই বার্তাটি ফিরিয়ে নেওয়া হয়েছে';

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.block, size: 15, color: Colors.grey.shade600),
          const SizedBox(width: 6),
          // `Flexible` আবশ্যক: ছোট ফোনে (বা টেস্টের ৩৯৬px জানালা) এই লেখা
          // এক লাইনে ধরে না — Flexible ছাড়া Row overflow করে (মাপা)।
          const Flexible(
            child: Text(
              text,
              style: TextStyle(
                  fontSize: 12.5,
                  fontStyle: FontStyle.italic,
                  color: Colors.black87),
            ),
          ),
        ],
      ),
    );
  }
}
