import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../models/teacher.dart';
import '../models/teacher_document.dart';
import '../utils/image_processor.dart';

/// শিক্ষকের **ডকুমেন্ট** (ভোটার আইডি / ফরম) তোলার ক্যামেরা-স্ক্রিন।
///
/// ছবির স্ক্রিনের (`TeacherPhotoScreen`) চেয়ে ভিন্ন: কোনো ক্রপ নেই — কাগজের
/// ডকুমেন্টের **পুরো পেজ** ধরা হয় (ক্যামেরার দিকে ফোন ধরে দেওয়া উচিত)।
/// ফাইলটি অস্থায়ী `teacher_doc_*.jpg` নামে লেখা হয় ফেরত দেওয়া হয় — ডক-স্ক্রিন
/// তা কপি করে `DakhilaCamera/Teachers/…/<টাইপ>/` ফোল্ডারে রাখে।
class TeacherDocCameraScreen extends StatefulWidget {
  final TeacherInfo teacher;
  final TeacherDocType type;
  const TeacherDocCameraScreen({
    super.key,
    required this.teacher,
    required this.type,
  });

  @override
  State<TeacherDocCameraScreen> createState() =>
      _TeacherDocCameraScreenState();
}

class _TeacherDocCameraScreenState extends State<TeacherDocCameraScreen> {
  CameraController? _controller;
  List<CameraDescription>? _cameras;
  int _cameraIndex = 0;
  bool _init = false;
  bool _busy = false;
  String? _error;
  String? _previewPath;

  @override
  void initState() {
    super.initState();
    _setup();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _setup() async {
    setState(() {
      _error = null;
      _init = false;
    });
    await _controller?.dispose();
    _controller = null;
    try {
      _cameras = await availableCameras();
      if (!mounted) return;
      if (_cameras == null || _cameras!.isEmpty) {
        setState(() => _error = 'এই ফোনে ক্যামেরা পাওয়া যায়নি');
        return;
      }
      final back = _cameras!
          .indexWhere((c) => c.lensDirection == CameraLensDirection.back);
      await _initAt(back >= 0 ? back : 0);
    } catch (e) {
      debugPrint('TeacherDocCamera init: $e');
      if (mounted) {
        setState(() => _error = e is CameraException
            ? 'ক্যামেরা চালু করা যায়নি — অন্য অ্যাপে ক্যামেরা খোলা আছে কি না দেখুন।'
            : 'ক্যামেরা শুরু করা যায়নি: $e');
      }
    }
  }

  Future<void> _initAt(int index) async {
    // ডকুমেন্ট পড়তে উচ্চ-মানের ছবি লাগে — তাই high প্রিসেট
    final controller = CameraController(
      _cameras![index],
      ResolutionPreset.high,
      enableAudio: false,
    );
    _cameraIndex = index;
    _controller = controller;
    await controller.initialize();
    if (!mounted) {
      await controller.dispose();
      return;
    }
    setState(() => _init = true);
  }

  Future<void> _switchCamera() async {
    final cams = _cameras;
    if (cams == null || cams.length < 2 || _busy) return;
    setState(() => _busy = true);
    try {
      setState(() => _init = false);
      await _initAt((_cameraIndex + 1) % cams.length);
    } catch (e) {
      debugPrint('TeacherDocCamera switch: $e');
      if (mounted) setState(() => _error = 'ক্যামেরা বদলানো যায়নি: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleFlash() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    try {
      final on = c.value.flashMode == FlashMode.torch;
      await c.setFlashMode(on ? FlashMode.off : FlashMode.torch);
      if (mounted) setState(() {});
    } catch (_) {
      // কিছু ডিভাইসে ফ্ল্যাশ কাজ না-ও করতে পারে
    }
  }

  Future<void> _capture() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized || _busy) return;
    setState(() => _busy = true);
    try {
      final shot = await c.takePicture();
      // সার্ভারের ৫MB সীমা মাথায় রেখে লং-সাইড ১৬০০px-এ নামাই (ডকুমেন্টে
      // লেখা পড়ার মতো তীক্ষ্ণ থাকে, অথচ ছবি ছোট হয়)
      final out = await _shrinkForUpload(shot.path);
      if (!mounted) return;
      setState(() {
        _previewPath = out;
        _busy = false;
      });
    } catch (e) {
      debugPrint('TeacherDocCamera capture: $e');
      if (mounted) {
        setState(() => _busy = false);
        _error = 'ছবি তোলা যায়নি: $e';
      }
    }
  }

