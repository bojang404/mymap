import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

/// Fullscreen pinch-to-zoom photo viewer with 1-tap Share (e.g. LINE).
class PhotoViewerDialog extends StatelessWidget {
  const PhotoViewerDialog({
    super.key,
    required this.photoPath,
    this.title,
  });

  final String photoPath;
  final String? title;

  static Future<void> show(
    BuildContext context, {
    required String photoPath,
    String? title,
  }) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (_) => PhotoViewerDialog(photoPath: photoPath, title: title),
    );
  }

  @override
  Widget build(BuildContext context) {
    final file = File(photoPath);
    return Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Stack(
          children: [
            Center(
              child: file.existsSync()
                  ? InteractiveViewer(
                      minScale: 1.0,
                      maxScale: 5.0,
                      child: Image.file(file, fit: BoxFit.contain),
                    )
                  : const Text('ไม่พบไฟล์รูปภาพ', style: TextStyle(color: Colors.white70)),
            ),
            Positioned(
              top: 8,
              left: 8,
              right: 8,
              child: Row(
                children: [
                  IconButton.filled(
                    style: IconButton.styleFrom(backgroundColor: Colors.black54),
                    color: Colors.white,
                    tooltip: 'ปิด',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                  const SizedBox(width: 8),
                  if (title != null && title!.trim().isNotEmpty)
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          title!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 13.5),
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  const SizedBox(width: 8),
                  if (file.existsSync())
                    IconButton.filled(
                      style: IconButton.styleFrom(backgroundColor: Colors.black54),
                      color: Colors.white,
                      tooltip: 'แชร์รูปภาพ',
                      onPressed: () => SharePlus.instance.share(
                        ShareParams(
                          files: [XFile(photoPath)],
                          text: title ?? 'รูปถ่ายหน้าบ้าน MyMap',
                        ),
                      ),
                      icon: const Icon(Icons.share_outlined),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
