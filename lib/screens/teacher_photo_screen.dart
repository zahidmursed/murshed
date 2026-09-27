import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../models/teacher.dart';
import '../utils/image_processor.dart';

/// শিক্ষকের ছবি তোলার ক্যামেরা-স্ক্রিন (শিক্ষক-তালিকা থেকে খোলা)।
///
/// ছাত্রের `CameraScreen`-এর চেয়ে সরল: সিরিয়াল-মোড/পাসপোর্ট-মোড/ডক-স্লট নেই —
/// শুধু front/back, ফ্ল্যাশ, শট, প্রিভিউ, সেব। ছবি ৫১২px-এ নামিয়ে (অ্যাভাটার
/// + সার্ভার আপলোডের জন্য যথেষ্ট) ফাইলে লিখে সেই পথ ফেরত দেয়।
class TeacherPhotoScreen extends StatefulWidget {
  final TeacherInfo teacher;
  const TeacherPhotoScreen({super.key, required this.teacher});

  @override
  State<TeacherPhotoScreen> createState() => _TeacherPhotoScreenState();
}

class _TeacherPhotoScreenState extends State<TeacherPhotoScreen> {
  CameraController? _controller;
  List<CameraDescription>? _cameras;
  int _cameraIndex = 0;
  bool _init = false;
  bool _busy = false;
  String? _error;
  String? _previewPath; // শট নেওয়ার পর প্রিভিউ-ফাইল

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
      // পিছনের ক্যামেরা আগে (পরিচয়-ছবির জন্য সাধারণত বাইরের ক্যামেরা)
      final back = _cameras!.indexWhere(
          (c) => c.lensDirection == CameraLensDirection.back);
      await _initAt(back >= 0 ? back : 0);
    } catch (e) {
      debugPrint('TeacherPhoto camera init: $e');
      if (mounted) {
        setState(() => _error = e is CameraException
            ? 'ক্যামেরা চালু করা যায়নি — অন্য অ্যাপে ক্যামেরা খোলা আছে কি না দেখুন।'
            : 'ক্যামেরা শুরু করা যায়নি: $e');
      }
    }
  }

  Future<void> _initAt(int index) async {
    final controller = CameraController(
      _cameras![index],
      ResolutionPreset.medium,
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
      debugPrint('TeacherPhoto switch: $e');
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
      final bytes = await File(shot.path).readAsBytes();
      // ছোট করা (অ্যাভাটার + আপলোড — পূর্ণ-সাইজ এখানে দরকার নেই)
      final small = await resizeImageInIsolate(bytes, maxSide: 512) ?? bytes;
      final dir = await getTemporaryDirectory();
      final tmpDir =
          Directory('${dir.path}/DakhilaCamera/teacher_photo');
      if (!await tmpDir.exists()) await tmpDir.create(recursive: true);
      final out =
          File('${tmpDir.path}/t_${DateTime.now().millisecondsSinceEpoch}.jpg');
      await out.writeAsBytes(small, flush: true);
      try {
        await File(shot.path).delete(); // ক্যামেরার অস্থায়ী ফাইল মুছে ফেলা
      } catch (_) {}
      if (mounted) setState(() => _previewPath = out.path);
    } catch (e) {
      debugPrint('TeacherPhoto capture: $e');
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('ছবি তোলা যায়নি: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.teacher;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text('ছবি: ${t.displayName}',
            style: const TextStyle(fontSize: 16)),
        backgroundColor: Colors.teal,
        actions: [
          if (_previewPath == null && _init) ...[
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
              ),
            ),
          ),
        ),
        if (_busy) const Center(child: CircularProgressIndicator()),
      ],
    );
  }

  Widget _preview(String path) {
    return Column(
      children: [
        Expanded(
          child: Center(
            child: InteractiveViewer(
              maxScale: 4,
              child: Image.file(File(path), fit: BoxFit.contain),
            ),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54)),
                  icon: const Icon(Icons.refresh),
                  label: const Text('আবার তোলুন'),
                  onPressed: () {
                    File(path).delete().then((_) {});
                    setState(() => _previewPath = null);
                  },
                ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: Colors.teal,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 14)),
                  icon: const Icon(Icons.check),
                  label: const Text('সেব করুন'),
                  onPressed: () => Navigator.of(context).pop(path),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
