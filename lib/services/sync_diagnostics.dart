import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';

import '../models/sync_models.dart';

/// "সব ঠিক করুন" ডায়াগনস্টিক — সিঙ্ক না হওয়ার কারণ ধাপে ধাপে বের করে এবং
/// প্রতিটির জন্য বোতামযোগ্য সমাধান দেয়।
class SyncDiagnostics {
  SyncDiagnostics._();

  /// ফোনের স্টোরেজে লেখা যায় কি না (অ্যাপ ফোল্ডারে ছোট ফাইল লিখে দেখে)।
  static Future<bool> storageWritable() async {
    try {
      final dir = await getExternalStorageDirectory() ??
          await getApplicationDocumentsDirectory();
      final probe = File('${dir.path}/.dakhila_write_test');
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
      return true;
    } catch (e) {
      debugPrint('স্টোরেজ পরীক্ষা: $e');
      return false;
    }
  }

  /// নেটওয়ার্ক-ব্যর্থতার বার্তা — কারণ অনুযায়ী, সাধারণ-সূত্রে নয়।
  ///
  /// মাপা (২০২৬-১১-০৪): ফোন ৪G+ওয়াইফাই দুইয়েই থাকলে `192.168.x` ঠিকানা
  /// মোবাইল ডেটা দিয়ে বের হয়ে যায় → TCP প্রোব ও `ping.php` দুটোই হ্যাং, অথচ
  /// Apache/IP/ফায়ারওয়াল সব ঠিক। আগে সেক্ষেত্রে "IP বদলে গেছে" দেখাত — ভুল।
  static String _networkDetail(
      {required bool onWifi, required bool onMobile, required String host}) {
    if (!onWifi) {
      return 'ফোন এই নেটওয়ার্কে নেই — PC-র সঙ্গে একই ওয়াইফাইয়ে আসুন';
    }
    if (onMobile) {
      return 'মোবাইল ডেটাও চালু আছে — LAN ঠিকানা ($host) মোবাইল ডেটা দিয়ে '
          'যায় না। মোবাইল ডেটা বন্ধ করে আবার চেষ্টা করুন।';
    }
    return 'সার্ভার-PC বন্ধ, IP বদলে গেছে, বা রাউটার ডিভাইস-থেকে-ডিভাইস ট্রাফিক '
        'আটকে রেখেছে (AP isolation)।';
  }

