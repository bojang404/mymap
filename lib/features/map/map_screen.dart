import 'dart:math';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../core/config/low_ram_config.dart';
import '../../core/db/app_database.dart';
import '../../core/io/google_maps_io_service.dart';
import '../../core/map/map_pack_manager.dart';
import '../../core/routing/route_service.dart';
import '../navigation/in_app_nav_controller.dart';
import '../pins/pin_editor_sheet.dart';
import '../routing/multi_stop_sheet.dart';
import 'viewport_pin_loader.dart';

class MapFocusRequest {
  const MapFocusRequest({
    required this.lat,
    required this.lng,
    this.zoom = 14.5,
    this.label,
  });

  final double lat;
  final double lng;
  final double zoom;
  final String? label;
}

/// Outdoor-friendly, one-hand MapLibre screen with a floating search bar,
/// compact status/zone filters, My Location GPS button, and quick pinning.
class MapScreen extends StatefulWidget {
  const MapScreen({
    super.key,
    required this.db,
    required this.packManager,
    this.packVersion = 0,
    this.onOpenPackManager,
    this.onOpenSearch,
    this.onSyncTap,
    this.syncing = false,
    this.focusRequest,
  });

  final AppDatabase db;
  final MapPackManager packManager;
  final int packVersion;
  final VoidCallback? onOpenPackManager;
  final VoidCallback? onOpenSearch;
  final VoidCallback? onSyncTap;
  final bool syncing;
  final ValueListenable<MapFocusRequest?>? focusRequest;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final _mapsIo = GoogleMapsIoService();
  final _routeService = RouteService();
  MapLibreMapController? _controller;
  ViewportPinLoader? _loader;
  ActiveMapStyle? _activeStyle;
  int _visiblePinCount = 0;
  bool _isCapped = false;
  String? _selectedZone;
  String? _selectedVisitStatus; // null = all, 'PENDING_VISIT', 'VISITED'
  bool _satelliteMode = false;
  bool _showPois = false;
  CameraPosition? _savedCamera;
  bool _myLocationEnabled = false;
  bool _locatingGps = false;
  bool _crosshairMode = false;
  LatLng? _crosshairTarget;
  bool _routing = false;
  Position? _lastGpsPosition;
  RouteEstimate? _activeRoute;
  String _activeRouteLabel = '';
  LatLng? _activeRouteTarget;
  List<(double lat, double lng)>? _activeMultiStops;
  InAppNavController? _navController;
  bool _followNavCamera = true;

  @override
  void initState() {
    super.initState();
    widget.focusRequest?.addListener(_onFocusRequested);
    _loadActiveStyle();
  }

