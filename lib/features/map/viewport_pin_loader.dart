import 'dart:async';
import 'dart:math';

import 'package:maplibre_gl/maplibre_gl.dart';

import '../../core/config/low_ram_config.dart';
import '../../core/db/app_database.dart';
import 'poi_icon_sprites.dart';

typedef PinSelectedCallback = void Function(String pinId);
typedef LandmarkSelectedCallback = void Function(String landmarkId);
typedef ViewportStatsCallback = void Function(int loadedCount, bool capped);

/// Loads house pins (and optional offline POIs) within the active MapLibre
/// viewport using debounced camera moves and GeoJSON clustering.
class ViewportPinLoader {
  ViewportPinLoader({
    required AppDatabase db,
    required MapLibreMapController controller,
    this.onPinSelected,
    this.onLandmarkSelected,
    this.onStatsChanged,
    this.debounceDuration = LowRamConfig.cameraDebounce,
    this.maxViewportPins = LowRamConfig.maxViewportPins,
  })  : _db = db,
        _controller = controller;

  static const String sourceId = 'house-pins-source';
  static const String clusterLayerId = 'house-pins-clusters';
  static const String clusterCountLayerId = 'house-pins-cluster-count';
  static const String unclusteredLayerId = 'house-pins-unclustered';
  static const String unclusteredLabelLayerId = 'house-pins-labels';

  static const String poiSourceId = 'khonkaen-pois-source';
  static const String poiCircleLayerId = 'khonkaen-pois-circles';
  static const String poiLabelLayerId = 'khonkaen-pois-labels';

  static const String routeSourceId = 'active-route-source';
  static const String routeCasingLayerId = 'active-route-casing';
  static const String routeLineLayerId = 'active-route-line';

  final AppDatabase _db;
  final MapLibreMapController _controller;
  final PinSelectedCallback? onPinSelected;
  final LandmarkSelectedCallback? onLandmarkSelected;
  final ViewportStatsCallback? onStatsChanged;
  final Duration debounceDuration;
  final int maxViewportPins;

  Timer? _debounceTimer;
  bool _initialized = false;
  bool _disposed = false;
  int _loadSeq = 0;
  String? _zoneFilter;
  String? _visitStatusFilter;
  String? _districtFilter;
  String? _subdistrictFilter;
  String? _assigneeFilter;
  bool _showPois = true;
  Set<String>? _poiCategories;
  double? _lastSouth;
  double? _lastWest;
  double? _lastNorth;
  double? _lastEast;
  String? _lastFilterSig;
  bool? _lastShowPoisAtZoom;

  String? get zoneFilter => _zoneFilter;
  String? get visitStatusFilter => _visitStatusFilter;
  String? get districtFilter => _districtFilter;
  String? get subdistrictFilter => _subdistrictFilter;
  String? get assigneeFilter => _assigneeFilter;
  bool get showPois => _showPois;
  Set<String>? get poiCategories => _poiCategories;

