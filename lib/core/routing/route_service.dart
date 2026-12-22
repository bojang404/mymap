import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';

import 'offline_road_router.dart';

class RouteStep {
  const RouteStep({
    required this.maneuverType,
    required this.modifier,
    required this.roadName,
    required this.roadRef,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.lat,
    required this.lng,
  });

  final String maneuverType;
  final String modifier;
  final String roadName;
  final String roadRef;
  final double distanceMeters;
  final double durationSeconds;
  final double lat;
  final double lng;

  String get displayRoad {
    final parts = <String>[
      if (roadName.isNotEmpty) roadName,
      if (roadRef.isNotEmpty && !roadName.contains(roadRef)) 'ทล.$roadRef',
    ];
    return parts.join(' ');
  }

  String get instructionTh {
    if (maneuverType == 'arrive') return 'ถึงปลายทางแล้ว';
    final action = switch (modifier) {
      'left' => 'เลี้ยวซ้าย',
      'sharp left' => 'เลี้ยวซ้ายหักศอก',
      'slight left' => 'เบี่ยงซ้าย',
      'right' => 'เลี้ยวขวา',
      'sharp right' => 'เลี้ยวขวาหักศอก',
      'slight right' => 'เบี่ยงขวา',
      'uturn' => 'กลับรถ',
      _ => maneuverType == 'roundabout' || maneuverType == 'rotary'
          ? 'เข้าวงเวียน'
          : maneuverType == 'depart'
              ? 'ออกเดินทาง'
              : 'ตรงไป',
    };
    final road = displayRoad;
    if (road.isEmpty) return action;
    return '$actionเข้า $road';
  }
}

class RouteEstimate {
  const RouteEstimate({
    required this.distanceKm,
    required this.durationMinutes,
    required this.isOfflineEstimate,
    required this.polyline,
    this.routeSummary = '',
    this.steps = const [],
  });

  final double distanceKm;
  final int durationMinutes;
  final bool isOfflineEstimate;
  final List<(double lat, double lng)> polyline;
  final String routeSummary;
  final List<RouteStep> steps;

  String get formattedDistance =>
      distanceKm < 1.0 ? '${(distanceKm * 1000).round()} ม.' : '${distanceKm.toStringAsFixed(1)} กม.';

  String get formattedDuration {
    if (durationMinutes < 60) return '$durationMinutes นาที';
    final h = durationMinutes ~/ 60;
    final m = durationMinutes % 60;
    return m == 0 ? '$h ชม.' : '$h ชม. $m นาที';
  }

  String get badgeText => isOfflineEstimate
      ? '~$formattedDistance · ~$formattedDuration (ออฟไลน์)'
      : '$formattedDistance · $formattedDuration (ทางหลวงหลัก)';
}

