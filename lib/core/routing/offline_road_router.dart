import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'route_service.dart';

class _OfflineRouteRequest {
  const _OfflineRouteRequest({
    required this.gzipBytes,
    required this.fromLat,
    required this.fromLng,
    required this.toLat,
    required this.toLng,
  });

  final Uint8List gzipBytes;
  final double fromLat;
  final double fromLng;
  final double toLat;
  final double toLng;
}

/// Lightweight 100% offline A* road router running inside a short-lived Dart
/// Isolate (`compute`) so RAM (~10-12 MB) is freed immediately after routing.
class OfflineRoadRouter {
  const OfflineRoadRouter();

  static const String assetPath = 'assets/map_packs/kk_8districts_roads.json.gz';
  static const String provinceAddonFileName = 'kk_province_roads.json.gz';
  static const String isanAddonFileName = 'th_northeast_roads.json.gz';
  static const List<String> regionalAddonFileNames = [
    'th_northeast_roads.json.gz',
    'th_north_roads.json.gz',
    'th_central_roads.json.gz',
    'th_east_roads.json.gz',
    'th_west_roads.json.gz',
    'th_south_roads.json.gz',
    'th_all_highways_roads.json.gz',
  ];

  Future<RouteEstimate?> findRoute({
    required double fromLat,
    required double fromLng,
    required double toLat,
    required double toLng,
    Uint8List? gzipBytesOverride,
  }) async {
    try {
      if (gzipBytesOverride != null) {
        return await compute(
          _solveOfflineRouteInIsolate,
          _OfflineRouteRequest(
            gzipBytes: gzipBytesOverride,
            fromLat: fromLat,
            fromLng: fromLng,
            toLat: toLat,
            toLng: toLng,
          ),
        );
      }

      // Build ordered candidate road graphs:
      // 1) Installed detailed per-province road graphs (Khon Kaen + any th_prov_*_roads.json.gz)
      // 2) Bundled Khon Kaen 8-district detailed pack
      // 3) Regional & 77-province cross-region highway packs (if installed)
      final candidates = <Uint8List>[];
      Directory? packsDir;
      try {
        final docs = await getApplicationDocumentsDirectory();
        packsDir = Directory(p.join(docs.path, 'map_packs'));
      } catch (_) {}

      Future<void> tryAddFile(String name) async {
        if (packsDir == null) return;
        final f = File(p.join(packsDir.path, name));
        if (await f.exists() && await f.length() > 1000) {
          candidates.add(await f.readAsBytes());
        }
      }

      await tryAddFile(provinceAddonFileName);
      if (packsDir != null && await packsDir.exists()) {
        try {
          final provFiles = packsDir
              .listSync()
              .whereType<File>()
              .where((f) {
                final name = p.basename(f.path);
                return name.startsWith('th_prov_') && name.endsWith('_roads.json.gz');
              })
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
          for (final pf in provFiles) {
            if (await pf.length() > 1000) {
              candidates.add(await pf.readAsBytes());
            }
          }
        } catch (_) {}
      }
      try {
        final data = await rootBundle.load(assetPath);
        candidates.add(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      } catch (_) {}
      for (final fileName in regionalAddonFileNames) {
        await tryAddFile(fileName);
      }

      for (final bytes in candidates) {
        final result = await compute(
          _solveOfflineRouteInIsolate,
          _OfflineRouteRequest(
            gzipBytes: bytes,
            fromLat: fromLat,
            fromLng: fromLng,
            toLat: toLat,
            toLng: toLng,
          ),
        );
        if (result != null) return result;
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}

RouteEstimate? _solveOfflineRouteInIsolate(_OfflineRouteRequest req) {
  final rawJson = utf8.decode(gzip.decode(req.gzipBytes));
  final data = jsonDecode(rawJson) as Map<String, dynamic>;

  final bounds = (data['bounds'] as List).map((e) => (e as num).toDouble()).toList();
  final south = bounds[0];
  final west = bounds[1];
  final north = bounds[2];
  final east = bounds[3];

  bool inBounds(double lat, double lng) =>
      lat >= south - 0.05 && lat <= north + 0.05 && lng >= west - 0.05 && lng <= east + 0.05;

  if (!inBounds(req.fromLat, req.fromLng) || !inBounds(req.toLat, req.toLng)) {
    return null;
  }

  final names = (data['names'] as List).map((e) => e.toString()).toList(growable: false);
  final refs = (data['refs'] as List).map((e) => e.toString()).toList(growable: false);
  final rawNodes = data['nodes'] as List;
  final rawEdges = data['edges'] as List;

  final nodeCount = rawNodes.length;
  final nodeLat = Float64List(nodeCount);
  final nodeLng = Float64List(nodeCount);
  for (var i = 0; i < nodeCount; i++) {
    final pair = rawNodes[i] as List;
    nodeLat[i] = (pair[0] as num).toDouble() / 1e5;
    nodeLng[i] = (pair[1] as num).toDouble() / 1e5;
  }

  // Snap start & end to nearest junction node (max 5 km snap tolerance)
  int startNode = -1;
  int endNode = -1;
  double bestStartSq = double.infinity;
  double bestEndSq = double.infinity;
  for (var i = 0; i < nodeCount; i++) {
    final dLatS = nodeLat[i] - req.fromLat;
    final dLngS = nodeLng[i] - req.fromLng;
    final sqS = dLatS * dLatS + dLngS * dLngS;
    if (sqS < bestStartSq) {
      bestStartSq = sqS;
      startNode = i;
    }
    final dLatE = nodeLat[i] - req.toLat;
    final dLngE = nodeLng[i] - req.toLng;
    final sqE = dLatE * dLatE + dLngE * dLngE;
    if (sqE < bestEndSq) {
      bestEndSq = sqE;
      endNode = i;
    }
  }

  if (startNode < 0 || endNode < 0) return null;
  if (RouteService.haversineKm(req.fromLat, req.fromLng, nodeLat[startNode], nodeLng[startNode]) > 5.0) {
    return null;
  }
  if (RouteService.haversineKm(req.toLat, req.toLng, nodeLat[endNode], nodeLng[endNode]) > 5.0) {
    return null;
  }

  // Build adjacency list: each entry stores (edgeIndex, reversedFlag)
  final adj = List<List<(int, bool)>>.generate(nodeCount, (_) => <(int, bool)>[]);
  for (var ei = 0; ei < rawEdges.length; ei++) {
    final e = rawEdges[ei] as List;
    final u = (e[0] as num).toInt();
    final v = (e[1] as num).toInt();
    final oneway = (e[7] as num).toInt();
    adj[u].add((ei, false));
    if (oneway == 0) {
      adj[v].add((ei, true));
    }
  }

  // A* search with admissible heuristic based on max weighted speed (90 km/h / 0.72 = 125 km/h -> 34.7 m/s -> 0.288 ds/m)
  const double heuristicDsPerKm = 288.0; // deciseconds per km at optimistic highway speed
  final gScore = Float64List(nodeCount)..fillRange(0, nodeCount, double.infinity);
  final prevNode = Int32List(nodeCount)..fillRange(0, nodeCount, -1);
  final prevEdge = Int32List(nodeCount)..fillRange(0, nodeCount, -1);
  final prevRev = Uint8List(nodeCount);
  final closed = Uint8List(nodeCount);

  final heap = _MinHeap();
  gScore[startNode] = 0;
  heap.push(
    startNode,
    RouteService.haversineKm(nodeLat[startNode], nodeLng[startNode], nodeLat[endNode], nodeLng[endNode]) *
        heuristicDsPerKm,
  );

  bool found = false;
  while (heap.isNotEmpty) {
    final u = heap.pop();
    if (closed[u] == 1) continue;
    closed[u] = 1;
    if (u == endNode) {
      found = true;
      break;
    }

    final gU = gScore[u];
    for (final (ei, rev) in adj[u]) {
      final e = rawEdges[ei] as List;
      final v = rev ? (e[0] as num).toInt() : (e[1] as num).toInt();
      if (closed[v] == 1) continue;
      final costDs = (e[4] as num).toDouble();
      final tentativeG = gU + costDs;
      if (tentativeG < gScore[v]) {
        gScore[v] = tentativeG;
        prevNode[v] = u;
        prevEdge[v] = ei;
        prevRev[v] = rev ? 1 : 0;
        final h = RouteService.haversineKm(nodeLat[v], nodeLng[v], nodeLat[endNode], nodeLng[endNode]) *
            heuristicDsPerKm;
        heap.push(v, tentativeG + h);
      }
    }
  }

  if (!found) return null;

  // Reconstruct ordered edge sequence
  final edgePath = <(int ei, bool rev, int fromN, int toN)>[];
  var cur = endNode;
  while (cur != startNode && prevNode[cur] != -1) {
    final p = prevNode[cur];
    edgePath.add((prevEdge[cur], prevRev[cur] == 1, p, cur));
    cur = p;
  }
  final orderedEdges = edgePath.reversed.toList(growable: false);

  // Build polyline, total distance/duration, highway refs, and turn-by-turn steps
  final polyline = <(double, double)>[(req.fromLat, req.fromLng)];
  final usedRefs = <String>[];
  double totalMeters = 0;
  double totalSeconds = 0;

  final steps = <RouteStep>[];
  double? prevOutBearing;
  String prevRoadKey = '';

  for (var i = 0; i < orderedEdges.length; i++) {
    final (ei, rev, fromN, toN) = orderedEdges[i];
    final e = rawEdges[ei] as List;
    final distM = (e[2] as num).toDouble();
    final durS = (e[3] as num).toDouble() / 10.0;
    final roadName = names[(e[5] as num).toInt()];
    final roadRef = refs[(e[6] as num).toInt()];
    final shapeFlat = e[8] as List;

    totalMeters += distM;
    totalSeconds += durS;

    if (roadRef.isNotEmpty && !usedRefs.contains(roadRef) && usedRefs.length < 3) {
      usedRefs.add(roadRef);
    }

    // Collect segment points in travel order
    final segPts = <(double, double)>[(nodeLat[fromN], nodeLng[fromN])];
    if (!rev) {
      for (var k = 0; k + 1 < shapeFlat.length; k += 2) {
        segPts.add(((shapeFlat[k] as num).toDouble() / 1e5, (shapeFlat[k + 1] as num).toDouble() / 1e5));
      }
    } else {
      for (var k = shapeFlat.length - 2; k >= 0; k -= 2) {
        segPts.add(((shapeFlat[k] as num).toDouble() / 1e5, (shapeFlat[k + 1] as num).toDouble() / 1e5));
      }
    }
    segPts.add((nodeLat[toN], nodeLng[toN]));

    for (final pt in segPts) {
      if (polyline.isEmpty || polyline.last != pt) {
        polyline.add(pt);
      }
    }

    final inBearing = _bearingDeg(segPts[0].$1, segPts[0].$2, segPts[1].$1, segPts[1].$2);
    final outBearing = _bearingDeg(
      segPts[segPts.length - 2].$1,
      segPts[segPts.length - 2].$2,
      segPts.last.$1,
      segPts.last.$2,
    );
    final roadKey = '$roadName|$roadRef';

    if (i == 0) {
      steps.add(
        RouteStep(
          maneuverType: 'depart',
          modifier: 'straight',
          roadName: roadName,
          roadRef: roadRef,
          distanceMeters: distM,
          durationSeconds: durS,
          lat: segPts.first.$1,
          lng: segPts.first.$2,
        ),
      );
    } else if (prevOutBearing != null) {
      final turnAngle = _normalizeTurnAngle(inBearing - prevOutBearing);
      final modifier = _turnModifier(turnAngle);
      final isSignificantTurn = modifier != 'straight' || (roadKey.isNotEmpty && roadKey != prevRoadKey && roadRef.isNotEmpty);
      if (isSignificantTurn) {
        steps.add(
          RouteStep(
            maneuverType: 'turn',
            modifier: modifier,
            roadName: roadName,
            roadRef: roadRef,
            distanceMeters: distM,
            durationSeconds: durS,
            lat: segPts.first.$1,
            lng: segPts.first.$2,
          ),
        );
      } else if (steps.isNotEmpty) {
        // Accumulate straight-segment distance onto previous step
        final last = steps.removeLast();
        steps.add(
          RouteStep(
            maneuverType: last.maneuverType,
            modifier: last.modifier,
            roadName: last.roadName,
            roadRef: last.roadRef,
            distanceMeters: last.distanceMeters + distM,
            durationSeconds: last.durationSeconds + durS,
            lat: last.lat,
            lng: last.lng,
          ),
        );
      }
    }

    prevOutBearing = outBearing;
    prevRoadKey = roadKey;
  }

  polyline.add((req.toLat, req.toLng));
  steps.add(
    RouteStep(
      maneuverType: 'arrive',
      modifier: 'straight',
      roadName: '',
      roadRef: '',
      distanceMeters: 0,
      durationSeconds: 0,
      lat: req.toLat,
      lng: req.toLng,
    ),
  );

  final summary = usedRefs.isEmpty
      ? 'ออฟไลน์ตามถนนจริง (8 อำเภอ ขอนแก่น)'
      : 'ออฟไลน์ตามถนนจริง · ผ่าน ทล.${usedRefs.join(' → ทล.')}';

  return RouteEstimate(
    distanceKm: totalMeters / 1000.0,
    durationMinutes: max(1, (totalSeconds / 60.0).round()),
    isOfflineEstimate: false,
    polyline: polyline,
    routeSummary: summary,
    steps: steps,
  );
}

double _bearingDeg(double lat1, double lng1, double lat2, double lng2) {
  final phi1 = lat1 * pi / 180.0;
  final phi2 = lat2 * pi / 180.0;
  final dLam = (lng2 - lng1) * pi / 180.0;
  final y = sin(dLam) * cos(phi2);
  final x = cos(phi1) * sin(phi2) - sin(phi1) * cos(phi2) * cos(dLam);
  return (atan2(y, x) * 180.0 / pi + 360.0) % 360.0;
}

double _normalizeTurnAngle(double delta) {
  var d = (delta + 540.0) % 360.0 - 180.0;
  return d;
}

String _turnModifier(double angleDeg) {
  final absA = angleDeg.abs();
  if (absA < 28) return 'straight';
  if (absA > 150) return 'uturn';
  if (angleDeg > 0) {
    if (absA < 55) return 'slight right';
    if (absA > 120) return 'sharp right';
    return 'right';
  } else {
    if (absA < 55) return 'slight left';
    if (absA > 120) return 'sharp left';
    return 'left';
  }
}

class _MinHeap {
  final List<int> _nodes = [];
  final List<double> _prios = [];

  bool get isNotEmpty => _nodes.isNotEmpty;

  void push(int node, double prio) {
    _nodes.add(node);
    _prios.add(prio);
    var i = _nodes.length - 1;
    while (i > 0) {
      final p = (i - 1) >> 1;
      if (_prios[p] <= _prios[i]) break;
      _swap(i, p);
      i = p;
    }
  }

  int pop() {
    final top = _nodes[0];
    final lastN = _nodes.removeLast();
    final lastP = _prios.removeLast();
    if (_nodes.isNotEmpty) {
      _nodes[0] = lastN;
      _prios[0] = lastP;
      var i = 0;
      final len = _nodes.length;
      while (true) {
        final l = (i << 1) + 1;
        final r = l + 1;
        var smallest = i;
        if (l < len && _prios[l] < _prios[smallest]) smallest = l;
        if (r < len && _prios[r] < _prios[smallest]) smallest = r;
        if (smallest == i) break;
        _swap(i, smallest);
        i = smallest;
      }
    }
    return top;
  }

  void _swap(int a, int b) {
    final tn = _nodes[a];
    _nodes[a] = _nodes[b];
    _nodes[b] = tn;
    final tp = _prios[a];
    _prios[a] = _prios[b];
    _prios[b] = tp;
  }
}
