import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/config/app_preferences.dart';
import '../../core/config/low_ram_config.dart';
import '../../core/db/app_database.dart';
import '../../core/io/full_backup_service.dart';
import '../../core/io/share_intent_service.dart';
import '../../core/routing/mission_queue_service.dart';
import '../../core/search/longdo_search_service.dart';
import '../../core/search/search_history_service.dart';
import '../../core/search/voice_search_service.dart';
import '../../core/sync/supabase_sync_service.dart';
import '../../core/sync/sync_service.dart';

/// Unified Settings screen for MyMap:
/// - Sync & Longdo API keys (with visibility toggles, connection tester, reset)
/// - Navigation & field work preferences (proximity radar, Thai TTS speed)
/// - Sync queue & conflict resolution
/// - Storage breakdown, SQLite backup, and cache/history cleanup
class SyncSettingsScreen extends StatefulWidget {
  const SyncSettingsScreen({
    super.key,
    required this.db,
    required this.defaultWebAppUrl,
    required this.defaultApiKey,
    this.cachedConflicts = const {},
    this.onLaunchMissionStops,
  });

  final AppDatabase db;
  final String defaultWebAppUrl;
  final String defaultApiKey;
  final Map<String, SyncConflict> cachedConflicts;
  final ValueChanged<List<MissionStop>>? onLaunchMissionStops;

  static const metaWebAppUrl = 'sync_webapp_url';
  static const metaApiKey = 'sync_api_key';
  static const metaLongdoApiKey = 'longdo_api_key';

  @override
  State<SyncSettingsScreen> createState() => _SyncSettingsScreenState();
}

class _SyncSettingsScreenState extends State<SyncSettingsScreen> {
  final _urlCtrl = TextEditingController();
  final _apiKeyCtrl = TextEditingController();
  final _longdoKeyCtrl = TextEditingController();
  final _supabaseUrlCtrl = TextEditingController();
  final _supabaseKeyCtrl = TextEditingController();
  final _assigneeCtrl = TextEditingController();
  final _homeBaseCtrl = TextEditingController(text: AppPreferences.homeBaseName);
  final _voiceService = const VoiceSearchService();
  final Map<String, SyncConflict> _conflicts = {};

  bool _loading = true;
  bool _syncing = false;
  bool _supabaseSyncing = false;
  bool _testingConnection = false;
  bool _obscureSyncKey = true;
  bool _obscureSupabaseKey = true;
  bool _obscureLongdoKey = true;
  bool _supabaseFilterByOfficer = false;
  String _primaryBackend = 'supabase'; // 'supabase' | 'sheets'
  bool _enablePhotoSync = LowRamConfig.enablePhotoSyncByDefault;
  bool _photoWatermark = AppPreferences.photoWatermarkEnabled;
  double _proximityMeters = AppPreferences.proximityAlertMeters;
  double _ttsRate = AppPreferences.ttsSpeechRate;
  int _pendingCount = 0;
  List<HousePin> _conflictedPins = const [];
  String _lastPull = '-';
  String _lastSupabaseSync = '-';
  int _dbBytes = 0;
  int _packsBytes = 0;
  int _photosBytes = 0;

  @override
  void initState() {
    super.initState();
    _conflicts.addAll(widget.cachedConflicts);
    _loadState();
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _apiKeyCtrl.dispose();
    _longdoKeyCtrl.dispose();
    _supabaseUrlCtrl.dispose();
    _supabaseKeyCtrl.dispose();
    _assigneeCtrl.dispose();
    _homeBaseCtrl.dispose();
    super.dispose();
  }