  /// Registers the clustered GeoJSON source and its MapLibre layers.
  /// Call once inside `MapLibreMap.onStyleLoadedCallback`.
  Future<void> initializeLayers({bool isDarkBackground = false}) async {
    if (_disposed || _initialized) return;

    await _controller.addSource(
      sourceId,
      GeojsonSourceProperties(
        data: pinsToGeoJson(const []),
        cluster: true,
        clusterMaxZoom: 14,
        clusterRadius: 48,
      ),
    );

    await _controller.addCircleLayer(
      sourceId,
      clusterLayerId,
      const CircleLayerProperties(
        circleColor: [
          'step',
          ['get', 'point_count'],
          '#26a69a',
          25,
          '#00897b',
          100,
          '#00695c',
        ],
        circleRadius: [
          'step',
          ['get', 'point_count'],
          18,
          25,
          22,
          100,
          28,
        ],
        circleStrokeColor: '#ffffff',
        circleStrokeWidth: 2,
      ),
      filter: ['has', 'point_count'],
    );

    await _controller.addSymbolLayer(
      sourceId,
      clusterCountLayerId,
      const SymbolLayerProperties(
        textField: ['get', 'point_count_abbreviated'],
        textFont: ['Noto Sans Regular'],
        textSize: 12,
        textColor: '#ffffff',
        textAllowOverlap: true,
      ),
      filter: ['has', 'point_count'],
    );

    await _controller.addCircleLayer(
      sourceId,
      unclusteredLayerId,
      const CircleLayerProperties(
        circleColor: [
          'match',
          ['get', 'sync_status'],
          'CONFLICT',
          '#d32f2f',
          'PENDING',
          '#f57c00',
          [
            'match',
            ['get', 'visit_status'],
            'VISITED',
            '#2e7d32',
            '#0277bd',
          ],
        ],
        circleRadius: 7.5,
        circleStrokeColor: '#ffffff',
        circleStrokeWidth: 2,
      ),
      filter: [
        '!',
        ['has', 'point_count'],
      ],
    );

    await _controller.addSymbolLayer(
      sourceId,
      unclusteredLabelLayerId,
      SymbolLayerProperties(
        textField: const ['get', 'label'],
        textFont: const ['Noto Sans Regular'],
        textSize: 11,
        textOffset: const [0, 1.3],
        textColor: isDarkBackground ? '#ffffff' : '#1b1b1b',
        textHaloColor: isDarkBackground ? '#0f172a' : '#ffffff',
        textHaloWidth: isDarkBackground ? 1.8 : 1.5,
        textOptional: true,
      ),
      minzoom: 14.5,
      filter: [
        '!',
        ['has', 'point_count'],
      ],
    );

    await _controller.addSource(
      poiSourceId,
      GeojsonSourceProperties(
        data: landmarksToGeoJson(const []),
      ),
    );

    final spritesReady = await PoiIconSprites.registerOnController(_controller);
    if (spritesReady) {
      await _controller.addSymbolLayer(
        poiSourceId,
        poiCircleLayerId,
        const SymbolLayerProperties(
          iconImage: PoiIconSprites.iconMatchExpression,
          iconSize: 0.62,
          iconAllowOverlap: false,
          iconIgnorePlacement: false,
        ),
        minzoom: 10.5,
      );
    } else {
      await _controller.addCircleLayer(
        poiSourceId,
        poiCircleLayerId,
        const CircleLayerProperties(
          circleColor: [
            'match',
            ['get', 'place_type'],
            'temple',
            '#f9a825',
            'school',
            '#7b1fa2',
            'fuel',
            '#e64a19',
            'hospital',
            '#c62828',
            'justice',
            '#311b92',
            'government',
            '#1565c0',
            'restaurant',
            '#d84315',
            'cafe',
            '#6d4c41',
            'lodging',
            '#5e35b1',
            'auto',
            '#455a64',
            'tourism',
            '#2e7d32',
            'moo_village',
            '#00897b',
            'community',
            '#00695c',
            '#00838f',
          ],
          circleRadius: 6.0,
          circleStrokeColor: '#ffffff',
          circleStrokeWidth: 1.5,
        ),
        minzoom: 10.5,
      );
    }

    await _controller.addSymbolLayer(
      poiSourceId,
      poiLabelLayerId,
      SymbolLayerProperties(
        textField: const ['get', 'name'],
        textFont: const ['Noto Sans Regular'],
        textSize: 10.5,
        textOffset: const [0, 1.55],
        textColor: isDarkBackground ? '#ffffff' : '#263238',
        textHaloColor: isDarkBackground ? '#0f172a' : '#ffffff',
        textHaloWidth: isDarkBackground ? 1.8 : 1.5,
        textOptional: true,
      ),
      minzoom: 12.5,
    );

    await _controller.addSource(
      routeSourceId,
      GeojsonSourceProperties(
        data: routeToGeoJson(const []),
      ),
    );

    await _controller.addLineLayer(
      routeSourceId,
      routeCasingLayerId,
      const LineLayerProperties(
        lineColor: '#ffffff',
        lineWidth: 8.0,
        lineCap: 'round',
        lineJoin: 'round',
      ),
    );

    await _controller.addLineLayer(
      routeSourceId,
      routeLineLayerId,
      const LineLayerProperties(
        lineColor: '#1565c0',
        lineWidth: 5.0,
        lineCap: 'round',
        lineJoin: 'round',
      ),
    );

    _initialized = true;
    await refreshNow(force: true);
  }

  Future<void> setRoutePolyline(List<(double lat, double lng)> points) async {
    if (_disposed || !_initialized) return;
    await _controller.setGeoJsonSource(routeSourceId, routeToGeoJson(points));
  }

  Future<void> clearRoute() async {
    if (_disposed || !_initialized) return;
    await _controller.setGeoJsonSource(routeSourceId, routeToGeoJson(const []));
  }

  static Map<String, dynamic> routeToGeoJson(List<(double lat, double lng)> points) {
    if (points.length < 2) {
      return const {'type': 'FeatureCollection', 'features': []};
    }
    return {
      'type': 'FeatureCollection',
      'features': [
        {
          'type': 'Feature',
          'geometry': {
            'type': 'LineString',
            'coordinates': points.map((pt) => [pt.$2, pt.$1]).toList(growable: false),
          },
          'properties': const {},
        }
      ],
    };
  }

