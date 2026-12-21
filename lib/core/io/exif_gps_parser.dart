import 'dart:typed_data';

/// Pure-Dart JPEG EXIF GPS coordinate extractor (zero external plugins).
/// Parses the `APP1` (`Exif\0\0`) TIFF header (both little-endian `II` and
/// big-endian `MM`), locates GPS IFD (`0x8825`), and converts DMS rationals
/// into signed WGS84 decimal `(lat, lng)`.
class ExifGpsParser {
  ExifGpsParser._();

  static ({double lat, double lng})? extractFromBytes(Uint8List bytes) {
    if (bytes.length < 12 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
      return null;
    }

    var offset = 2;
    while (offset + 4 <= bytes.length) {
      if (bytes[offset] != 0xFF) break;
      final marker = bytes[offset + 1];
      // Start of Scan (0xDA) or End of Image (0xD9) -> stop scanning headers
      if (marker == 0xDA || marker == 0xD9) break;
      final segLen = (bytes[offset + 2] << 8) | bytes[offset + 3];
      if (segLen < 2 || offset + 2 + segLen > bytes.length) break;

      if (marker == 0xE1 && segLen > 8) {
        final segStart = offset + 4;
        // Check "Exif\0\0"
        if (bytes[segStart] == 0x45 &&
            bytes[segStart + 1] == 0x78 &&
            bytes[segStart + 2] == 0x69 &&
            bytes[segStart + 3] == 0x66 &&
            bytes[segStart + 4] == 0x00 &&
            bytes[segStart + 5] == 0x00) {
          final tiffStart = segStart + 6;
          final tiffLen = segLen - 8;
          return _parseTiffForGps(bytes, tiffStart, tiffLen);
        }
      }
      offset += 2 + segLen;
    }
    return null;
  }

  static ({double lat, double lng})? _parseTiffForGps(
    Uint8List bytes,
    int tiffStart,
    int tiffLen,
  ) {
    if (tiffLen < 8 || tiffStart + tiffLen > bytes.length) return null;
    final view = ByteData.sublistView(bytes, tiffStart, tiffStart + tiffLen);

    final Endian endian;
    if (view.getUint8(0) == 0x49 && view.getUint8(1) == 0x49) {
      endian = Endian.little; // 'II'
    } else if (view.getUint8(0) == 0x4D && view.getUint8(1) == 0x4D) {
      endian = Endian.big; // 'MM'
    } else {
      return null;
    }

    if (view.getUint16(2, endian) != 0x002A) return null;
    final ifd0Offset = view.getUint32(4, endian);
    if (ifd0Offset + 2 > tiffLen) return null;

    final entryCount = view.getUint16(ifd0Offset, endian);
    int? gpsIfdOffset;
    for (var i = 0; i < entryCount; i++) {
      final pos = ifd0Offset + 2 + i * 12;
      if (pos + 12 > tiffLen) break;
      final tag = view.getUint16(pos, endian);
      if (tag == 0x8825) {
        gpsIfdOffset = view.getUint32(pos + 8, endian);
        break;
      }
    }
    if (gpsIfdOffset == null || gpsIfdOffset + 2 > tiffLen) return null;

    final gpsCount = view.getUint16(gpsIfdOffset, endian);
    String? latRef;
    String? lngRef;
    List<double>? latDms;
    List<double>? lngDms;

    for (var i = 0; i < gpsCount; i++) {
      final pos = gpsIfdOffset + 2 + i * 12;
      if (pos + 12 > tiffLen) break;
      final tag = view.getUint16(pos, endian);
      final type = view.getUint16(pos + 2, endian);
      final count = view.getUint32(pos + 4, endian);

      if ((tag == 1 || tag == 3) && type == 2 && count >= 1) {
        final ch = String.fromCharCode(view.getUint8(pos + 8)).toUpperCase();
        if (tag == 1) latRef = ch;
        if (tag == 3) lngRef = ch;
      } else if ((tag == 2 || tag == 4) && type == 5 && count >= 3) {
        final valOffset = view.getUint32(pos + 8, endian);
        if (valOffset + 24 <= tiffLen) {
          final dms = <double>[];
          for (var j = 0; j < 3; j++) {
            final numVal = view.getUint32(valOffset + j * 8, endian);
            final denVal = view.getUint32(valOffset + j * 8 + 4, endian);
            dms.add(denVal == 0 ? 0.0 : numVal / denVal);
          }
          if (tag == 2) latDms = dms;
          if (tag == 4) lngDms = dms;
        }
      }
    }

    if (latDms == null || lngDms == null) return null;
    var lat = latDms[0] + latDms[1] / 60.0 + latDms[2] / 3600.0;
    var lng = lngDms[0] + lngDms[1] / 60.0 + lngDms[2] / 3600.0;
    if (latRef == 'S') lat = -lat;
    if (lngRef == 'W') lng = -lng;
    if (lat == 0.0 && lng == 0.0) return null;
    if (lat.abs() > 90.0 || lng.abs() > 180.0) return null;
    return (lat: lat, lng: lng);
  }
}
