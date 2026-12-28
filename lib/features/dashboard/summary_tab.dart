import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/court/court_allowance_calculator.dart';
import '../../core/court/village_leader_store.dart';
import '../../core/db/app_database.dart';
import '../../core/io/pdf_report_service.dart';
import '../../core/update/app_update_service.dart';
import '../pins/qr_share_sheet.dart';
import '../routing/trip_history_sheet.dart';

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
    required this.onExportCsv,
    required this.onExportGeoJson,
    required this.onOpenMapPacks,
    required this.onOpenSyncSettings,
    this.onFilterStatusTap,
  });

  final AppDatabase db;
  final bool syncing;
  final VoidCallback onSyncNow;
  final VoidCallback onImportFile;
  final VoidCallback onExportKml;
  final VoidCallback onExportCsv;
  final VoidCallback onExportGeoJson;
  final VoidCallback onOpenMapPacks;
  final VoidCallback onOpenSyncSettings;
  final ValueChanged<String?>? onFilterStatusTap;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<HousePin>>(
      stream: (db.select(db.housePins)..where((t) => t.deletedAt.isNull())).watch(),
      builder: (context, snapshot) {
        final pins = snapshot.data ?? const <HousePin>[];
        final total = pins.length;
        final visitedPins = pins.where((p) => p.visitStatus == 'VISITED').toList(growable: false);
        final visited = visitedPins.length;
        final pendingVisit = pins.where((p) => p.visitStatus == 'PENDING_VISIT').length;
        final pendingSync = pins.where((p) => p.syncStatus == 'PENDING').length;
        final conflicts = pins.where((p) => p.syncStatus == 'CONFLICT').length;
        final progress = total == 0 ? 0.0 : visited / total;

        final nowLocal = DateTime.now();
        final visitedTodayPins = visitedPins.where((p) {
          final d = p.updatedAt.toLocal();
          return d.year == nowLocal.year && d.month == nowLocal.month && d.day == nowLocal.day;
        }).toList(growable: false);
        final todayAllowance = CourtAllowanceCalculator.sumTotalAllowance(visitedTodayPins);
        final totalAllowance = CourtAllowanceCalculator.sumTotalAllowance(visitedPins);

        var overdueCount = 0;
        var dueSoonCount = 0;
        for (final p in pins) {
          if (p.visitStatus == 'VISITED') continue;
          final info = CourtPinMetaStore.evaluateDueDate(p.note, nowOverride: nowLocal);
          if (info == null) continue;
          if (info.urgency == DueUrgency.overdue) {
            overdueCount++;
          } else if (info.urgency == DueUrgency.today || info.urgency == DueUrgency.soon) {
            dueSoonCount++;
          }
        }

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

        final byAssignee = <String, ({int total, int visited})>{};
        for (final p in pins) {
          final key = p.assignee.trim();
          if (key.isEmpty) continue;
          final cur = byAssignee[key] ?? (total: 0, visited: 0);
          byAssignee[key] = (
            total: cur.total + 1,
            visited: cur.visited + (p.visitStatus == 'VISITED' ? 1 : 0),
          );
        }
        final assigneeEntries = byAssignee.entries.toList()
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
            Card(
              color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.35),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.payments_outlined, color: Theme.of(context).colorScheme.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'ประมาณการค่านำหมาย (บัญชี 1 ม.ค. 70)',
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('วันนี้ (${visitedTodayPins.length} หมาย)',
                                  style: Theme.of(context).textTheme.bodySmall),
                              Text(
                                '$todayAllowance บาท',
                                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.bold,
                                      color: const Color(0xFF1B5E20),
                                    ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('สะสมทั้งหมด ($visited หมาย)',
                                  style: Theme.of(context).textTheme.bodySmall),
                              Text(
                                '$totalAllowance บาท',
                                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.bold,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (overdueCount > 0 || dueSoonCount > 0) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          if (overdueCount > 0)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              backgroundColor: const Color(0xFFFFEBEE),
                              label: Text(
                                '⏰ เลยกำหนด $overdueCount หมาย',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFFC62828),
                                ),
                              ),
                            ),
                          if (dueSoonCount > 0)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              backgroundColor: const Color(0xFFFFF3E0),
                              label: Text(
                                '⚠️ ครบกำหนดใน 3 วัน: $dueSoonCount หมาย',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFFE65100),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _statCard(
                    context,
                    'รอเยี่ยม',
                    pendingVisit,
                    Colors.blue.shade700,
                    onTap: onFilterStatusTap == null ? null : () => onFilterStatusTap!('PENDING_VISIT'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _statCard(
                    context,
                    'เยี่ยมแล้ว',
                    visited,
                    Colors.green.shade700,
                    onTap: onFilterStatusTap == null ? null : () => onFilterStatusTap!('VISITED'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _statCard(
                    context,
                    'รอซิงก์',
                    pendingSync,
                    Colors.orange.shade800,
                    onTap: onFilterStatusTap == null ? null : () => onFilterStatusTap!('PENDING_SYNC'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _statCard(
                    context,
                    'ขัดแย้ง',
                    conflicts,
                    conflicts > 0 ? Colors.red.shade700 : Colors.grey.shade600,
                    onTap: onOpenSyncSettings,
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
            if (assigneeEntries.isNotEmpty) ...[
              Text('สรุปแยกตามผู้รับผิดชอบ / ทีม', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              ...assigneeEntries.map((e) {
                final pct = e.value.total == 0 ? 0.0 : e.value.visited / e.value.total;
                return Card(
                  margin: const EdgeInsets.only(bottom: 6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(e.key, style: const TextStyle(fontWeight: FontWeight.w600)),
                            Text('${e.value.visited}/${e.value.total} หลัง'),
                          ],
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value: pct,
                          minHeight: 6,
                          color: Colors.teal,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ],
                    ),
                  ),
                );
              }),
              const SizedBox(height: 12),
            ],
            Text('เครื่องมือด่วนภาคสนาม', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _quickActionTile(
                    context,
                    icon: Icons.picture_as_pdf_outlined,
                    color: Colors.redAccent,
                    title: 'รายงาน PDF',
                    subtitle: 'ตาราง + รูปถ่ายลายน้ำ',
                    onTap: () => _exportPdfReport(context, pins),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _quickActionTile(
                    context,
                    icon: Icons.qr_code_2,
                    color: Colors.teal,
                    title: 'แชร์ / รับ QR',
                    subtitle: 'ส่งหมุดไม่ง้อเน็ต',
                    onTap: () => _openQrMenu(context, pins),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _quickActionTile(
                    context,
                    icon: Icons.sync,
                    color: pendingSync > 0 ? Colors.orange.shade800 : Colors.blue.shade700,
                    title: syncing ? 'กำลังซิงก์...' : 'ซิงก์ Sheets',
                    subtitle: pendingSync > 0 ? 'รอส่ง $pendingSync รายการ' : 'ข้อมูลล่าสุดแล้ว',
                    loading: syncing,
                    onTap: syncing ? null : onSyncNow,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _quickActionTile(
                    context,
                    icon: Icons.route_outlined,
                    color: Colors.indigo,
                    title: 'ประวัติเส้นทาง',
                    subtitle: 'Trip Log / GPX',
                    onTap: () => TripHistorySheet.show(context, db: db),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text('นำเข้า / ส่งออก และระบบ', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.file_upload_outlined),
                    title: const Text('นำเข้าไฟล์ Excel (.xlsx) / KMZ / KML / CSV'),
                    subtitle: const Text('รองรับบัญชีจ่ายหมาย → คิวภารกิจนำทาง และตรวจจับข้อมูลซ้ำ'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onImportFile,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.share_outlined),
                    title: const Text('ส่งออก KML (Google Maps / Earth)'),
                    subtitle: const Text('แยกสีหมุด + ข้อมูลครบทุกช่อง + เลือกกรองโซน/อำเภอได้'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onExportKml,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.table_chart_outlined),
                    title: const Text('ส่งออกตาราง CSV (เปิดใน Excel)'),
                    subtitle: const Text('UTF-8 BOM + ลิงก์ Google Maps คลิกได้ + กรองก่อนส่งออก'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onExportCsv,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.code_outlined),
                    title: const Text('ส่งออก GeoJSON (QGIS / งาน GIS)'),
                    subtitle: const Text('มาตรฐาน GeoJSON พร้อมข้อมูลหมุดและลิงก์พิกัดครบถ้วน'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onExportGeoJson,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.content_copy_outlined),
                    title: const Text('คัดลอกสรุปยอดส่ง LINE (1 แตะ)'),
                    subtitle: const Text('คัดลอกข้อความสรุปความคืบหน้าแยกตามอำเภอ'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      final now = DateTime.now();
                      final dateStr =
                          '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year + 543}';
                      final lines = <String>[
                        'สรุปงานภาคสนาม MyMap ($dateStr)',
                        'ทั้งหมด: $total หลัง | เยี่ยมแล้ว: $visited | รอเยี่ยม: $pendingVisit',
                        if (pendingSync > 0) 'รอซิงก์ขึ้นระบบ: $pendingSync รายการ',
                        if (districtEntries.isNotEmpty) '',
                        ...districtEntries.map(
                          (e) => '- อ.${e.key}: เยี่ยมแล้ว ${e.value.visited}/${e.value.total} หลัง',
                        ),
                      ];
                      await Clipboard.setData(ClipboardData(text: lines.join('\n')));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('คัดลอกรายงานสรุปยอดแล้ว — วางส่งใน LINE ได้ทันที')),
                        );
                      }
                    },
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
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.system_update_outlined),
                    title: const Text('ตรวจสอบอัปเดตเวอร์ชันใหม่ (GitHub)'),
                    subtitle: const Text('เวอร์ชันปัจจุบัน v${AppUpdateService.defaultCurrentVersion}'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _checkForUpdates(context),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.info_outline),
                    title: const Text('เกี่ยวกับแอป MyMap และเครดิตข้อมูล'),
                    subtitle: const Text('พัฒนาโดย @bojang (neo.bojang@gmail.com)'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _showAboutDialog(context),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _exportPdfReport(BuildContext context, List<HousePin> allPins) async {
    if (allPins.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ยังไม่มีหมุดบ้านสำหรับสร้างรายงาน PDF')),
      );
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('เลือกรายการในรายงาน PDF'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'ALL'),
            child: Text('ทั้งหมด (${allPins.length} หลัง)'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'VISITED'),
            child: Text(
              'เฉพาะที่เยี่ยมแล้ว (${allPins.where((p) => p.visitStatus == 'VISITED').length} หลัง)',
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'PENDING_VISIT'),
            child: Text(
              'เฉพาะที่รอเยี่ยม (${allPins.where((p) => p.visitStatus == 'PENDING_VISIT').length} หลัง)',
            ),
          ),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    final filtered = switch (choice) {
      'VISITED' => allPins.where((p) => p.visitStatus == 'VISITED').toList(),
      'PENDING_VISIT' => allPins.where((p) => p.visitStatus == 'PENDING_VISIT').toList(),
      _ => allPins,
    };
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('กำลังสร้างไฟล์รายงาน PDF ภาษาไทย...')),
    );
    try {
      final ok = await const PdfReportService().generateAndShare(
        pins: filtered,
        title: 'รายงานผลการลงพื้นที่ — MyMap',
      );
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ไม่สามารถสร้างไฟล์ PDF ได้')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('สร้างรายงาน PDF ไม่สำเร็จ: $e')),
        );
      }
    }
  }

  Future<void> _openQrMenu(BuildContext context, List<HousePin> pins) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('แชร์ / รับพิกัดออฟไลน์ผ่าน QR'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'SHARE'),
            child: const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.qr_code_2, color: Colors.teal),
              title: Text('สร้าง QR แชร์หมุด (สูงสุด 10 หลังล่าสุด)'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'IMPORT'),
            child: const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.qr_code_scanner, color: Colors.indigo),
              title: Text('รับพิกัดจากโค้ด QR ของเพื่อน'),
            ),
          ),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    if (choice == 'SHARE') {
      if (pins.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ยังไม่มีหมุดสำหรับสร้าง QR')),
        );
        return;
      }
      final sorted = [...pins]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      await QrShareSheet.showShare(context, db: db, pins: sorted.take(10).toList());
    } else {
      final count = await QrShareSheet.showImport(context, db: db);
      if (count != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              count > 0 ? 'นำเข้าพิกัดจาก QR สำเร็จ $count หลัง' : 'พิกัดทั้งหมดมีอยู่ในเครื่องแล้ว',
            ),
          ),
        );
      }
    }
  }

  Future<void> _checkForUpdates(BuildContext context) async {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('กำลังตรวจสอบเวอร์ชันล่าสุดจาก GitHub...'),
        duration: Duration(seconds: 2),
      ),
    );
    final info = await AppUpdateService().checkForUpdate();
    if (!context.mounted) return;
    if (info == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ไม่สามารถตรวจสอบอัปเดตได้ (กรุณาเชื่อมต่ออินเทอร์เน็ต)')),
      );
      return;
    }
    if (!info.hasUpdate) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('คุณใช้งานเวอร์ชันล่าสุดแล้ว (v${info.currentVersion})')),
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('พบเวอร์ชันใหม่ v${info.latestVersion}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('เวอร์ชันปัจจุบัน: v${info.currentVersion}'),
              const SizedBox(height: 8),
              if (info.releaseNotes.isNotEmpty)
                Text(
                  info.releaseNotes.length > 400
                      ? '${info.releaseNotes.substring(0, 400)}...'
                      : info.releaseNotes,
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ไว้ทีหลัง')),
          FilledButton.icon(
            onPressed: () async {
              Navigator.pop(ctx);
              final uri = Uri.parse(info.apkDownloadUrl ?? info.releaseUrl);
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            },
            icon: const Icon(Icons.download, size: 18),
            label: const Text('ดาวน์โหลดอัปเดต'),
          ),
        ],
      ),
    );
  }

  Future<void> _showAboutDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.map, color: Colors.teal),
            SizedBox(width: 8),
            Text('MyMap'),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'เวอร์ชัน v${AppUpdateService.defaultCurrentVersion} (org.phnc.mymap)',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              const Text('พัฒนาโดย: @bojang (neo.bojang@gmail.com)'),
              const SizedBox(height: 12),
              Text(
                'เครดิตข้อมูลแผนที่และพิกัด (Attribution)',
                style: Theme.of(ctx).textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              const Text(
                '• © OpenStreetMap contributors (แผนที่ออฟไลน์และกราฟถนน)\n'
                '• HDX / HOTOSM (หมู่บ้าน ตำบล อำเภอ และสถานที่สำคัญ)\n'
                '• Esri World Imagery (ภาพถ่ายดาวเทียม)\n'
                '• Longdo Map API (ค้นหาที่อยู่และสถานที่ออนไลน์)',
                style: TextStyle(fontSize: 12.5, height: 1.45),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final uri = Uri.parse('https://github.com/${AppUpdateService.defaultRepo}');
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            },
            child: const Text('เปิด GitHub'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('ปิด'),
          ),
        ],
      ),
    );
  }

  Widget _quickActionTile(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    VoidCallback? onTap,
    bool loading = false,
  }) {
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Center(
                  child: loading
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: color),
                        )
                      : Icon(icon, color: color, size: 20),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                            fontSize: 11.5,
                          ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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

  Widget _statCard(
    BuildContext context,
    String label,
    int count,
    Color color, {
    VoidCallback? onTap,
  }) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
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
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, style: Theme.of(context).textTheme.bodySmall),
                  if (onTap != null) ...[
                    const SizedBox(width: 2),
                    Icon(
                      Icons.chevron_right,
                      size: 14,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
