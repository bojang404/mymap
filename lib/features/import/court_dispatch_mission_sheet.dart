import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/db/app_database.dart';
import '../../core/io/court_dispatch_import_service.dart';
import '../../core/routing/mission_queue_service.dart';
import '../routing/origin_picker_sheet.dart';

class CourtDispatchMissionResult {
  const CourtDispatchMissionResult({
    required this.stops,
    required this.savedPinsCount,
  });

  final List<MissionStop> stops;
  final int savedPinsCount;
}

/// Interactive preview & filter sheet for turning an imported Thai Court
/// Dispatch Register (`.xlsx` / `.csv`) directly into a Daily Mission Queue.
class CourtDispatchMissionSheet extends StatefulWidget {
  const CourtDispatchMissionSheet({
    super.key,
    required this.db,
    required this.fileName,
    required this.parseResult,
  });

  final AppDatabase db;
  final String fileName;
  final CourtDispatchParseResult parseResult;

  static Future<CourtDispatchMissionResult?> show(
    BuildContext context, {
    required AppDatabase db,
    required String fileName,
    required CourtDispatchParseResult parseResult,
  }) {
    return showModalBottomSheet<CourtDispatchMissionResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => CourtDispatchMissionSheet(
        db: db,
        fileName: fileName,
        parseResult: parseResult,
      ),
    );
  }

  @override
  State<CourtDispatchMissionSheet> createState() => _CourtDispatchMissionSheetState();
}

class _CourtDispatchMissionSheetState extends State<CourtDispatchMissionSheet> {
  final Set<String> _selectedIds = {};
  String? _selectedOfficer;
  String? _selectedDistrict;
  bool _skipWithResult = true;
  bool _onlyWithCoords = true;
  bool _saveAsPins = true;
  bool _optimizeNearest = true;
  bool _committing = false;
  RouteOriginChoice? _customOrigin;

  late final List<String> _officers;
  late final List<String> _districts;