  /// Toggles displaying Khon Kaen POIs (temples, schools, fuel, govt, etc.) on the map.
  Future<void> setShowPois(bool enabled) async {
    _showPois = enabled;
    if (_initialized) {
      await refreshNow(force: true);
    }
  }

  /// Updates the active POI & village category filter set and refreshes immediately.
  Future<void> setPoiCategories(Set<String>? categories) async {
    _poiCategories = categories == null ? null : Set<String>.from(categories);
    if (_initialized) {
      await refreshNow(force: true);
    }
  }

  /// Updates the optional zone filter (e.g. `Z01`–`Z23`) and refreshes immediately.
  Future<void> setZoneFilter(String? zoneCode) async {
    _zoneFilter = (zoneCode == null || zoneCode.isEmpty) ? null : zoneCode;
    if (_initialized) {
      await refreshNow(force: true);
    }
  }

  /// Updates the optional visit status filter (`PENDING_VISIT` / `VISITED`) and refreshes.
  Future<void> setVisitStatusFilter(String? status) async {
    _visitStatusFilter = (status == null || status.isEmpty) ? null : status;
    if (_initialized) {
      await refreshNow(force: true);
    }
  }

  Future<void> setAdminFilters({
    String? district,
    String? subdistrict,
    String? assignee,
  }) async {
    _districtFilter = (district == null || district.isEmpty) ? null : district;
    _subdistrictFilter = (subdistrict == null || subdistrict.isEmpty) ? null : subdistrict;
    _assigneeFilter = (assignee == null || assignee.isEmpty) ? null : assignee;
    if (_initialized) {
      await refreshNow(force: true);
    }
  }

