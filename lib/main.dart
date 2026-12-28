import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:path/path.dart' as p;

import 'core/config/app_preferences.dart';
import 'core/config/low_ram_config.dart';
import 'core/db/app_database.dart';
import 'core/io/court_dispatch_import_service.dart';
import 'core/io/google_maps_io_service.dart';
import 'core/io/pin_export_service.dart';
import 'core/io/pin_import_service.dart';
import 'core/io/qr_pin_codec.dart';
import 'core/io/share_intent_service.dart';
import 'core/map/map_pack_manager.dart';
import 'core/map/place_landmark_seeder.dart';
import 'core/routing/mission_queue_service.dart';
import 'core/routing/route_service.dart';
import 'core/search/longdo_search_service.dart';
import 'core/search/search_history_service.dart';
import 'core/search/smart_search_helper.dart';
import 'core/search/voice_search_service.dart';
import 'core/sync/supabase_sync_service.dart';
import 'core/sync/sync_service.dart';
import 'features/dashboard/summary_tab.dart';
import 'features/import/court_dispatch_mission_sheet.dart';
import 'features/import/import_dedup_modal.dart';
import 'features/map/map_packs_screen.dart';
import 'features/map/map_screen.dart';
import 'features/pins/pin_editor_sheet.dart';
import 'features/sync/sync_settings_and_conflicts_screen.dart';

/// Optional build-time defaults via `--dart-define=SYNC_WEBAPP_URL=...`
const String kSyncWebAppUrl = String.fromEnvironment('SYNC_WEBAPP_URL', defaultValue: '');
const String kSyncApiKey = String.fromEnvironment('SYNC_API_KEY', defaultValue: '');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = AppDatabase();
  runApp(PinMapApp(db: db));
}

class PinMapApp extends StatefulWidget {
  const PinMapApp({super.key, required this.db});
  final AppDatabase db;

  @override
  State<PinMapApp> createState() => _PinMapAppState();
}

class _PinMapAppState extends State<PinMapApp> {
  @override
  void dispose() {
    widget.db.close();
    super.dispose();
  }