  Future<int> _dirSize(Directory dir) async {
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          total += await entity.length();
        } catch (_) {}
      }
    }
    return total;
  }

  Future<void> _loadState() async {
    setState(() => _loading = true);
    try {
      await AppPreferences.load(widget.db);
      _assigneeCtrl.text = AppPreferences.defaultAssignee;
      _photoWatermark = AppPreferences.photoWatermarkEnabled;
      final savedUrl = await widget.db.getSyncMeta(SyncSettingsScreen.metaWebAppUrl);
      final savedKey = await widget.db.getSyncMeta(SyncSettingsScreen.metaApiKey);
      final savedLongdo = await widget.db.getSyncMeta(SyncSettingsScreen.metaLongdoApiKey);
      final savedSbUrl = await widget.db.getSyncMeta(SupabaseSyncService.metaSupabaseUrl);
      final savedSbKey = await widget.db.getSyncMeta(SupabaseSyncService.metaSupabaseKey);
      final savedFilterOfficer = await widget.db.getSyncMeta(SupabaseSyncService.metaFilterByOfficer);
      final savedBackend = await widget.db.getSyncMeta(SupabaseSyncService.metaPrimaryBackend);
      final lastSbSync = await widget.db.getSyncMeta(SupabaseSyncService.metaLastSupabaseSync);
      final lastPull = await widget.db.getSyncMeta('last_pull_cursor');
      final pending = await widget.db.getPendingSyncPins(limit: 500);
      final conflicts = await widget.db.getConflictedPins();

      var dbSize = 0;
      var packsSize = 0;
      var photosSize = 0;
      try {
        final docs = await getApplicationDocumentsDirectory();
        final dbFile = File(p.join(docs.path, 'osm_pinmap.sqlite'));
        if (await dbFile.exists()) dbSize = await dbFile.length();
        packsSize = await _dirSize(Directory(p.join(docs.path, 'map_packs')));
        photosSize = await _dirSize(Directory(p.join(docs.path, 'pin_photos')));
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        _urlCtrl.text = (savedUrl != null && savedUrl.isNotEmpty)
            ? savedUrl
            : widget.defaultWebAppUrl;
        _apiKeyCtrl.text = (savedKey != null && savedKey.isNotEmpty)
            ? savedKey
            : widget.defaultApiKey;
        _longdoKeyCtrl.text = (savedLongdo != null && savedLongdo.isNotEmpty)
            ? savedLongdo
            : kLongdoApiKey;
        _supabaseUrlCtrl.text = (savedSbUrl != null && savedSbUrl.isNotEmpty)
            ? savedSbUrl
            : SupabaseSyncService.defaultSupabaseUrl;
        _supabaseKeyCtrl.text = savedSbKey ?? '';
        _supabaseFilterByOfficer = savedFilterOfficer == 'true';
        _primaryBackend = (savedBackend == 'sheets' || savedBackend == 'supabase')
            ? savedBackend!
            : ((savedSbKey != null && savedSbKey.trim().isNotEmpty) ? 'supabase' : 'sheets');
        _lastSupabaseSync = (lastSbSync != null && lastSbSync.isNotEmpty)
            ? lastSbSync.replaceFirst('T', ' ').split('.').first
            : 'ยังไม่เคยซิงก์กับ Court Pin Map';
        _proximityMeters = AppPreferences.proximityAlertMeters;
        _ttsRate = AppPreferences.ttsSpeechRate;
        _lastPull = (lastPull != null && lastPull.isNotEmpty) ? lastPull : 'ยังไม่เคยดึงข้อมูล';
        _pendingCount = pending.length;
        _conflictedPins = conflicts;
        _dbBytes = dbSize;
        _packsBytes = packsSize;
        _photosBytes = photosSize;
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveSettings({bool showToast = true}) async {
    await widget.db.setSyncMeta(SyncSettingsScreen.metaWebAppUrl, _urlCtrl.text.trim());
    await widget.db.setSyncMeta(SyncSettingsScreen.metaApiKey, _apiKeyCtrl.text.trim());
    await widget.db.setSyncMeta(SyncSettingsScreen.metaLongdoApiKey, _longdoKeyCtrl.text.trim());
    await widget.db.setSyncMeta(SupabaseSyncService.metaSupabaseUrl, _supabaseUrlCtrl.text.trim());
    await widget.db.setSyncMeta(SupabaseSyncService.metaSupabaseKey, _supabaseKeyCtrl.text.trim());
    await widget.db.setSyncMeta(
      SupabaseSyncService.metaFilterByOfficer,
      _supabaseFilterByOfficer ? 'true' : 'false',
    );
    await widget.db.setSyncMeta(SupabaseSyncService.metaPrimaryBackend, _primaryBackend);
    if (showToast && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('บันทึกการตั้งค่าแล้ว')),
      );
    }
  }

  Future<void> _resetDefaults() async {
    setState(() {
      _urlCtrl.text = widget.defaultWebAppUrl;
      _apiKeyCtrl.text = widget.defaultApiKey;
      _longdoKeyCtrl.text = kLongdoApiKey;
    });
    await _saveSettings(showToast: false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('คืนค่าเริ่มต้นของ URL และ API Key แล้ว')),
      );
    }
  }

  Future<void> _testConnections() async {
    await _saveSettings(showToast: false);
    setState(() => _testingConnection = true);
    final results = <String>[];
    try {
      // 1. Test Google Apps Script endpoint
      final url = _urlCtrl.text.trim();
      if (url.isEmpty) {
        results.add('• Google Sheets Sync: ยังไม่ได้ใส่ URL');
      } else {
        try {
          final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 6), receiveTimeout: const Duration(seconds: 6)));
          final resp = await dio.get<dynamic>(url, options: Options(responseType: ResponseType.plain));
          if ((resp.statusCode ?? 500) < 400) {
            results.add('• Google Sheets Sync: เชื่อมต่อได้ปกติ ✓');
          } else {
            results.add('• Google Sheets Sync: ตอบกลับ HTTP ${resp.statusCode}');
          }
        } catch (e) {
          results.add('• Google Sheets Sync: เชื่อมต่อไม่สำเร็จ');
        }
      }

      // 2. Test Longdo Map API key
      final longdoKey = _longdoKeyCtrl.text.trim();
      if (longdoKey.isEmpty) {
        results.add('• Longdo Map API: ยังไม่ได้ใส่ API Key');
      } else {
        try {
          final svc = LongdoSearchService(apiKey: longdoKey);
          final hits = await svc.search('ขอนแก่น', limit: 1);
          results.add(
            hits.isNotEmpty
                ? '• Longdo Map API: ใช้งานได้ปกติ ✓'
                : '• Longdo Map API: ไม่พบผลลัพธ์ (ตรวจสอบคีย์)',
          );
        } catch (_) {
          results.add('• Longdo Map API: เชื่อมต่อไม่สำเร็จ (ตรวจสอบเน็ต/คีย์)');
        }
      }

      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('ผลการทดสอบการเชื่อมต่อ'),
          content: Text(results.join('\n')),
          actions: [
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('ตกลง')),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _testingConnection = false);
    }
  }

  SupabaseSyncService _buildSupabaseService() {
    return SupabaseSyncService(
      db: widget.db,
      supabaseUrl: _supabaseUrlCtrl.text.trim(),
      supabaseAnonKey: _supabaseKeyCtrl.text.trim(),
    );
  }

  Future<void> _testSupabaseConnection() async {
    await _saveSettings(showToast: false);
    setState(() => _testingConnection = true);
    try {
      final res = await _buildSupabaseService().testConnection();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.ok ? '✅ ${res.message}' : '❌ ${res.message}')),
      );
    } finally {
      if (mounted) setState(() => _testingConnection = false);
    }
  }

  Future<void> _runSupabaseSyncNow() async {
    await _saveSettings(showToast: false);
    setState(() => _supabaseSyncing = true);
    try {
      final officerFilter = _supabaseFilterByOfficer ? _assigneeCtrl.text.trim() : '';
      final summary = await _buildSupabaseService().syncNow(
        officerFilter: officerFilter,
        enablePhotoSync: _enablePhotoSync,
      );
      await _loadState();
      if (!mounted) return;
      final text = summary.offline
          ? 'ขณะนี้ออฟไลน์ ข้อมูลจะเก็บไว้ในคิวรอซิงก์'
          : summary.errors.isNotEmpty
              ? 'ซิงก์ Supabase ผิดพลาด: ${summary.errors.first}'
              : '✅ ซิงก์ Court Pin Map สำเร็จ: ส่งขึ้น ${summary.pushedCount}, ดึงลง ${summary.pulledCount} รายการ';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    } finally {
      if (mounted) setState(() => _supabaseSyncing = false);
    }
  }

  Future<void> _pickOfficerFromSupabase() async {
    await _saveSettings(showToast: false);
    setState(() => _testingConnection = true);
    try {
      final officers = await _buildSupabaseService().fetchOfficers();
      if (!mounted) return;
      if (officers.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('ไม่พบรายชื่อผู้ส่งหมายใน Court Pin Map — ตรวจสอบ URL/Key หรือเน็ต'),
          ),
        );
        return;
      }
      final picked = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.65),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    'เลือกชื่อผู้ส่งหมายจาก Court Pin Map',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: officers.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (ctx, i) {
                      final o = officers[i];
                      final selected = _assigneeCtrl.text.trim() == o.officerName;
                      return ListTile(
                        leading: Icon(
                          selected ? Icons.check_circle : Icons.badge_outlined,
                          color: selected ? Colors.teal : null,
                        ),
                        title: Text(o.officerName),
                        subtitle: o.deliveryArea.isNotEmpty ? Text(o.deliveryArea) : null,
                        onTap: () => Navigator.of(ctx).pop(o.officerName),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (picked != null && picked.isNotEmpty && mounted) {
        await AppPreferences.setDefaultAssignee(widget.db, picked);
        await widget.db.setSyncMeta(SupabaseSyncService.metaFilterByOfficer, 'true');
        setState(() {
          _assigneeCtrl.text = picked;
          _supabaseFilterByOfficer = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ตั้งชื่อผู้ส่งหมายเป็น "$picked" และเปิดกรองเฉพาะงานของฉันแล้ว')),
        );
      }
    } finally {
      if (mounted) setState(() => _testingConnection = false);
    }
  }

  Future<void> _pullSupabaseMissionQueue() async {
    await _saveSettings(showToast: false);
    setState(() => _supabaseSyncing = true);
    try {
      final officerFilter = _supabaseFilterByOfficer ? _assigneeCtrl.text.trim() : '';
      final res = await _buildSupabaseService().syncAndBuildPendingMission(
        officerFilter: officerFilter,
      );
      await _loadState();
      if (!mounted) return;
      if (res.sync.offline) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ขณะนี้ออฟไลน์ — ดึงจากหมุดรอเยี่ยมในเครื่องแทน')),
        );
      } else if (res.sync.errors.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ซิงก์ผิดพลาด: ${res.sync.errors.first}')),
        );
      }
      if (res.stops.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ไม่พบรายการ "รอส่งหมาย" ที่มีพิกัดสำหรับเริ่มภารกิจ')),
        );
        return;
      }
      if (widget.onLaunchMissionStops != null) {
        Navigator.of(context).pop();
        widget.onLaunchMissionStops!(res.stops);
      }
    } finally {
      if (mounted) setState(() => _supabaseSyncing = false);
    }
  }

  SyncService _buildService() {
    final key = _apiKeyCtrl.text.trim();
    return SyncService(
      db: widget.db,
      webAppUrl: _urlCtrl.text.trim(),
      apiKey: key.isEmpty ? null : key,
    );
  }

  Future<void> _runSyncNow() async {
    await _saveSettings(showToast: false);
    setState(() => _syncing = true);
    try {
      final summary = await _buildService().syncAll(enablePhotoSync: _enablePhotoSync);
      for (final c in summary.conflicts) {
        _conflicts[c.pinId] = c;
      }
      await _loadState();
      if (!mounted) return;
      final text = summary.offline
          ? 'ขณะนี้ออฟไลน์ ข้อมูลจะเก็บไว้ในคิวรอซิงก์'
          : summary.errors.isNotEmpty
              ? 'ซิงก์ผิดพลาด: ${summary.errors.first}'
              : 'ซิงก์เสร็จสิ้น: ส่ง ${summary.pushedCount}, รับ ${summary.pulledCount}, '
                  'ขัดแย้ง ${summary.conflicts.length}, อัปโหลดรูป ${summary.photosUploaded}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _resolvePin(HousePin pin, {required bool keepServer}) async {
    setState(() => _syncing = true);
    try {
      final conflict = _conflicts[pin.id];
      if (keepServer && conflict == null) {
        await (widget.db.update(widget.db.housePins)..where((t) => t.id.equals(pin.id))).write(
          const HousePinsCompanion(syncStatus: Value('SYNCED')),
        );
      } else {
        await _buildService().resolveConflict(
          pin.id,
          keepServer: keepServer,
          serverRecord: conflict?.serverRecord,
        );
      }
      _conflicts.remove(pin.id);
      await _loadState();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(keepServer ? 'ใช้ข้อมูลจากเซิร์ฟเวอร์แล้ว' : 'บังคับอัปเดตด้วยข้อมูลในเครื่องแล้ว')),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _backupDatabase() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dbFile = File(p.join(docs.path, 'osm_pinmap.sqlite'));
      if (!await dbFile.exists()) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('ไม่พบไฟล์ฐานข้อมูลสำหรับสำรอง')),
          );
        }
        return;
      }
      final now = DateTime.now();
      final stamp = '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      final tmp = await getTemporaryDirectory();
      final outFile = File(p.join(tmp.path, 'mymap_backup_$stamp.sqlite'));
      await dbFile.copy(outFile.path);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(outFile.path)],
          text: 'สำรองฐานข้อมูล MyMap ($stamp)',
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('สำรองข้อมูลไม่สำเร็จ: $e')));
      }
    }
  }

  Future<void> _clearTempCache() async {
    try {
      final tmp = await getTemporaryDirectory();
      if (await tmp.exists()) {
        await for (final entity in tmp.list()) {
          final name = p.basename(entity.path).toLowerCase();
          if (name.startsWith('mymap_') || name.endsWith('.kml') || name.endsWith('.csv') || name.endsWith('.geojson') || name == 'shared_imports') {
            try {
              await entity.delete(recursive: true);
            } catch (_) {}
          }
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ล้างไฟล์แคชชั่วคราวเรียบร้อยแล้ว')),
        );
      }
    } catch (_) {}
  }

  String _fmtBytes(int bytes) {
    if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('ตั้งค่าแอป MyMap')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(14),
              children: [
                // 0. Primary Sync Backend Selector + Court Pin Map Shared Supabase Bridge
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('ระบบซิงก์หลัก (ปุ่มซิงก์ด่วนบนแผนที่)',
                            style: Theme.of(context).textTheme.titleSmall),
                        const SizedBox(height: 8),
                        SegmentedButton<String>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: 'supabase',
                              icon: Icon(Icons.cloud_sync, size: 17),
                              label: Text('Court Pin Map'),
                            ),
                            ButtonSegment(
                              value: 'sheets',
                              icon: Icon(Icons.table_chart_outlined, size: 17),
                              label: Text('Google Sheets'),
                            ),
                          ],
                          selected: {_primaryBackend},
                          onSelectionChanged: (sel) async {
                            setState(() => _primaryBackend = sel.first);
                            await widget.db.setSyncMeta(
                              SupabaseSyncService.metaPrimaryBackend,
                              _primaryBackend,
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Card(
                  color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.25),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.cloud_sync, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'เชื่อมโยง Court Pin Map (Supabase)',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'ซิงก์หมายรอส่งและผลปิดหมายร่วมกับเว็บ Court Pin Map อัตโนมัติ (ล่าสุด: $_lastSupabaseSync)',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _supabaseUrlCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Supabase Project URL',
                            hintText: 'https://xxxx.supabase.co',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _supabaseKeyCtrl,
                          obscureText: _obscureSupabaseKey,
                          decoration: InputDecoration(
                            labelText: 'Supabase Publishable Key (anon)',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            suffixIcon: IconButton(
                              icon: Icon(_obscureSupabaseKey ? Icons.visibility_off : Icons.visibility, size: 18),
                              onPressed: () => setState(() => _obscureSupabaseKey = !_obscureSupabaseKey),
                            ),
                          ),
                        ),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          value: _supabaseFilterByOfficer,
                          onChanged: (v) async {
                            final next = v ?? false;
                            setState(() => _supabaseFilterByOfficer = next);
                            await widget.db.setSyncMeta(
                              SupabaseSyncService.metaFilterByOfficer,
                              next ? 'true' : 'false',
                            );
                          },
                          title: Text(
                            _assigneeCtrl.text.trim().isNotEmpty
                                ? 'ซิงก์เฉพาะหมายของ "${_assigneeCtrl.text.trim()}"'
                                : 'ดึงเฉพาะหมายของเจ้าหน้าที่ตามชื่อที่ตั้งไว้',
                          ),
                          secondary: OutlinedButton.icon(
                            onPressed: _testingConnection ? null : _pickOfficerFromSupabase,
                            icon: const Icon(Icons.badge_outlined, size: 16),
                            label: const Text('เลือกชื่อ', style: TextStyle(fontSize: 12)),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            ),
                          ),
                        ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed: _supabaseSyncing ? null : _runSupabaseSyncNow,
                              icon: _supabaseSyncing
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.sync, size: 18),
                              label: const Text('ซิงก์กับ Court Pin Map'),
                            ),
                            if (widget.onLaunchMissionStops != null)
                              FilledButton.tonalIcon(
                                onPressed: _supabaseSyncing ? null : _pullSupabaseMissionQueue,
                                icon: const Icon(Icons.play_arrow, size: 18),
                                label: const Text('ดึงหมายรอส่ง → ภารกิจ'),
                              ),
                            OutlinedButton.icon(
                              onPressed: _testingConnection ? null : _testSupabaseConnection,
                              icon: const Icon(Icons.check_circle_outline, size: 18),
                              label: const Text('ทดสอบ Supabase'),
                            ),
                            OutlinedButton(
                              onPressed: _supabaseSyncing ? null : () => _saveSettings(),
                              child: const Text('บันทึก'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _supabaseSyncing
                                  ? null
                                  : () async {
                                      final ctrl = TextEditingController();
                                      final raw = await showDialog<String>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          title: const Text('วางลิงก์ตั้งค่าด่วน'),
                                          content: TextField(
                                            controller: ctrl,
                                            autofocus: true,
                                            maxLines: 3,
                                            decoration: const InputDecoration(
                                              hintText: 'mymap://setup?url=...&key=...&officer=...',
                                              border: OutlineInputBorder(),
                                              isDense: true,
                                            ),
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () => Navigator.pop(ctx),
                                              child: const Text('ยกเลิก'),
                                            ),
                                            FilledButton(
                                              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
                                              child: const Text('ตั้งค่าทันที'),
                                            ),
                                          ],
                                        ),
                                      );
                                      ctrl.dispose();
                                      if (raw == null || raw.isEmpty) return;
                                      final parsed = ShareIntentService.parseSetupUri(raw);
                                      if (parsed == null) {
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            const SnackBar(
                                              content: Text('ลิงก์ไม่ถูกต้อง (ต้องขึ้นต้นด้วย mymap://setup?)'),
                                            ),
                                          );
                                        }
                                        return;
                                      }
                                      if (parsed.setupUrl != null) {
                                        _supabaseUrlCtrl.text = parsed.setupUrl!;
                                      }
                                      if (parsed.setupKey != null) {
                                        _supabaseKeyCtrl.text = parsed.setupKey!;
                                        _primaryBackend = 'supabase';
                                      }
                                      if (parsed.setupOfficer != null) {
                                        _assigneeCtrl.text = parsed.setupOfficer!;
                                        _filterSupabaseByOfficer = true;
                                        await AppPreferences.setDefaultAssignee(
                                          widget.db,
                                          parsed.setupOfficer!,
                                        );
                                      }
                                      setState(() {});
                                      await _saveSettings();
                                    },
                              icon: const Icon(Icons.qr_code_scanner, size: 18),
                              label: const Text('วางลิงก์ตั้งค่าด่วน'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('การเชื่อมต่อ & API Key', style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _urlCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Google Apps Script Web App URL',
                            hintText: 'https://script.google.com/macros/s/.../exec',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _apiKeyCtrl,
                          obscureText: _obscureSyncKey,
                          decoration: InputDecoration(
                            labelText: 'SYNC_API_KEY',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            suffixIcon: IconButton(
                              icon: Icon(_obscureSyncKey ? Icons.visibility_off : Icons.visibility, size: 18),
                              onPressed: () => setState(() => _obscureSyncKey = !_obscureSyncKey),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _longdoKeyCtrl,
                          obscureText: _obscureLongdoKey,
                          decoration: InputDecoration(
                            labelText: 'Longdo Map API Key (ค้นหาออนไลน์)',
                            hintText: 'วาง API Key จาก map.longdo.com',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            suffixIcon: IconButton(
                              icon: Icon(_obscureLongdoKey ? Icons.visibility_off : Icons.visibility, size: 18),
                              onPressed: () => setState(() => _obscureLongdoKey = !_obscureLongdoKey),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('เปิดซิงก์รูปภาพ (Opt-in)'),
                          subtitle: const Text('ปิดไว้เป็นค่าเริ่มต้นเพื่อประหยัด RAM และเน็ต'),
                          value: _enablePhotoSync,
                          onChanged: (v) => setState(() => _enablePhotoSync = v),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed: _syncing ? null : _runSyncNow,
                              icon: _syncing
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.sync, size: 18),
                              label: const Text('ซิงก์ทันที'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _testingConnection ? null : _testConnections,
                              icon: _testingConnection
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.wifi_tethering, size: 18),
                              label: const Text('ทดสอบเชื่อมต่อ'),
                            ),
                            OutlinedButton(
                              onPressed: _syncing ? null : () => _saveSettings(),
                              child: const Text('บันทึก'),
                            ),
                            TextButton(
                              onPressed: _syncing ? null : _resetDefaults,
                              child: const Text('คืนค่าเริ่มต้น'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // 2. Navigation & Field Work Preferences
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('การนำทางและงานภาคสนาม', style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 10),
                        Text('ธีมแอป (โหมดกลางวัน / กลางคืน)', style: Theme.of(context).textTheme.labelLarge),
                        const SizedBox(height: 6),
                        ValueListenableBuilder<ThemeMode>(
                          valueListenable: AppPreferences.themeModeNotifier,
                          builder: (context, mode, _) => SegmentedButton<ThemeMode>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(
                                value: ThemeMode.system,
                                icon: Icon(Icons.brightness_auto_outlined, size: 17),
                                label: Text('ตามระบบ'),
                              ),
                              ButtonSegment(
                                value: ThemeMode.light,
                                icon: Icon(Icons.light_mode_outlined, size: 17),
                                label: Text('สว่าง'),
                              ),
                              ButtonSegment(
                                value: ThemeMode.dark,
                                icon: Icon(Icons.dark_mode_outlined, size: 17),
                                label: Text('มืด'),
                              ),
                            ],
                            selected: {mode},
                            onSelectionChanged: (sel) => AppPreferences.setThemeMode(widget.db, sel.first),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text('ขนาดตัวอักษรในแอป (ช่วยให้อ่านง่ายบนรถ)', style: Theme.of(context).textTheme.labelLarge),
                        const SizedBox(height: 6),
                        ValueListenableBuilder<double>(
                          valueListenable: AppPreferences.textScaleNotifier,
                          builder: (context, scale, _) {
                            final current = scale >= 1.25
                                ? 1.30
                                : (scale >= 1.10 ? 1.15 : 1.0);
                            return SegmentedButton<double>(
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(value: 1.0, label: Text('ปกติ')),
                                ButtonSegment(value: 1.15, label: Text('ใหญ่')),
                                ButtonSegment(value: 1.30, label: Text('ใหญ่มาก')),
                              ],
                              selected: {current},
                              onSelectionChanged: (sel) =>
                                  AppPreferences.setTextScale(widget.db, sel.first),
                            );
                          },
                        ),
                        const Divider(height: 20),
                        TextField(
                          controller: _assigneeCtrl,
                          decoration: InputDecoration(
                            labelText: 'ชื่อผู้รับผิดชอบเริ่มต้น (ทีม / เจ้าหน้าที่)',
                            hintText: 'เช่น ทีม A, จนท.สมชาย',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            suffixIcon: IconButton(
                              tooltip: 'บันทึกชื่อผู้รับผิดชอบ',
                              icon: const Icon(Icons.check, color: Colors.teal),
                              onPressed: () async {
                                await AppPreferences.setDefaultAssignee(widget.db, _assigneeCtrl.text);
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('บันทึกชื่อผู้รับผิดชอบเริ่มต้นแล้ว')),
                                  );
                                }
                              },
                            ),
                          ),
                          onSubmitted: (v) => AppPreferences.setDefaultAssignee(widget.db, v),
                        ),
                        const SizedBox(height: 6),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('ประทับลายน้ำบนภาพถ่าย (วัน-พิกัด-บ้านเลขที่)'),
                          subtitle: const Text('ใส่เฉพาะวันที่ พิกัด และบ้านเลขที่ (ไม่ใส่เวลา)'),
                          value: _photoWatermark,
                          onChanged: (v) async {
                            await AppPreferences.setPhotoWatermarkEnabled(widget.db, v);
                            setState(() => _photoWatermark = v);
                          },
                        ),
                        const Divider(height: 16),
                        Text('จุดฐาน / สำนักงาน (สำหรับคำสั่ง "กลับศาล / กลับสำนักงาน")',
                            style: Theme.of(context).textTheme.labelLarge),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _homeBaseCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'ชื่อสำนักงาน / ศาล',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                onSubmitted: (v) => AppPreferences.setHomeBase(
                                  widget.db,
                                  name: v,
                                  lat: AppPreferences.homeBaseLat,
                                  lng: AppPreferences.homeBaseLng,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: () async {
                                try {
                                  final pos = await Geolocator.getCurrentPosition(
                                    locationSettings: const LocationSettings(
                                      accuracy: LocationAccuracy.high,
                                      timeLimit: Duration(seconds: 8),
                                    ),
                                  );
                                  await AppPreferences.setHomeBase(
                                    widget.db,
                                    name: _homeBaseCtrl.text,
                                    lat: pos.latitude,
                                    lng: pos.longitude,
                                  );
                                  if (mounted) {
                                    setState(() {});
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'ตั้งฐาน "${AppPreferences.homeBaseName}" เป็นพิกัดปัจจุบันแล้ว',
                                        ),
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('จับพิกัด GPS ไม่สำเร็จ: $e')),
                                    );
                                  }
                                }
                              },
                              icon: const Icon(Icons.my_location, size: 17),
                              label: const Text('ตั้งจาก GPS', style: TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'พิกัดปัจจุบันของฐาน: ${AppPreferences.homeBaseLat.toStringAsFixed(5)}, ${AppPreferences.homeBaseLng.toStringAsFixed(5)}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const Divider(height: 16),
                        Text('ระยะเรดาร์เตือนหมุด "รอเยี่ยม"', style: Theme.of(context).textTheme.labelLarge),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final entry in const [
                              (0.0, 'ปิด'),
                              (150.0, '150 ม.'),
                              (300.0, '300 ม.'),
                              (500.0, '500 ม.'),
                            ])
                              ChoiceChip(
                                label: Text(entry.$2),
                                visualDensity: VisualDensity.compact,
                                selected: _proximityMeters == entry.$1,
                                onSelected: (_) async {
                                  await AppPreferences.setProximityAlertMeters(widget.db, entry.$1);
                                  setState(() => _proximityMeters = entry.$1);
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: Text('ความเร็วเสียงนำทางภาษาไทย', style: Theme.of(context).textTheme.labelLarge),
                            ),
                            TextButton.icon(
                              onPressed: () => _voiceService.speakConfirmation('ทดสอบเสียงนำทางภาษาไทย แอป มายแมพ'),
                              icon: const Icon(Icons.volume_up_outlined, size: 18),
                              label: const Text('ทดสอบเสียง'),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final entry in const [
                              (0.42, 'ช้า'),
                              (0.52, 'ปกติ'),
                              (0.62, 'เร็ว'),
                            ])
                              ChoiceChip(
                                label: Text(entry.$2),
                                visualDensity: VisualDensity.compact,
                                selected: (_ttsRate - entry.$1).abs() < 0.02,
                                onSelected: (_) async {
                                  await AppPreferences.setTtsSpeechRate(widget.db, entry.$1);
                                  setState(() => _ttsRate = entry.$1);
                                },
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // 3. Sync Queue & Conflicts
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('สถานะคิวซิงก์และ Conflict', style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 8),
                        Text('หมุดรอส่ง (PENDING): $_pendingCount รายการ'),
                        Text('หมุดขัดแย้ง (CONFLICT): ${_conflictedPins.length} รายการ'),
                        Text('ดึงข้อมูลล่าสุด: $_lastPull', style: Theme.of(context).textTheme.bodySmall),
                        if (_conflictedPins.isNotEmpty) ...[
                          const Divider(height: 20),
                          ..._conflictedPins.map((pin) {
                            final server = _conflicts[pin.id]?.serverRecord;
                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.errorContainer.withValues(alpha: 0.25),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'บ้านเลขที่ ${pin.houseNo}${pin.moo.isNotEmpty ? ' ม.${pin.moo}' : ''} (v${pin.version})',
                                    style: Theme.of(context).textTheme.titleSmall,
                                  ),
                                  Text('ในเครื่อง: ${pin.visitStatus} · ${pin.note}'),
                                  if (server != null)
                                    Text(
                                      'เซิร์ฟเวอร์ (v${server['version']}): ${server['visit_status']} · ${server['note'] ?? ''}',
                                      style: Theme.of(context).textTheme.bodySmall,
                                    ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      OutlinedButton(
                                        onPressed: _syncing ? null : () => _resolvePin(pin, keepServer: true),
                                        child: const Text('ใช้ข้อมูลเซิร์ฟเวอร์'),
                                      ),
                                      FilledButton(
                                        onPressed: _syncing ? null : () => _resolvePin(pin, keepServer: false),
                                        child: const Text('บังคับทับด้วยเครื่องนี้'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          }),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // 4. Storage & Maintenance
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('พื้นที่จัดเก็บและสำรองข้อมูล', style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 8),
                        Text(
                          'ฐานข้อมูลหมุด/พิกัด: ${_fmtBytes(_dbBytes)} · แพ็คแผนที่: ${_fmtBytes(_packsBytes)} · รูปหน้าบ้าน: ${_fmtBytes(_photosBytes)}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed: () async {
                                try {
                                  final summary = await FullBackupService(widget.db).exportBackupZip();
                                  if (summary.file != null) {
                                    await SharePlus.instance.share(
                                      ShareParams(
                                        files: [XFile(summary.file!.path)],
                                        text:
                                            'ไฟล์สำรอง MyMap (${summary.pinCount} หมุด, ${summary.photoCount} รูป)',
                                      ),
                                    );
                                  }
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'สร้างไฟล์สำรองสำเร็จ (${summary.pinCount} หมุด, ${summary.photoCount} รูป)',
                                        ),
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('สำรองข้อมูลไม่สำเร็จ: $e')),
                                    );
                                  }
                                }
                              },
                              icon: const Icon(Icons.archive_outlined, size: 18),
                              label: const Text('สำรองทั้งเครื่อง (.zip รวมรูป)'),
                            ),
                            FilledButton.tonalIcon(
                              onPressed: () async {
                                try {
                                  final picked = await FilePicker.pickFile(
                                    type: FileType.custom,
                                    allowedExtensions: const ['zip'],
                                  );
                                  final path = picked?.path;
                                  if (path == null || path.isEmpty) return;
                                  final summary = await FullBackupService(widget.db)
                                      .restoreBackupZip(File(path));
                                  await _loadState();
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'กู้คืนสำเร็จ: ${summary.pinCount} หมุด, ${summary.photoCount} รูป, ${summary.visitCount} บันทึกเยี่ยม',
                                        ),
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('กู้คืนข้อมูลไม่สำเร็จ: $e')),
                                    );
                                  }
                                }
                              },
                              icon: const Icon(Icons.restore_outlined, size: 18),
                              label: const Text('กู้คืนจากไฟล์ (.zip)'),
                            ),
                            FilledButton.tonalIcon(
                              onPressed: _backupDatabase,
                              icon: const Icon(Icons.backup_outlined, size: 18),
                              label: const Text('สำรองฐานข้อมูล (.sqlite)'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                await SearchHistoryService(widget.db).clear();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('ล้างประวัติการค้นหาทั้งหมดแล้ว')),
                                  );
                                }
                              },
                              icon: const Icon(Icons.history, size: 18),
                              label: const Text('ล้างประวัติค้นหา'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _clearTempCache,
                              icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                              label: const Text('ล้างแคชชั่วคราว'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