  /// পুরো ডায়াগনস্টিক চালায় (সব আলাদা আলাদা কাজ — একটি ব্যর্থ হলেও
  /// বাকিগুলো চলে, যাতে এক-ই ট্রুলেও অন্য সমস্যা লুকিয়ে না থাকে)।
  ///
  /// [ping]/[pingError] বাইরে থেকে দেওয়া হয় — `SyncService`-এর কাছেই টোকেনসহ
  /// `SyncApi` থাকে, তাই UI-কে নিজে নেটওয়ার্ক কল করতে হয় না।
  static Future<DiagReport> run({
    required String serverUrl,
    required bool loggedIn,
    required String email,
    required bool autoSync,
    required bool wifiOnly,
    required int pending,
    required int failed,
    required int total,
    required bool onWifi,
    required bool reachable,
    PingResult? ping,
    String? pingError,
    required bool storageOk,

    /// মোবাইল ডেটা-ইন্টারফেসেও ঠিকানা আছে? (Android-এ `rmnet*`) — LAN IP-তে
    /// ব্যর্থতার সবচেয়ে সাধারণ কারণ এটি, তাই বার্তায় সেটি আলাদা করে বলা হয়।
    bool onMobile = false,
  }) async {
    final checks = <DiagCheck>[];
    final passed = <DiagCheck>[];

    // ---- ১. সার্ভারের ঠিকানা দেওয়া আছে? ----
    if (serverUrl.trim().isEmpty) {
      checks.add(const DiagCheck(
        id: DiagId.serverUrl,
        status: DiagStatus.fail,
        label: 'সার্ভারের ঠিকানা',
        detail: 'কোনো ঠিকানা দেওয়া হয়নি',
        fix: SyncFix.editServer,
        fixLabel: 'ঠিকানা দিন',
      ));
    } else {
      passed.add(const DiagCheck(
        id: DiagId.serverUrl,
        status: DiagStatus.ok,
        label: 'সার্ভারের ঠিকানা',
        detail: 'সেট করা আছে',
      ));
    }

    // ---- ২. ফোন নেটওয়ার্কে আছে? ----
    if (onWifi) {
      passed.add(const DiagCheck(
        id: DiagId.network,
        status: DiagStatus.ok,
        label: 'ফোনের সংযোগ',
        detail: 'ওয়াইফাই আছে',
      ));
    } else {
      checks.add(const DiagCheck(
        id: DiagId.network,
        status: DiagStatus.warn,
        label: 'ফোনের সংযোগ',
        detail: 'ওয়াইফাই/ইন্টারনেট পাওয়া যাচ্ছে না',
      ));
    }

    // ---- ৩+৪. সার্ভারে পৌঁছানো (TCP) ও সাড়া (HTTP) -------------------------
    // ⚠️ আগে দুটোই `DiagId.serverPing` দিয়ে বসত, তাই **একটি নেটওয়ার্ক
    // ব্যর্থতাই "২ টি সমস্যা" দেখাত** (মাপা ২০২৬-১১-০৪: ফোনে TCP প্রোব ৪ সে.-এ
    // ফেল, `ping.php` ১২ সে.-এ TIMEOUT — অথচ ১১ মিনিট আগে ফোন একই ঠিকানায়
    // 200 পেয়েছিল, সার্ভার/Apache/IP সব ঠিক)। এখন চারটি অবস্থা আলাদা, আর
    // বার্তা কারণ অনুযায়ী ("IP বদলে গেছে" সবসময় সত্য নয়)।
    final pingFailed = pingError != null && pingError.isNotEmpty;
    final pingOk = ping != null;
    final host = Uri.tryParse(serverUrl)?.host ?? '';

    if (serverUrl.trim().isNotEmpty) {
      if (reachable) {
        passed.add(const DiagCheck(
          id: DiagId.serverPing,
          status: DiagStatus.ok,
          label: 'সার্ভারে পৌঁছানো',
          detail: 'সার্ভার-কম্পিউটার চালু আছে',
        ));
      } else if (pingOk) {
        // প্রোব ফল-নেগেটিভ: পোর্টে সোজা কানেক্ট আটকায় (ফায়ারওয়াল/অ্যান্টিভাইরাস),
        // কিন্তু HTTP সাড়া পাওয়া গেছে — অর্থাৎ কাজ চলছে। লাল করা ভুল।
        passed.add(const DiagCheck(
          id: DiagId.serverPing,
          status: DiagStatus.ok,
          label: 'সার্ভারে পৌঁছানো',
          detail: 'HTTP সাড়া পাওয়া গেছে (সোজা পোর্ট-প্রোব আটকেছে — সমস্যা নয়)',
        ));
      } else {
        checks.add(DiagCheck(
          id: DiagId.serverPing,
          status: DiagStatus.fail,
          label: 'সার্ভারে পৌঁছানো',
          detail: _networkDetail(onWifi: onWifi, onMobile: onMobile, host: host),
          fix: onWifi && !onMobile ? SyncFix.tryOtherServer : SyncFix.none,
          fixLabel: 'আগের ঠিকানা দেখুন',
        ));
      }

      // পোর্ট খোলা অথচ HTTP সাড়া নেই → এটি **সার্ভার-পক্ষের** ব্যর্থতা,
      // ফোনের নেটওয়ার্কের নয়; আলাদা আইডি, আলাদা পরামর্শ।
      if (reachable && pingFailed) {
        checks.add(DiagCheck(
          id: DiagId.serverHttp,
          status: DiagStatus.fail,
          label: 'সার্ভারের উত্তর',
          detail: '$pingError — পোর্ট খোলা আছে, কিন্তু Apache/PHP সাড়া দিচ্ছে না; '
              'সার্ভারে XAMPP-র Apache চালু কি না দেখুন।',
          fix: SyncFix.editServer,
          fixLabel: 'ঠিকানা দেখুন',
        ));
      }
    }

    if (ping != null) {
      if (!ping.dbOk) {
        checks.add(const DiagCheck(
          id: DiagId.serverDb,
          status: DiagStatus.fail,
          label: 'সার্ভারের ডাটাবেজ',
          detail: 'MySQL সংযোগ ব্যর্থ — সার্ভারে XAMPP/MySQL চালু করুন',
        ));
      } else {
        passed.add(DiagCheck(
          id: DiagId.serverDb,
          status: DiagStatus.ok,
          label: 'সার্ভারের ডাটাবেজ',
          detail: 'সচল (সার্ভারে ${ping.students} জন)',
        ));
      }
    }

    // ---- ৫. লগইন ----
    if (!loggedIn) {
      checks.add(DiagCheck(
        id: DiagId.login,
        status: DiagStatus.fail,
        label: 'লগইন',
        detail: email.isEmpty ? 'কোনো ইমেইল দেওয়া হয়নি' : '$email — লগইন করা নেই',
        fix: SyncFix.relogin,
        fixLabel: 'লগইন করুন',
      ));
    } else {
      passed.add(DiagCheck(
        id: DiagId.login,
        status: DiagStatus.ok,
        label: 'লগইন',
        detail: email.isEmpty ? 'সক্রিয়' : email,
      ));
    }

    // ---- ৬. "শুধু ওয়াইফাই" আপলোড আটকে রাখছে? ----
    if (wifiOnly && !onWifi && pending > 0) {
      checks.add(DiagCheck(
        id: DiagId.wifi,
        status: DiagStatus.warn,
        label: '"শুধু ওয়াইফাই" নিয়ম',
        detail: '$pending টি ছবি ওয়াইফাইর জন্য অপেক্ষা করছে',
        fix: SyncFix.disableWifiOnly,
        fixLabel: 'মোবাইল ডেটাতেও পাঠান',
      ));
    } else {
      passed.add(DiagCheck(
        id: DiagId.wifi,
        status: DiagStatus.ok,
        label: '"শুধু ওয়াইফাই" নিয়ম',
        detail: wifiOnly ? 'ওয়াইফাইতে সব ঠিক আছে' : 'সব সময় পাঠানো চালু',
      ));
    }

    // ---- ৭. স্বয়ংক্রিয় সিঙ্ক ----
    if (!autoSync) {
      checks.add(const DiagCheck(
        id: DiagId.autoSync,
        status: DiagStatus.warn,
        label: 'নিজে-নিজে সিঙ্ক',
        detail: 'বন্ধ — অ্যাপ খুললে সিঙ্ক হবে না',
        fix: SyncFix.enableAutoSync,
        fixLabel: 'চালু করুন',
      ));
    } else {
      passed.add(const DiagCheck(
        id: DiagId.autoSync,
        status: DiagStatus.ok,
        label: 'নিজে-নিজে সিঙ্ক',
        detail: 'চালু আছে',
      ));
    }

    // ---- ৮. ব্যর্থ ছবি আটকে আছে? ----
    if (failed > 0) {
      checks.add(DiagCheck(
        id: DiagId.pending,
        status: DiagStatus.warn,
        label: 'ব্যর্থ ছবি',
        detail: '$failed টি ছবি আগে ব্যর্থ হয়েছিল',
        fix: SyncFix.retryFailed,
        fixLabel: 'আবার চেষ্টা করুন',
      ));
    } else {
      passed.add(DiagCheck(
        id: DiagId.pending,
        status: DiagStatus.ok,
        label: 'ছবির অবস্থা',
        detail: total == 0
            ? 'এখনো কোনো ছবি নেই'
            : (pending > 0
                ? '$pending টি বাকি (স্বাভাবিক)'
                : 'সব $total টি ছবি সার্ভারে আছে'),
      ));
    }

    // ---- ৯. ফোনের স্টোরেজ লেখার উপযোগী? ----
    if (!storageOk) {
      checks.add(const DiagCheck(
        id: DiagId.storage,
        status: DiagStatus.fail,
        label: 'ফোনের স্টোরেজ',
        detail: 'অ্যাপের ফোল্ডারে লেখা যাচ্ছে না — ছবি সেভই হবে না',
      ));
    } else {
      passed.add(const DiagCheck(
        id: DiagId.storage,
        status: DiagStatus.ok,
        label: 'ফোনের স্টোরেজ',
        detail: 'লেখার অনুমতি আছে',
      ));
    }

    return DiagReport(checks: checks, passed: passed);
  }
}
