import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/map/map_pack_manager.dart';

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
  bool _provinceRoadsInstalled = false;
  int _provinceRoadsBytes = 0;
  bool _loading = true;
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
    super.dispose();
  }

  Future<void> _reload({bool fetchManifest = true}) async {
    setState(() => _loading = true);
    try {
      final list = await widget.manager.listPackStatuses();
      final url = await widget.manager.getPacksBaseUrl();
      final highRam = await widget.manager.loadHighRamMode();
      final roadStatus = await widget.manager.getProvinceRoadGraphStatus();
      Map<String, RemotePackMeta> remote = _remoteManifest;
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
          _provinceRoadsInstalled = roadStatus.installed;
          _provinceRoadsBytes = roadStatus.sizeBytes;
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
    final picked = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = picked?.files.single.path;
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

  Future<void> _downloadProvinceRoads() async {
    if (_baseUrl.isEmpty) {
      await _configureBaseUrl();
      if (_baseUrl.isEmpty) return;
    }
    if (_downloadingPackId != null) return;
    final token = CancelToken();
    setState(() {
      _downloadingPackId = '__kk_province_roads__';
      _receivedBytes = 0;
      _totalBytes = 0;
      _cancelToken = token;
    });
    try {
      await widget.manager.downloadProvinceRoadGraph(
        baseUrl: _baseUrl,
        cancelToken: token,
        onProgress: (r, t) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = r;
            if (t > 0) _totalBytes = t;
          });
        },
      );
      _changed = true;
      await _reload(fetchManifest: false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ดาวน์โหลดกราฟถนนนำทางออฟไลน์ทั้ง จ.ขอนแก่น (26 อำเภอ) แล้ว')),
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
                  Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'กราฟถนนนำทางออฟไลน์ทั้ง จ.ขอนแก่น (26 อำเภอ)',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _provinceRoadsInstalled
                                ? 'ติดตั้งแล้ว · ${(_provinceRoadsBytes / (1024 * 1024)).toStringAsFixed(1)} MB (นำทางถนนจริงออฟไลน์ได้ทั้ง 26 อำเภอ)'
                                : 'ขยายนำทางตามถนนจริงออฟไลน์จาก 8 อำเภอ เป็นครบทั้ง 26 อำเภอ จ.ขอนแก่น',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 8),
                          if (_downloadingPackId == '__kk_province_roads__') ...[
                            LinearProgressIndicator(
                              value: _totalBytes > 0 ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0) : null,
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: () => _cancelToken?.cancel(),
                                child: const Text('ยกเลิก'),
                              ),
                            ),
                          ] else
                            Wrap(
                              spacing: 8,
                              children: [
                                FilledButton.icon(
                                  onPressed: _downloadingPackId != null ? null : _downloadProvinceRoads,
                                  icon: const Icon(Icons.download, size: 18),
                                  label: Text(_provinceRoadsInstalled ? 'อัปเดตกราฟถนน' : 'ดาวน์โหลดกราฟถนน'),
                                ),
                                if (_provinceRoadsInstalled)
                                  OutlinedButton.icon(
                                    onPressed: _downloadingPackId != null
                                        ? null
                                        : () async {
                                            await widget.manager.deleteProvinceRoadGraph();
                                            _changed = true;
                                            await _reload(fetchManifest: false);
                                          },
                                    icon: const Icon(Icons.delete_outline, size: 18),
                                    label: const Text('ลบ'),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                  _sectionHeader(context, 'แพ็คหลัก (Core Pack)'),
                  ...core.map(_buildPackCard),
                  const SizedBox(height: 12),
                  _sectionHeader(context, 'แพ็คเสริม — จังหวัดขอนแก่นทั้งจังหวัด'),
                  ...province.map(_buildPackCard),
                  const SizedBox(height: 12),
                  _sectionHeader(context, 'แพ็คเสริม — แผนที่ประเทศไทยแต่ละภาค'),
                  ...regions.map(_buildPackCard),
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

  Widget _buildPackCard(MapPackStatus status) {
    final spec = status.spec;
    final remote = _remoteManifest[spec.id];
    final isDownloading = _downloadingPackId == spec.id;
    final anyDownloading = _downloadingPackId != null;
    final progress = (_totalBytes > 0) ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0) : null;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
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
            Text(
              status.installed
                  ? 'ติดตั้งแล้ว · ${status.sizeMb.toStringAsFixed(1)} MB (${spec.fileName})'
                  : remote != null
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
                    onPressed: anyDownloading ? null : () => _downloadPack(status),
                    icon: const Icon(Icons.download, size: 18),
                    label: Text(status.installed ? 'ดาวน์โหลดใหม่' : 'ดาวน์โหลด'),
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
