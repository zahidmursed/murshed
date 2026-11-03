import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

/// F1 (HTTPS/`wss://`): এই PC-র LAN সার্টিফিকেটের **CA অ্যাপের অ্যাসেটে পিন**।
///
/// কেন দরকার: Dart-র `HttpClient`/`WebSocket` Android-এ **অ্যান্ড্রয়েডের ট্রাস্ট-
/// স্টোর ব্যবহার করে না** (network_security_config উপেক্ষা) — নিজের BoringSSL
/// রুট-লিস্টই চলে। তাই self-signed LAN সার্টিফিকেট সাধারণত গ্রহণ হয় না।
/// সমাধান হিসেবে "সব সার্টিফিকেট গ্রহণ" (`badCertificateCallback`) রাখিনি —
/// সেটি F1-র পুরো উদ্দেশ্য (LAN MITM প্রতিরোধ) নষ্ট করে।
///
/// এই ফাইল শুধু CA-র **পাবলিক** অংশ পিন করে (`assets/certs/…`); প্রাইভেট কী
/// কখনো অ্যাপে/গিটে যায় না — `tool/enable-wss.ps1` সেটি Apache-র নিজস্ব
/// `conf/ssl.key/`-এ বসায়।
///
/// ব্যর্থ হলে (অ্যাসেট নেই/পড়া যায়নি) ক্যাশ `null` থাকে → অ্যাপ ঠিক আগের
/// ডিফল্ট রুট-স্টোর ব্যবহার করে, অর্থাৎ **পুরোনো http/`ws://:8090` ফ্লো ভাঙে না**।
class LanTls {
  LanTls._();

  static const String caAsset = 'assets/certs/dakhila-lan-ca.crt';

  static SecurityContext? _context;
  static bool _attempted = false;

  /// অ্যাসেট থেকে CA পিন করা `SecurityContext` (ডিফল্ট রুটও থাকে, তাই পাবলিক
  /// https সার্ভারও চলবে)। একবারই লোড হয়; ব্যর্থ হলে `null`।
  static SecurityContext? get context => _context;

  static Future<SecurityContext?> load() async {
    if (_attempted) return _context;
    _attempted = true;
    try {
      final pem = await rootBundle.loadString(caAsset);
      final ctx = SecurityContext(withTrustedRoots: true);
      ctx.setTrustedCertificatesBytes(Uint8List.fromList(utf8.encode(pem)));
      _context = ctx;
      debugPrint('LanTls: LAN CA পিন হয়েছে (${pem.split('BEGIN').length - 1} ব্লক)');
    } catch (e) {
      _context = null; // টেস্ট-VM/ডেস্কটপে অ্যাসেট না-ও থাকতে পারে — চুপ করে ফলব্যাক
      debugPrint('LanTls: CA অ্যাসেট পড়া যায়নি ($e) — ডিফল্ট রুট-স্টোরই চলবে');
    }
    return _context;
  }

  /// `main()`-এ `runApp`-এর আগে ডাকা হয় (অ্যাপ প্রথম ফ্রেমেই https লাগালেও
  /// অ্যাভেইলেবল থাকে)। ব্যর্থতা অ-গুরুত্বপূর্ণ।
  static Future<void> warmUp() async => load();
}
