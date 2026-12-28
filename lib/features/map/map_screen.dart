import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../../core/config/app_preferences.dart';
import '../../core/config/low_ram_config.dart';
import '../../core/court/court_allowance_calculator.dart';
import '../../core/court/village_leader_store.dart';
import '../../core/db/app_database.dart';
import '../../core/io/camera_photo_service.dart';
import '../../core/io/google_maps_io_service.dart';
import '../../core/io/pdf_report_service.dart';
import '../../core/map/map_pack_manager.dart';
import '../../core/routing/mission_queue_service.dart';
import '../../core/routing/route_service.dart';
import '../../core/routing/trip_log_service.dart';
import '../../core/search/smart_search_helper.dart';
import '../../core/search/voice_search_service.dart';
import '../../core/sync/supabase_sync_service.dart';
import '../navigation/in_app_nav_controller.dart';
import '../pins/photo_viewer_dialog.dart';
import '../pins/pin_editor_sheet.dart';
import '../pins/qr_share_sheet.dart';
import '../routing/court_delivery_checkin_sheet.dart';
import '../routing/mission_queue_sheet.dart';
import '../routing/multi_stop_sheet.dart';
import 'map_hud_widgets.dart';
import 'viewport_pin_loader.dart';

class MapFocusRequest {
  const MapFocusRequest({
    required this.lat,
    required this.lng,
    this.zoom = 14.5,
    this.label,
    this.startInAppNav = false,
    this.showActionSheet = false,
    this.landmarkId,
    this.pinId,
    this.missionStops,
  });

  final double lat;
  final double lng;
  final double zoom;
  final String? label;
  final bool startInAppNav;
  final bool showActionSheet;
  final String? landmarkId;
  final String? pinId;
  final List<MissionStop>? missionStops;
}

/// Outdoor-friendly, one-hand MapLibre screen with a floating search bar,
/// compact status/zone filters, My Location GPS button, and quick pinning.
class MapScreen extends StatefulWidget {
  const MapScreen({
    super.key,
    required this.db,
    required this.packManager,
    this.packVersion = 0,
    this.landmarksVersion = 0,
    this.onOpenPackManager,
    this.onOpenSearch,
    this.onVoiceSearch,
    this.onSyncTap,
    this.syncing = false,
    this.isOffline = false,
    this.focusRequest,
    this.onImportExcelMission,
  });

  final AppDatabase db;
  final MapPackManager packManager;
  final int packVersion;
  final int landmarksVersion;
  final VoidCallback? onOpenPackManager;
  final VoidCallback? onOpenSearch;
  final VoidCallback? onVoiceSearch;
  final VoidCallback? onSyncTap;
  final bool syncing;
  final bool isOffline;
  final ValueListenable<MapFocusRequest?>? focusRequest;
  final VoidCallback? onImportExcelMission;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> with WidgetsBindingObserver {
  final _mapsIo = GoogleMapsIoService();
  final _routeService = RouteService();
  final _voiceSearch = const VoiceSearchService();
  final _photoService = const CameraPhotoService();
  late final TripLogService _tripLogService;
  double _tripDistanceKm = 0.0;
  List<MissionStop> _missionQueue = const [];
  int _missionIndex = 0;
  int _missionVisitedCount = 0;
  int _missionNotHomeCount = 0;
  int _missionWaypointsDoneCount = 0;
  MapLibreMapController? _controller;
  ViewportPinLoader? _loader;
  ActiveMapStyle? _activeStyle;
  int _visiblePinCount = 0;
  bool _isCapped = false;
  String? _selectedZone;
  String? _selectedVisitStatus; // null = all, 'PENDING_VISIT', 'VISITED'
  String? _selectedDistrict;
  String? _selectedSubdistrict;
  String? _selectedAssignee;
  bool _satelliteMode = false;
  bool _darkMode = false;
  int _styleEpoch = 0;
  bool _showPois = true;
  Set<String> _enabledPoiCategories = Set<String>.from(AppPreferences.enabledPoiCategories);
  CameraPosition? _savedCamera;
  bool _myLocationEnabled = false;
  bool _locatingGps = false;
  String? _gpsIssueKind; // 'service_off', 'permission_denied', 'reduced_accuracy'
  bool _gpsIssueDismissed = false;
  MapPackStatus? _suggestedSwitchPack;
  String? _dismissedSwitchPackId;
  bool _crosshairMode = false;
  LatLng? _crosshairTarget;
  String? _crosshairAddress;
  HousePin? _movingPin;
  ({HousePin pin, double meters})? _nearbyPendingPin;
  String? _dismissedNearbyPinId;
  bool _routing = false;
  Position? _lastGpsPosition;
  RouteEstimate? _activeRoute;
  String _activeRouteLabel = '';
  LatLng? _activeRouteTarget;
  List<(double lat, double lng)>? _activeMultiStops;
  InAppNavController? _navController;
  bool _followNavCamera = true;
  bool _headingUpNav = true;
  double _cameraBearing = 0.0;
  double _cameraZoom = 12.0;
  double _cameraLat = 15.8150;
  Timer? _cameraSaveTimer;
  (double lat, double lng, double zoom)? _lastPersistedCam;
  MapFocusRequest? _lastHandledFocus;
  bool _hasCoreLandmarksUpdate = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tripLogService = TripLogService(widget.db);
    widget.focusRequest?.addListener(_onFocusRequested);
    _loadActiveStyle();
    unawaited(_restoreMissionQueue());
    unawaited(_checkStartupGpsHealth(allowPermissionPrompt: true));
    unawaited(_checkCoreLandmarksUpdateQuietly());
  }

