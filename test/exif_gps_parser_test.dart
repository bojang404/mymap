import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/io/exif_gps_parser.dart';

Uint8List _buildSyntheticExifJpeg({
  required Endian endian,
  required String latRef,
  required List<(int num, int den)> latDms,
  required String lngRef,
  required List<(int num, int den)> lngDms,
}) {
  // Build TIFF payload:
  // 0..7: TIFF header
  // 8..25: IFD0 (1 entry: tag 0x8825 -> offset 26)
  // 26..79: GPS IFD (4 entries: tags 1, 2, 3, 4; values at 80 and 104)
  // 80..127: lat rationals (24 bytes) + lng rationals (24 bytes)
  const tiffLen = 128;
  final tiff = ByteData(tiffLen);
  if (endian == Endian.little) {
    tiff.setUint8(0, 0x49); // 'I'
    tiff.setUint8(1, 0x49); // 'I'
  } else {
    tiff.setUint8(0, 0x4D); // 'M'
    tiff.setUint8(1, 0x4D); // 'M'
  }
  tiff.setUint16(2, 0x002A, endian);
  tiff.setUint32(4, 8, endian); // IFD0 offset

  // IFD0 at 8
  tiff.setUint16(8, 1, endian);
  tiff.setUint16(10, 0x8825, endian); // GPS IFD tag
  tiff.setUint16(12, 4, endian); // LONG
  tiff.setUint32(14, 1, endian);
  tiff.setUint32(18, 26, endian); // GPS IFD offset
  tiff.setUint32(22, 0, endian); // next IFD

  // GPS IFD at 26 (4 entries)
  tiff.setUint16(26, 4, endian);
  // Entry 0: GPSLatitudeRef (tag 1, ASCII=2, count 2)
  tiff.setUint16(28, 1, endian);
  tiff.setUint16(30, 2, endian);
  tiff.setUint32(32, 2, endian);
  tiff.setUint8(36, latRef.codeUnitAt(0));
  // Entry 1: GPSLatitude (tag 2, RATIONAL=5, count 3 -> offset 80)
  tiff.setUint16(40, 2, endian);
  tiff.setUint16(42, 5, endian);
  tiff.setUint32(44, 3, endian);
  tiff.setUint32(48, 80, endian);
  // Entry 2: GPSLongitudeRef (tag 3, ASCII=2, count 2)
  tiff.setUint16(52, 3, endian);
  tiff.setUint16(54, 2, endian);
  tiff.setUint32(56, 2, endian);
  tiff.setUint8(60, lngRef.codeUnitAt(0));
  // Entry 3: GPSLongitude (tag 4, RATIONAL=5, count 3 -> offset 104)
  tiff.setUint16(64, 4, endian);
  tiff.setUint16(66, 5, endian);
  tiff.setUint32(68, 3, endian);
  tiff.setUint32(72, 104, endian);

  for (var i = 0; i < 3; i++) {
    tiff.setUint32(80 + i * 8, latDms[i].$1, endian);
    tiff.setUint32(80 + i * 8 + 4, latDms[i].$2, endian);
    tiff.setUint32(104 + i * 8, lngDms[i].$1, endian);
    tiff.setUint32(104 + i * 8 + 4, lngDms[i].$2, endian);
  }

  final segLen = 2 + 6 + tiffLen;
  final out = BytesBuilder()
    ..add([0xFF, 0xD8]) // SOI
    ..add([0xFF, 0xE1, (segLen >> 8) & 0xFF, segLen & 0xFF]) // APP1
    ..add([0x45, 0x78, 0x69, 0x66, 0x00, 0x00]) // Exif\0\0
    ..add(tiff.buffer.asUint8List())
    ..add([0xFF, 0xD9]); // EOI
  return out.toBytes();
}

void main() {
  test('extracts Khon Kaen GPS from both little-endian and big-endian EXIF JPEG', () {
    for (final endian in [Endian.little, Endian.big]) {
      final jpeg = _buildSyntheticExifJpeg(
        endian: endian,
        latRef: 'N',
        latDms: [(15, 1), (49, 1), (12, 100)], // 15.8167
        lngRef: 'E',
        lngDms: [(102, 1), (35, 1), (5604, 100)], // 102.5989
      );
      final gps = ExifGpsParser.extractFromBytes(jpeg);
      expect(gps, isNotNull);
      expect(gps!.lat, closeTo(15.8167, 1e-4));
      expect(gps.lng, closeTo(102.5989, 1e-4));
    }
  });

  test('returns null for non-JPEG or photo without EXIF GPS', () {
    expect(ExifGpsParser.extractFromBytes(Uint8List.fromList([1, 2, 3, 4])), isNull);
    expect(ExifGpsParser.extractFromBytes(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9])), isNull);
  });
}
