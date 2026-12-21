import 'package:flutter/material.dart';

import '../../core/db/app_database.dart';

/// Field summary dashboard showing visit progress, sync queue health,
/// per-district progress bars, and quick access to import/export/sync tools.
class SummaryTab extends StatelessWidget {
  const SummaryTab({
    super.key,
    required this.db,
    required this.syncing,
    required this.onSyncNow,
    required this.onImportFile,
    required this.onExportKml,
    required this.onOpenMapPacks,
    required this.onOpenSyncSettings,
  });

  final AppDatabase db;
  final bool syncing;
  final VoidCallback onSyncNow;
  final VoidCallback onImportFile;
  final VoidCallback onExportKml;
  final VoidCallback onOpenMapPacks;
  final VoidCallback onOpenSyncSettings;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<HousePin>>(
      stream: (db.select(db.housePins)..where((t) => t.deletedAt.isNull())).watch(),
      builder: (context, snapshot) {
        final pins = snapshot.data ?? const <HousePin>[];
        final total = pins.length;
        final visited = pins.where((p) => p.visitStatus == 'VISITED').length;
        final pendingVisit = pins.where((p) => p.visitStatus == 'PENDING_VISIT').length;
        final pendingSync = pins.where((p) => p.syncStatus == 'PENDING').length;
        final conflicts = pins.where((p) => p.syncStatus == 'CONFLICT').length;
        final progress = total == 0 ? 0.0 : visited / total;

        final byDistrict = <String, ({int total, int visited})>{};
        for (final p in pins) {
          final key = p.district.trim().isEmpty ? 'ไม่ระบุอำเภอ' : p.district.trim();
          final cur = byDistrict[key] ?? (total: 0, visited: 0);
          byDistrict[key] = (
            total: cur.total + 1,
            visited: cur.visited + (p.visitStatus == 'VISITED' ? 1 : 0),
          );
        }
        final districtEntries = byDistrict.entries.toList()
          ..sort((a, b) => b.value.total.compareTo(a.value.total));

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('ความคืบหน้าการเยี่ยมบ้าน', style: Theme.of(context).textTheme.titleMedium),
                        Text(
                          '${(progress * 100).toStringAsFixed(0)}%',
                          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                color: Theme.of(context).colorScheme.primary,
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(value: progress, minHeight: 8, borderRadius: BorderRadius.circular(4)),
                    const SizedBox(height: 8),
                    Text('เยี่ยมแล้ว $visited จากทั้งหมด $total หลัง'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: _statCard(context, 'รอเยี่ยม', pendingVisit, Colors.blue.shade700)),
                const SizedBox(width: 8),
                Expanded(child: _statCard(context, 'เยี่ยมแล้ว', visited, Colors.green.shade700)),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _statCard(context, 'รอซิงก์', pendingSync, Colors.orange.shade800)),
                const SizedBox(width: 8),
                Expanded(
                  child: _statCard(
                    context,
                    'ขัดแย้ง',
                    conflicts,
                    conflicts > 0 ? Colors.red.shade700 : Colors.grey.shade600,
                  ),
                ),
              ],
            ),
            if (districtEntries.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('สรุปแยกตามอำเภอ', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              ...districtEntries.map((e) {
                final pct = e.value.total == 0 ? 0.0 : e.value.visited / e.value.total;
                return Card(
                  margin: const EdgeInsets.only(bottom: 6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('อ.${e.key}', style: Theme.of(context).textTheme.titleSmall),
                            Text('${e.value.visited}/${e.value.total} หลัง'),
                          ],
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(value: pct, minHeight: 5),
                      ],
                    ),
                  ),
                );
              }),
            ],
            const SizedBox(height: 16),
            Text('เครื่องมือภาคสนาม', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: syncing
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.sync),
                    title: const Text('ซิงก์ข้อมูลกับ Google Sheets'),
                    subtitle: Text(pendingSync > 0 ? 'มี $pendingSync รายการรอส่งขึ้นเซิร์ฟเวอร์' : 'ข้อมูลล่าสุดแล้ว'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: syncing ? null : onSyncNow,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.file_upload_outlined),
                    title: const Text('นำเข้าไฟล์ KMZ / KML / CSV'),
                    subtitle: const Text('พร้อมระบบตรวจจับข้อมูลซ้ำอัตโนมัติ'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onImportFile,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.share_outlined),
                    title: const Text('ส่งออกหมุดทั้งหมดเป็น KML (แชร์)'),
                    subtitle: const Text('ส่งออกไฟล์ KML ไปยัง LINE หรือ Google Maps'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onExportKml,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.layers_outlined),
                    title: const Text('จัดการแพ็คแผนที่ออฟไลน์'),
                    subtitle: const Text('ขอนแก่น 8 อำเภอ (หลัก) / ทั้งจังหวัด / 6 ภาคของไทย'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onOpenMapPacks,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.settings_outlined),
                    title: const Text('ตั้งค่าซิงก์ / จัดการ Conflict'),
                    subtitle: Text(conflicts > 0 ? 'มี $conflicts รายการขัดแย้งที่ต้องเลือก' : 'ตั้งค่า Web App URL และ API Key'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onOpenSyncSettings,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _statCard(BuildContext context, String label, int count, Color color) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
        child: Column(
          children: [
            Text(
              '$count',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 2),
            Text(label, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
