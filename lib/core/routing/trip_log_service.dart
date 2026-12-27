import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:geolocator/geolocator.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../config/app_preferences.dart';
import '../db/app_database.dart';
import 'route_service.dart';

class TripPoint {
  const TripPoint({
    required this.lat,
    required this.lng,
    required this.timestampMs,
  });

  final double lat;
  final double lng;
  final int timestampMs;

  List<num> toJson() => [lat, lng, timestampMs];

  static TripPoint? fromJson(dynamic raw) {
    if (raw is List && raw.length >= 2) {
      final lat = (raw[0] as num?)?.toDouble();
      final lng = (raw[1] as num?)?.toDouble();
      final ts = raw.length >= 3 ? (raw[2] as num?)?.toInt() ?? 0 : 0;
      if (lat != null && lng != null) {
        return TripPoint(lat: lat, lng: lng, timestampMs: ts);
      }
    }
    return null;
  }
}

/// Records real-time field-trip GPS breadcrumbs (throttled >= 15m apart)
/// into SQLite `TripLogs` and exports standard GPX 1.1 / KML files.
class TripLogService {
  TripLogService(this.db);

  final AppDatabase db;
  static const _uuid = Uuid();

  StreamSubscription<Position>? _sub;
  String? _activeTripId;
  DateTime? _startedAt;
  final List<TripPoint> _points = [];
  double _distanceKm = 0.0;

  bool get isRecording => _activeTripId != null;
  double get distanceKm => _distanceKm;
  int get pointCount => _points.length;
  List<TripPoint> get activePoints => List.unmodifiable(_points);
  DateTime? get startedAt => _startedAt;

  Future<void> startRecording({
    void Function(double distanceKm, int points)? onUpdated,
  }) async {
    if (isRecording) return;
    _activeTripId = _uuid.v4();
    _startedAt = DateTime.now();
    _points.clear();
    _distanceKm = 0.0;

    _sub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 15,
      ),
    ).listen((pos) {
      addPoint(pos.latitude, pos.longitude, DateTime.now().millisecondsSinceEpoch);
      onUpdated?.call(_distanceKm, _points.length);
    });
  }

  /// Adds a GPS point if it moved >= [minDistanceMeters] from the previous point.
  bool addPoint(
    double lat,
    double lng,
    int timestampMs, {
    double minDistanceMeters = 12.0,
  }) {
    if (_points.isNotEmpty) {
      final prev = _points.last;
      final dMeters = RouteService.haversineKm(prev.lat, prev.lng, lat, lng) * 1000.0;
      if (dMeters < minDistanceMeters) return false;
      // Filter impossible GPS teleport jumps (> 5 km in a single update)
      if (dMeters > 5000.0) return false;
      _distanceKm += dMeters / 1000.0;
    }
    _points.add(TripPoint(lat: lat, lng: lng, timestampMs: timestampMs));
    return true;
  }

  Future<TripLog?> stopAndSave({String? customTitle}) async {
    await _sub?.cancel();
    _sub = null;

    final id = _activeTripId;
    final start = _startedAt;
    _activeTripId = null;
    _startedAt = null;

    if (id == null || start == null || _points.isEmpty) {
      _points.clear();
      _distanceKm = 0.0;
      return null;
    }

    final end = DateTime.now();
    final mins = end.difference(start).inMinutes.clamp(1, 1440);
    final buddhistYear = start.year + 543;
    final dateStr =
        '${start.day.toString().padLeft(2, '0')}/${start.month.toString().padLeft(2, '0')}/$buddhistYear';
    final title = (customTitle != null && customTitle.trim().isNotEmpty)
        ? customTitle.trim()
        : 'ลงพื้นที่ $dateStr (${_distanceKm.toStringAsFixed(1)} กม.)';

    final encoded = jsonEncode(_points.map((e) => e.toJson()).toList());
    final companion = TripLogsCompanion.insert(
      id: id,
      title: title,
      startedAt: start.toUtc(),
      endedAt: Value(end.toUtc()),
      distanceKm: Value(_distanceKm),
      durationMinutes: Value(mins),
      pointsJson: Value(encoded),
      assignee: Value(AppPreferences.defaultAssignee),
    );
    await db.upsertTripLog(companion);

    final saved = TripLog(
      id: id,
      title: title,
      startedAt: start.toUtc(),
      endedAt: end.toUtc(),
      distanceKm: _distanceKm,
      durationMinutes: mins,
      pointsJson: encoded,
      assignee: AppPreferences.defaultAssignee,
    );
    _points.clear();
    _distanceKm = 0.0;
    return saved;
  }

  static List<TripPoint> decodePoints(String pointsJson) {
    try {
      final raw = jsonDecode(pointsJson);
      if (raw is! List) return const [];
      return raw.map(TripPoint.fromJson).whereType<TripPoint>().toList();
    } catch (_) {
      return const [];
    }
  }

  /// Generates a standards-compliant GPX 1.1 document for Google Earth / QGIS / mileage logs.
  static String buildGpxString(TripLog trip) {
    final pts = decodePoints(trip.pointsJson);
    final buf = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln(
        '<gpx version="1.1" creator="MyMap Offline" xmlns="http://www.topografix.com/GPX/1/1">',
      )
      ..writeln('  <metadata>')
      ..writeln('    <name>${_escapeXml(trip.title)}</name>')
      ..writeln('    <time>${trip.startedAt.toUtc().toIso8601String()}</time>')
      ..writeln('  </metadata>')
      ..writeln('  <trk>')
      ..writeln('    <name>${_escapeXml(trip.title)}</name>')
      ..writeln(
        '    <desc>ระยะทาง ${trip.distanceKm.toStringAsFixed(2)} กม. | เวลา ${trip.durationMinutes} นาที</desc>',
      )
      ..writeln('    <trkseg>');

    for (final pt in pts) {
      final iso = pt.timestampMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(pt.timestampMs, isUtc: true).toIso8601String()
          : trip.startedAt.toUtc().toIso8601String();
      buf.writeln(
        '      <trkpt lat="${pt.lat.toStringAsFixed(6)}" lon="${pt.lng.toStringAsFixed(6)}"><time>$iso</time></trkpt>',
      );
    }

    buf
      ..writeln('    </trkseg>')
      ..writeln('  </trk>')
      ..writeln('</gpx>');
    return buf.toString();
  }

  static Future<void> shareTripAsGpx(TripLog trip) async {
    final gpx = buildGpxString(trip);
    final dir = await getTemporaryDirectory();
    final safeName = 'MyMap_Trip_${trip.startedAt.toLocal().toIso8601String().substring(0, 10)}.gpx';
    final file = File(p.join(dir.path, safeName));
    await file.writeAsString(gpx, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/gpx+xml')],
        text: '${trip.title} — ระยะทาง ${trip.distanceKm.toStringAsFixed(2)} กม.',
      ),
    );
  }

  static String _escapeXml(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  void dispose() {
    _sub?.cancel();
  }
}
