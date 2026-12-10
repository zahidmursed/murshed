import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/student_provider.dart';

/// AppBar-এর শিরোনাম: প্রতিষ্ঠানের লোগো (থাকলে) + নাম।
///
/// হোম ও শিক্ষার্থী-তালিকা—দুই পেজেই একই চেহারা রাখতে এক জায়গায় রাখা।
class InstitutionAppBarTitle extends StatelessWidget {
  const InstitutionAppBarTitle({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<StudentProvider>(
      builder: (_, p, __) {
        final logo = p.institutionLogoPath;
        final hasLogo = logo != null && File(logo).existsSync();
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasLogo) ...[
              Image.file(File(logo),
                  width: 30, height: 30, fit: BoxFit.contain),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                p.institutionName.isEmpty
                    ? 'Jamiatussunnah Apps'
                    : p.institutionName,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );
      },
    );
  }
}