  @override
  void initState() {
    super.initState();
    _officers = widget.parseResult.entries
        .map((e) => e.officerName.trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    _districts = widget.parseResult.entries
        .map((e) => e.district.trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    _reselectVisible();
  }

  List<CourtDispatchEntry> get _filteredEntries {
    return widget.parseResult.entries.where((e) {
      if (_selectedOfficer != null && e.officerName.trim() != _selectedOfficer) return false;
      if (_selectedDistrict != null && e.district.trim() != _selectedDistrict) return false;
      if (_skipWithResult && e.hasOriginalResult) return false;
      if (_onlyWithCoords && !e.hasCoords) return false;
      return true;
    }).toList();
  }

  void _reselectVisible() {
    _selectedIds
      ..clear()
      ..addAll(_filteredEntries.where((e) => e.hasCoords && !e.isDuplicate).map((e) => e.id));
  }

  Color _badgeColor(DispatchCoordMatchKind kind) {
    return switch (kind) {
      DispatchCoordMatchKind.existingPin => Colors.green.shade700,
      DispatchCoordMatchKind.government => Colors.indigo.shade700,
      DispatchCoordMatchKind.village => Colors.teal.shade700,
      DispatchCoordMatchKind.subdistrict => Colors.orange.shade800,
      DispatchCoordMatchKind.none => Colors.red.shade700,
    };
  }

  Future<void> _startMission() async {
    final chosen = _filteredEntries.where((e) => _selectedIds.contains(e.id) && e.hasCoords).toList();
    if (chosen.isEmpty) return;

    setState(() => _committing = true);
    try {
      double? originLat = _customOrigin?.lat;
      double? originLng = _customOrigin?.lng;
      if (_optimizeNearest && (originLat == null || originLng == null)) {
        try {
          final enabled = await Geolocator.isLocationServiceEnabled();
          if (enabled) {
            final perm = await Geolocator.checkPermission();
            if (perm == LocationPermission.always || perm == LocationPermission.whileInUse) {
              final pos = await Geolocator.getCurrentPosition(
                locationSettings: const LocationSettings(
                  accuracy: LocationAccuracy.medium,
                  timeLimit: Duration(seconds: 5),
                ),
              );
              originLat = pos.latitude;
              originLng = pos.longitude;
            }
          }
        } catch (_) {}
      }

      final svc = CourtDispatchImportService(widget.db);
      final built = await svc.buildMissionFromEntries(
        entries: chosen,
        saveAsPins: _saveAsPins,
        optimizeNearest: _optimizeNearest,
        originLat: originLat,
        originLng: originLng,
      );
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      Navigator.of(context).pop(
        CourtDispatchMissionResult(
          stops: built.stops,
          savedPinsCount: built.savedPinsCount,
        ),
      );
    } finally {
      if (mounted) setState(() => _committing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _filteredEntries;
    final selectedValidCount = visible.where((e) => _selectedIds.contains(e.id) && e.hasCoords).length;
    final scheme = Theme.of(context).colorScheme;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.90),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.table_view_outlined, color: Colors.teal),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'สร้างภารกิจจากบัญชีจ่ายหมาย',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        '${widget.fileName} · พบ ${widget.parseResult.entries.length} รายการ '
                        '(จับพิกัดได้ ${widget.parseResult.matchedCount})',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  FilterChip(
                    label: const Text('ข้ามที่มีผลส่งแล้ว', style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    selected: _skipWithResult,
                    onSelected: (v) => setState(() {
                      _skipWithResult = v;
                      _reselectVisible();
                    }),
                  ),
                  const SizedBox(width: 6),
                  FilterChip(
                    label: const Text('เฉพาะที่มีพิกัด', style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    selected: _onlyWithCoords,
                    onSelected: (v) => setState(() {
                      _onlyWithCoords = v;
                      _reselectVisible();
                    }),
                  ),
                  if (_districts.length > 1) ...[
                    const SizedBox(width: 6),
                    for (final d in _districts) ...[
                      ChoiceChip(
                        label: Text('อ.$d', style: const TextStyle(fontSize: 12)),
                        visualDensity: VisualDensity.compact,
                        selected: _selectedDistrict == d,
                        onSelected: (sel) => setState(() {
                          _selectedDistrict = sel ? d : null;
                          _reselectVisible();
                        }),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ],
              ),
            ),
            if (_officers.length > 1) ...[
              const SizedBox(height: 6),
              DropdownButtonFormField<String?>(
                initialValue: _selectedOfficer,
                decoration: const InputDecoration(
                  labelText: 'กรองตามผู้ส่งหมาย',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('ผู้ส่งหมายทั้งหมด')),
                  ..._officers.map((o) => DropdownMenuItem<String?>(value: o, child: Text(o))),
                ],
                onChanged: (v) => setState(() {
                  _selectedOfficer = v;
                  _reselectVisible();
                }),
              ),
            ],
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  'เลือกแล้ว $selectedValidCount / ${visible.length} รายการ',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const Spacer(),
                TextButton(
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  onPressed: () => setState(() {
                    if (selectedValidCount == visible.where((e) => e.hasCoords).length) {
                      _selectedIds.clear();
                    } else {
                      _selectedIds
                        ..clear()
                        ..addAll(visible.where((e) => e.hasCoords).map((e) => e.id));
                    }
                  }),
                  child: Text(
                    selectedValidCount == visible.where((e) => e.hasCoords).length
                        ? 'ยกเลิกทั้งหมด'
                        : 'เลือกทั้งหมด',
                  ),
                ),
              ],
            ),
            Expanded(
              child: visible.isEmpty
                  ? const Center(child: Text('ไม่มีรายการที่ตรงกับตัวกรอง'))
                  : ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (ctx, idx) {
                        final item = visible[idx];
                        final checked = _selectedIds.contains(item.id);
                        final color = _badgeColor(item.matchKind);
                        return Card(
                          margin: const EdgeInsets.only(bottom: 6),
                          child: CheckboxListTile(
                            dense: true,
                            value: checked && item.hasCoords,
                            onChanged: !item.hasCoords
                                ? null
                                : (v) => setState(() {
                                      if (v == true) {
                                        _selectedIds.add(item.id);
                                      } else {
                                        _selectedIds.remove(item.id);
                                      }
                                    }),
                            title: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    item.displayTitle,
                                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: color.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    item.matchBadgeLabel,
                                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: color),
                                  ),
                                ),
                              ],
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (item.displaySubtitle.isNotEmpty)
                                  Text(item.displaySubtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                                Text(
                                  '${item.blackCaseNo} · ${item.docType}'
                                  '${item.previouslyVisited ? ' · ✅ เคยเยี่ยมแล้ว' : item.existingPinId != null ? ' · 🔄 เคยปัก (รอเยี่ยม)' : ''}'
                                  '${item.isDuplicate ? ' · ⚠️ ซ้ำคดีเดิม' : ''}',
                                  style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            const Divider(height: 12),
            Row(
              children: [
                const Icon(Icons.trip_origin, size: 16, color: Colors.teal),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'จุดเริ่มต้น: ${_customOrigin?.label ?? 'ตำแหน่งปัจจุบัน (GPS)'}',
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  onPressed: () async {
                    final picked = await OriginPickerSheet.show(context, db: widget.db);
                    if (picked != null && mounted) {
                      setState(() => _customOrigin = picked);
                    }
                  },
                  child: const Text('เปลี่ยนจุดเริ่ม', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            Wrap(
              spacing: 12,
              runSpacing: 0,
              children: [
                InkWell(
                  onTap: () => setState(() => _saveAsPins = !_saveAsPins),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(
                        value: _saveAsPins,
                        visualDensity: VisualDensity.compact,
                        onChanged: (v) => setState(() => _saveAsPins = v ?? true),
                      ),
                      const Text('บันทึกเป็นหมุดด้วย', style: TextStyle(fontSize: 12.5)),
                    ],
                  ),
                ),
                InkWell(
                  onTap: () => setState(() => _optimizeNearest = !_optimizeNearest),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(
                        value: _optimizeNearest,
                        visualDensity: VisualDensity.compact,
                        onChanged: (v) => setState(() => _optimizeNearest = v ?? true),
                      ),
                      const Text('เรียงใกล้ → ไกล (GPS)', style: TextStyle(fontSize: 12.5)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _committing ? null : () => Navigator.of(context).pop(null),
                    child: const Text('ยกเลิก'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    onPressed: (_committing || selectedValidCount == 0) ? null : _startMission,
                    icon: _committing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.play_arrow, size: 20),
                    label: Text(
                      _committing ? 'กำลังจัดเส้นทาง...' : 'เริ่มคิวภารกิจ ($selectedValidCount จุด)',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
