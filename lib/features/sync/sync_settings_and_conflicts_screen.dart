import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';

import '../../core/config/low_ram_config.dart';
import '../../core/db/app_database.dart';
import '../../core/search/longdo_search_service.dart';
import '../../core/sync/sync_service.dart';

/// Settings screen for configuring the Google Apps Script Web App URL / API key,
/// triggering sync, and resolving `CONFLICT` pins.
class SyncSettingsScreen extends StatefulWidget {
  const SyncSettingsScreen({
    super.key,
    required this.db,
    required this.defaultWebAppUrl,
    required this.defaultApiKey,
    this.cachedConflicts = const {},
  });

  final AppDatabase db;
  final String defaultWebAppUrl;
  final String defaultApiKey;
  final Map<String, SyncConflict> cachedConflicts;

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
  final Map<String, SyncConflict> _conflicts = {};

  bool _loading = true;
  bool _syncing = false;
  bool _enablePhotoSync = LowRamConfig.enablePhotoSyncByDefault;
  int _pendingCount = 0;
  List<HousePin> _conflictedPins = const [];
  String _lastPull = '-';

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
    super.dispose();
  }

  Future<void> _loadState() async {
    setState(() => _loading = true);
    try {
      final savedUrl = await widget.db.getSyncMeta(SyncSettingsScreen.metaWebAppUrl);
      final savedKey = await widget.db.getSyncMeta(SyncSettingsScreen.metaApiKey);
      final savedLongdo = await widget.db.getSyncMeta(SyncSettingsScreen.metaLongdoApiKey);
      final lastPull = await widget.db.getSyncMeta('last_pull_cursor');
      final pending = await widget.db.getPendingSyncPins(limit: 500);
      final conflicts = await widget.db.getConflictedPins();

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
        _lastPull = (lastPull != null && lastPull.isNotEmpty) ? lastPull : 'ยังไม่เคยดึงข้อมูล';
        _pendingCount = pending.length;
        _conflictedPins = conflicts;
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveSettings() async {
    await widget.db.setSyncMeta(SyncSettingsScreen.metaWebAppUrl, _urlCtrl.text.trim());
    await widget.db.setSyncMeta(SyncSettingsScreen.metaApiKey, _apiKeyCtrl.text.trim());
    await widget.db.setSyncMeta(SyncSettingsScreen.metaLongdoApiKey, _longdoKeyCtrl.text.trim());
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('บันทึกการตั้งค่าแล้ว')),
      );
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
    await _saveSettings();
    setState(() => _syncing = true);
    try {
      final summary = await _buildService().syncAll(enablePhotoSync: _enablePhotoSync);
      for (final c in summary.conflicts) {
        _conflicts[c.pinId] = c;
      }
      await _loadState();
      if (!mounted) return;
      final msg = summary.offline
          ? 'ไม่มีอินเทอร์เน็ต — ข้อมูลยังอยู่ในเครื่อง'
          : summary.errors.isNotEmpty
              ? 'ซิงก์ไม่สำเร็จ: ${summary.errors.first}'
              : 'ซิงก์สำเร็จ: ส่ง ${summary.pushedCount}, รับ ${summary.pulledCount}'
                  '${summary.conflicts.isNotEmpty ? ', ขัดแย้ง ${summary.conflicts.length}' : ''}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _resolvePin(HousePin pin, {required bool keepServer}) async {
    setState(() => _syncing = true);
    try {
      final service = _buildService();
      final cached = _conflicts[pin.id];
      if (keepServer && cached == null) {
        // Re-pull from server to get latest record if conflict payload wasn't cached in RAM.
        await widget.db.setSyncMeta('last_pull_cursor', '');
        await (widget.db.update(widget.db.housePins)..where((t) => t.id.equals(pin.id)))
            .write(const HousePinsCompanion(syncStatus: Value('SYNCED')));
        await service.pullDelta();
      } else {
        await service.resolveConflict(
          pin.id,
          keepServer: keepServer,
          serverRecord: cached?.serverRecord,
        );
      }
      _conflicts.remove(pin.id);
      await _loadState();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              keepServer
                  ? 'ใช้ข้อมูลจากเซิร์ฟเวอร์สำหรับบ้านเลขที่ ${pin.houseNo} แล้ว'
                  : 'บังคับอัปเดตด้วยข้อมูลในเครื่องสำหรับบ้านเลขที่ ${pin.houseNo} แล้ว',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('แก้รายการขัดแย้งไม่สำเร็จ: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('ตั้งค่าซิงก์และจัดการ Conflict')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TextField(
                  controller: _urlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Google Apps Script Web App URL',
                    hintText: 'https://script.google.com/macros/s/.../exec',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _apiKeyCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'SYNC_API_KEY (ถ้าตั้งไว้ใน Apps Script)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _longdoKeyCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Longdo Map API Key (ค้นหาบ้านเลขที่/สถานที่ออนไลน์)',
                    hintText: 'วาง API Key จาก map.longdo.com (แก้ไขได้ตลอด)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('เปิดซิงก์รูปภาพ (Opt-in)'),
                  subtitle: const Text('ค่าเริ่มต้นปิดไว้เพื่อประหยัด RAM และเน็ตภาคสนาม'),
                  value: _enablePhotoSync,
                  onChanged: (v) => setState(() => _enablePhotoSync = v),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _syncing ? null : _saveSettings,
                        child: const Text('บันทึกการตั้งค่า'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _syncing ? null : _runSyncNow,
                        icon: _syncing
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.sync),
                        label: const Text('ซิงก์ทันที'),
                      ),
                    ),
                  ],
                ),
                const Divider(height: 28),
                Text('สถานะคิวซิงก์', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 6),
                Text('หมุดรอส่ง (PENDING): $_pendingCount รายการ'),
                Text('หมุดขัดแย้ง (CONFLICT): ${_conflictedPins.length} รายการ'),
                Text('ดึงข้อมูลล่าสุด: $_lastPull', style: Theme.of(context).textTheme.bodySmall),
                if (_conflictedPins.isNotEmpty) ...[
                  const Divider(height: 28),
                  Text(
                    'รายการขัดแย้งที่ต้องตัดสินใจ (${_conflictedPins.length})',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  ..._conflictedPins.map((pin) {
                    final server = _conflicts[pin.id]?.serverRecord;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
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
                                  onPressed: _syncing
                                      ? null
                                      : () => _resolvePin(pin, keepServer: true),
                                  child: const Text('ใช้ข้อมูลเซิร์ฟเวอร์'),
                                ),
                                FilledButton(
                                  onPressed: _syncing
                                      ? null
                                      : () => _resolvePin(pin, keepServer: false),
                                  child: const Text('บังคับทับด้วยเครื่องนี้'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ],
            ),
    );
  }
}
