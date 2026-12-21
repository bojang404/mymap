import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import 'core/config/low_ram_config.dart';
import 'core/db/app_database.dart';
import 'core/io/google_maps_io_service.dart';
import 'core/io/pin_import_service.dart';
import 'core/io/share_intent_service.dart';
import 'core/map/map_pack_manager.dart';
import 'core/map/place_landmark_seeder.dart';
import 'core/routing/route_service.dart';
import 'core/sync/sync_service.dart';
import 'features/dashboard/summary_tab.dart';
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

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MyMap',
      theme: ThemeData(
        colorSchemeSeed: Colors.teal,
        useMaterial3: true,
        visualDensity: VisualDensity.standard,
      ),
      home: HomeShell(db: widget.db),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.db});
  final AppDatabase db;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late final PinImportService _importService;
  late final ShareIntentService _shareIntentService;
  late final MapPackManager _packManager;
  final _mapsIo = GoogleMapsIoService();
  final _routeService = RouteService();
  final Map<String, SyncConflict> _cachedConflicts = {};
  final ValueNotifier<MapFocusRequest?> _mapFocusRequest = ValueNotifier(null);
  StreamSubscription<IncomingSharePayload>? _shareSub;

  int _tabIndex = 0;
  int _packVersion = 0;
  bool _syncing = false;
  String _searchQuery = '';
  String? _listStatusFilter; // null, 'PENDING_VISIT', 'VISITED', 'PENDING_SYNC'
  bool _sortByNearest = false;
  Position? _userGps;
  Timer? _searchDebounce;
  List<HousePin>? _searchResults;
  List<PlaceLandmark>? _landmarkResults;

  @override
  void initState() {
    super.initState();
    _importService = PinImportService(widget.db);
    _packManager = MapPackManager(widget.db);
    unawaited(_packManager.loadHighRamMode());
    _shareIntentService = ShareIntentService();
    _shareSub = _shareIntentService.stream.listen(_handleIncomingShare);
    unawaited(_shareIntentService.initialize());
    unawaited(PlaceLandmarkSeeder(widget.db).seedIfEmpty());
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _shareSub?.cancel();
    _shareIntentService.dispose();
    _mapFocusRequest.dispose();
    super.dispose();
  }

  Future<void> _handleIncomingShare(IncomingSharePayload payload) async {
    if (!mounted) return;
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
    }
  }

  Future<void> _pickAndImportFile() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['kmz', 'kml', 'csv'],
    );
    final path = picked?.files.single.path;
    if (path == null || !mounted) return;
    await _openImportFlow(File(path));
  }

  Future<void> _openImportFlow(File file) async {
    try {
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

  Future<void> _exportKml() async {
    final pins = await widget.db.getAllActivePins();
    if (!mounted) return;
    if (pins.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ยังไม่มีหมุดสำหรับส่งออก KML')),
      );
      return;
    }
    final records = pins
        .map(
          (p) => PinRecord(
            houseNo: p.houseNo,
            moo: p.moo,
            note: p.note,
            lat: p.lat,
            lng: p.lng,
          ),
        )
        .toList(growable: false);
    await _mapsIo.exportKmlAndShare(records, fileName: 'khonkaen_house_pins');
  }

  Future<void> _runQuickSync() async {
    if (_syncing) return;
    final savedUrl = await widget.db.getSyncMeta(SyncSettingsScreen.metaWebAppUrl);
    final savedKey = await widget.db.getSyncMeta(SyncSettingsScreen.metaApiKey);
    final url = (savedUrl != null && savedUrl.isNotEmpty) ? savedUrl : kSyncWebAppUrl;
    final key = (savedKey != null && savedKey.isNotEmpty) ? savedKey : kSyncApiKey;

    if (url.isEmpty) {
      if (mounted) await _openSyncSettings();
      return;
    }

    setState(() => _syncing = true);
    try {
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

  Future<void> _openSyncSettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SyncSettingsScreen(
          db: widget.db,
          defaultWebAppUrl: kSyncWebAppUrl,
          defaultApiKey: kSyncApiKey,
          cachedConflicts: _cachedConflicts,
        ),
      ),
    );
  }

  void _flyToLocation(double lat, double lng, {double zoom = 15.0, String? label}) {
    setState(() => _tabIndex = 0);
    _mapFocusRequest.value = MapFocusRequest(lat: lat, lng: lng, zoom: zoom, label: label);
    if (label != null && label.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('เลื่อนแผนที่ไปยัง: $label'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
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

  Future<void> _openQuickPlaceSearch() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => _QuickOfflineSearchSheet(
        db: widget.db,
        mapsIo: _mapsIo,
        onSelectLandmark: (lm) {
          Navigator.of(ctx).pop();
          final zoom = (lm.placeType == 'town' || lm.placeType == 'city') ? 13.5 : 15.5;
          _flyToLocation(lm.lat, lm.lng, zoom: zoom, label: lm.name);
        },
        onSelectPin: (pin) {
          Navigator.of(ctx).pop();
          _flyToLocation(
            pin.lat,
            pin.lng,
            zoom: 16.5,
            label: 'บ้านเลขที่ ${pin.houseNo}${pin.moo.isNotEmpty ? ' ม.${pin.moo}' : ''}',
          );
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
    return Scaffold(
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
            onOpenPackManager: _openMapPacksScreen,
            onOpenSearch: _openQuickPlaceSearch,
            onSyncTap: _runQuickSync,
            syncing: _syncing,
            focusRequest: _mapFocusRequest,
          ),
        1 => _buildListTab(),
        _ => SummaryTab(
            db: widget.db,
            syncing: _syncing,
            onSyncNow: _runQuickSync,
            onImportFile: _pickAndImportFile,
            onExportKml: _exportKml,
            onOpenMapPacks: _openMapPacksScreen,
            onOpenSyncSettings: _openSyncSettings,
          ),
      },
      bottomNavigationBar: NavigationBar(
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
    );
  }

  Widget _buildListTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: TextField(
            onChanged: _onSearchChanged,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'ค้นหาบ้านเลขที่, หมู่บ้าน, ตำบล, อำเภอ...',
              border: OutlineInputBorder(),
              isDense: true,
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
    final filtered = switch (_listStatusFilter) {
      'PENDING_VISIT' => pins.where((p) => p.visitStatus == 'PENDING_VISIT').toList(),
      'VISITED' => pins.where((p) => p.visitStatus == 'VISITED').toList(),
      'PENDING_SYNC' => pins.where((p) => p.syncStatus == 'PENDING').toList(),
      _ => List<HousePin>.from(pins),
    };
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
              'สถานที่สำคัญ / หมู่บ้าน (ออฟไลน์)',
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
          ...landmarks.map(
            (lm) => Card(
              margin: const EdgeInsets.only(bottom: 6),
              child: ListTile(
                leading: const Icon(Icons.location_city_outlined),
                title: Text(lm.name),
                subtitle: Text('${lm.placeType}${lm.nameEn.isNotEmpty ? ' · ${lm.nameEn}' : ''}'),
                trailing: const Icon(Icons.near_me_outlined, size: 18),
                onTap: () {
                  final zoom = (lm.placeType == 'town' || lm.placeType == 'city') ? 13.5 : 15.5;
                  _flyToLocation(lm.lat, lm.lng, zoom: zoom, label: lm.name);
                },
              ),
            ),
          ),
        ],
        if (pins.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
            child: Text(
              'หมุดบ้านเลขที่ในเครื่อง',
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
    return ListView.builder(
      padding: const EdgeInsets.all(8),
      itemCount: pins.length,
      itemBuilder: (context, index) => _buildPinCard(pins[index]),
    );
  }

  Widget _buildPinCard(HousePin pin) {
    final isVisited = pin.visitStatus == 'VISITED';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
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
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            children: [
              IconButton(
                tooltip: isVisited ? 'เปลี่ยนเป็นรอเยี่ยม' : 'ทำเครื่องหมายเยี่ยมแล้ว',
                onPressed: () => _markVisited(pin),
                icon: Icon(
                  isVisited ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: isVisited ? Colors.green.shade700 : Colors.grey.shade600,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'บ้านเลขที่ ${pin.houseNo}${pin.moo.isNotEmpty ? ' ม.${pin.moo}' : ''}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(
                      'ต.${pin.subdistrict} อ.${pin.district}'
                      '${pin.zoneCode != null ? ' · ${pin.zoneCode}' : ''}'
                      ' · ${pin.syncStatus == 'SYNCED' ? 'ซิงก์แล้ว' : pin.syncStatus}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (_userGps != null)
                      Text(
                        _routeService.estimateOffline(
                          fromLat: _userGps!.latitude,
                          fromLng: _userGps!.longitude,
                          toLat: pin.lat,
                          toLng: pin.lng,
                        ).badgeText,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context).colorScheme.primary,
                            ),
                      ),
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
                tooltip: 'นำทาง Google Maps',
                icon: const Icon(Icons.navigation_outlined, size: 20),
                onPressed: () => _mapsIo.openInGoogleMaps(
                  lat: pin.lat,
                  lng: pin.lng,
                  label: 'บ้านเลขที่ ${pin.houseNo}',
                  navigationMode: true,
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
    required this.onSelectLandmark,
    required this.onSelectPin,
  });

  final AppDatabase db;
  final GoogleMapsIoService mapsIo;
  final ValueChanged<PlaceLandmark> onSelectLandmark;
  final ValueChanged<HousePin> onSelectPin;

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
    ('cafe', 'คาเฟ่'),
  ];

  final _ctrl = TextEditingController();
  Timer? _debounce;
  String? _selectedCategory;
  List<PlaceLandmark> _landmarks = const [];
  List<HousePin> _pins = const [];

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
      'cafe' => Icons.local_cafe_outlined,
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
      'cafe' => 'คาเฟ่ / ร้านกาแฟ',
      _ => type,
    };
  }

  void _triggerSearch({bool immediate = false}) {
    _debounce?.cancel();
    final q = _ctrl.text.trim();
    if (q.isEmpty && _selectedCategory == null) {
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
              autofocus: true,
              onChanged: (_) => _triggerSearch(),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'ค้นหาหมู่บ้าน, วัด, โรงเรียน, ปั๊มน้ำมัน, ราชการ, บ้านเลขที่...',
                border: OutlineInputBorder(),
                isDense: true,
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
                  ? const Center(
                      child: Text(
                        'พิมพ์ชื่อสถานที่ หรือเลือกหมวดหมู่ด้านบน\n(ขอนแก่น: หมู่บ้าน 2,616 + สถานที่สำคัญ 2,807 จุด)',
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView(
                      controller: scrollCtrl,
                      children: [
                        if (_landmarks.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              'สถานที่สำคัญ / หมู่บ้าน (${_landmarks.length})',
                              style: Theme.of(ctx).textTheme.labelLarge,
                            ),
                          ),
                          ..._landmarks.map(
                            (lm) => ListTile(
                              dense: true,
                              leading: Icon(_iconForPlaceType(lm.placeType)),
                              title: Text(lm.name),
                              subtitle: Text(
                                '${_labelForPlaceType(lm.placeType)}'
                                '${lm.nameEn.isNotEmpty ? ' · ${lm.nameEn}' : ''}',
                              ),
                              trailing: IconButton(
                                tooltip: 'นำทาง Google Maps',
                                icon: const Icon(Icons.navigation_outlined, size: 18),
                                onPressed: () {
                                  widget.mapsIo.openInGoogleMaps(
                                    lat: lm.lat,
                                    lng: lm.lng,
                                    label: lm.name,
                                    navigationMode: true,
                                  );
                                },
                              ),
                              onTap: () => widget.onSelectLandmark(lm),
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
                              onTap: () => widget.onSelectPin(p),
                            ),
                          ),
                        ],
                        if (_landmarks.isEmpty && _pins.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(24),
                            child: Center(child: Text('ไม่พบผลลัพธ์')),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
