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

  /// Formats watermark text containing ONLY Date (Thai Buddhist Era), GPS Coordinates,
  /// and House Number — intentionally omitting time as requested.
  static List<String> formatWatermarkLines({
    required String houseNo,
    String moo = '',
    String subdistrict = '',
    double? lat,
    double? lng,
    DateTime? date,
  }) {
    final dt = (date ?? DateTime.now()).toLocal();
    final dd = dt.day.toString().padLeft(2, '0');
    final mm = dt.month.toString().padLeft(2, '0');
    final yyyy = dt.year + 543;
    final dateStr = 'วันที่ $dd/$mm/$yyyy';

    final houseParts = <String>[
      if (houseNo.trim().isNotEmpty) 'บ้านเลขที่ ${houseNo.trim()}',
      if (moo.trim().isNotEmpty) 'ม.${moo.trim()}',
      if (subdistrict.trim().isNotEmpty) 'ต.${subdistrict.trim()}',
    ];
    final line1 = houseParts.isEmpty ? 'MyMap พิกัดลงพื้นที่' : houseParts.join(' ');
    final coordStr = (lat != null && lng != null)
        ? 'พิกัด ${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}'
        : '';
    final line2 = coordStr.isEmpty ? dateStr : '$dateStr  •  $coordStr';
    return [line1, line2];
  }

  Future<bool> stampWatermark(String imagePath, List<String> lines) async {
    if (imagePath.isEmpty || lines.isEmpty) return false;
    try {
      final ok = await channel.invokeMethod<bool>('stampWatermark', {
        'path': imagePath,
        'lines': lines,
      });
      return ok == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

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
    try {
      final picked = await FilePicker.pickFile(type: FileType.image);
      final srcPath = picked?.path;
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
    } catch (_) {
      return null;
    }
  }
}
