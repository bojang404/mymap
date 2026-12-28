import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/map/map_pack_manager.dart';
import '../../core/map/place_landmark_seeder.dart';

/// UI for managing the core Khon Kaen 8-district map pack and optional add-on
/// packs (Khon Kaen province + 6 regions of Thailand), supporting both in-app
/// streaming downloads (with SHA-256 verification) and offline `.mbtiles` import.
class MapPacksScreen extends StatefulWidget {
  const MapPacksScreen({super.key, required this.manager});

  final MapPackManager manager;

  @override
  State<MapPacksScreen> createState() => _MapPacksScreenState();
}

class _MapPacksScreenState extends State<MapPacksScreen> {
  List<MapPackStatus> _statuses = const [];
  Map<String, RemotePackMeta> _remoteManifest = const {};
  String _baseUrl = '';
  bool _highRamMode = false;
  Map<String, ({bool installed, int sizeBytes})> _roadPackStatuses = const {};
  List<ProvinceRoadPackSpec> _provinceRoadSpecs = const [];
  Map<String, ({bool installed, int sizeBytes})> _provinceRoadStatuses = const {};
  String _provinceRegionFilter = 'all';
  String _packCategoryFilter = 'all'; // 'all', 'maps', 'roads', 'pois', 'extra'
  final TextEditingController _provinceSearchCtrl = TextEditingController();
  Map<String, ({bool installed, int sizeBytes})> _boundaryPackStatuses = const {};
  Map<String, ({bool installed, int sizeBytes})> _poiPackStatuses = const {};
  bool _offlineSatInstalled = false;
  int _offlineSatBytes = 0;
  bool _offlineSatHdInstalled = false;
  int _offlineSatHdBytes = 0;
  bool _loading = true;
  bool _updatingCorePois = false;
  String? _coreOtaUpdatedAt;
  CoreLandmarksVersionInfo? _coreVersionInfo;
  bool _changed = false;

