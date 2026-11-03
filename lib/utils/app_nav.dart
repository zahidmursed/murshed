import 'package:flutter/material.dart';

/// অ্যাপের মূল Navigator-এর কী — **যেকোনো পাতার ওপরে** জরুরি UI তোলার জন্য
/// (ইনকামিং কলের রিং-স্ক্রিন, নতুন বার্তার লাইভ ব্যানার)।
///
/// কেন দরকার: এই দুটি ইভেন্টই স্ক্রিন-নিরপেক্ষ — ব্যবহারকারী থ্রেডে বসে
/// থাকলেও, তালিকায় থাকলেও, সেটিংসে থাকলেও ডাক/বার্তা দেখাতে হয়। স্ক্রিনের
/// নিজস্ব `Navigator.of(context)` থাকলে সেটি ওপরের স্ট্যাকের খবর পায় না।
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// ব্যানার/রিং উইজেট থেকে সেফ-পুশ — Navigator এখনো তৈরি না হলে চুপ করে
/// উপেক্ষা (ক্র্যাশ নয়), কারণ ইভেন্টটি পরের টিকেও আসতে পারে।
Future<T?> pushRoot<T>(Widget Function(BuildContext) builder) async {
  final nav = rootNavigatorKey.currentState;
  if (nav == null) return null;
  return nav.push<T>(MaterialPageRoute<T>(builder: builder));
}
