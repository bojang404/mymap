import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../db/app_database.dart';

class QrPinPayloadItem {
  const QrPinPayloadItem({
    required this.houseNo,
    required this.moo,
    required this.roadOrSoi,
    required this.subdistrict,
    required this.district,
    required this.province,
    required this.lat,
    required this.lng,
    required this.visitStatus,
    required this.note,
    required this.assignee,
  });

  final String houseNo;
  final String moo;
  final String roadOrSoi;
  final String subdistrict;
  final String district;
  final String province;
  final double lat;
  final double lng;
  final String visitStatus;
  final String note;
  final String assignee;
}

/// Compact offline QR codec (`MYMAP1:<base64url(gzip(json))>`) for sharing
/// 1 to 10 house pins peer-to-peer without any internet connection.
class QrPinCodec {
  QrPinCodec._();

  static const String prefix = 'MYMAP1:';
  static const _uuid = Uuid();

  static bool isMyMapQrPayload(String raw) => raw.trim().startsWith(prefix);

  /// Encodes up to 10 [HousePin] records into a compact QR-friendly string.
  static String encodePins(List<HousePin> pins) {
    final compact = pins.take(10).map((p) {
      return <String, dynamic>{
        'h': p.houseNo,
        if (p.moo.isNotEmpty) 'm': p.moo,
        if (p.roadOrSoi.isNotEmpty) 'r': p.roadOrSoi,
        if (p.subdistrict.isNotEmpty) 's': p.subdistrict,
        if (p.district.isNotEmpty) 'd': p.district,
        if (p.province.isNotEmpty && p.province != 'ขอนแก่น') 'p': p.province,
        'a': double.parse(p.lat.toStringAsFixed(6)),
        'o': double.parse(p.lng.toStringAsFixed(6)),
        if (p.visitStatus != 'PENDING_VISIT') 'v': p.visitStatus,
        if (p.note.isNotEmpty) 'n': p.note.length > 80 ? p.note.substring(0, 80) : p.note,
        if (p.assignee.isNotEmpty) 'u': p.assignee,
      };
    }).toList();

    final jsonBytes = utf8.encode(jsonEncode(compact));
    final compressed = gzip.encode(jsonBytes);
    return '$prefix${base64Url.encode(compressed)}';
  }

  /// Decodes a `MYMAP1:...` QR payload back into [QrPinPayloadItem] records.
  static List<QrPinPayloadItem> decodePins(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith(prefix)) return const [];
    try {
      final b64 = trimmed.substring(prefix.length).trim();
      final compressed = base64Url.decode(base64Url.normalize(b64));
      final jsonBytes = gzip.decode(compressed);
      final decoded = jsonDecode(utf8.decode(jsonBytes));
      if (decoded is! List) return const [];

      final out = <QrPinPayloadItem>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final lat = (item['a'] as num?)?.toDouble();
        final lng = (item['o'] as num?)?.toDouble();
        if (lat == null || lng == null || lat.abs() > 90 || lng.abs() > 180) continue;
        out.add(
          QrPinPayloadItem(
            houseNo: (item['h'] ?? '').toString().trim().isEmpty
                ? 'ไม่ระบุ'
                : item['h'].toString().trim(),
            moo: (item['m'] ?? '').toString().trim(),
            roadOrSoi: (item['r'] ?? '').toString().trim(),
            subdistrict: (item['s'] ?? '').toString().trim(),
            district: (item['d'] ?? '').toString().trim(),
            province: (item['p'] ?? 'ขอนแก่น').toString().trim(),
            lat: lat,
            lng: lng,
            visitStatus: (item['v'] ?? 'PENDING_VISIT').toString().trim(),
            note: (item['n'] ?? '').toString().trim(),
            assignee: (item['u'] ?? '').toString().trim(),
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Imports decoded QR items directly into SQLite (deduping exact same houseNo + close coords).
  static Future<int> importPayloadIntoDb(AppDatabase db, String raw) async {
    final items = decodePins(raw);
    if (items.isEmpty) return 0;

    final existing = await db.getAllActivePins();
    final now = DateTime.now().toUtc();
    var inserted = 0;

    for (final item in items) {
      final alreadyExists = existing.any(
        (e) =>
            e.houseNo == item.houseNo &&
            (e.lat - item.lat).abs() < 0.00015 &&
            (e.lng - item.lng).abs() < 0.00015,
      );
      if (alreadyExists) continue;

      await db.upsertPin(
        HousePinsCompanion.insert(
          id: _uuid.v4(),
          houseNo: item.houseNo,
          moo: Value(item.moo),
          roadOrSoi: Value(item.roadOrSoi),
          subdistrict: Value(item.subdistrict),
          district: Value(item.district),
          province: Value(item.province),
          lat: item.lat,
          lng: item.lng,
          visitStatus: Value(item.visitStatus),
          note: Value(item.note),
          assignee: Value(item.assignee),
          syncStatus: const Value('PENDING'),
          updatedAt: now,
        ),
      );
      inserted++;
    }
    return inserted;
  }
}
