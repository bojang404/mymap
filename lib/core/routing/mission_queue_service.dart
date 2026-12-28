import 'dart:convert';

import '../court/village_leader_store.dart';
import '../db/app_database.dart';
import 'route_service.dart';

enum MissionStopKind { housePin, waypoint }

class MissionStop {
  const MissionStop({
    required this.id,
    required this.kind,
    required this.label,
    required this.subtitle,
    required this.lat,
    required this.lng,
    this.pinId,
    this.houseNo = '',
    this.moo = '',
    this.subdistrict = '',
    this.district = '',
    this.category,
    this.recipientName = '',
    this.recipientRole = '',
    this.caseNo = '',
    this.docType = '',
    this.dueDate = '',
  });

  final String id;
  final MissionStopKind kind;
  final String label;
  final String subtitle;
  final double lat;
  final double lng;
  final String? pinId;
  final String houseNo;
  final String moo;
  final String subdistrict;
  final String district;
  final String? category;
  final String recipientName;
  final String recipientRole;
  final String caseNo;
  final String docType;
  final String dueDate;

  bool get isHousePin => kind == MissionStopKind.housePin && pinId != null;

  /// Compact 2nd-line summary for the map mission card:
  /// `👤 นายสมชาย (จำเลยที่ 1) · 📄 ผบE123/2569 · หมายเรียกและสำเนาคำฟ้อง`
  String get dispatchSummaryLine {
    final parts = <String>[
      if (recipientName.trim().isNotEmpty && recipientName.trim() != '-')
        '👤 ${recipientName.trim()}${recipientRole.trim().isNotEmpty ? ' (${recipientRole.trim()})' : ''}',
      if (caseNo.trim().isNotEmpty) '📄 ${caseNo.trim()}',
      if (docType.trim().isNotEmpty) docType.trim(),
    ];
    return parts.join(' · ');
  }

  /// Formatted Thai message ready to share into a LINE group.
  String buildLineShareText({String? statusLabel}) {
    final mapUrl =
        'https://www.google.com/maps/search/?api=1&query=${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';
    final lines = <String>[
      '📍 $label',
      if (recipientName.trim().isNotEmpty && recipientName.trim() != '-')
        '👤 ผู้รับ: ${recipientName.trim()}${recipientRole.trim().isNotEmpty ? ' (${recipientRole.trim()})' : ''}',
      if (caseNo.trim().isNotEmpty) '📄 เลขคดี: ${caseNo.trim()}',
      if (docType.trim().isNotEmpty) '📑 เอกสาร: ${docType.trim()}',
      if (statusLabel != null && statusLabel.isNotEmpty) '✅ สถานะ: $statusLabel',
      '🧭 พิกัด: ${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}',
      mapUrl,
    ];
    return lines.join('\n');
  }

  factory MissionStop.fromHousePin(HousePin pin) {
    final addr = [
      'บ้านเลขที่ ${pin.houseNo}',
      if (pin.moo.isNotEmpty) 'ม.${pin.moo}',
      if (pin.subdistrict.isNotEmpty) 'ต.${pin.subdistrict}',
    ].join(' ');
    final sub = [
      if (pin.district.isNotEmpty) 'อ.${pin.district}',
      if (pin.note.isNotEmpty) pin.note,
    ].join(' • ');
    final inferredDoc = pin.note.contains('|') ? pin.note.split('|').first.trim() : '';
    return MissionStop(
      id: 'pin_${pin.id}',
      kind: MissionStopKind.housePin,
      label: addr,
      subtitle: sub.isEmpty ? 'หมุดบ้านรอเยี่ยม' : sub,
      lat: pin.lat,
      lng: pin.lng,
      pinId: pin.id,
      houseNo: pin.houseNo,
      moo: pin.moo,
      subdistrict: pin.subdistrict,
      district: pin.district,
      recipientName: pin.recipientName,
      recipientRole: pin.recipientRole,
      caseNo: pin.refCode ?? '',
      docType: inferredDoc,
      dueDate: CourtPinMetaStore.extractDueDate(pin.note) ?? '',
    );
  }

  factory MissionStop.fromLandmark(PlaceLandmark lm, {String? customSubtitle}) {
    return MissionStop(
      id: 'wp_${lm.id}_${DateTime.now().millisecondsSinceEpoch}',
      kind: MissionStopKind.waypoint,
      label: lm.name,
      subtitle: customSubtitle ?? _categoryLabel(lm.placeType),
      lat: lm.lat,
      lng: lm.lng,
      category: lm.placeType,
    );
  }

  static String _categoryLabel(String type) => switch (type) {
        'fuel' => 'จุดแวะ • ปั๊มน้ำมัน',
        'market' => 'จุดแวะ • ร้านสะดวกซื้อ / ตลาด',
        'restaurant' => 'จุดแวะ • ร้านอาหาร',
        'cafe' => 'จุดแวะ • คาเฟ่',
        'hospital' => 'จุดแวะ • โรงพยาบาล',
        'justice' => 'จุดแวะ • หน่วยงานยุติธรรม',
        'government' => 'จุดแวะ • สถานที่ราชการ',
        _ => 'จุดแวะพัก',
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'label': label,
        'subtitle': subtitle,
        'lat': lat,
        'lng': lng,
        if (pinId != null) 'pinId': pinId,
        if (houseNo.isNotEmpty) 'houseNo': houseNo,
        if (moo.isNotEmpty) 'moo': moo,
        if (subdistrict.isNotEmpty) 'subdistrict': subdistrict,
        if (district.isNotEmpty) 'district': district,
        if (category != null) 'category': category,
        if (recipientName.isNotEmpty) 'recipientName': recipientName,
        if (recipientRole.isNotEmpty) 'recipientRole': recipientRole,
        if (caseNo.isNotEmpty) 'caseNo': caseNo,
        if (docType.isNotEmpty) 'docType': docType,
        if (dueDate.isNotEmpty) 'dueDate': dueDate,
      };

