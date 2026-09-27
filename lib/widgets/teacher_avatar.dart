import 'dart:io';

import 'package:flutter/material.dart';

import '../models/teacher.dart';

/// শিক্ষকের ছবি-অ্যাভাটার — ফাইলে ছবি থাকলে সেটি, না থাকলে প্রাথমিক
/// অক্ষর (আলপাত)। ক্যামেরায় তোলা ছবি ও সার্ভার থেকে নামানো ছবি দুটোই
/// একইভাবে দেখায়; ছবি না থাকলে সার্ভারের ছবি আছে বলে ছোট্ট নীল বিন্দু দেখায়
/// (ডাউনলোড বাটন খুঁজে পাওয়া সহজ হয়)।
class TeacherAvatar extends StatelessWidget {
  final TeacherInfo teacher;
  final double radius;
  const TeacherAvatar(this.teacher, {super.key, this.radius = 20});

  @override
  Widget build(BuildContext context) {
    final path = teacher.photoPath;
    final hasCloud = teacher.needsPhotoDownload;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        CircleAvatar(
          radius: radius,
          backgroundColor: const Color(0xFFE0F2F1),
          foregroundImage:
              (path == null || path.isEmpty) ? null : FileImage(File(path)),
          child: _fallback(),
        ),
        if (hasCloud)
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: radius * 0.55,
              height: radius * 0.55,
              decoration: BoxDecoration(
                color: Colors.blue,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 1.5),
              ),
            ),
          ),
      ],
    );
  }

  Widget _fallback() {
    final initial = teacher.displayName.trim();
    return initial.isEmpty
        ? const Icon(Icons.school, color: Colors.teal, size: 20)
        : Text(
            initial.characters.first,
            style: TextStyle(
              color: Colors.teal,
              fontWeight: FontWeight.bold,
              fontSize: radius * 0.8,
            ),
          );
  }
}