  @override
  void didUpdateWidget(covariant MapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusRequest != widget.focusRequest) {
      oldWidget.focusRequest?.removeListener(_onFocusRequested);
      widget.focusRequest?.addListener(_onFocusRequested);
    }
    if (oldWidget.packVersion != widget.packVersion) {
      _loader?.dispose();
      _loader = null;
      _controller = null;
      _loadActiveStyle();
    }
  }

  @override
  void dispose() {
    widget.focusRequest?.removeListener(_onFocusRequested);
    _navController?.dispose();
    _loader?.dispose();
    super.dispose();
  }

  Future<void> _onFocusRequested() async {
    final req = widget.focusRequest?.value;
    final ctrl = _controller;
    if (req == null || ctrl == null) return;
    final clampedZoom = min(req.zoom, LowRamConfig.maxMapZoom);
    await ctrl.animateCamera(
      CameraUpdate.newLatLngZoom(LatLng(req.lat, req.lng), clampedZoom),
    );
  }

  Future<void> _loadActiveStyle() async {
    final style = await widget.packManager.prepareActiveStyle(
      satelliteMode: _satelliteMode,
    );
    if (!mounted) return;
    setState(() => _activeStyle = style);
  }

  Future<void> _toggleSatelliteMode() async {
    _savedCamera = _controller?.cameraPosition ?? _savedCamera;
    _loader?.dispose();
    _loader = null;
    _controller = null;
    setState(() => _satelliteMode = !_satelliteMode);
    await _loadActiveStyle();
  }

  Future<void> _toggleShowPois() async {
    final next = !_showPois;
    setState(() => _showPois = next);
    await _loader?.setShowPois(next);
    if (next && mounted && (_controller?.cameraPosition?.zoom ?? 0) < 12.5) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('เปิดจุดสถานที่สำคัญแล้ว — ซูมเข้าเพื่อดูวัด โรงเรียน ปั๊มน้ำมัน และร้านสะดวกซื้อ'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  void _onMapCreated(MapLibreMapController controller) {
    _controller = controller;
    _loader?.dispose();
    _loader = ViewportPinLoader(
      db: widget.db,
      controller: controller,
      onPinSelected: _showPinBottomSheet,
      onLandmarkSelected: _showLandmarkBottomSheet,
      onStatsChanged: (count, capped) {
        if (!mounted) return;
        setState(() {
          _visiblePinCount = count;
          _isCapped = capped;
        });
      },
    );
  }

  Future<void> _navigateDirectlyTo({
    required double toLat,
    required double toLng,
    required String label,
  }) async {
    await _showRouteTo(toLat: toLat, toLng: toLng, label: label);
    if (mounted && _activeRoute != null) {
      await _startInAppNavigation();
    }
  }

  Future<void> _showLandmarkBottomSheet(String landmarkId) async {
    final lm = await widget.db.getLandmarkById(landmarkId);
    if (lm == null || !mounted) return;
    final catLabel = switch (lm.placeType) {
      'justice' => 'หน่วยงานยุติธรรม / ศาล / อัยการ / เรือนจำ',
      'government' => 'สถานที่ราชการ',
      'temple' => 'วัด / ศาสนสถาน',
      'school' => 'โรงเรียน / สถานศึกษา',
      'fuel' => 'ปั๊มน้ำมัน',
      'hospital' => 'โรงพยาบาล / คลินิก',
      'market' => 'ห้าง / ตลาด / 7-11 / ATM',
      'cafe' => 'คาเฟ่ / ร้านกาแฟ',
      _ => lm.placeType,
    };

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(lm.name, style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(
                '$catLabel${lm.nameEn.isNotEmpty ? ' · ${lm.nameEn}' : ''}',
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
              const SizedBox(height: 4),
              Text(
                'พิกัด: ${lm.lat.toStringAsFixed(6)}, ${lm.lng.toStringAsFixed(6)}',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1B5E20)),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _navigateDirectlyTo(toLat: lm.lat, toLng: lm.lng, label: lm.name);
                      },
                      icon: const Icon(Icons.navigation, size: 18),
                      label: const Text('นำทางในแอป'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        _mapsIo.openInGoogleMaps(
                          lat: lm.lat,
                          lng: lm.lng,
                          label: lm.name,
                          navigationMode: true,
                        );
                      },
                      icon: const Icon(Icons.map_outlined, size: 18),
                      label: const Text('Google Maps'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _sheetQuickAction(
                    icon: Icons.alt_route,
                    label: 'ดูเส้นทาง',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _showRouteTo(toLat: lm.lat, toLng: lm.lng, label: lm.name);
                    },
                  ),
                  _sheetQuickAction(
                    icon: Icons.share_outlined,
                    label: 'แชร์ LINE',
                    onTap: () => _mapsIo.shareLocationLink(
                      lat: lm.lat,
                      lng: lm.lng,
                      title: lm.name,
                      note: catLabel,
                    ),
                  ),
                  _sheetQuickAction(
                    icon: Icons.copy,
                    label: 'คัดลอกพิกัด',
                    onTap: () => _copyCoords(lm.lat, lm.lng),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<Position?> _getCurrentPosition() async {
    final enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('กรุณาเปิด GPS (Location) บนมือถือ')),
        );
      }
      return null;
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm != LocationPermission.always && perm != LocationPermission.whileInUse) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ไม่ได้รับสิทธิ์เข้าถึงตำแหน่ง GPS')),
        );
      }
      return null;
    }
    final pos = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 10),
      ),
    );
    _lastGpsPosition = pos;
    return pos;
  }

  Future<void> _showRouteTo({
    required double toLat,
    required double toLng,
    required String label,
  }) async {
    setState(() => _routing = true);
    try {
      Position? pos = _lastGpsPosition;
      if (pos == null) {
        try {
          pos = await _getCurrentPosition();
        } catch (_) {}
      }
      final cam = _controller?.cameraPosition?.target;
      final fromLat = pos?.latitude ?? cam?.latitude ?? _activeStyle?.pack.centerLat ?? 15.89;
      final fromLng = pos?.longitude ?? cam?.longitude ?? _activeStyle?.pack.centerLng ?? 102.63;

      final estimate = await _routeService.calculateRoute(
        fromLat: fromLat,
        fromLng: fromLng,
        toLat: toLat,
        toLng: toLng,
      );
      if (!mounted) return;
      setState(() {
        _activeRoute = estimate;
        _activeRouteLabel = label;
        _activeRouteTarget = LatLng(toLat, toLng);
      });
      await _loader?.setRoutePolyline(estimate.polyline);

      final south = min(fromLat, toLat);
      final north = max(fromLat, toLat);
      final west = min(fromLng, toLng);
      final east = max(fromLng, toLng);
      if ((north - south).abs() > 0.0005 || (east - west).abs() > 0.0005) {
        await _controller?.animateCamera(
          CameraUpdate.newLatLngBounds(
            LatLngBounds(
              southwest: LatLng(south, west),
              northeast: LatLng(north, east),
            ),
            left: 48,
            right: 48,
            top: 140,
            bottom: 180,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _routing = false);
    }
  }

  Future<void> _copyCoords(double lat, double lng) async {
    final text = '${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}';
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('คัดลอกพิกัด $text แล้ว')),
      );
    }
  }

  Future<void> _enterCrosshairMode() async {
    final cam = _controller?.cameraPosition?.target;
    setState(() {
      _crosshairMode = true;
      _crosshairTarget = cam ??
          LatLng(
            _activeStyle?.pack.centerLat ?? 15.89,
            _activeStyle?.pack.centerLng ?? 102.63,
          );
    });
  }

  Future<void> _confirmCrosshairPin() async {
    final cam = _controller?.cameraPosition?.target ?? _crosshairTarget;
    if (cam == null) return;
    setState(() => _crosshairMode = false);
    final saved = await PinEditorSheet.show(
      context,
      db: widget.db,
      initialLat: cam.latitude,
      initialLng: cam.longitude,
    );
    if (saved == true) {
      await _loader?.refreshNow();
    }
  }

  Future<void> _openMultiStopPlanner() async {
    final cam = _controller?.cameraPosition?.target;
    final res = await MultiStopSheet.show(
      context,
      db: widget.db,
      initialOriginLat: _lastGpsPosition?.latitude ?? cam?.latitude,
      initialOriginLng: _lastGpsPosition?.longitude ?? cam?.longitude,
    );
    if (res == null || res.orderedPins.isEmpty || !mounted) return;

    final pts = <(double, double)>[
      (res.originLat, res.originLng),
      ...res.orderedPins.map((p) => (p.lat, p.lng)),
    ];
    final estimate = RouteEstimate(
      distanceKm: res.totalDistanceKm,
      durationMinutes: res.totalMinutes,
      isOfflineEstimate: true,
      polyline: pts,
      routeSummary: 'ลำดับ: ${res.orderedPins.map((p) => p.houseNo).join(' → ')}',
    );
    setState(() {
      _activeRoute = estimate;
      _activeRouteLabel = 'เส้นทาง ${res.orderedPins.length} หลัง';
      _activeRouteTarget = LatLng(res.orderedPins.last.lat, res.orderedPins.last.lng);
      _activeMultiStops = res.orderedPins.map((p) => (p.lat, p.lng)).toList();
    });
    await _loader?.setRoutePolyline(pts);

    var south = pts.first.$1;
    var north = pts.first.$1;
    var west = pts.first.$2;
    var east = pts.first.$2;
    for (final pt in pts) {
      south = min(south, pt.$1);
      north = max(north, pt.$1);
      west = min(west, pt.$2);
      east = max(east, pt.$2);
    }
    if ((north - south).abs() > 0.0005 || (east - west).abs() > 0.0005) {
      await _controller?.animateCamera(
        CameraUpdate.newLatLngBounds(
          LatLngBounds(southwest: LatLng(south, west), northeast: LatLng(north, east)),
          left: 48,
          right: 48,
          top: 140,
          bottom: 180,
        ),
      );
    }
  }

  Future<void> _startInAppNavigation() async {
    final route = _activeRoute;
    if (route == null) return;

    // Ensure location permission before streaming GPS.
    final pos = await _getCurrentPosition();
    if (!mounted) return;

    _navController?.dispose();
    final nav = InAppNavController(
      route: route,
      destinationLabel: _activeRouteLabel,
      onPositionUpdated: (lat, lng, heading) {
        if (!mounted || !_followNavCamera) return;
        _controller?.animateCamera(
          CameraUpdate.newCameraPosition(
            CameraPosition(
              target: LatLng(lat, lng),
              zoom: 16.5,
              bearing: heading > 0 ? heading : 0,
            ),
          ),
        );
      },
    );

    setState(() {
      _navController = nav;
      _followNavCamera = true;
      _myLocationEnabled = true;
    });
    await nav.start();
    if (pos != null) {
      nav.updatePosition(pos.latitude, pos.longitude, heading: pos.heading);
    }
  }

  void _stopInAppNavigation() {
    _navController?.dispose();
    setState(() {
      _navController = null;
      _followNavCamera = true;
    });
  }

  Future<void> _clearActiveRoute() async {
    _navController?.dispose();
    setState(() {
      _navController = null;
      _activeRoute = null;
      _activeRouteLabel = '';
      _activeRouteTarget = null;
      _activeMultiStops = null;
    });
    await _loader?.clearRoute();
  }

  Future<void> _goToMyLocation() async {
    setState(() => _locatingGps = true);
    try {
      final pos = await _getCurrentPosition();
      if (pos == null || !mounted) return;
      if (!_myLocationEnabled) {
        setState(() => _myLocationEnabled = true);
      }
      await _controller?.animateCamera(
        CameraUpdate.newLatLngZoom(LatLng(pos.latitude, pos.longitude), 16.0),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('จับตำแหน่ง GPS ไม่สำเร็จ: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _locatingGps = false);
    }
  }

  Future<void> _addPinFromGps() async {
    double? lat;
    double? lng;
    double? accuracy;

    setState(() => _locatingGps = true);
    try {
      final pos = await _getCurrentPosition();
      if (pos != null) {
        lat = pos.latitude;
        lng = pos.longitude;
        accuracy = pos.accuracy;
      }
    } catch (_) {
      // Fall back to map center when indoors.
    } finally {
      if (mounted) setState(() => _locatingGps = false);
    }

    final cam = _controller?.cameraPosition?.target;
    lat ??= cam?.latitude ?? _activeStyle?.pack.centerLat ?? 15.89;
    lng ??= cam?.longitude ?? _activeStyle?.pack.centerLng ?? 102.63;

    if (!mounted) return;
    final saved = await PinEditorSheet.show(
      context,
      db: widget.db,
      initialLat: lat,
      initialLng: lng,
      initialAccuracy: accuracy,
    );
    if (saved == true) {
      await _loader?.refreshNow();
    }
  }

  Future<void> _addPinAtCoords(LatLng coords) async {
    final saved = await PinEditorSheet.show(
      context,
      db: widget.db,
      initialLat: coords.latitude,
      initialLng: coords.longitude,
    );
    if (saved == true) {
      await _loader?.refreshNow();
    }
  }

  Future<void> _setVisitStatusFilter(String? status) async {
    setState(() => _selectedVisitStatus = status);
    await _loader?.setVisitStatusFilter(status);
  }

  Future<void> _openZonePicker() async {
    final picked = await showModalBottomSheet<String?>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('เลือกโซนที่ต้องการแสดง', style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('ทุกโซน'),
                    selected: _selectedZone == null,
                    onSelected: (_) => Navigator.of(ctx).pop('__ALL__'),
                  ),
                  ...kZoneCodes.map(
                    (z) => ChoiceChip(
                      label: Text(z),
                      selected: _selectedZone == z,
                      onSelected: (_) => Navigator.of(ctx).pop(z),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null) return;
    final nextZone = picked == '__ALL__' ? null : picked;
    setState(() => _selectedZone = nextZone);
    await _loader?.setZoneFilter(nextZone);
  }

  Future<void> _showPinBottomSheet(String pinId) async {
    final pin = await widget.db.getPinById(pinId);
    if (pin == null || !mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'บ้านเลขที่ ${pin.houseNo}${pin.moo.isNotEmpty ? ' ม.${pin.moo}' : ''}',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'แก้ไขหมุด',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      final edited = await PinEditorSheet.show(
                        context,
                        db: widget.db,
                        existingPin: pin,
                      );
                      if (edited == true) {
                        await _loader?.refreshNow();
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${pin.roadOrSoi.isNotEmpty ? '${pin.roadOrSoi} ' : ''}'
                'ต.${pin.subdistrict} อ.${pin.district} จ.${pin.province}'
                '${pin.zoneCode != null && pin.zoneCode!.isNotEmpty ? ' · โซน ${pin.zoneCode}' : ''}',
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(pin.visitStatus == 'VISITED' ? 'เยี่ยมแล้ว' : 'รอเยี่ยม'),
                  ),
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(pin.syncStatus == 'SYNCED' ? 'ซิงก์แล้ว' : pin.syncStatus),
                  ),
                ],
              ),
              if (pin.note.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('หมายเหตุ: ${pin.note}'),
              ],
              if (_lastGpsPosition != null) ...[
                const SizedBox(height: 6),
                Text(
                  'ระยะทางจากคุณ: ${_routeService.estimateOffline(
                    fromLat: _lastGpsPosition!.latitude,
                    fromLng: _lastGpsPosition!.longitude,
                    toLat: pin.lat,
                    toLng: pin.lng,
                  ).badgeText}',
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: Theme.of(ctx).colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1B5E20)),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _navigateDirectlyTo(
                          toLat: pin.lat,
                          toLng: pin.lng,
                          label: 'บ้านเลขที่ ${pin.houseNo}',
                        );
                      },
                      icon: const Icon(Icons.navigation, size: 18),
                      label: const Text('นำทางในแอป'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        _mapsIo.openInGoogleMaps(
                          lat: pin.lat,
                          lng: pin.lng,
                          label: 'บ้านเลขที่ ${pin.houseNo}',
                          navigationMode: true,
                        );
                      },
                      icon: const Icon(Icons.map_outlined, size: 18),
                      label: const Text('Google Maps'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  if (pin.visitStatus != 'VISITED')
                    _sheetQuickAction(
                      icon: Icons.check_circle_outline,
                      label: 'เยี่ยมแล้ว',
                      onTap: () async {
                        await (widget.db.update(widget.db.housePins)
                              ..where((t) => t.id.equals(pin.id)))
                            .write(
                          HousePinsCompanion(
                            visitStatus: const Value('VISITED'),
                            syncStatus: const Value('PENDING'),
                            updatedAt: Value(DateTime.now().toUtc()),
                          ),
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        await _loader?.refreshNow();
                      },
                    ),
                  _sheetQuickAction(
                    icon: Icons.alt_route,
                    label: 'ดูเส้นทาง',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _showRouteTo(
                        toLat: pin.lat,
                        toLng: pin.lng,
                        label: 'บ้านเลขที่ ${pin.houseNo}',
                      );
                    },
                  ),
                  _sheetQuickAction(
                    icon: Icons.share_outlined,
                    label: 'แชร์ LINE',
                    onTap: () => _mapsIo.shareLocationLink(
                      lat: pin.lat,
                      lng: pin.lng,
                      title: 'บ้านเลขที่ ${pin.houseNo}${pin.moo.isNotEmpty ? ' ม.${pin.moo}' : ''}',
                      note: 'ต.${pin.subdistrict} อ.${pin.district} ${pin.note}'.trim(),
                    ),
                  ),
                  _sheetQuickAction(
                    icon: Icons.copy,
                    label: 'คัดลอกพิกัด',
                    onTap: () => _copyCoords(pin.lat, pin.lng),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeStyle = _activeStyle;
    if (activeStyle == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final pendingFocus = widget.focusRequest?.value;
    final initLat = pendingFocus?.lat ?? _savedCamera?.target.latitude ?? activeStyle.pack.centerLat;
    final initLng = pendingFocus?.lng ?? _savedCamera?.target.longitude ?? activeStyle.pack.centerLng;
    final initZoom = min(
      pendingFocus?.zoom ?? _savedCamera?.zoom ?? activeStyle.pack.defaultZoom,
      LowRamConfig.maxMapZoom,
    );

    return Stack(
      children: [
        MapLibreMap(
          key: ValueKey('${activeStyle.pack.id}_${widget.packVersion}_sat$_satelliteMode'),
          styleString: activeStyle.stylePath,
          initialCameraPosition: CameraPosition(
            target: LatLng(initLat, initLng),
            zoom: initZoom,
          ),
          minMaxZoomPreference: MinMaxZoomPreference(6.0, LowRamConfig.effectiveMaxMapZoom),
          myLocationEnabled: _myLocationEnabled,
          tiltGesturesEnabled: false,
          rotateGesturesEnabled: false,
          onMapCreated: _onMapCreated,
          onStyleLoadedCallback: () async {
            await _loader?.initializeLayers();
            if (_selectedZone != null) {
              await _loader?.setZoneFilter(_selectedZone);
            }
            if (_selectedVisitStatus != null) {
              await _loader?.setVisitStatusFilter(_selectedVisitStatus);
            }
            if (_showPois) {
              await _loader?.setShowPois(true);
            }
            if (_activeRoute != null) {
              await _loader?.setRoutePolyline(_activeRoute!.polyline);
            }
          },
          onCameraIdle: () {
            _loader?.onCameraIdle();
            if (_crosshairMode) {
              final target = _controller?.cameraPosition?.target;
              if (target != null && mounted) {
                setState(() => _crosshairTarget = target);
              }
            }
          },
          onMapClick: (Point<double> point, LatLng coords) {
            _loader?.handleMapClick(point, coords);
          },
          onMapLongClick: (Point<double> point, LatLng coords) {
            _addPinAtCoords(coords);
          },
        ),
        // Top UI: either Live Turn-by-Turn Navigation Banner OR Floating Search Bar
        if (_navController != null)
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: ListenableBuilder(
                listenable: _navController!,
                builder: (ctx, _) {
                  final nav = _navController!;
                  final step = nav.currentStep;
                  return Material(
                    elevation: 5,
                    borderRadius: BorderRadius.circular(16),
                    color: const Color(0xFF1B5E20),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      child: Row(
                        children: [
                          Icon(
                            _maneuverIcon(step),
                            color: Colors.white,
                            size: 36,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  nav.arrived
                                      ? 'ถึงปลายทางแล้ว!'
                                      : nav.formattedDistanceToNext,
                                  style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                      ),
                                ),
                                Text(
                                  step?.instructionTh ?? 'มุ่งหน้าสู่ $_activeRouteLabel',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                                        color: Colors.white.withValues(alpha: 0.92),
                                      ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: nav.voiceEnabled ? 'ปิดเสียงนำทาง' : 'เปิดเสียงนำทาง',
                            onPressed: nav.toggleVoice,
                            icon: Icon(
                              nav.voiceEnabled ? Icons.volume_up : Icons.volume_off,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          )
        else
          SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Material(
                  elevation: 3,
                  borderRadius: BorderRadius.circular(28),
                  color: Theme.of(context).colorScheme.surface,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(28),
                    onTap: widget.onOpenSearch,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      child: Row(
                        children: [
                          const Icon(Icons.search, size: 22),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'ค้นหาหมู่บ้าน, วัด, โรงเรียน, ปั๊ม, บ้านเลขที่...',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'แพ็คแผนที่ออฟไลน์',
                            visualDensity: VisualDensity.compact,
                            onPressed: widget.onOpenPackManager,
                            icon: const Icon(Icons.layers_outlined, size: 20),
                          ),
                          StreamBuilder<List<HousePin>>(
                            stream: (widget.db.select(widget.db.housePins)
                                  ..where((t) => t.syncStatus.equals('PENDING')))
                                .watch(),
                            builder: (context, snap) {
                              final pendingCount = snap.data?.length ?? 0;
                              return IconButton(
                                tooltip: pendingCount > 0
                                    ? 'ซิงก์ข้อมูล (รอส่ง $pendingCount รายการ)'
                                    : 'ซิงก์ข้อมูล',
                                visualDensity: VisualDensity.compact,
                                onPressed: widget.syncing ? null : widget.onSyncTap,
                                icon: widget.syncing
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : Badge(
                                        isLabelVisible: pendingCount > 0,
                                        backgroundColor: Colors.orange.shade800,
                                        label: Text('$pendingCount'),
                                        child: const Icon(Icons.sync, size: 20),
                                      ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _filterChip('ทั้งหมด', _selectedVisitStatus == null, () => _setVisitStatusFilter(null)),
                      const SizedBox(width: 6),
                      _filterChip(
                        'รอเยี่ยม',
                        _selectedVisitStatus == 'PENDING_VISIT',
                        () => _setVisitStatusFilter('PENDING_VISIT'),
                      ),
                      const SizedBox(width: 6),
                      _filterChip(
                        'เยี่ยมแล้ว',
                        _selectedVisitStatus == 'VISITED',
                        () => _setVisitStatusFilter('VISITED'),
                      ),
                      const SizedBox(width: 6),
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.filter_alt_outlined, size: 16),
                        label: Text(_selectedZone == null ? 'โซน: ทั้งหมด ▾' : 'โซน: $_selectedZone ▾'),
                        onPressed: _openZonePicker,
                      ),
                      const SizedBox(width: 6),
                      FilterChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.place_outlined, size: 16),
                        label: const Text('จุดสำคัญ'),
                        selected: _showPois,
                        onSelected: (_) => _toggleShowPois(),
                      ),
                      const SizedBox(width: 6),
                      FilterChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.satellite_alt_outlined, size: 16),
                        label: const Text('ดาวเทียม'),
                        selected: _satelliteMode,
                        onSelected: (_) => _toggleSatelliteMode(),
                      ),
                      const SizedBox(width: 6),
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.route_outlined, size: 16),
                        label: const Text('วิ่งหลายหลัง'),
                        onPressed: _openMultiStopPlanner,
                      ),
                    ],
                  ),
                ),
                if (!activeStyle.hasOfflineTiles)
                  Card(
                    margin: const EdgeInsets.only(top: 6),
                    color: Theme.of(context).colorScheme.secondaryContainer,
                    child: ListTile(
                      dense: true,
                      title: Text('ยังไม่ได้นำเข้าไฟล์ ${activeStyle.pack.fileName}'),
                      trailing: TextButton(
                        onPressed: widget.onOpenPackManager,
                        child: const Text('จัดการแพ็ค'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        // Bottom In-App Navigation bar (when active) OR Active Route summary banner
        if (_navController != null)
          Positioned(
            left: 12,
            right: 12,
            bottom: 16,
            child: ListenableBuilder(
              listenable: _navController!,
              builder: (ctx, _) {
                final nav = _navController!;
                return Card(
                  elevation: 5,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                nav.arrived
                                    ? 'ถึง $_activeRouteLabel แล้ว'
                                    : '${nav.formattedRemainingDuration} (${nav.formattedRemainingDistance})',
                                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                                      color: const Color(0xFF1B5E20),
                                      fontWeight: FontWeight.bold,
                                    ),
                              ),
                              Text(
                                _activeRouteLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(ctx).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        IconButton.filledTonal(
                          tooltip: 'ล็อกกล้องตามรถ',
                          onPressed: () {
                            setState(() => _followNavCamera = true);
                            _goToMyLocation();
                          },
                          icon: const Icon(Icons.my_location, size: 18),
                        ),
                        const SizedBox(width: 6),
                        FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
                          onPressed: _stopInAppNavigation,
                          child: const Text('จบ'),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          )
        else if (_activeRoute != null || _routing)
          Positioned(
            left: 12,
            right: 12,
            bottom: 84,
            child: Card(
              elevation: 4,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                child: _routing
                    ? const Row(
                        children: [
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          SizedBox(width: 12),
                          Text('กำลังคำนวณเส้นทางหลวงหลัก...'),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.alt_route, color: Color(0xFF1565C0)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '$_activeRouteLabel · ${_activeRoute!.badgeText}',
                                      style: Theme.of(context).textTheme.titleSmall,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (_activeRoute!.routeSummary.isNotEmpty)
                                      Text(
                                        _activeRoute!.routeSummary,
                                        style: Theme.of(context).textTheme.bodySmall,
                                      ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'ปิดเส้นทาง',
                                onPressed: _clearActiveRoute,
                                icon: const Icon(Icons.close, size: 18),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF1B5E20),
                                  ),
                                  onPressed: _startInAppNavigation,
                                  icon: const Icon(Icons.navigation, size: 18),
                                  label: const Text('เริ่มนำทางในแอป'),
                                ),
                              ),
                              if (_activeRouteTarget != null) ...[
                                const SizedBox(width: 8),
                                OutlinedButton.icon(
                                  onPressed: () {
                                    if (_activeMultiStops != null && _activeMultiStops!.length > 1) {
                                      _mapsIo.openMultiStopInGoogleMaps(
                                        stops: _activeMultiStops!,
                                        originLat: _lastGpsPosition?.latitude,
                                        originLng: _lastGpsPosition?.longitude,
                                      );
                                    } else {
                                      _mapsIo.openInGoogleMaps(
                                        lat: _activeRouteTarget!.latitude,
                                        lng: _activeRouteTarget!.longitude,
                                        label: _activeRouteLabel,
                                        navigationMode: true,
                                      );
                                    }
                                  },
                                  icon: const Icon(Icons.map_outlined, size: 18),
                                  label: const Text('Maps'),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
              ),
            ),
          ),
        // Center Crosshair overlay when aiming a pin drop (hidden during live navigation)
        if (_navController != null)
          const SizedBox.shrink()
        else if (_crosshairMode) ...[
          IgnorePointer(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.location_pin,
                    size: 44,
                    color: Colors.red.shade700,
                    shadows: const [Shadow(blurRadius: 6, color: Colors.black45)],
                  ),
                  const SizedBox(height: 44), // align pin tip with exact screen center
                ],
              ),
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 16,
            child: Card(
              elevation: 5,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'เลื่อนแผนที่ให้ปลายหมุดตรงหลังคาบ้าน'
                      '${_crosshairTarget != null ? ' (${_crosshairTarget!.latitude.toStringAsFixed(5)}, ${_crosshairTarget!.longitude.toStringAsFixed(5)})' : ''}',
                      style: Theme.of(context).textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        OutlinedButton(
                          onPressed: () => setState(() => _crosshairMode = false),
                          child: const Text('ยกเลิก'),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: _locatingGps ? null : _goToMyLocation,
                          icon: const Icon(Icons.my_location, size: 16),
                          label: const Text('GPS'),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _confirmCrosshairPin,
                            icon: const Icon(Icons.check, size: 18),
                            label: const Text('ยืนยันจุดนี้'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ] else ...[
          // Bottom-left compact status & legend pill
          Positioned(
            left: 12,
            bottom: 16,
            child: Material(
              elevation: 2,
              borderRadius: BorderRadius.circular(16),
              color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.92),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _isCapped ? '$_visiblePinCount+ หมุด' : '$_visiblePinCount หมุด',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    const SizedBox(width: 8),
                    _dot(const Color(0xFF0277BD)),
                    const Text(' รอเยี่ยม ', style: TextStyle(fontSize: 11)),
                    _dot(const Color(0xFF2E7D32)),
                    const Text(' เยี่ยมแล้ว ', style: TextStyle(fontSize: 11)),
                    _dot(const Color(0xFFF57C00)),
                    const Text(' รอซิงก์', style: TextStyle(fontSize: 11)),
                  ],
                ),
              ),
            ),
          ),
          // Bottom-right thumb-friendly controls: My Location + Crosshair Pin Drop
          Positioned(
            right: 16,
            bottom: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                FloatingActionButton.small(
                  heroTag: 'my_location_fab',
                  tooltip: 'ตำแหน่งของฉัน (GPS)',
                  onPressed: _locatingGps ? null : _goToMyLocation,
                  backgroundColor: Theme.of(context).colorScheme.surface,
                  foregroundColor: _myLocationEnabled
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.onSurface,
                  child: const Icon(Icons.my_location),
                ),
                const SizedBox(height: 10),
                FloatingActionButton.extended(
                  heroTag: 'add_pin_crosshair_fab',
                  onPressed: _enterCrosshairMode,
                  icon: const Icon(Icons.add_location_alt),
                  label: const Text('ปักหมุด'),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _filterChip(String label, bool selected, VoidCallback onTap) {
    return ChoiceChip(
      label: Text(label),
      visualDensity: VisualDensity.compact,
      selected: selected,
      onSelected: (_) => onTap(),
    );
  }

  IconData _maneuverIcon(RouteStep? step) {
    if (step == null) return Icons.navigation;
    if (step.maneuverType == 'arrive') return Icons.flag;
    return switch (step.modifier) {
      'left' || 'sharp left' => Icons.turn_left,
      'slight left' => Icons.turn_slight_left,
      'right' || 'sharp right' => Icons.turn_right,
      'slight right' => Icons.turn_slight_right,
      'uturn' => Icons.u_turn_left,
      _ => Icons.straight,
    };
  }

  Widget _sheetQuickAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 2),
            Text(label, style: const TextStyle(fontSize: 11)),
          ],
        ),
      ),
    );
  }

  Widget _dot(Color c) {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: c, shape: BoxShape.circle),
    );
  }
}