  String? _downloadingPackId;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    _provinceSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _reload({bool fetchManifest = true}) async {
    setState(() => _loading = true);
    try {
      final list = await widget.manager.listPackStatuses();
      final url = await widget.manager.getPacksBaseUrl();
      final highRam = await widget.manager.loadHighRamMode();
      final roadStatuses = await widget.manager.getAllRoadGraphPackStatuses();
      final provSpecs = await widget.manager.loadProvinceRoadCatalog();
      final provStatuses = await widget.manager.getAllProvinceRoadStatuses();
      final boundaryStatuses = await widget.manager.getAllBoundaryPackStatuses();
      final poiStatuses = await widget.manager.getAllPoiPackStatuses();
      final offlineSatStatus = await widget.manager.getOfflineSatelliteStatus();
      final offlineSatHdStatus = await widget.manager.getOfflineSatelliteHdStatus();
      final otaAt = await widget.manager.getCoreLandmarksOtaUpdatedAt();
      Map<String, RemotePackMeta> remote = _remoteManifest;
      CoreLandmarksVersionInfo? coreVer = _coreVersionInfo;
      if (fetchManifest) {
        try {
          coreVer = await widget.manager.checkCoreLandmarksUpdate();
        } catch (_) {}
      }
      if (fetchManifest && url.isNotEmpty) {
        try {
          remote = await widget.manager.fetchRemoteManifest(url);
        } catch (_) {
          // Offline or manifest unavailable — still allow direct file download or local import.
        }
      }
      if (mounted) {
        setState(() {
          _statuses = list;
          _baseUrl = url;
          _highRamMode = highRam;
          _roadPackStatuses = roadStatuses;
          _provinceRoadSpecs = provSpecs;
          _provinceRoadStatuses = provStatuses;
          _boundaryPackStatuses = boundaryStatuses;
          _poiPackStatuses = poiStatuses;
          _offlineSatInstalled = offlineSatStatus.installed;
          _offlineSatBytes = offlineSatStatus.sizeBytes;
          _offlineSatHdInstalled = offlineSatHdStatus.installed;
          _offlineSatHdBytes = offlineSatHdStatus.sizeBytes;
          _coreOtaUpdatedAt = otaAt;
          _coreVersionInfo = coreVer;
          _remoteManifest = remote;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _configureBaseUrl() async {
    final ctrl = TextEditingController(text: _baseUrl);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ตั้งค่าลิงก์ดาวน์โหลดแพ็คแผนที่'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'วาง Base URL ของ GitHub Releases หรือ Cloudflare R2 ที่อัปโหลดไฟล์ .mbtiles และ manifest.json ไว้',
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              decoration: const InputDecoration(
                labelText: 'Map Packs Base URL',
                hintText: 'https://github.com/user/repo/releases/download/maps-v1',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ยกเลิก')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('บันทึก')),
        ],
      ),
    );
    ctrl.dispose();
    if (saved == null) return;
    await widget.manager.setPacksBaseUrl(saved);
    await _reload(fetchManifest: true);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            saved.isEmpty
                ? 'ล้างลิงก์ดาวน์โหลดแล้ว'
                : 'บันทึกลิงก์แล้ว (พบข้อมูลแพ็ค ${_remoteManifest.length} รายการ)',
          ),
        ),
      );
    }
  }

  Future<void> _downloadPack(MapPackStatus status) async {
    if (_baseUrl.isEmpty) {
      await _configureBaseUrl();
      if (_baseUrl.isEmpty) return;
    }
    if (_downloadingPackId != null) return;

    final token = CancelToken();
    final meta = _remoteManifest[status.spec.id];
    setState(() {
      _downloadingPackId = status.spec.id;
      _receivedBytes = 0;
      _totalBytes = meta?.sizeBytes ?? 0;
      _cancelToken = token;
    });

    try {
      await widget.manager.downloadPack(
        status.spec.id,
        baseUrl: _baseUrl,
        expectedSha256: meta?.sha256,
        cancelToken: token,
        activate: true,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = received;
            if (total > 0) _totalBytes = total;
          });
        },
      );
      _changed = true;
      await _reload(fetchManifest: false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ดาวน์โหลดและเปิดใช้งาน "${status.spec.nameTh}" แล้ว')),
        );
      }
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('ยกเลิกการดาวน์โหลดแล้ว')),
          );
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ดาวน์โหลดไม่สำเร็จ: ${e.message ?? e.type.name}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ดาวน์โหลดไม่สำเร็จ: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _downloadingPackId = null;
          _cancelToken = null;
        });
      }
    }
  }

  Future<void> _importPack(MapPackStatus status) async {
    final picked = await FilePicker.pickFile(type: FileType.any);
    final path = picked?.path;
    if (path == null) return;
    if (!path.toLowerCase().endsWith('.mbtiles')) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('กรุณาเลือกไฟล์นามสกุล .mbtiles')),
        );
      }
      return;
    }

    await widget.manager.importPackFile(status.spec.id, File(path), activate: true);
    _changed = true;
    await _reload(fetchManifest: false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('ติดตั้งและเปิดใช้งาน "${status.spec.nameTh}" แล้ว')),
      );
    }
  }

  Future<void> _activatePack(MapPackStatus status) async {
    await widget.manager.activatePack(status.spec.id);
    _changed = true;
    await _reload(fetchManifest: false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('สลับแผนที่เป็น "${status.spec.nameTh}" แล้ว')),
      );
    }
  }

  Future<void> _downloadCustomAddon({
    required String packId,
    required String successMessage,
    required Future<void> Function(
      String baseUrl,
      void Function(int received, int total) onProgress,
      CancelToken token,
    ) action,
  }) async {
    if (_baseUrl.isEmpty) {
      await _configureBaseUrl();
      if (_baseUrl.isEmpty) return;
    }
    if (_downloadingPackId != null) return;
    final token = CancelToken();
    setState(() {
      _downloadingPackId = packId;
      _receivedBytes = 0;
      _totalBytes = 0;
      _cancelToken = token;
    });
    try {
      await action(
        _baseUrl,
        (r, t) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = r;
            if (t > 0) _totalBytes = t;
          });
        },
        token,
      );
      _changed = true;
      await _reload(fetchManifest: false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(successMessage)));
      }
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('ยกเลิกการดาวน์โหลดแล้ว')),
          );
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ดาวน์โหลดไม่สำเร็จ: ${e.message ?? e.type.name}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ดาวน์โหลดไม่สำเร็จ: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _downloadingPackId = null;
          _cancelToken = null;
        });
      }
    }
  }

  Future<void> _deletePack(MapPackStatus status) async {
    await widget.manager.deletePack(status.spec.id);
    _changed = true;
    await _reload(fetchManifest: false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('ลบไฟล์แพ็ค "${status.spec.nameTh}" แล้ว')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final core = _statuses.where((s) => s.spec.tier == MapPackTier.core).toList();
    final province = _statuses.where((s) => s.spec.tier == MapPackTier.addonProvince).toList();
    final regions = _statuses.where((s) => s.spec.tier == MapPackTier.addonRegion).toList();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('จัดการแพ็คแผนที่ออฟไลน์'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(_changed),
          ),
          actions: [
            IconButton(
              tooltip: 'ตั้งค่าลิงก์ดาวน์โหลด (GitHub / R2)',
              onPressed: _downloadingPackId == null ? _configureBaseUrl : null,
              icon: const Icon(Icons.cloud_download_outlined),
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  Card(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    child: ListTile(
                      dense: true,
                      leading: const Icon(Icons.link),
                      title: Text(
                        _baseUrl.isEmpty
                            ? 'ยังไม่ได้ตั้งค่าลิงก์ดาวน์โหลดออนไลน์'
                            : 'แหล่งดาวน์โหลดออนไลน์พร้อมใช้งาน',
                      ),
                      subtitle: Text(
                        _baseUrl.isEmpty
                            ? 'แตะเพื่อใส่ลิงก์ GitHub Releases / Cloudflare R2 (หรือนำเข้าไฟล์ .mbtiles จากเครื่องได้ทันที)'
                            : _baseUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: TextButton(
                        onPressed: _downloadingPackId == null ? _configureBaseUrl : null,
                        child: const Text('ตั้งค่า'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _buildStorageSummaryCard(context),
                  const SizedBox(height: 8),
                  _buildCategoryFilterBar(context),
                  const SizedBox(height: 8),
                  if (_packCategoryFilter == 'all' || _packCategoryFilter == 'extra') ...[
                  _sectionHeader(context, 'แพ็คเสริมสำหรับเครื่องสเปกสูง (RAM 6 GB+)'),
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: SwitchListTile(
                      title: const Text('โหมดเครื่องสเปกสูง (High-RAM Mode)'),
                      subtitle: const Text('เพิ่มซูมสูงสุด 19.0 · แสดงสูงสุด 1,500 หมุด/จอ · ค้นหา 40 รายการ'),
                      value: _highRamMode,
                      onChanged: (v) async {
                        await widget.manager.setHighRamMode(v);
                        _changed = true;
                        setState(() => _highRamMode = v);
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  ],
                  if (_packCategoryFilter == 'all' || _packCategoryFilter == 'roads') ...[
                  _sectionHeader(context, 'กราฟถนนนำทางออฟไลน์ (จ.ขอนแก่น / 6 ภาค / 77 จังหวัด)'),
                  ...MapPackManager.roadGraphPackCatalog.map((spec) {
                    final st = _roadPackStatuses[spec.id] ?? (installed: false, sizeBytes: 0);
                    return _buildAddonCard(
                      packId: '__${spec.id}__',
                      manifestId: spec.id,
                      title: spec.titleTh,
                      description: spec.descriptionTh,
                      installed: st.installed,
                      sizeBytes: st.sizeBytes,
                      installedSuffix: spec.installedSuffix,
                      downloadLabel: 'ดาวน์โหลดกราฟถนน',
                      onDownload: () => _downloadCustomAddon(
                        packId: '__${spec.id}__',
                        successMessage: 'ดาวน์โหลด ${spec.titleTh} แล้ว',
                        action: (url, onProg, token) => widget.manager.downloadRoadGraphPack(
                          spec,
                          baseUrl: url,
                          onProgress: onProg,
                          cancelToken: token,
                        ),
                      ),
                      onDelete: () async {
                        await widget.manager.deleteRoadGraphPack(spec);
                        _changed = true;
                        await _reload(fetchManifest: false);
                      },
                    );
                  }),
                  if (_provinceRoadSpecs.isNotEmpty) _buildProvinceRoadSelectorCard(context),
                  const SizedBox(height: 8),
                  ],
                  if (_packCategoryFilter == 'all' || _packCategoryFilter == 'extra') ...[
                  _sectionHeader(context, 'เส้นแบ่งเขตอำเภอ/ตำบล (จ.ขอนแก่น / 6 ภาคของไทย)'),
                  ...MapPackManager.boundaryPackCatalog.map((spec) {
                    final st = _boundaryPackStatuses[spec.id] ?? (installed: false, sizeBytes: 0);
                    return _buildAddonCard(
                      packId: '__${spec.id}__',
                      title: spec.titleTh,
                      description: spec.descriptionTh,
                      installed: st.installed,
                      sizeBytes: st.sizeBytes,
                      installedSuffix: 'แสดงเส้นแบ่งเขตอำเภอ-ตำบลบนแผนที่แล้ว',
                      downloadLabel: 'ดาวน์โหลดเส้นแบ่งเขต',
                      onDownload: () => _downloadCustomAddon(
                        packId: '__${spec.id}__',
                        successMessage: 'ติดตั้ง ${spec.titleTh} แล้ว',
                        action: (url, onProg, token) => widget.manager.downloadBoundaryPack(
                          spec,
                          baseUrl: url,
                          onProgress: onProg,
                          cancelToken: token,
                        ),
                      ),
                      onDelete: () async {
                        await widget.manager.deleteBoundaryPack(spec);
                        _changed = true;
                        await _reload(fetchManifest: false);
                      },
                    );
                  }),
                  const SizedBox(height: 8),
                  _sectionHeader(context, 'ภาพถ่ายดาวเทียมออฟไลน์'),
                  _buildAddonCard(
                    packId: '__kk_8districts_sat__',
                    manifestId: 'kk_8districts_sat',
                    title: 'ภาพถ่ายดาวเทียมออฟไลน์ 8 อำเภอหลัก จ.ขอนแก่น',
                    description: 'ภาพออฟไลน์ z10–z15 สำหรับดูยามไม่มีเน็ต · เมื่อมีอินเทอร์เน็ตแอปจะใช้ภาพดาวเทียมออนไลน์ซูมสูงสุด z19 ให้อัตโนมัติ',
                    installed: _offlineSatInstalled,
                    sizeBytes: _offlineSatBytes,
                    installedSuffix: 'เปิดโหมดดาวเทียมบนแผนที่เพื่อดูภาพออฟไลน์ได้ทันที',
                    downloadLabel: 'ดาวน์โหลดดาวเทียมออฟไลน์',
                    onDownload: () => _downloadCustomAddon(
                      packId: '__kk_8districts_sat__',
                      successMessage: 'ดาวน์โหลดภาพถ่ายดาวเทียมออฟไลน์ 8 อำเภอหลัก แล้ว',
                      action: (url, onProg, token) => widget.manager.downloadOfflineSatellitePack(
                        baseUrl: url,
                        onProgress: onProg,
                        cancelToken: token,
                      ),
                    ),
                    onDelete: () async {
                      await widget.manager.deleteOfflineSatellitePack();
                      _changed = true;
                      await _reload(fetchManifest: false);
                    },
                  ),
                  _buildAddonCard(
                    packId: '__kk_8districts_sat_hd__',
                    manifestId: 'kk_8districts_sat_hd',
                    title: 'ดาวเทียม HD หมู่บ้าน 8 อำเภอ จ.ขอนแก่น (Smart Village z16–z17)',
                    description: 'ภาพดาวเทียมความละเอียดสูงเห็นหลังคาบ้าน รัศมี 600 ม. รอบทุกหมู่บ้านใน 8 อำเภอหลัก (~221 MB · ซ้อนบนแพ็ค z10–z15)',
                    installed: _offlineSatHdInstalled,
                    sizeBytes: _offlineSatHdBytes,
                    installedSuffix: 'พร้อมดูภาพหลังคาบ้านระดับ z16–z17 แบบออฟไลน์แล้ว',
                    downloadLabel: 'ดาวน์โหลดดาวเทียม HD (z16–z17)',
                    onDownload: () => _downloadCustomAddon(
                      packId: '__kk_8districts_sat_hd__',
                      successMessage: 'ดาวน์โหลดดาวเทียม HD หมู่บ้าน 8 อำเภอ (z16–z17) แล้ว',
                      action: (url, onProg, token) => widget.manager.downloadOfflineSatelliteHdPack(
                        baseUrl: url,
                        onProgress: onProg,
                        cancelToken: token,
                      ),
                    ),
                    onDelete: () async {
                      await widget.manager.deleteOfflineSatelliteHdPack();
                      _changed = true;
                      await _reload(fetchManifest: false);
                    },
                  ),
                  const SizedBox(height: 8),
                  ],
                  if (_packCategoryFilter == 'all' || _packCategoryFilter == 'pois') ...[
                  _sectionHeader(context, 'แพ็คจุดพิกัดหมู่บ้าน & สถานที่สำคัญ (รายภาค / ทั้งประเทศ)'),
                  _buildCoreLandmarksOtaCard(context),
                  ...MapPackManager.poiPackCatalog.map((spec) {
                    final st = _poiPackStatuses[spec.id] ?? (installed: false, sizeBytes: 0);
                    return _buildAddonCard(
                      packId: '__${spec.id}__',
                      manifestId: spec.id,
                      title: spec.titleTh,
                      description: spec.descriptionTh,
                      installed: st.installed,
                      sizeBytes: st.sizeBytes,
                      installedSuffix: 'นำเข้า ${spec.pointCountLabel} ลงฐานข้อมูลค้นหาแล้ว',
                      downloadLabel: 'ดาวน์โหลดแพ็คพิกัด',
                      onDownload: () => _downloadCustomAddon(
                        packId: '__${spec.id}__',
                        successMessage: 'ดาวน์โหลดและนำเข้า ${spec.titleTh} เรียบร้อยแล้ว',
                        action: (url, onProg, token) => widget.manager.downloadAndImportPoiPack(
                          spec,
                          baseUrl: url,
                          onProgress: onProg,
                          cancelToken: token,
                        ),
                      ),
                      onDelete: () async {
                        await widget.manager.deletePoiPack(spec);
                        _changed = true;
                        await _reload(fetchManifest: false);
                      },
                    );
                  }),
                  ],
                  if (_packCategoryFilter == 'all' || _packCategoryFilter == 'maps') ...[
                  _sectionHeader(context, 'แพ็คหลัก (Core Pack)'),
                  ...core.map(_buildPackCard),
                  const SizedBox(height: 12),
                  _sectionHeader(context, 'แพ็คเสริม — จังหวัดขอนแก่นทั้งจังหวัด'),
                  ...province.map(_buildPackCard),
                  const SizedBox(height: 12),
                  _sectionHeader(context, 'แพ็คเสริม — แผนที่ประเทศไทยแต่ละภาค'),
                  ...regions.map(_buildPackCard),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Text(title, style: Theme.of(context).textTheme.titleSmall),
    );
  }

  Widget _buildStorageSummaryCard(BuildContext context) {
    var totalBytes = 0;
    var mapCount = 0;
    for (final s in _statuses) {
      if (s.installed) {
        mapCount++;
        totalBytes += s.sizeBytes;
      }
    }
    var roadCount = 0;
    for (final st in _roadPackStatuses.values) {
      if (st.installed) {
        roadCount++;
        totalBytes += st.sizeBytes;
      }
    }
    for (final e in _provinceRoadStatuses.entries) {
      if (e.key == 'TH40') continue; // Already counted in kk_province_roads
      if (e.value.installed) {
        roadCount++;
        totalBytes += e.value.sizeBytes;
      }
    }
    var poiCount = 0;
    for (final st in _poiPackStatuses.values) {
      if (st.installed) {
        poiCount++;
        totalBytes += st.sizeBytes;
      }
    }
    for (final st in _boundaryPackStatuses.values) {
      if (st.installed) totalBytes += st.sizeBytes;
    }
    if (_offlineSatInstalled) totalBytes += _offlineSatBytes;
    if (_offlineSatHdInstalled) totalBytes += _offlineSatHdBytes;

    final totalMb = totalBytes / (1024 * 1024);
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.primaryContainer.withValues(alpha: 0.45),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(Icons.sd_storage_outlined, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'พื้นที่แพ็คออฟไลน์ในเครื่อง: ${totalMb.toStringAsFixed(1)} MB',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'แผนที่ $mapCount แพ็ค · กราฟนำทาง $roadCount แพ็ค · พิกัดเสริม $poiCount แพ็ค',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryFilterBar(BuildContext context) {
    const items = <(String id, String label, IconData icon)>[
      ('all', 'ทั้งหมด', Icons.apps),
      ('maps', 'แผนที่', Icons.map_outlined),
      ('roads', 'นำทาง', Icons.alt_route),
      ('pois', 'พิกัด/หมู่บ้าน', Icons.place_outlined),
      ('extra', 'ดาวเทียม/เขต', Icons.satellite_alt_outlined),
    ];
    return SizedBox(
      height: 38,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: items.map((item) {
          final selected = _packCategoryFilter == item.$1;
          return Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              avatar: Icon(item.$3, size: 16),
              label: Text(item.$2, style: const TextStyle(fontSize: 12.5)),
              selected: selected,
              visualDensity: VisualDensity.compact,
              onSelected: (_) => setState(() => _packCategoryFilter = item.$1),
            ),
          );
        }).toList(growable: false),
      ),
    );
  }

  static const Map<String, String> _regionLabels = {
    'all': 'ทั้งหมด',
    'installed': 'ติดตั้งแล้ว',
    'th_northeast': 'อีสาน',
    'th_north': 'เหนือ',
    'th_central': 'กลาง',
    'th_east': 'ตะวันออก',
    'th_west': 'ตะวันตก',
    'th_south': 'ใต้',
  };

  Widget _buildProvinceRoadSelectorCard(BuildContext context) {
    final installedCount =
        _provinceRoadStatuses.values.where((st) => st.installed).length;
    final query = _provinceSearchCtrl.text.trim().toLowerCase();
    final filtered = _provinceRoadSpecs.where((spec) {
      if (_provinceRegionFilter == 'installed') {
        if (!(_provinceRoadStatuses[spec.pcode]?.installed ?? false)) return false;
      } else if (_provinceRegionFilter != 'all' && spec.region != _provinceRegionFilter) {
        return false;
      }
      if (query.isNotEmpty) {
        return spec.nameTh.toLowerCase().contains(query) ||
            spec.nameEn.toLowerCase().contains(query) ||
            spec.pcode.toLowerCase().contains(query);
      }
      return true;
    }).toList(growable: false);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ExpansionTile(
        leading: const Icon(Icons.alt_route),
        title: const Text('กราฟถนนละเอียดรายจังหวัด (77 จังหวัด)'),
        subtitle: Text(
          'ติดตั้งแล้ว $installedCount / ${_provinceRoadSpecs.length} จังหวัด · ระดับซอย/หมู่บ้าน เลือกโหลดเฉพาะจังหวัดที่วิ่งงาน',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        children: [
          TextField(
            controller: _provinceSearchCtrl,
            decoration: InputDecoration(
              hintText: 'ค้นหาจังหวัด เช่น เชียงใหม่, ชลบุรี, ภูเก็ต...',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: query.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () {
                        _provinceSearchCtrl.clear();
                        setState(() {});
                      },
                    )
                  : null,
              isDense: true,
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: _regionLabels.entries.map((entry) {
                final selected = _provinceRegionFilter == entry.key;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(entry.value, style: const TextStyle(fontSize: 12)),
                    selected: selected,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => _provinceRegionFilter = entry.key),
                  ),
                );
              }).toList(growable: false),
            ),
          ),
          const SizedBox(height: 8),
          if (filtered.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text('ไม่พบจังหวัดที่ตรงกับเงื่อนไข'),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: filtered.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (ctx, i) {
                  final spec = filtered[i];
                  final st = _provinceRoadStatuses[spec.pcode] ??
                      (installed: false, sizeBytes: 0);
                  final packId = '__prov_${spec.pcode}__';
                  final isDownloading = _downloadingPackId == packId;
                  final progress = (_totalBytes > 0)
                      ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0)
                      : null;
                  final displayMb = st.installed && st.sizeBytes > 0
                      ? st.sizeBytes / (1024 * 1024)
                      : spec.sizeMb;
                  final regLabel = _regionLabels[spec.region] ?? spec.region;

                  return ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    title: Text(
                      'จ.${spec.nameTh}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: isDownloading
                        ? Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                LinearProgressIndicator(value: progress),
                                const SizedBox(height: 2),
                                Text(
                                  progress != null
                                      ? 'กำลังดาวน์โหลด ${(progress * 100).toStringAsFixed(0)}%'
                                      : 'กำลังดาวน์โหลด...',
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ],
                            ),
                          )
                        : Text(
                            st.installed
                                ? 'ติดตั้งแล้ว · ${displayMb.toStringAsFixed(1)} MB · ภาค$regLabel'
                                : 'ภาค$regLabel · ~${displayMb.toStringAsFixed(1)} MB',
                            style: TextStyle(
                              fontSize: 12,
                              color: st.installed ? const Color(0xFF1B5E20) : null,
                            ),
                          ),
                    trailing: isDownloading
                        ? IconButton(
                            tooltip: 'ยกเลิก',
                            icon: const Icon(Icons.close, size: 20),
                            onPressed: () => _cancelToken?.cancel(),
                          )
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (st.installed)
                                IconButton(
                                  tooltip: 'ลบ',
                                  icon: const Icon(Icons.delete_outline, size: 20),
                                  onPressed: _downloadingPackId != null
                                      ? null
                                      : () async {
                                          await widget.manager.deleteProvinceRoadPack(spec);
                                          _changed = true;
                                          await _reload(fetchManifest: false);
                                        },
                                ),
                              IconButton(
                                tooltip: st.installed ? 'อัปเดต' : 'ดาวน์โหลด',
                                icon: Icon(
                                  st.installed
                                      ? Icons.refresh
                                      : Icons.download_for_offline_outlined,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                                onPressed: _downloadingPackId != null
                                    ? null
                                    : () => _downloadCustomAddon(
                                          packId: packId,
                                          successMessage:
                                              'ติดตั้งกราฟถนนละเอียด จ.${spec.nameTh} แล้ว',
                                          action: (url, onProg, token) =>
                                              widget.manager.downloadProvinceRoadPack(
                                            spec,
                                            baseUrl: url,
                                            onProgress: onProg,
                                            cancelToken: token,
                                          ),
                                        ),
                              ),
                            ],
                          ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  bool _hasRemoteUpdate(String? manifestId, int installedBytes) {
    if (manifestId == null || installedBytes <= 0) return false;
    final remote = _remoteManifest[manifestId];
    if (remote == null || remote.sizeBytes <= 0) return false;
    return (remote.sizeBytes - installedBytes).abs() > 1024;
  }

  Widget _buildCoreLandmarksOtaCard(BuildContext context) {
    final ver = _coreVersionInfo;
    final hasUpdate = ver?.hasUpdate == true;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: hasUpdate ? Colors.orange.shade50 : Colors.teal.shade50,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: hasUpdate ? Colors.orange.shade400 : Colors.teal.shade200,
          width: hasUpdate ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  hasUpdate ? Icons.system_update_alt : Icons.cloud_sync_outlined,
                  color: hasUpdate ? Colors.orange.shade900 : Colors.teal.shade800,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'ฐานข้อมูลพิกัดหลัก 8 อำเภอ + ยุติธรรมทั่วไทย',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: hasUpdate ? Colors.orange.shade900 : Colors.teal.shade900,
                        ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (ver != null && ver.hasUpdate)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.orange.shade100,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '🆕 มีอัปเดตใหม่ (${ver.remoteVersion})${ver.updatedAt.isNotEmpty ? ' · ${ver.updatedAt}' : ''}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Colors.orange.shade900,
                  ),
                ),
              )
            else if (ver != null && !ver.hasUpdate)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F5E9),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '✅ เป็นเวอร์ชันล่าสุดแล้ว (${ver.installedVersion})',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1B5E20),
                  ),
                ),
              ),
            Text(
              (ver != null && ver.hasUpdate && ver.summary.isNotEmpty)
                  ? ver.summary
                  : 'ดึงพิกัดหมู่บ้าน 8 อำเภอ (กรมการปกครอง), สถานที่สำคัญขอนแก่น และหน่วยงานยุติธรรมทั่วประเทศล่าสุดจาก GitHub (~2 MB) โดยไม่ต้องรอออก APK ใหม่',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_coreOtaUpdatedAt != null && _coreOtaUpdatedAt!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'อัปเดตออนไลน์ล่าสุด: ${_coreOtaUpdatedAt!.substring(0, 10)}',
                style: TextStyle(fontSize: 11.5, color: Colors.teal.shade800),
              ),
            ],
            const SizedBox(height: 8),
            FilledButton.icon(
              style: hasUpdate
                  ? FilledButton.styleFrom(backgroundColor: Colors.orange.shade800)
                  : null,
              onPressed: _updatingCorePois || _downloadingPackId != null
                  ? null
                  : () async {
                      setState(() => _updatingCorePois = true);
                      try {
                        final count = await widget.manager.updateCoreLandmarksOnline();
                        _changed = true;
                        final otaAt = await widget.manager.getCoreLandmarksOtaUpdatedAt();
                        final updatedVer = await widget.manager.checkCoreLandmarksUpdate();
                        if (!context.mounted) return;
                        setState(() {
                          _coreOtaUpdatedAt = otaAt;
                          _coreVersionInfo = updatedVer;
                        });
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'อัปเดตฐานข้อมูลพิกัดหลักล่าสุดสำเร็จ ($count จุด)',
                            ),
                          ),
                        );
                      } catch (e) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('อัปเดตพิกัดหลักไม่สำเร็จ: $e'),
                          ),
                        );
                      } finally {
                        if (mounted) setState(() => _updatingCorePois = false);
                      }
                    },
              icon: _updatingCorePois
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.download_for_offline_outlined, size: 18),
              label: Text(
                _updatingCorePois
                    ? 'กำลังอัปเดตพิกัดหลัก...'
                    : (hasUpdate ? 'ดาวน์โหลดอัปเดตพิกัดใหม่ทันที' : 'อัปเดตพิกัดหลักทันที'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAddonCard({
    required String packId,
    String? manifestId,
    required String title,
    required String description,
    required bool installed,
    required int sizeBytes,
    required String installedSuffix,
    required String downloadLabel,
    required VoidCallback onDownload,
    required VoidCallback onDelete,
  }) {
    final isDownloading = _downloadingPackId == packId;
    final hasUpdate = installed && _hasRemoteUpdate(manifestId, sizeBytes);
    final progress = (_totalBytes > 0) ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0) : null;
    final sizeText = sizeBytes >= 1024 * 1024
        ? '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
        : '${(sizeBytes / 1024).toStringAsFixed(0)} KB';

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: hasUpdate
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: Colors.orange.shade400, width: 1.5),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(title, style: Theme.of(context).textTheme.titleMedium),
                ),
                if (hasUpdate)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade100,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '🆕 มีอัปเดตใหม่',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Colors.orange.shade900,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (installed)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F5E9),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '✅ ติดตั้งแล้ว · $sizeText ($installedSuffix)',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: const Color(0xFF1B5E20),
                        fontWeight: FontWeight.w500,
                      ),
                ),
              )
            else
              Text(description, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            if (isDownloading) ...[
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    progress != null
                        ? 'กำลังดาวน์โหลด ${(progress * 100).toStringAsFixed(0)}% '
                            '(${(_receivedBytes / (1024 * 1024)).toStringAsFixed(1)} / '
                            '${(_totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB)'
                        : 'กำลังดาวน์โหลด ${(_receivedBytes / (1024 * 1024)).toStringAsFixed(1)} MB...',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  TextButton(
                    onPressed: () => _cancelToken?.cancel(),
                    child: const Text('ยกเลิก'),
                  ),
                ],
              ),
            ] else
              Wrap(
                spacing: 8,
                children: [
                  FilledButton.icon(
                    style: hasUpdate
                        ? FilledButton.styleFrom(backgroundColor: Colors.orange.shade800)
                        : null,
                    onPressed: _downloadingPackId != null ? null : onDownload,
                    icon: const Icon(Icons.download, size: 18),
                    label: Text(
                      hasUpdate
                          ? 'ดาวน์โหลดอัปเดต'
                          : (installed ? 'อัปเดตแพ็ค' : downloadLabel),
                    ),
                  ),
                  if (installed)
                    OutlinedButton.icon(
                      onPressed: _downloadingPackId != null ? null : onDelete,
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('ลบ'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPackCard(MapPackStatus status) {
    final spec = status.spec;
    final remote = _remoteManifest[spec.id];
    final hasUpdate = status.installed && _hasRemoteUpdate(spec.id, status.sizeBytes);
    final isDownloading = _downloadingPackId == spec.id;
    final anyDownloading = _downloadingPackId != null;
    final progress = (_totalBytes > 0) ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0) : null;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: hasUpdate
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: Colors.orange.shade400, width: 1.5),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(spec.nameTh, style: Theme.of(context).textTheme.titleMedium),
                ),
                if (hasUpdate)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.orange.shade100,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '🆕 มีอัปเดตใหม่',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Colors.orange.shade900,
                        ),
                      ),
                    ),
                  ),
                if (status.active)
                  const Chip(
                    label: Text('กำลังใช้งาน'),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(spec.descriptionTh, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 6),
            if (status.installed)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F5E9),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '✅ ติดตั้งแล้ว · ${status.sizeMb.toStringAsFixed(1)} MB (${spec.fileName})',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: const Color(0xFF1B5E20),
                        fontWeight: FontWeight.w500,
                      ),
                ),
              )
            else
              Text(
                remote != null
                    ? 'ยังไม่ติดตั้ง · ขนาดดาวน์โหลด ${remote.sizeMb.toStringAsFixed(1)} MB'
                    : 'ยังไม่ติดตั้ง · ไฟล์ที่ต้องการ: ${spec.fileName}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (isDownloading) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    progress != null
                        ? 'กำลังดาวน์โหลด ${(progress * 100).toStringAsFixed(0)}% '
                            '(${(_receivedBytes / (1024 * 1024)).toStringAsFixed(1)} / '
                            '${(_totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB)'
                        : 'กำลังดาวน์โหลด ${(_receivedBytes / (1024 * 1024)).toStringAsFixed(1)} MB...',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  TextButton(
                    onPressed: () => _cancelToken?.cancel(),
                    child: const Text('ยกเลิก'),
                  ),
                ],
              ),
            ] else ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.icon(
                    style: hasUpdate
                        ? FilledButton.styleFrom(backgroundColor: Colors.orange.shade800)
                        : null,
                    onPressed: anyDownloading ? null : () => _downloadPack(status),
                    icon: const Icon(Icons.download, size: 18),
                    label: Text(
                      hasUpdate
                          ? 'ดาวน์โหลดอัปเดต'
                          : (status.installed ? 'ดาวน์โหลดใหม่' : 'ดาวน์โหลด'),
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: anyDownloading ? null : () => _importPack(status),
                    icon: const Icon(Icons.file_open_outlined, size: 18),
                    label: const Text('นำเข้าไฟล์'),
                  ),
                  if (status.installed && !status.active)
                    OutlinedButton.icon(
                      onPressed: anyDownloading ? null : () => _activatePack(status),
                      icon: const Icon(Icons.check, size: 18),
                      label: const Text('ใช้งาน'),
                    ),
                  if (status.installed && spec.tier != MapPackTier.core)
                    OutlinedButton.icon(
                      onPressed: anyDownloading ? null : () => _deletePack(status),
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('ลบ'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