  /// Debounced trigger to invoke from `MapLibreMap.onCameraIdle`.
  void onCameraIdle() {
    if (_disposed || !_initialized) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, () {
      unawaited(refreshNow());
    });
  }

  String _currentFilterSignature() {
    final cats = _poiCategories == null
        ? '*'
        : (_poiCategories!.toList()..sort()).join(',');
    return '$_zoneFilter|$_visitStatusFilter|$_districtFilter|$_subdistrictFilter|$_assigneeFilter|$_showPois|$cats|${LowRamConfig.highRamMode}';
  }

  /// Queries pins inside the current visible region and updates the GeoJSON source.
  /// When [force] is false, skips redundant SQLite/GeoJSON reloads if the
  /// viewport bounds and filters have not meaningfully changed.
  Future<void> refreshNow({bool force = false}) async {
    if (_disposed || !_initialized) return;
    final seq = ++_loadSeq;

    final bounds = await _controller.getVisibleRegion();
    if (_disposed || seq != _loadSeq) return;

    final south = min(bounds.southwest.latitude, bounds.northeast.latitude);
    final north = max(bounds.southwest.latitude, bounds.northeast.latitude);
    final west = min(bounds.southwest.longitude, bounds.northeast.longitude);
    final east = max(bounds.southwest.longitude, bounds.northeast.longitude);
    final zoom = _controller.cameraPosition?.zoom ?? _estimateZoomFromBounds(west, east);
    final showPoisAtZoom = _showPois && zoom >= 10.5;
    final filterSig = _currentFilterSignature();

    if (!force &&
        _lastSouth != null &&
        _lastFilterSig == filterSig &&
        _lastShowPoisAtZoom == showPoisAtZoom &&
        (south - _lastSouth!).abs() < 0.00005 &&
        (west - _lastWest!).abs() < 0.00005 &&
        (north - _lastNorth!).abs() < 0.00005 &&
        (east - _lastEast!).abs() < 0.00005) {
      return;
    }
    _lastSouth = south;
    _lastWest = west;
    _lastNorth = north;
    _lastEast = east;
    _lastFilterSig = filterSig;
    _lastShowPoisAtZoom = showPoisAtZoom;

    final effectiveLimit = LowRamConfig.effectiveMaxViewportPins;
    // Request effectiveLimit + 1 to detect whether results were capped.
    final rows = await _db.getPinsInBounds(
      south: south,
      west: west,
      north: north,
      east: east,
      zoneCode: _zoneFilter,
      visitStatus: _visitStatusFilter,
      district: _districtFilter,
      subdistrict: _subdistrictFilter,
      assignee: _assigneeFilter,
      limit: effectiveLimit + 1,
    );
    if (_disposed || seq != _loadSeq) return;

    final capped = rows.length > effectiveLimit;
    final bounded = capped ? rows.sublist(0, effectiveLimit) : rows;

    await _controller.setGeoJsonSource(sourceId, pinsToGeoJson(bounded));
    if (_disposed || seq != _loadSeq) return;

    if (showPoisAtZoom) {
      final pois = await _db.getPoisInBounds(
        south: south,
        west: west,
        north: north,
        east: east,
        categories: _poiCategories,
        limit: LowRamConfig.highRamMode ? 350 : 180,
      );
      if (!_disposed && seq == _loadSeq) {
        await _controller.setGeoJsonSource(poiSourceId, landmarksToGeoJson(pois));
      }
    } else {
      await _controller.setGeoJsonSource(poiSourceId, landmarksToGeoJson(const []));
    }

    if (_disposed || seq != _loadSeq) return;
    onStatsChanged?.call(bounded.length, capped);
  }

  /// Handles map tap events: zooms into clusters or selects an unclustered pin.
  Future<bool> handleMapClick(Point<double> screenPoint, LatLng coordinates) async {
    if (_disposed || !_initialized) return false;

    final clusterFeatures = await _controller.queryRenderedFeatures(
      screenPoint,
      [clusterLayerId],
      null,
    );
    if (clusterFeatures.isNotEmpty) {
      final currentZoom = _controller.cameraPosition?.zoom ?? 12.0;
      final targetZoom = min(currentZoom + 2.0, LowRamConfig.maxMapZoom);
      await _controller.animateCamera(
        CameraUpdate.newLatLngZoom(coordinates, targetZoom),
      );
      return true;
    }

    final pinFeatures = await _controller.queryRenderedFeatures(
      screenPoint,
      [unclusteredLayerId, unclusteredLabelLayerId],
      null,
    );
    if (pinFeatures.isNotEmpty) {
      final first = pinFeatures.first;
      if (first is Map) {
        final props = first['properties'];
        if (props is Map && props['id'] != null) {
          onPinSelected?.call(props['id'].toString());
          return true;
        }
      }
    }

    if (_showPois) {
      final poiFeatures = await _controller.queryRenderedFeatures(
        screenPoint,
        [poiCircleLayerId, poiLabelLayerId],
        null,
      );
      if (poiFeatures.isNotEmpty) {
        final first = poiFeatures.first;
        if (first is Map) {
          final props = first['properties'];
          if (props is Map && props['id'] != null) {
            onLandmarkSelected?.call(props['id'].toString());
            return true;
          }
        }
      }
    }
    return false;
  }

  /// Converts [PlaceLandmark] POIs into a GeoJSON FeatureCollection.
  static Map<String, dynamic> landmarksToGeoJson(List<PlaceLandmark> items) {
    return {
      'type': 'FeatureCollection',
      'features': items
          .map(
            (lm) => {
              'type': 'Feature',
              'id': lm.id,
              'geometry': {
                'type': 'Point',
                'coordinates': [lm.lng, lm.lat],
              },
              'properties': {
                'id': lm.id,
                'name': lm.name,
                'place_type': lm.placeType,
              },
            },
          )
          .toList(growable: false),
    };
  }

  /// Converts Drift [HousePin] rows into a GeoJSON FeatureCollection.
  static Map<String, dynamic> pinsToGeoJson(List<HousePin> pins) {
    return {
      'type': 'FeatureCollection',
      'features': pins
          .map(
            (p) => {
              'type': 'Feature',
              'id': p.id,
              'geometry': {
                'type': 'Point',
                'coordinates': [p.lng, p.lat],
              },
              'properties': {
                'id': p.id,
                'house_no': p.houseNo,
                'label': [
                  p.houseNo,
                  if (p.moo.trim().isNotEmpty) 'ม.${p.moo.trim()}',
                  if (p.subdistrict.trim().isNotEmpty) 'ต.${p.subdistrict.trim()}',
                ].join(' '),
                'moo': p.moo,
                'subdistrict': p.subdistrict,
                'district': p.district,
                'zone_code': p.zoneCode ?? '',
                'visit_status': p.visitStatus,
                'sync_status': p.syncStatus,
              },
            },
          )
          .toList(growable: false),
    };
  }

  /// Estimates an approximate Web Mercator zoom level from the visible
  /// longitude span as a fallback when `controller.cameraPosition` is null.
  static double _estimateZoomFromBounds(double west, double east) {
    final span = (east - west).abs();
    if (span <= 0.0001) return 16.0;
    return (log(360.0 / span) / ln2).clamp(1.0, 20.0);
  }

  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }
}
