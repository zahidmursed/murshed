/// **কাজ-নিয়ন্ত্রক (S6)** — দীর্ঘ কাজের প্রগ্রেস ও "বাতিল" এক জায়গায়।
///
/// ক্যানসেলের নিরাপত্তা-নিয়ম (আপডেট-সেফটি চুক্তির অংশ):
/// * **লেখা শুরু হওয়ার আগে** ক্যানসেল — লুপ/পার্স/প্রস্তুতির ধাপে `checkpoint()`।
/// * একবার ট্রানজ্যাকশন শুরু হলে (`committing()`) ক্যানসেল আর কাজ করে না —
///   UI তখন "এটি শেষ হতে দিন" দেখায়, কারণ আধা-লেখা কখনোই কাম্য নয়।
/// * ক্যানসেল হলে `TaskCancelled` ছোঁড়া হয়, আর কলার যা হয়েছে তা গুনে জানায়।
library;

import 'package:flutter/foundation.dart';

/// ব্যবহারকারী "বাতিল" চেপেছেন — লুপ থেকে বেরোনোর সংকেত।
class TaskCancelled implements Exception {
  const TaskCancelled();

  @override
  String toString() => 'TaskCancelled';
}

/// কাজের অবস্থা।
enum TaskState {
  /// এখনো শুরু হয়নি।
  idle,

  /// চলছে — এখন বাতিল করা যাবে।
  running,

  /// ডেটা লেখা শুরু (ট্রানজ্যাকশন) — বাতিল আর নয়।
  committing,

  /// সফলভাবে শেষ।
  done,

  /// ব্যবহারকারী বাতিল করেছেন।
  cancelled,

  /// ত্রুটিতে থেমেছে।
  failed,
}

class TaskController extends ChangeNotifier {
  TaskController({String label = ''}) : _label = label;

  String _label;
  int _done = 0;
  int _total = 0;
  TaskState _state = TaskState.idle;
  bool _cancelRequested = false;
  String? _message;

  String get label => _label;
  int get done => _done;
  int get total => _total;
  TaskState get state => _state;
  String? get message => _message;

  /// বাতিল চাওয়া হয়েছে কি না।
  bool get cancelRequested => _cancelRequested;

  /// কাজ চলছে (বাতিল করা যাবে)।
  bool get isRunning => _state == TaskState.running;

  /// ডেটা-লেখার ধাপ (বাতিল করা যাবে না)।
  bool get isCommitting => _state == TaskState.committing;

  /// কাজ চলছে কি না (running বা committing)।
  bool get isBusy => isRunning || isCommitting;

  /// শেষ হয়েছে (সফল/বাতিল/ব্যর্থ)।
  bool get isFinished => !isBusy && _state != TaskState.idle;

  /// ০–১ প্রগ্রেস (অজানা মোট হলে null = indeterminate)।
  double? get fraction => _total > 0 ? (_done / _total).clamp(0.0, 1.0) : null;

  /// "১২/৩৪" ধরনের কাউন্টার (মোট অজানা হলে খালি)।
  String get counter => _total > 0 ? '$_done/$_total' : '';

  /// কাজ শুরু (আগের বাতিল-অনুরোধ মুছে যায়)।
  void start({String? label, int total = 0}) {
    if (label != null) _label = label;
    _done = 0;
    _total = total;
    _cancelRequested = false;
    _message = null;
    _state = TaskState.running;
    notifyListeners();
  }

  /// নির্দিষ্ট অগ্রগতি।
  void progress(int done, {int? total}) {
    _done = done;
    if (total != null) _total = total;
    if (_state == TaskState.idle) _state = TaskState.running;
    notifyListeners();
  }

  /// একটি ধাপ এগোল (done +1)।
  void tick({int? total}) => progress(_done + 1, total: total);

  /// মোট ধাপ জানা গেল (পরে নির্ধারিত হলে)।
  void setTotal(int total) {
    _total = total;
    notifyListeners();
  }

  /// ডেটা-লেখা (ট্রানজ্যাকশন) শুরু — এর পরে আর বাতিল নয়।
  void committing({String? label}) {
    if (label != null) _label = label;
    _state = TaskState.committing;
    notifyListeners();
  }

  /// সফল শেষ।
  void finish({String? message}) {
    _state = TaskState.done;
    if (message != null) _message = message;
    notifyListeners();
  }

  /// বাতিল হয়ে শেষ (`done` = কতটা হয়েছিল)।
  void cancelled([String? message]) {
    _state = TaskState.cancelled;
    if (message != null) _message = message;
    notifyListeners();
  }

  /// ত্রুটিতে শেষ।
  void fail([String? message]) {
    _state = TaskState.failed;
    if (message != null) _message = message;
    notifyListeners();
  }

  /// "বাতিল" চাপা পড়ল। ⚠️ ডেটা-লেখার ধাপে (`committing`) কাজ করে না —
  /// কারণ আধা-লেখা ডেটা কখনোই কাম্য নয়।
  void cancel() {
    if (_state != TaskState.running) return;
    _cancelRequested = true;
    notifyListeners();
  }

  /// প্রতিটি লুপ/ধাপের শুরুতে ডাকুন — বাতিল চাওয়া হলে থেমে যায়।
  void checkpoint() {
    if (_cancelRequested) throw const TaskCancelled();
  }
}
