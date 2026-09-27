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

    // ---- ৩. সার্ভারে পৌঁছানো যায়? (ঠিকানা না থাকলে বাদ) ----
    if (serverUrl.trim().isNotEmpty) {
      if (reachable) {
        passed.add(const DiagCheck(
          id: DiagId.serverPing,
          status: DiagStatus.ok,
          label: 'সার্ভারে পৌঁছানো',
          detail: 'সার্ভার চালু আছে',
        ));
      } else {
        checks.add(const DiagCheck(
          id: DiagId.serverPing,
          status: DiagStatus.fail,
          label: 'সার্ভারে পৌঁছানো',
          detail: 'সার্ভার-কম্পিউটার বন্ধ, বা IP বদলে গেছে',
          fix: SyncFix.tryOtherServer,
          fixLabel: 'আগের ঠিকানা দেখুন',
        ));
      }
    }

    // ---- ৪. সার্ভারের API ও ডাটাবেজ ----
    if (pingError != null && pingError.isNotEmpty) {
      checks.add(DiagCheck(
        id: DiagId.serverPing,
        status: DiagStatus.fail,
        label: 'সার্ভারের উত্তর',
        detail: pingError,
        fix: SyncFix.editServer,
        fixLabel: 'ঠিকানা দেখুন',
      ));
    } else if (ping != null) {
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