  Future<void> _checkCoreLandmarksUpdateQuietly() async {
    if (widget.isOffline) return;
    try {
      final info = await widget.packManager.checkCoreLandmarksUpdate();
      if (mounted && info != null) {
        setState(() => _hasCoreLandmarksUpdate = info.hasUpdate);
      }
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_checkStartupGpsHealth(allowPermissionPrompt: false));
    }
  }

  Future<void> _checkStartupGpsHealth({required bool allowPermissionPrompt}) async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          setState(() {
            _gpsIssueKind = 'service_off';
            _gpsIssueDismissed = false;
          });
        }
        return;
      }

      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied && allowPermissionPrompt) {
        perm = await Geolocator.requestPermission();
      }
      if (perm != LocationPermission.always && perm != LocationPermission.whileInUse) {
        if (mounted) {
          setState(() {
            _gpsIssueKind = 'permission_denied';
            _gpsIssueDismissed = false;
          });
        }
        return;
      }

      LocationAccuracyStatus? accStatus;
      try {
        accStatus = await Geolocator.getLocationAccuracy();
      } catch (_) {}

      if (mounted) {
        setState(() {
          _myLocationEnabled = true;
          _gpsIssueKind = accStatus == LocationAccuracyStatus.reduced ? 'reduced_accuracy' : null;
        });
      }

      final last = await Geolocator.getLastKnownPosition();
      if (last != null) {
        _lastGpsPosition = last;
      }
      try {
        final fresh = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 8),
          ),
        );
        _lastGpsPosition = fresh;
      } catch (_) {}
    } catch (_) {
      // Safe no-op in unit tests without Geolocator channel.
    }
  }

  Future<void> _restoreMissionQueue() async {
    final saved = await MissionQueueService.load(widget.db);
    if (!mounted || saved == null || saved.isEmpty) return;
    setState(() {
      _missionQueue = saved.stops;
      _missionIndex = saved.currentIndex;
      _missionVisitedCount = saved.visitedCount;
      _missionNotHomeCount = saved.notHomeCount;
      _missionWaypointsDoneCount = saved.waypointsDoneCount;
    });
  }

  Future<void> _persistMissionQueue() async {
    await MissionQueueService.save(
      widget.db,
      MissionQueueState(
        stops: _missionQueue,
        currentIndex: _missionIndex,
        visitedCount: _missionVisitedCount,
        notHomeCount: _missionNotHomeCount,
        waypointsDoneCount: _missionWaypointsDoneCount,
      ),
    );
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
      unawaited(_checkCoreLandmarksUpdateQuietly());
    } else if (oldWidget.landmarksVersion != widget.landmarksVersion) {
      unawaited(_loader?.refreshNow(force: true));
      unawaited(_checkCoreLandmarksUpdateQuietly());
    }
    if (oldWidget.isOffline != widget.isOffline && _satelliteMode) {
      _savedCamera = _controller?.cameraPosition ?? _savedCamera;
      _loader?.dispose();
      _loader = null;
      _controller = null;
      unawaited(_loadActiveStyle());
    }
  }

  @override
  void dispose() {
    _cameraSaveTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.focusRequest?.removeListener(_onFocusRequested);
    _tripLogService.dispose();
    _navController?.dispose();
    _loader?.dispose();
    super.dispose();
  }

  Future<void> _onFocusRequested() async {
    final req = widget.focusRequest?.value;
    final ctrl = _controller;
    if (req == null || ctrl == null || identical(req, _lastHandledFocus)) return;
    _lastHandledFocus = req;
    if (req.missionStops != null && req.missionStops!.isNotEmpty) {
      await _activateMissionStops(req.missionStops!);
      return;
    }
    final clampedZoom = min(req.zoom, LowRamConfig.maxMapZoom);
    await ctrl.animateCamera(
      CameraUpdate.newLatLngZoom(LatLng(req.lat, req.lng), clampedZoom),
    );
    if (!mounted) return;
    if (req.startInAppNav) {
      await _navigateDirectlyTo(
        toLat: req.lat,
        toLng: req.lng,
        label: req.label ?? 'ปลายทาง',
      );
    } else if (req.landmarkId != null) {
      await _showLandmarkBottomSheet(req.landmarkId!);
    } else if (req.pinId != null) {
      await _showPinBottomSheet(req.pinId!);
    } else if (req.showActionSheet) {
      await _showLocationActionSheet(
        lat: req.lat,
        lng: req.lng,
        label: req.label ?? 'พิกัดที่เลือก',
      );
    }
  }

  Future<void> _checkSuggestedMapPack(LatLng target) async {
    final active = _activeStyle;
    if (active == null || _satelliteMode) return;
    bool inBounds(List<double> b, LatLng pt) =>
        b.length >= 4 &&
        pt.longitude >= b[0] &&
        pt.latitude >= b[1] &&
        pt.longitude <= b[2] &&
        pt.latitude <= b[3];

    if (inBounds(active.pack.bounds, target)) {
      if (_suggestedSwitchPack != null && mounted) {
        setState(() => _suggestedSwitchPack = null);
      }
      return;
    }

    final statuses = await widget.packManager.listPackStatuses();
    // Prefer an installed pack covering target; otherwise first catalog pack covering target
    MapPackStatus? bestInstalled;
    MapPackStatus? bestCatalog;
    for (final st in statuses) {
      if (st.spec.id == active.pack.id) continue;
      if (!inBounds(st.spec.bounds, target)) continue;
      if (st.installed) {
        bestInstalled ??= st;
        if (st.spec.id == 'kk_province') bestInstalled = st;
      } else {
        bestCatalog ??= st;
        if (st.spec.id == 'kk_province') bestCatalog = st;
      }
    }
    final candidate = bestInstalled ?? bestCatalog;
    if (!mounted) return;
    if (candidate == null || candidate.spec.id == _dismissedSwitchPackId) {
      if (_suggestedSwitchPack != null) setState(() => _suggestedSwitchPack = null);
      return;
    }
    if (_suggestedSwitchPack?.spec.id != candidate.spec.id) {
      setState(() => _suggestedSwitchPack = candidate);
    }
  }

  Future<void> _switchToPackInPlace(MapPackStatus packStatus) async {
    _savedCamera = _controller?.cameraPosition ?? _savedCamera;
    await widget.packManager.activatePack(packStatus.spec.id);
    _loader?.dispose();
    _loader = null;
    _controller = null;
    if (!mounted) return;
    setState(() {
      _suggestedSwitchPack = null;
      _dismissedSwitchPackId = null;
    });
    await _loadActiveStyle();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('สลับแผนที่ไปยัง "${packStatus.spec.nameTh}" แล้ว')),
      );
    }
  }

  Future<void> _loadActiveStyle() async {
    final style = await widget.packManager.prepareActiveStyle(
      satelliteMode: _satelliteMode,
      darkMode: _darkMode,
      satelliteOnline: !widget.isOffline,
    );
    if (!mounted) return;
    setState(() => _activeStyle = style);
  }

  Future<void> _setMapMode({required bool satellite, required bool dark}) async {
    if (_satelliteMode == satellite && _darkMode == dark) return;
    _savedCamera = _controller?.cameraPosition ?? _savedCamera;
    final style = await widget.packManager.prepareActiveStyle(
      satelliteMode: satellite,
      darkMode: dark,
      satelliteOnline: !widget.isOffline,
    );
    if (!mounted) return;
    _loader?.dispose();
    _loader = null;
    _controller = null;
    setState(() {
      _satelliteMode = satellite;
      _darkMode = dark;
      _activeStyle = style;
      _styleEpoch++;
    });
  }

  String get _mapLayerPillLabel {
    if (_satelliteMode) return 'ดาวเทียม';
    if (_darkMode) return 'กลางคืน';
    return 'ชั้นแผนที่';
  }

  Future<void> _openMapLayersSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          Widget modeCard({
            required IconData icon,
            required String title,
            required String subtitle,
            required bool selected,
            required VoidCallback onTap,
          }) {
            final scheme = Theme.of(ctx).colorScheme;
            return Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: onTap,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
                  decoration: BoxDecoration(
                    color: selected ? scheme.primaryContainer : scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: selected ? scheme.primary : scheme.outlineVariant,
                      width: selected ? 2 : 1,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        icon,
                        size: 26,
                        color: selected ? scheme.primary : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        title,
                        style: TextStyle(
                          fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                          color: selected ? scheme.primary : scheme.onSurface,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.layers_outlined, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        'ประเภทแผนที่และชั้นข้อมูล',
                        style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      modeCard(
                        icon: Icons.map_outlined,
                        title: 'ปกติ',
                        subtitle: 'ออฟไลน์',
                        selected: !_satelliteMode && !_darkMode,
                        onTap: () async {
                          Navigator.of(ctx).pop();
                          await _setMapMode(satellite: false, dark: false);
                        },
                      ),
                      const SizedBox(width: 8),
                      modeCard(
                        icon: Icons.dark_mode_outlined,
                        title: 'กลางคืน',
                        subtitle: 'ออฟไลน์',
                        selected: _darkMode && !_satelliteMode,
                        onTap: () async {
                          Navigator.of(ctx).pop();
                          await _setMapMode(satellite: false, dark: true);
                        },
                      ),
                      const SizedBox(width: 8),
                      modeCard(
                        icon: Icons.satellite_alt_outlined,
                        title: 'ดาวเทียม',
                        subtitle: 'ไฮบริด',
                        selected: _satelliteMode,
                        onTap: () async {
                          Navigator.of(ctx).pop();
                          await _setMapMode(satellite: true, dark: false);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Divider(height: 1),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.place_outlined),
                    title: const Text('จุดสถานที่สำคัญ (POI)'),
                    subtitle: const Text('วัด โรงเรียน ปั๊มน้ำมัน ราชการ 7-11 คาเฟ่'),
                    value: _showPois,
                    onChanged: (_) async {
                      await _toggleShowPois();
                      setSheetState(() {});
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.download_for_offline_outlined),
                    title: const Text('จัดการแพ็คแผนที่ / เส้นแบ่งเขต / ดาวเทียมออฟไลน์'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      widget.onOpenPackManager?.call();
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _toggleShowPois() async {
    final next = !_showPois;
    setState(() => _showPois = next);
    await _loader?.setShowPois(next);
    if (next && mounted && (_controller?.cameraPosition?.zoom ?? 12.0) < 10.5) {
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

  Future<void> _showLocationActionSheet({
    required double lat,
    required double lng,
    required String label,
  }) async {
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(
                'พิกัด: ${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}',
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
                        _navigateDirectlyTo(toLat: lat, toLng: lng, label: label);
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
                          lat: lat,
                          lng: lng,
                          label: label,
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
                      _showRouteTo(toLat: lat, toLng: lng, label: label);
                    },
                  ),
                  _sheetQuickAction(
                    icon: Icons.add_location_alt_outlined,
                    label: 'ปักหมุดจุดนี้',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _addPinAtCoords(LatLng(lat, lng));
                    },
                  ),
                  _sheetQuickAction(
                    icon: Icons.share_outlined,
                    label: 'แชร์ LINE',
                    onTap: () => _mapsIo.shareLocationLink(
                      lat: lat,
                      lng: lng,
                      title: label,
                    ),
                  ),
                  _sheetQuickAction(
                    icon: Icons.copy,
                    label: 'คัดลอกพิกัด',
                    onTap: () => _copyCoords(lat, lng),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _addStopToMissionQueue(MissionStop stop) async {
    setState(() {
      if (_missionQueue.isEmpty) {
        _missionQueue = [stop];
        _missionIndex = 0;
        _missionVisitedCount = 0;
        _missionNotHomeCount = 0;
        _missionWaypointsDoneCount = 0;
      } else {
        final insertAt = (_missionIndex + 1).clamp(0, _missionQueue.length);
        _missionQueue = [..._missionQueue]..insert(insertAt, stop);
      }
      _activeMultiStops = _missionQueue
          .sublist(_missionIndex)
          .map((s) => (s.lat, s.lng))
          .toList();
    });
    unawaited(_persistMissionQueue());
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('เพิ่ม "${stop.label}" เข้าคิวภารกิจแล้ว (${_missionQueue.length} จุด)')),
      );
    }
  }

  Future<void> _showLandmarkBottomSheet(String landmarkId) async {
    final lm = await widget.db.getLandmarkById(landmarkId);
    if (lm == null || !mounted) return;
    final catLabel = switch (lm.placeType) {
      'moo_village' => 'หมู่บ้าน',
      'community' => 'ชุมชนเขตเทศบาล',
      'justice' => 'หน่วยงานยุติธรรม / ศาล / อัยการ / เรือนจำ',
      'government' => 'สถานที่ราชการ',
      'temple' => 'วัด / ศาสนสถาน',
      'school' => 'โรงเรียน / สถานศึกษา',
      'fuel' => 'ปั๊มน้ำมัน',
      'hospital' => 'โรงพยาบาล / คลินิก',
      'market' => 'ห้าง / ตลาด / 7-11 / ATM',
      'restaurant' => 'ร้านอาหาร / ของกิน',
      'cafe' => 'คาเฟ่ / ร้านกาแฟ',
      'lodging' => 'โรงแรม / รีสอร์ท / ที่พัก',
      'auto' => 'อู่ซ่อมรถ / ศูนย์บริการ / ชาร์จ EV',
      'tourism' => 'สถานที่ท่องเที่ยว / สวนสาธารณะ',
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
              if (_lastGpsPosition != null) ...[
                const SizedBox(height: 4),
                Text(
                  'ระยะทางจากคุณ: ${_routeService.estimateOffline(
                    fromLat: _lastGpsPosition!.latitude,
                    fromLng: _lastGpsPosition!.longitude,
                    toLat: lm.lat,
                    toLng: lm.lng,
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
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _sheetQuickAction(
                      icon: Icons.add_road,
                      label: '+ แวะในคิว',
                      onTap: () {
                        Navigator.of(ctx).pop();
                        _addStopToMissionQueue(MissionStop.fromLandmark(lm));
                      },
                    ),
                    _sheetQuickAction(
                      icon: Icons.add_location_alt_outlined,
                      label: 'ปักหมุดที่นี่',
                      onTap: () {
                        Navigator.of(ctx).pop();
                        _addPinAtCoords(LatLng(lm.lat, lm.lng));
                      },
                    ),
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
        setState(() {
          _gpsIssueKind = 'service_off';
          _gpsIssueDismissed = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('กรุณาเปิด GPS (Location) บนมือถือ'),
            action: SnackBarAction(
              label: 'เปิด GPS',
              onPressed: Geolocator.openLocationSettings,
            ),
          ),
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
        setState(() {
          _gpsIssueKind = 'permission_denied';
          _gpsIssueDismissed = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('ไม่ได้รับสิทธิ์เข้าถึงตำแหน่ง GPS'),
            action: SnackBarAction(
              label: 'ตั้งค่าสิทธิ์',
              onPressed: Geolocator.openAppSettings,
            ),
          ),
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
        preferOffline: widget.isOffline,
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

  Future<void> _enterCrosshairMode({HousePin? movePin}) async {
    final target = movePin != null
        ? LatLng(movePin.lat, movePin.lng)
        : (_controller?.cameraPosition?.target ??
            LatLng(
              _activeStyle?.pack.centerLat ?? 15.89,
              _activeStyle?.pack.centerLng ?? 102.63,
            ));
    if (movePin != null) {
      await _controller?.animateCamera(
        CameraUpdate.newLatLngZoom(target, 17.0),
      );
    }
    if (!mounted) return;
    setState(() {
      _crosshairMode = true;
      _movingPin = movePin;
      _crosshairTarget = target;
      _crosshairAddress = null;
    });
    unawaited(_updateCrosshairAddress(target));
  }

  Future<void> _confirmCrosshairPin() async {
    final cam = _controller?.cameraPosition?.target ?? _crosshairTarget;
    if (cam == null) return;
    final moving = _movingPin;
    setState(() {
      _crosshairMode = false;
      _movingPin = null;
    });

    if (moving != null) {
      await (widget.db.update(widget.db.housePins)..where((t) => t.id.equals(moving.id))).write(
        HousePinsCompanion(
          lat: Value(cam.latitude),
          lng: Value(cam.longitude),
          syncStatus: const Value('PENDING'),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );
      await _loader?.refreshNow(force: true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ย้ายตำแหน่งหมุดบ้านเลขที่ ${moving.houseNo} แล้ว')),
        );
      }
      return;
    }

    final saved = await PinEditorSheet.show(
      context,
      db: widget.db,
      initialLat: cam.latitude,
      initialLng: cam.longitude,
    );
    if (saved == true) {
      await _loader?.refreshNow(force: true);
    }
  }

  Future<void> _activateMissionStops(List<MissionStop> stops) async {
    if (stops.isEmpty || !mounted) return;
    final cam = _controller?.cameraPosition?.target;
    final originLat = _lastGpsPosition?.latitude ?? cam?.latitude ?? stops.first.lat;
    final originLng = _lastGpsPosition?.longitude ?? cam?.longitude ?? stops.first.lng;
    final pts = <(double, double)>[
      if (_lastGpsPosition != null) (originLat, originLng),
      ...stops.map((s) => (s.lat, s.lng)),
    ];
    var totalKm = 0.0;
    for (var i = 0; i + 1 < pts.length; i++) {
      totalKm += RouteService.haversineKm(pts[i].$1, pts[i].$2, pts[i + 1].$1, pts[i + 1].$2);
    }
    final totalMinutes = max(1, (totalKm / 35.0 * 60.0).round());
    final estimate = RouteEstimate(
      distanceKm: totalKm,
      durationMinutes: totalMinutes,
      isOfflineEstimate: true,
      polyline: pts,
      routeSummary: 'คิวภารกิจ ${stops.length} จุด · จุดแรก: ${stops.first.label}',
    );
    setState(() {
      _activeRoute = estimate;
      _activeRouteLabel = 'ภารกิจ ${stops.length} จุด';
      _activeRouteTarget = LatLng(stops.first.lat, stops.first.lng);
      _activeMultiStops = stops.map((s) => (s.lat, s.lng)).toList();
      _missionQueue = List<MissionStop>.from(stops);
      _missionIndex = 0;
      _missionVisitedCount = 0;
      _missionNotHomeCount = 0;
      _missionWaypointsDoneCount = 0;
    });
    unawaited(_persistMissionQueue());
    await _loader?.refreshNow();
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
    } else {
      await _controller?.animateCamera(
        CameraUpdate.newLatLngZoom(LatLng(stops.first.lat, stops.first.lng), 15.5),
      );
    }
  }

  Future<void> _openMultiStopPlanner() async {
    final cam = _controller?.cameraPosition?.target;
    final res = await MultiStopSheet.show(
      context,
      db: widget.db,
      initialOriginLat: _lastGpsPosition?.latitude ?? cam?.latitude,
      initialOriginLng: _lastGpsPosition?.longitude ?? cam?.longitude,
      onImportExcel: widget.onImportExcelMission,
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
      _missionQueue = res.orderedPins.map(MissionStop.fromHousePin).toList();
      _missionIndex = 0;
      _missionVisitedCount = 0;
      _missionNotHomeCount = 0;
      _missionWaypointsDoneCount = 0;
    });
    unawaited(_persistMissionQueue());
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
      onOffRoute: _handleOffRoute,
      onPositionUpdated: (lat, lng, heading) {
        unawaited(_checkNearbyPendingPin(lat, lng));
        if (!mounted || !_followNavCamera) return;
        _controller?.animateCamera(
          CameraUpdate.newCameraPosition(
            CameraPosition(
              target: LatLng(lat, lng),
              zoom: 16.5,
              bearing: (_headingUpNav && heading > 0) ? heading : 0,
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

  Future<void> _handleOffRoute(double lat, double lng) async {
    final target = _activeRouteTarget;
    if (target == null || !mounted) return;
    try {
      final newRoute = await _routeService.calculateRoute(
        fromLat: lat,
        fromLng: lng,
        toLat: target.latitude,
        toLng: target.longitude,
        preferOffline: widget.isOffline,
      );
      if (!mounted) return;
      setState(() {
        _activeRoute = newRoute;
      });
      await _loader?.setRoutePolyline(newRoute.polyline);
      _navController?.updateRoute(newRoute);
    } catch (_) {
      // Keep existing route if reroute fails
    }
  }

  Future<void> _toggleTripRecording() async {
    if (_tripLogService.isRecording) {
      final saved = await _tripLogService.stopAndSave();
      if (!mounted) return;
      setState(() => _tripDistanceKm = 0.0);
      if (saved != null) {
        final messenger = ScaffoldMessenger.of(context);
        messenger.clearSnackBars();
        messenger.showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 4),
            showCloseIcon: true,
            content: Text('บันทึกเส้นทางแล้ว (${saved.distanceKm.toStringAsFixed(2)} กม.)'),
            action: SnackBarAction(
              label: 'ส่งออก GPX',
              onPressed: () => TripLogService.shareTripAsGpx(saved),
            ),
          ),
        );
        // Ensure auto-dismiss even on Android devices with accessibility/Vivo SnackBar stickiness.
        Future<void>.delayed(const Duration(seconds: 5), () {
          if (mounted) messenger.hideCurrentSnackBar();
        });
      } else {
        final messenger = ScaffoldMessenger.of(context);
        messenger.clearSnackBars();
        messenger.showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 3),
            content: Text('หยุดบันทึกเส้นทาง (ยังไม่มีการเคลื่อนที่)'),
          ),
        );
      }
      return;
    }

    final pos = await _getCurrentPosition();
    if (!mounted) return;
    await _tripLogService.startRecording(
      onUpdated: (km, _) {
        if (mounted) setState(() => _tripDistanceKm = km);
      },
    );
    if (pos != null) {
      _tripLogService.addPoint(
        pos.latitude,
        pos.longitude,
        DateTime.now().millisecondsSinceEpoch,
        minDistanceMeters: 0,
      );
    }
    setState(() => _tripDistanceKm = _tripLogService.distanceKm);
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      const SnackBar(
        duration: Duration(seconds: 3),
        content: Text('เริ่มบันทึกเส้นทางลงพื้นที่ (Trip Log) แล้ว'),
      ),
    );
    Future<void>.delayed(const Duration(seconds: 4), () {
      if (mounted) messenger.hideCurrentSnackBar();
    });
  }

  Future<void> _updateCurrentMissionPinToGps() async {
    if (_missionQueue.isEmpty || _missionIndex >= _missionQueue.length) return;
    final stop = _missionQueue[_missionIndex];
    if (!stop.isHousePin || stop.pinId == null) return;
    final pos = await _getCurrentPosition();
    if (pos == null || !mounted) return;

    final now = DateTime.now().toUtc();
    await (widget.db.update(widget.db.housePins)..where((t) => t.id.equals(stop.pinId!))).write(
      HousePinsCompanion(
        lat: Value(pos.latitude),
        lng: Value(pos.longitude),
        syncStatus: const Value('PENDING'),
        updatedAt: Value(now),
      ),
    );
    final updatedStop = MissionStop(
      id: stop.id,
      kind: stop.kind,
      label: stop.label,
      subtitle: stop.subtitle,
      lat: pos.latitude,
      lng: pos.longitude,
      pinId: stop.pinId,
      houseNo: stop.houseNo,
      moo: stop.moo,
      subdistrict: stop.subdistrict,
      category: stop.category,
      recipientName: stop.recipientName,
      recipientRole: stop.recipientRole,
      caseNo: stop.caseNo,
      docType: stop.docType,
    );
    setState(() {
      _missionQueue = List<MissionStop>.from(_missionQueue)..[_missionIndex] = updatedStop;
    });
    unawaited(_persistMissionQueue());
    await _loader?.refreshNow();
    if (mounted) {
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'อัปเดตพิกัดจริง "${stop.label}" เป็น GPS ปัจจุบันแล้ว (±${pos.accuracy.toStringAsFixed(0)} ม.)',
          ),
          action: SnackBarAction(
            label: 'บันทึกผลเลย',
            onPressed: _openCourtDeliveryCheckIn,
          ),
        ),
      );
    }
  }

  Future<void> _backgroundSyncCourtPinMap() async {
    if (widget.isOffline) return;
    try {
      final sbKey = (await widget.db.getSyncMeta(SupabaseSyncService.metaSupabaseKey))?.trim() ?? '';
      if (sbKey.isEmpty) return;
      final savedUrl = await widget.db.getSyncMeta(SupabaseSyncService.metaSupabaseUrl);
      final sbUrl = (savedUrl != null && savedUrl.isNotEmpty)
          ? savedUrl
          : SupabaseSyncService.defaultSupabaseUrl;
      final filterOfficer =
          (await widget.db.getSyncMeta(SupabaseSyncService.metaFilterByOfficer)) == 'true';
      final svc = SupabaseSyncService(
        db: widget.db,
        supabaseUrl: sbUrl,
        supabaseAnonKey: sbKey,
      );
      await svc.syncNow(
        officerFilter: filterOfficer ? AppPreferences.defaultAssignee.trim() : '',
        enablePhotoSync: true,
      );
    } catch (_) {
      // Safe silent fallback: pin stays PENDING in SQLite for next sync.
    }
  }

  Future<void> _openCourtDeliveryCheckIn() async {
    if (_missionQueue.isEmpty || _missionIndex >= _missionQueue.length) return;
    final stop = _missionQueue[_missionIndex];
    if (!stop.isHousePin || stop.pinId == null) {
      await _handleMissionCheckIn('DONE');
      return;
    }

    final existingPin = await widget.db.getPinById(stop.pinId!);
    final leaders = await CourtPinMetaStore.findLeadersForAddress(
      widget.db,
      district: existingPin?.district ?? stop.district,
      subdistrict: existingPin?.subdistrict ?? stop.subdistrict,
      moo: existingPin?.moo ?? stop.moo,
    );
    if (!mounted) return;

    final res = await CourtDeliveryCheckInSheet.show(
      context,
      stop: stop,
      initialGps: _lastGpsPosition,
      leaders: leaders,
    );
    if (res == null || !mounted) return;

    final now = DateTime.now().toUtc();
    final existing = existingPin ?? await widget.db.getPinById(stop.pinId!);
    final cleanedOldNote = (existing?.note ?? '')
        .replaceAll(RegExp(r'\s*\|\s*\[ผลส่ง:[^\]]+\]'), '')
        .replaceAll(RegExp(r'\[ผลส่ง:[^\]]+\]'), '')
        .trim();
    final noteParts = <String>[
      if (cleanedOldNote.isNotEmpty) cleanedOldNote,
      '[ผลส่ง: ${res.deliveryStatus}]',
      if (res.note.isNotEmpty) res.note,
    ];

    await widget.db.insertVisitLog(
      VisitLogsCompanion.insert(
        id: const Uuid().v4(),
        pinId: stop.pinId!,
        visitStatus: Value(res.visitStatus == 'VISITED' ? 'VISITED' : 'NOT_HOME'),
        note: Value(
          '${res.deliveryStatus}${res.note.isNotEmpty ? ' — ${res.note}' : ''}',
        ),
        photoPath: Value(res.photoPath),
        assignee: Value(AppPreferences.defaultAssignee),
        visitedAt: now,
      ),
    );

    await (widget.db.update(widget.db.housePins)..where((t) => t.id.equals(stop.pinId!))).write(
      HousePinsCompanion(
        lat: res.updateGps && res.lat != null ? Value(res.lat!) : const Value.absent(),
        lng: res.updateGps && res.lng != null ? Value(res.lng!) : const Value.absent(),
        visitStatus: Value(res.visitStatus),
        note: Value(noteParts.join(' | ')),
        photoPath: res.photoPath != null ? Value(res.photoPath) : const Value.absent(),
        syncStatus: const Value('PENDING'),
        updatedAt: Value(now),
      ),
    );
    if (res.photo2Path != null && res.photo2Path!.isNotEmpty) {
      await CourtPinMetaStore.setPhoto2Path(widget.db, stop.pinId!, res.photo2Path);
    }

    if (res.visitStatus == 'VISITED') {
      _missionVisitedCount++;
    } else {
      _missionNotHomeCount++;
    }
    await _loader?.refreshNow();
    unawaited(_backgroundSyncCourtPinMap());

    final hasNext = _missionIndex + 1 < _missionQueue.length;
    await _advanceMissionStop(
      feedback: 'บันทึกผล "${res.deliveryStatus}": ${stop.label}',
    );
    if (mounted) {
      await _showPostSaveQuickActions(
        savedPin: existing,
        deliveryStatus: res.deliveryStatus,
        hasNextStop: hasNext,
      );
    }
  }

  Future<void> _showPostSaveQuickActions({
    required HousePin? savedPin,
    required String deliveryStatus,
    required bool hasNextStop,
  }) async {
    final nextStop =
        (_missionQueue.isNotEmpty && _missionIndex < _missionQueue.length)
            ? _missionQueue[_missionIndex]
            : null;
    final split = savedPin != null ? parseRoadAndSoi(savedPin.roadOrSoi) : (soi: '', road: '');
    final rate = savedPin != null
        ? CourtAllowanceCalculator.getOfficialCourtRate(
            district: savedPin.district,
            subdistrict: savedPin.subdistrict,
            moo: savedPin.moo,
            road: split.road,
            soi: split.soi,
          )
        : null;

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.check_circle, color: Color(0xFF1B5E20)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'บันทึกผล "$deliveryStatus" เรียบร้อย',
                      style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                  if (rate != null)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text('💰 ${rate.rate} บ.', style: const TextStyle(fontWeight: FontWeight.bold)),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (hasNextStop && nextStop != null)
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1B5E20)),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _navigateDirectlyTo(
                      toLat: nextStop.lat,
                      toLng: nextStop.lng,
                      label: nextStop.label,
                    );
                  },
                  icon: const Icon(Icons.navigation, size: 18),
                  label: Text(
                    'นำทางไปจุดถัดไปทันที: ${nextStop.label}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (savedPin != null) ...[
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: () async {
                    Navigator.pop(ctx);
                    final added = await PinEditorSheet.show(
                      context,
                      db: widget.db,
                      initialLat: savedPin.lat,
                      initialLng: savedPin.lng,
                      initialMoo: savedPin.moo,
                      initialSoi: split.soi,
                      initialRoad: split.road,
                      initialSubdistrict: savedPin.subdistrict,
                      initialDistrict: savedPin.district,
                      initialRefCode: savedPin.refCode,
                      initialNote: savedPin.refCode != null && savedPin.refCode!.isNotEmpty
                          ? 'คดีเดียวกับ ${savedPin.refCode}'
                          : null,
                    );
                    if (added == true) {
                      await _loader?.refreshNow();
                      unawaited(_backgroundSyncCourtPinMap());
                    }
                  },
                  icon: const Icon(Icons.group_add_outlined, size: 18),
                  label: const Text('เพิ่มคู่ความอีกคนในคดีเดิม (+100 บ.)'),
                ),
              ],
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('ปิด'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleMissionCheckIn(String status) async {
    if (_missionQueue.isEmpty || _missionIndex >= _missionQueue.length) return;
    final stop = _missionQueue[_missionIndex];
    final now = DateTime.now().toUtc();

    if (stop.isHousePin) {
      await widget.db.insertVisitLog(
        VisitLogsCompanion.insert(
          id: const Uuid().v4(),
          pinId: stop.pinId!,
          visitStatus: Value(status),
          note: Value(status == 'NOT_HOME' ? 'ไม่พบตัว (ภารกิจประจำวัน)' : 'เยี่ยมแล้ว (ภารกิจประจำวัน)'),
          assignee: Value(AppPreferences.defaultAssignee),
          visitedAt: now,
        ),
      );
      if (status == 'VISITED') {
        _missionVisitedCount++;
        await (widget.db.update(widget.db.housePins)..where((t) => t.id.equals(stop.pinId!))).write(
          HousePinsCompanion(
            visitStatus: const Value('VISITED'),
            syncStatus: const Value('PENDING'),
            updatedAt: Value(now),
          ),
        );
        await _loader?.refreshNow();
      } else {
        _missionNotHomeCount++;
      }
      await _advanceMissionStop(
        feedback: status == 'VISITED'
            ? 'บันทึกเยี่ยมแล้ว: ${stop.label}'
            : 'บันทึกไม่พบตัว: ${stop.label}',
      );
    } else {
      _missionWaypointsDoneCount++;
      await _advanceMissionStop(feedback: 'แวะเสร็จแล้ว: ${stop.label}');
    }
  }

  Future<void> _handleMissionPhoto() async {
    if (_missionQueue.isEmpty || _missionIndex >= _missionQueue.length) return;
    final stop = _missionQueue[_missionIndex];
    if (!stop.isHousePin) return;
    final res = await _photoService.takePhoto();
    if (res == null || !mounted) return;

    if (AppPreferences.photoWatermarkEnabled) {
      final lines = CameraPhotoService.formatWatermarkLines(
        houseNo: stop.houseNo,
        moo: stop.moo,
        subdistrict: stop.subdistrict,
        lat: res.lat ?? stop.lat,
        lng: res.lng ?? stop.lng,
      );
      await _photoService.stampWatermark(res.savedPath, lines);
    }

    final now = DateTime.now().toUtc();
    await widget.db.insertVisitLog(
      VisitLogsCompanion.insert(
        id: const Uuid().v4(),
        pinId: stop.pinId!,
        visitStatus: const Value('VISITED'),
        note: const Value('ถ่ายภาพประกอบการเยี่ยม'),
        photoPath: Value(res.savedPath),
        assignee: Value(AppPreferences.defaultAssignee),
        visitedAt: now,
      ),
    );
    await (widget.db.update(widget.db.housePins)..where((t) => t.id.equals(stop.pinId!))).write(
      HousePinsCompanion(
        photoPath: Value(res.savedPath),
        photoDriveId: const Value(null),
        syncStatus: const Value('PENDING'),
        updatedAt: Value(now),
      ),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('บันทึกรูปลายน้ำ (วัน-พิกัด-บ้านเลขที่) สำหรับ ${stop.label} แล้ว')),
      );
    }
  }

  Future<void> _openMissionQueueManager() async {
    final pos = _lastGpsPosition ?? await _getCurrentPosition();
    if (!mounted) return;
    final refLat = pos?.latitude ?? _controller?.cameraPosition?.target.latitude ?? 15.8167;
    final refLng = pos?.longitude ?? _controller?.cameraPosition?.target.longitude ?? 102.5989;
    final updated = await MissionQueueSheet.show(
      context,
      db: widget.db,
      stops: _missionQueue,
      currentIndex: _missionIndex,
      originLat: refLat,
      originLng: refLng,
    );
    if (!mounted || updated == null) return;
    setState(() {
      _missionQueue = updated.stops;
      _missionIndex = updated.currentIndex;
      if (_missionQueue.isNotEmpty) {
        _activeMultiStops = _missionQueue
            .sublist(_missionIndex)
            .map((s) => (s.lat, s.lng))
            .toList();
      } else {
        _activeMultiStops = null;
      }
    });
    unawaited(_persistMissionQueue());
    if (_missionQueue.isNotEmpty && _missionIndex < _missionQueue.length) {
      final cur = _missionQueue[_missionIndex];
      await _navigateDirectlyTo(toLat: cur.lat, toLng: cur.lng, label: cur.label);
    }
  }

  Future<void> _showMissionCompleteDialog({
    required int visited,
    required int notHome,
    required int waypoints,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.emoji_events, color: Colors.teal, size: 36),
        title: const Text('เสร็จสิ้นภารกิจวันนี้!'),
        content: Text(
          'สรุปผลการปฏิบัติงาน:\n'
          '• เยี่ยมแล้ว: $visited หลัง\n'
          '• ไม่พบตัว: $notHome หลัง'
          '${waypoints > 0 ? '\n• จุดแวะพัก: $waypoints จุด' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('ปิด'),
          ),
          OutlinedButton.icon(
            onPressed: () async {
              Navigator.of(ctx).pop();
              final allPins = await widget.db.getAllActivePins();
              if (allPins.isNotEmpty) {
                await const PdfReportService().generateAndShare(
                  pins: allPins,
                  title: 'รายงานผลการลงพื้นที่ — MyMap',
                );
              }
            },
            icon: const Icon(Icons.picture_as_pdf_outlined, size: 17),
            label: const Text('รายงาน PDF'),
          ),
          if (widget.onSyncTap != null)
            FilledButton.icon(
              onPressed: () {
                Navigator.of(ctx).pop();
                widget.onSyncTap?.call();
              },
              icon: const Icon(Icons.sync, size: 17),
              label: const Text('ซิงก์ข้อมูล'),
            ),
        ],
      ),
    );
  }

  Future<void> _advanceMissionStop({String? feedback}) async {
    if (_missionIndex + 1 < _missionQueue.length) {
      setState(() => _missionIndex++);
      unawaited(_persistMissionQueue());
      final next = _missionQueue[_missionIndex];
      if (feedback != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$feedback → จุดถัดไป: ${next.label}')),
        );
      }
      await _navigateDirectlyTo(
        toLat: next.lat,
        toLng: next.lng,
        label: next.label,
      );
    } else {
      final visited = _missionVisitedCount;
      final notHome = _missionNotHomeCount;
      final waypoints = _missionWaypointsDoneCount;
      setState(() {
        _missionQueue = const [];
        _missionIndex = 0;
        _missionVisitedCount = 0;
        _missionNotHomeCount = 0;
        _missionWaypointsDoneCount = 0;
        _activeMultiStops = null;
      });
      unawaited(MissionQueueService.clear(widget.db));
      if (mounted) {
        await _showMissionCompleteDialog(
          visited: visited,
          notHome: notHome,
          waypoints: waypoints,
        );
      }
    }
  }

  Future<void> _handleInNavVoiceCommand({String? spokenOverride}) async {
    String spoken;
    if (spokenOverride != null && spokenOverride.trim().isNotEmpty) {
      spoken = spokenOverride.trim();
    } else {
      final res = await _voiceSearch.listen(
        prompt: 'พูดคำสั่ง เช่น นำทางไป ปั๊มใกล้สุด, อยู่ไหน, เหลืออีกกี่กิโล, เยี่ยมแล้ว...',
        preferOffline: widget.isOffline,
      );
      if (!mounted) return;
      if (res.errorMessage != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.errorMessage!)),
        );
        return;
      }
      if (!res.hasText) return;
      spoken = res.text!;
    }
    final action = SmartSearchHelper.parseVoiceControlAction(spoken);
    switch (action) {
      case VoiceControlAction.stopNavigation:
        _stopInAppNavigation();
        unawaited(_voiceSearch.speakConfirmation('หยุดนำทางแล้ว'));
        return;
      case VoiceControlAction.muteVoice:
        if (_navController?.voiceEnabled == true) {
          _navController!.toggleVoice();
        }
        return;
      case VoiceControlAction.unmuteVoice:
        if (_navController?.voiceEnabled == false) {
          _navController!.toggleVoice();
        }
        unawaited(_voiceSearch.speakConfirmation('เปิดเสียงนำทางแล้ว'));
        return;
      case VoiceControlAction.darkMode:
        await _setMapMode(satellite: false, dark: true);
        unawaited(_voiceSearch.speakConfirmation('เปิดโหมดกลางคืนแล้ว'));
        return;
      case VoiceControlAction.normalMode:
        await _setMapMode(satellite: false, dark: false);
        unawaited(_voiceSearch.speakConfirmation('เปิดโหมดปกติแล้ว'));
        return;
      case VoiceControlAction.satelliteMode:
        await _setMapMode(satellite: true, dark: false);
        unawaited(_voiceSearch.speakConfirmation('เปิดโหมดดาวเทียมแล้ว'));
        return;
      case VoiceControlAction.pinHere:
        final pos = await _getCurrentPosition();
        if (!mounted) return;
        final target = pos != null
            ? LatLng(pos.latitude, pos.longitude)
            : (_controller?.cameraPosition?.target ?? const LatLng(15.8167, 102.5989));
        unawaited(_voiceSearch.speakConfirmation('เปิดหน้าปักหมุดแล้ว'));
        await _addPinAtCoords(target);
        return;
      case VoiceControlAction.missionVisited:
        if (_missionQueue.isEmpty || _missionIndex >= _missionQueue.length) {
          unawaited(_voiceSearch.speakConfirmation('ยังไม่ได้เปิดโหมดภารกิจประจำวัน'));
          return;
        }
        unawaited(_voiceSearch.speakConfirmation('บันทึกเยี่ยมแล้ว กำลังไปหลังถัดไป'));
        await _handleMissionCheckIn('VISITED');
        return;
      case VoiceControlAction.missionNotHome:
        if (_missionQueue.isEmpty || _missionIndex >= _missionQueue.length) {
          unawaited(_voiceSearch.speakConfirmation('ยังไม่ได้เปิดโหมดภารกิจประจำวัน'));
          return;
        }
        unawaited(_voiceSearch.speakConfirmation('บันทึกไม่พบตัว กำลังไปหลังถัดไป'));
        await _handleMissionCheckIn('NOT_HOME');
        return;
      case VoiceControlAction.missionNext:
        if (_missionQueue.isEmpty || _missionIndex >= _missionQueue.length) {
          unawaited(_voiceSearch.speakConfirmation('ยังไม่ได้เปิดโหมดภารกิจประจำวัน'));
          return;
        }
        unawaited(_voiceSearch.speakConfirmation('กำลังไปหลังถัดไป'));
        await _advanceMissionStop();
        return;
      case VoiceControlAction.whereAmI:
        final pos = _lastGpsPosition ?? await _getCurrentPosition();
        if (!mounted) return;
        if (pos == null) {
          unawaited(_voiceSearch.speakConfirmation('ไม่สามารถจับตำแหน่ง GPS ได้'));
          return;
        }
        final guess = await widget.db.findNearestVillageAddress(pos.latitude, pos.longitude);
        if (!mounted) return;
        final msg = guess != null
            ? 'ขณะนี้อยู่ใกล้ ${[
                if (guess.villageName.isNotEmpty) guess.villageName,
                if (guess.moo.isNotEmpty) 'หมู่ ${guess.moo}',
                if (guess.subdistrict.isNotEmpty) 'ตำบล${guess.subdistrict}',
                if (guess.district.isNotEmpty) 'อำเภอ${guess.district}',
              ].join(' ')}'
            : 'พิกัดปัจจุบัน ${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)}';
        unawaited(_voiceSearch.speakConfirmation(msg));
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
        return;
      case VoiceControlAction.remainingEta:
        if (_navController != null) {
          final msg =
              'เหลือระยะทาง ${_navController!.formattedRemainingDistance} ใช้เวลาประมาณ ${_navController!.formattedRemainingDuration}';
          unawaited(_voiceSearch.speakConfirmation(msg));
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
        } else if (_activeRoute != null) {
          final msg =
              'ระยะทางทั้งหมด ${_activeRoute!.formattedDistance} ใช้เวลาประมาณ ${_activeRoute!.formattedDuration}';
          unawaited(_voiceSearch.speakConfirmation(msg));
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
        } else {
          unawaited(_voiceSearch.speakConfirmation('ยังไม่ได้เริ่มการนำทาง'));
        }
        return;
      case VoiceControlAction.startTripLog:
        if (!_tripLogService.isRecording) {
          await _toggleTripRecording();
        }
        unawaited(_voiceSearch.speakConfirmation('เริ่มบันทึกเส้นทางแล้ว'));
        return;
      case VoiceControlAction.stopTripLog:
        if (_tripLogService.isRecording) {
          await _toggleTripRecording();
          unawaited(_voiceSearch.speakConfirmation('หยุดและบันทึกเส้นทางเรียบร้อยแล้ว'));
        } else {
          unawaited(_voiceSearch.speakConfirmation('ยังไม่ได้เริ่มบันทึกเส้นทาง'));
        }
        return;
      case VoiceControlAction.goToMyLocation:
        unawaited(_voiceSearch.speakConfirmation('เลื่อนไปยังตำแหน่งปัจจุบันแล้ว'));
        await _goToMyLocation();
        return;
      case VoiceControlAction.goHomeBase:
        unawaited(_voiceSearch.speakConfirmation('กำลังนำทางกลับ ${AppPreferences.homeBaseName}'));
        await _navigateDirectlyTo(
          toLat: AppPreferences.homeBaseLat,
          toLng: AppPreferences.homeBaseLng,
          label: AppPreferences.homeBaseName,
        );
        return;
      case VoiceControlAction.none:
        // Allow navigating to saved house pins, villages/tambons, or nearest POIs by voice!
        final cmd = SmartSearchHelper.parseVoiceCommand(spoken);
        final origin = _lastGpsPosition ?? await _getCurrentPosition();
        final refLat = origin?.latitude ?? _controller?.cameraPosition?.target.latitude ?? 15.8167;
        final refLng = origin?.longitude ?? _controller?.cameraPosition?.target.longitude ?? 102.5989;
        final pins = (cmd.category == null && cmd.query.isNotEmpty)
            ? await widget.db.searchPins(cmd.query, limit: 6)
            : const <HousePin>[];
        final lms = await widget.db.searchLandmarks(
          cmd.query,
          category: cmd.category,
          nearLat: refLat,
          nearLng: refLng,
          limit: 8,
        );
        if (!mounted) return;

        final candidates = <({
          String title,
          String subtitle,
          double lat,
          double lng,
          double distKm,
          bool isPin,
        })>[];

        if (cmd.category == null) {
          for (final pin in pins) {
            final label = [
              'บ้านเลขที่ ${pin.houseNo}',
              if (pin.moo.isNotEmpty) 'ม.${pin.moo}',
              if (pin.subdistrict.isNotEmpty) 'ต.${pin.subdistrict}',
            ].join(' ');
            final sub = [
              if (pin.district.isNotEmpty) 'อ.${pin.district}',
              if (pin.note.isNotEmpty) pin.note,
            ].join(' • ');
            final distKm = Geolocator.distanceBetween(refLat, refLng, pin.lat, pin.lng) / 1000.0;
            candidates.add((
              title: label,
              subtitle: sub.isEmpty ? 'หมุดบ้านที่บันทึกไว้' : sub,
              lat: pin.lat,
              lng: pin.lng,
              distKm: distKm,
              isPin: true,
            ));
          }
        }

        for (final lm in lms) {
          final distKm = Geolocator.distanceBetween(refLat, refLng, lm.lat, lm.lng) / 1000.0;
          candidates.add((
            title: lm.name,
            subtitle: lm.placeType == 'moo_village' ? 'หมู่บ้าน / ตำบล' : lm.placeType,
            lat: lm.lat,
            lng: lm.lng,
            distKm: distKm,
            isPin: false,
          ));
        }

        if (candidates.isEmpty) {
          unawaited(_voiceSearch.speakConfirmation('ไม่พบสถานที่ดังกล่าว กรุณาลองใหม่อีกครั้ง'));
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('ไม่พบสถานที่สำหรับคำสั่ง: "$spoken"')),
          );
          return;
        }

        // Sort pins first (by distance), then landmarks (by distance)
        candidates.sort((a, b) {
          if (a.isPin != b.isPin) return a.isPin ? -1 : 1;
          return a.distKm.compareTo(b.distKm);
        });

        // Auto-navigate when there is a single match or user asked for nearest / category
        if (candidates.length == 1 || cmd.wantNearest || cmd.category != null) {
          final best = candidates.first;
          final verb = _navController != null ? 'กำลังเปลี่ยนเส้นทางไป' : 'กำลังนำทางไป';
          unawaited(_voiceSearch.speakConfirmation('$verb ${best.title}'));
          await _navigateDirectlyTo(toLat: best.lat, toLng: best.lng, label: best.title);
          return;
        }

        // Multiple ambiguous matches (e.g. "ต.ในเมือง" in different districts): let user pick!
        unawaited(_voiceSearch.speakConfirmation('พบหลายสถานที่ที่ตรงกัน กรุณาเลือกปลายทาง'));
        final picked = await _showVoiceDisambiguationSheet(
          spoken: spoken,
          candidates: candidates,
        );
        if (!mounted || picked == null) return;
        final verb = _navController != null ? 'กำลังเปลี่ยนเส้นทางไป' : 'กำลังนำทางไป';
        unawaited(_voiceSearch.speakConfirmation('$verb ${picked.title}'));
        await _navigateDirectlyTo(toLat: picked.lat, toLng: picked.lng, label: picked.title);
        return;
    }
  }

  Future<({String title, String subtitle, double lat, double lng, double distKm, bool isPin})?>
      _showVoiceDisambiguationSheet({
    required String spoken,
    required List<({String title, String subtitle, double lat, double lng, double distKm, bool isPin})>
        candidates,
  }) {
    return showModalBottomSheet<
        ({String title, String subtitle, double lat, double lng, double distKm, bool isPin})>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.6,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'พบหลายสถานที่ที่ตรงกัน — เลือกปลายทาง',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'คำสั่งเสียง: "$spoken" (เรียงจากใกล้ → ไกล)',
                        style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: candidates.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final c = candidates[i];
                      final distLabel = c.distKm < 1.0
                          ? '${(c.distKm * 1000).round()} ม.'
                          : '${c.distKm.toStringAsFixed(1)} กม.';
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: c.isPin ? Colors.teal.shade50 : Colors.blue.shade50,
                          child: Icon(
                            c.isPin ? Icons.home : Icons.place,
                            color: c.isPin ? Colors.teal.shade700 : Colors.blue.shade700,
                          ),
                        ),
                        title: Text(
                          c.title,
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                        ),
                        subtitle: Text(c.subtitle, style: const TextStyle(fontSize: 12)),
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.grey.shade100,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            distLabel,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.teal.shade800,
                            ),
                          ),
                        ),
                        onTap: () => Navigator.of(ctx).pop(c),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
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
      unawaited(_checkNearbyPendingPin(pos.latitude, pos.longitude));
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

  String _thaiCardinalDirection(double fromLat, double fromLng, double toLat, double toLng) {
    final dLat = toLat - fromLat;
    final dLng = (toLng - fromLng) * cos(fromLat * pi / 180.0);
    final deg = (atan2(dLng, dLat) * 180.0 / pi + 360.0) % 360.0;
    const dirs = [
      'ทิศเหนือ',
      'ทิศตะวันออกเฉียงเหนือ',
      'ทิศตะวันออก',
      'ทิศตะวันออกเฉียงใต้',
      'ทิศใต้',
      'ทิศตะวันตกเฉียงใต้',
      'ทิศตะวันตก',
      'ทิศตะวันตกเฉียงเหนือ',
    ];
    return dirs[((deg + 22.5) ~/ 45) % 8];
  }

  Future<void> _showMapLongPressSheet(LatLng coords) async {
    final guess = await widget.db.findNearestVillageAddress(coords.latitude, coords.longitude);
    // Check if there is already a saved house pin within ~80m to warn against duplicate pinning
    final nearbyPins = await widget.db.getPinsInBounds(
      south: coords.latitude - 0.001,
      west: coords.longitude - 0.001,
      north: coords.latitude + 0.001,
      east: coords.longitude + 0.001,
      limit: 10,
    );
    HousePin? closestPin;
    var closestPinDistM = double.infinity;
    for (final p in nearbyPins) {
      final d = RouteService.haversineKm(coords.latitude, coords.longitude, p.lat, p.lng) * 1000.0;
      if (d <= 80.0 && d < closestPinDistM) {
        closestPinDistM = d;
        closestPin = p;
      }
    }
    if (!mounted) return;

    final addrParts = <String>[
      if (guess != null && guess.villageName.isNotEmpty) guess.villageName,
      if (guess != null && guess.moo.isNotEmpty) 'ม.${guess.moo}',
      if (guess != null && guess.subdistrict.isNotEmpty) 'ต.${guess.subdistrict}',
      if (guess != null && guess.district.isNotEmpty) 'อ.${guess.district}',
    ];
    final addrLabel = addrParts.isNotEmpty
        ? addrParts.join(' ')
        : '${coords.latitude.toStringAsFixed(5)}, ${coords.longitude.toStringAsFixed(5)}';
    final coordText = '${coords.latitude.toStringAsFixed(6)}, ${coords.longitude.toStringAsFixed(6)}';

    final userPos = _lastGpsPosition;
    final userDistKm = userPos != null
        ? RouteService.haversineKm(userPos.latitude, userPos.longitude, coords.latitude, coords.longitude)
        : null;
    final userDir = userPos != null
        ? _thaiCardinalDirection(userPos.latitude, userPos.longitude, coords.latitude, coords.longitude)
        : null;
    final baseDistKm = RouteService.haversineKm(
      AppPreferences.homeBaseLat,
      AppPreferences.homeBaseLng,
      coords.latitude,
      coords.longitude,
    );
    String fmtKm(double km) =>
        km < 1.0 ? '${(km * 1000).round()} ม.' : '${km.toStringAsFixed(1)} กม.';

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.push_pin_outlined, color: Theme.of(ctx).colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          addrLabel,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                        const SizedBox(height: 2),
                        InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: () {
                            Clipboard.setData(ClipboardData(text: coordText));
                            HapticFeedback.selectionClick();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                duration: const Duration(seconds: 2),
                                content: Text('คัดลอกพิกัดแล้ว: $coordText'),
                              ),
                            );
                          },
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                coordText,
                                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                                      color: Theme.of(ctx).colorScheme.primary,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                              const SizedBox(width: 4),
                              Icon(Icons.copy, size: 13, color: Theme.of(ctx).colorScheme.primary),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'คัดลอกที่อยู่ + พิกัด',
                    icon: const Icon(Icons.content_copy_outlined, size: 20),
                    onPressed: () {
                      final full = '$addrLabel ($coordText)';
                      Clipboard.setData(ClipboardData(text: full));
                      HapticFeedback.selectionClick();
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          duration: Duration(seconds: 2),
                          content: Text('คัดลอกที่อยู่พร้อมพิกัดแล้ว'),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (userDistKm != null)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.my_location, size: 14),
                      label: Text(
                        'ห่างคุณ ${fmtKm(userDistKm)}${userDir != null ? ' ($userDir)' : ''}',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    ),
                  Chip(
                    visualDensity: VisualDensity.compact,
                    avatar: const Icon(Icons.account_balance_outlined, size: 14),
                    label: Text(
                      'ห่าง${AppPreferences.homeBaseName} ${fmtKm(baseDistKm)}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                ],
              ),
              if (closestPin != null) ...[
                const SizedBox(height: 8),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showPinBottomSheet(closestPin!.id);
                  },
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.amber.shade400),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.info_outline, size: 18, color: Colors.amber.shade900),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'ใกล้หมุดเดิม: บ้านเลขที่ ${closestPin.houseNo}${closestPin.moo.isNotEmpty ? ' ม.${closestPin.moo}' : ''} (ห่าง ${closestPinDistM.round()} ม.) — แตะเพื่อดู',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.amber.shade900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _addPinAtCoords(coords);
                      },
                      icon: const Icon(Icons.add_location_alt, size: 18),
                      label: const Text('ปักหมุดตรงนี้'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _navigateDirectlyTo(
                          toLat: coords.latitude,
                          toLng: coords.longitude,
                          label: addrLabel,
                        );
                      },
                      icon: const Icon(Icons.navigation, size: 18),
                      label: const Text('นำทางในแอป'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        final newStop = MissionStop(
                          id: 'wp_${DateTime.now().millisecondsSinceEpoch}',
                          kind: MissionStopKind.waypoint,
                          label: addrLabel,
                          subtitle: coordText,
                          lat: coords.latitude,
                          lng: coords.longitude,
                        );
                        setState(() => _missionQueue = [..._missionQueue, newStop]);
                        unawaited(_persistMissionQueue());
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            duration: const Duration(seconds: 2),
                            content: Text('เพิ่ม "$addrLabel" เข้าคิวภารกิจแล้ว (${_missionQueue.length} จุด)'),
                          ),
                        );
                      },
                      icon: const Icon(Icons.playlist_add, size: 18),
                      label: const Text('เพิ่มในภารกิจ'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        Navigator.pop(ctx);
                        await _controller?.animateCamera(
                          CameraUpdate.newLatLngZoom(coords, max(_cameraZoom, 17.0)),
                        );
                        await _enterCrosshairMode();
                      },
                      icon: const Icon(Icons.gps_fixed, size: 18),
                      label: const Text('เล็งละเอียด'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _mapsIo.openInGoogleMaps(
                          lat: coords.latitude,
                          lng: coords.longitude,
                          label: addrLabel,
                        );
                      },
                      icon: const Icon(Icons.map_outlined, size: 17),
                      label: const Text('Google Maps', style: TextStyle(fontSize: 12)),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _mapsIo.openStreetView(
                          lat: coords.latitude,
                          lng: coords.longitude,
                        );
                      },
                      icon: const Icon(Icons.streetview, size: 17),
                      label: const Text('Street View', style: TextStyle(fontSize: 12)),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _mapsIo.shareLocationLink(
                          lat: coords.latitude,
                          lng: coords.longitude,
                          title: addrLabel,
                        );
                      },
                      icon: const Icon(Icons.share_outlined, size: 17),
                      label: const Text('แชร์', style: TextStyle(fontSize: 12)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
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

  String get _activeFilterLabel {
    final parts = <String>[];
    if (_selectedVisitStatus == 'PENDING_VISIT') {
      parts.add('รอเยี่ยม');
    } else if (_selectedVisitStatus == 'VISITED') {
      parts.add('เยี่ยมแล้ว');
    }
    if (_selectedSubdistrict != null) {
      parts.add('ต.${_selectedSubdistrict!}');
    } else if (_selectedDistrict != null) {
      parts.add('อ.${_selectedDistrict!}');
    }
    if (_selectedAssignee != null) {
      parts.add(_selectedAssignee!);
    }
    if (_selectedZone != null) {
      parts.add(_selectedZone!);
    }
    return parts.isEmpty ? 'ตัวกรอง' : parts.join(' · ');
  }

  bool get _hasActiveFilter =>
      _selectedVisitStatus != null ||
      _selectedZone != null ||
      _selectedDistrict != null ||
      _selectedSubdistrict != null ||
      _selectedAssignee != null;

  Future<void> _zoomToFilteredPins(List<HousePin> allPins) async {
    final matching = allPins.where((p) {
      if (_selectedVisitStatus != null && p.visitStatus != _selectedVisitStatus) return false;
      if (_selectedZone != null && p.zoneCode != _selectedZone) return false;
      if (_selectedDistrict != null && p.district.trim() != _selectedDistrict) return false;
      if (_selectedSubdistrict != null && p.subdistrict.trim() != _selectedSubdistrict) return false;
      if (_selectedAssignee != null && p.assignee.trim() != _selectedAssignee) return false;
      return true;
    }).toList();
    if (matching.isEmpty) return;
    if (matching.length == 1) {
      await _controller?.animateCamera(
        CameraUpdate.newLatLngZoom(LatLng(matching.first.lat, matching.first.lng), 15.5),
      );
      return;
    }
    var south = matching.first.lat;
    var north = matching.first.lat;
    var west = matching.first.lng;
    var east = matching.first.lng;
    for (final p in matching) {
      south = min(south, p.lat);
      north = max(north, p.lat);
      west = min(west, p.lng);
      east = max(east, p.lng);
    }
    if ((north - south).abs() < 0.001 && (east - west).abs() < 0.001) {
      await _controller?.animateCamera(CameraUpdate.newLatLngZoom(LatLng(south, west), 15.5));
    } else {
      await _controller?.animateCamera(
        CameraUpdate.newLatLngBounds(
          LatLngBounds(southwest: LatLng(south, west), northeast: LatLng(north, east)),
          left: 48,
          right: 48,
          top: 140,
          bottom: 140,
        ),
      );
    }
  }

  Future<void> _openFilterSheet() async {
    final allPins = await widget.db.getAllActivePins();
    if (!mounted) return;
    final availableDistricts = <String>{
      ...kKhonKaenCoreDistricts,
      ...allPins.map((p) => p.district.trim()).where((d) => d.isNotEmpty),
    }.toList()
      ..sort();
    final availableAssignees = allPins
        .map((p) => p.assignee.trim())
        .where((a) => a.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final hasFilter = _hasActiveFilter;
          final availableSubdistricts = allPins
              .where((p) =>
                  _selectedDistrict == null || p.district.trim() == _selectedDistrict)
              .map((p) => p.subdistrict.trim())
              .where((s) => s.isNotEmpty)
              .toSet()
              .toList()
            ..sort();

          Future<void> applyAdmin() async {
            await _loader?.setAdminFilters(
              district: _selectedDistrict,
              subdistrict: _selectedSubdistrict,
              assignee: _selectedAssignee,
            );
          }

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.82,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.tune, size: 20),
                        const SizedBox(width: 8),
                        Text(
                          'ตัวกรองหมุดบนแผนที่',
                          style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                        const Spacer(),
                        if (hasFilter)
                          TextButton(
                            onPressed: () async {
                              setState(() {
                                _selectedVisitStatus = null;
                                _selectedZone = null;
                                _selectedDistrict = null;
                                _selectedSubdistrict = null;
                                _selectedAssignee = null;
                              });
                              setSheetState(() {});
                              await _loader?.setVisitStatusFilter(null);
                              await _loader?.setZoneFilter(null);
                              await applyAdmin();
                            },
                            child: const Text('ล้างตัวกรอง'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text('สถานะการเยี่ยม', style: Theme.of(ctx).textTheme.labelLarge),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('ทั้งหมด'),
                          selected: _selectedVisitStatus == null,
                          onSelected: (_) async {
                            await _setVisitStatusFilter(null);
                            setSheetState(() {});
                          },
                        ),
                        ChoiceChip(
                          label: const Text('รอเยี่ยม'),
                          selected: _selectedVisitStatus == 'PENDING_VISIT',
                          onSelected: (_) async {
                            await _setVisitStatusFilter('PENDING_VISIT');
                            setSheetState(() {});
                          },
                        ),
                        ChoiceChip(
                          label: const Text('เยี่ยมแล้ว'),
                          selected: _selectedVisitStatus == 'VISITED',
                          onSelected: (_) async {
                            await _setVisitStatusFilter('VISITED');
                            setSheetState(() {});
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text('อำเภอ', style: Theme.of(ctx).textTheme.labelLarge),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('ทุกอำเภอ'),
                          visualDensity: VisualDensity.compact,
                          selected: _selectedDistrict == null,
                          onSelected: (_) async {
                            setState(() {
                              _selectedDistrict = null;
                              _selectedSubdistrict = null;
                            });
                            setSheetState(() {});
                            await applyAdmin();
                          },
                        ),
                        ...availableDistricts.map(
                          (d) => ChoiceChip(
                            label: Text('อ.$d'),
                            visualDensity: VisualDensity.compact,
                            selected: _selectedDistrict == d,
                            onSelected: (_) async {
                              setState(() {
                                _selectedDistrict = d;
                                _selectedSubdistrict = null;
                              });
                              setSheetState(() {});
                              await applyAdmin();
                            },
                          ),
                        ),
                      ],
                    ),
                    if (availableSubdistricts.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        _selectedDistrict != null
                            ? 'ตำบล/เทศบาล (อ.$_selectedDistrict)'
                            : 'ตำบล/เทศบาล',
                        style: Theme.of(ctx).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          ChoiceChip(
                            label: const Text('ทุกตำบล/เทศบาล'),
                            visualDensity: VisualDensity.compact,
                            selected: _selectedSubdistrict == null,
                            onSelected: (_) async {
                              setState(() => _selectedSubdistrict = null);
                              setSheetState(() {});
                              await applyAdmin();
                            },
                          ),
                          ...availableSubdistricts.map(
                            (s) => ChoiceChip(
                              label: Text('ต.$s'),
                              visualDensity: VisualDensity.compact,
                              selected: _selectedSubdistrict == s,
                              onSelected: (_) async {
                                setState(() => _selectedSubdistrict = s);
                                setSheetState(() {});
                                await applyAdmin();
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (availableAssignees.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text('ผู้รับผิดชอบ / ทีม', style: Theme.of(ctx).textTheme.labelLarge),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          ChoiceChip(
                            label: const Text('ทุกคน'),
                            visualDensity: VisualDensity.compact,
                            selected: _selectedAssignee == null,
                            onSelected: (_) async {
                              setState(() => _selectedAssignee = null);
                              setSheetState(() {});
                              await applyAdmin();
                            },
                          ),
                          ...availableAssignees.map(
                            (a) => ChoiceChip(
                              label: Text(a),
                              visualDensity: VisualDensity.compact,
                              selected: _selectedAssignee == a,
                              onSelected: (_) async {
                                setState(() => _selectedAssignee = a);
                                setSheetState(() {});
                                await applyAdmin();
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 14),
                    Text('โซนพื้นที่ (Z01–Z23)', style: Theme.of(ctx).textTheme.labelLarge),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('ทุกโซน'),
                          visualDensity: VisualDensity.compact,
                          selected: _selectedZone == null,
                          onSelected: (_) async {
                            setState(() => _selectedZone = null);
                            await _loader?.setZoneFilter(null);
                            setSheetState(() {});
                          },
                        ),
                        ...kZoneCodes.map(
                          (z) => ChoiceChip(
                            label: Text(z),
                            visualDensity: VisualDensity.compact,
                            selected: _selectedZone == z,
                            onSelected: (_) async {
                              setState(() => _selectedZone = z);
                              await _loader?.setZoneFilter(z);
                              setSheetState(() {});
                            },
                          ),
                        ),
                      ],
                    ),
                    if (hasFilter) ...[
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: () async {
                            Navigator.of(ctx).pop();
                            await _zoomToFilteredPins(allPins);
                          },
                          icon: const Icon(Icons.center_focus_strong, size: 18),
                          label: const Text('ซูมไปยังหมุดที่กรองไว้'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _updateCrosshairAddress(LatLng target) async {
    final guess = await widget.db.findNearestVillageAddress(target.latitude, target.longitude);
    if (!mounted || !_crosshairMode) return;
    if (guess == null || guess.distanceMeters > 8000) {
      setState(() => _crosshairAddress = null);
      return;
    }
    final parts = <String>[
      if (guess.villageName.isNotEmpty) guess.villageName,
      if (guess.moo.isNotEmpty) 'ม.${guess.moo}',
      if (guess.soi.isNotEmpty) guess.soi,
      if (guess.road.isNotEmpty) guess.road,
      if (guess.subdistrict.isNotEmpty) 'ต.${guess.subdistrict}',
      if (guess.district.isNotEmpty) 'อ.${guess.district}',
    ];
    setState(() => _crosshairAddress = parts.join(' '));
  }

  Future<void> _checkNearbyPendingPin(double lat, double lng) async {
    final radiusMeters = AppPreferences.proximityAlertMeters;
    if (radiusMeters <= 0) {
      if (_nearbyPendingPin != null && mounted) {
        setState(() => _nearbyPendingPin = null);
      }
      return;
    }
    final delta = (radiusMeters / 111000.0) + 0.001;
    final candidates = await widget.db.getPinsInBounds(
      south: lat - delta,
      north: lat + delta,
      west: lng - delta,
      east: lng + delta,
      visitStatus: 'PENDING_VISIT',
      limit: 20,
    );
    HousePin? closest;
    double bestMeters = double.infinity;
    for (final p in candidates) {
      final m = RouteService.haversineKm(lat, lng, p.lat, p.lng) * 1000.0;
      if (m <= radiusMeters && m < bestMeters) {
        bestMeters = m;
        closest = p;
      }
    }
    if (!mounted) return;
    if (closest == null) {
      if (_nearbyPendingPin != null) setState(() => _nearbyPendingPin = null);
      return;
    }
    if (closest.id == _dismissedNearbyPinId) return;
    setState(() => _nearbyPendingPin = (pin: closest!, meters: bestMeters));
  }

  Future<void> _showPinBottomSheet(String pinId) async {
    final pin = await widget.db.getPinById(pinId);
    if (pin == null || !mounted) return;
    final visitLogs = await widget.db.getVisitLogsForPin(pinId);
    final leaders = await CourtPinMetaStore.findLeadersForAddress(
      widget.db,
      district: pin.district,
      subdistrict: pin.subdistrict,
      moo: pin.moo,
    );
    final dueInfo = CourtPinMetaStore.evaluateDueDate(pin.note);
    final splitPin = parseRoadAndSoi(pin.roadOrSoi);
    final officialRate = CourtAllowanceCalculator.getOfficialCourtRate(
      district: pin.district,
      subdistrict: pin.subdistrict,
      moo: pin.moo,
      road: splitPin.road,
      soi: splitPin.soi,
    );
    if (!mounted) return;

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
                    tooltip: 'แชร์ QR ออฟไลน์',
                    icon: const Icon(Icons.qr_code_2),
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      QrShareSheet.showShare(context, db: widget.db, pins: [pin]);
                    },
                  ),
                  const SizedBox(width: 6),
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
                runSpacing: 4,
                children: [
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(pin.visitStatus == 'VISITED' ? 'เยี่ยมแล้ว' : 'รอเยี่ยม'),
                  ),
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(pin.syncStatus == 'SYNCED' ? 'ซิงก์แล้ว' : pin.syncStatus),
                  ),
                  if (officialRate != null)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      backgroundColor: const Color(0xFFE8F5E9),
                      label: Text(
                        '💰 ${officialRate.rate} บ.',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF1B5E20),
                        ),
                      ),
                    ),
                  if (dueInfo != null)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      backgroundColor: dueInfo.badgeColor.withValues(alpha: 0.14),
                      label: Text(
                        '⏰ ${dueInfo.badgeLabel}',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: dueInfo.badgeColor,
                        ),
                      ),
                    ),
                  ...leaders.where((l) => l.phone.isNotEmpty).take(2).map(
                        (leader) => ActionChip(
                          visualDensity: VisualDensity.compact,
                          avatar: const Icon(Icons.phone, size: 15, color: Color(0xFF1B5E20)),
                          label: Text(
                            'โทร${leader.role}: ${leader.name.isNotEmpty ? leader.name : leader.phone}',
                            style: const TextStyle(fontSize: 12),
                          ),
                          onPressed: () => CourtPinMetaStore.dialPhone(leader.phone),
                        ),
                      ),
                  if (pin.assignee.isNotEmpty)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.badge_outlined, size: 15),
                      label: Text(pin.assignee),
                    ),
                  if (visitLogs.isNotEmpty)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.history, size: 15),
                      label: Text('ประวัติ ${visitLogs.length} รอบ'),
                    ),
                ],
              ),
              if (pin.photoPath != null &&
                  pin.photoPath!.isNotEmpty &&
                  File(pin.photoPath!).existsSync()) ...[
                const SizedBox(height: 8),
                GestureDetector(
                  onTap: () => PhotoViewerDialog.show(
                    context,
                    photoPath: pin.photoPath!,
                    title: 'บ้านเลขที่ ${pin.houseNo}${pin.moo.isNotEmpty ? ' ม.${pin.moo}' : ''}',
                  ),
                  child: Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.file(
                          File(pin.photoPath!),
                          height: 130,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          cacheWidth: 640,
                        ),
                      ),
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.zoom_in, size: 14, color: Colors.white),
                              SizedBox(width: 3),
                              Text('แตะขยาย', style: TextStyle(color: Colors.white, fontSize: 11)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (pin.recipientName.isNotEmpty || pin.recipientRole.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  'ผู้รับ: ${pin.recipientName.isNotEmpty ? pin.recipientName : '-'}'
                  '${pin.recipientRole.isNotEmpty ? ' (${pin.recipientRole})' : ''}',
                  style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ],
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
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    if (pin.visitStatus != 'VISITED')
                      _sheetQuickAction(
                        icon: Icons.check_circle_outline,
                        label: 'เยี่ยมแล้ว',
                        onTap: () async {
                          final now = DateTime.now().toUtc();
                          await widget.db.insertVisitLog(
                            VisitLogsCompanion.insert(
                              id: const Uuid().v4(),
                              pinId: pin.id,
                              visitStatus: const Value('VISITED'),
                              note: const Value('เช็กอินด่วนจากแผนที่'),
                              assignee: Value(AppPreferences.defaultAssignee),
                              visitedAt: now,
                            ),
                          );
                          await (widget.db.update(widget.db.housePins)
                                ..where((t) => t.id.equals(pin.id)))
                              .write(
                            HousePinsCompanion(
                              visitStatus: const Value('VISITED'),
                              syncStatus: const Value('PENDING'),
                              updatedAt: Value(now),
                            ),
                          );
                          if (ctx.mounted) Navigator.of(ctx).pop();
                          await _loader?.refreshNow();
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('บันทึกเยี่ยมแล้ว: บ้านเลขที่ ${pin.houseNo}')),
                            );
                          }
                        },
                      ),
                    _sheetQuickAction(
                      icon: Icons.add_road,
                      label: '+ แวะในคิว',
                      onTap: () {
                        Navigator.of(ctx).pop();
                        _addStopToMissionQueue(MissionStop.fromHousePin(pin));
                      },
                    ),
                    _sheetQuickAction(
                      icon: Icons.open_with,
                      label: 'ย้ายจุด',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _enterCrosshairMode(movePin: pin);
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
    final initLat = pendingFocus?.lat ??
        _savedCamera?.target.latitude ??
        AppPreferences.lastCameraLat ??
        activeStyle.pack.centerLat;
    final initLng = pendingFocus?.lng ??
        _savedCamera?.target.longitude ??
        AppPreferences.lastCameraLng ??
        activeStyle.pack.centerLng;
    final initZoom = min(
      pendingFocus?.zoom ??
          _savedCamera?.zoom ??
          AppPreferences.lastCameraZoom ??
          activeStyle.pack.defaultZoom,
      LowRamConfig.effectiveMaxMapZoom,
    );

    return Stack(
      children: [
        Listener(
          onPointerMove: (_) {
            if (_navController != null && _followNavCamera) {
              setState(() => _followNavCamera = false);
            }
          },
          child: ColoredBox(
            color: (_darkMode || _satelliteMode)
                ? const Color(0xFF141923)
                : const Color(0xFFF4F1EA),
            child: MapLibreMap(
          key: ValueKey(
            '${activeStyle.pack.id}_${widget.packVersion}_e${_styleEpoch}_sat${_satelliteMode}'
            '${_satelliteMode ? (widget.isOffline ? '_offline' : '_online') : ''}'
            '_dark$_darkMode',
          ),
          styleString: activeStyle.stylePath,
          initialCameraPosition: CameraPosition(
            target: LatLng(initLat, initLng),
            zoom: initZoom,
          ),
          minMaxZoomPreference: MinMaxZoomPreference(6.0, LowRamConfig.effectiveMaxMapZoom),
          trackCameraPosition: true,
          myLocationEnabled: _myLocationEnabled,
          myLocationRenderMode: MyLocationRenderMode.compass,
          tiltGesturesEnabled: false,
          rotateGesturesEnabled: true,
          onMapCreated: _onMapCreated,
          onStyleLoadedCallback: () async {
            await _loader?.initializeLayers(
              isDarkBackground: _darkMode || _satelliteMode,
            );
            if (_selectedZone != null) {
              await _loader?.setZoneFilter(_selectedZone);
            }
            if (_selectedVisitStatus != null) {
              await _loader?.setVisitStatusFilter(_selectedVisitStatus);
            }
            if (_selectedDistrict != null ||
                _selectedSubdistrict != null ||
                _selectedAssignee != null) {
              await _loader?.setAdminFilters(
                district: _selectedDistrict,
                subdistrict: _selectedSubdistrict,
                assignee: _selectedAssignee,
              );
            }
            if (_showPois) {
              await _loader?.setPoiCategories(_enabledPoiCategories);
              await _loader?.setShowPois(true);
            }
            if (_activeRoute != null) {
              await _loader?.setRoutePolyline(_activeRoute!.polyline);
            }
            await _loader?.refreshNow(force: true);
            if (widget.focusRequest?.value != null) {
              unawaited(_onFocusRequested());
            }
          },
          onCameraIdle: () {
            _loader?.onCameraIdle();
            final cam = _controller?.cameraPosition;
            final target = cam?.target;
            if (cam != null && mounted) {
              final nextBearing = cam.bearing;
              final nextZoom = cam.zoom;
              final nextLat = cam.target.latitude;
              if ((nextBearing - _cameraBearing).abs() > 0.5 ||
                  (nextZoom - _cameraZoom).abs() > 0.05 ||
                  (nextLat - _cameraLat).abs() > 0.1) {
                setState(() {
                  _cameraBearing = nextBearing;
                  _cameraZoom = nextZoom;
                  _cameraLat = nextLat;
                });
              }
            }
            if (target != null) {
              if (cam != null) {
                final prev = _lastPersistedCam;
                final movedEnough = prev == null ||
                    (prev.$1 - target.latitude).abs() > 0.0005 ||
                    (prev.$2 - target.longitude).abs() > 0.0005 ||
                    (prev.$3 - cam.zoom).abs() > 0.2;
                if (movedEnough) {
                  _cameraSaveTimer?.cancel();
                  final latToSave = target.latitude;
                  final lngToSave = target.longitude;
                  final zoomToSave = cam.zoom;
                  _cameraSaveTimer = Timer(const Duration(milliseconds: 2500), () {
                    _lastPersistedCam = (latToSave, lngToSave, zoomToSave);
                    unawaited(AppPreferences.setLastCamera(widget.db, latToSave, lngToSave, zoomToSave));
                  });
                }
              }
              unawaited(_checkSuggestedMapPack(target));
              if (_crosshairMode && mounted) {
                setState(() => _crosshairTarget = target);
                unawaited(_updateCrosshairAddress(target));
              }
            }
          },
          onMapClick: (Point<double> point, LatLng coords) {
            _loader?.handleMapClick(point, coords);
          },
          onMapLongClick: (Point<double> point, LatLng coords) {
            HapticFeedback.mediumImpact();
            unawaited(_showMapLongPressSheet(coords));
          },
          ),
          ),
        ),
        if (_navController != null && !_followNavCamera)
          Positioned(
            left: 14,
            bottom: 92,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF1565C0),
                foregroundColor: Colors.white,
                elevation: 5,
              ),
              onPressed: () {
                setState(() => _followNavCamera = true);
                final pos = _lastGpsPosition;
                if (pos != null) {
                  _controller?.animateCamera(
                    CameraUpdate.newCameraPosition(
                      CameraPosition(
                        target: LatLng(pos.latitude, pos.longitude),
                        zoom: 16.5,
                        bearing: (_headingUpNav && pos.heading > 0) ? pos.heading : 0,
                      ),
                    ),
                  );
                }
              },
              icon: const Icon(Icons.my_location, size: 18),
              label: const Text('กลับไปตามรถ'),
            ),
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
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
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
                                          : nav.isRerouting
                                              ? 'กำลังคำนวณเส้นทางใหม่...'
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
                                tooltip: 'สั่งงานด้วยเสียงระหว่างนำทาง',
                                visualDensity: VisualDensity.compact,
                                onPressed: _handleInNavVoiceCommand,
                                icon: const Icon(Icons.mic, color: Colors.white),
                              ),
                              IconButton(
                                tooltip: _headingUpNav
                                    ? 'หมุนตามทิศขับรถ (แตะเพื่อล็อกทิศเหนือ)'
                                    : 'ล็อกทิศเหนือ (แตะเพื่อหมุนตามทิศขับรถ)',
                                visualDensity: VisualDensity.compact,
                                onPressed: () {
                                  setState(() => _headingUpNav = !_headingUpNav);
                                  if (!_headingUpNav && _controller?.cameraPosition != null) {
                                    final pos = _controller!.cameraPosition!;
                                    _controller?.animateCamera(
                                      CameraUpdate.newCameraPosition(
                                        CameraPosition(
                                          target: pos.target,
                                          zoom: pos.zoom,
                                          bearing: 0,
                                        ),
                                      ),
                                    );
                                  }
                                },
                                icon: Icon(
                                  _headingUpNav ? Icons.explore : Icons.north,
                                  color: Colors.white,
                                ),
                              ),
                              IconButton(
                                tooltip: nav.voiceEnabled ? 'ปิดเสียงนำทาง' : 'เปิดเสียงนำทาง',
                                visualDensity: VisualDensity.compact,
                                onPressed: nav.toggleVoice,
                                icon: Icon(
                                  nav.voiceEnabled ? Icons.volume_up : Icons.volume_off,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                          if (!nav.arrived) ...[
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.black26,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    '${nav.speedKmh.round()} กม./ชม.',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '${nav.formattedRemainingDistance} · ${nav.formattedRemainingDuration} (${nav.formattedArrivalTime})',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.9),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                            if (nav.nextStep != null && nav.nextStep!.maneuverType != 'arrive') ...[
                              const SizedBox(height: 4),
                              Text(
                                'จากนั้น: ${nav.nextStep!.instructionTh}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.amber.shade200,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ],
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
                            tooltip: 'ค้นหาและสั่งนำทางด้วยเสียง',
                            visualDensity: VisualDensity.compact,
                            onPressed: widget.onVoiceSearch,
                            icon: Icon(
                              Icons.mic,
                              size: 22,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                          IconButton(
                            tooltip: _hasCoreLandmarksUpdate
                                ? 'แพ็คแผนที่ออฟไลน์ (มีอัปเดตพิกัดใหม่)'
                                : 'แพ็คแผนที่ออฟไลน์',
                            visualDensity: VisualDensity.compact,
                            onPressed: widget.onOpenPackManager,
                            icon: Badge(
                              isLabelVisible: _hasCoreLandmarksUpdate,
                              backgroundColor: Colors.orange.shade800,
                              smallSize: 8,
                              child: const Icon(Icons.layers_outlined, size: 20),
                            ),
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
                      _mapQuickPill(
                        icon: Icons.tune,
                        label: _activeFilterLabel,
                        selected: _hasActiveFilter,
                        onTap: _openFilterSheet,
                      ),
                      if (AppPreferences.defaultAssignee.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        _mapQuickPill(
                          icon: Icons.badge_outlined,
                          label: 'งานของฉัน',
                          selected: _selectedAssignee == AppPreferences.defaultAssignee,
                          onTap: () async {
                            HapticFeedback.selectionClick();
                            final me = AppPreferences.defaultAssignee;
                            final next = _selectedAssignee == me ? null : me;
                            setState(() => _selectedAssignee = next);
                            await _loader?.setAdminFilters(
                              district: _selectedDistrict,
                              subdistrict: _selectedSubdistrict,
                              assignee: _selectedAssignee,
                            );
                          },
                        ),
                      ],
                      const SizedBox(width: 8),
                      _mapQuickPill(
                        icon: (_showPois && _enabledPoiCategories.isNotEmpty)
                            ? Icons.place
                            : Icons.place_outlined,
                        label: (!_showPois || _enabledPoiCategories.isEmpty)
                            ? 'จุดสำคัญ (ปิด)'
                            : _enabledPoiCategories.length == _poiCategoryOptions.length
                                ? 'จุดสำคัญ (ทั้งหมด)'
                                : 'จุดสำคัญ (${_enabledPoiCategories.length})',
                        selected: _showPois && _enabledPoiCategories.isNotEmpty,
                        onTap: _openPoiFilterSheet,
                      ),
                      const SizedBox(width: 8),
                      _mapQuickPill(
                        icon: _satelliteMode
                            ? Icons.satellite_alt
                            : _darkMode
                                ? Icons.dark_mode
                                : Icons.layers_outlined,
                        label: _mapLayerPillLabel,
                        selected: _satelliteMode || _darkMode,
                        onTap: _openMapLayersSheet,
                      ),
                      const SizedBox(width: 8),
                      _mapQuickPill(
                        icon: Icons.route_outlined,
                        label: 'ภารกิจ',
                        selected: _missionQueue.isNotEmpty || _activeMultiStops != null,
                        onTap: _openMultiStopPlanner,
                      ),
                      const SizedBox(width: 8),
                      _mapQuickPill(
                        icon: _tripLogService.isRecording
                            ? Icons.stop_circle
                            : Icons.fiber_manual_record,
                        label: _tripLogService.isRecording
                            ? 'หยุด ${_tripDistanceKm.toStringAsFixed(1)} กม.'
                            : 'บันทึกทาง',
                        selected: _tripLogService.isRecording,
                        onTap: _toggleTripRecording,
                      ),
                    ],
                  ),
                ),
                if (_gpsIssueKind != null && !_gpsIssueDismissed && !_crosshairMode) ...[
                  const SizedBox(height: 8),
                  Material(
                    elevation: 3,
                    borderRadius: BorderRadius.circular(14),
                    color: _gpsIssueKind == 'reduced_accuracy'
                        ? Colors.orange.shade100
                        : Colors.red.shade100,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      child: Row(
                        children: [
                          Icon(
                            _gpsIssueKind == 'reduced_accuracy'
                                ? Icons.gps_not_fixed
                                : Icons.location_off_outlined,
                            size: 18,
                            color: _gpsIssueKind == 'reduced_accuracy'
                                ? Colors.orange.shade900
                                : Colors.red.shade900,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              switch (_gpsIssueKind) {
                                'service_off' => 'GPS ปิดอยู่ — เปิดเพื่อปักหมุดและนำทางแม่นยำ',
                                'permission_denied' => 'ยังไม่ได้รับสิทธิ์ GPS — กรุณาอนุญาตตำแหน่ง',
                                _ => 'GPS ตั้งเป็นตำแหน่งหยาบ — แนะนำเปิด "แม่นยำสูง (Precise)"',
                              },
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: _gpsIssueKind == 'reduced_accuracy'
                                    ? Colors.orange.shade900
                                    : Colors.red.shade900,
                              ),
                            ),
                          ),
                          FilledButton.tonal(
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            ),
                            onPressed: () {
                              if (_gpsIssueKind == 'service_off') {
                                Geolocator.openLocationSettings();
                              } else {
                                Geolocator.openAppSettings();
                              }
                            },
                            child: Text(
                              _gpsIssueKind == 'service_off' ? 'เปิด GPS' : 'ตั้งค่า',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            iconSize: 16,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                            onPressed: () => setState(() => _gpsIssueDismissed = true),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (_suggestedSwitchPack != null && !_crosshairMode) ...[
                  const SizedBox(height: 8),
                  Material(
                    elevation: 3,
                    borderRadius: BorderRadius.circular(14),
                    color: Theme.of(context).colorScheme.secondaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      child: Row(
                        children: [
                          Icon(
                            _suggestedSwitchPack!.installed
                                ? Icons.swap_horiz
                                : Icons.download_for_offline_outlined,
                            size: 18,
                            color: Theme.of(context).colorScheme.onSecondaryContainer,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _suggestedSwitchPack!.installed
                                  ? 'เข้าเขต ${_suggestedSwitchPack!.spec.nameTh} แล้ว'
                                  : 'นอกเขตแพ็คปัจจุบัน — แนะนำโหลด ${_suggestedSwitchPack!.spec.nameTh}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Theme.of(context).colorScheme.onSecondaryContainer,
                              ),
                            ),
                          ),
                          FilledButton.tonal(
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            ),
                            onPressed: () {
                              final pack = _suggestedSwitchPack!;
                              if (pack.installed) {
                                unawaited(_switchToPackInPlace(pack));
                              } else {
                                widget.onOpenPackManager?.call();
                              }
                            },
                            child: Text(
                              _suggestedSwitchPack!.installed ? 'สลับแผนที่' : 'โหลดแพ็ค',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            iconSize: 16,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                            onPressed: () => setState(() {
                              _dismissedSwitchPackId = _suggestedSwitchPack?.spec.id;
                              _suggestedSwitchPack = null;
                            }),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (_missionQueue.isNotEmpty && _missionIndex < _missionQueue.length && !_crosshairMode) ...[
                  const SizedBox(height: 8),
                  _buildDailyMissionCard(_missionQueue[_missionIndex]),
                ],
                if (_nearbyPendingPin != null && !_crosshairMode) ...[
                  const SizedBox(height: 8),
                  Material(
                    elevation: 3,
                    borderRadius: BorderRadius.circular(14),
                    color: Colors.amber.shade100,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      child: Row(
                        children: [
                          Icon(Icons.notifications_active_outlined,
                              size: 18, color: Colors.amber.shade900),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'ใกล้หมุดรอเยี่ยม: บ้านเลขที่ ${_nearbyPendingPin!.pin.houseNo}'
                              '${_nearbyPendingPin!.pin.moo.isNotEmpty ? ' ม.${_nearbyPendingPin!.pin.moo}' : ''}'
                              ' (${_nearbyPendingPin!.meters.round()} ม.)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.amber.shade900,
                              ),
                            ),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            onPressed: () {
                              final p = _nearbyPendingPin!.pin;
                              _showPinBottomSheet(p.id);
                            },
                            child: const Text('เปิดดู'),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            iconSize: 16,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            onPressed: () {
                              setState(() {
                                _dismissedNearbyPinId = _nearbyPendingPin?.pin.id;
                                _nearbyPendingPin = null;
                              });
                            },
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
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
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LinearProgressIndicator(
                        value: nav.progressFraction,
                        minHeight: 4,
                        color: const Color(0xFF2E7D32),
                        backgroundColor: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                      ),
                      Padding(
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
                                        : '${nav.formattedRemainingDuration} (${nav.formattedRemainingDistance}) · ${(nav.progressFraction * 100).round()}%',
                                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                                          color: Theme.of(ctx).brightness == Brightness.dark
                                              ? Colors.green.shade300
                                              : const Color(0xFF1B5E20),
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
                                HapticFeedback.selectionClick();
                                setState(() => _followNavCamera = true);
                                _goToMyLocation();
                              },
                              icon: const Icon(Icons.my_location, size: 18),
                            ),
                            const SizedBox(width: 6),
                            FilledButton(
                              style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
                              onPressed: () {
                                HapticFeedback.lightImpact();
                                _stopInAppNavigation();
                              },
                              child: const Text('จบ'),
                            ),
                          ],
                        ),
                      ),
                    ],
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
                      _movingPin != null
                          ? 'ย้ายตำแหน่งหมุดบ้านเลขที่ ${_movingPin!.houseNo}${_movingPin!.moo.isNotEmpty ? ' ม.${_movingPin!.moo}' : ''}'
                              '${_crosshairTarget != null ? ' (${_crosshairTarget!.latitude.toStringAsFixed(5)}, ${_crosshairTarget!.longitude.toStringAsFixed(5)})' : ''}'
                          : 'เลื่อนแผนที่ให้ปลายหมุดตรงหลังคาบ้าน'
                              '${_crosshairTarget != null ? ' (${_crosshairTarget!.latitude.toStringAsFixed(5)}, ${_crosshairTarget!.longitude.toStringAsFixed(5)})' : ''}',
                      style: Theme.of(context).textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                    if (_crosshairAddress != null && _crosshairAddress!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        'ใกล้: $_crosshairAddress',
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                              color: Theme.of(context).colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        OutlinedButton(
                          onPressed: () => setState(() {
                            _crosshairMode = false;
                            _movingPin = null;
                          }),
                          child: const Text('ยกเลิก'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF1565C0),
                            foregroundColor: Colors.white,
                          ),
                          onPressed: _locatingGps ? null : _goToMyLocation,
                          icon: const Icon(Icons.my_location, size: 16),
                          label: const Text('GPS'),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _confirmCrosshairPin,
                            icon: const Icon(Icons.check, size: 18),
                            label: Text(_movingPin != null ? 'บันทึกตำแหน่งใหม่' : 'ยืนยันจุดนี้'),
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
          // Bottom row: legend pill on left + My Location & Pin FABs on right (never overlaps)
          Positioned(
            top: 132,
            right: 12,
            child: SafeArea(
              child: MapNorthCompassButton(
                bearingDegrees: _cameraBearing,
                onResetNorth: () {
                  HapticFeedback.selectionClick();
                  final cam = _controller?.cameraPosition;
                  if (cam != null) {
                    _controller?.animateCamera(
                      CameraUpdate.newCameraPosition(
                        CameraPosition(
                          target: cam.target,
                          zoom: cam.zoom,
                          bearing: 0,
                        ),
                      ),
                    );
                    setState(() => _cameraBearing = 0);
                  }
                },
              ),
            ),
          ),
          if (_navController == null && _activeRoute == null && !_routing)
            Positioned(
              left: 12,
              bottom: 66,
              child: MapScaleBar(
                zoom: _cameraZoom,
                latitude: _cameraLat,
              ),
            ),
          Positioned(
            left: 12,
            right: 16,
            bottom: 16,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Flexible(
                  child: Material(
                    elevation: 2,
                    borderRadius: BorderRadius.circular(14),
                    color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.92),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 3,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            _isCapped ? '$_visiblePinCount+ หมุด' : '$_visiblePinCount หมุด',
                            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                          InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () async {
                              HapticFeedback.selectionClick();
                              final next = _selectedVisitStatus == 'PENDING_VISIT' ? null : 'PENDING_VISIT';
                              setState(() => _selectedVisitStatus = next);
                              await _loader?.setVisitStatusFilter(next);
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                              decoration: _selectedVisitStatus == 'PENDING_VISIT'
                                  ? BoxDecoration(
                                      color: const Color(0xFF0277BD).withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(8),
                                    )
                                  : null,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _dot(const Color(0xFF0277BD)),
                                  Text(
                                    ' รอเยี่ยม',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: _selectedVisitStatus == 'PENDING_VISIT'
                                          ? FontWeight.bold
                                          : FontWeight.normal,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () async {
                              HapticFeedback.selectionClick();
                              final next = _selectedVisitStatus == 'VISITED' ? null : 'VISITED';
                              setState(() => _selectedVisitStatus = next);
                              await _loader?.setVisitStatusFilter(next);
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                              decoration: _selectedVisitStatus == 'VISITED'
                                  ? BoxDecoration(
                                      color: const Color(0xFF2E7D32).withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(8),
                                    )
                                  : null,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _dot(const Color(0xFF2E7D32)),
                                  Text(
                                    ' เยี่ยมแล้ว',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: _selectedVisitStatus == 'VISITED'
                                          ? FontWeight.bold
                                          : FontWeight.normal,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _dot(const Color(0xFFF57C00)),
                              const Text(' รอซิงก์', style: TextStyle(fontSize: 11)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    GestureDetector(
                      onLongPress: () {
                        HapticFeedback.mediumImpact();
                        _showVoiceCommandsHelpSheet();
                      },
                      child: FloatingActionButton.small(
                        heroTag: 'voice_command_fab',
                        tooltip: 'สั่งงาน / นำทางด้วยเสียง (กดค้างเพื่อดูคำสั่งทั้งหมด)',
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          _handleInNavVoiceCommand();
                        },
                        backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                        foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
                        child: const Icon(Icons.mic),
                      ),
                    ),
                    const SizedBox(height: 10),
                    FloatingActionButton(
                      heroTag: 'my_location_fab',
                      tooltip: 'ตำแหน่งของฉัน (GPS)',
                      elevation: 5,
                      shape: const CircleBorder(
                        side: BorderSide(color: Colors.white, width: 2.2),
                      ),
                      onPressed: _locatingGps
                          ? null
                          : () {
                              HapticFeedback.selectionClick();
                              _goToMyLocation();
                            },
                      backgroundColor: const Color(0xFF1565C0),
                      foregroundColor: Colors.white,
                      child: _locatingGps
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.4,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.my_location, size: 26),
                    ),
                    const SizedBox(height: 10),
                    FloatingActionButton.extended(
                      heroTag: 'add_pin_crosshair_fab',
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        _enterCrosshairMode();
                      },
                      icon: const Icon(Icons.add_location_alt),
                      label: const Text('ปักหมุด'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _mapQuickPill({
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final bg = selected ? scheme.primary : scheme.surface;
    final fg = selected ? scheme.onPrimary : scheme.onSurface;
    return Material(
      elevation: 2,
      borderRadius: BorderRadius.circular(20),
      color: bg,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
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

  Future<void> _shareMissionStopToLine(MissionStop stop) async {
    HousePin? pin;
    if (stop.pinId != null) {
      pin = await widget.db.getPinById(stop.pinId!);
    }
    if (!mounted) return;
    final statusLabel = switch (pin?.visitStatus) {
      'VISITED' => 'เยี่ยมแล้ว',
      'NOT_FOUND' => 'ไม่พบผู้พัก',
      'PENDING_VISIT' => 'รอเยี่ยม',
      _ => null,
    };
    final shareText = stop.buildLineShareText(statusLabel: statusLabel);
    final existingPhoto = (pin?.photoPath != null &&
            pin!.photoPath!.isNotEmpty &&
            File(pin.photoPath!).existsSync())
        ? pin.photoPath!
        : null;

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'แชร์ภารกิจเข้ากลุ่ม LINE',
                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                stop.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFF00B900),
                  child: Icon(Icons.chat_outlined, color: Colors.white, size: 20),
                ),
                title: const Text('แชร์เป็นข้อความ + ลิงก์พิกัด'),
                subtitle: const Text('ชื่อผู้รับ, เลขคดี, เอกสาร, พิกัด และลิงก์ Google Maps'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await SharePlus.instance.share(ShareParams(text: shareText));
                },
              ),
              const Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: Colors.teal.shade700,
                  child: const Icon(Icons.photo_camera_outlined, color: Colors.white, size: 20),
                ),
                title: Text(
                  existingPhoto != null
                      ? 'แชร์ภาพถ่ายหน้าบ้าน + ข้อความ'
                      : 'ถ่ายรูปหน้าบ้าน (ลายน้ำ) แล้วแชร์ทันที',
                ),
                subtitle: Text(
                  existingPhoto != null
                      ? 'ส่งรูปที่ถ่ายไว้พร้อมรายละเอียดเข้ากลุ่ม LINE'
                      : 'เปิดกล้องประทับลายน้ำวัน-พิกัด-บ้านเลขที่แล้วส่งต่อ',
                ),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  String? photoToShare = existingPhoto;
                  if (photoToShare == null) {
                    final shot = await _photoService.takePhoto();
                    if (shot == null) return;
                    if (AppPreferences.photoWatermarkEnabled) {
                      final lines = CameraPhotoService.formatWatermarkLines(
                        houseNo: stop.houseNo.isNotEmpty ? stop.houseNo : stop.label,
                        moo: stop.moo,
                        subdistrict: stop.subdistrict,
                        lat: shot.lat ?? stop.lat,
                        lng: shot.lng ?? stop.lng,
                      );
                      await _photoService.stampWatermark(shot.savedPath, lines);
                    }
                    photoToShare = shot.savedPath;
                    if (stop.pinId != null) {
                      await (widget.db.update(widget.db.housePins)
                            ..where((t) => t.id.equals(stop.pinId!)))
                          .write(
                        HousePinsCompanion(
                          photoPath: Value(photoToShare),
                          syncStatus: const Value('PENDING'),
                          updatedAt: Value(DateTime.now().toUtc()),
                        ),
                      );
                    }
                  }
                  await SharePlus.instance.share(
                    ShareParams(files: [XFile(photoToShare)], text: shareText),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDailyMissionCard(MissionStop stop) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = stop.isHousePin
        ? (isDark ? scheme.primaryContainer : Colors.teal.shade50)
        : (isDark ? scheme.tertiaryContainer : Colors.orange.shade50);
    final titleColor = stop.isHousePin
        ? (isDark ? scheme.onPrimaryContainer : Colors.teal.shade900)
        : (isDark ? scheme.onTertiaryContainer : Colors.deepOrange.shade900);
    final detailLine = stop.dispatchSummaryLine;
    final dueInfo = CourtPinMetaStore.evaluateDueDate(stop.dueDate);

    return Material(
      elevation: 4,
      borderRadius: BorderRadius.circular(14),
      color: cardBg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  stop.isHousePin ? Icons.assignment_turned_in_outlined : Icons.local_gas_station,
                  size: 18,
                  color: titleColor,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'ภารกิจ (${_missionIndex + 1}/${_missionQueue.length}): ${stop.label}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: titleColor,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _openMissionQueueManager,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: Size.zero,
                  ),
                  child: const Text('จัดการคิว', style: TextStyle(fontSize: 12)),
                ),
                IconButton(
                  tooltip: 'ปิดโหมดภารกิจ',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  icon: Icon(Icons.close, size: 18, color: titleColor),
                  onPressed: () {
                    setState(() {
                      _missionQueue = const [];
                      _missionIndex = 0;
                    });
                    unawaited(MissionQueueService.clear(widget.db));
                  },
                ),
              ],
            ),
            if (detailLine.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                detailLine,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: titleColor.withValues(alpha: 0.9),
                ),
              ),
            ],
            if (dueInfo != null &&
                (dueInfo.urgency == DueUrgency.overdue ||
                    dueInfo.urgency == DueUrgency.today ||
                    dueInfo.urgency == DueUrgency.soon)) ...[
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: dueInfo.badgeColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '⏰ ${dueInfo.badgeLabel}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: dueInfo.badgeColor,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (stop.isHousePin) ...[
                    FilledButton.icon(
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        _openCourtDeliveryCheckIn();
                      },
                      icon: const Icon(Icons.fact_check_outlined, size: 15),
                      label: const Text('บันทึกผลส่งหมาย', style: TextStyle(fontSize: 12)),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.green.shade700,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      ),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton.icon(
                      onPressed: _updateCurrentMissionPinToGps,
                      icon: const Icon(Icons.edit_location_alt_outlined, size: 15),
                      label: const Text('ปักจุดจริง', style: TextStyle(fontSize: 12)),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      ),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton.icon(
                      onPressed: _handleMissionPhoto,
                      icon: const Icon(Icons.camera_alt_outlined, size: 15),
                      label: const Text('ถ่ายรูป', style: TextStyle(fontSize: 12)),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      ),
                    ),
                  ] else ...[
                    FilledButton.icon(
                      onPressed: () => _handleMissionCheckIn('DONE'),
                      icon: const Icon(Icons.check_circle_outline, size: 15),
                      label: const Text('แวะเสร็จแล้ว → ไปต่อ', style: TextStyle(fontSize: 12)),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.deepOrange.shade700,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      ),
                    ),
                  ],
                  const SizedBox(width: 6),
                  OutlinedButton.icon(
                    onPressed: _openMissionQueueManager,
                    icon: const Icon(Icons.add_location_alt_outlined, size: 15),
                    label: const Text('+ แวะ', style: TextStyle(fontSize: 12)),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    ),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton.icon(
                    onPressed: () => _navigateDirectlyTo(
                      toLat: stop.lat,
                      toLng: stop.lng,
                      label: stop.label,
                    ),
                    icon: const Icon(Icons.navigation_outlined, size: 15),
                    label: const Text('นำทาง', style: TextStyle(fontSize: 12)),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    ),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton.icon(
                    onPressed: () {
                      final remaining = _missionQueue.sublist(_missionIndex);
                      _mapsIo.openMultiStopInGoogleMaps(
                        stops: remaining.map((s) => (s.lat, s.lng)).toList(),
                        originLat: _lastGpsPosition?.latitude,
                        originLng: _lastGpsPosition?.longitude,
                      );
                    },
                    icon: const Icon(Icons.map_outlined, size: 15),
                    label: const Text('Maps', style: TextStyle(fontSize: 12)),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    ),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton.icon(
                    onPressed: () => _shareMissionStopToLine(stop),
                    icon: const Icon(Icons.share_outlined, size: 15),
                    label: const Text('แชร์ LINE', style: TextStyle(fontSize: 12)),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    ),
                  ),
                  const SizedBox(width: 6),
                  TextButton(
                    onPressed: () => _advanceMissionStop(),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    ),
                    child: const Text('ข้าม →', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showVoiceCommandsHelpSheet() async {
    const groups = <(String, List<String>)>[
      (
        'นำทางด้วยเสียง',
        [
          'นำทางไป ปั๊มน้ำมัน ใกล้สุด',
          'พาไป ร้านอาหาร ใกล้ฉัน',
          'นำทางไป ตำบลโสกนกเต็น หมู่ 2',
          'กลับศาล',
          'หยุดนำทาง',
        ],
      ),
      (
        'ถามข้อมูลระหว่างขับรถ',
        [
          'อยู่ไหน',
          'เหลืออีกกี่กิโล',
          'ตำแหน่งของฉัน',
        ],
      ),
      (
        'โหมดภารกิจและบันทึกเส้นทาง',
        [
          'เยี่ยมแล้ว',
          'ไม่พบตัว',
          'ไปหลังถัดไป',
          'เริ่มบันทึกเส้นทาง',
          'หยุดบันทึกเส้นทาง',
        ],
      ),
      (
        'ควบคุมแผนที่และเสียง',
        [
          'โหมดกลางคืน',
          'โหมดปกติ',
          'โหมดดาวเทียม',
          'ปักหมุดตรงนี้',
          'ปิดเสียง',
          'เปิดเสียง',
        ],
      ),
    ];

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.72),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Icon(Icons.mic, color: Colors.teal),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'คำสั่งเสียงแฮนด์ฟรีทั้งหมด (แตะเพื่อลองใช้งาน)',
                        style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                for (final g in groups) ...[
                  Text(g.$1, style: Theme.of(ctx).textTheme.labelLarge),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: g.$2
                        .map(
                          (cmd) => ActionChip(
                            label: Text('"$cmd"', style: const TextStyle(fontSize: 12.5)),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              _handleInNavVoiceCommand(spokenOverride: cmd);
                            },
                          ),
                        )
                        .toList(growable: false),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  static const List<({String id, String label, IconData icon, Color color})> _poiCategoryOptions = [
    (id: 'village', label: 'หมู่บ้าน / ชุมชน', icon: Icons.holiday_village_outlined, color: Color(0xFF00897B)),
    (id: 'government', label: 'ราชการ / ตำรวจ', icon: Icons.account_balance_outlined, color: Color(0xFF1565C0)),
    (id: 'school', label: 'โรงเรียน', icon: Icons.school_outlined, color: Color(0xFF7B1FA2)),
    (id: 'fuel', label: 'ปั๊มน้ำมัน', icon: Icons.local_gas_station_outlined, color: Color(0xFFE64A19)),
    (id: 'market', label: '7-11 / ห้าง / ตลาด', icon: Icons.storefront_outlined, color: Color(0xFF00838F)),
    (id: 'restaurant', label: 'ร้านอาหาร', icon: Icons.restaurant_outlined, color: Color(0xFFD84315)),
    (id: 'justice', label: 'ศาล / ยุติธรรม', icon: Icons.gavel_outlined, color: Color(0xFF311B92)),
    (id: 'hospital', label: 'โรงพยาบาล', icon: Icons.local_hospital_outlined, color: Color(0xFFC62828)),
    (id: 'temple', label: 'วัด / ศาสนสถาน', icon: Icons.temple_buddhist_outlined, color: Color(0xFFF9A825)),
    (id: 'cafe', label: 'คาเฟ่ / กาแฟ', icon: Icons.local_cafe_outlined, color: Color(0xFF6D4C41)),
    (id: 'lodging', label: 'โรงแรม / ที่พัก', icon: Icons.hotel_outlined, color: Color(0xFF5E35B1)),
    (id: 'auto', label: 'อู่ซ่อมรถ / EV', icon: Icons.car_repair_outlined, color: Color(0xFF455A64)),
    (id: 'tourism', label: 'ท่องเที่ยว / สวน', icon: Icons.park_outlined, color: Color(0xFF2E7D32)),
  ];

  Future<void> _applyPoiSelection({
    required bool showPois,
    required Set<String> categories,
  }) async {
    setState(() {
      _showPois = showPois;
      _enabledPoiCategories = Set<String>.from(categories);
    });
    await AppPreferences.setEnabledPoiCategories(widget.db, _enabledPoiCategories);
    await _loader?.setPoiCategories(_enabledPoiCategories);
    await _loader?.setShowPois(_showPois && _enabledPoiCategories.isNotEmpty);
  }

  Future<void> _openPoiFilterSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          Future<void> updateSelection(bool show, Set<String> cats) async {
            await _applyPoiSelection(showPois: show, categories: cats);
            setSheetState(() {});
          }

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.78),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      secondary: const Icon(Icons.place, color: Colors.teal),
                      title: const Text(
                        'แสดงจุดสำคัญและหมู่บ้านบนแผนที่',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        !_showPois || _enabledPoiCategories.isEmpty
                            ? 'ปิดการแสดงจุดสำคัญอยู่'
                            : 'กำลังแสดง ${_enabledPoiCategories.length} หมวดหมู่',
                      ),
                      value: _showPois && _enabledPoiCategories.isNotEmpty,
                      onChanged: (v) async {
                        if (v) {
                          final nextCats = _enabledPoiCategories.isEmpty
                              ? Set<String>.from(AppPreferences.defaultPoiCategories)
                              : _enabledPoiCategories;
                          await updateSelection(true, nextCats);
                        } else {
                          await updateSelection(false, _enabledPoiCategories);
                        }
                      },
                    ),
                    const SizedBox(height: 6),
                    Text('พรีเซ็ตด่วน', style: Theme.of(ctx).textTheme.labelLarge),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ActionChip(
                          label: const Text('งานลงพื้นที่', style: TextStyle(fontSize: 12)),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => updateSelection(
                            true,
                            {'village', 'government', 'school', 'fuel', 'market', 'justice', 'hospital'},
                          ),
                        ),
                        ActionChip(
                          label: const Text('เดินทาง / ขับรถ', style: TextStyle(fontSize: 12)),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => updateSelection(
                            true,
                            {'fuel', 'market', 'restaurant', 'cafe', 'auto'},
                          ),
                        ),
                        ActionChip(
                          label: const Text('เปิดทั้งหมด', style: TextStyle(fontSize: 12)),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => updateSelection(
                            true,
                            _poiCategoryOptions.map((e) => e.id).toSet(),
                          ),
                        ),
                        ActionChip(
                          label: const Text('ซ่อนทั้งหมด', style: TextStyle(fontSize: 12)),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => updateSelection(false, <String>{}),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text('เลือกหมวดหมู่ที่ต้องการแสดง', style: Theme.of(ctx).textTheme.labelLarge),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _poiCategoryOptions.map((opt) {
                        final selected = _showPois && _enabledPoiCategories.contains(opt.id);
                        return FilterChip(
                          avatar: Icon(opt.icon, size: 16, color: selected ? opt.color : Colors.grey),
                          label: Text(opt.label, style: const TextStyle(fontSize: 12.5)),
                          visualDensity: VisualDensity.compact,
                          selected: selected,
                          onSelected: (on) async {
                            final next = Set<String>.from(_enabledPoiCategories);
                            if (on) {
                              next.add(opt.id);
                            } else {
                              next.remove(opt.id);
                            }
                            await updateSelection(next.isNotEmpty, next);
                          },
                        );
                      }).toList(growable: false),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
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
