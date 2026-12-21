import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'exif_gps_parser.dart';

class PickedPhotoResult {
  const PickedPhotoResult({
    required this.savedPath,
    this.lat,
    this.lng,
  });

  final String savedPath;
  final double? lat;
  final double? lng;

  bool get hasGps => lat != null && lng != null;
}

/// Handles native camera capture (compressed JPEG) and gallery photo picking
/// with automatic pure-Dart EXIF GPS extraction.
class CameraPhotoService {
  const CameraPhotoService();

  static const MethodChannel channel = MethodChannel('org.phnc.mymap/camera');

  Future<PickedPhotoResult?> takePhoto() async {
    try {
      final path = await channel.invokeMethod<String>('takePhoto');
      if (path == null || path.isEmpty) return null;
      final file = File(path);
      if (!await file.exists()) return null;
      final gps = ExifGpsParser.extractFromBytes(await file.readAsBytes());
      return PickedPhotoResult(
        savedPath: path,
        lat: gps?.lat,
        lng: gps?.lng,
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<PickedPhotoResult?> pickPhotoFromGallery() async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.image);
    final srcPath = picked?.files.single.path;
    if (srcPath == null || srcPath.isEmpty) return null;

    final srcFile = File(srcPath);
    if (!await srcFile.exists()) return null;
    final bytes = await srcFile.readAsBytes();
    final gps = ExifGpsParser.extractFromBytes(bytes);

    final docs = await getApplicationDocumentsDirectory();
    final photoDir = Directory(p.join(docs.path, 'pin_photos'));
    if (!await photoDir.exists()) {
      await photoDir.create(recursive: true);
    }
    final ext = p.extension(srcPath).isEmpty ? '.jpg' : p.extension(srcPath);
    final destPath = p.join(photoDir.path, 'pin_${DateTime.now().millisecondsSinceEpoch}$ext');
    await File(destPath).writeAsBytes(bytes, flush: true);

    return PickedPhotoResult(
      savedPath: destPath,
      lat: gps?.lat,
      lng: gps?.lng,
    );
  }
}