/// Computes road routes (preferring main highways via OSRM) with automatic
/// offline distance & ETA fallback for low-RAM field devices.
class RouteService {
  RouteService({Dio? dio, OfflineRoadRouter? offlineRouter})
      : _offlineRouter = offlineRouter ?? const OfflineRoadRouter(),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 6),
                receiveTimeout: const Duration(seconds: 10),
                headers: const {'User-Agent': 'osm-pinmap-offline/1.0'},
              ),
            );

  static const String _osrmBase = 'https://router.project-osrm.org/route/v1/driving';

  final Dio _dio;
  final OfflineRoadRouter _offlineRouter;

  /// Straight-line Haversine distance in kilometers.
  static double haversineKm(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371.0;
    final dLat = _rad(lat2 - lat1);
    final dLng = _rad(lng2 - lng1);
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(_rad(lat1)) * cos(_rad(lat2)) * sin(dLng / 2) * sin(dLng / 2);
    return 2 * r * atan2(sqrt(a), sqrt(1 - a));
  }

  static double _rad(double deg) => deg * pi / 180.0;

  /// Fast 100% offline road-distance and ETA estimate (zero network calls).
  RouteEstimate estimateOffline({
    required double fromLat,
    required double fromLng,
    required double toLat,
    required double toLng,
  }) {
    final straightKm = haversineKm(fromLat, fromLng, toLat, toLng);
    // Rural road winding factor (~1.28x straight line)
    final roadKm = straightKm * 1.28;
    // Assume 45 km/h on rural main roads, 32 km/h for short local trips < 3 km
    final avgSpeedKmh = roadKm < 3.0 ? 32.0 : 45.0;
    final mins = max(1, ((roadKm / avgSpeedKmh) * 60.0).round());

    return RouteEstimate(
      distanceKm: roadKm,
      durationMinutes: mins,
      isOfflineEstimate: true,
      polyline: [(fromLat, fromLng), (toLat, toLng)],
      routeSummary: 'ประมาณการออฟไลน์',
      steps: [
        RouteStep(
          maneuverType: 'depart',
          modifier: 'straight',
          roadName: 'มุ่งหน้าสู่ปลายทาง',
          roadRef: '',
          distanceMeters: roadKm * 1000.0,
          durationSeconds: mins * 60.0,
          lat: fromLat,
          lng: fromLng,
        ),
        RouteStep(
          maneuverType: 'arrive',
          modifier: 'straight',
          roadName: '',
          roadRef: '',
          distanceMeters: 0,
          durationSeconds: 0,
          lat: toLat,
          lng: toLng,
        ),
      ],
    );
  }

  /// Fetches real road routing via OSRM, requesting alternatives and preferring
  /// routes that stay on main numbered highways (`ref` + higher average speed).
  /// Falls back cleanly to [estimateOffline] when offline or on timeout.
  Future<RouteEstimate> calculateRoute({
    required double fromLat,
    required double fromLng,
    required double toLat,
    required double toLng,
    bool preferOffline = false,
  }) async {
    if (preferOffline) {
      final offlineRoad = await _offlineRouter.findRoute(
        fromLat: fromLat,
        fromLng: fromLng,
        toLat: toLat,
        toLng: toLng,
      );
      if (offlineRoad != null) return offlineRoad;
      return estimateOffline(fromLat: fromLat, fromLng: fromLng, toLat: toLat, toLng: toLng);
    }

    final url = '$_osrmBase/$fromLng,$fromLat;$toLng,$toLat';
    try {
      final resp = await _dio.get<dynamic>(
        url,
        queryParameters: const {
          'overview': 'full',
          'geometries': 'geojson',
          'alternatives': 'true',
          'steps': 'true',
        },
        options: Options(responseType: ResponseType.plain),
      );

      final raw = resp.data is String
          ? jsonDecode(resp.data as String)
          : resp.data;
      if (raw is! Map || raw['code'] != 'Ok') {
        return estimateOffline(fromLat: fromLat, fromLng: fromLng, toLat: toLat, toLng: toLng);
      }

      final routes = (raw['routes'] as List?) ?? const [];
      if (routes.isEmpty) {
        return estimateOffline(fromLat: fromLat, fromLng: fromLng, toLat: toLat, toLng: toLng);
      }

      final best = _pickMainHighwayRoute(
        routes.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(),
      );

      final distMeters = (best['distance'] as num?)?.toDouble() ?? 0;
      final durSeconds = (best['duration'] as num?)?.toDouble() ?? 60;
      final geom = best['geometry'] as Map?;
      final rawCoords = (geom?['coordinates'] as List?) ?? const [];

      final polyline = <(double, double)>[];
      for (final pt in rawCoords) {
        if (pt is List && pt.length >= 2) {
          final lng = (pt[0] as num).toDouble();
          final lat = (pt[1] as num).toDouble();
          polyline.add((lat, lng));
        }
      }
      if (polyline.length < 2) {
        polyline
          ..clear()
          ..addAll([(fromLat, fromLng), (toLat, toLng)]);
      }

      final summary = _extractHighwaySummary(best);
      final parsedSteps = _parseSteps(best);
      return RouteEstimate(
        distanceKm: distMeters / 1000.0,
        durationMinutes: max(1, (durSeconds / 60.0).round()),
        isOfflineEstimate: false,
        polyline: polyline,
        routeSummary: summary,
        steps: parsedSteps,
      );
    } catch (_) {
      final offlineRoad = await _offlineRouter.findRoute(
        fromLat: fromLat,
        fromLng: fromLng,
        toLat: toLat,
        toLng: toLng,
      );
      if (offlineRoad != null) return offlineRoad;
      return estimateOffline(fromLat: fromLat, fromLng: fromLng, toLat: toLat, toLng: toLng);
    }
  }

  /// Selects the route that best favors main highways:
  /// prefers routes with a high fraction of distance on numbered highways (`ref`)
  /// and higher average speed, as long as travel time stays within +20% of fastest.
  Map<String, dynamic> _pickMainHighwayRoute(List<Map<String, dynamic>> routes) {
    if (routes.length == 1) return routes.first;

    double minDuration = double.infinity;
    for (final r in routes) {
      final d = (r['duration'] as num?)?.toDouble() ?? double.infinity;
      if (d < minDuration) minDuration = d;
    }

    Map<String, dynamic> chosen = routes.first;
    double bestScore = double.negativeInfinity;

    for (final r in routes) {
      final duration = (r['duration'] as num?)?.toDouble() ?? double.infinity;
      final distance = (r['distance'] as num?)?.toDouble() ?? 1.0;
      // Ignore detours that are more than 20% slower than the fastest route.
      if (duration > minDuration * 1.20) continue;

      final highwayRatio = _highwayDistanceRatio(r, distance);
      final avgSpeedKmh = duration > 0 ? (distance / 1000.0) / (duration / 3600.0) : 0.0;
      // Strongly reward numbered main highways & smooth highway speeds.
      final score = (highwayRatio * 100.0) + (avgSpeedKmh * 0.6) - ((duration - minDuration) / 60.0) * 2.0;
      if (score > bestScore) {
        bestScore = score;
        chosen = r;
      }
    }
    return chosen;
  }

  double _highwayDistanceRatio(Map<String, dynamic> route, double totalDistance) {
    if (totalDistance <= 0) return 0;
    double highwayDist = 0;
    final legs = (route['legs'] as List?) ?? const [];
    for (final leg in legs) {
      if (leg is! Map) continue;
      final steps = (leg['steps'] as List?) ?? const [];
      for (final step in steps) {
        if (step is! Map) continue;
        final ref = (step['ref']?.toString() ?? '').trim();
        final name = (step['name']?.toString() ?? '').trim();
        final stepDist = (step['distance'] as num?)?.toDouble() ?? 0;
        // Numbered national highways (e.g. "2", "207", "23", "ทล.2") or ถนนมิตรภาพ;
        // explicitly exclude rural roads ("ทางหลวงชนบท").
        final isRuralRoad = name.contains('ทางหลวงชนบท');
        final isMainHighwayRef = ref.isNotEmpty && RegExp(r'^\d{1,4}$').hasMatch(ref.replaceFirst(RegExp(r'^ทล\.?\s*'), ''));
        if (!isRuralRoad && (isMainHighwayRef || name.contains('ทางหลวงแผ่นดิน') || name.contains('มิตรภาพ'))) {
          highwayDist += stepDist;
        }
      }
    }
    return (highwayDist / totalDistance).clamp(0.0, 1.0);
  }

  List<RouteStep> _parseSteps(Map<String, dynamic> route) {
    final out = <RouteStep>[];
    final legs = (route['legs'] as List?) ?? const [];
    for (final leg in legs) {
      if (leg is! Map) continue;
      final steps = (leg['steps'] as List?) ?? const [];
      for (final raw in steps) {
        if (raw is! Map) continue;
        final maneuver = (raw['maneuver'] as Map?) ?? const {};
        final loc = (maneuver['location'] as List?) ?? const [];
        if (loc.length < 2) continue;
        out.add(
          RouteStep(
            maneuverType: maneuver['type']?.toString() ?? 'continue',
            modifier: maneuver['modifier']?.toString() ?? 'straight',
            roadName: raw['name']?.toString().trim() ?? '',
            roadRef: raw['ref']?.toString().trim() ?? '',
            distanceMeters: (raw['distance'] as num?)?.toDouble() ?? 0,
            durationSeconds: (raw['duration'] as num?)?.toDouble() ?? 0,
            lng: (loc[0] as num).toDouble(),
            lat: (loc[1] as num).toDouble(),
          ),
        );
      }
    }
    return out;
  }

  String _extractHighwaySummary(Map<String, dynamic> route) {
    final refs = <String>[];
    final legs = (route['legs'] as List?) ?? const [];
    for (final leg in legs) {
      if (leg is! Map) continue;
      final steps = (leg['steps'] as List?) ?? const [];
      for (final step in steps) {
        if (step is! Map) continue;
        final ref = (step['ref']?.toString() ?? '').trim();
        if (ref.isNotEmpty && !refs.contains(ref)) {
          refs.add(ref);
          if (refs.length >= 2) break;
        }
      }
    }
    if (refs.isEmpty) return 'เส้นทางถนนหลัก';
    return 'ผ่าน ทล.${refs.join(' → ทล.')}';
  }

  /// Orders [stops] via greedy nearest-neighbor starting from ([startLat], [startLng])
  /// and returns the optimized sequence plus total offline distance & ETA.
  ({List<T> ordered, double totalDistanceKm, int totalMinutes}) optimizeMultiStop<T>({
    required List<T> stops,
    required double startLat,
    required double startLng,
    required double Function(T item) latOf,
    required double Function(T item) lngOf,
  }) {
    if (stops.isEmpty) {
      return (ordered: <T>[], totalDistanceKm: 0.0, totalMinutes: 0);
    }

    final remaining = List<T>.from(stops);
    final ordered = <T>[];
    var curLat = startLat;
    var curLng = startLng;
    var totalKm = 0.0;

    while (remaining.isNotEmpty) {
      var bestIdx = 0;
      var bestDist = double.infinity;
      for (var i = 0; i < remaining.length; i++) {
        final d = haversineKm(curLat, curLng, latOf(remaining[i]), lngOf(remaining[i]));
        if (d < bestDist) {
          bestDist = d;
          bestIdx = i;
        }
      }
      final next = remaining.removeAt(bestIdx);
      ordered.add(next);
      totalKm += bestDist * 1.28;
      curLat = latOf(next);
      curLng = lngOf(next);
    }

    final avgSpeed = totalKm < 3.0 ? 32.0 : 45.0;
    final mins = max(1, ((totalKm / avgSpeed) * 60.0).round());
    return (ordered: ordered, totalDistanceKm: totalKm, totalMinutes: mins);
  }
}