  static MissionStop? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final lat = (raw['lat'] as num?)?.toDouble();
    final lng = (raw['lng'] as num?)?.toDouble();
    final id = raw['id']?.toString() ?? '';
    final label = raw['label']?.toString() ?? '';
    if (lat == null || lng == null || id.isEmpty || label.isEmpty) return null;
    final kindRaw = raw['kind']?.toString();
    final kind = kindRaw == MissionStopKind.housePin.name
        ? MissionStopKind.housePin
        : MissionStopKind.waypoint;
    return MissionStop(
      id: id,
      kind: kind,
      label: label,
      subtitle: raw['subtitle']?.toString() ?? '',
      lat: lat,
      lng: lng,
      pinId: raw['pinId']?.toString(),
      houseNo: raw['houseNo']?.toString() ?? '',
      moo: raw['moo']?.toString() ?? '',
      subdistrict: raw['subdistrict']?.toString() ?? '',
      district: raw['district']?.toString() ?? '',
      category: raw['category']?.toString(),
      recipientName: raw['recipientName']?.toString() ?? '',
      recipientRole: raw['recipientRole']?.toString() ?? '',
      caseNo: raw['caseNo']?.toString() ?? '',
      docType: raw['docType']?.toString() ?? '',
      dueDate: raw['dueDate']?.toString() ?? '',
    );
  }
}

class MissionQueueState {
  const MissionQueueState({
    required this.stops,
    required this.currentIndex,
    this.visitedCount = 0,
    this.notHomeCount = 0,
    this.waypointsDoneCount = 0,
  });

  final List<MissionStop> stops;
  final int currentIndex;
  final int visitedCount;
  final int notHomeCount;
  final int waypointsDoneCount;

  bool get isEmpty => stops.isEmpty || currentIndex >= stops.length;
}

/// Persists the active Daily Mission Queue in SQLite `SyncMeta` so closing the
/// app never loses remaining stops, and provides nearest-neighbor re-ordering.
class MissionQueueService {
  MissionQueueService._();

  static const String metaKey = 'active_mission_queue_v1';

  static Future<void> save(AppDatabase db, MissionQueueState state) async {
    if (state.isEmpty) {
      await clear(db);
      return;
    }
    final payload = {
      'currentIndex': state.currentIndex,
      'visitedCount': state.visitedCount,
      'notHomeCount': state.notHomeCount,
      'waypointsDoneCount': state.waypointsDoneCount,
      'stops': state.stops.map((s) => s.toJson()).toList(growable: false),
    };
    await db.setSyncMeta(metaKey, jsonEncode(payload));
  }

  static Future<MissionQueueState?> load(AppDatabase db) async {
    final raw = await db.getSyncMeta(metaKey);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final stops = ((decoded['stops'] as List?) ?? const [])
          .map(MissionStop.fromJson)
          .whereType<MissionStop>()
          .toList();
      final idx = (decoded['currentIndex'] as num?)?.toInt() ?? 0;
      if (stops.isEmpty || idx < 0 || idx >= stops.length) return null;
      return MissionQueueState(
        stops: stops,
        currentIndex: idx,
        visitedCount: (decoded['visitedCount'] as num?)?.toInt() ?? 0,
        notHomeCount: (decoded['notHomeCount'] as num?)?.toInt() ?? 0,
        waypointsDoneCount: (decoded['waypointsDoneCount'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> clear(AppDatabase db) async {
    await db.setSyncMeta(metaKey, '');
  }

  /// Re-orders stops from [startIndex] onward by greedy nearest-neighbor from
  /// `(originLat, originLng)` while keeping stops before [startIndex] intact.
  static List<MissionStop> reorderNearestFrom(
    List<MissionStop> stops,
    int startIndex,
    double originLat,
    double originLng,
  ) {
    if (startIndex >= stops.length - 1) return List<MissionStop>.from(stops);
    final prefix = stops.sublist(0, startIndex);
    final remaining = List<MissionStop>.from(stops.sublist(startIndex));
    final ordered = <MissionStop>[];
    var curLat = originLat;
    var curLng = originLng;

    while (remaining.isNotEmpty) {
      var bestIdx = 0;
      var bestKm = double.infinity;
      for (var i = 0; i < remaining.length; i++) {
        final d = RouteService.haversineKm(curLat, curLng, remaining[i].lat, remaining[i].lng);
        if (d < bestKm) {
          bestKm = d;
          bestIdx = i;
        }
      }
      final next = remaining.removeAt(bestIdx);
      ordered.add(next);
      curLat = next.lat;
      curLng = next.lng;
    }
    return [...prefix, ...ordered];
  }
}