  ThemeData _buildAppTheme(Brightness brightness) {
    return ThemeData(
      colorSchemeSeed: Colors.teal,
      brightness: brightness,
      useMaterial3: true,
      visualDensity: VisualDensity.standard,
      cardTheme: CardThemeData(
        elevation: brightness == Brightness.dark ? 2.5 : 1.5,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        showDragHandle: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppPreferences.themeModeNotifier,
      builder: (context, themeMode, _) => ValueListenableBuilder<double>(
        valueListenable: AppPreferences.textScaleNotifier,
        builder: (context, textScale, _) => MaterialApp(
          title: 'MyMap',
          debugShowCheckedModeBanner: false,
          themeMode: themeMode,
          theme: _buildAppTheme(Brightness.light),
          darkTheme: _buildAppTheme(Brightness.dark),
          builder: (ctx, child) {
            final mq = MediaQuery.of(ctx);
            return MediaQuery(
              data: mq.copyWith(
                textScaler: TextScaler.linear(textScale),
              ),
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: HomeShell(db: widget.db),
        ),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.db});
  final AppDatabase db;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  late final PinImportService _importService;
  late final ShareIntentService _shareIntentService;
  late final MapPackManager _packManager;
  final _mapsIo = GoogleMapsIoService();
  final _exportService = const PinExportService();
  final _routeService = RouteService();
  final _voiceSearch = const VoiceSearchService();
  LongdoSearchService _longdoSearch = LongdoSearchService();
  final _listSearchCtrl = TextEditingController();
  final Map<String, SyncConflict> _cachedConflicts = {};
  final ValueNotifier<MapFocusRequest?> _mapFocusRequest = ValueNotifier(null);
  StreamSubscription<IncomingSharePayload>? _shareSub;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _isOffline = false;
  DateTime? _lastBackPress;

  int _tabIndex = 0;
  int _packVersion = 0;
  int _landmarksVersion = 0;
  bool _syncing = false;
  String _searchQuery = '';
  String? _listStatusFilter; // null, 'PENDING_VISIT', 'VISITED', 'PENDING_SYNC'
  bool _onlyMyAssignee = false;
  bool _sortByNearest = false;
  Position? _userGps;
  Timer? _searchDebounce;
  List<HousePin>? _searchResults;
  List<PlaceLandmark>? _landmarkResults;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _importService = PinImportService(widget.db);
    _packManager = MapPackManager(widget.db);
    unawaited(_packManager.loadHighRamMode());
    unawaited(AppPreferences.load(widget.db));
    unawaited(_reloadLongdoService());
    _shareIntentService = ShareIntentService();
    _shareSub = _shareIntentService.stream.listen(_handleIncomingShare);
    unawaited(_shareIntentService.initialize());
    unawaited(_initConnectivityMonitor());
    unawaited(
      PlaceLandmarkSeeder(widget.db).seedIfEmpty().then((inserted) {
        if (inserted > 0 && mounted) {
          setState(() => _landmarksVersion++);
        }
      }),
    );
  }

  Future<void> _initConnectivityMonitor() async {
    try {
      final initial = await Connectivity().checkConnectivity();
      if (mounted) {
        setState(() => _isOffline = initial.every((r) => r == ConnectivityResult.none));
      }
      _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
        if (!mounted) return;
        final wasOffline = _isOffline;
        final nowOffline = results.every((r) => r == ConnectivityResult.none);
        setState(() => _isOffline = nowOffline);
        if (wasOffline && !nowOffline) {
          unawaited(_notifyPendingSyncWhenBackOnline());
        }
      });
    } catch (_) {
      // Safe no-op in unit tests without connectivity platform channel.
    }
  }

  Future<void> _notifyPendingSyncWhenBackOnline() async {
    if (_syncing) return;
    final pending = await (widget.db.select(widget.db.housePins)
          ..where((t) => t.syncStatus.equals('PENDING')))
        .get();
    if (!mounted || pending.isEmpty) return;

    // Auto-sync silently to Court Pin Map (Supabase) when configured
    final sbKey = (await widget.db.getSyncMeta(SupabaseSyncService.metaSupabaseKey))?.trim() ?? '';
    if (sbKey.isNotEmpty) {
      setState(() => _syncing = true);
      try {
        final savedUrl = await widget.db.getSyncMeta(SupabaseSyncService.metaSupabaseUrl);
        final sbUrl = (savedUrl != null && savedUrl.isNotEmpty)
            ? savedUrl
            : SupabaseSyncService.defaultSupabaseUrl;
        final filterOfficer =
            (await widget.db.getSyncMeta(SupabaseSyncService.metaFilterByOfficer)) == 'true';
        final summary = await SupabaseSyncService(
          db: widget.db,
          supabaseUrl: sbUrl,
          supabaseAnonKey: sbKey,
        ).syncNow(
          officerFilter: filterOfficer ? AppPreferences.defaultAssignee.trim() : '',
          enablePhotoSync: true,
        );
        if (!mounted) return;
        if (summary.pushedCount > 0 || summary.pulledCount > 0) {
          setState(() => _packVersion++);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 4),
            content: Text(
              summary.errors.isEmpty
                  ? 'กลับมาออนไลน์แล้ว · ซิงก์อัตโนมัติสำเร็จ (ส่ง ${summary.pushedCount} · ดึง ${summary.pulledCount})'
                  : 'ซิงก์อัตโนมัติบางส่วน (ส่ง ${summary.pushedCount} · พบปัญหา ${summary.errors.length})',
            ),
          ),
        );
        return;
      } catch (_) {
        // Fall through to manual prompt SnackBar below
      } finally {
        if (mounted) setState(() => _syncing = false);
      }
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('กลับมาออนไลน์แล้ว · มี ${pending.length} หมุดรอซิงก์'),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: 'ซิงก์เลย',
          onPressed: _runQuickSync,
        ),
      ),
    );
  }

  Future<void> _applyDeepLinkSetup(IncomingSharePayload payload) async {
    if (payload.setupUrl != null && payload.setupUrl!.isNotEmpty) {
      await widget.db.setSyncMeta(SupabaseSyncService.metaSupabaseUrl, payload.setupUrl!);
    }
    if (payload.setupKey != null && payload.setupKey!.isNotEmpty) {
      await widget.db.setSyncMeta(SupabaseSyncService.metaSupabaseKey, payload.setupKey!);
      await widget.db.setSyncMeta(SupabaseSyncService.metaPrimaryBackend, 'supabase');
    }
    if (payload.setupOfficer != null && payload.setupOfficer!.isNotEmpty) {
      await AppPreferences.setDefaultAssignee(widget.db, payload.setupOfficer!);
      await widget.db.setSyncMeta(SupabaseSyncService.metaFilterByOfficer, 'true');
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 4),
        content: Text(
          'ตั้งค่าเชื่อมต่อ Court Pin Map อัตโนมัติสำเร็จ'
          '${payload.setupOfficer != null ? ' (เจ้าหน้าที่: ${payload.setupOfficer})' : ''}',
        ),
      ),
    );
    if (!_isOffline && payload.setupKey != null && payload.setupKey!.isNotEmpty) {
      unawaited(_runQuickSync());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_isOffline) {
      unawaited(_notifyPendingSyncWhenBackOnline());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchDebounce?.cancel();
    _listSearchCtrl.dispose();
    _shareSub?.cancel();
    _connectivitySub?.cancel();
    _shareIntentService.dispose();
    _mapFocusRequest.dispose();
    super.dispose();
  }

  Future<void> _handleIncomingShare(IncomingSharePayload payload) async {
    if (!mounted) return;
    if (payload.kind == SharePayloadKind.setupConfig) {
      await _applyDeepLinkSetup(payload);
      return;
    }
    if (payload.kind == SharePayloadKind.importFile && payload.filePath != null) {
      await _openImportFlow(File(payload.filePath!));
    } else if (payload.kind == SharePayloadKind.coordinates &&
        payload.lat != null &&
        payload.lng != null) {
      final saved = await PinEditorSheet.show(
        context,
        db: widget.db,
        initialLat: payload.lat,
        initialLng: payload.lng,
      );
      if (saved == true && mounted) {
        setState(() => _packVersion++);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('บันทึกหมุดจากพิกัดที่แชร์แล้ว')),
        );
      }
    } else if (payload.kind == SharePayloadKind.rawText &&
        payload.rawText != null &&
        QrPinCodec.isMyMapQrPayload(payload.rawText!)) {
      final count = await QrPinCodec.importPayloadIntoDb(widget.db, payload.rawText!);
      if (mounted) {
        if (count > 0) setState(() => _packVersion++);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              count > 0 ? 'นำเข้าพิกัดจาก QR สำเร็จ $count หลัง' : 'พิกัดจาก QR มีอยู่ในเครื่องแล้ว',
            ),
          ),
        );
      }
    }
  }

  Future<void> _pickAndImportFile() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['xlsx', 'kmz', 'kml', 'csv'],
    );
    final path = picked?.path;
    if (path == null || !mounted) return;
    await _openImportFlow(File(path));
  }

  Future<void> _pickAndImportExcelMission() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['xlsx', 'csv'],
    );
    final path = picked?.path;
    if (path == null || !mounted) return;
    await _openImportFlow(File(path));
  }

  void _launchMissionStops(List<MissionStop> stops, {int savedPinsCount = 0}) {
    if (stops.isEmpty) return;
    setState(() {
      _tabIndex = 0;
      if (savedPinsCount > 0) _packVersion++;
    });
    _mapFocusRequest.value = MapFocusRequest(
      lat: stops.first.lat,
      lng: stops.first.lng,
      zoom: 15.0,
      label: stops.first.label,
      missionStops: stops,
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'เริ่มคิวภารกิจ ${stops.length} จุดแล้ว'
          '${savedPinsCount > 0 ? ' (บันทึกหมุดใหม่ $savedPinsCount หลัง)' : ''}',
        ),
      ),
    );
  }

  Future<void> _openImportFlow(File file) async {
    try {
      final ext = p.extension(file.path).toLowerCase();
      final fileName = p.basename(file.path);

      if (ext == '.xls') {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('รองรับไฟล์ Excel รุ่นใหม่ (.xlsx) หรือ .csv — กรุณาบันทึกเป็น .xlsx ก่อนนำเข้า'),
            ),
          );
        }
        return;
      }

      if (ext == '.xlsx') {
        final bytes = await file.readAsBytes();
        final dispatchSvc = CourtDispatchImportService(widget.db);
        final parsed = await dispatchSvc.parseXlsxBytes(
          bytes,
          fallbackOfficer: AppPreferences.defaultAssignee,
        );
        if (!mounted) return;
        if (!parsed.isCourtDispatchFormat || parsed.entries.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('ไม่พบตารางบัญชีจ่ายหมาย (คอลัมน์ "เลขดำ" และ "ที่อยู่") ในไฟล์ Excel นี้'),
            ),
          );
          return;
        }
        final missionRes = await CourtDispatchMissionSheet.show(
          context,
          db: widget.db,
          fileName: fileName,
          parseResult: parsed,
        );
        if (missionRes != null && missionRes.stops.isNotEmpty && mounted) {
          _launchMissionStops(missionRes.stops, savedPinsCount: missionRes.savedPinsCount);
        }
        return;
      }

      if (ext == '.csv') {
        final rawText = await file.readAsString();
        final dispatchSvc = CourtDispatchImportService(widget.db);
        final parsed = await dispatchSvc.parseCsvString(
          rawText,
          fallbackOfficer: AppPreferences.defaultAssignee,
        );
        if (!mounted) return;
        if (parsed.isCourtDispatchFormat && parsed.entries.isNotEmpty) {
          final missionRes = await CourtDispatchMissionSheet.show(
            context,
            db: widget.db,
            fileName: fileName,
            parseResult: parsed,
          );
          if (missionRes != null && missionRes.stops.isNotEmpty && mounted) {
            _launchMissionStops(missionRes.stops, savedPinsCount: missionRes.savedPinsCount);
          }
          return;
        }
      }

      final analysis = await _importService.analyzeFile(file);
      if (!mounted) return;
      final res = await ImportDedupModal.show(
        context,
        analysis: analysis,
        importService: _importService,
      );
      if (res != null && mounted) {
        setState(() => _packVersion++);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'นำเข้าสำเร็จ: เพิ่มใหม่ ${res.inserted}, อัปเดตทับ ${res.overwritten}, ข้าม ${res.skipped}',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('นำเข้าไฟล์ไม่สำเร็จ: $e')),
        );
      }
    }
  }

  Future<void> _openExportSheet(PinExportFormat initialFormat) async {
    final allPins = await widget.db.getAllActivePins();
    if (!mounted) return;
    if (allPins.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ยังไม่มีหมุดสำหรับส่งออก')),
      );
      return;
    }

    final districts = allPins
        .map((p) => p.district.trim())
        .where((d) => d.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final zones = allPins
        .map((p) => (p.zoneCode ?? '').trim())
        .where((z) => z.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    var format = initialFormat;
    String? visitStatus;
    String? district;
    String? subdistrict;
    String? zone;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final availableSubdistricts = allPins
              .where((p) =>
                  district == null || district!.isEmpty || p.district.trim() == district)
              .map((p) => p.subdistrict.trim())
              .where((s) => s.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
          final filtered = PinExportService.filterPins(
            allPins,
            visitStatus: visitStatus,
            district: district,
            subdistrict: subdistrict,
            zoneCode: zone,
          );
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'ส่งออกพิกัดหมุดบ้านเลขที่',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  Text('รูปแบบไฟล์', style: Theme.of(ctx).textTheme.labelLarge),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('KML (Google Maps)'),
                        selected: format == PinExportFormat.kml,
                        onSelected: (_) => setSheetState(() => format = PinExportFormat.kml),
                      ),
                      ChoiceChip(
                        label: const Text('CSV (Excel)'),
                        selected: format == PinExportFormat.csv,
                        onSelected: (_) => setSheetState(() => format = PinExportFormat.csv),
                      ),
                      ChoiceChip(
                        label: const Text('GeoJSON (GIS)'),
                        selected: format == PinExportFormat.geojson,
                        onSelected: (_) => setSheetState(() => format = PinExportFormat.geojson),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text('สถานะการเยี่ยม', style: Theme.of(ctx).textTheme.labelLarge),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('ทั้งหมด'),
                        selected: visitStatus == null,
                        onSelected: (_) => setSheetState(() => visitStatus = null),
                      ),
                      ChoiceChip(
                        label: const Text('รอเยี่ยม'),
                        selected: visitStatus == 'PENDING_VISIT',
                        onSelected: (_) => setSheetState(() => visitStatus = 'PENDING_VISIT'),
                      ),
                      ChoiceChip(
                        label: const Text('เยี่ยมแล้ว'),
                        selected: visitStatus == 'VISITED',
                        onSelected: (_) => setSheetState(() => visitStatus = 'VISITED'),
                      ),
                    ],
                  ),
                  if (districts.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String?>(
                      initialValue: district,
                      decoration: const InputDecoration(
                        labelText: 'กรองตามอำเภอ',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(value: null, child: Text('ทุกอำเภอ')),
                        ...districts.map((d) => DropdownMenuItem(value: d, child: Text('อ.$d'))),
                      ],
                      onChanged: (v) => setSheetState(() {
                        district = v;
                        if (subdistrict != null) {
                          final stillAvailable = v == null
                              ? allPins.any((p) => p.subdistrict.trim() == subdistrict)
                              : allPins.any((p) =>
                                  p.district.trim() == v && p.subdistrict.trim() == subdistrict);
                          if (!stillAvailable) subdistrict = null;
                        }
                      }),
                    ),
                  ],
                  if (availableSubdistricts.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String?>(
                      key: ValueKey('export-subdistrict-${district ?? 'all'}'),
                      initialValue: availableSubdistricts.contains(subdistrict) ? subdistrict : null,
                      decoration: InputDecoration(
                        labelText: district != null
                            ? 'กรองตามตำบล/เทศบาล (อ.$district)'
                            : 'กรองตามตำบล/เทศบาล',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(value: null, child: Text('ทุกตำบล/เทศบาล')),
                        ...availableSubdistricts.map(
                          (s) => DropdownMenuItem(value: s, child: Text('ต.$s')),
                        ),
                      ],
                      onChanged: (v) => setSheetState(() => subdistrict = v),
                    ),
                  ],
                  if (zones.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String?>(
                      initialValue: zone,
                      decoration: const InputDecoration(
                        labelText: 'กรองตามโซน',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(value: null, child: Text('ทุกโซน')),
                        ...zones.map((z) => DropdownMenuItem(value: z, child: Text(z))),
                      ],
                      onChanged: (v) => setSheetState(() => zone = v),
                    ),
                  ],
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: filtered.isEmpty
                          ? null
                          : () async {
                              Navigator.of(ctx).pop();
                              final tagParts = <String>[
                                if (zone != null) zone!,
                                if (visitStatus != null) visitStatus!.toLowerCase(),
                              ];
                              await _exportService.exportAndShare(
                                filtered,
                                format: format,
                                tagSuffix: tagParts.join('_'),
                              );
                            },
                      icon: const Icon(Icons.share_outlined, size: 18),
                      label: Text('ส่งออก ${filtered.length} หมุด (${format.name.toUpperCase()})'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _runQuickSync() async {
    if (_syncing) return;
    final savedBackend = await widget.db.getSyncMeta(SupabaseSyncService.metaPrimaryBackend);
    final savedSbUrl = await widget.db.getSyncMeta(SupabaseSyncService.metaSupabaseUrl);
    final savedSbKey = await widget.db.getSyncMeta(SupabaseSyncService.metaSupabaseKey);
    final savedFilterOfficer = await widget.db.getSyncMeta(SupabaseSyncService.metaFilterByOfficer);
    final sbUrl = (savedSbUrl != null && savedSbUrl.isNotEmpty)
        ? savedSbUrl
        : SupabaseSyncService.defaultSupabaseUrl;
    final sbKey = (savedSbKey ?? '').trim();
    final hasSupabase = sbUrl.startsWith('http') && sbKey.isNotEmpty;

    final savedUrl = await widget.db.getSyncMeta(SyncSettingsScreen.metaWebAppUrl);
    final savedKey = await widget.db.getSyncMeta(SyncSettingsScreen.metaApiKey);
    final url = (savedUrl != null && savedUrl.isNotEmpty) ? savedUrl : kSyncWebAppUrl;
    final key = (savedKey != null && savedKey.isNotEmpty) ? savedKey : kSyncApiKey;

    final useSupabase =
        (savedBackend == 'supabase' && hasSupabase) || (savedBackend == null && hasSupabase);

    if (!useSupabase && url.isEmpty) {
      if (mounted) await _openSyncSettings();
      return;
    }

    setState(() => _syncing = true);
    try {
      if (useSupabase) {
        final officerFilter =
            savedFilterOfficer == 'true' ? AppPreferences.defaultAssignee.trim() : '';
        final sbService = SupabaseSyncService(
          db: widget.db,
          supabaseUrl: sbUrl,
          supabaseAnonKey: sbKey,
        );
        final summary = await sbService.syncNow(officerFilter: officerFilter);
        if (!mounted) return;
        final msg = summary.offline
            ? 'ไม่มีอินเทอร์เน็ต — ข้อมูลยังเก็บไว้ในเครื่องอย่างปลอดภัย'
            : summary.errors.isNotEmpty
                ? 'ซิงก์ Court Pin Map ผิดพลาด: ${summary.errors.first}'
                : 'ซิงก์ Court Pin Map สำเร็จ: ส่ง ${summary.pushedCount}, รับ ${summary.pulledCount}';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
        return;
      }

      final service = SyncService(
        db: widget.db,
        webAppUrl: url,
        apiKey: key.isEmpty ? null : key,
      );
      final summary = await service.syncAll();
      for (final c in summary.conflicts) {
        _cachedConflicts[c.pinId] = c;
      }
      if (!mounted) return;
      final msg = summary.offline
          ? 'ไม่มีอินเทอร์เน็ต — ข้อมูลยังเก็บไว้ในเครื่องอย่างปลอดภัย'
          : summary.errors.isNotEmpty
              ? 'ซิงก์มีข้อผิดพลาด: ${summary.errors.first}'
              : 'ซิงก์สำเร็จ: ส่ง ${summary.pushedCount}, รับ ${summary.pulledCount}'
                  '${summary.conflicts.isNotEmpty ? ', ขัดแย้ง ${summary.conflicts.length}' : ''}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _reloadLongdoService() async {
    final saved = await widget.db.getSyncMeta(SyncSettingsScreen.metaLongdoApiKey);
    final effective = (saved != null && saved.trim().isNotEmpty) ? saved.trim() : kLongdoApiKey;
    if (!mounted) return;
    setState(() {
      _longdoSearch = LongdoSearchService(apiKey: effective);
    });
  }

  Future<void> _openSyncSettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SyncSettingsScreen(
          db: widget.db,
          defaultWebAppUrl: kSyncWebAppUrl,
          defaultApiKey: kSyncApiKey,
          cachedConflicts: _cachedConflicts,
          onLaunchMissionStops: (stops) => _launchMissionStops(stops),
        ),
      ),
    );
    await _reloadLongdoService();
  }

  void _flyToLocation(
    double lat,
    double lng, {
    double zoom = 15.0,
    String? label,
    bool startInAppNav = false,
    bool showActionSheet = false,
    String? landmarkId,
    String? pinId,
  }) {
    setState(() => _tabIndex = 0);
    _mapFocusRequest.value = MapFocusRequest(
      lat: lat,
      lng: lng,
      zoom: zoom,
      label: label,
      startInAppNav: startInAppNav,
      showActionSheet: showActionSheet,
      landmarkId: landmarkId,
      pinId: pinId,
    );
    if (!startInAppNav && label != null && label.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('เลื่อนแผนที่ไปยัง: $label'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _showNavigationChoiceSheet({
    required double lat,
    required double lng,
    required String label,
    VoidCallback? onAfterChoose,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'เลือกวิธีนำทาง',
                style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(sheetCtx).textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: const Color(0xFF1B5E20),
                  child: const Icon(Icons.navigation, color: Colors.white, size: 20),
                ),
                title: const Text('นำทางในแอป MyMap'),
                subtitle: const Text('รองรับออฟไลน์ + เสียงนำทางภาษาไทย'),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  onAfterChoose?.call();
                  _flyToLocation(
                    lat,
                    lng,
                    zoom: 16.0,
                    label: label,
                    startInAppNav: true,
                  );
                },
              ),
              const Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: Colors.blue.shade700,
                  child: const Icon(Icons.map_outlined, color: Colors.white, size: 20),
                ),
                title: const Text('นำทางด้วย Google Maps'),
                subtitle: const Text('เปิดแอป Google Maps เพื่อนำทางทันที'),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  _mapsIo.openInGoogleMaps(
                    lat: lat,
                    lng: lng,
                    label: label,
                    navigationMode: true,
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _onSearchChanged(String value) {
    _searchQuery = value;
    _searchDebounce?.cancel();
    if (value.trim().isEmpty) {
      setState(() {
        _searchResults = null;
        _landmarkResults = null;
      });
      return;
    }
    _searchDebounce = Timer(LowRamConfig.searchDebounce, () async {
      final pins = await widget.db.searchPins(value, limit: LowRamConfig.searchLimit);
      final landmarks = await widget.db.searchLandmarks(value, limit: LowRamConfig.searchLimit);
      if (!mounted) return;
      setState(() {
        _searchResults = pins;
        _landmarkResults = landmarks;
      });
    });
  }

  Future<void> _openQuickPlaceSearch({bool autoStartVoice = false}) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => _QuickOfflineSearchSheet(
        db: widget.db,
        mapsIo: _mapsIo,
        voiceSearch: _voiceSearch,
        longdoSearch: _longdoSearch,
        autoStartVoice: autoStartVoice,
        isOffline: _isOffline,
        initialRefLat: _userGps?.latitude ?? _mapFocusRequest.value?.lat ?? 15.8167,
        initialRefLng: _userGps?.longitude ?? _mapFocusRequest.value?.lng ?? 102.5989,
        initialRefFromGps: _userGps != null,
        onSelectLandmark: (lm) {
          Navigator.of(ctx).pop();
          final zoom = (lm.placeType == 'town' || lm.placeType == 'city') ? 13.5 : 15.5;
          _flyToLocation(lm.lat, lm.lng, zoom: zoom, label: lm.name, landmarkId: lm.id);
        },
        onSelectPin: (pin) {
          Navigator.of(ctx).pop();
          _flyToLocation(
            pin.lat,
            pin.lng,
            zoom: 16.5,
            label: 'บ้านเลขที่ ${pin.houseNo}${pin.moo.isNotEmpty ? ' ม.${pin.moo}' : ''}',
            pinId: pin.id,
          );
        },
        onSelectHistoryLocation: (entry) {
          Navigator.of(ctx).pop();
          if (entry.lat != null && entry.lng != null) {
            _flyToLocation(
              entry.lat!,
              entry.lng!,
              zoom: entry.zoom ?? 15.5,
              label: entry.label,
              showActionSheet: true,
            );
          }
        },
        onNavigateRequested: (lat, lng, label) {
          _showNavigationChoiceSheet(
            lat: lat,
            lng: lng,
            label: label,
            onAfterChoose: () {
              if (Navigator.of(ctx).canPop()) {
                Navigator.of(ctx).pop();
              }
            },
          );
        },
        onDirectVoiceNavigate: (lat, lng, label) {
          if (Navigator.of(ctx).canPop()) {
            Navigator.of(ctx).pop();
          }
          _flyToLocation(
            lat,
            lng,
            zoom: 16.0,
            label: label,
            startInAppNav: true,
          );
        },
        onQuickPinFromSearch: (lat, lng, label, address) async {
          if (Navigator.of(ctx).canPop()) {
            Navigator.of(ctx).pop();
          }
          final prefill = parseThaiAddressPrefill(label, address);
          final saved = await PinEditorSheet.show(
            context,
            db: widget.db,
            initialLat: lat,
            initialLng: lng,
            initialHouseNo: prefill.houseNo,
            initialMoo: prefill.moo,
            initialSoi: prefill.soi,
            initialRoad: prefill.road,
            initialSubdistrict: prefill.subdistrict,
            initialDistrict: prefill.district,
            initialNote: prefill.note,
          );
          if (saved == true && mounted) {
            setState(() => _packVersion++);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('บันทึกหมุด "$label" แล้ว — กดซิงก์เพื่อส่งขึ้นข้อมูลกลาง')),
            );
          }
        },
      ),
    );
  }

  Future<void> _openMapPacksScreen() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => MapPacksScreen(manager: _packManager)),
    );
    if (changed == true && mounted) {
      setState(() => _packVersion++);
    }
  }

  Future<void> _markVisited(HousePin pin) async {
    final nextStatus = pin.visitStatus == 'VISITED' ? 'PENDING_VISIT' : 'VISITED';
    await (widget.db.update(widget.db.housePins)..where((t) => t.id.equals(pin.id))).write(
      HousePinsCompanion(
        visitStatus: Value(nextStatus),
        syncStatus: const Value('PENDING'),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
    if (_searchQuery.trim().isNotEmpty) {
      _onSearchChanged(_searchQuery);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_tabIndex != 0) {
          setState(() => _tabIndex = 0);
          return;
        }
        final now = DateTime.now();
        if (_lastBackPress == null || now.difference(_lastBackPress!) > const Duration(seconds: 2)) {
          _lastBackPress = now;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('กดย้อนกลับอีกครั้งเพื่อออกจาก MyMap'),
              duration: Duration(seconds: 2),
            ),
          );
          return;
        }
        SystemNavigator.pop();
      },
      child: Scaffold(
      // Map tab uses full-screen floating search bar for maximum map area.
      appBar: _tabIndex == 0
          ? null
          : AppBar(
              title: Text(_tabIndex == 1 ? 'รายการหมุดบ้านเลขที่' : 'สรุปงานภาคสนาม'),
              actions: [
                IconButton(
                  tooltip: 'ซิงก์ข้อมูล',
                  onPressed: _syncing ? null : _runQuickSync,
                  icon: _syncing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync),
                ),
              ],
            ),
      body: switch (_tabIndex) {
        0 => MapScreen(
            db: widget.db,
            packManager: _packManager,
            packVersion: _packVersion,
            landmarksVersion: _landmarksVersion,
            onOpenPackManager: _openMapPacksScreen,
            onOpenSearch: _openQuickPlaceSearch,
            onVoiceSearch: () => _openQuickPlaceSearch(autoStartVoice: true),
            onSyncTap: _runQuickSync,
            syncing: _syncing,
            isOffline: _isOffline,
            focusRequest: _mapFocusRequest,
            onImportExcelMission: _pickAndImportExcelMission,
          ),
        1 => _buildListTab(),
        _ => SummaryTab(
            db: widget.db,
            syncing: _syncing,
            onSyncNow: _runQuickSync,
            onImportFile: _pickAndImportFile,
            onExportKml: () => _openExportSheet(PinExportFormat.kml),
            onExportCsv: () => _openExportSheet(PinExportFormat.csv),
            onExportGeoJson: () => _openExportSheet(PinExportFormat.geojson),
            onOpenMapPacks: _openMapPacksScreen,
            onOpenSyncSettings: _openSyncSettings,
            onFilterStatusTap: (statusFilter) {
              HapticFeedback.selectionClick();
              setState(() {
                _listStatusFilter = statusFilter;
                _tabIndex = 1;
              });
            },
          ),
      },
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_isOffline)
            Container(
              width: double.infinity,
              color: const Color(0xFF263238),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.cloud_off, size: 14, color: Colors.white70),
                  SizedBox(width: 6),
                  Text(
                    'โหมดออฟไลน์ · ใช้แผนที่ ค้นหา และนำทางในเครื่องได้ปกติ',
                    style: TextStyle(fontSize: 11.5, color: Colors.white),
                  ),
                ],
              ),
            ),
          NavigationBar(
            selectedIndex: _tabIndex,
            onDestinationSelected: (i) => setState(() => _tabIndex = i),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.map_outlined),
                selectedIcon: Icon(Icons.map),
                label: 'แผนที่',
              ),
              NavigationDestination(
                icon: Icon(Icons.list_alt_outlined),
                selectedIcon: Icon(Icons.list_alt),
                label: 'รายการ',
              ),
              NavigationDestination(
                icon: Icon(Icons.analytics_outlined),
                selectedIcon: Icon(Icons.analytics),
                label: 'สรุปงาน',
              ),
            ],
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildListTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: TextField(
            controller: _listSearchCtrl,
            onChanged: _onSearchChanged,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'ค้นหาบ้านเลขที่, หมู่บ้าน, ตำบล, อำเภอ...',
              border: const OutlineInputBorder(),
              isDense: true,
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_listSearchCtrl.text.isNotEmpty)
                    IconButton(
                      tooltip: 'ล้างคำค้นหา',
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () {
                        _listSearchCtrl.clear();
                        _onSearchChanged('');
                      },
                    ),
                  IconButton(
                    tooltip: 'ค้นหาด้วยเสียง',
                    icon: const Icon(Icons.mic_none, size: 20),
                    onPressed: _runListVoiceSearch,
                  ),
                ],
              ),
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              _listFilterChip('ทั้งหมด', null),
              const SizedBox(width: 6),
              _listFilterChip('รอเยี่ยม', 'PENDING_VISIT'),
              const SizedBox(width: 6),
              _listFilterChip('เยี่ยมแล้ว', 'VISITED'),
              const SizedBox(width: 6),
              _listFilterChip('รอซิงก์', 'PENDING_SYNC'),
              if (AppPreferences.defaultAssignee.isNotEmpty) ...[
                const SizedBox(width: 6),
                FilterChip(
                  avatar: const Icon(Icons.badge_outlined, size: 16),
                  label: const Text('งานของฉัน'),
                  visualDensity: VisualDensity.compact,
                  selected: _onlyMyAssignee,
                  onSelected: (v) => setState(() => _onlyMyAssignee = v),
                ),
              ],
              const SizedBox(width: 6),
              FilterChip(
                avatar: const Icon(Icons.near_me_outlined, size: 16),
                label: const Text('ใกล้ฉัน'),
                visualDensity: VisualDensity.compact,
                selected: _sortByNearest,
                onSelected: (_) => _toggleSortByNearest(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: _searchQuery.trim().isNotEmpty
              ? _buildCombinedSearchList(
                  _filterPins(_searchResults ?? const []),
                  _landmarkResults ?? const [],
                )
              : StreamBuilder<List<HousePin>>(
                  stream: (widget.db.select(widget.db.housePins)
                        ..where((t) => t.deletedAt.isNull())
                        ..limit(100))
                      .watch(),
                  builder: (context, snapshot) {
                    return _buildPinList(_filterPins(snapshot.data ?? const []));
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _runListVoiceSearch() async {
    final res = await _voiceSearch.listen();
    if (!mounted) return;
    if (res.errorMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.errorMessage!)),
      );
      return;
    }
    if (res.hasText) {
      final spoken = res.text!;
      _listSearchCtrl.text = spoken;
      _listSearchCtrl.selection = TextSelection.fromPosition(
        TextPosition(offset: spoken.length),
      );
      _onSearchChanged(spoken);
    }
  }

  Widget _listFilterChip(String label, String? value) {
    return ChoiceChip(
      label: Text(label),
      visualDensity: VisualDensity.compact,
      selected: _listStatusFilter == value,
      onSelected: (_) => setState(() => _listStatusFilter = value),
    );
  }

  Future<void> _toggleSortByNearest() async {
    if (_sortByNearest) {
      setState(() => _sortByNearest = false);
      return;
    }
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('กรุณาเปิด GPS เพื่อเรียงหมุดที่ใกล้ฉันที่สุด')),
          );
        }
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm != LocationPermission.always && perm != LocationPermission.whileInUse) return;
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 10),
        ),
      );
      if (!mounted) return;
      setState(() {
        _userGps = pos;
        _sortByNearest = true;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('จับตำแหน่ง GPS ไม่สำเร็จ: $e')),
        );
      }
    }
  }

  List<HousePin> _filterPins(List<HousePin> pins) {
    final statusFiltered = switch (_listStatusFilter) {
      'PENDING_VISIT' => pins.where((p) => p.visitStatus == 'PENDING_VISIT').toList(),
      'VISITED' => pins.where((p) => p.visitStatus == 'VISITED').toList(),
      'PENDING_SYNC' => pins.where((p) => p.syncStatus == 'PENDING').toList(),
      _ => List<HousePin>.from(pins),
    };
    final me = AppPreferences.defaultAssignee.trim().toLowerCase();
    final filtered = (_onlyMyAssignee && me.isNotEmpty)
        ? statusFiltered.where((p) => p.assignee.trim().toLowerCase().contains(me)).toList()
        : statusFiltered;
    if (_sortByNearest && _userGps != null) {
      final lat = _userGps!.latitude;
      final lng = _userGps!.longitude;
      filtered.sort((a, b) {
        final da = RouteService.haversineKm(lat, lng, a.lat, a.lng);
        final db = RouteService.haversineKm(lat, lng, b.lat, b.lng);
        return da.compareTo(db);
      });
    }
    return filtered;
  }

  IconData _listIconForPlaceType(String type) {
    return switch (type) {
      'justice' => Icons.gavel_outlined,
      'government' => Icons.account_balance_outlined,
      'temple' => Icons.temple_buddhist_outlined,
      'school' => Icons.school_outlined,
      'fuel' => Icons.local_gas_station_outlined,
      'hospital' => Icons.local_hospital_outlined,
      'market' => Icons.storefront_outlined,
      'restaurant' => Icons.restaurant_outlined,
      'cafe' => Icons.local_cafe_outlined,
      'lodging' => Icons.hotel_outlined,
      'auto' => Icons.car_repair_outlined,
      'tourism' => Icons.park_outlined,
      'village' || 'moo_village' || 'hamlet' || 'town' || 'city' => Icons.holiday_village_outlined,
      _ => Icons.place_outlined,
    };
  }

  String _listLabelForPlaceType(String type) {
    return switch (type) {
      'justice' => 'ศาล / ยุติธรรม',
      'government' => 'ราชการ / สาธารณูปโภค',
      'temple' => 'วัด / ศาสนสถาน',
      'school' => 'โรงเรียน / สถานศึกษา',
      'fuel' => 'ปั๊มน้ำมัน',
      'hospital' => 'โรงพยาบาล / คลินิก',
      'market' => '7-11 / ห้าง / ตลาด',
      'restaurant' => 'ร้านอาหาร',
      'cafe' => 'คาเฟ่ / กาแฟ',
      'lodging' => 'โรงแรม / ที่พัก',
      'auto' => 'อู่ซ่อมรถ / EV',
      'tourism' => 'ท่องเที่ยว / สวน',
      'village' || 'moo_village' || 'hamlet' => 'หมู่บ้าน',
      'town' || 'city' => 'ชุมชน / เขตเทศบาล',
      _ => type,
    };
  }

  Widget _buildCombinedSearchList(List<HousePin> pins, List<PlaceLandmark> landmarks) {
    if (pins.isEmpty && landmarks.isEmpty) {
      return const Center(child: Text('ไม่พบหมุดบ้านหรือสถานที่ที่ตรงกัน'));
    }
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        if (landmarks.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            child: Text(
              'สถานที่สำคัญ / หมู่บ้าน (${landmarks.length})',
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
          ...landmarks.map(
            (lm) => Card(
              margin: const EdgeInsets.only(bottom: 6),
              child: ListTile(
                leading: Icon(
                  _listIconForPlaceType(lm.placeType),
                  color: Theme.of(context).colorScheme.primary,
                ),
                title: Text(lm.name),
                subtitle: Text(
                  '${_listLabelForPlaceType(lm.placeType)}${lm.nameEn.isNotEmpty ? ' · ${lm.nameEn}' : ''}',
                ),
                trailing: IconButton(
                  tooltip: 'เลือกวิธีนำทาง',
                  icon: const Icon(Icons.navigation_outlined, size: 20),
                  onPressed: () => _showNavigationChoiceSheet(
                    lat: lm.lat,
                    lng: lm.lng,
                    label: lm.name,
                  ),
                ),
                onTap: () {
                  final zoom = (lm.placeType == 'town' || lm.placeType == 'city') ? 13.5 : 15.5;
                  _flyToLocation(lm.lat, lm.lng, zoom: zoom, label: lm.name, landmarkId: lm.id);
                },
              ),
            ),
          ),
        ],
        if (pins.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
            child: Text(
              'หมุดบ้านเลขที่ในเครื่อง (${pins.length})',
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
          ...pins.map(_buildPinCard),
        ],
      ],
    );
  }

  Widget _buildPinList(List<HousePin> pins) {
    if (pins.isEmpty) {
      return const Center(
        child: Text('ยังไม่มีหมุดในเงื่อนไขนี้ — กดปักหมุดได้ที่หน้าแผนที่'),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 2),
          child: Row(
            children: [
              Text(
                'แสดง ${pins.length} รายการ${pins.length >= 100 ? ' (ค้นหาเพื่อดูเพิ่ม)' : ''}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
            itemCount: pins.length,
            itemBuilder: (context, index) => _buildPinCard(pins[index]),
          ),
        ),
      ],
    );
  }

  Widget _buildPinCard(HousePin pin) {
    final isVisited = pin.visitStatus == 'VISITED';
    final (syncLabel, syncColor) = switch (pin.syncStatus) {
      'SYNCED' => ('ซิงก์แล้ว', Colors.green.shade700),
      'CONFLICT' => ('ขัดแย้ง', Colors.red.shade700),
      _ => ('รอซิงก์', Colors.orange.shade800),
    };
    final parsedRoadSoi = parseRoadAndSoi(pin.roadOrSoi);
    final roadSoiParts = <String>[
      if (parsedRoadSoi.soi.isNotEmpty) 'ซ.${parsedRoadSoi.soi}',
      if (parsedRoadSoi.road.isNotEmpty) 'ถ.${parsedRoadSoi.road}',
    ];
    final addrParts = <String>[
      if (roadSoiParts.isNotEmpty) roadSoiParts.join(' '),
      if (pin.subdistrict.trim().isNotEmpty) 'ต.${pin.subdistrict.trim()}',
      if (pin.district.trim().isNotEmpty) 'อ.${pin.district.trim()}',
      if (pin.zoneCode != null && pin.zoneCode!.isNotEmpty) pin.zoneCode!,
    ];
    final recipientText = [
      if (pin.recipientName.trim().isNotEmpty) pin.recipientName.trim(),
      if (pin.recipientRole.trim().isNotEmpty) '(${pin.recipientRole.trim()})',
    ].join(' ');

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () async {
          final edited = await PinEditorSheet.show(
            context,
            db: widget.db,
            existingPin: pin,
          );
          if (edited == true && _searchQuery.trim().isNotEmpty) {
            _onSearchChanged(_searchQuery);
          }
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
          child: Row(
            children: [
              IconButton(
                tooltip: isVisited ? 'เปลี่ยนเป็นรอเยี่ยม' : 'ทำเครื่องหมายเยี่ยมแล้ว',
                onPressed: () {
                  HapticFeedback.lightImpact();
                  _markVisited(pin);
                },
                icon: Icon(
                  isVisited ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: isVisited ? Colors.green.shade700 : Colors.grey.shade600,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'บ้านเลขที่ ${pin.houseNo}${pin.moo.isNotEmpty ? ' ม.${pin.moo}' : ''}',
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: syncColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            syncLabel,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: syncColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (recipientText.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Icon(
                            Icons.person_outline,
                            size: 13.5,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              recipientText,
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w500,
                                  ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (addrParts.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        addrParts.join(' · '),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if (_userGps != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        _routeService.estimateOffline(
                          fromLat: _userGps!.latitude,
                          fromLng: _userGps!.longitude,
                          toLat: pin.lat,
                          toLng: pin.lng,
                        ).badgeText,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context).colorScheme.primary,
                              fontWeight: FontWeight.w500,
                            ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: 'ดูบนแผนที่',
                icon: const Icon(Icons.my_location, size: 20),
                onPressed: () => _flyToLocation(
                  pin.lat,
                  pin.lng,
                  zoom: 16.5,
                  label: 'บ้านเลขที่ ${pin.houseNo}',
                ),
              ),
              IconButton(
                tooltip: 'นำทาง (เลือกในแอป / Google Maps)',
                icon: const Icon(Icons.navigation_outlined, size: 20),
                onPressed: () => _showNavigationChoiceSheet(
                  lat: pin.lat,
                  lng: pin.lng,
                  label: 'บ้านเลขที่ ${pin.houseNo}${pin.moo.isNotEmpty ? ' ม.${pin.moo}' : ''}',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickOfflineSearchSheet extends StatefulWidget {
  const _QuickOfflineSearchSheet({
    required this.db,
    required this.mapsIo,
    required this.voiceSearch,
    required this.longdoSearch,
    required this.initialRefLat,
    required this.initialRefLng,
    required this.initialRefFromGps,
    required this.onSelectLandmark,
    required this.onSelectPin,
    required this.onSelectHistoryLocation,
    required this.onNavigateRequested,
    required this.onDirectVoiceNavigate,
    required this.onQuickPinFromSearch,
    this.autoStartVoice = false,
    this.isOffline = false,
  });

  final AppDatabase db;
  final GoogleMapsIoService mapsIo;
  final VoiceSearchService voiceSearch;
  final LongdoSearchService longdoSearch;
  final bool autoStartVoice;
  final bool isOffline;
  final double initialRefLat;
  final double initialRefLng;
  final bool initialRefFromGps;
  final ValueChanged<PlaceLandmark> onSelectLandmark;
  final ValueChanged<HousePin> onSelectPin;
  final ValueChanged<SearchHistoryEntry> onSelectHistoryLocation;
  final void Function(double lat, double lng, String label) onNavigateRequested;
  final void Function(double lat, double lng, String label) onDirectVoiceNavigate;
  final Future<void> Function(double lat, double lng, String label, String address)
      onQuickPinFromSearch;

  @override
  State<_QuickOfflineSearchSheet> createState() => _QuickOfflineSearchSheetState();
}

class _QuickOfflineSearchSheetState extends State<_QuickOfflineSearchSheet> {
  static const List<(String?, String)> _categories = [
    (null, 'ทั้งหมด'),
    ('justice', 'ยุติธรรม/ศาล'),
    ('village', 'หมู่บ้าน/ตำบล'),
    ('government', 'ราชการ/ไฟฟ้า/ประปา'),
    ('temple', 'วัด'),
    ('school', 'โรงเรียน'),
    ('fuel', 'ปั๊มน้ำมัน'),
    ('hospital', 'รพ./คลินิก'),
    ('market', 'ห้าง/ตลาด/7-11'),
    ('restaurant', 'ร้านอาหาร'),
    ('cafe', 'คาเฟ่'),
    ('lodging', 'ที่พัก/โรงแรม'),
    ('auto', 'ซ่อมรถ/EV'),
    ('tourism', 'ท่องเที่ยว'),
  ];

  final _ctrl = TextEditingController();
  late final SearchHistoryService _historyService;
  Timer? _debounce;
  String? _selectedCategory;
  List<PlaceLandmark> _landmarks = const [];
  List<HousePin> _pins = const [];
  List<LongdoSearchPlace> _longdoResults = const [];
  ({double lat, double lng})? _directCoords;
  bool _loadingLongdo = false;
  String? _longdoError;
  List<SearchHistoryEntry> _history = const [];
  late double _refLat;
  late double _refLng;
  late bool _refFromGps;
  bool _listeningVoice = false;

  @override
  void initState() {
    super.initState();
    _refLat = widget.initialRefLat;
    _refLng = widget.initialRefLng;
    _refFromGps = widget.initialRefFromGps;
    _historyService = SearchHistoryService(widget.db);
    unawaited(_loadHistory());
    unawaited(_resolveUserGps());
    if (widget.autoStartVoice) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 220));
        if (mounted) unawaited(_startVoiceSearch());
      });
    }
  }

  Future<void> _startVoiceSearch() async {
    if (_listeningVoice) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _listeningVoice = true);
    try {
      final res = await widget.voiceSearch.listen();
      if (!mounted) return;
      if (res.errorMessage != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.errorMessage!)),
        );
        return;
      }
      if (res.hasText) {
        final spoken = res.text!;
        final cmd = SmartSearchHelper.parseVoiceCommand(spoken);
        final items = await _historyService.addQuery(spoken);
        if (mounted) {
          setState(() => _history = items);
        }

        if (cmd.isNav) {
          final target = await _resolveBestVoiceNavTarget(cmd, spoken);
          if (!mounted) return;
          if (target != null) {
            unawaited(widget.voiceSearch.speakConfirmation('กำลังนำทางไป ${target.label}'));
            unawaited(
              _historyService.bumpEntry(
                SearchHistoryEntry(
                  kind: SearchHistoryKind.landmark,
                  label: target.label,
                  subtitle: 'นำทางด้วยเสียง',
                  lat: target.lat,
                  lng: target.lng,
                  zoom: 16.0,
                  timestampMs: DateTime.now().millisecondsSinceEpoch,
                ),
              ),
            );
            widget.onDirectVoiceNavigate(target.lat, target.lng, target.label);
            return;
          }
          unawaited(widget.voiceSearch.speakConfirmation('ไม่พบปลายทางที่ระบุ กรุณาลองพูดใหม่อีกครั้ง'));
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('ไม่พบปลายทาง "$spoken" — ลองเลือกจากรายการด้านล่าง')),
            );
          }
        }

        _ctrl.text = cmd.query;
        _ctrl.selection = TextSelection.fromPosition(
          TextPosition(offset: cmd.query.length),
        );
        if (cmd.category != null) {
          setState(() => _selectedCategory = cmd.category);
        }
        _triggerSearch(immediate: true);
      }
    } finally {
      if (mounted) setState(() => _listeningVoice = false);
    }
  }

  Future<({double lat, double lng, String label})?> _resolveBestVoiceNavTarget(
    ({bool isNav, String query, String? category, bool wantNearest}) cmd,
    String rawSpoken,
  ) async {
    // 1. Offline pins (if searching a specific house number / text without category)
    if (cmd.category == null && cmd.query.isNotEmpty) {
      final pins = await widget.db.searchPins(cmd.query, limit: 5);
      if (pins.isNotEmpty) {
        pins.sort((a, b) => RouteService.haversineKm(_refLat, _refLng, a.lat, a.lng)
            .compareTo(RouteService.haversineKm(_refLat, _refLng, b.lat, b.lng)));
        final p = pins.first;
        return (
          lat: p.lat,
          lng: p.lng,
          label: 'บ้านเลขที่ ${p.houseNo}${p.moo.isNotEmpty ? ' ม.${p.moo}' : ''}',
        );
      }
    }

    // 2. Offline landmarks / nearest category POI (sorted closest first in SQLite)
    final lms = await widget.db.searchLandmarks(
      cmd.query,
      category: cmd.category,
      nearLat: _refLat,
      nearLng: _refLng,
      limit: 5,
    );
    if (lms.isNotEmpty) {
      final best = lms.first;
      return (lat: best.lat, lng: best.lng, label: best.name);
    }

    // 3. Online Longdo Map fallback (e.g. "ร้านอาหาร ใกล้สุด", specific shops/addresses)
    if (widget.longdoSearch.isConfigured) {
      try {
        final q = cmd.query.isNotEmpty ? cmd.query : rawSpoken;
        final hits = await widget.longdoSearch.search(
          q,
          nearLat: _refLat,
          nearLng: _refLng,
          limit: 5,
        );
        if (hits.isNotEmpty) {
          final sorted = List<LongdoSearchPlace>.from(hits);
          if (cmd.wantNearest) {
            sorted.sort((a, b) => RouteService.haversineKm(_refLat, _refLng, a.lat, a.lng)
                .compareTo(RouteService.haversineKm(_refLat, _refLng, b.lat, b.lng)));
          }
          final best = sorted.first;
          return (lat: best.lat, lng: best.lng, label: best.name);
        }
      } catch (_) {}
    }
    return null;
  }

  Future<void> _resolveUserGps() async {
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return;
      final perm = await Geolocator.checkPermission();
      if (perm != LocationPermission.always && perm != LocationPermission.whileInUse) {
        return;
      }
      final last = await Geolocator.getLastKnownPosition();
      if (last != null && mounted) {
        setState(() {
          _refLat = last.latitude;
          _refLng = last.longitude;
          _refFromGps = true;
        });
        if (_selectedCategory != null) {
          _triggerSearch(immediate: true);
        }
      }
      final current = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 4),
        ),
      );
      if (!mounted) return;
      setState(() {
        _refLat = current.latitude;
        _refLng = current.longitude;
        _refFromGps = true;
      });
      if (_selectedCategory != null) {
        _triggerSearch(immediate: true);
      }
    } catch (_) {
      // Keep fallback map center coordinates when GPS is unavailable offline.
    }
  }

  String _formatDistanceKm(double lat, double lng) {
    final km = RouteService.haversineKm(_refLat, _refLng, lat, lng);
    if (km < 1.0) {
      return '${(km * 1000).round()} ม.';
    }
    return '${km.toStringAsFixed(km < 10 ? 1 : 0)} กม.';
  }

  Future<void> _loadHistory() async {
    final items = await _historyService.load();
    if (!mounted) return;
    setState(() => _history = items);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  IconData _iconForPlaceType(String type) {
    return switch (type) {
      'justice' => Icons.gavel_outlined,
      'government' => Icons.account_balance_outlined,
      'temple' => Icons.temple_buddhist_outlined,
      'school' => Icons.school_outlined,
      'fuel' => Icons.local_gas_station_outlined,
      'hospital' => Icons.local_hospital_outlined,
      'market' => Icons.storefront_outlined,
      'restaurant' => Icons.restaurant_outlined,
      'cafe' => Icons.local_cafe_outlined,
      'lodging' => Icons.hotel_outlined,
      'auto' => Icons.car_repair_outlined,
      'tourism' => Icons.park_outlined,
      _ => Icons.location_city_outlined,
    };
  }

  String _labelForPlaceType(String type) {
    return switch (type) {
      'justice' => 'หน่วยงานยุติธรรม / ศาล',
      'government' => 'สถานที่ราชการ / สาธารณูปโภค',
      'temple' => 'วัด/ศาสนสถาน',
      'school' => 'โรงเรียน/สถานศึกษา',
      'fuel' => 'ปั๊มน้ำมัน',
      'hospital' => 'รพ./คลินิก',
      'market' => 'ห้าง / ตลาด / 7-11 / ATM',
      'restaurant' => 'ร้านอาหาร / ของกิน',
      'cafe' => 'คาเฟ่ / ร้านกาแฟ',
      'lodging' => 'โรงแรม / รีสอร์ท / ที่พัก',
      'auto' => 'อู่ซ่อมรถ / ศูนย์บริการ / ชาร์จ EV',
      'tourism' => 'สถานที่ท่องเที่ยว / สวนสาธารณะ',
      _ => type,
    };
  }

  Future<void> _runLongdoOnlineSearch() async {
    final q = _ctrl.text.trim();
    if (q.isEmpty || !widget.longdoSearch.isConfigured || _loadingLongdo) return;
    setState(() {
      _loadingLongdo = true;
      _longdoError = null;
    });
    try {
      final hits = await widget.longdoSearch.search(
        q,
        nearLat: _refLat,
        nearLng: _refLng,
        limit: 10,
      );
      if (!mounted) return;
      setState(() {
        _longdoResults = hits;
        if (hits.isEmpty) {
          _longdoError = 'ไม่พบผลลัพธ์เพิ่มเติมใน Longdo Map';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _longdoResults = const [];
        _longdoError = 'ต้องเชื่อมต่ออินเทอร์เน็ตเพื่อค้นหาออนไลน์ผ่าน Longdo Map';
      });
    } finally {
      if (mounted) setState(() => _loadingLongdo = false);
    }
  }

  void _triggerSearch({bool immediate = false}) {
    _debounce?.cancel();
    final q = _ctrl.text.trim();
    if (q.isEmpty && _selectedCategory == null) {
      setState(() {
        _landmarks = const [];
        _pins = const [];
        _longdoResults = const [];
        _directCoords = null;
        _longdoError = null;
      });
      return;
    }

    final parsedCoords = SmartSearchHelper.parseDirectCoordinates(q);
    setState(() {
      _directCoords = parsedCoords;
      _longdoResults = const [];
      _longdoError = null;
    });
    if (parsedCoords != null) {
      setState(() {
        _landmarks = const [];
        _pins = const [];
      });
      return;
    }

    Future<void> run() async {
      final lms = await widget.db.searchLandmarks(
        q,
        category: _selectedCategory,
        nearLat: _refLat,
        nearLng: _refLng,
        limit: LowRamConfig.searchLimit,
      );
      final pins = (q.isNotEmpty && _selectedCategory == null)
          ? await widget.db.searchPins(q, limit: LowRamConfig.searchLimit)
          : const <HousePin>[];
      if (!mounted) return;
      setState(() {
        _landmarks = lms;
        _pins = pins;
      });
      // Auto-fallback to Longdo Map online search only when online.
      if (!widget.isOffline &&
          lms.isEmpty &&
          pins.isEmpty &&
          q.length >= 2 &&
          widget.longdoSearch.isConfigured) {
        unawaited(_runLongdoOnlineSearch());
      }
    }

    if (immediate) {
      unawaited(run());
    } else {
      _debounce = Timer(LowRamConfig.searchDebounce, () => unawaited(run()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasInput = _ctrl.text.trim().isNotEmpty || _selectedCategory != null;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (ctx, scrollCtrl) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          children: [
            TextField(
              controller: _ctrl,
              autofocus: !widget.autoStartVoice,
              textInputAction: TextInputAction.search,
              onChanged: (_) {
                setState(() {});
                _triggerSearch();
              },
              onSubmitted: (value) {
                final q = value.trim();
                if (q.isNotEmpty) {
                  unawaited(_historyService.addQuery(q).then((items) {
                    if (mounted) setState(() => _history = items);
                  }));
                }
                _triggerSearch(immediate: true);
              },
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'ค้นหาหมู่บ้าน, วัด, โรงเรียน, ปั๊มน้ำมัน, ราชการ, บ้านเลขที่...',
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_ctrl.text.isNotEmpty)
                      IconButton(
                        tooltip: 'ล้างคำค้นหา',
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          _ctrl.clear();
                          setState(() {});
                          _triggerSearch(immediate: true);
                        },
                      ),
                    IconButton(
                      tooltip: 'ค้นหาด้วยเสียง',
                      icon: Icon(
                        _listeningVoice ? Icons.mic : Icons.mic_none,
                        size: 20,
                        color: _listeningVoice
                            ? Theme.of(ctx).colorScheme.primary
                            : null,
                      ),
                      onPressed: _listeningVoice ? null : _startVoiceSearch,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: _categories.map((entry) {
                  final (catKey, label) = entry;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(label),
                      visualDensity: VisualDensity.compact,
                      selected: _selectedCategory == catKey,
                      onSelected: (_) {
                        setState(() => _selectedCategory = catKey);
                        _triggerSearch(immediate: true);
                      },
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: !hasInput
                  ? _buildHistoryOrEmpty(ctx, scrollCtrl)
                  : ListView(
                      controller: scrollCtrl,
                      children: [
                        if (_directCoords != null)
                          Card(
                            color: Theme.of(ctx).colorScheme.primaryContainer.withValues(alpha: 0.45),
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: const Icon(Icons.my_location),
                              title: Text(
                                'ไปที่พิกัด ${_directCoords!.lat.toStringAsFixed(6)}, ${_directCoords!.lng.toStringAsFixed(6)}',
                              ),
                              subtitle: Text(
                                'ระยะห่าง ${_formatDistanceKm(_directCoords!.lat, _directCoords!.lng)} · แตะเพื่อเลื่อนแผนที่ไปจุดนี้',
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'ปักหมุดจุดนี้',
                                    icon: const Icon(Icons.add_location_alt_outlined, size: 20),
                                    onPressed: () {
                                      final c = _directCoords!;
                                      unawaited(
                                        widget.onQuickPinFromSearch(
                                          c.lat,
                                          c.lng,
                                          '',
                                          '',
                                        ),
                                      );
                                    },
                                  ),
                                  IconButton(
                                    tooltip: 'นำทาง (เลือกในแอป / Google Maps)',
                                    icon: const Icon(Icons.navigation_outlined, size: 20),
                                    onPressed: () {
                                      final c = _directCoords!;
                                      widget.onNavigateRequested(
                                        c.lat,
                                        c.lng,
                                        'พิกัด ${c.lat.toStringAsFixed(5)}, ${c.lng.toStringAsFixed(5)}',
                                      );
                                    },
                                  ),
                                ],
                              ),
                              onTap: () {
                                final c = _directCoords!;
                                final label = 'พิกัด ${c.lat.toStringAsFixed(5)}, ${c.lng.toStringAsFixed(5)}';
                                final entry = SearchHistoryEntry(
                                  kind: SearchHistoryKind.landmark,
                                  label: label,
                                  subtitle: 'พิกัดโดยตรง',
                                  lat: c.lat,
                                  lng: c.lng,
                                  zoom: 16.5,
                                  timestampMs: DateTime.now().millisecondsSinceEpoch,
                                );
                                unawaited(_historyService.bumpEntry(entry));
                                widget.onSelectHistoryLocation(entry);
                              },
                            ),
                          ),
                        if (_landmarks.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'สถานที่สำคัญ / หมู่บ้าน (${_landmarks.length})',
                                    style: Theme.of(ctx).textTheme.labelLarge,
                                  ),
                                ),
                                if (_selectedCategory != null)
                                  Text(
                                    _refFromGps ? 'เรียงใกล้ฉัน' : 'เรียงใกล้พื้นที่',
                                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                                          color: Theme.of(ctx).colorScheme.primary,
                                        ),
                                  ),
                              ],
                            ),
                          ),
                          ..._landmarks.map(
                            (lm) => ListTile(
                              dense: true,
                              leading: Icon(_iconForPlaceType(lm.placeType)),
                              title: Text(lm.name),
                              subtitle: Text(
                                '${_formatDistanceKm(lm.lat, lm.lng)} · ${_labelForPlaceType(lm.placeType)}'
                                '${lm.nameEn.isNotEmpty ? ' · ${lm.nameEn}' : ''}',
                              ),
                              trailing: IconButton(
                                tooltip: 'นำทาง (เลือกในแอป / Google Maps)',
                                icon: const Icon(Icons.navigation_outlined, size: 18),
                                onPressed: () {
                                  unawaited(_historyService.addLandmark(lm));
                                  widget.onNavigateRequested(lm.lat, lm.lng, lm.name);
                                },
                              ),
                              onTap: () {
                                unawaited(_historyService.addLandmark(lm));
                                widget.onSelectLandmark(lm);
                              },
                            ),
                          ),
                        ],
                        if (_pins.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              'หมุดบ้านเลขที่ (${_pins.length})',
                              style: Theme.of(ctx).textTheme.labelLarge,
                            ),
                          ),
                          ..._pins.map(
                            (p) => ListTile(
                              dense: true,
                              leading: const Icon(Icons.home_outlined),
                              title: Text('บ้านเลขที่ ${p.houseNo}${p.moo.isNotEmpty ? ' ม.${p.moo}' : ''}'),
                              subtitle: Text('${p.subdistrict} · ${p.district}'),
                              trailing: IconButton(
                                tooltip: 'นำทาง (เลือกในแอป / Google Maps)',
                                icon: const Icon(Icons.navigation_outlined, size: 18),
                                onPressed: () {
                                  unawaited(_historyService.addPin(p));
                                  widget.onNavigateRequested(
                                    p.lat,
                                    p.lng,
                                    'บ้านเลขที่ ${p.houseNo}${p.moo.isNotEmpty ? ' ม.${p.moo}' : ''}',
                                  );
                                },
                              ),
                              onTap: () {
                                unawaited(_historyService.addPin(p));
                                widget.onSelectPin(p);
                              },
                            ),
                          ),
                        ],
                        if (_directCoords == null &&
                            _landmarks.isEmpty &&
                            _pins.isEmpty &&
                            _longdoResults.isEmpty)
                          const Padding(
                            padding: EdgeInsets.fromLTRB(24, 24, 24, 12),
                            child: Center(child: Text('ไม่พบผลลัพธ์ในฐานข้อมูลออฟไลน์')),
                          ),
                        if (_directCoords == null &&
                            widget.longdoSearch.isConfigured &&
                            _ctrl.text.trim().isNotEmpty) ...[
                          const Divider(height: 20),
                          if (_longdoResults.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  const Icon(Icons.public, size: 16),
                                  const SizedBox(width: 6),
                                  Text(
                                    'ผลค้นหาออนไลน์ Longdo Map (${_longdoResults.length})',
                                    style: Theme.of(ctx).textTheme.labelLarge,
                                  ),
                                ],
                              ),
                            ),
                            ..._longdoResults.map(
                              (lp) => ListTile(
                                dense: true,
                                leading: const Icon(Icons.location_on_outlined),
                                title: Text(lp.name),
                                subtitle: Text(
                                  '${_formatDistanceKm(lp.lat, lp.lng)}'
                                  '${lp.address.isNotEmpty ? ' · ${lp.address}' : ''}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'ปักหมุดจุดนี้',
                                      icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                                      onPressed: () {
                                        unawaited(_historyService.addQuery(lp.name));
                                        unawaited(
                                          widget.onQuickPinFromSearch(
                                            lp.lat,
                                            lp.lng,
                                            lp.name,
                                            lp.address,
                                          ),
                                        );
                                      },
                                    ),
                                    IconButton(
                                      tooltip: 'นำทาง (เลือกในแอป / Google Maps)',
                                      icon: const Icon(Icons.navigation_outlined, size: 18),
                                      onPressed: () {
                                        unawaited(_historyService.addQuery(lp.name));
                                        widget.onNavigateRequested(lp.lat, lp.lng, lp.name);
                                      },
                                    ),
                                  ],
                                ),
                                onTap: () {
                                  unawaited(
                                    _historyService.bumpEntry(
                                      SearchHistoryEntry(
                                        kind: SearchHistoryKind.landmark,
                                        label: lp.name,
                                        subtitle: lp.address,
                                        lat: lp.lat,
                                        lng: lp.lng,
                                        zoom: 16.0,
                                        timestampMs: DateTime.now().millisecondsSinceEpoch,
                                      ),
                                    ),
                                  );
                                  widget.onSelectHistoryLocation(
                                    SearchHistoryEntry(
                                      kind: SearchHistoryKind.landmark,
                                      label: lp.name,
                                      subtitle: lp.address,
                                      lat: lp.lat,
                                      lng: lp.lng,
                                      zoom: 16.0,
                                      timestampMs: DateTime.now().millisecondsSinceEpoch,
                                    ),
                                  );
                                },
                              ),
                            ),
                          ] else ...[
                            Center(
                              child: OutlinedButton.icon(
                                onPressed: _loadingLongdo ? null : _runLongdoOnlineSearch,
                                icon: _loadingLongdo
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : const Icon(Icons.public, size: 18),
                                label: Text(
                                  _loadingLongdo
                                      ? 'กำลังค้นหาผ่าน Longdo Map...'
                                      : 'ค้นหาออนไลน์เพิ่มเติม (Longdo Map)',
                                ),
                              ),
                            ),
                            if (_longdoError != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Center(
                                  child: Text(
                                    _longdoError!,
                                    style: Theme.of(ctx).textTheme.bodySmall,
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ),
                          ],
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryOrEmpty(BuildContext ctx, ScrollController scrollCtrl) {
    if (_history.isEmpty) {
      return const Center(
        child: Text(
          'พิมพ์ชื่อสถานที่ หรือเลือกหมวดหมู่ด้านบน\n(ข้อมูลออฟไลน์ 15,112 จุด ทั่วขอนแก่น + หน่วยงานยุติธรรมทั่วไทย)',
          textAlign: TextAlign.center,
        ),
      );
    }
    return ListView(
      controller: scrollCtrl,
      children: [
        Row(
          children: [
            const Icon(Icons.history, size: 18),
            const SizedBox(width: 6),
            Text(
              'ประวัติการค้นหาล่าสุด (${_history.length})',
              style: Theme.of(ctx).textTheme.labelLarge,
            ),
            const Spacer(),
            TextButton(
              onPressed: () async {
                await _historyService.clear();
                if (!mounted) return;
                setState(() => _history = const []);
              },
              child: const Text('ล้างทั้งหมด'),
            ),
          ],
        ),
        ...List.generate(_history.length, (index) {
          final item = _history[index];
          final IconData leadingIcon = switch (item.kind) {
            SearchHistoryKind.query => Icons.history,
            SearchHistoryKind.pin => Icons.home_outlined,
            SearchHistoryKind.landmark => item.placeType.isNotEmpty
                ? _iconForPlaceType(item.placeType)
                : Icons.location_city_outlined,
          };
          return ListTile(
            dense: true,
            leading: Icon(leadingIcon, size: 20),
            title: Text(item.label, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: item.subtitle.isNotEmpty
                ? Text(item.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis)
                : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (item.lat != null && item.lng != null)
                  IconButton(
                    tooltip: 'นำทาง (เลือกในแอป / Google Maps)',
                    icon: const Icon(Icons.navigation_outlined, size: 18),
                    onPressed: () {
                      unawaited(_historyService.bumpEntry(item));
                      widget.onNavigateRequested(item.lat!, item.lng!, item.label);
                    },
                  ),
                IconButton(
                  tooltip: 'ลบรายการนี้',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () async {
                    final updated = await _historyService.removeAt(index);
                    if (!mounted) return;
                    setState(() => _history = updated);
                  },
                ),
              ],
            ),
            onTap: () {
              if (item.kind == SearchHistoryKind.query ||
                  item.lat == null ||
                  item.lng == null) {
                final q = item.query.isNotEmpty ? item.query : item.label;
                _ctrl.text = q;
                _ctrl.selection = TextSelection.fromPosition(
                  TextPosition(offset: q.length),
                );
                unawaited(_historyService.bumpEntry(item).then((items) {
                  if (mounted) setState(() => _history = items);
                }));
                _triggerSearch(immediate: true);
              } else {
                unawaited(_historyService.bumpEntry(item));
                widget.onSelectHistoryLocation(item);
              }
            },
          );
        }),
      ],
    );
  }
}