  /// ক্যামেরার ফাইলটি আপলোড-যোগ্য করে (সর্বোচ্চ ১৬০০px)। ব্যর্থ হলে
  /// মূল ফাইলটিই ফেরত দেয় (কোনো ডেটা নষ্ট হয় না)।
  Future<String> _shrinkForUpload(String src) async {
    try {
      final f = File(src);
      if (!await f.exists()) return src;
      final bytes = await f.readAsBytes();
      final out = await limitLongSideInIsolate(bytes, maxSide: 1600);
      if (out == null) return src;
      // কমপ্রেস-এর পরেও বড় হলে মূল ফাইল (স্ক্রিনে যা দেখা যাবে)
      if (out.lengthInBytes > 4 * 1024 * 1024) return src;
      final dir = await getTemporaryDirectory();
      final dest = File(
          '${dir.path}/teacher_doc_${DateTime.now().millisecondsSinceEpoch}.jpg');
      await dest.writeAsBytes(out, flush: true);
      try {
        await f.delete();
      } catch (_) {}
      return dest.path;
    } catch (e) {
      debugPrint('doc shrink failed: $e');
      return src;
    }
  }

  Future<void> _retake() async {
    final p = _previewPath;
    setState(() => _previewPath = null);
    if (p != null) {
      try {
        final f = File(p);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  Future<void> _use() async {
    final p = _previewPath;
    if (p == null) return;
    Navigator.of(context).pop(p);
  }
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('${widget.type.label} তোলুন'),
        actions: [
          IconButton(
            tooltip: 'ফ্ল্যাশ',
            icon: Icon(
              (_controller?.value.flashMode ?? FlashMode.off) == FlashMode.torch
                  ? Icons.flash_on
                  : Icons.flash_off,
            ),
            onPressed: _toggleFlash,
          ),
          if ((_cameras?.length ?? 0) > 1)
            IconButton(
              tooltip: 'সামনের/পেছনের',
              icon: const Icon(Icons.flip_camera_ios),
              onPressed: _busy ? null : _switchCamera,
            ),
        ],
      ),
      body: _previewPath != null ? _preview(_previewPath!) : _liveView(),
    );
  }

  Widget _liveView() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.no_photography,
                  color: Colors.white54, size: 48),
              const SizedBox(height: 12),
              Text(_error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _setup,
                icon: const Icon(Icons.refresh),
                label: const Text('আবার চেষ্টা'),
              ),
            ],
          ),
        ),
      );
    }
    final c = _controller;
    if (c == null || !_init) {
      return const Center(child: CircularProgressIndicator());
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: AspectRatio(
            aspectRatio: 1 / c.value.aspectRatio,
            child: CameraPreview(c),
          ),
        ),
        // ডকুমেন্টের জন্য পরামর্শ
        Positioned(
          top: 16,
          left: 16,
          right: 16,
          child: IgnorePointer(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'ডকুমেন্টটি ফ্রেমে আনুন · ছায়া ও আলো এড়িয়ে ছবি তুলুন',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 24,
          child: Center(
            child: GestureDetector(
              onTap: _busy ? null : _capture,
              child: Container(
                width: 74,
                height: 74,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 4),
                  color: Colors.white24,
                ),
                child: _busy
                    ? const Padding(
                        padding: EdgeInsets.all(22),
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _preview(String path) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.file(File(path), fit: BoxFit.contain),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
            color: Colors.black.withValues(alpha: 0.6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                OutlinedButton.icon(
                  onPressed: _retake,
                  icon: const Icon(Icons.refresh),
                  label: const Text('আবার তুলুন'),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white),
                ),
                FilledButton.icon(
                  onPressed: _use,
                  icon: const Icon(Icons.check),
                  label: const Text('এটাই ঠিক আছে'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
