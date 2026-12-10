/// UUID (v4) — অফলাইন-কিউর ডুপ্লিকেট-আটক (`client_uuid`)।
library;

import 'dart:math';

final Random _rng = Random.secure();

/// RFC-4122 v4 UUID — সার্ভার `acc_entries.client_uuid` ঠিক এই আকার নেয়।
String newUuid() {
  final rnd = List<int>.generate(16, (_) => _rng.nextInt(256));
  rnd[6] = (rnd[6] & 0x0f) | 0x40;
  rnd[8] = (rnd[8] & 0x3f) | 0x80;
  final h = rnd.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}'
      '-${h.substring(16, 20)}-${h.substring(20)}';
}
